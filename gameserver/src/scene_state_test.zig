const std = @import("std");
const protocol = @import("protocol");
const Session = @import("Session.zig");
const State = @import("SceneState.zig");
const Packet = @import("Packet.zig");
const Kcp = @import("Kcp.zig");
const command_ids = @import("protocol").client.commands;
const scene = @import("services/scene.zig");
const C = @import("manager/config_mgr.zig");
const TestWire = protocol.client.scene_requests;
const test_allocator = std.testing.allocator;

// Two tiny scenes exercise the production builder without loading res.json.
pub fn fixture(allocator: std.mem.Allocator) !void {
    var avatars = std.ArrayList(C.GameConfig.Avatar).init(allocator);
    for ([_]u32{ 1508, 1509 }) |id| {
        const avatar = C.GameConfig.Avatar{
            .id = id,
            .hp = 10000,
            .sp = 10000,
            .level = 80,
            .promotion = 6,
            .rank = 0,
            .lightcone = .{ .id = 0, .rank = 0, .level = 0, .promotion = 0 },
            .relics = std.ArrayList(C.GameConfig.Relic).init(allocator),
            .use_technique = false,
        };
        try avatars.append(avatar);
    }
    C.global_game_config_cache.game_config = .{
        .avatar_config = avatars,
        .battle_config = .{
            .battle_id = 0,
            .stage_id = 0,
            .cycle_count = 0,
            .monster_level = 0,
            .monster_wave = std.ArrayList(std.ArrayList(u32)).init(allocator),
            .blessings = std.ArrayList(u32).init(allocator),
        },
    };
    var resources = std.ArrayList(C.ResConfig.ResConfig).init(allocator);
    var planes = std.ArrayList(C.MiscConfig.MazePlane).init(allocator);
    var entrances = std.ArrayList(C.MiscConfig.MapEntrance).init(allocator);
    for ([_]u32{ 20503, 20542 }, [_]u32{ 2050301, 2054201 }, [_]u32{ 20503001, 20542001 }, 0..) |plane, entry, floor, index| {
        var row = C.ResConfig.ResConfig{
            .planeID = plane,
            .entryID = entry,
            .teleports = std.ArrayList(C.ResConfig.Teleports).init(allocator),
            .props = std.ArrayList(C.ResConfig.Props).init(allocator),
            .monsters = std.ArrayList(C.ResConfig.Monsters).init(allocator),
        };
        try row.teleports.append(.{
            .anchorId = 1,
            .groupId = 1,
            .instId = 1,
            .teleportId = if (index == 0) 1029 else 2054201,
            .pos = .{ .x = if (index == 0) 10 else 90, .y = 80, .z = 70 },
            .rot = .{ .x = 0, .y = 11, .z = 0 },
        });
        try row.props.append(.{
            .groupId = 196,
            .instId = 12,
            .propId = 3001,
            .propState = 1,
            .pos = .{ .x = 111, .y = 222, .z = 333 },
            .rot = .{ .x = 0, .y = 0, .z = 0 },
        });
        try resources.append(row);
        try planes.append(.{ .challenge_plane_id = plane, .start_floor_id = floor, .world_id = 601, .floor_id_list = std.ArrayList(u32).init(allocator) });
        try entrances.append(.{
            .id = entry,
            .floor_id = floor,
            .plane_id = plane,
            .begin_main_mission_idlist = std.ArrayList(u32).init(allocator),
            .finish_main_mission_idlist = std.ArrayList(u32).init(allocator),
            .finish_sub_mission_idlist = std.ArrayList(u32).init(allocator),
        });
    }
    C.global_game_config_cache.res_config = .{ .scene_config = resources };
    C.global_game_config_cache.anchor_config = .{ .anchor_config = std.ArrayList(C.ResConfig.AnchorConfig).init(allocator) };
    C.global_game_config_cache.maze_config = .{ .maze_plane_config = planes };
    C.global_game_config_cache.map_entrance_config = .{ .map_entrance_config = entrances };
    C.global_game_config_cache.saved_values_config = .{ .floor_saved_values = std.ArrayList(C.ResConfig.SavedValues).init(allocator) };
}
fn output(_: *anyopaque, _: []const u8) void {}
fn sessionFor(kcp: *Kcp, allocator: std.mem.Allocator) Session {
    return Session.init(std.net.Address.initIp4(.{ 127, 0, 0, 1 }, 0), kcp, allocator, allocator, &C.global_game_config_cache);
}
fn sendBody(session: *Session, cmd: protocol.CmdID, body: []const u8) !void {
    const framed = try Packet.encode(try command_ids.toWire(cmd), &.{}, @constCast(body), test_allocator);
    defer test_allocator.free(framed);
    try session.onMessage(framed);
}
fn request(session: *Session, cmd: protocol.CmdID, value: anytype) !void {
    const body = try value.encode(test_allocator);
    defer test_allocator.free(body);
    try sendBody(session, cmd, body);
}
fn query(session: *Session) !protocol.client.scene.GetCurSceneInfoScRsp {
    try sendBody(session, .CmdGetCurSceneInfoCsReq, &.{});
    const queued = session.kcp.snd_queue.items[session.kcp.snd_queue.items.len - 1];
    var parsed = (try Packet.parse(queued.data, test_allocator)).?;
    defer parsed.packet.deinit();
    try std.testing.expectEqual(try command_ids.toWire(.CmdGetCurSceneInfoScRsp), parsed.packet.cmd_id);
    return try protocol.client.scene.GetCurSceneInfoScRsp.decode(parsed.packet.body, test_allocator);
}
pub fn expectPosition(value: protocol.client.scene.SceneInfo, x: i32, y: i32, z: i32, rotation: i32) !void {
    var actors: usize = 0;
    var props: usize = 0;
    for (value.entity_group_list.items) |group| {
        for (group.entity_list.items) |entity| {
            const kind = entity.entity.?;
            if (kind == .actor) {
                actors += 1;
                try std.testing.expectEqualDeep(protocol.Vector{ .x = x, .y = y, .z = z }, entity.motion.?.pos.?);
                try std.testing.expectEqual(rotation, entity.motion.?.rot.?.y);
            } else if (kind == .prop) {
                props += 1;
                try std.testing.expectEqual(@as(i32, 111), entity.motion.?.pos.?.x);
            }
        }
    }
    try std.testing.expectEqual(@as(usize, 2), actors);
    try std.testing.expectEqual(@as(usize, 1), props);
}

