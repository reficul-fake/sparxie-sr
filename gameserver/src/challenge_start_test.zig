const std = @import("std");
const protocol = @import("protocol");
const Session = @import("Session.zig");
const Packet = @import("Packet.zig");
const Kcp = @import("Kcp.zig");
const C = @import("manager/config_mgr.zig");
const Logic = @import("utils/logic.zig");
const challenge = @import("services/challenge.zig");
const ChallengeWire = protocol.client.challenge;
const test_allocator = std.testing.allocator;
// Independent Google descriptor bytes, formal tags and native sender argument order.
const typed_request = &.{ 0x18, 0x91, 0x4e, 0x42, 0x05, 0x38, 0xe5, 0x0b, 0x68, 0x03, 0x5a, 0x05, 0x38, 0xe4, 0x0b, 0x68, 0x03, 0x5a, 0x05, 0x38, 0xe5, 0x0b, 0x68, 0x03 };
const packed_request = &.{ 0x18, 0x91, 0x4e, 0x2a, 0x04, 0xe4, 0x0b, 0xe5, 0x0b, 0x62, 0x02, 0xe5, 0x0b };
const story_request = &.{ 0x18, 0xa1, 0x9c, 0x01, 0x42, 0x05, 0x38, 0xe5, 0x0b, 0x68, 0x03, 0x5a, 0x05, 0x38, 0xe4, 0x0b, 0x68, 0x03, 0x5a, 0x05, 0x38, 0xe5, 0x0b, 0x68, 0x03, 0x72, 0x06, 0x6a, 0x04, 0x38, 0x58, 0x68, 0x4d };
const boss_request = &.{ 0x18, 0xb1, 0xea, 0x01, 0x42, 0x05, 0x38, 0xe5, 0x0b, 0x68, 0x03, 0x5a, 0x05, 0x38, 0xe4, 0x0b, 0x68, 0x03, 0x5a, 0x05, 0x38, 0xe5, 0x0b, 0x68, 0x03, 0x72, 0x06, 0x2a, 0x04, 0x08, 0x58, 0x28, 0x4d };

