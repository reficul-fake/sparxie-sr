const protocol = @import("protocol");
const scene = protocol.client.scene;
const Self = @This();

// The simulator spawns party actors together. Keep one party transform per session.
// Values contain no pointers into request arenas, and require no teardown allocation.
plane_id: u32 = 20503,
entry_id: u32 = 2050301,
teleport_id: u32 = 1029,
scene_identifier: protocol.client.SceneIdentifier = .{ .floor_id = 20503001 },
leader_entity_id: u32 = 0,
leader_slot: u32 = 0,
client_pos_version: u32 = 1,
active: bool = false,
pos: ?scene.Vector = null,
rot: ?scene.Vector = null,

pub fn monsterEntityId(monster_id: u32, instance_id: u32) u32 {
    return if ((monster_id / 1000) % 10 == 3) 1000000 + instance_id else instance_id;
}

pub const baseAvatarId = @import("AvatarProfile.zig").baseAvatarId;
// Only a successfully built scene can enable movement updates.
pub fn bind(self: *Self, source: protocol.SceneInfo) void {
    if (self.leader_entity_id == 0) self.leader_entity_id = source.leader_entity_id;
    self.active = false;
    for (source.entity_group_list.items) |group| {
        for (group.entity_list.items) |entity| {
            const kind = entity.entity orelse continue;
            if (kind == .actor and entity.entity_id == self.leader_entity_id) {
                self.active = true;
                if (entity.motion) |motion| {
                    if (self.pos == null) self.pos = if (motion.pos) |v| .{ .x = v.x, .y = v.y, .z = v.z } else null;
                    if (self.rot == null) self.rot = if (motion.rot) |v| .{ .x = v.x, .y = v.y, .z = v.z } else null;
                }
            }
        }
    }
}

pub fn record(self: *Self, entity: protocol.client.scene_requests.EntityMotion) bool {
    if (!self.active or entity.AMOPIFLCGOO != self.leader_entity_id) return false;
    const motion = entity.motion orelse return false;
    if (motion.pos == null and motion.rot == null) return false;
    // tag2 identifies the actor. The other obfuscated scalars are not interpreted.
    if (motion.pos) |pos| self.pos = pos;
    if (motion.rot) |rot| self.rot = rot;
    return true;
}

pub fn project(self: Self, target: *scene.SceneInfo) void {
    target.scene_identifier = self.scene_identifier;
    target.client_pos_version = self.client_pos_version;
    if (!self.active) return;
    target.leader_entity_id = self.leader_entity_id;
    for (target.entity_group_list.items) |*group| {
        for (group.entity_list.items) |*entity| {
            const kind = entity.entity orelse continue;
            if (kind != .actor or (self.pos == null and self.rot == null)) continue;
            var motion = entity.motion orelse scene.MotionInfo{};
            if (self.pos) |pos| motion.pos = pos;
            if (self.rot) |rot| motion.rot = rot;
            entity.motion = motion;
        }
    }
}

pub fn fromSpawn(value: @import("SceneSpawn.zig")) Self {
    return .{
        .plane_id = value.plane_id,
        .entry_id = value.entry_id,
        .teleport_id = value.teleport_id,
        .scene_identifier = .{ .floor_id = value.floor_id, .content_id = value.content_id, .game_story_line_id = value.game_story_line_id },
        .pos = if (value.pos) |v| .{ .x = v.x, .y = v.y, .z = v.z } else null,
        .rot = if (value.rot) |v| .{ .x = v.x, .y = v.y, .z = v.z } else null,
    };
}

pub fn spawn(self: Self) ?@import("SceneSpawn.zig") {
    if (!self.active) return null;
    const pos = self.pos orelse return null;
    const rot = self.rot orelse return null;
    return .{
        .plane_id = self.plane_id,
        .floor_id = self.scene_identifier.floor_id,
        .content_id = self.scene_identifier.content_id,
        .game_story_line_id = self.scene_identifier.game_story_line_id,
        .entry_id = self.entry_id,
        .teleport_id = self.teleport_id,
        .pos = .{ .x = pos.x, .y = pos.y, .z = pos.z },
        .rot = .{ .x = rot.x, .y = rot.y, .z = rot.z },
    };
}
