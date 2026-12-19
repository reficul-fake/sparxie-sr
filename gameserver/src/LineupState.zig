const std = @import("std");
const ConfigFile = @import("PlayerConfigFile.zig");
const protocol = @import("protocol");
const wire = protocol.client.replace_lineup;
const Self = @This();
pub const Key = struct {
    is_virtual: bool,
    extra_lineup_type: i32,
    index: u32,
    game_story_line_id: u32,
};
pub const Entry = struct {
    name: [128]u8 = [_]u8{0} ** 128,
    name_len: usize = 0,
    key: Key,
    plane_id: u32,
    leader_slot: u32,
    NJIFBBAINEG: bool,
    GNBDLCDAMMB: bool,
    has_assist: bool,
    slots: [4]wire.LineupSlotData = .{ .{}, .{}, .{}, .{} },
    count: usize = 0,
    trial_roles: [4]u32 = .{ 0, 0, 0, 0 },
    trial_world_level: u32 = 0,

    pub fn fromOrdinaryLineup(source: protocol.LineupInfo) !Entry {
        if (source.avatar_list.items.len > 4) return error.InvalidLineupSlot;
        var entry = Entry{ .key = regularKey(source.index), .plane_id = source.plane_id, .leader_slot = source.leader_slot, .NJIFBBAINEG = false, .GNBDLCDAMMB = false, .has_assist = false };
        const name = source.name.getSlice();
        if (name.len > entry.name.len) return error.InvalidLineupName;
        @memcpy(entry.name[0..name.len], name);
        entry.name_len = name.len;
        for (source.avatar_list.items, 0..) |slot, i| {
            entry.slots[i] = .{ .id = slot.id, .slot = slot.slot, .avatar_type = @enumFromInt(@intFromEnum(slot.avatar_type)) };
        }
        entry.count = source.avatar_list.items.len;
        return entry;
    }

    pub fn fromRequest(req: wire.ReplaceLineupCsReq) !Entry {
        if (req.lineup_slot_list.items.len == 0 or req.lineup_slot_list.items.len > 4) return error.InvalidLineupSlot;
        var result = Entry{
            .key = .{ .is_virtual = req.is_virtual, .extra_lineup_type = @intFromEnum(req.extra_lineup_type), .index = req.index, .game_story_line_id = req.game_story_line_id },
            .plane_id = req.plane_id,
            .leader_slot = req.leader_slot,
            .NJIFBBAINEG = req.NJIFBBAINEG,
            .GNBDLCDAMMB = req.GNBDLCDAMMB,
            .has_assist = req.has_assist,
        };
        var occupied = [_]bool{false} ** 4;
        for (req.lineup_slot_list.items) |slot| {
            if (slot.slot >= 4 or occupied[slot.slot]) return error.InvalidLineupSlot;
            // Ordinary scene entity IDs add100000 to the avatar ID.
            if (slot.id == 0 or slot.id > std.math.maxInt(u32) - 100000) return error.InvalidLineupAvatar;
            occupied[slot.slot] = true;
            result.slots[result.count] = slot;
            result.count += 1;
        }
        if (req.leader_slot >= 4 or (result.count > 0 and !occupied[req.leader_slot])) return error.InvalidLineupLeader;
        return result;
    }
    pub fn removeAssist(self: *Entry) void {
        var kept: usize = 0;
        for (self.slots[0..self.count]) |slot| {
            if (@intFromEnum(slot.avatar_type) == 4) continue;
            self.slots[kept] = slot;
            kept += 1;
        }
        self.count = kept;
        self.has_assist = false;
        if (self.find(self.leader_slot) == null) self.leader_slot = if (kept == 0) 0 else self.slots[0].slot;
    }
    // The config stores owned presets, not connection-scoped assists/trials.
    pub fn ownedPreset(self: *const Entry) Entry {
        var result = self.*;
        result.count = 0;
        result.has_assist = false;
        for (self.slots[0..self.count]) |slot| {
            if (@intFromEnum(slot.avatar_type) != 3) continue;
            result.slots[result.count] = slot;
            result.count += 1;
        }
        if (result.find(result.leader_slot) == null) result.leader_slot = if (result.count == 0) 0 else result.slots[0].slot;
        return result;
    }
    pub fn find(self: *const Entry, slot: u32) ?wire.LineupSlotData {
        for (self.slots[0..self.count]) |item| if (item.slot == slot) return item;
        return null;
    }

    pub fn hasTrial(self: *const Entry) bool {
        for (self.slots[0..self.count]) |slot| {
            const kind = @intFromEnum(slot.avatar_type);
            if (kind == 1 or kind == 9) return true;
        }
        return false;
    }
    pub fn bindTrials(self: *Entry, trials: *const @import("TrialState.zig"), player_world: u32) !void {
        self.trial_world_level = player_world;
        for (self.slots[0..self.count]) |slot| {
            const kind = @intFromEnum(slot.avatar_type);
            if (kind != 1 and kind != 9) continue;
            const profile = try trials.resolve(slot.id, 0, player_world);
            if (profile.role_id > std.math.maxInt(u32) - 100000) return error.InvalidLineupAvatar;
            self.trial_roles[slot.slot] = profile.role_id;
        }
        // The existing scene entity convention requires distinct resolved role IDs.
        for (self.slots[0..self.count], 0..) |slot, index| {
            const id = self.actorId(slot);
            if (id == 0) return error.UnadaptedRequest;
            for (self.slots[index + 1 .. self.count]) |other|
                if (id == self.actorId(other)) return error.InvalidLineupAvatar;
        }
    }

    pub fn actorId(self: *const Entry, slot: wire.LineupSlotData) u32 {
        const kind = @intFromEnum(slot.avatar_type);
        if (kind == 1 or kind == 9) return self.trial_roles[slot.slot];
        return if (kind == 3) @import("SceneState.zig").baseAvatarId(slot.id) else slot.id;
    }
    pub fn leaderEntityId(self: *const Entry) u32 {
        const leader = self.find(self.leader_slot) orelse return 0;
        const id = self.actorId(leader);
        return if (id == 0) 0 else id + 100000;
    }
    pub fn toWire(self: *const Entry, allocator: std.mem.Allocator, profile: @import("AvatarProfile.zig").Document) !protocol.LineupInfo {
        var result = protocol.LineupInfo.init(allocator);
        errdefer result.deinit();
        result.name = if (self.name_len == 0) .{ .Const = "Himeko•NovaSR" } else try protocol.ManagedString.copy(self.name[0..self.name_len], allocator);
        result.mp = 5;
        result.max_mp = 5;
        result.index = self.key.index;
        result.leader_slot = self.leader_slot;
        result.plane_id = self.plane_id;
        result.game_story_line_id = self.key.game_story_line_id;
        result.is_virtual = self.key.is_virtual;
        result.extra_lineup_type = @enumFromInt(self.key.extra_lineup_type);
        for (self.slots[0..self.count]) |slot| {
            // Saved owned slots identify a character; publish its currently selected path.
            const id = if (@intFromEnum(slot.avatar_type) == 3) profile.resolveAvatarId(slot.id) else slot.id;
            if (id == 1408 or id == 1510) {
                result.mp = 7;
                result.max_mp = 7;
            }
            try result.avatar_list.append(.{ .id = id, .slot = slot.slot, .avatar_type = @enumFromInt(@intFromEnum(slot.avatar_type)), .hp = 10000, .sp_bar = .{ .cur_sp = 10000, .max_sp = 10000 } });
        }
        return result;
    }
    pub fn addActors(self: *const Entry, group: *protocol.SceneEntityGroupInfo, pos: protocol.Vector, rot: protocol.Vector) !void {
        for (self.slots[0..self.count]) |slot| {
            if (self.actorId(slot) == 0) return error.UnadaptedRequest;
            try group.entity_list.append(.{
                .inst_id = 1,
                .entity_id = self.actorId(slot) + 100000,
                .entity = .{
                    .actor = .{
                        .base_avatar_id = self.actorId(slot),
                        .avatar_type = @enumFromInt(@intFromEnum(slot.avatar_type)), // Current actor tag11 is unproved; assist UID remains in the stored slot.
                    },
                },
                .motion = .{ .pos = pos, .rot = rot },
            });
        }
    }
};
entries: std.AutoHashMapUnmanaged(Key, Entry) = .{},
current_key: ?Key = null,
regular_index: u32 = 0,
pub fn current(self: *const Self) ?*const Entry {
    return self.entries.getPtr(self.current_key orelse return null);
}
pub fn prepare(self: *Self, allocator: std.mem.Allocator) !void {
    try self.entries.ensureUnusedCapacity(allocator, 1);
}
pub fn commit(self: *Self, entry: Entry) void {
    self.entries.putAssumeCapacity(entry.key, entry);
    self.current_key = entry.key;
    if (ordinary(entry.key)) self.regular_index = entry.key.index;
}
pub fn changeLeader(self: *Self, slot: u32) void {
    if (self.entries.getPtr(self.current_key orelse return)) |entry| entry.leader_slot = slot;
}
pub fn deinit(self: *Self, allocator: std.mem.Allocator) void {
    self.entries.deinit(allocator);
    self.* = .{};
}

