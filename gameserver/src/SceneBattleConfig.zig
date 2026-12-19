const std = @import("std");
const Res = @import("data/res_config.zig");
const Element = @import("data/avatar_config.zig").Element;
const SceneState = @import("SceneState.zig");
const Uid = @import("utils/uid.zig");
const Self = @This();
pub const ElementRow = struct { avatar_id: u32, damage_type: Element, provider: []const u8 };
pub const EventRow = struct { event_id: u32, world_level: u32, stage_id: u32 };
pub const BuffRow = struct { id: u32, level: u32 };
const Document = struct { format: []const u8, avatar_elements: []const ElementRow, plane_events: []const EventRow, maze_buffs: []const BuffRow };
elements: std.AutoHashMap(u32, Element),
events: std.AutoHashMap(u64, u32),
buffs: std.AutoHashMap(u64, void),
pub fn key(id: u32, variant: u32) u64 {
    return (@as(u64, variant) << 32) | id;
}
pub fn init(a: std.mem.Allocator) Self {
    return .{ .elements = std.AutoHashMap(u32, Element).init(a), .events = std.AutoHashMap(u64, u32).init(a), .buffs = std.AutoHashMap(u64, void).init(a) };
}
pub fn deinit(self: *Self) void {
    self.elements.deinit();
    self.events.deinit();
    self.buffs.deinit();
}
pub fn parse(a: std.mem.Allocator, bytes: []const u8) !Self {
    const parsed = try std.json.parseFromSlice(Document, a, bytes, .{});
    defer parsed.deinit();
    return fromDocument(a, parsed.value);
}

fn fromDocument(a: std.mem.Allocator, d: Document) !Self {
    if (!std.mem.eql(u8, d.format, "SceneBattleConfig/4.5.51/v1")) return error.InvalidSceneBattleFormat;
    var result = init(a);
    errdefer result.deinit();
    for (d.avatar_elements) |row| {
        if (row.avatar_id == 0 or row.damage_type == .None) return error.InvalidSceneBattleElement;
        const entry = try result.elements.getOrPut(row.avatar_id);
        if (entry.found_existing) return error.DuplicateSceneBattleElement;
        entry.value_ptr.* = row.damage_type;
    }
    for (d.plane_events) |row| {
        if (row.event_id == 0 or row.stage_id == 0) return error.InvalidSceneBattleEvent;
        const entry = try result.events.getOrPut(key(row.event_id, row.world_level));
        if (entry.found_existing) return error.DuplicateSceneBattleEvent;
        entry.value_ptr.* = row.stage_id;
    }
    for (d.maze_buffs) |row| {
        if (row.id == 0 or row.level == 0) return error.InvalidSceneBattleBuff;
        const entry = try result.buffs.getOrPut(key(row.id, row.level));
        if (entry.found_existing) return error.DuplicateSceneBattleBuff;
    }
    return result;
}
pub fn load(a: std.mem.Allocator, path: []const u8) !Self {
    const parsed = try @import("data/json_resource.zig").load(Document, a, path);
    defer parsed.deinit();
    return fromDocument(a, parsed.value);
}
pub fn stageFor(self: *const Self, event_id: u32, world_level: u32) !u32 {
    return self.events.get(key(event_id, world_level)) orelse error.UnknownSceneBattleEvent;
}
pub fn validateBattle(self: *const Self, battle: anytype) !void {
    if (battle.battle_avatar_list.items.len == 0 or battle.monster_wave_list.items.len == 0) return error.EmptySceneBattle;
    for (battle.buff_list.items) |buff| {
        if (!self.buffs.contains(key(buff.id, buff.level))) return error.UnknownSceneBattleBuff;
        if (buff.owner_index != 0xffffffff and buff.owner_index >= battle.battle_avatar_list.items.len) return error.InvalidSceneBattleBuffOwner;
    }
}
// Replay the same deterministic instance generator as the scene producer.
// Do not confuse target entity IDs with NPCMonsterID, instId, or EventID.
pub fn findMonster(config: Res.SceneConfig, plane_id: u32, entry_id: u32, entity_id: u32) !Res.Monsters {
    for (config.scene_config.items) |row| {
        if (row.planeID != plane_id or row.entryID != entry_id) continue;
        var generator = Uid.BaseUidGen().init();
        for (row.props.items) |_| _ = generator.nextId();
        for (row.monsters.items) |monster| {
            if (SceneState.monsterEntityId(monster.monsterId, generator.nextId()) == entity_id) return monster;
        }
        return error.UnknownSceneMonsterEntity;
    }
    return error.InvalidSceneEntry;
}