test "SceneState Session query remembers movement partial zero coordinates and alternate actor" {
    var arena = std.heap.ArenaAllocator.init(test_allocator);
    defer arena.deinit();
    try fixture(arena.allocator());
    defer C.global_game_config_cache = undefined;
    var context: u8 = 0;
    var kcp = try Kcp.init(test_allocator, 1, 2, &context, output);
    defer kcp.deinit();
    var session = sessionFor(&kcp, test_allocator);
    defer session.deinit();
    var initial = try query(&session);
    defer initial.deinit();
    try expectPosition(initial.scene.?, 10, 80, 70, 11);
    var motions = std.ArrayList(TestWire.EntityMotion).init(test_allocator);
    defer motions.deinit();
    try motions.append(.{ .AMOPIFLCGOO = 101508, .motion = .{ .pos = .{ .x = -1234, .y = 7, .z = -99 }, .rot = .{ .y = 789 } } });
    try request(&session, .CmdSceneEntityMoveCsReq, TestWire.SceneEntityMoveCsReq{ .entity_motion_list = motions });
    var moved = try query(&session);
    defer moved.deinit();
    try expectPosition(moved.scene.?, -1234, 7, -99, 789);
    const L = @import("services/lineup.zig");
    try request(&session, .CmdChangeLineupLeaderCsReq, protocol.client.ChangeLineupLeaderCsReq{ .slot = 1 });
    motions.items[0] = .{ .AMOPIFLCGOO = 101509, .motion = .{ .pos = .{} } };
    // A later motion for another configured actor must not override the active leader.
    try motions.append(.{ .AMOPIFLCGOO = 101508, .motion = .{ .pos = .{ .x = 999 } } });
    try request(&session, .CmdSceneEntityMoveCsReq, TestWire.SceneEntityMoveCsReq{ .entity_motion_list = motions });
    try std.testing.expectEqual(@as(u32, 1), session.scene_state.leader_slot);
    const selected_state = session.scene_state;
    const bad_slot = try (protocol.client.ChangeLineupLeaderCsReq{ .slot = 99 }).encode(test_allocator);
    defer test_allocator.free(bad_slot);
    const invalid_leader = Packet{ .allocator = test_allocator, .cmd_id = 708, .head = @constCast(@as([]const u8, &.{})), .body = bad_slot };
    try std.testing.expectError(error.InvalidLineupSlot, L.onChangeLineupLeader(&session, &invalid_leader, test_allocator));
    try std.testing.expectEqualDeep(selected_state, session.scene_state);
    var changed = try query(&session);
    defer changed.deinit();
    try expectPosition(changed.scene.?, 0, 0, 0, 789);
    try std.testing.expectEqual(@as(u32, 101509), changed.scene.?.leader_entity_id);
    // Another session starts at the anchor, independently of the first session.
    var kcp2 = try Kcp.init(test_allocator, 3, 4, &context, output);
    defer kcp2.deinit();
    var other = sessionFor(&kcp2, test_allocator);
    defer other.deinit();
    var untouched = try query(&other);
    defer untouched.deinit();
    try expectPosition(untouched.scene.?, 10, 80, 70, 11);
}