fn list(allocator: std.mem.Allocator, values: []const u32) !std.ArrayList(u32) {
    var result = std.ArrayList(u32).init(allocator);
    errdefer result.deinit();
    try result.appendSlice(values);
    return result;
}
fn fixture(allocator: std.mem.Allocator) !void {
    try @import("business_proxy_test.zig").fixture(allocator);
    var rows = std.ArrayList(C.ChallengeConfig.ChallengeConfig).init(allocator);
    for ([_]u32{ 10001, 20001, 30001 }) |id| try rows.append(.{
        .id = id,
        .group_id = 1,
        .floor = 1,
        .npc_monster_id_list1 = try list(allocator, &.{2001}),
        .npc_monster_id_list2 = try list(allocator, &.{2002}),
        .event_id_list1 = try list(allocator, &.{3001}),
        .event_id_list2 = try list(allocator, &.{3002}),
        .map_entrance_id = 2050301,
        .map_entrance_id2 = 2054201,
        .maze_group_id1 = 196,
        .maze_group_id2 = 197,
        .maze_buff_id = 55,
    });
    C.global_game_config_cache.challenge_maze_config = .{ .challenge_config = rows };
    var anchors = std.ArrayList(C.ResConfig.AnchorConfig).init(allocator);
    for (C.global_game_config_cache.maze_config.maze_plane_config.items, [_]u32{ 2050301, 2054201 }) |*plane, entry| {
        try plane.floor_id_list.append(plane.start_floor_id);
        var points = std.ArrayList(C.ResConfig.Anchor).init(allocator);
        try points.append(.{ .id = 1, .pos = .{ .x = 10, .y = 80, .z = 70 }, .rot = .{ .x = 0, .y = 11, .z = 0 } });
        try anchors.append(.{ .entryID = entry, .anchor = points });
    }
    C.global_game_config_cache.anchor_config = .{ .anchor_config = anchors };
}
fn output(_: *anyopaque, _: []const u8) void {}
fn sessionFor(kcp: *Kcp) Session {
    return Session.init(std.net.Address.initIp4(.{ 127, 0, 0, 1 }, 0), kcp, test_allocator, test_allocator, &C.global_game_config_cache);
}
fn invoke(session: *Session, body: []const u8) !void {
    const packet = Packet{ .cmd_id = 1705, .head = &.{}, .body = @constCast(body), .allocator = test_allocator };
    try challenge.onStartChallenge(session, &packet, test_allocator);
}
fn run(body: []const u8, first: bool, custom: bool, cid: u32, buff: []const u32) !void {
    var arena = std.heap.ArenaAllocator.init(test_allocator);
    defer arena.deinit();
    try fixture(arena.allocator());
    defer C.global_game_config_cache = undefined;
    Logic.CustomMode().SelectCustomNode(if (first) 1 else 2);
    defer Logic.CustomMode().SelectCustomNode(1);
    Logic.CustomMode().SetCustomMode(custom);
    defer Logic.CustomMode().SetCustomMode(false);
    const old_cid = Logic.CustomMode().GetCustomChallengeID();
    const old_buff = Logic.CustomMode().GetCustomBuffID();
    defer Logic.CustomMode().SetCustomChallengeID(old_cid);
    defer Logic.CustomMode().SetCustomBuffID(old_buff);
    if (custom) {
        Logic.CustomMode().SetCustomChallengeID(cid);
        Logic.CustomMode().SetCustomBuffID(99);
    }
    Logic.Challenge().resetChallengeState();
    defer Logic.Challenge().resetChallengeState();
    try Logic.Challenge().AddAvatar(&.{9999});
    try Logic.Challenge().AddBlessing(&.{999});
    var ctx: u8 = 0;
    var kcp = try Kcp.init(test_allocator, 1, 2, &ctx, output);
    defer kcp.deinit();
    var session = sessionFor(&kcp);
    const frame = try Packet.encode(1705, &.{}, @constCast(body), test_allocator);
    defer test_allocator.free(frame);
    try session.onMessage(frame);
    const avs: []const u32 = if (first) &.{ 1508, 1509 } else &.{1509};
    try std.testing.expectEqual(avs.len + 1, kcp.snd_queue.items.len);
    var reply = (try Packet.parse(kcp.snd_queue.items[0].data, test_allocator)).?;
    defer reply.packet.deinit();
    try std.testing.expectEqual(@as(u16, 1775), reply.packet.cmd_id);
    var rsp = try ChallengeWire.StartChallengeScRsp.decode(reply.packet.body, test_allocator);
    defer rsp.deinit();
    const cur = rsp.cur_challenge.?;
    const src = rsp.scene.?;
    try std.testing.expectEqual(cid, cur.challenge_id);
    try std.testing.expectEqual(@as(i32, 1), @intFromEnum(cur.status));
    try std.testing.expectEqual(@as(i32, if (first) 1 else 3), @intFromEnum(cur.extra_lineup_type));
    try std.testing.expectEqual(@as(u32, if (first) 2050301 else 2054201), src.entry_id);
    try std.testing.expectEqual(@as(u32, if (first) 20503001 else 20542001), src.scene_identifier.?.floor_id);
    try std.testing.expectEqual(@as(u32, 601), src.world_id);
    try std.testing.expectEqual(avs[0] + 100000, src.leader_entity_id);
    try std.testing.expectEqual(@as(usize, 1), rsp.lineup_list.items.len);
    const lineup = rsp.lineup_list.items[0];
    try std.testing.expectEqual(avs.len, lineup.avatar_list.items.len);
    for (avs, lineup.avatar_list.items, src.entity_group_list.items[0].entity_list.items) |id, avatar, entity| {
        try std.testing.expectEqual(id, avatar.id);
        try std.testing.expectEqual(id, entity.entity.?.actor.base_avatar_id);
    }
    if (cid > 20000 and cid < 30000) {
        try std.testing.expectEqualSlices(u32, buff, cur.stage_info.?.mode.?.story.buff_list.items);
        try std.testing.expectEqual(@as(u32, 40000), cur.score_first);
    } else if (cid > 30000) {
        try std.testing.expectEqualSlices(u32, buff, cur.stage_info.?.mode.?.boss.buff_list.items);
        try std.testing.expectEqual(@as(u32, 1), cur.stage_info.?.mode.?.boss.OMKCOMCNOFP);
    } else try std.testing.expect(cur.stage_info == null);
    for (kcp.snd_queue.items[1..]) |queued| {
        var parsed = (try Packet.parse(queued.data, test_allocator)).?;
        defer parsed.packet.deinit();
        try std.testing.expectEqual(@as(u16, 1442), parsed.packet.cmd_id);
        var move = try protocol.client.scene.SceneEntityMoveScNotify.decode(parsed.packet.body, test_allocator);
        defer move.deinit();
        try std.testing.expectEqual(src.entry_id, move.entry_id);
        try std.testing.expectEqual(@as(i32, 10), move.motion.?.pos.?.x);
        try std.testing.expectEqual(@as(i32, 11), move.motion.?.rot.?.y);
    }
    try std.testing.expect(Logic.Challenge().ChallengeMode());
    try std.testing.expectEqualSlices(u32, avs, Logic.Challenge().GetAvatarIDs().items);
    try std.testing.expectEqualSlices(u32, buff, Logic.Challenge().GetChallengeBlessingID());
}
test "ExistingBusinessStartChallenge typed and packed routes preserve node lineup and reply before moves" {
    try run(typed_request, true, false, 10001, &.{});
    try run(packed_request, false, false, 10001, &.{});
}
test "ExistingBusinessStartChallenge story boss and custom branches retain selected buff policy" {
    try run(story_request, false, false, 20001, &.{ 55, 88 });
    try run(boss_request, true, false, 30001, &.{ 77, 55 });
    try run(typed_request, false, true, 20001, &.{ 55, 99 });
}
test "ExistingBusinessStartChallenge invalid body lineup buff and scene config never publish success" {
    var arena = std.heap.ArenaAllocator.init(test_allocator);
    defer arena.deinit();
    try fixture(arena.allocator());
    defer C.global_game_config_cache = undefined;
    Logic.CustomMode().SelectCustomNode(1);
    Logic.CustomMode().SetCustomMode(false);
    Logic.Challenge().resetChallengeState();
    defer Logic.Challenge().resetChallengeState();
    try Logic.Challenge().AddAvatar(&.{1508});
    Logic.Challenge().SetChallenge();
    var ctx: u8 = 0;
    var kcp = try Kcp.init(test_allocator, 1, 2, &ctx, output);
    defer kcp.deinit();
    var session = sessionFor(&kcp);
    if (invoke(&session, &.{ 0x5a, 0x04, 0x80 })) |_| return error.MalformedRequestAccepted else |_| {}
    try std.testing.expectError(error.EmptyChallengeLineup, invoke(&session, &.{ 0x18, 0x91, 0x4e }));
    var req = try ChallengeWire.StartChallengeCsReq.decode(typed_request, test_allocator);
    defer req.deinit();
    req.challenge_id = 20001;
    var bytes = try req.encode(test_allocator);
    defer test_allocator.free(bytes);
    try std.testing.expectError(error.MissingChallengeBuff, invoke(&session, bytes));
    test_allocator.free(bytes);
    req.stage_info = .{ .mode = .{ .boss = .{ .JKEOJBIKIKE = 77 } } };
    bytes = try req.encode(test_allocator);
    try std.testing.expectError(error.WrongChallengeBuffMode, invoke(&session, bytes));
    req.avatar_lineup_first.items[0].avatar_type = @enumFromInt(9);
    try std.testing.expectError(error.UnsupportedChallengeAvatarType, @import("protocol").client.challenge.selectedLineup(req, test_allocator, true));
    req.avatar_lineup_first.items[0].avatar_type = @enumFromInt(3);
    try req.first_lineup.append(1508);
    try std.testing.expectError(error.AmbiguousChallengeLineup, @import("protocol").client.challenge.selectedLineup(req, test_allocator, true));
    C.global_game_config_cache.challenge_maze_config.challenge_config.items[0].npc_monster_id_list1.clearRetainingCapacity();
    try std.testing.expectError(error.MissingChallengeSceneConfig, invoke(&session, typed_request));
    try std.testing.expectEqual(@as(usize, 0), kcp.snd_queue.items.len);
    try std.testing.expect(Logic.Challenge().ChallengeMode());
    try std.testing.expectEqualSlices(u32, &.{1508}, Logic.Challenge().GetAvatarIDs().items);
}

const TestWire = protocol.client;
const curChallengeQ = TestWire.cur_challenge;
const Response = TestWire.GetCurChallengeScRsp;
const command_ids = @import("protocol").client.commands;

