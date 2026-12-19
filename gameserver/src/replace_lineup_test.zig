const std = @import("std");
const protocol = @import("protocol");
const Session = @import("Session.zig");
const Packet = @import("Packet.zig");
const Kcp = @import("Kcp.zig");
const State = @import("LineupState.zig");
const C = @import("manager/config_mgr.zig");
const service = @import("services/lineup.zig");
const LineupRuntime = @import("manager/lineup_mgr.zig");
const command_ids = @import("protocol").client.commands;
const ReplaceLineupWire = protocol.client.replace_lineup;
const test_allocator = std.testing.allocator;
// Independent Google protobuf fixtures, typed formal3 and assist4.
const request_bytes: []const u8 = &.{ 0x08, 0x03, 0x20, 0x14, 0x3a, 0x07, 0x28, 0x97, 0x0a, 0x48, 0x02, 0x50, 0x03, 0x3a, 0x08, 0x28, 0xe9, 0x07, 0x38, 0x89, 0x06, 0x50, 0x04, 0x48, 0x02, 0x50, 0x01, 0x58, 0x97, 0xa0, 0x01, 0x60, 0x01, 0x68, 0x11, 0x70, 0x01, 0x78, 0x01 };
const ack_bytes: []const u8 = &.{ 0x38, 0x03 };
const notify_bytes: []const u8 = &.{ 0x5a, 0x49, 0x08, 0x01, 0x12, 0x0f, 0x48, 0x69, 0x6d, 0x65, 0x6b, 0x6f, 0xe2, 0x80, 0xa2, 0x4e, 0x6f, 0x76, 0x61, 0x53, 0x52, 0x22, 0x12, 0x10, 0x90, 0x4e, 0x48, 0x02, 0x50, 0x03, 0x72, 0x06, 0x08, 0x90, 0x4e, 0x10, 0x90, 0x4e, 0x78, 0x97, 0x0a, 0x22, 0x10, 0x10, 0x90, 0x4e, 0x50, 0x04, 0x72, 0x06, 0x08, 0x90, 0x4e, 0x10, 0x90, 0x4e, 0x78, 0xe9, 0x07, 0x30, 0x02, 0x48, 0x11, 0x50, 0x05, 0x60, 0x05, 0x68, 0x97, 0xa0, 0x01, 0x70, 0x03, 0x78, 0x14 };
const query_bytes: []const u8 = &.{ 0x3a, 0x49, 0x08, 0x01, 0x12, 0x0f, 0x48, 0x69, 0x6d, 0x65, 0x6b, 0x6f, 0xe2, 0x80, 0xa2, 0x4e, 0x6f, 0x76, 0x61, 0x53, 0x52, 0x22, 0x12, 0x10, 0x90, 0x4e, 0x48, 0x02, 0x50, 0x03, 0x72, 0x06, 0x08, 0x90, 0x4e, 0x10, 0x90, 0x4e, 0x78, 0x97, 0x0a, 0x22, 0x10, 0x10, 0x90, 0x4e, 0x50, 0x04, 0x72, 0x06, 0x08, 0x90, 0x4e, 0x10, 0x90, 0x4e, 0x78, 0xe9, 0x07, 0x30, 0x02, 0x48, 0x11, 0x50, 0x05, 0x60, 0x05, 0x68, 0x97, 0xa0, 0x01, 0x70, 0x03, 0x78, 0x14 };
fn output(_: *anyopaque, _: []const u8) void {}
fn sessionFor(kcp: *Kcp, allocator: std.mem.Allocator) Session {
    var result = Session.init(std.net.Address.initIp4(.{ 127, 0, 0, 1 }, 0), kcp, allocator, allocator, &C.global_game_config_cache);
    var snapshot = protocol.client.assist.AssistInfo.init(allocator);
    snapshot.player_info = .{ .uid = 777 };
    snapshot.display_avatar = protocol.client.assist.DisplayAvatarDetailInfo.init(allocator);
    snapshot.display_avatar.?.avatar_id = 1001;
    result.assist_state.selected = snapshot;
    return result;
}
fn dispatch(session: *Session, command: protocol.CmdID, body: []const u8) !void {
    const frame = try Packet.encode(try command_ids.toWire(command), &.{}, @constCast(body), test_allocator);
    defer test_allocator.free(frame);
    try session.onMessage(frame);
}
fn queued(session: *Session, i: usize, command: protocol.CmdID) !Packet {
    var parsed = (try Packet.parse(session.kcp.snd_queue.items[i].data, test_allocator)).?;
    errdefer parsed.packet.deinit();
    try std.testing.expectEqual(try command_ids.toWire(command), parsed.packet.cmd_id);
    return parsed.packet;
}
fn fixture(allocator: std.mem.Allocator) !void {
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
    C.global_game_config_cache.maze_config = .{ .maze_plane_config = planes };
    C.global_game_config_cache.map_entrance_config = .{ .map_entrance_config = entrances };
    C.global_game_config_cache.saved_values_config = .{ .floor_saved_values = std.ArrayList(C.ResConfig.SavedValues).init(allocator) };
}
test "ExistingBusinessReplaceLineup queries preserve selection and ordinary relocation restores the regular party" {
    var arena = std.heap.ArenaAllocator.init(test_allocator);
    defer arena.deinit();
    try fixture(arena.allocator());
    defer C.global_game_config_cache = undefined;
    var ctx: u8 = 0;
    var kcp = try Kcp.init(test_allocator, 1, 2, &ctx, output);
    defer kcp.deinit();
    var session = sessionFor(&kcp, test_allocator);
    defer session.deinit();
    session.scene_state.active = true;
    try dispatch(&session, .CmdReplaceLineupCsReq, request_bytes);
    try std.testing.expectEqual(@as(usize, 2), kcp.snd_queue.items.len);
    var notify = try queued(&session, 0, .CmdSyncLineupNotify);
    defer notify.deinit();
    try std.testing.expectEqualSlices(u8, notify_bytes, notify.body);
    var ack = try queued(&session, 1, .CmdReplaceLineupScRsp);
    defer ack.deinit();
    try std.testing.expectEqualSlices(u8, ack_bytes, ack.body);
    const stored = session.lineup_state.current().?;
    try std.testing.expectEqual(@as(u32, 777), stored.find(0).?.assist_uid);
    try std.testing.expect(stored.has_assist and stored.NJIFBBAINEG and stored.GNBDLCDAMMB);
    try std.testing.expect(session.scene_state.active);
    try dispatch(&session, .CmdGetCurLineupDataCsReq, &.{});
    var query = try queued(&session, 2, .CmdGetCurLineupDataScRsp);
    defer query.deinit();
    try std.testing.expectEqualSlices(u8, query_bytes, query.body);
    // Choose actual slot0, not the first input item at slot2.
    try dispatch(&session, .CmdChangeLineupLeaderCsReq, &.{ 0x40, 0x00 });
    try std.testing.expectEqual(@as(u32, 0), session.lineup_state.current().?.leader_slot);
    try std.testing.expectEqual(@as(u32, 101001), session.scene_state.leader_entity_id);
    try dispatch(&session, .CmdGetCurLineupDataCsReq, &.{});
    var after = try queued(&session, 4, .CmdGetCurLineupDataScRsp);
    defer after.deinit();
    var lineup_query = try protocol.client.GetCurLineupDataScRsp.decode(after.body, test_allocator);
    defer lineup_query.deinit();
    try std.testing.expectEqual(@as(u32, 0), lineup_query.lineup.?.leader_slot);
    try std.testing.expectEqual(@as(u32, 3), lineup_query.lineup.?.index);
    try dispatch(&session, .CmdGetCurSceneInfoCsReq, &.{});
    var scene_packet = try queued(&session, 5, .CmdGetCurSceneInfoScRsp);
    defer scene_packet.deinit();
    var current = try protocol.client.scene.GetCurSceneInfoScRsp.decode(scene_packet.body, test_allocator);
    defer current.deinit();
    try expectActors(current.scene.?);
    var enter = protocol.client.EnterSceneCsReq{ .entry_id = 2054201, .teleport_id = 2054201, .scene_identifier = .{ .floor_id = 20542001 } };
    const body = try enter.encode(test_allocator);
    defer test_allocator.free(body);
    try dispatch(&session, .CmdEnterSceneCsReq, body);
    var scene_notify = try queued(&session, 7, .CmdEnterSceneByServerScNotify);
    defer scene_notify.deinit();
    var changed = try protocol.client.scene.EnterSceneByServerScNotify.decode(scene_notify.body, test_allocator);
    defer changed.deinit();
    // A real normal-world relocation restores the fixture's configured regular party.
    const regular = C.global_game_config_cache.game_config.avatar_config.items;
    try std.testing.expectEqual(@as(u32, 2054201), changed.scene.?.entry_id);
    try std.testing.expectEqual(@as(u32, 20542001), changed.scene.?.scene_identifier.?.floor_id);
    try std.testing.expectEqual(regular[0].id + 100000, changed.scene.?.leader_entity_id);
    try std.testing.expect(!changed.lineup.?.is_virtual);
    try std.testing.expectEqual(@as(u32, 0), changed.lineup.?.index);
    try std.testing.expectEqual(@as(u32, 0), changed.lineup.?.leader_slot);
    try std.testing.expectEqual(@as(u32, 0), changed.lineup.?.game_story_line_id);
    try std.testing.expectEqual(@as(i32, 0), @intFromEnum(changed.lineup.?.extra_lineup_type));
    try std.testing.expectEqual(regular.len, changed.lineup.?.avatar_list.items.len);
    var actor_count: usize = 0;
    for (changed.scene.?.entity_group_list.items) |group| for (group.entity_list.items) |entity| {
        const kind = entity.entity orelse continue;
        if (kind == .actor) actor_count += 1;
    };
    try std.testing.expectEqual(regular.len, actor_count);
    try std.testing.expect(State.ordinary(session.lineup_state.current().?.key));
    try dispatch(&session, .CmdGetCurLineupDataCsReq, &.{});
    var restored_packet = try queued(&session, 8, .CmdGetCurLineupDataScRsp);
    defer restored_packet.deinit();
    var restored = try protocol.client.GetCurLineupDataScRsp.decode(restored_packet.body, test_allocator);
    defer restored.deinit();
    try std.testing.expect(!restored.lineup.?.is_virtual);
    try std.testing.expectEqual(changed.lineup.?.index, restored.lineup.?.index);
    try std.testing.expectEqual(changed.lineup.?.leader_slot, restored.lineup.?.leader_slot);
    try std.testing.expectEqualDeep(changed.lineup.?.avatar_list.items, restored.lineup.?.avatar_list.items);
    for (regular, 0..) |expected, slot| {
        const avatar = changed.lineup.?.avatar_list.items[slot];
        try std.testing.expectEqual(expected.id, avatar.id);
        try std.testing.expectEqual(@as(u32, @intCast(slot)), avatar.slot);
        try std.testing.expectEqual(@as(i32, 3), @intFromEnum(avatar.avatar_type));
        var found = false;
        for (changed.scene.?.entity_group_list.items) |group| for (group.entity_list.items) |entity| {
            const kind = entity.entity orelse continue;
            if (kind != .actor or kind.actor.base_avatar_id != expected.id) continue;
            try std.testing.expectEqual(expected.id + 100000, entity.entity_id);
            try std.testing.expectEqual(@as(i32, 3), @intFromEnum(kind.actor.avatar_type));
            found = true;
        };
        try std.testing.expect(found);
    }
}
fn expectActors(scene: protocol.client.scene.SceneInfo) !void {
    try std.testing.expectEqual(@as(u32, 101001), scene.leader_entity_id);
    var count: usize = 0;
    for (scene.entity_group_list.items) |group| for (group.entity_list.items) |entity| {
        const kind = entity.entity orelse continue;
        if (kind != .actor) continue;
        count += 1;
        try std.testing.expect(kind.actor.base_avatar_id == 1001 or kind.actor.base_avatar_id == 1303);
        const typ: i32 = if (kind.actor.base_avatar_id == 1001) 4 else 3;
        try std.testing.expectEqual(typ, @intFromEnum(kind.actor.avatar_type));
        // Owner UID remains in LineupState; scene actor tag11 has no semantic proof.
    };
    try std.testing.expectEqual(@as(usize, 2), count);
}
test "ExistingBusinessReplaceLineup key isolates virtual extra type story and session" {
    var first: State = .{};
    defer first.deinit(test_allocator);
    var second: State = .{};
    defer second.deinit(test_allocator);
    var req = try ReplaceLineupWire.ReplaceLineupCsReq.decode(request_bytes, test_allocator);
    defer req.deinit();
    const original = try State.Entry.fromRequest(req);
    try first.prepare(test_allocator);
    first.commit(original);
    req.is_virtual = false;
    const physical = try State.Entry.fromRequest(req);
    try first.prepare(test_allocator);
    first.commit(physical);
    req.extra_lineup_type = @enumFromInt(0);
    const ordinary = try State.Entry.fromRequest(req);
    try first.prepare(test_allocator);
    first.commit(ordinary);
    req.game_story_line_id = 99;
    const story = try State.Entry.fromRequest(req);
    try first.prepare(test_allocator);
    first.commit(story);
    try std.testing.expectEqual(@as(u32, 4), first.entries.count());
    try std.testing.expectEqual(@as(i32, 20), first.entries.get(original.key).?.key.extra_lineup_type);
    try std.testing.expectEqual(@as(u32, 17), first.entries.get(ordinary.key).?.key.game_story_line_id);
    try std.testing.expect(second.current() == null);
    try second.prepare(test_allocator);
    second.commit(original);
    second.changeLeader(0);
    try std.testing.expectEqual(@as(u32, 2), first.entries.get(original.key).?.leader_slot);
    try std.testing.expectEqual(@as(u32, 0), second.current().?.leader_slot);
}