test "SceneState teleport persists captured coordinates version and ignores invalid identity" {
    var arena = std.heap.ArenaAllocator.init(test_allocator);
    defer arena.deinit();
    try fixture(arena.allocator());
    defer C.global_game_config_cache = undefined;
    var context: u8 = 0;
    var kcp = try Kcp.init(test_allocator, 1, 2, &context, output);
    defer kcp.deinit();
    var session = sessionFor(&kcp, test_allocator);
    var initial = try query(&session);
    defer initial.deinit();
    try request(&session, .CmdSceneUpdatePositionVersionNotify, TestWire.SceneUpdatePositionVersionNotify{ .version = 17 });
    const teleport = TestWire.SceneEntityTeleportCsReq{
        .entry_id = 2050301,
        .entity_motion = .{ .AMOPIFLCGOO = 101508, .AOMBBCCOCAM = 2, .motion = .{ .pos = .{ .x = 1514, .y = 14800, .z = -4938 }, .rot = .{ .y = 328401 } } },
    };
    try request(&session, .CmdSceneEntityTeleportCsReq, teleport);
    var result = try query(&session);
    defer result.deinit();
    try expectPosition(result.scene.?, 1514, 14800, -4938, 328401);
    try std.testing.expectEqual(@as(u32, 0), result.scene.?.client_pos_version);
    const before = session.scene_state;
    var wrong = teleport;
    wrong.entry_id = 2054201;
    wrong.entity_motion.?.motion.?.pos = .{ .x = 999 };
    try request(&session, .CmdSceneEntityTeleportCsReq, wrong);
    wrong = teleport;
    wrong.entity_motion.?.AMOPIFLCGOO = 1001;
    try request(&session, .CmdSceneEntityTeleportCsReq, wrong);
    wrong = teleport;
    wrong.entity_motion.?.motion = .{};
    try request(&session, .CmdSceneEntityTeleportCsReq, wrong);
    try std.testing.expectEqualDeep(before, session.scene_state);
    const bad = Packet{ .allocator = test_allocator, .cmd_id = 1434, .head = @constCast(@as([]const u8, &.{})), .body = @constCast(@as([]const u8, &.{ 0x3a, 0x04, 0x5a, 0x02, 0x12 })) };
    if (scene.onSceneEntityMove(&session, &bad, test_allocator)) |_| return error.AcceptedMalformedMotion else |_| {}
    try std.testing.expectEqualDeep(before, session.scene_state);
    const queued = kcp.snd_queue.items.len;
    try request(&session, .CmdSceneUpdatePositionVersionNotify, TestWire.SceneUpdatePositionVersionNotify{ .version = 23 });
    try std.testing.expectEqual(queued, kcp.snd_queue.items.len);
    var updated = try query(&session);
    defer updated.deinit();
    try std.testing.expectEqual(@as(u32, 23), updated.scene.?.client_pos_version);
}

test "SceneState EnterScene changes current map resets motion and retains full identifier" {
    var arena = std.heap.ArenaAllocator.init(test_allocator);
    defer arena.deinit();
    try fixture(arena.allocator());
    defer C.global_game_config_cache = undefined;
    var context: u8 = 0;
    var kcp = try Kcp.init(test_allocator, 1, 2, &context, output);
    defer kcp.deinit();
    var session = sessionFor(&kcp, test_allocator);
    defer session.deinit();
    session.ordinary_battle = .{ .active = true, .stage_id = 777, .attacker_entity_id = 101508 };
    session.scene_state.pos = .{ .x = -999 };
    session.scene_state.rot = .{ .y = -999 };
    session.scene_state.client_pos_version = 77;
    const identity = protocol.client.SceneIdentifier{ .floor_id = 20542001, .content_id = 9, .game_story_line_id = 11 };
    const enter = protocol.client.EnterSceneCsReq{ .entry_id = 2054201, .teleport_id = 2054201, .scene_identifier = identity };
    try request(&session, .CmdEnterSceneCsReq, enter);
    try std.testing.expectEqual(@as(usize, 2), kcp.snd_queue.items.len);
    var parsed = (try Packet.parse(kcp.snd_queue.items[1].data, test_allocator)).?;
    defer parsed.packet.deinit();
    var notify = try protocol.client.scene.EnterSceneByServerScNotify.decode(parsed.packet.body, test_allocator);
    defer notify.deinit();
    try std.testing.expectEqualDeep(identity, notify.scene.?.scene_identifier.?);
    var result = try query(&session);
    defer result.deinit();
    try expectPosition(result.scene.?, 90, 80, 70, 11);
    try std.testing.expectEqual(@as(u32, 2054201), result.scene.?.entry_id);
    try std.testing.expectEqualDeep(identity, result.scene.?.scene_identifier.?);
    try std.testing.expectEqual(@as(u32, 1), result.scene.?.client_pos_version);
    const before = session.scene_state;
    var invalid = enter;
    invalid.entry_id = 999;
    const body = try invalid.encode(test_allocator);
    defer test_allocator.free(body);
    const packet = Packet{ .allocator = test_allocator, .cmd_id = 1463, .head = @constCast(@as([]const u8, &.{})), .body = body };
    try std.testing.expectError(error.InvalidSceneEntry, scene.onEnterScene(&session, &packet, test_allocator));
    try std.testing.expectEqualDeep(before, session.scene_state);
    // Entering another map exits the old ordinary battle; queries must not rebuild it.
    try request(&session, .CmdGetCurBattleInfoCsReq, protocol.GetCurBattleInfoCsReq{});
    var current_packet = (try Packet.parse(kcp.snd_queue.items[kcp.snd_queue.items.len - 1].data, test_allocator)).?;
    defer current_packet.packet.deinit();
    const current = try current_packet.packet.getProto(protocol.client.cur_battle.GetCurBattleInfoScRsp, test_allocator);
    defer current.deinit();
    try std.testing.expectEqual(@as(usize, 0), current.battle_info.?.battle_avatar_list.items.len);

    // Chat teleport must use the same current party and commit the destination.
    try request(&session, .CmdChangeLineupLeaderCsReq, protocol.client.ChangeLineupLeaderCsReq{ .slot = 1 });
    session.ordinary_battle = .{ .active = true, .stage_id = 777 };
    const teleport_index = kcp.snd_queue.items.len;
    try @import("command.zig").handleCommand(&session, "/tp 2050301", test_allocator);
    var teleport_packet = (try Packet.parse(kcp.snd_queue.items[teleport_index].data, test_allocator)).?;
    defer teleport_packet.packet.deinit();
    try std.testing.expectEqual(try command_ids.toWire(.CmdEnterSceneByServerScNotify), teleport_packet.packet.cmd_id);
    const teleported = try teleport_packet.packet.getProto(protocol.client.scene.EnterSceneByServerScNotify, test_allocator);
    defer teleported.deinit();
    try std.testing.expectEqual(@as(u32, 1), teleported.lineup.?.leader_slot);
    try std.testing.expectEqual(@as(u32, 101509), teleported.scene.?.leader_entity_id);
    var after_teleport = try query(&session);
    defer after_teleport.deinit();
    try std.testing.expectEqual(@as(u32, 2050301), after_teleport.scene.?.entry_id);
    try std.testing.expectEqual(@as(u32, 20503001), after_teleport.scene.?.scene_identifier.?.floor_id);
    try expectPosition(after_teleport.scene.?, 10, 80, 70, 11);
    try std.testing.expect(!session.ordinary_battle.active);
}