// Independent Google descriptor fixtures; formal proto SHA-256:
// fa8893fa0816203a74daef2d1e73bd18d6095518a9c55bc916d3cfa254dfbb42.
const MEMORY = &[_]u8{ 0x5a, 0x0f, 0x18, 0x01, 0x28, 0x04, 0x30, 0x11, 0x50, 0x01, 0x68, 0x91, 0x4e, 0x70, 0x02, 0x78, 0x17, 0x72, 0x07, 0x12, 0x03, 0x63, 0x75, 0x72, 0x78, 0x02 };
const STORY = &[_]u8{ 0x5a, 0x1c, 0x18, 0x01, 0x28, 0x04, 0x30, 0x11, 0x4a, 0x0a, 0x62, 0x08, 0x1a, 0x06, 0x85, 0x07, 0x86, 0x07, 0x85, 0x07, 0x50, 0x01, 0x68, 0xa1, 0x9c, 0x01, 0x70, 0x02, 0x78, 0x17, 0x72, 0x07, 0x12, 0x03, 0x63, 0x75, 0x72, 0x78, 0x02 };
const BOSS = &[_]u8{ 0x5a, 0x1c, 0x18, 0x01, 0x28, 0x04, 0x30, 0x11, 0x4a, 0x0a, 0x2a, 0x08, 0x42, 0x04, 0x89, 0x07, 0x8a, 0x07, 0x78, 0x01, 0x50, 0x01, 0x68, 0xb1, 0xea, 0x01, 0x70, 0x02, 0x78, 0x17, 0x72, 0x07, 0x12, 0x03, 0x63, 0x75, 0x72, 0x78, 0x02 };

fn expectEncoding(a: std.mem.Allocator, value: anytype, expected: []const u8) !void {
    const bytes = try value.encode(a);
    defer a.free(bytes);
    try std.testing.expectEqualSlices(u8, expected, bytes);
}

// The source arena ends before callers inspect or encode the target response.
fn makeOwned(a: std.mem.Allocator, mode: u8, with_avatar: bool) !Response {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const sa = arena.allocator();
    var cur = protocol.CurChallenge.init(sa);
    cur.challenge_id = switch (mode) {
        0 => 10001,
        1 => 20001,
        else => 30001,
    };
    cur.status = @enumFromInt(@intFromEnum(protocol.ChallengeStatus.CHALLENGE_DOING));
    cur.extra_lineup_type = @enumFromInt(2);
    cur.score_first = 17;
    cur.score_second = 23;
    cur.turn_cost = 4;
    cur.dead_avatar_num = 1;
    if (mode == 1) {
        var story = protocol.ChallengeStoryBuffList.init(sa);
        try story.buff_list.appendSlice(&.{ 901, 902, 901 });
        cur.stage_info = .{ .mode = .{ .story = story } };
    } else if (mode == 2) {
        var boss = protocol.ChallengeBossBuffList.init(sa);
        try boss.buff_list.appendSlice(&.{ 905, 906 });
        boss.OMKCOMCNOFP = 1;
        cur.stage_info = .{ .mode = .{ .boss = boss } };
    }
    var line = protocol.LineupInfo.init(sa);
    line.name = try protocol.ManagedString.copy("cur", sa);
    line.extra_lineup_type = @enumFromInt(2);
    if (with_avatar) {
        try line.avatar_list.append(.{
            .id = 1308,
            .slot = 1,
            .hp = 9000,
            .sp_bar = .{ .cur_sp = 17, .max_sp = 120 },
        });
        return curChallengeQ.response(a, cur, &.{ line, line });
    }
    return curChallengeQ.response(a, cur, &.{line});
}

test "CurrentChallenge three modes match independent descriptor bytes after source release" {
    const a = std.testing.allocator;
    inline for (.{ .{ @as(u8, 0), MEMORY }, .{ @as(u8, 1), STORY }, .{ @as(u8, 2), BOSS } }) |sample| {
        var rsp = try makeOwned(a, sample[0], false);
        defer rsp.deinit();
        try expectEncoding(a, rsp, sample[1]);
        var decoded = try Response.decode(sample[1], a);
        defer decoded.deinit();
        try expectEncoding(a, decoded, sample[1]);
        try std.testing.expectEqual(@as(u32, 17), decoded.cur_challenge.?.score_first);
        try std.testing.expectEqual(@as(u32, 23), decoded.cur_challenge.?.score_second);
    }
}

test "CurrentChallenge retains owned lineup copies nested avatars buff order and duplicates" {
    const a = std.testing.allocator;
    var rsp = try makeOwned(a, 1, true);
    defer rsp.deinit();
    try std.testing.expectEqual(@as(usize, 2), rsp.lineup_list.items.len);
    for (rsp.lineup_list.items) |line| {
        try std.testing.expectEqualStrings("cur", line.name.getSlice());
        try std.testing.expectEqual(@as(u32, 1308), line.avatar_list.items[0].id);
        try std.testing.expectEqual(@as(u32, 17), line.avatar_list.items[0].sp_bar.?.cur_sp);
    }
    try std.testing.expect(rsp.lineup_list.items[0].avatar_list.items.ptr != rsp.lineup_list.items[1].avatar_list.items.ptr);
    try std.testing.expectEqualSlices(u32, &.{ 901, 902, 901 }, rsp.cur_challenge.?.stage_info.?.mode.?.story.buff_list.items);
    const bytes = try rsp.encode(a);
    defer a.free(bytes);
    var decoded = try Response.decode(bytes, a);
    defer decoded.deinit();
    try std.testing.expectEqual(@as(usize, 2), decoded.lineup_list.items.len);
}

test "CurrentChallenge preserves absent empty container and empty mode presence" {
    const a = std.testing.allocator;
    var empty = try curChallengeQ.response(a, null, &.{});
    defer empty.deinit();
    try expectEncoding(a, empty, &.{});
    var source = protocol.CurChallenge.init(a);
    defer source.deinit();
    var present = try curChallengeQ.response(a, source, &.{});
    defer present.deinit();
    try expectEncoding(a, present, &.{ 0x5a, 0x00 });
    source.stage_info = protocol.ChallengeCurBuffInfo.init(a);
    var stage = try source.dupe(a);
    defer stage.deinit();
    try expectEncoding(a, stage, &.{ 0x4a, 0x00 });
    source.stage_info.?.mode = .{ .story = protocol.ChallengeStoryBuffList.init(a) };
    var story = try source.dupe(a);
    defer story.deinit();
    try expectEncoding(a, story.stage_info.?, &.{ 0x62, 0x00 });
    var boss = try curChallengeQ.CurrentBuffInfo.decode(&.{ 0x62, 0x00, 0x2a, 0x00 }, a);
    defer boss.deinit();
    try std.testing.expect(boss.mode.? == .boss);
    try expectEncoding(a, boss, &.{ 0x2a, 0x00 });
}

