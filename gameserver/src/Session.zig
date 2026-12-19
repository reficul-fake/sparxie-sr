const std = @import("std");
const protocol = @import("protocol");
const ScriptHooks = @import("ServerHooks.zig");
const RequestGuard = @import("RequestGuard.zig");
const Packet = @import("Packet.zig");
const ProtocolLog = @import("ProtocolLog.zig");
const Kcp = @import("Kcp.zig");
const commands = protocol.client.commands;
const ConfigManager = @import("../src/manager/config_mgr.zig");

const Allocator = std.mem.Allocator;
const Address = std.net.Address;

const Self = @This();
pub const DefaultWorldLevel: u32 = 6;
const log = std.log.scoped(.session);

address: Address,
kcp: *Kcp,
allocator: Allocator,
main_allocator: Allocator,
game_config_cache: *ConfigManager.GameConfigCache,
scene_state: @import("SceneState.zig") = .{},
// Only the production network lifecycle enables file persistence. Test/in-memory
// sessions do not read or write the repository's config.json implicitly.
scene_spawn_path: ?[]const u8 = null,
saved_scene_spawn: ?@import("SceneSpawn.zig") = null,
lineup_state: @import("LineupState.zig") = .{},
inventory: @import("PlayerInventory.zig") = .{},
player_config_path: ?[]const u8 = null,
pet_state: @import("PetState.zig") = .{},
assist_state: @import("AssistState.zig") = .{},
grid_fight_state: @import("GridFightState.zig") = .{},
grid_fight_formations: @import("GridFightFormation.zig") = .{},
grid_fight_save_path: ?[]const u8 = null,
// Timed equipment output begins after this connection receives the mode snapshot.
grid_fight_income_active: bool = false,
world_level: u32 = DefaultWorldLevel,
script_hooks: ScriptHooks.Runtime = .{},
ordinary_battle: struct {
    active: bool = false,
    stage_id: ?u32 = null,
    attacker_entity_id: u32 = 0,
} = .{},
scene_monsters: @import("SceneMonsterState.zig") = .{},

pub fn init(
    address: Address,
    kcp: *Kcp,
    session_allocator: Allocator,
    main_allocator: Allocator,
    game_config_cache: *ConfigManager.GameConfigCache,
) Self {
    return .{
        .address = address,
        .kcp = kcp,
        .allocator = session_allocator,
        .main_allocator = main_allocator,
        .game_config_cache = game_config_cache,
    };
}

pub fn deinit(self: *Self) void {
    self.script_hooks.deinit();
    self.grid_fight_state.deinit();
    self.grid_fight_formations.deinit();
    self.scene_monsters.deinit(self.allocator);
    self.assist_state.deinit();
    self.lineup_state.deinit(self.allocator);
    self.inventory.deinit(self.allocator);
}

/// Process one reassembled KCP message: parse the framed packet(s) it carries
/// and dispatch each to the handler table. Called by the network receive loop.
pub fn onMessage(self: *Self, message: []const u8) !void {
    try self.onTick(std.time.milliTimestamp());
    var rest = message;
    while (rest.len > 0) {
        const result = Packet.parse(rest, self.allocator) catch |err| {
            log.warn("failed to parse packet from {}: {}", .{ self.address, err });
            return;
        } orelse {
            log.warn("incomplete packet ({d} trailing bytes) from {}", .{ rest.len, self.address });
            return;
        };

        var packet = result.packet;
        defer packet.deinit();
        rest = rest[result.consumed..];

        ScriptHooks.receive(self, &packet) catch |err| {
            const command = commands.fromWire(packet.cmd_id);
            // Keep later framed packets visible while the disconnect middleware is paused.
            // Unknown commands still fail before business decoding; never invent a reply.
            if (RequestGuard.shouldDisconnect(err)) {
                log.warn("request wire={d} command={s} from {} skipped: {} (disconnect middleware paused)", .{
                    packet.cmd_id,
                    if (command) |cmd| @tagName(cmd) else "unmapped",
                    self.address,
                    err,
                });
                continue;
            }
            log.err("request wire={d} command={s} from {} failed: {}", .{
                packet.cmd_id,
                if (command) |cmd| @tagName(cmd) else "unmapped",
                self.address,
                err,
            });
            return err;
        };
    }
}

/// Called under the same network session lock as onMessage; no gameplay
///state is mutated by a second independent timer thread.
pub fn onTick(self: *Self, now_ms: i64) !void {
    try ScriptHooks.tick(self, now_ms);
}

pub fn restoreGridFight(self: *Self, path: []const u8) !void {
    const config = self.game_config_cache.grid_fight_config orelse return error.MissingGridFightConfig;
    try @import("GridFightSave.zig").load(path, self.allocator, &self.grid_fight_state, &self.grid_fight_formations, config);
    self.grid_fight_save_path = path;
}
pub fn saveGridFight(self: *const Self) !void {
    const path = self.grid_fight_save_path orelse return;
    try @import("GridFightSave.zig").save(path, self.allocator, &self.grid_fight_state, &self.grid_fight_formations, self.game_config_cache.grid_fight_config.?);
}

fn outgoingWire(self: *const Self, cmd_id: protocol.CmdID) error{UnconfirmedCommand}!u16 {
    return commands.toWire(cmd_id) catch |err| {
        log.err("outgoing command={s} to {} failed: {} (wire ID unconfirmed)", .{
            @tagName(cmd_id),
            self.address,
            err,
        });
        return err;
    };
}

