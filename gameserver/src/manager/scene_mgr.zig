const std = @import("std");
const protocol = @import("protocol");

const Lineups = @import("../manager/lineup_mgr.zig");
const Entry = @import("../LineupState.zig").Entry;
const Res_config = @import("../data/res_config.zig");

const ConfigManager = @import("../manager/config_mgr.zig");
const Uid = @import("../utils/uid.zig");

const ArrayList = std.ArrayList;
const Allocator = std.mem.Allocator;

const res_config = &ConfigManager.global_game_config_cache.res_config;
const mission_config = &ConfigManager.global_game_config_cache.main_mission_config;
const saved_values_config = &ConfigManager.global_game_config_cache.saved_values_config;
const anchors = &ConfigManager.global_game_config_cache.anchor_config;
const maze_plane_config = &ConfigManager.global_game_config_cache.maze_config;

const getBaseAvatarId = @import("../AvatarProfile.zig").baseAvatarId;
inline fn toVector(v: anytype) protocol.Vector {
    return .{ .x = v.x, .y = v.y, .z = v.z };
}
fn getOrCreateGroup(
    group_map: *std.AutoHashMap(u32, protocol.SceneEntityGroupInfo),
    group_id: u32,
    allocator: Allocator,
) !*protocol.SceneEntityGroupInfo {
    if (group_map.getPtr(group_id)) |g| return g;
    var new_group = protocol.SceneEntityGroupInfo.init(allocator);
    new_group.group_id = group_id;
    try group_map.put(group_id, new_group);
    return group_map.getPtr(group_id).?;
}
pub const SceneManager = struct {
    allocator: Allocator,
    pub fn init(allocator: Allocator) SceneManager {
        return .{ .allocator = allocator };
    }
    fn addPropEntities(
        allocator: Allocator,
        group_map: *std.AutoHashMap(u32, protocol.SceneEntityGroupInfo),
        prop_configs: []const Res_config.Props,
        retired_groups: []const u32,
        generator: *Uid.BaseUidGen(),
    ) !void {
        for (prop_configs) |propConf| {
            if (std.mem.indexOfScalar(u32, retired_groups, propConf.groupId) != null) continue;
            var scene_group = try getOrCreateGroup(group_map, propConf.groupId, allocator);
            var prop_info = protocol.ScenePropInfo.init(allocator);
            prop_info.prop_id = propConf.propId;
            prop_info.prop_state = propConf.propState;
            try scene_group.entity_list.append(.{
                .entity = .{ .prop = prop_info },
                .group_id = scene_group.group_id,
                .inst_id = propConf.instId,
                .entity_id = 1000 + generator.nextId(),
                .motion = .{ .pos = toVector(propConf.pos), .rot = toVector(propConf.rot) },
            });
        }
    }
    fn addMonsterEntities(
        allocator: Allocator,
        group_map: *std.AutoHashMap(u32, protocol.SceneEntityGroupInfo),
        monster_configs: []const Res_config.Monsters,
        retired_groups: []const u32,
        generator: *Uid.BaseUidGen(),
    ) !void {
        for (monster_configs) |monsConf| {
            if (std.mem.indexOfScalar(u32, retired_groups, monsConf.groupId) != null) continue;
            var scene_group = try getOrCreateGroup(group_map, monsConf.groupId, allocator);
            var monster_info = protocol.SceneNpcMonsterInfo.init(allocator);
            monster_info.monster_id = monsConf.monsterId;
            monster_info.event_id = monsConf.eventId;
            monster_info.world_level = 6;
            monster_info.has_custom_world_level = true;
            // Entity IDs identify instances, not reusable monster definitions.
            // Keep the high-ID category used by the existing battle/technique rules.
            const instance_id = generator.nextId();
            const entity_id = @import("../SceneState.zig").monsterEntityId(monsConf.monsterId, instance_id);
            try scene_group.entity_list.append(.{
                .entity = .{ .npc_monster = monster_info },
                .group_id = scene_group.group_id,
                .inst_id = monsConf.instId,
                .entity_id = entity_id,
                .motion = .{ .pos = toVector(monsConf.pos), .rot = toVector(monsConf.rot) },
            });
        }
    }
    pub fn createScene(
        self: *SceneManager,
        plane_id: u32,
        floor_id: u32,
        entry_id: u32,
        teleport_id: u32,
    ) !protocol.SceneInfo {
        return self.createSceneWithLineup(plane_id, floor_id, entry_id, teleport_id, null);
    }
    pub fn createSceneWithLineup(
        self: *SceneManager,
        plane_id: u32,
        floor_id: u32,
        entry_id: u32,
        teleport_id: u32,
        lineup: ?*const @import("../LineupState.zig").Entry,
    ) !protocol.SceneInfo {
        var fallback: Entry = undefined;
        const selected = lineup orelse blk: {
            var manager = Lineups.LineupManager.init(self.allocator);
            const preset = try manager.createLineup();
            defer preset.deinit();
            fallback = try Entry.fromOrdinaryLineup(preset);
            break :blk &fallback;
        };
        var generator = Uid.BaseUidGen().init();
        var scene_info = protocol.SceneInfo.init(self.allocator);
        scene_info.entry_id = entry_id;
        scene_info.scene_identifier = .{ .floor_id = floor_id };

        for (saved_values_config.floor_saved_values.items) |saved| {
            if (saved.floor_id == floor_id) {
                for (saved.saved_values.items) |values| {
                    try scene_info.floor_saved_data.append(.{
                        .key = .{ .Const = values.name orelse "" },
                        .value = values.max_value orelse 0,
                    });
                }
            }
        }

        scene_info.leader_entity_id = selected.leaderEntityId();
        for (maze_plane_config.maze_plane_config.items) |plane| {
            if (plane.challenge_plane_id == plane_id) {
                scene_info.world_id = plane.world_id;
                break;
            }
        }
        if (scene_info.world_id == 0) return error.InvalidScenePlane;
        scene_info.client_pos_version = 1;
        var group_map = std.AutoHashMap(u32, protocol.SceneEntityGroupInfo).init(self.allocator);
        defer group_map.deinit();
        var found_entry = false;
        for (res_config.scene_config.items) |sceneConf| {
            // The generated table has entry aliases for a floor; select this exact entry.
            if (sceneConf.planeID != plane_id or sceneConf.entryID != entry_id) continue;
            found_entry = true;
            var retired_groups = ArrayList(u32).init(self.allocator);
            defer retired_groups.deinit();
            if (sceneConf.mission_groups) |groups| {
                if (groups.items.len != 0) {
                    // This same cache is sent as completed mains by GetMissionData/GetMissionStatus.
                    var finished_main_ids = ArrayList(u32).init(self.allocator);
                    defer finished_main_ids.deinit();
                    for (mission_config.main_mission_config.items) |mission| try finished_main_ids.append(mission.main_mission_id);
                    std.mem.sort(u32, finished_main_ids.items, {}, std.sort.asc(u32));
                    retired_groups = try sceneConf.retiredMissionGroups(self.allocator, finished_main_ids.items);
                }
            }
            if (retired_groups.items.len != 0) std.log.scoped(.scene).debug("entry={d} completed mission groups retired={d}", .{ entry_id, retired_groups.items.len });
            // An explicit snapshot activates both client and server Hoyo groups; omit completed mission phases.
            if (sceneConf.client_only_groups) |groups| {
                for (groups.items) |group_id| {
                    if (std.mem.indexOfScalar(u32, retired_groups.items, group_id) == null) _ = try getOrCreateGroup(&group_map, group_id, self.allocator);
                }
            }
            const motion = spawn: {
                // Entry shortcuts can omit teleport_id: use the entrance birth anchor.
                if (teleport_id == 0) {
                    if (ChallengeSceneManager.getAnchorMotion(entry_id)) |anchor| break :spawn anchor;
                    if (sceneConf.teleports.items.len == 0) return error.MissingSceneSpawn;
                    const first = sceneConf.teleports.items[0];
                    break :spawn protocol.MotionInfo{ .pos = toVector(first.pos), .rot = toVector(first.rot) };
                }
                for (sceneConf.teleports.items) |teleConf| {
                    if (teleConf.teleportId == teleport_id)
                        break :spawn protocol.MotionInfo{ .pos = toVector(teleConf.pos), .rot = toVector(teleConf.rot) };
                }
                return error.InvalidSceneTeleport;
            };
            var scene_group = protocol.SceneEntityGroupInfo.init(self.allocator);
            try selected.addActors(&scene_group, motion.pos.?, motion.rot.?);
            try scene_info.entity_group_list.append(scene_group);
            try addPropEntities(self.allocator, &group_map, sceneConf.props.items, retired_groups.items, &generator);
            try addMonsterEntities(self.allocator, &group_map, sceneConf.monsters.items, retired_groups.items, &generator);
            break;
        }
        if (!found_entry) return error.InvalidSceneEntryResources;
        var iter = group_map.iterator();
        while (iter.next()) |entry| {
            const g = entry.value_ptr.*;
            try scene_info.entity_group_list.append(g);
            try scene_info.opened_chests_list.append(g.group_id);
            try scene_info.custom_data_list.append(.{ .group_id = g.group_id });
        }
        const ranges = [_][2]usize{ .{ 0, 101 }, .{ 10000, 10051 }, .{ 20000, 20001 }, .{ 30000, 30020 } };
        for (ranges) |range| {
            for (range[0]..range[1]) |i| try scene_info.lighten_section_list.append(@intCast(i));
        }
        return scene_info;
    }
};
pub const ChallengeSceneManager = struct {
    allocator: Allocator,
    pub fn init(allocator: Allocator) ChallengeSceneManager {
        return .{ .allocator = allocator };
    }
    pub fn getAnchorMotion(entry_id: u32) ?protocol.MotionInfo {
        for (anchors.anchor_config.items) |anchorConf| {
            if (anchorConf.entryID != entry_id) continue;
            if (anchorConf.anchor.items.len == 0) break;
            const a = anchorConf.anchor.items[0];
            return protocol.MotionInfo{ .pos = toVector(a.pos), .rot = toVector(a.rot) };
        }
        return null;
    }
    fn createBaseScene(
        self: *ChallengeSceneManager,
        avatar_list: ArrayList(u32),
        floor_id: u32,
        entry_id: u32,
        world_id: ?u32,
    ) !protocol.SceneInfo {
        var scene_info = protocol.SceneInfo.init(self.allocator);
        scene_info.entry_id = entry_id;
        scene_info.scene_identifier = .{ .floor_id = floor_id };

        if (avatar_list.items.len == 0) return error.EmptyChallengeLineup;
        scene_info.leader_entity_id = getBaseAvatarId(avatar_list.items[0]) + 100000;
        if (world_id) |wid| scene_info.world_id = wid;

        var scene_group = protocol.SceneEntityGroupInfo.init(self.allocator);
        scene_group.group_id = 0;

        for (saved_values_config.floor_saved_values.items) |saved| {
            if (saved.floor_id == floor_id) {
                for (saved.saved_values.items) |values| {
                    try scene_info.floor_saved_data.append(.{
                        .key = .{ .Const = values.name orelse "" },
                        .value = values.max_value orelse 0,
                    });
                }
            }
        }

        for (avatar_list.items) |avatar_base_id| {
            const base_id = getBaseAvatarId(avatar_base_id);
            try scene_group.entity_list.append(.{
                .inst_id = 1,
                .entity_id = @intCast(base_id + 100000),
                .entity = .{
                    .actor = .{
                        .base_avatar_id = base_id,
                        .avatar_type = @enumFromInt(3),
                        // Local solo actor follows the ordinary scene producer; UID is not aliased.
                        .map_layer = 0,
                    },
                },
                .motion = .{ .pos = .{}, .rot = .{} },
            });
        }
        try scene_info.entity_group_list.append(scene_group);
        return scene_info;
    }
    fn addChallengeEntities(
        self: *ChallengeSceneManager,
        scene_info: *protocol.SceneInfo,
        plane_id: u32,
        group_id: u32,
        monster_id: u32,
        event_id: u32,
        generator: *Uid.BaseUidGen(),
    ) !void {
        for (res_config.scene_config.items) |sceneConf| {
            if (sceneConf.planeID != plane_id) continue;
            for (sceneConf.monsters.items) |monsConf| {
                if (monsConf.groupId != group_id) continue;
                var scene_group = protocol.SceneEntityGroupInfo.init(self.allocator);
                scene_group.group_id = group_id;
                var monster_info = protocol.SceneNpcMonsterInfo.init(self.allocator);
                monster_info.monster_id = monster_id;
                monster_info.event_id = event_id;
                monster_info.world_level = 6;
                monster_info.has_custom_world_level = true;
                try scene_group.entity_list.append(.{
                    .entity = .{ .npc_monster = monster_info },
                    .group_id = group_id,
                    .inst_id = monsConf.instId,
                    .entity_id = generator.nextId(),
                    .motion = .{ .pos = toVector(monsConf.pos), .rot = toVector(monsConf.rot) },
                });
                try scene_info.entity_group_list.append(scene_group);
                break;
            }
            for (sceneConf.props.items) |propConf| {
                if (propConf.groupId != group_id) continue;
                var scene_group = protocol.SceneEntityGroupInfo.init(self.allocator);
                scene_group.group_id = group_id;
                var prop_info = protocol.ScenePropInfo.init(self.allocator);
                prop_info.prop_id = propConf.propId;
                prop_info.prop_state = propConf.propState;
                try scene_group.entity_list.append(.{
                    .entity = .{ .prop = prop_info },
                    .group_id = group_id,
                    .inst_id = propConf.instId,
                    .entity_id = generator.nextId(),
                    .motion = .{ .pos = toVector(propConf.pos), .rot = toVector(propConf.rot) },
                });
                try scene_info.entity_group_list.append(scene_group);
            }
        }
    }
    pub fn createScene(
        self: *ChallengeSceneManager,
        avatar_list: ArrayList(u32),
        plane_id: u32,
        floor_id: u32,
        entry_id: u32,
        world_id: u32,
        monster_id: u32,
        event_id: u32,
        group_id: u32,
    ) !protocol.SceneInfo {
        var scene_info = try self.createBaseScene(avatar_list, floor_id, entry_id, world_id);
        var generator = Uid.BaseUidGen().init();
        try self.addChallengeEntities(&scene_info, plane_id, group_id, monster_id, event_id, &generator);
        return scene_info;
    }
    pub fn createPeakScene(
        self: *ChallengeSceneManager,
        avatar_list: ArrayList(u32),
        plane_id: u32,
        floor_id: u32,
        entry_id: u32,
        monster_id: u32,
        event_id: u32,
        group_id: u32,
    ) !protocol.SceneInfo {
        var scene_info = try self.createBaseScene(avatar_list, floor_id, entry_id, null);
        var generator = Uid.BaseUidGen().init();
        try self.addChallengeEntities(&scene_info, plane_id, group_id, monster_id, event_id, &generator);
        return scene_info;
    }
};