const SceneManager = @import("manager/scene_mgr.zig");

const scene = protocol.client.scene;

const peakStartBoss_request = &.{ 0x2a, 0x04, 0xe4, 0x0b, 0xe5, 0x0b, 0x38, 0x4d, 0x68, 0x65 };
const saved_request = &.{ 0x68, 0x66 };
const missing_request = &.{ 0x2a, 0x02, 0xe4, 0x0b, 0x68, 0xe7, 0x07 };
const empty_request = &.{ 0x68, 0xe7, 0x07 };
const move_bytes = &.{ 0x12, 0x0e, 0x0a, 0x02, 0x10, 0x16, 0x12, 0x08, 0x08, 0x14, 0x10, 0xa0, 0x01, 0x18, 0x8c, 0x01, 0x58, 0xfd, 0x91, 0x7d };

fn peakStartFixture(allocator: std.mem.Allocator) !void {
    try @import("business_proxy_test.zig").fixture(allocator);
    var peaks = std.ArrayList(C.ChallengeConfig.ChallengePeak).init(allocator);
    for ([_]u32{ 101, 102 }) |id| try peaks.append(.{
        .id = id,
        .maze_group_id = 196,
        .map_entrance_id = 2050301,
        .npc_monster_id_list = try list(allocator, &.{2001}),
        .event_id_list = try list(allocator, &.{3001}),
        .tag_list = try list(allocator, &.{55}),
    });
    C.global_game_config_cache.challenge_peak_config = .{ .challenge_peak = peaks };
    var bosses = std.ArrayList(C.ChallengeConfig.ChallengePeakBoss).init(allocator);
    try bosses.append(.{ .id = 101, .hard_tag_list = try list(allocator, &.{66}), .buff_list = try list(allocator, &.{77}) });
    C.global_game_config_cache.challenge_peak_boss_config = .{ .challenge_peak_boss_config = bosses };
    var anchors = std.ArrayList(C.ResConfig.AnchorConfig).init(allocator);
    var points = std.ArrayList(C.ResConfig.Anchor).init(allocator);
    try points.append(.{ .id = 1, .pos = .{ .x = 10, .y = 80, .z = 70 }, .rot = .{ .x = 0, .y = 11, .z = 0 } });
    try anchors.append(.{ .entryID = 2050301, .anchor = points });
    C.global_game_config_cache.anchor_config = .{ .anchor_config = anchors };
    try C.global_game_config_cache.res_config.scene_config.items[0].monsters.append(.{
        .groupId = 196,
        .instId = 22,
        .monsterId = 2001,
        .eventId = 3001,
        .pos = .{ .x = 20, .y = 30, .z = 40 },
        .rot = .{ .x = 0, .y = 0, .z = 0 },
    });
}

fn sendBody(session: *Session, body: []const u8) !void {
    const frame = try Packet.encode(8920, &.{}, @constCast(body), test_allocator);
    defer test_allocator.free(frame);
    try session.onMessage(frame);
}
fn invokeHandler(session: *Session, body: []const u8) !void {
    const packet = Packet{ .cmd_id = 8920, .head = &.{}, .body = @constCast(body), .allocator = test_allocator };
    try @import("services/challenge.zig").onStartChallengePeak(session, &packet, test_allocator);
}