test "client-only entities retain their empty group in the scene wire response" {
    var arena = std.heap.ArenaAllocator.init(test_allocator);
    defer arena.deinit();
    const allocator = arena.allocator();
    try fixture(allocator);
    var row = &C.global_game_config_cache.res_config.scene_config.items[0];
    row.client_only_groups = std.ArrayList(u32).init(allocator);
    try row.client_only_groups.?.append(777);
    var builder = @import("manager/scene_mgr.zig").SceneManager.init(allocator);
    const source = try builder.createScene(20503, 20503001, 2050301, 1029);
    const projected = try protocol.client.scene.query(allocator, source);
    const bytes = try projected.encode(allocator);
    const decoded = try protocol.client.scene.GetCurSceneInfoScRsp.decode(bytes, allocator);
    var empty_group_found = false;
    var ordinary_prop_found = false;
    for (decoded.scene.?.entity_group_list.items) |group| {
        if (group.group_id == 777) {
            try std.testing.expectEqual(@as(usize, 0), group.entity_list.items.len);
            empty_group_found = true;
        }
        if (group.group_id == 196) ordinary_prop_found = group.entity_list.items.len == 1;
    }
    try std.testing.expect(empty_group_found and ordinary_prop_found);
}

const Spawn = @import("SceneSpawn.zig");

const Logic = @import("utils/logic.zig");

fn dispatch(session: *Session, wire: u16, body: []const u8) !void {
    const message = try Packet.encode(wire, &.{}, @constCast(body), test_allocator);
    defer test_allocator.free(message);
    try session.onMessage(message);
}
fn loadedSpawn(dir: std.fs.Dir, path: []const u8) !Spawn {
    const bytes = try dir.readFileAlloc(test_allocator, path, 100000);
    defer test_allocator.free(bytes);
    var json = try std.json.parseFromSlice(std.json.Value, test_allocator, bytes, .{});
    defer json.deinit();
    return try Spawn.parse(json.value.object.get("scene_spawn").?, test_allocator);
}

