const std = @import("std");
const protocol = @import("protocol");
const SceneState = @import("SceneState.zig");
const Runtime = @import("SceneBattleConfig.zig");
const Res = @import("data/res_config.zig");
const Self = @This();

pub const Target = struct {
    plane_id: u32,
    dimension_id: u32 = 0,
    floor_id: u32,
    entry_id: u32,
    group_id: u32,
    entity_id: u32,
};
pub const Battle = struct {
    battle_id: u32,
    stage_id: u32,
    targets: std.ArrayList(Target),
    pub fn deinit(self: *Battle) void {
        self.targets.deinit();
    }
};
pending: ?Battle = null,
next_battle_id: u32 = 1,
defeated: std.ArrayListUnmanaged(Target) = .{},

pub fn deinit(self: *Self, allocator: std.mem.Allocator) void {
    self.clearPending();
    self.defeated.deinit(allocator);
}
pub fn clearPending(self: *Self) void {
    if (self.pending) |*battle| battle.deinit();
    self.pending = null;
}
pub fn commitBattle(self: *Self, battle: Battle) void {
    self.clearPending();
    self.pending = battle;
    self.next_battle_id +%= 1;
}
pub fn isDefeated(self: *const Self, scene: SceneState, entity_id: u32) bool {
    for (self.defeated.items) |target| {
        if (target.plane_id == scene.plane_id and target.floor_id == scene.scene_identifier.floor_id and
            target.entry_id == scene.entry_id and target.entity_id == entity_id) return true;
    }
    return false;
}
pub fn capture(self: *const Self, allocator: std.mem.Allocator, scene: SceneState, config: Res.SceneConfig, response: protocol.client.scene_cast_skill.SceneCastSkillScRsp) !Battle {
    const info = response.battle_info orelse return error.MissingSceneBattle;
    var result = Battle{ .battle_id = info.battle_id, .stage_id = info.stage_id, .targets = std.ArrayList(Target).init(allocator) };
    errdefer result.deinit();
    for (response.monster_battle_info.items) |hit| {
        if (hit.monster_battle_type != .DOLGJFJBLNI) continue;
        const entity_id = hit.target_monster_entity_id;
        if (self.isDefeated(scene, entity_id)) return error.DefeatedSceneMonster;
        const monster = try Runtime.findMonster(config, scene.plane_id, scene.entry_id, entity_id);
        var duplicate = false;
        for (result.targets.items) |target| if (target.entity_id == entity_id) {
            duplicate = true;
            break;
        };
        if (!duplicate) try result.targets.append(.{
            .plane_id = scene.plane_id,
            .floor_id = scene.scene_identifier.floor_id,
            .entry_id = scene.entry_id,
            .group_id = monster.groupId,
            .entity_id = entity_id,
        });
    }
    if (result.targets.items.len == 0) return error.MissingSceneMonsterTarget;
    return result;
}
pub fn prepareVictory(self: *Self, allocator: std.mem.Allocator) !void {
    const battle = self.pending orelse return error.MissingSceneBattle;
    // Reserve before either outgoing packet; committing below cannot allocate.
    try self.defeated.ensureUnusedCapacity(allocator, battle.targets.items.len);
}
pub fn commitVictory(self: *Self) void {
    const battle = self.pending orelse return;
    for (battle.targets.items) |target| self.defeated.appendAssumeCapacity(target);
    self.clearPending();
}
pub fn project(self: *const Self, scene: SceneState, info: *protocol.client.scene.SceneInfo) void {
    for (info.entity_group_list.items) |*group| {
        var index: usize = 0;
        while (index < group.entity_list.items.len) {
            const entity = group.entity_list.items[index];
            if (entity.entity != null and entity.entity.? == .npc_monster and self.isDefeated(scene, entity.entity_id)) {
                var removed = group.entity_list.orderedRemove(index);
                removed.deinit();
            } else index += 1;
        }
    }
}