fn expectBundle(kcp: *Kcp, avatars: []const u32) !void {
    try std.testing.expectEqual(avatars.len + 2, kcp.snd_queue.items.len);
    var first = (try Packet.parse(kcp.snd_queue.items[0].data, test_allocator)).?;
    defer first.packet.deinit();
    try std.testing.expectEqual(@as(u16, 1427), first.packet.cmd_id);
    var notify = try scene.EnterSceneByServerScNotify.decode(first.packet.body, test_allocator);
    defer notify.deinit();
    const current = notify.scene.?;
    try std.testing.expectEqual(@as(u32, 2050301), current.entry_id);
    try std.testing.expectEqual(@as(u32, 20503001), current.scene_identifier.?.floor_id);
    try std.testing.expectEqual(avatars[0] + 100000, current.leader_entity_id);
    try std.testing.expectEqual(avatars.len, notify.lineup.?.avatar_list.items.len);
    try std.testing.expectEqual(avatars.len, current.entity_group_list.items[0].entity_list.items.len);
    for (avatars, notify.lineup.?.avatar_list.items, current.entity_group_list.items[0].entity_list.items) |id, avatar, entity| {
        try std.testing.expectEqual(id, avatar.id);
        try std.testing.expectEqual(id + 100000, entity.entity_id);
        try std.testing.expectEqual(id, entity.entity.?.actor.base_avatar_id);
    }
    try std.testing.expect(current.entity_group_list.items.len > 1);
    for (kcp.snd_queue.items[1 .. 1 + avatars.len]) |queued| {
        var packet = (try Packet.parse(queued.data, test_allocator)).?;
        defer packet.packet.deinit();
        try std.testing.expectEqual(@as(u16, 1442), packet.packet.cmd_id);
        try std.testing.expectEqualSlices(u8, move_bytes, packet.packet.body);
    }
    var last = (try Packet.parse(kcp.snd_queue.items[kcp.snd_queue.items.len - 1].data, test_allocator)).?;
    defer last.packet.deinit();
    try std.testing.expectEqual(@as(u16, 8931), last.packet.cmd_id);
    try std.testing.expectEqual(@as(usize, 0), last.packet.body.len);
    try std.testing.expect(Logic.Challenge().ChallengeMode());
}
test "ExistingBusinessStartPeak boss enters scene then moves then replies without stale avatars" {
    var arena = std.heap.ArenaAllocator.init(test_allocator);
    defer arena.deinit();
    try peakStartFixture(arena.allocator());
    defer C.global_game_config_cache = undefined;
    Logic.Challenge().resetChallengeState();
    defer Logic.Challenge().resetChallengeState();
    defer Logic.Challenge().SetChallengePeakHard(true);
    Logic.Challenge().SetChallengePeakHard(true);
    try Logic.Challenge().AddAvatar(&.{9999});
    try Logic.Challenge().AddBlessing(&.{999});
    var ctx: u8 = 0;
    var kcp = try Kcp.init(test_allocator, 1, 2, &ctx, output);
    defer kcp.deinit();
    var session = sessionFor(&kcp);
    try sendBody(&session, peakStartBoss_request);
    try expectBundle(&kcp, &.{ 1508, 1509 });
    try std.testing.expectEqualSlices(u32, &.{ 77, 66 }, Logic.Challenge().GetChallengeBlessingID());
    try std.testing.expectEqual(@as(u32, 3002), Logic.Challenge().GetPeakSceneIDs()[4]);
}
test "ExistingBusinessStartPeak saved Monster lineup and repeat entry preserve one active lineup" {
    var arena = std.heap.ArenaAllocator.init(test_allocator);
    defer arena.deinit();
    try peakStartFixture(arena.allocator());
    defer C.global_game_config_cache = undefined;
    Logic.Challenge().resetChallengeState();
    defer Logic.Challenge().resetChallengeState();
    try Logic.Challenge().SavePeakLineup(102, &.{1509});
    var ctx: u8 = 0;
    var kcp = try Kcp.init(test_allocator, 1, 2, &ctx, output);
    defer kcp.deinit();
    var session = sessionFor(&kcp);
    try sendBody(&session, saved_request);
    try expectBundle(&kcp, &.{1509});
    try std.testing.expectEqualSlices(u32, &.{55}, Logic.Challenge().GetChallengeBlessingID());
    try std.testing.expectEqual(@as(u32, 3001), Logic.Challenge().GetPeakSceneIDs()[4]);
    // A separate queue verifies a second complete operation, without retaining sent packets.
    var again = try Kcp.init(test_allocator, 3, 4, &ctx, output);
    defer again.deinit();
    var next = sessionFor(&again);
    try sendBody(&next, saved_request);
    try expectBundle(&again, &.{1509});
    try std.testing.expectEqualSlices(u32, &.{1509}, Logic.Challenge().GetAvatarIDs().items);
    try std.testing.expectEqualSlices(u32, &.{55}, Logic.Challenge().GetChallengeBlessingID());
}
test "ExistingBusinessStartPeak empty lineup missing peak and missing entrance never publish success" {
    var arena = std.heap.ArenaAllocator.init(test_allocator);
    defer arena.deinit();
    try peakStartFixture(arena.allocator());
    defer C.global_game_config_cache = undefined;
    Logic.Challenge().resetChallengeState();
    defer Logic.Challenge().resetChallengeState();
    var ctx: u8 = 0;
    var kcp = try Kcp.init(test_allocator, 1, 2, &ctx, output);
    defer kcp.deinit();
    var session = sessionFor(&kcp);
    try std.testing.expectError(error.EmptyChallengeLineup, invokeHandler(&session, empty_request));
    try std.testing.expectError(error.MissingChallengeSceneConfig, invokeHandler(&session, missing_request));
    C.global_game_config_cache.challenge_peak_config.challenge_peak.items[0].map_entrance_id = 999;
    try std.testing.expectError(error.MissingChallengeSceneConfig, invokeHandler(&session, peakStartBoss_request));
    try std.testing.expectEqual(@as(usize, 0), kcp.snd_queue.items.len);
    try std.testing.expect(!Logic.Challenge().ChallengeMode());
    try std.testing.expectEqual(@as(usize, 0), Logic.Challenge().GetAvatarIDs().items.len);
}
fn makeSource(allocator: std.mem.Allocator) !protocol.SceneInfo {
    var source = protocol.SceneInfo.init(allocator);
    source.entry_id = 2050301;
    source.scene_identifier = .{ .floor_id = 20503001 };
    source.leader_entity_id = 101508;
    var group = protocol.SceneEntityGroupInfo.init(allocator);
    try group.entity_list.append(.{ .entity_id = 101508, .entity = .{ .actor = .{ .base_avatar_id = 1508, .avatar_type = @enumFromInt(3) } } });
    try source.entity_group_list.append(group);
    return source;
}

test "ExistingBusinessStartPeak projection owns scene lineup and independent move payload" {
    var bundle: ChallengeWire.PeakStartMessages = undefined;
    {
        var arena = std.heap.ArenaAllocator.init(test_allocator);
        defer arena.deinit();
        var src = try makeSource(arena.allocator());
        var lineup = protocol.LineupInfo.init(arena.allocator());
        try lineup.avatar_list.append(.{ .id = 1508 });
        bundle = try ChallengeWire.peakStartMessages(test_allocator, src, lineup, .{ .pos = .{ .x = 10, .y = 80, .z = 70 }, .rot = .{ .y = 11 } });
        src.entity_group_list.items[0].entity_list.items[0].entity.?.actor.base_avatar_id = 9999;
    }
    defer bundle.deinit();
    try std.testing.expectEqual(@as(u32, 1508), bundle.notify.scene.?.entity_group_list.items[0].entity_list.items[0].entity.?.actor.base_avatar_id);
    const bytes = try bundle.moves.items[0].encode(test_allocator);
    defer test_allocator.free(bytes);
    try std.testing.expectEqualSlices(u8, move_bytes, bytes);
    const reply = try (ChallengeWire.StartChallengePeakScRsp{}).encode(test_allocator);
    defer test_allocator.free(reply);
    try std.testing.expectEqual(@as(usize, 0), reply.len);
}

test "ExistingBusinessStartPeak builder rejects empty lineup and normalizes leader path ID" {
    var arena = std.heap.ArenaAllocator.init(test_allocator);
    defer arena.deinit();
    try peakStartFixture(arena.allocator());
    defer C.global_game_config_cache = undefined;
    var builder = SceneManager.ChallengeSceneManager.init(arena.allocator());
    var avatars = std.ArrayList(u32).init(arena.allocator());
    try std.testing.expectError(error.EmptyChallengeLineup, builder.createPeakScene(avatars, 20503, 20503001, 2050301, 2001, 3001, 196));
    try avatars.append(8002);
    const src = try builder.createPeakScene(avatars, 20503, 20503001, 2050301, 2001, 3001, 196);
    var converted = try src.dupe(test_allocator);
    defer converted.deinit();
    try std.testing.expectEqual(converted.entity_group_list.items[0].entity_list.items[0].entity_id, converted.leader_entity_id);
}