test "SceneSpawn configured entry query movement logout persists and next session restores" {
    var arena = std.heap.ArenaAllocator.init(test_allocator);
    defer arena.deinit();
    try fixture(arena.allocator());
    defer C.global_game_config_cache = undefined;
    const initial = Spawn{
        .plane_id = 20542,
        .floor_id = 20542001,
        .entry_id = 2054201,
        .teleport_id = 2054201,
        .content_id = 9,
        .pos = .{ .x = -12, .y = 0, .z = 34 },
        .rot = .{ .x = 0, .y = 56, .z = 0 },
    };
    C.global_game_config_cache.game_config.scene_spawn = initial;
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    const initial_json = try std.json.stringifyAlloc(test_allocator, initial, .{});
    defer test_allocator.free(initial_json);
    const document = try std.fmt.allocPrint(test_allocator, "{{\"scene_spawn\":{s},\"avatar_config\":[{{\"hp\":123}}],\"battle_config\":{{\"stage_id\":456}},\"custom\":\"keep me\"}}", .{initial_json});
    defer test_allocator.free(document);
    try tmp.dir.writeFile(.{ .sub_path = "config.json", .data = document });
    const dir_path = try tmp.dir.realpathAlloc(test_allocator, ".");
    defer test_allocator.free(dir_path);
    const path = try std.fs.path.join(test_allocator, &.{ dir_path, "config.json" });
    defer test_allocator.free(path);

    var context: u8 = 0;
    var kcp = try Kcp.init(test_allocator, 1, 2, &context, output);
    defer kcp.deinit();
    var session = Session.init(std.net.Address.initIp4(.{ 127, 0, 0, 1 }, 0), &kcp, test_allocator, test_allocator, &C.global_game_config_cache);
    defer session.deinit();
    try session.restoreSceneSpawn(path);
    try dispatch(&session, 1458, &.{});
    var packet = (try Packet.parse(kcp.snd_queue.items[0].data, test_allocator)).?;
    defer packet.packet.deinit();
    var reply = try protocol.client.scene.GetCurSceneInfoScRsp.decode(packet.packet.body, test_allocator);
    defer reply.deinit();
    try std.testing.expectEqual(@as(u32, 2054201), reply.scene.?.entry_id);
    try std.testing.expectEqual(@as(u32, 9), reply.scene.?.scene_identifier.?.content_id);
    try expectPosition(reply.scene.?, -12, 0, 34, 56);

    // Existing independent wire fixture: leader101508, position.x2; rotation omitted.
    try dispatch(&session, 1434, &.{ 0x3a, 0x0a, 0x10, 0x84, 0x99, 0x06, 0x5a, 0x04, 0x12, 0x02, 0x08, 0x04 });
    const queued = kcp.snd_queue.items.len;
    try dispatch(&session, 5, &.{});
    try std.testing.expectEqual(queued, kcp.snd_queue.items.len); // logout has no ScRsp
    const saved = try loadedSpawn(tmp.dir, "config.json");
    try std.testing.expectEqualDeep(Spawn.Vector{ .x = 2, .y = 0, .z = 0 }, saved.pos.?);
    try std.testing.expectEqualDeep(initial.rot, saved.rot);
    try std.testing.expectEqualDeep(saved, C.global_game_config_cache.game_config.scene_spawn.?);
    const bytes = try tmp.dir.readFileAlloc(test_allocator, "config.json", 100000);
    defer test_allocator.free(bytes);
    var json = try std.json.parseFromSlice(std.json.Value, test_allocator, bytes, .{});
    defer json.deinit();
    try std.testing.expectEqualStrings("keep me", json.value.object.get("custom").?.string);
    try std.testing.expectEqual(@as(i64, 123), json.value.object.get("avatar_config").?.array.items[0].object.get("hp").?.integer);
    try std.testing.expectEqual(@as(i64, 456), json.value.object.get("battle_config").?.object.get("stage_id").?.integer);

    var next = Session.init(session.address, &kcp, test_allocator, test_allocator, &C.global_game_config_cache);
    defer next.deinit();
    try next.restoreSceneSpawn(path);
    try dispatch(&next, 1458, &.{});
    try std.testing.expectEqualDeep(saved, next.scene_state.spawn().?);
    const before_exit = kcp.snd_queue.items.len;
    try dispatch(&next, 1760, &.{});
    var exit_packet = (try Packet.parse(kcp.snd_queue.items[before_exit + 1].data, test_allocator)).?;
    defer exit_packet.packet.deinit();
    var exit_notify = try protocol.client.scene.EnterSceneByServerScNotify.decode(exit_packet.packet.body, test_allocator);
    defer exit_notify.deinit();
    try std.testing.expectEqual(@as(u32, 2054201), exit_notify.scene.?.entry_id);
    try expectPosition(exit_notify.scene.?, 2, 0, 0, 56);

    // A failed persistence must leave both cached config and last successful snapshot intact.
    const nonexistent = try std.fs.path.join(test_allocator, &.{ dir_path, "missing.json" });
    defer test_allocator.free(nonexistent);
    next.scene_spawn_path = nonexistent;
    next.scene_state.pos = .{ .x = 77 };
    try std.testing.expectError(error.FileNotFound, next.saveSceneSpawn());
    try std.testing.expectEqualDeep(saved, C.global_game_config_cache.game_config.scene_spawn.?);
    try std.testing.expectEqualDeep(saved, next.saved_scene_spawn.?);
    try std.testing.expectEqualDeep(saved, try loadedSpawn(tmp.dir, "config.json"));
}

test "SceneSpawn strict config and malformed disk data do not overwrite" {
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    const invalid = "{broken";
    try tmp.dir.writeFile(.{ .sub_path = "config.json", .data = invalid });
    const spawn = Spawn{ .plane_id = 1, .floor_id = 2, .entry_id = 3, .teleport_id = 4 };
    try std.testing.expectError(error.SyntaxError, spawn.save(test_allocator, tmp.dir, "config.json"));
    const unchanged = try tmp.dir.readFileAlloc(test_allocator, "config.json", 100000);
    defer test_allocator.free(unchanged);
    try std.testing.expectEqualStrings(invalid, unchanged);
    for ([_][]const u8{
        "{\"plane_id\":0,\"floor_id\":2,\"entry_id\":3,\"teleport_id\":4}",
        "{\"plane_id\":1,\"floor_id\":2,\"entry_id\":3}",
        "{\"plane_id\":1,\"floor_id\":2,\"entry_id\":3,\"teleport_id\":4,\"pos\":{\"x\":1,\"y\":0.5,\"z\":0}}",
    }) |text| {
        var json = try std.json.parseFromSlice(std.json.Value, test_allocator, text, .{});
        defer json.deinit();
        if (Spawn.parse(json.value, test_allocator)) |_| return error.InvalidConfigWasAccepted else |_| {}
    }
    var empty = try std.json.parseFromSlice(std.json.Value, test_allocator, "{}", .{});
    defer empty.deinit();
    try std.testing.expectError(error.MissingSceneSpawn, C.GameConfig.parseConfig(empty.value, test_allocator));
}