test "ExistingBusinessReplaceLineup invalid selection and malformed request preserve state" {
    var ctx: u8 = 0;
    var kcp = try Kcp.init(test_allocator, 1, 2, &ctx, output);
    defer kcp.deinit();
    var session = sessionFor(&kcp, test_allocator);
    defer session.deinit();
    var req = try ReplaceLineupWire.ReplaceLineupCsReq.decode(request_bytes, test_allocator);
    defer req.deinit();
    const baseline = try State.Entry.fromRequest(req);
    try session.lineup_state.prepare(test_allocator);
    session.lineup_state.commit(baseline);
    for (0..3) |kind| {
        req.lineup_slot_list.items[1].slot = if (kind == 0) 2 else if (kind == 1) 4 else 0;
        req.leader_slot = if (kind == 2) 1 else 2;
        const body = try req.encode(test_allocator);
        defer test_allocator.free(body);
        const packet = Packet{ .cmd_id = 704, .head = &.{}, .body = body, .allocator = test_allocator };
        if (service.onReplaceLineup(&session, &packet, test_allocator)) |_| return error.InvalidRequestAccepted else |_| {}
        try std.testing.expectEqual(@as(usize, 0), kcp.snd_queue.items.len);
        try std.testing.expectEqualDeep(baseline, session.lineup_state.current().?.*);
    }
    const empty = Packet{ .cmd_id = 704, .head = &.{}, .body = &.{}, .allocator = test_allocator };
    try std.testing.expectError(error.InvalidLineupSlot, service.onReplaceLineup(&session, &empty, test_allocator));
    const malformed = Packet{ .cmd_id = 704, .head = &.{}, .body = @constCast(@as([]const u8, &.{ 0x3a, 0x02, 0x28, 0x80 })), .allocator = test_allocator };
    if (service.onReplaceLineup(&session, &malformed, test_allocator)) |_| return error.MalformedRequestAccepted else |_| {}
    try std.testing.expectEqual(@as(usize, 0), kcp.snd_queue.items.len);
    try std.testing.expectEqualDeep(baseline, session.lineup_state.current().?.*);
}