// Encoded independently with the formal same-version Google descriptor.
const populated = &.{ 0x8, 0xf2, 0xab, 0x1, 0x7a, 0x10, 0x22, 0x5, 0x38, 0xe4, 0xb, 0x68, 0x3, 0x22, 0x5, 0x38, 0xe5, 0xb, 0x68, 0x3, 0x30, 0xb, 0x7a, 0x9, 0x22, 0x5, 0x38, 0xe6, 0xb, 0x68, 0x3, 0x30, 0x16, 0x7a, 0x9, 0x22, 0x5, 0x38, 0xe5, 0xb, 0x68, 0x3, 0x30, 0x21 };
const empty_third_stage = &.{ 0x8, 0xf2, 0xab, 0x1, 0x7a, 0x10, 0x22, 0x5, 0x38, 0xe4, 0xb, 0x68, 0x3, 0x22, 0x5, 0x38, 0xe5, 0xb, 0x68, 0x3, 0x30, 0xb, 0x7a, 0x9, 0x22, 0x5, 0x38, 0xe6, 0xb, 0x68, 0x3, 0x30, 0x16, 0x7a, 0x2, 0x30, 0x21 };
const clear_stages = &.{ 0x8, 0xf2, 0xab, 0x1 };
const nonzero_response = &.{ 0x8, 0x7f };

fn setTierceLineupInvoke(session: *Session, body: []const u8) !void {
    const packet = Packet{ .cmd_id = 8978, .head = &.{}, .body = @constCast(body), .allocator = test_allocator };
    try challenge.onSetChallengeTierceLineup(session, &packet, test_allocator);
}
fn dispatch(session: *Session, body: []const u8) !void {
    const frame = try Packet.encode(8978, &.{}, @constCast(body), test_allocator);
    defer test_allocator.free(frame);
    const before = session.kcp.snd_queue.items.len;
    try session.onMessage(frame);
    try std.testing.expectEqual(before + 1, session.kcp.snd_queue.items.len);
    var parsed = (try Packet.parse(session.kcp.snd_queue.items[before].data, test_allocator)).?;
    defer parsed.packet.deinit();
    try std.testing.expectEqual(@as(u16, 8999), parsed.packet.cmd_id);
    var rsp = try ChallengeWire.SetChallengeTierceLineupScRsp.decode(parsed.packet.body, test_allocator);
    defer rsp.deinit();
    try std.testing.expectEqual(@as(u32, 0), rsp.retcode);
}
test "ExistingBusinessSetTierceLineup dispatch saves copied stages buffs and allows empty replacement" {
    var cache: C.GameConfigCache = undefined; // Setter has no resource/config dependency.
    var ctx: u8 = 0;
    var kcp = try Kcp.init(test_allocator, 1, 2, &ctx, output);
    defer kcp.deinit();
    var session = Session.init(std.net.Address.initIp4(.{ 127, 0, 0, 1 }, 0), &kcp, test_allocator, test_allocator, &cache);
    defer session.deinit();
    try std.testing.expectEqual(@as(u16, 8978), try command_ids.toWire(.CmdSetChallengeTierceLineupCsReq));
    try std.testing.expectEqual(@as(u16, 8999), try command_ids.toWire(.CmdSetChallengeTierceLineupScRsp));
    try dispatch(&session, populated);
    // Request arena and frame have been destroyed: the saved list must own IDs/buffs.
    const first = try Logic.Challenge().GetStageSelection(22002, 0);
    try std.testing.expectEqualSlices(u32, &.{ 1508, 1509 }, first.ids);
    try std.testing.expectEqual(@as(u32, 11), first.buff_id);
    const second = try Logic.Challenge().GetStageSelection(22002, 1);
    try std.testing.expectEqualSlices(u32, &.{1510}, second.ids);
    try std.testing.expectEqual(@as(u32, 22), second.buff_id);
    const third = try Logic.Challenge().GetStageSelection(22002, 2);
    try std.testing.expectEqualSlices(u32, &.{1509}, third.ids);
    try std.testing.expectEqual(@as(u32, 33), third.buff_id);
    try dispatch(&session, empty_third_stage);
    try std.testing.expectError(error.EmptyChallengeLineup, Logic.Challenge().GetStageSelection(22002, 2));
    try std.testing.expectEqual(@as(u32, 11), (try Logic.Challenge().GetStageSelection(22002, 0)).buff_id);
    try dispatch(&session, clear_stages);
    try std.testing.expectError(error.InvalidChallengeTierceStage, Logic.Challenge().GetStageSelection(22002, 0));
    const ack = ChallengeWire.SetChallengeTierceLineupScRsp{ .retcode = 127 };
    const bytes = try ack.encode(test_allocator);
    defer test_allocator.free(bytes);
    try std.testing.expectEqualSlices(u8, nonzero_response, bytes);
}
test "ExistingBusinessSetTierceLineup malformed unsupported and invalid input preserves saved stages" {
    var cache: C.GameConfigCache = undefined;
    var ctx: u8 = 0;
    var kcp = try Kcp.init(test_allocator, 1, 2, &ctx, output);
    defer kcp.deinit();
    var session = Session.init(std.net.Address.initIp4(.{ 127, 0, 0, 1 }, 0), &kcp, test_allocator, test_allocator, &cache);
    defer session.deinit();
    try dispatch(&session, populated);
    Logic.Challenge().resetChallengeState();
    defer Logic.Challenge().resetChallengeState();
    Logic.Challenge().SetChallengeID(555);
    Logic.Challenge().SetChallenge();
    var malformed = std.ArrayList(u8).init(test_allocator);
    defer malformed.deinit();
    try malformed.appendSlice(populated);
    try malformed.appendSlice(&.{ 0x7a, 0x04, 0x80 });
    if (setTierceLineupInvoke(&session, malformed.items)) |_| return error.MalformedRequestAccepted else |_| {}
    var req = try ChallengeWire.SetChallengeTierceLineupCsReq.decode(populated, test_allocator);
    defer req.deinit();
    req.stage_info_list.items[1].lineup.items[0].avatar_type = @enumFromInt(9);
    var bytes = try req.encode(test_allocator);
    try std.testing.expectError(error.UnsupportedChallengeAvatarType, setTierceLineupInvoke(&session, bytes));
    test_allocator.free(bytes);
    req.stage_info_list.items[1].lineup.items[0].avatar_type = @enumFromInt(3);
    req.challenge_id = 0;
    bytes = try req.encode(test_allocator);
    try std.testing.expectError(error.InvalidChallengeTierceStage, setTierceLineupInvoke(&session, bytes));
    test_allocator.free(bytes);
    req.challenge_id = 22002;
    try req.stage_info_list.append(ChallengeWire.TierceStageInfo.init(test_allocator));
    bytes = try req.encode(test_allocator);
    defer test_allocator.free(bytes);
    try std.testing.expectError(error.InvalidChallengeTierceStage, setTierceLineupInvoke(&session, bytes));
    try std.testing.expectEqual(@as(usize, 1), kcp.snd_queue.items.len);
    const saved = try Logic.Challenge().GetStageSelection(22002, 1);
    try std.testing.expectEqualSlices(u32, &.{1510}, saved.ids);
    try std.testing.expectEqual(@as(u32, 22), saved.buff_id);
    try std.testing.expect(Logic.Challenge().ChallengeMode());
    try std.testing.expectEqual(@as(u32, 555), Logic.Challenge().GetChallengeID());
}