test "SceneSpawn anchors fill absent transform and challenge movement cannot overwrite normal spawn" {
    var arena = std.heap.ArenaAllocator.init(test_allocator);
    defer arena.deinit();
    try fixture(arena.allocator());
    defer C.global_game_config_cache = undefined;
    var context: u8 = 0;
    var kcp = try Kcp.init(test_allocator, 1, 2, &context, output);
    defer kcp.deinit();
    var session = Session.init(std.net.Address.initIp4(.{ 127, 0, 0, 1 }, 0), &kcp, test_allocator, test_allocator, &C.global_game_config_cache);
    defer session.deinit();
    try dispatch(&session, 1458, &.{});
    const before = session.scene_state;
    try std.testing.expectEqualDeep(Spawn.Vector{ .x = 10, .y = 80, .z = 70 }, before.spawn().?.pos.?);
    Logic.Challenge().SetChallenge();
    defer Logic.Challenge().resetChallengeState();
    try dispatch(&session, 1434, &.{ 0x3a, 0x0a, 0x10, 0x84, 0x99, 0x06, 0x5a, 0x04, 0x12, 0x02, 0x08, 0x04 });
    try dispatch(&session, 1491, &.{ 0x1a, 0x0a, 0x10, 0x84, 0x99, 0x06, 0x5a, 0x04, 0x12, 0x02, 0x08, 0x04, 0x48, 0xfd, 0x91, 0x7d });
    try std.testing.expectEqualDeep(before, session.scene_state);
    var dormant = State{};
    try std.testing.expect(dormant.spawn() == null);
}

test "SceneDefault quick entry creates leader at birth anchor and persists zero teleport" {
    var arena = std.heap.ArenaAllocator.init(test_allocator);
    defer arena.deinit();
    const allocator = arena.allocator();
    try fixture(allocator);
    defer C.global_game_config_cache = undefined;
    const cache = &C.global_game_config_cache;
    var birth = C.ResConfig.AnchorConfig{ .entryID = 2054201, .anchor = std.ArrayList(C.ResConfig.Anchor).init(allocator) };
    try birth.anchor.append(.{ .id = 7, .pos = .{ .x = -123, .y = 45, .z = 67 }, .rot = .{ .x = 0, .y = 890, .z = 0 } });
    try cache.anchor_config.anchor_config.append(birth);
    const initial = Spawn{ .plane_id = 20503, .floor_id = 20503001, .entry_id = 2050301, .teleport_id = 1029 };
    cache.game_config.scene_spawn = initial;
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    const document = try std.json.stringifyAlloc(test_allocator, .{ .scene_spawn = initial }, .{});
    defer test_allocator.free(document);
    try tmp.dir.writeFile(.{ .sub_path = "config.json", .data = document });
    const dir_path = try tmp.dir.realpathAlloc(test_allocator, ".");
    defer test_allocator.free(dir_path);
    const path = try std.fs.path.join(test_allocator, &.{ dir_path, "config.json" });
    defer test_allocator.free(path);
    var context: u8 = 0;
    var kcp = try Kcp.init(test_allocator, 1, 2, &context, output);
    defer kcp.deinit();
    var session = Session.init(std.net.Address.initIp4(.{ 127, 0, 0, 1 }, 0), &kcp, test_allocator, test_allocator, cache);
    defer session.deinit();
    try session.restoreSceneSpawn(path);

    // An explicit teleport still wins over the entrance birth anchor.
    var req = protocol.client.EnterSceneCsReq{
        .entry_id = 2054201,
        .teleport_id = 2054201,
        .scene_identifier = .{ .floor_id = 20542001 },
    };
    const explicit = try req.encode(test_allocator);
    defer test_allocator.free(explicit);
    try dispatch(&session, 1463, explicit);
    try std.testing.expectEqual(@as(usize, 2), kcp.snd_queue.items.len);
    var ack = (try Packet.parse(kcp.snd_queue.items[0].data, test_allocator)).?;
    defer ack.packet.deinit();
    try std.testing.expectEqual(@as(u16, 1409), ack.packet.cmd_id);
    try std.testing.expectEqual(@as(i32, 90), session.scene_state.pos.?.x);

    // The shortcut has no teleport ID. It must still build actors, reply and notify.
    req.teleport_id = 0;
    const shortcut = try req.encode(test_allocator);
    defer test_allocator.free(shortcut);
    const before = kcp.snd_queue.items.len;
    try dispatch(&session, 1463, shortcut);
    try std.testing.expectEqual(before + 2, kcp.snd_queue.items.len);
    var packet = (try Packet.parse(kcp.snd_queue.items[before + 1].data, test_allocator)).?;
    defer packet.packet.deinit();
    try std.testing.expectEqual(@as(u16, 1427), packet.packet.cmd_id);
    var notify = try protocol.client.scene.EnterSceneByServerScNotify.decode(packet.packet.body, test_allocator);
    defer notify.deinit();
    try expectPosition(notify.scene.?, -123, 45, 67, 890);
    try std.testing.expect(session.scene_state.active);
    try std.testing.expectEqual(@as(u32, 101508), notify.scene.?.leader_entity_id);
    try session.saveSceneSpawn();
    const saved = try loadedSpawn(tmp.dir, "config.json");
    try std.testing.expectEqual(@as(u32, 0), saved.teleport_id);
    try std.testing.expectEqualDeep(Spawn.Vector{ .x = -123, .y = 45, .z = 67 }, saved.pos.?);
    var incomplete = saved;
    incomplete.rot = null;
    try std.testing.expectError(error.InvalidSceneSpawn, incomplete.validate());

    var restored = Session.init(session.address, &kcp, test_allocator, test_allocator, cache);
    defer restored.deinit();
    try restored.restoreSceneSpawn(path);
    try dispatch(&restored, 1458, &.{});
    try std.testing.expectEqualDeep(saved, restored.scene_state.spawn().?);

    // Check rejected inputs at the builder boundary; Session intentionally logs errors.
    var builder = @import("manager/scene_mgr.zig").SceneManager.init(allocator);
    try std.testing.expectError(error.InvalidSceneTeleport, builder.createSceneWithLineup(20542, 20542001, 2054201, 999, session.lineup_state.current()));

    // Missing birth data can use a real map teleport, never an invented origin.
    cache.anchor_config.anchor_config.clearRetainingCapacity();
    try dispatch(&session, 1463, shortcut);
    try std.testing.expectEqual(@as(i32, 90), session.scene_state.pos.?.x);
    cache.res_config.scene_config.items[1].teleports.clearRetainingCapacity();
    try std.testing.expectError(error.MissingSceneSpawn, builder.createSceneWithLineup(20542, 20542001, 2054201, 0, session.lineup_state.current()));
}