pub fn ordinary(key: Key) bool {
    return !key.is_virtual and key.extra_lineup_type == 0 and key.game_story_line_id == 0;
}
pub fn regularKey(index: u32) Key {
    return .{ .is_virtual = false, .extra_lineup_type = 0, .index = index, .game_story_line_id = 0 };
}
pub fn regular(self: *const Self) ?*const Entry {
    return self.entries.getPtr(regularKey(self.regular_index));
}

pub fn clone(self: *const Self, a: std.mem.Allocator) !Self {
    return .{ .entries = try self.entries.clone(a), .current_key = self.current_key, .regular_index = self.regular_index };
}
pub fn store(self: *Self, entry: Entry, activate: bool) void {
    self.entries.putAssumeCapacity(entry.key, entry);
    if (activate) {
        self.current_key = entry.key;
        if (ordinary(entry.key)) self.regular_index = entry.key.index;
    }
}
pub fn setName(self: *Self, index: u32, text: []const u8) !void {
    const entry = self.entries.getPtr(regularKey(index)) orelse return error.UnknownLineup;
    if (text.len > entry.name.len) return error.InvalidLineupName;
    @memcpy(entry.name[0..text.len], text);
    entry.name_len = text.len;
}
pub fn defaults(self: *Self, a: std.mem.Allocator, baseline: protocol.LineupInfo) !void {
    try self.entries.ensureUnusedCapacity(a, 10);
    for (0..10) |index| {
        const key = regularKey(@intCast(index));
        if (self.entries.contains(key)) continue;
        var entry = Entry{ .key = key, .plane_id = 0, .leader_slot = 0, .NJIFBBAINEG = false, .GNBDLCDAMMB = false, .has_assist = false };
        if (index == baseline.index) entry = try Entry.fromOrdinaryLineup(baseline);
        self.entries.putAssumeCapacity(key, entry);
        const name = try std.fmt.allocPrint(a, "Team {d}", .{index + 1});
        defer a.free(name);
        try self.setName(@intCast(index), if (index == baseline.index and baseline.name.getSlice().len != 0) baseline.name.getSlice() else name);
    }
    if (self.current_key == null) {
        self.regular_index = baseline.index;
        self.current_key = regularKey(self.regular_index);
    }
}
const SavedSlot = struct { avatar_id: u32, slot: u32 };
const SavedTeam = struct { index: u32, leader_slot: u32 = 0, name: []const u8 = "", avatars: []const SavedSlot };
const Saved = struct { active_index: u32 = 0, teams: []const SavedTeam };
pub fn save(self: *const Self, allocator: std.mem.Allocator, dir: std.fs.Dir, path: []const u8) !void {
    var arena = std.heap.ArenaAllocator.init(allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var teams = std.ArrayList(SavedTeam).init(a);
    var it = self.entries.valueIterator();
    while (it.next()) |entry| {
        if (!ordinary(entry.key)) continue;
        const preset = entry.ownedPreset();
        var slots = std.ArrayList(SavedSlot).init(a);
        for (preset.slots[0..preset.count]) |slot| try slots.append(.{ .avatar_id = slot.id, .slot = slot.slot });
        try teams.append(.{ .index = preset.key.index, .leader_slot = preset.leader_slot, .name = entry.name[0..entry.name_len], .avatars = slots.items });
    }
    std.mem.sort(SavedTeam, teams.items, {}, struct {
        fn less(_: void, lhs: SavedTeam, rhs: SavedTeam) bool {
            return lhs.index < rhs.index;
        }
    }.less);
    var root = try ConfigFile.read(a, dir, path);
    try root.object.put("lineups", try ConfigFile.toJsonValue(a, Saved{ .active_index = self.regular_index, .teams = teams.items }));
    try ConfigFile.write(dir, path, root);
}
// Layer connection-only selections onto freshly loaded owned presets.
pub fn retainConnectionEntries(self: *Self, a: std.mem.Allocator, previous: *const Self) !void {
    try self.entries.ensureUnusedCapacity(a, previous.entries.count());
    var it = previous.entries.valueIterator();
    while (it.next()) |old| {
        if (!ordinary(old.key)) {
            self.entries.putAssumeCapacity(old.key, old.*);
            continue;
        }
        const entry = self.entries.getPtr(old.key) orelse continue;
        const previous_owned = old.ownedPreset();
        var restore_leader = false;
        for (old.slots[0..old.count]) |slot| {
            const kind = @intFromEnum(slot.avatar_type);
            if (kind != 1 and kind != 4 and kind != 9) continue;
            // Explicitly configured occupants take precedence over borrowed/trial slots.
            if (entry.find(slot.slot) != null) continue;
            var collision = false;
            for (entry.slots[0..entry.count]) |other| {
                if (entry.actorId(other) == old.actorId(slot)) collision = true;
            }
            if (collision) continue;
            entry.slots[entry.count] = slot;
            entry.count += 1;
            if (kind == 4) {
                entry.has_assist = true;
            } else {
                entry.trial_roles[slot.slot] = old.trial_roles[slot.slot];
                entry.trial_world_level = old.trial_world_level;
            }
            if (slot.slot == old.leader_slot) restore_leader = true;
        }
        if (restore_leader and entry.leader_slot == previous_owned.leader_slot) entry.leader_slot = old.leader_slot;
    }
    if (previous.current_key) |key| {
        if (!ordinary(key) and self.entries.contains(key)) self.current_key = key;
    }
}
pub fn restore(self: *Self, a: std.mem.Allocator, value: std.json.Value) !void {
    const parsed = try std.json.parseFromValue(Saved, a, value, .{});
    defer parsed.deinit();
    var next = Self{ .regular_index = parsed.value.active_index };
    errdefer next.deinit(a);
    try next.entries.ensureUnusedCapacity(a, @intCast(parsed.value.teams.len));
    for (parsed.value.teams) |team| {
        if (team.avatars.len > 4) return error.InvalidLineupSlot;
        var entry = Entry{ .key = regularKey(team.index), .plane_id = 0, .leader_slot = team.leader_slot, .NJIFBBAINEG = false, .GNBDLCDAMMB = false, .has_assist = false };
        for (team.avatars, 0..) |slot, i| {
            if (slot.slot >= 4) return error.InvalidLineupSlot;
            entry.slots[i] = .{ .id = slot.avatar_id, .slot = slot.slot, .avatar_type = @enumFromInt(3) };
            entry.count += 1;
        }
        next.entries.putAssumeCapacity(entry.key, entry);
        try next.setName(team.index, team.name);
    }
    if (next.entries.contains(regularKey(next.regular_index))) next.current_key = regularKey(next.regular_index);
    self.deinit(a);
    self.* = next;
}