// Independently encoded with the complete formal Google descriptor.
const whole = &.{ 0x50, 0x1, 0x62, 0x9, 0x22, 0x5, 0x38, 0xe4, 0xb, 0x68, 0x3, 0x30, 0xb, 0x62, 0x9, 0x22, 0x5, 0x38, 0xe5, 0xb, 0x68, 0x3, 0x30, 0x16, 0x62, 0x10, 0x22, 0x5, 0x38, 0xe4, 0xb, 0x68, 0x3, 0x22, 0x5, 0x38, 0xe5, 0xb, 0x68, 0x3, 0x30, 0x21, 0x78, 0x92, 0x4e };
const singles = [_][]const u8{ &.{ 0x28, 0x1, 0x78, 0x92, 0x4e }, &.{ 0x28, 0x1, 0x50, 0x1, 0x78, 0x92, 0x4e }, &.{ 0x28, 0x1, 0x50, 0x2, 0x78, 0x92, 0x4e } };
const scalar_response = &.{ 0x22, 0x7, 0x20, 0x2, 0x30, 0x92, 0x4e, 0x70, 0x1, 0x60, 0x2b };

fn startTierceList(allocator: std.mem.Allocator, ids: []const u32) !std.ArrayList(u32) {
    var result = std.ArrayList(u32).init(allocator);
    try result.appendSlice(ids);
    return result;
}
fn startTierceFixture(allocator: std.mem.Allocator) !void {
    try @import("business_proxy_test.zig").fixture(allocator);
    var extra = C.global_game_config_cache.game_config.avatar_config.items[0];
    extra.id = 1510;
    try C.global_game_config_cache.game_config.avatar_config.append(extra);
    var rows = std.ArrayList(C.ChallengeConfig.ChallengeConfig).init(allocator);
    try rows.append(.{ .id = 10001, .group_id = 1, .floor = 1, .npc_monster_id_list1 = try startTierceList(allocator, &.{2001}), .npc_monster_id_list2 = try startTierceList(allocator, &.{2002}), .event_id_list1 = try startTierceList(allocator, &.{3001}), .event_id_list2 = try startTierceList(allocator, &.{3002}), .map_entrance_id = 2050301, .map_entrance_id2 = 2054201, .maze_group_id1 = 196, .maze_group_id2 = 197, .maze_buff_id = 55 });
    C.global_game_config_cache.challenge_maze_config = .{ .challenge_config = rows };
    var tierce = std.ArrayList(C.ChallengeConfig.ChallengeTierce).init(allocator);
    try tierce.append(.{ .id = 10002, .maze_group_id = 196, .map_entrance_id = 2050301, .npc_monster_id_list = try startTierceList(allocator, &.{2003}), .event_id_list = try startTierceList(allocator, &.{3003}), .target_id = try startTierceList(allocator, &.{}), .tierce_target_id = 1 });
    C.global_game_config_cache.challenge_tierce_config = .{ .challenge_tierce = tierce };
    var anchors = std.ArrayList(C.ResConfig.AnchorConfig).init(allocator);
    for (C.global_game_config_cache.maze_config.maze_plane_config.items, [_]u32{ 2050301, 2054201 }) |*plane, entry| {
        try plane.floor_id_list.append(plane.start_floor_id);
        var points = std.ArrayList(C.ResConfig.Anchor).init(allocator);
        try points.append(.{ .id = 1, .pos = .{ .x = 10, .y = 80, .z = 70 }, .rot = .{ .x = 0, .y = 11, .z = 0 } });
        try anchors.append(.{ .entryID = entry, .anchor = points });
    }
    C.global_game_config_cache.anchor_config = .{ .anchor_config = anchors };
}