test "OrdinaryLineup presets edit switch rename and reconnect preserve config" {
    const a = test_allocator;
    var arena = std.heap.ArenaAllocator.init(a);
    defer arena.deinit();
    try fixture(arena.allocator());
    defer C.global_game_config_cache = undefined;
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    // Ordinary lineup persistence must leave inventory and unrelated keys intact.
    try tmp.dir.writeFile(.{ .sub_path = "config.json", .data = "{\"inventory\":{\"marker\":7},\"scene_spawn\":{\"entry_id\":2054201}}" });
    const dir = try tmp.dir.realpathAlloc(a, ".");
    defer a.free(dir);
    const path = try std.fs.path.join(a, &.{ dir, "config.json" });
    defer a.free(path);
    var ctx: u8 = 0;
    var kcp = try Kcp.init(a, 1, 2, &ctx, output);
    defer kcp.deinit();
    var session = sessionFor(&kcp, a);
    defer session.deinit();
    session.player_config_path = path;
    try dispatch(&session, .CmdGetAllLineupDataCsReq, &.{});
    var list_packet = try queued(&session, 0, .CmdGetAllLineupDataScRsp);
    defer list_packet.deinit();
    var list = try protocol.client.lineup.GetAllLineupDataScRsp.decode(list_packet.body, a);
    defer list.deinit();
    try std.testing.expectEqual(@as(usize, 10), list.lineups.items.len);
    try std.testing.expectEqual(@as(u32, 0), list.current_index);
    var req = ReplaceLineupWire.ReplaceLineupCsReq.init(a);
    defer req.deinit();
    req.index = 1;
    req.leader_slot = 2;
    try req.lineup_slot_list.append(.{ .id = 1508, .slot = 0, .avatar_type = @enumFromInt(3) });
    try req.lineup_slot_list.append(.{ .id = 1509, .slot = 2, .avatar_type = @enumFromInt(3) });
    const body = try req.encode(a);
    defer a.free(body);
    try dispatch(&session, .CmdReplaceLineupCsReq, body);
    try std.testing.expectEqual(@as(u32, 0), session.lineup_state.current().?.key.index);
    // Independently encoded current wire764 index(tag8)=1.
    try dispatch(&session, .CmdSwitchLineupIndexCsReq, &.{ 0x40, 1 });
    var ack = try queued(&session, 4, .CmdSwitchLineupIndexScRsp);
    defer ack.deinit();
    try std.testing.expectEqualSlices(u8, &.{ 0x38, 1 }, ack.body);
    try std.testing.expectEqual(@as(u32, 101509), session.scene_state.leader_entity_id);
    // Legacy/default readers must consume the newly selected saved preset,
    // including its gap and leader, without committing a battle selection.
    var manager = LineupRuntime.LineupManager.init(a);
    const baseline = try manager.createLineup();
    defer baseline.deinit();
    try std.testing.expectEqual(@as(u32, 1), baseline.index);
    try std.testing.expectEqual(@as(u32, 2), baseline.leader_slot);
    try std.testing.expectEqual(@as(u32, 2), baseline.avatar_list.items[1].slot);
    var fresh: State = .{};
    defer fresh.deinit(a);
    try fresh.defaults(a, baseline);
    try std.testing.expectEqual(@as(u32, 1), fresh.regular_index);
    try std.testing.expectEqual(@as(u32, 1509), fresh.current().?.find(2).?.id);

    var rename = protocol.client.business_actions.SetLineupNameCsReq{ .KCIKBKIBOPB = 1, .IOGCODPGEEA = .{ .Const = "Saved team" } };
    const name_body = try rename.encode(a);
    defer a.free(name_body);
    try dispatch(&session, .CmdSetLineupNameCsReq, name_body);
    try dispatch(&session, .CmdChangeLineupLeaderCsReq, &.{ 0x40, 0 });
    const bytes = try tmp.dir.readFileAlloc(a, "config.json", 100000);
    defer a.free(bytes);
    const parsed = try std.json.parseFromSlice(std.json.Value, a, bytes, .{});
    defer parsed.deinit();
    try std.testing.expectEqual(@as(i64, 7), parsed.value.object.get("inventory").?.object.get("marker").?.integer);
    try std.testing.expectEqual(@as(i64, 2054201), parsed.value.object.get("scene_spawn").?.object.get("entry_id").?.integer);
    var restored: State = .{};
    defer restored.deinit(a);
    try restored.restore(a, parsed.value.object.get("lineups").?);
    const current = restored.current().?;
    try std.testing.expectEqual(@as(u32, 1), restored.regular_index);
    try std.testing.expectEqual(@as(u32, 0), current.leader_slot);
    try std.testing.expectEqual(@as(u32, 1509), current.find(2).?.id);
    try std.testing.expectEqualStrings("Saved team", current.name[0..current.name_len]);
    const cached = try manager.createLineup();
    defer cached.deinit();
    try std.testing.expectEqualStrings("Saved team", cached.name.getSlice());
    try std.testing.expectEqual(@as(u32, 0), cached.leader_slot);
}