pub fn send(self: *Self, cmd_id: protocol.CmdID, proto: anytype) !void {
    const data = try proto.encode(self.allocator);
    defer self.allocator.free(data);
    const wire_id = try self.outgoingWire(cmd_id);
    ProtocolLog.capture("outgoing attempt", wire_id, @tagName(cmd_id), data.len, proto);
    try ScriptHooks.send(self, wire_id, &.{}, data);
}

pub fn send_empty(self: *Self, cmd_id: protocol.CmdID) !void {
    try ScriptHooks.send(self, try self.outgoingWire(cmd_id), &.{}, &.{});
    log.debug("sent EMPTY packet with id {}", .{cmd_id});
}

/// Final transport operation. Script send_raw and ctx:next() deliberately bypass hooks.
pub fn sendRaw(self: *Self, wire_id: u16, head: []const u8, body: []const u8) !void {
    const packet = try Packet.encode(wire_id, head, body, self.allocator);
    defer self.allocator.free(packet);
    try self.kcp.send(packet);
}

/// Extension point for domain events. Lua may register any matching event name.
pub fn emitHook(self: *Self, name: []const u8, payload: []const u8) anyerror!void {
    try ScriptHooks.emit(self, name, payload);
}

// Commit a real relocation only after its notification has been queued.
pub fn commitScene(self: *Self, next: @import("SceneState.zig")) void {
    self.scene_state = next;
    self.ordinary_battle = .{};
    self.scene_monsters.clearPending();
    if (self.lineup_state.regular()) |entry| self.lineup_state.store(entry.*, true) else self.lineup_state.current_key = null;
}

pub fn restoreSceneSpawn(self: *Self, path: []const u8) !void {
    const value = self.game_config_cache.game_config.scene_spawn orelse return error.MissingSceneSpawn;
    try value.validate();
    self.scene_state = @import("SceneState.zig").fromSpawn(value);
    self.scene_spawn_path = path;
    self.saved_scene_spawn = value;
}

pub fn saveSceneSpawn(self: *Self) !void {
    const path = self.scene_spawn_path orelse return;
    const value = self.scene_state.spawn() orelse return;
    if (self.saved_scene_spawn) |saved| {
        if (saved.eql(value)) return;
    }
    try ConfigManager.validateSceneSpawn(value, self.game_config_cache.map_entrance_config, self.game_config_cache.res_config);
    try value.save(self.allocator, std.fs.cwd(), path);
    self.game_config_cache.game_config.scene_spawn = value;
    self.saved_scene_spawn = value;
    log.info("saved scene spawn entry={d} pos=({d},{d},{d}) to {s}", .{
        value.entry_id, value.pos.?.x, value.pos.?.y, value.pos.?.z, path,
    });
}

pub fn ensureInventory(self: *Self) !void {
    try self.inventory.ensure(self.allocator, self.game_config_cache.game_config.avatar_config.items);
}
pub fn restorePlayerConfig(self: *Self, path: []const u8) !void {
    try self.loadPlayerConfig(path, false);
}
pub fn reloadPlayerConfig(self: *Self, path: []const u8) !void {
    try self.loadPlayerConfig(path, true);
}
fn loadPlayerConfig(self: *Self, path: []const u8, live_reload: bool) !void {
    try self.ensureInventory();
    const bytes = try std.fs.cwd().readFileAlloc(self.allocator, path, std.math.maxInt(usize));
    defer self.allocator.free(bytes);
    const parsed = try std.json.parseFromSlice(std.json.Value, self.allocator, bytes, .{});
    defer parsed.deinit();
    if (parsed.value.object.get("inventory")) |value| {
        try self.inventory.restore(self.allocator, value);
        try self.inventory.syncConfig(&self.game_config_cache.game_config);
    } else {
        self.inventory.deinit(self.allocator);
        try self.ensureInventory();
    }
    if (parsed.value.object.get("avatar_profile")) |value| {
        const profile = try @import("AvatarProfile.zig").parse(self.game_config_cache.game_config.avatar_config.allocator, value, self.game_config_cache.game_config.avatarProfile());
        self.game_config_cache.game_config.replaceAvatarProfile(profile);
    }
    var lineups: @import("LineupState.zig") = .{};
    errdefer lineups.deinit(self.allocator);
    if (parsed.value.object.get("lineups")) |value| try lineups.restore(self.allocator, value);
    // Cache the authoritative owned document before retaining connection-only occupants.
    self.game_config_cache.game_config.syncLineup(&lineups);
    if (live_reload) try lineups.retainConnectionEntries(self.allocator, &self.lineup_state);
    self.lineup_state.deinit(self.allocator);
    self.lineup_state = lineups;
    lineups = .{};
    const entry = if (self.lineup_state.current()) |current| current.* else fallback: {
        var manager = @import("manager/lineup_mgr.zig").LineupManager.init(self.allocator);
        const baseline = try manager.createLineup();
        defer baseline.deinit();
        break :fallback try @import("LineupState.zig").Entry.fromOrdinaryLineup(baseline);
    };
    self.scene_state.leader_slot = entry.leader_slot;
    self.scene_state.leader_entity_id = entry.leaderEntityId();
    self.player_config_path = path;
}