fn startTierceInvoke(session: *Session, body: []const u8) !void {
    const packet = Packet{ .cmd_id = 8983, .head = &.{}, .body = @constCast(body), .allocator = test_allocator };
    try challenge.onStartChallengeTierce(session, &packet, test_allocator);
}
fn startTierceRun(body: []const u8, index: u32, single: bool, avatar_id: u32, event_id: u32) !void {
    var ctx: u8 = 0;
    var kcp = try Kcp.init(test_allocator, 1, 2, &ctx, output);
    defer kcp.deinit();
    var session = sessionFor(&kcp);
    defer session.deinit();
    const frame = try Packet.encode(8983, &.{}, @constCast(body), test_allocator);
    defer test_allocator.free(frame);
    try session.onMessage(frame);
    try std.testing.expectEqual(@as(usize, 2), kcp.snd_queue.items.len);
    var parsed = (try Packet.parse(kcp.snd_queue.items[0].data, test_allocator)).?;
    defer parsed.packet.deinit();
    try std.testing.expectEqual(@as(u16, 8973), parsed.packet.cmd_id);
    var rsp = try ChallengeWire.StartChallengeTierceScRsp.decode(parsed.packet.body, test_allocator);
    defer rsp.deinit();
    const info = rsp.challenge_tierce_info.?;
    try std.testing.expectEqual(index, info.stage_index);
    try std.testing.expectEqual(@as(u32, 10002), info.challenge_id);
    try std.testing.expectEqual(single, info.is_single_stage);
    try std.testing.expectEqual(@as(usize, 1), info.lineup_list.items.len);
    try std.testing.expectEqual(([_]i32{ 1, 3, 4 })[index], @intFromEnum(info.lineup_list.items[0].extra_lineup_type));
    try std.testing.expectEqual(avatar_id, info.lineup_list.items[0].avatar_list.items[0].id);
    try std.testing.expectEqual(@as(u32, 2050301), rsp.scene.?.entry_id);
    try std.testing.expectEqual(@as(u32, 20503001), rsp.scene.?.scene_identifier.?.floor_id);
    try std.testing.expectEqual(avatar_id, rsp.scene.?.entity_group_list.items[0].entity_list.items[0].entity.?.actor.base_avatar_id);
    var move = (try Packet.parse(kcp.snd_queue.items[1].data, test_allocator)).?;
    defer move.packet.deinit();
    try std.testing.expectEqual(@as(u16, 1442), move.packet.cmd_id);
    try std.testing.expect(Logic.Challenge().ChallengeMode());
    try std.testing.expectEqual(event_id, Logic.Challenge().GetSceneIDs()[5]);
}
test "ExistingBusinessStartTierce three stages and saved whole session use correct scene and lineup type" {
    var arena = std.heap.ArenaAllocator.init(test_allocator);
    defer arena.deinit();
    try startTierceFixture(arena.allocator());
    defer C.global_game_config_cache = undefined;
    Logic.Challenge().resetChallengeState();
    defer Logic.Challenge().resetChallengeState();
    for (singles, 0..) |body, i| try startTierceRun(body, @intCast(i), true, 1508 + @as(u32, @intCast(i)), 3001 + @as(u32, @intCast(i)));
    try startTierceRun(whole, 1, false, 1509, 3002);
    const saved = try Logic.Challenge().GetStageSelection(10002, 1);
    try std.testing.expectEqual(@as(u32, 22), saved.buff_id);
    try startTierceRun(singles[1], 1, true, 1509, 3002);
    try std.testing.expectEqual(@as(u32, 22), Logic.Challenge().GetChallengeBuffID());
}
test "ExistingBusinessStartTierce malformed unsupported and missing config do not publish success" {
    var arena = std.heap.ArenaAllocator.init(test_allocator);
    defer arena.deinit();
    try startTierceFixture(arena.allocator());
    defer C.global_game_config_cache = undefined;
    Logic.Challenge().resetChallengeState();
    defer Logic.Challenge().resetChallengeState();
    Logic.Challenge().SetChallenge();
    var ctx: u8 = 0;
    var kcp = try Kcp.init(test_allocator, 1, 2, &ctx, output);
    defer kcp.deinit();
    var session = sessionFor(&kcp);
    defer session.deinit();
    if (startTierceInvoke(&session, &.{ 0x62, 0x04, 0x80 })) |_| return error.MalformedRequestAccepted else |_| {}
    var req = try ChallengeWire.StartChallengeTierceCsReq.decode(whole, test_allocator);
    defer req.deinit();
    req.stage_index = 3;
    var bytes = try req.encode(test_allocator);
    try std.testing.expectError(error.InvalidChallengeTierceStage, startTierceInvoke(&session, bytes));
    test_allocator.free(bytes);
    req.stage_index = 1;
    req.stage_info_list.items[1].lineup.items[0].avatar_type = @enumFromInt(9);
    bytes = try req.encode(test_allocator);
    try std.testing.expectError(error.UnsupportedChallengeAvatarType, startTierceInvoke(&session, bytes));
    test_allocator.free(bytes);
    C.global_game_config_cache.challenge_tierce_config.challenge_tierce.items[0].event_id_list.clearRetainingCapacity();
    try std.testing.expectError(error.MissingChallengeSceneConfig, startTierceInvoke(&session, singles[2]));
    try std.testing.expectEqual(@as(usize, 0), kcp.snd_queue.items.len);
    try std.testing.expect(Logic.Challenge().ChallengeMode());
}

const guard = @import("RequestGuard.zig");

fn leaveTierceSessionFor(kcp: *Kcp, allocator: std.mem.Allocator) Session {
    return Session.init(std.net.Address.initIp4(.{ 127, 0, 0, 1 }, 0), kcp, allocator, allocator, &C.global_game_config_cache);
}
// Independent full formal Google descriptor: HBFNNCGECMO.NAEACGPKNNH=1234.
const leaveTierceNonzero_response = &[_]u8{ 0x38, 0xd2, 0x09 };
test "ExistingBusinessLeaveTierce dispatch8998 queues current exit bundle18314278997" {
    var arena = std.heap.ArenaAllocator.init(test_allocator);
    defer arena.deinit();
    try @import("business_proxy_test.zig").fixture(arena.allocator());
    defer C.global_game_config_cache = undefined;
    Logic.Challenge().SetChallenge();
    defer Logic.Challenge().resetChallengeState();
    var ctx: u8 = 0;
    var kcp = try Kcp.init(test_allocator, 1, 2, &ctx, output);
    defer kcp.deinit();
    var session = leaveTierceSessionFor(&kcp, test_allocator);
    defer session.deinit();
    try std.testing.expectEqual(protocol.CmdID.CmdLeaveChallengeTierceCsReq, try guard.resolve(8998));
    try std.testing.expectError(error.UnadaptedRequest, guard.resolve(8997));
    const frame = try Packet.encode(8998, &.{}, &.{}, test_allocator);
    defer test_allocator.free(frame);
    try session.onMessage(frame);
    try std.testing.expectEqual(@as(usize, 3), kcp.snd_queue.items.len);
    for (kcp.snd_queue.items, [_]u16{ 183, 1427, 8997 }) |queued, wire| {
        var parsed = (try Packet.parse(queued.data, test_allocator)).?;
        defer parsed.packet.deinit();
        try std.testing.expectEqual(wire, parsed.packet.cmd_id);
        if (wire == 1427) {
            var notify = try protocol.client.scene.EnterSceneByServerScNotify.decode(parsed.packet.body, test_allocator);
            defer notify.deinit();
            try std.testing.expectEqual(@as(u32, 2050301), notify.scene.?.entry_id);
            try std.testing.expectEqual(@as(u32, 20503001), notify.scene.?.scene_identifier.?.floor_id);
            try std.testing.expectEqual(@as(u32, 601), notify.scene.?.world_id);
            try std.testing.expectEqual(@as(usize, 2), notify.lineup.?.avatar_list.items.len);
            try std.testing.expect(notify.scene.?.entity_group_list.items.len > 0);
        } else try std.testing.expectEqual(@as(usize, 0), parsed.packet.body.len);
    }
    try std.testing.expect(!Logic.Challenge().ChallengeMode());
    const rsp = try ChallengeWire.LeaveChallengeTierceScRsp.decode(leaveTierceNonzero_response, test_allocator);
    defer rsp.deinit();
    try std.testing.expectEqual(@as(u32, 1234), rsp.retcode);
    const encoded = try rsp.encode(test_allocator);
    defer test_allocator.free(encoded);
    try std.testing.expectEqualSlices(u8, leaveTierceNonzero_response, encoded);
}