const R = C.ResConfig;
const Manager = @import("manager/scene_mgr.zig").SceneManager;

fn hasGroup(value: protocol.client.scene.SceneInfo, id: u32) bool {
    for (value.entity_group_list.items) |group| if (group.group_id == id) return true;
    return false;
}

fn sceneLifecycleRequest(session: *Session, cmd: protocol.CmdID, body: []const u8) !void {
    const framed = try Packet.encode(try command_ids.toWire(cmd), &.{}, @constCast(body), test_allocator);
    defer test_allocator.free(framed);
    try session.onMessage(framed);
}

test "SceneLifecycle resource owns authored group data and retains initial or unfinished phases" {
    const bytes =
        \\{"scene_config":[{"planeID":1,"entryID":1,"props":[],"monsters":[],"teleports":[],
        \\ "mission_groups":[{"group_id":47,"main_mission_id":2,"load_on_initial":false},
        \\ {"group_id":98,"main_mission_id":1,"load_on_initial":false},{"group_id":99,"main_mission_id":1,"load_on_initial":true}]}]}
    ;
    const value = try std.json.parseFromSlice(std.json.Value, test_allocator, bytes, .{});
    var resource = try R.parseAnchor(value.value, test_allocator);
    value.deinit(); // Retained metadata must not borrow the parsed JSON arena.
    defer resource.deinit();
    var partial = try resource.scene_config.items[0].retiredMissionGroups(test_allocator, &.{1});
    defer partial.deinit();
    try std.testing.expectEqualSlices(u32, &.{98}, partial.items);
    var complete = try resource.scene_config.items[0].retiredMissionGroups(test_allocator, &.{ 1, 2 });
    defer complete.deinit();
    try std.testing.expectEqualSlices(u32, &.{ 47, 98 }, complete.items);
    const invalid = try std.json.parseFromSlice(std.json.Value, test_allocator,
        \\{"scene_config":[{"planeID":1,"entryID":1,"props":[],"monsters":[],"teleports":[],"mission_groups":[{"group_id":47,"main_mission_id":0,"load_on_initial":false}]}]}
    , .{});
    defer invalid.deinit();
    try std.testing.expectError(error.InvalidMissionGroup, R.parseAnchor(invalid.value, test_allocator));
}

test "SceneLifecycle Session1456 and1427 select completed main-mission phases and retain initial groups and facilities" {
    var arena = std.heap.ArenaAllocator.init(test_allocator);
    defer arena.deinit();
    const alloc = arena.allocator();
    try fixture(alloc);
    defer C.global_game_config_cache = undefined;
    var row = &C.global_game_config_cache.res_config.scene_config.items[0];
    var prop = row.props.items[0];
    prop.groupId = 47;
    prop.instId = 300001;
    try row.props.append(prop);
    row.client_only_groups = std.ArrayList(u32).init(alloc);
    try row.client_only_groups.?.appendSlice(&.{ 98, 777, 778 });
    row.mission_groups = std.ArrayList(R.MissionGroup).init(alloc);
    try row.mission_groups.?.appendSlice(&.{
        .{ .group_id = 47, .main_mission_id = 2, .load_on_initial = false },
        .{ .group_id = 98, .main_mission_id = 1, .load_on_initial = false },
        .{ .group_id = 777, .main_mission_id = 3, .load_on_initial = false },
        .{ .group_id = 778, .main_mission_id = 1, .load_on_initial = true },
    });
    C.global_game_config_cache.main_mission_config = .{ .main_mission_config = std.ArrayList(C.MiscConfig.MainMission).init(alloc) };
    try C.global_game_config_cache.main_mission_config.main_mission_config.append(.{ .main_mission_id = 1 });
    var context: u8 = 0;
    var kcp = try Kcp.init(test_allocator, 1, 2, &context, output);
    defer kcp.deinit();
    var session = Session.init(std.net.Address.initIp4(.{ 127, 0, 0, 1 }, 0), &kcp, test_allocator, test_allocator, &C.global_game_config_cache);
    try sceneLifecycleRequest(&session, .CmdGetCurSceneInfoCsReq, &.{});
    var parsed = (try Packet.parse(kcp.snd_queue.items[0].data, test_allocator)).?;
    defer parsed.packet.deinit();
    try std.testing.expectEqual(@as(u16, 1456), parsed.packet.cmd_id);
    var queried = try protocol.client.scene.GetCurSceneInfoScRsp.decode(parsed.packet.body, test_allocator);
    defer queried.deinit();
    try std.testing.expect(hasGroup(queried.scene.?, 47));
    try std.testing.expect(!hasGroup(queried.scene.?, 98));
    try std.testing.expect(hasGroup(queried.scene.?, 777));
    try std.testing.expect(hasGroup(queried.scene.?, 778));
    try std.testing.expect(hasGroup(queried.scene.?, 196));
    try C.global_game_config_cache.main_mission_config.main_mission_config.append(.{ .main_mission_id = 2 });
    const body = try (protocol.client.EnterSceneCsReq{
        .entry_id = 2050301,
        .teleport_id = 1029,
        .scene_identifier = .{ .floor_id = 20503001 },
    }).encode(test_allocator);
    defer test_allocator.free(body);
    try sceneLifecycleRequest(&session, .CmdEnterSceneCsReq, body);
    var entered_packet = (try Packet.parse(kcp.snd_queue.items[kcp.snd_queue.items.len - 1].data, test_allocator)).?;
    defer entered_packet.packet.deinit();
    try std.testing.expectEqual(@as(u16, 1427), entered_packet.packet.cmd_id);
    var entered = try protocol.client.scene.EnterSceneByServerScNotify.decode(entered_packet.packet.body, test_allocator);
    defer entered.deinit();
    try std.testing.expect(!hasGroup(entered.scene.?, 47));
    try std.testing.expect(!hasGroup(entered.scene.?, 98));
    try std.testing.expect(hasGroup(entered.scene.?, 777));
    try std.testing.expect(hasGroup(entered.scene.?, 778));
    try std.testing.expect(hasGroup(entered.scene.?, 196));
    for (entered.scene.?.custom_data_list.items) |saved| {
        try std.testing.expect(saved.group_id != 47 and saved.group_id != 98);
    }
    try std.testing.expectEqual(@as(usize, 2), row.props.items.len);
    try std.testing.expectEqual(@as(u32, 1029), row.teleports.items[0].teleportId);
}

test "SceneLifecycle actual resources retire mission phases including persistent triggers and keep resident facilities" {
    var arena = std.heap.ArenaAllocator.init(test_allocator);
    defer arena.deinit();
    const alloc = arena.allocator();
    try fixture(alloc);
    defer C.global_game_config_cache = undefined;
    var resource = try R.loadSceneConfig(test_allocator, "../resources/res.json");
    defer resource.deinit();
    var mains = try C.loadConfig(C.MiscConfig.MainMissionConfig, C.MiscConfig.parseMainMissionConfig, test_allocator, "../resources/MainMission.json");
    defer mains.deinit();
    C.global_game_config_cache.res_config = resource;
    C.global_game_config_cache.main_mission_config = mains;
    try C.global_game_config_cache.maze_config.maze_plane_config.append(.{
        .challenge_plane_id = 10501,
        .start_floor_id = 10501001,
        .world_id = 601,
        .floor_id_list = std.ArrayList(u32).init(alloc),
    });
    try C.global_game_config_cache.maze_config.maze_plane_config.append(.{
        .challenge_plane_id = 20223,
        .start_floor_id = 20223001,
        .world_id = 401,
        .floor_id_list = std.ArrayList(u32).init(alloc),
    });
    const cases = [_]struct { entry: u32, floor: u32, absent: []const u32, resident: ?u32 = null }{
        .{ .entry = 1050101, .floor = 10501001, .absent = &.{ 47, 98, 320, 322, 628 } },
        .{ .entry = 2054201, .floor = 20542001, .absent = &.{ 38, 39, 42, 43, 48 } },
        .{ .entry = 2022301, .floor = 20223001, .absent = &.{75}, .resident = 60 },
    };
    var builder = Manager.init(alloc);
    for (cases) |case| {
        const row = for (resource.scene_config.items) |row| {
            if (row.entryID == case.entry) break row;
        } else return error.MissingObservedScene;
        const built = try builder.createScene(row.planeID, case.floor, case.entry, row.teleports.items[0].teleportId);
        const rsp = try protocol.client.scene.query(alloc, built);
        const bytes = try rsp.encode(alloc);
        const decoded = try protocol.client.scene.GetCurSceneInfoScRsp.decode(bytes, alloc);
        for (case.absent) |id| try std.testing.expect(!hasGroup(decoded.scene.?, id));
        if (case.resident) |id| try std.testing.expect(hasGroup(decoded.scene.?, id));
        var actor_found = false;
        for (decoded.scene.?.entity_group_list.items) |group| {
            for (group.entity_list.items) |entity| if (entity.entity_id == decoded.scene.?.leader_entity_id) {
                actor_found = true;
            };
        }
        try std.testing.expect(actor_found);
        // Snapshot selection does not erase authored destinations from the resource.
        try std.testing.expect(row.teleports.items.len != 0);
    }
}
