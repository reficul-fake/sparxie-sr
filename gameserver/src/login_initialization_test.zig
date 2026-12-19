const std = @import("std");
const protocol = @import("protocol");
const command_ids = @import("protocol").client.commands;
const guard = @import("RequestGuard.zig");
const Packet = @import("Packet.zig");
const Session = @import("Session.zig");
const Kcp = @import("Kcp.zig");
const SessionTest = @import("SessionTestSupport.zig");

const Query = struct {
    request: u16,
    response: u16,
    cmd: protocol.CmdID,
    body: []const u8,
    frame: []const u8,
};

// Independent Python descriptor fixtures. CycleScore includes its valid timer window;
// other zero-length child presences are intentional.
const cases = [_]Query{
    .{ .request = 522, .response = 549, .cmd = .CmdGetMarkItemListCsReq, .body = &.{}, .frame = &.{ 0x9d, 0x74, 0xc7, 0x14, 0x02, 0x25, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0xd7, 0xa1, 0x52, 0xc8 } },
    .{ .request = 2660, .response = 2616, .cmd = .CmdGetActivityScheduleConfigCsReq, .body = &.{}, .frame = &.{ 0x9d, 0x74, 0xc7, 0x14, 0x0a, 0x38, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0xd7, 0xa1, 0x52, 0xc8 } },
    .{ .request = 5662, .response = 5614, .cmd = .CmdGetRogueCommonDialogueDataCsReq, .body = &.{}, .frame = &.{ 0x9d, 0x74, 0xc7, 0x14, 0x15, 0xee, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0xd7, 0xa1, 0x52, 0xc8 } },
    .{ .request = 5684, .response = 5640, .cmd = .CmdGetRogueHandbookDataCsReq, .body = &.{ 0x22, 0x00 }, .frame = &.{ 0x9d, 0x74, 0xc7, 0x14, 0x16, 0x08, 0x00, 0x00, 0x00, 0x00, 0x00, 0x02, 0x22, 0x00, 0xd7, 0xa1, 0x52, 0xc8 } },
    .{ .request = 1834, .response = 1825, .cmd = .CmdGetRogueInfoCsReq, .body = &.{}, .frame = &.{ 0x9d, 0x74, 0xc7, 0x14, 0x07, 0x21, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0xd7, 0xa1, 0x52, 0xc8 } },
    .{ .request = 5547, .response = 5435, .cmd = .CmdChessRogueQueryCsReq, .body = &.{ 0x52, 0x04, 0x4a, 0x00, 0x62, 0x00 }, .frame = &.{ 0x9d, 0x74, 0xc7, 0x14, 0x15, 0x3b, 0x00, 0x00, 0x00, 0x00, 0x00, 0x06, 0x52, 0x04, 0x4a, 0x00, 0x62, 0x00, 0xd7, 0xa1, 0x52, 0xc8 } },
    .{ .request = 6029, .response = 6017, .cmd = .CmdRogueTournQueryCsReq, .body = &.{ 0x0a, 0x02, 0x6a, 0x00 }, .frame = &.{ 0x9d, 0x74, 0xc7, 0x14, 0x17, 0x81, 0x00, 0x00, 0x00, 0x00, 0x00, 0x04, 0x0a, 0x02, 0x6a, 0x00, 0xd7, 0xa1, 0x52, 0xc8 } },
    .{ .request = 7778, .response = 7704, .cmd = .CmdRogueMagicQueryCsReq, .body = &.{}, .frame = &.{ 0x9d, 0x74, 0xc7, 0x14, 0x1e, 0x18, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0xd7, 0xa1, 0x52, 0xc8 } },
    .{ .request = 6334, .response = 6325, .cmd = .CmdGetHeartDialInfoCsReq, .body = &.{}, .frame = &.{ 0x9d, 0x74, 0xc7, 0x14, 0x18, 0xb5, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0xd7, 0xa1, 0x52, 0xc8 } },
    .{ .request = 5834, .response = 5825, .cmd = .CmdHeliobusActivityDataCsReq, .body = &.{}, .frame = &.{ 0x9d, 0x74, 0xc7, 0x14, 0x16, 0xc1, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0xd7, 0xa1, 0x52, 0xc8 } },
    .{ .request = 4848, .response = 4814, .cmd = .CmdGetAetherDivideInfoCsReq, .body = &.{}, .frame = &.{ 0x9d, 0x74, 0xc7, 0x14, 0x12, 0xce, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0xd7, 0xa1, 0x52, 0xc8 } },
    .{ .request = 8130, .response = 8136, .cmd = .CmdGetPamSkinDataCsReq, .body = &.{}, .frame = &.{ 0x9d, 0x74, 0xc7, 0x14, 0x1f, 0xc8, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0xd7, 0xa1, 0x52, 0xc8 } },
    .{ .request = 4196, .response = 4147, .cmd = .CmdCycleScoreRewardGetDataCsReq, .body = &.{ 0x1a, 0x0c, 0x20, 0xc0, 0xac, 0xcd, 0x99, 0x06, 0x58, 0xff, 0xff, 0xff, 0xff, 0x0f }, .frame = &.{ 0x9d, 0x74, 0xc7, 0x14, 0x10, 0x33, 0x00, 0x00, 0x00, 0x00, 0x00, 0x0e, 0x1a, 0x0c, 0x20, 0xc0, 0xac, 0xcd, 0x99, 0x06, 0x58, 0xff, 0xff, 0xff, 0xff, 0x0f, 0xd7, 0xa1, 0x52, 0xc8 } },
    .{ .request = 9804, .response = 9776, .cmd = .CmdPixAirGetDataCsReq, .body = &.{ 0x20, 0x09 }, .frame = &.{ 0x9d, 0x74, 0xc7, 0x14, 0x26, 0x30, 0x00, 0x00, 0x00, 0x00, 0x00, 0x02, 0x20, 0x09, 0xd7, 0xa1, 0x52, 0xc8 } },
    .{ .request = 78, .response = 4, .cmd = .CmdGetLevelRewardTakenListCsReq, .body = &.{}, .frame = &.{ 0x9d, 0x74, 0xc7, 0x14, 0x00, 0x04, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0xd7, 0xa1, 0x52, 0xc8 } },
};

fn unexpectedOutput(ctx: *anyopaque, _: []const u8) void {
    const called: *bool = @ptrCast(@alignCast(ctx));
    called.* = true;
}

fn sessionFor(kcp: *Kcp, a: std.mem.Allocator) Session {
    // These descriptor fixtures use an explicitly empty Activity configuration.
    const C = @import("manager/config_mgr.zig");
    C.global_game_config_cache.game_config.activity_schedule_enabled = true;
    C.global_game_config_cache.game_config.activity_schedule_id_range = null;
    C.global_game_config_cache.video_version_keys = null;
    C.global_game_config_cache.grid_fight_config = null;
    C.global_game_config_cache.activity_config = .{ .activity_config = std.ArrayList(C.MiscConfig.Activity).init(a) };
    return Session.init(std.net.Address.initIp4(.{ 127, 0, 0, 1 }, 0), kcp, a, a, &@import("manager/config_mgr.zig").global_game_config_cache);
}

fn appendRequest(message: *std.ArrayList(u8), wire_id: u16, body: []const u8) !void {
    const framed = try Packet.encode(wire_id, &.{}, @constCast(body), message.allocator);
    defer message.allocator.free(framed);
    try message.appendSlice(framed);
}

test "LoginInitialization queries use descriptor fixtures through actual Session dispatch" {
    const a = std.testing.allocator;
    var output_called = false;
    var kcp = try Kcp.init(a, 1, 2, &output_called, unexpectedOutput);
    defer kcp.deinit();
    var session = sessionFor(&kcp, a);
    var message = std.ArrayList(u8).init(a);
    defer message.deinit();
    for (cases) |query| {
        try std.testing.expectEqual(query.cmd, try guard.resolve(query.request));
        try std.testing.expectError(error.UnadaptedRequest, guard.resolve(query.response));
        try appendRequest(&message, query.request, &.{});
    }
    try session.onMessage(message.items);
    try std.testing.expect(!output_called);
    try std.testing.expectEqual(cases.len, kcp.snd_queue.items.len);
    for (cases, kcp.snd_queue.items) |query, queued| {
        try std.testing.expectEqualSlices(u8, query.frame, queued.data);
    }
}

test "LoginInitialization token login queries finish and heartbeat continue in one message" {
    const a = std.testing.allocator;
    var output_called = false;
    var kcp = try Kcp.init(a, 1, 2, &output_called, unexpectedOutput);
    defer kcp.deinit();
    var session = sessionFor(&kcp, a);
    var message = std.ArrayList(u8).init(a);
    defer message.deinit();
    try appendRequest(&message, 60, &.{});
    try appendRequest(&message, 34, &.{});
    try appendRequest(&message, 80, &.{});
    for (cases) |query| try appendRequest(&message, query.request, &.{});
    try appendRequest(&message, 87, &.{});
    // Descriptor-backed heartbeat timestamp field #8 = 123.
    try appendRequest(&message, 44, &.{ 0x40, 0x7b });
    try session.onMessage(message.items);
    try std.testing.expect(!output_called);
    const expected = [_]u16{ 16, 25, 67, 549, 2616, 5614, 5640, 1825, 5435, 6017, 7704, 6325, 5825, 4814, 8136, 4147, 9776, 4, 7520, 63, 62 };
    try std.testing.expectEqual(expected.len, kcp.snd_queue.items.len);
    for (expected, kcp.snd_queue.items) |wire_id, queued| {
        var parsed = (try Packet.parse(queued.data, a)).?;
        defer parsed.packet.deinit();
        try std.testing.expectEqual(wire_id, parsed.packet.cmd_id);
        try std.testing.expectEqual(queued.data.len, parsed.consumed);
        if (wire_id == 16) {
            var rsp = try parsed.packet.getProto(protocol.client.PlayerGetTokenScRsp, a);
            defer rsp.deinit();
            try std.testing.expectEqual(@as(u32, 0), rsp.retcode);
            try std.testing.expectEqual(@as(u32, 1), rsp.uid);
        } else if (wire_id == 25) {
            var rsp = try parsed.packet.getProto(protocol.client.PlayerLoginScRsp, a);
            defer rsp.deinit();
            try std.testing.expectEqual(@as(u32, 0), rsp.retcode);
            try std.testing.expect(rsp.basic_info != null);
        } else if (wire_id == 63) {
            var rsp = try parsed.packet.getProto(protocol.client.PlayerLoginFinishScRsp, a);
            defer rsp.deinit();
            try std.testing.expectEqual(@as(u32, 0), rsp.retcode);
        } else if (wire_id == 62) {
            var rsp = try parsed.packet.getProto(protocol.client.PlayerHeartBeatScRsp, a);
            defer rsp.deinit();
            try std.testing.expectEqual(@as(u64, 123), rsp.client_time_ms);
            try std.testing.expect(rsp.server_time_ms > 0);
        }
    }
}

test "LoginInitialization paused disconnect skips unknown requests and keeps later packets" {
    const a = std.testing.allocator;
    for ([_]u16{65535}) |unresolved| {
        var output_called = false;
        var kcp = try Kcp.init(a, 1, 2, &output_called, unexpectedOutput);
        defer kcp.deinit();
        var session = sessionFor(&kcp, a);
        var message = std.ArrayList(u8).init(a);
        defer message.deinit();
        try appendRequest(&message, 522, &.{});
        // Invalid protobuf contents must never reach a decoder for an unknown wire ID.
        try appendRequest(&message, unresolved, &.{0xff});
        try appendRequest(&message, 44, &.{ 0x40, 0x7b });
        try session.onMessage(message.items);
        try std.testing.expectEqual(@as(usize, 2), kcp.snd_queue.items.len);
        try std.testing.expectEqualSlices(u8, cases[0].frame, kcp.snd_queue.items[0].data);
        var later = (try Packet.parse(kcp.snd_queue.items[1].data, a)).?;
        defer later.packet.deinit();
        try std.testing.expectEqual(@as(u16, 62), later.packet.cmd_id);
        // A later KCP message remains dispatchable on the same session.
        const next = try Packet.encode(522, &.{}, &.{}, a);
        defer a.free(next);
        try session.onMessage(next);
        try std.testing.expectEqual(@as(usize, 3), kcp.snd_queue.items.len);
        try std.testing.expectEqualSlices(u8, cases[0].frame, kcp.snd_queue.items[2].data);
        try std.testing.expect(!output_called);
    }
}

test "ServerPrefs login query6134 queues activity seen markers6125 and continues to heartbeat" {
    const a = std.testing.allocator;
    try std.testing.expectEqual(protocol.CmdID.CmdGetAllServerPrefsDataCsReq, try guard.resolve(6134));
    try std.testing.expectError(error.UnadaptedRequest, guard.resolve(6125));
    var output_called = false;
    var kcp = try Kcp.init(a, 1, 2, &output_called, unexpectedOutput);
    defer kcp.deinit();
    var session = sessionFor(&kcp, a);
    session.game_config_cache.grid_fight_config = try @import("GridFightConfig.zig").load(a, "../resources/GridFightSeasonModule.json", "../resources/GridFightDivisionInfo.json");
    defer session.game_config_cache.grid_fight_config.?.deinit();
    var message = std.ArrayList(u8).init(a);
    defer message.deinit();
    try appendRequest(&message, 6134, &.{});
    try appendRequest(&message, 44, &.{ 0x40, 0x7b });
    try session.onMessage(message.items);
    try std.testing.expect(!output_called);
    // Heartbeat includes downloaded Lua and may span multiple KCP segments.
    try std.testing.expect(kcp.snd_queue.items.len >= 2);
    try std.testing.expectEqual(@as(usize, kcp.snd_queue.items[1].frg) + 2, kcp.snd_queue.items.len);
    // Independent Google protobuf descriptor fixture: nine native bool bytes,
    // season1, normal/OC seen10950 and the captured CycleScore weekly bytes.
    try std.testing.expectEqualSlices(u8, &.{ 0x9d, 0x74, 0xc7, 0x14, 0x17, 0xed, 0x00, 0x00, 0x00, 0x00, 0x00, 0x6d, 0x5a, 0x05, 0x18, 0x7c, 0x6a, 0x01, 0x01, 0x5a, 0x06, 0x18, 0xcb, 0x1a, 0x6a, 0x01, 0x01, 0x5a, 0x06, 0x18, 0xd9, 0x1d, 0x6a, 0x01, 0x01, 0x5a, 0x06, 0x18, 0xdb, 0x1d, 0x6a, 0x01, 0x01, 0x5a, 0x06, 0x18, 0xdc, 0x1d, 0x6a, 0x01, 0x01, 0x5a, 0x06, 0x18, 0xde, 0x1d, 0x6a, 0x01, 0x01, 0x5a, 0x06, 0x18, 0xb5, 0x22, 0x6a, 0x01, 0x01, 0x5a, 0x06, 0x18, 0xb9, 0x22, 0x6a, 0x01, 0x01, 0x5a, 0x06, 0x18, 0xba, 0x22, 0x6a, 0x01, 0x01, 0x5a, 0x06, 0x18, 0xfe, 0x1c, 0x6a, 0x01, 0x01, 0x5a, 0x07, 0x18, 0x84, 0x1d, 0x6a, 0x02, 0xc6, 0x55, 0x5a, 0x07, 0x18, 0x85, 0x1d, 0x6a, 0x02, 0xc6, 0x55, 0x5a, 0x0a, 0x18, 0xf3, 0x20, 0x6a, 0x05, 0xc0, 0xac, 0xcd, 0x99, 0x06, 0xd7, 0xa1, 0x52, 0xc8 }, kcp.snd_queue.items[0].data);
    var heartbeat_frame = std.ArrayList(u8).init(a);
    defer heartbeat_frame.deinit();
    for (kcp.snd_queue.items[1..]) |segment| try heartbeat_frame.appendSlice(segment.data);
    var heartbeat = (try Packet.parse(heartbeat_frame.items, a)).?;
    defer heartbeat.packet.deinit();
    try std.testing.expectEqual(@as(u16, 62), heartbeat.packet.cmd_id);
    var rsp = try heartbeat.packet.getProto(protocol.client.PlayerHeartBeatScRsp, a);
    defer rsp.deinit();
    try std.testing.expectEqual(@as(u64, 123), rsp.client_time_ms);
}

test "OptionalQueryBatch eight confirmed empty queries continue to heartbeat" {
    const a = std.testing.allocator;
    const optional_cases = [_]struct {
        semantic: protocol.CmdID,
        request: u16,
        response: u16,
        frame_hex: []const u8,
    }{
        .{ .semantic = .CmdGetStarFightDataCsReq, .request = 7162, .response = 7163, .frame_hex = "9d74c7141bfb000000000000d7a152c8" },
        .{ .semantic = .CmdGetTelevisionActivityDataCsReq, .request = 6970, .response = 6976, .frame_hex = "9d74c7141b40000000000000d7a152c8" },
        .{ .semantic = .CmdGetTrackPhotoActivityDataCsReq, .request = 7552, .response = 7553, .frame_hex = "9d74c7141d81000000000000d7a152c8" },
        .{ .semantic = .CmdGetFeverTimeActivityDataCsReq, .request = 7159, .response = 7154, .frame_hex = "9d74c7141bf2000000000000d7a152c8" },
        .{ .semantic = .CmdGetSummonActivityDataCsReq, .request = 7562, .response = 7563, .frame_hex = "9d74c7141d8b000000000000d7a152c8" },
        .{ .semantic = .CmdGetTreasureDungeonActivityDataCsReq, .request = 4442, .response = 4439, .frame_hex = "9d74c7141157000000000000d7a152c8" },
        .{ .semantic = .CmdGetShareDataCsReq, .request = 4105, .response = 4175, .frame_hex = "9d74c714104f000000000000d7a152c8" },
        .{ .semantic = .CmdGetLoginChatInfoCsReq, .request = 3968, .response = 3964, .frame_hex = "9d74c7140f7c000000000000d7a152c8" },
    };
    var output_called = false;
    var kcp = try Kcp.init(a, 1, 2, &output_called, unexpectedOutput);
    defer kcp.deinit();
    var session = sessionFor(&kcp, a);
    var message = std.ArrayList(u8).init(a);
    defer message.deinit();
    for (optional_cases) |row| {
        try std.testing.expectEqual(row.semantic, try guard.resolve(row.request));
        try std.testing.expectError(error.UnadaptedRequest, guard.resolve(row.response));
        try appendRequest(&message, row.request, &.{});
    }
    try appendRequest(&message, 44, &.{ 0x40, 0x7b });
    try session.onMessage(message.items);
    try std.testing.expect(!output_called);
    try std.testing.expectEqual(@as(usize, 9), kcp.snd_queue.items.len);
    for (optional_cases, 0..) |row, index| {
        // Independent Python descriptor fixtures; every response body is empty.
        var expected: [16]u8 = undefined;
        const frame = try std.fmt.hexToBytes(&expected, row.frame_hex);
        try std.testing.expectEqualSlices(u8, frame, kcp.snd_queue.items[index].data);
    }
    var heartbeat = (try Packet.parse(kcp.snd_queue.items[8].data, a)).?;
    defer heartbeat.packet.deinit();
    try std.testing.expectEqual(@as(u16, 62), heartbeat.packet.cmd_id);
    var rsp = try heartbeat.packet.getProto(protocol.client.PlayerHeartBeatScRsp, a);
    defer rsp.deinit();
    try std.testing.expectEqual(@as(u64, 123), rsp.client_time_ms);
}

test "TrainPartyGetData request8034 queues required data and valid progress then heartbeat" {
    const a = std.testing.allocator;
    try std.testing.expectEqual(protocol.CmdID.CmdTrainPartyGetDataCsReq, try guard.resolve(8034));
    // This number equals the old request enum value; it remains response-only on 4.5.51.
    try std.testing.expectError(error.UnadaptedRequest, guard.resolve(8025));
    var output_called = false;
    var kcp = try Kcp.init(a, 1, 2, &output_called, unexpectedOutput);
    defer kcp.deinit();
    var session = sessionFor(&kcp, a);
    var message = std.ArrayList(u8).init(a);
    defer message.deinit();
    try appendRequest(&message, 8034, &.{});
    try appendRequest(&message, 44, &.{ 0x40, 0x7b });
    try session.onMessage(message.items);
    try std.testing.expect(!output_called);
    try std.testing.expectEqual(@as(usize, 2), SessionTest.messageCount(&kcp));
    // Independent descriptor fixture: data#7/build#2 present, progress#6=1.
    // Passenger/gameplay data remain absent; Build repeated collections remain empty.
    try std.testing.expectEqualSlices(u8, &.{
        0x9d, 0x74, 0xc7, 0x14, 0x1f, 0x59, 0x00, 0x00,
        0x00, 0x00, 0x00, 0x06, 0x3a, 0x04, 0x12, 0x00,
        0x30, 0x01, 0xd7, 0xa1, 0x52, 0xc8,
    }, kcp.snd_queue.items[0].data);
    var parsed = try SessionTest.queuedPacket(&kcp, 0, a);
    defer parsed.deinit();
    var data_rsp = try parsed.getProto(protocol.client.login_initialization.TrainPartyGetDataScRsp, a);
    defer data_rsp.deinit();
    try std.testing.expect(data_rsp.KONAGLKOCML != null);
    try std.testing.expect(data_rsp.KONAGLKOCML.?.DDKLHPNJGGP != null);
    try std.testing.expectEqual(@as(u32, 1), data_rsp.KONAGLKOCML.?.MNLAGECKDGA);
    var heartbeat = try SessionTest.queuedPacket(&kcp, 1, a);
    defer heartbeat.deinit();
    try std.testing.expectEqual(@as(u16, 62), heartbeat.cmd_id);
    var rsp = try heartbeat.getProto(protocol.client.PlayerHeartBeatScRsp, a);
    defer rsp.deinit();
    try std.testing.expectEqual(@as(u64, 123), rsp.client_time_ms);
}

test "GridFightData request8680 queues required season and talent children then heartbeat" {
    const a = std.testing.allocator;
    try std.testing.expectEqual(protocol.CmdID.CmdGridFightGetDataCsReq, try guard.resolve(8680));
    try std.testing.expectError(error.UnadaptedRequest, guard.resolve(8580));
    var output_called = false;
    var kcp = try Kcp.init(a, 1, 2, &output_called, unexpectedOutput);
    defer kcp.deinit();
    var session = sessionFor(&kcp, a);
    defer session.deinit();
    var initial = try @import("GridFightConfig.zig").load(a, "../resources/GridFightSeasonModule.json", "../resources/GridFightDivisionInfo.json");
    defer initial.deinit();
    session.game_config_cache.grid_fight_config = initial;
    try std.testing.expectEqual(@as(u32, 1), initial.season_id);
    try std.testing.expectEqual(@as(u32, 4), initial.sub_season_id);
    try std.testing.expectEqual(@as(u32, 10950), initial.division_id);
    var message = std.ArrayList(u8).init(a);
    defer message.deinit();
    try appendRequest(&message, 8680, &.{});
    try appendRequest(&message, 44, &.{ 0x40, 0x7b });
    try session.onMessage(message.items);
    try std.testing.expect(!output_called);
    try std.testing.expectEqual(@as(usize, 2), SessionTest.messageCount(&kcp));
    // Required children survive the generated nullable defaults. Talent IDs
    // follow the established default-max policy rather than an empty fixture.
    var initial_packet = try SessionTest.queuedPacket(&kcp, 0, a);
    defer initial_packet.deinit();
    try std.testing.expectEqual(@as(u16, 8580), initial_packet.cmd_id);
    var data = try initial_packet.getProto(protocol.client.login_initialization.GridFightGetDataScRsp, a);
    defer data.deinit();
    const permanent = data.OKBMHHFOEMO.?.CPNGELFIPEE.?;
    const season = data.OKBMHHFOEMO.?.EINIOEIIGOJ.?;
    try std.testing.expectEqualSlices(u32, initial.catalog.?.permanent_talents.items, permanent.INAGEMADPEB.?.unlocked_ids.items);
    try std.testing.expectEqualSlices(u32, initial.catalog.?.season_talents.items, season.INAGEMADPEB.?.unlocked_ids.items);
    try std.testing.expect(season.GJJDLFJNHFJ != null);
    try std.testing.expectEqual(initial.season_id, season.season_id);
    try std.testing.expectEqual(initial.sub_season_id, season.sub_season_id);
    try std.testing.expectEqual(initial.division_id, season.division_id);
    var heartbeat = try SessionTest.queuedPacket(&kcp, 1, a);
    defer heartbeat.deinit();
    try std.testing.expectEqual(@as(u16, 62), heartbeat.cmd_id);
    var rsp = try heartbeat.getProto(protocol.client.PlayerHeartBeatScRsp, a);
    defer rsp.deinit();
    try std.testing.expectEqual(@as(u64, 123), rsp.client_time_ms);
}

test "Equipment persistence retains established JSON keys independently of generated wire names" {
    const a = std.testing.allocator;
    const Equipment = @import("GridFightEquipmentInfo.zig");
    const saved = "{\"uid\":2004,\"isTemporary\":true,\"itemId\":352802,\"sourceType\":1}";
    const parsed = try std.json.parseFromSlice(Equipment, a, saved, .{});
    defer parsed.deinit();
    try std.testing.expectEqual(@as(u32, 352802), parsed.value.item_id);
    try std.testing.expect(parsed.value.is_temporary);
    try std.testing.expectEqual(@as(u32, 1), parsed.value.source_type);
    const encoded = try std.json.stringifyAlloc(a, parsed.value, .{});
    defer a.free(encoded);
    try std.testing.expectEqualStrings(saved, encoded);
    var wire = parsed.value.toWire(a);
    defer wire.deinit();
    try std.testing.expectEqual(parsed.value.uid, wire.uid);
    try std.testing.expectEqual(parsed.value.item_id, wire.item_id);
    try std.testing.expectEqual(parsed.value.is_temporary, wire.is_temporary);
    try std.testing.expectEqual(parsed.value.source_type, wire.source_type);
}

test "ChimeraGetData request8170 queues present arrangement8176 then heartbeat" {
    const a = std.testing.allocator;
    try std.testing.expectEqual(protocol.CmdID.CmdGetDataCsReq, try guard.resolve(8170));
    try std.testing.expectError(error.UnadaptedRequest, guard.resolve(8176));
    // Legacy8170 is ChimeraDoFinalRoundScRsp; this query uses the explicit target mapping.
    try std.testing.expectEqual(@as(u16, 8170), @intFromEnum(protocol.CmdID.CmdChimeraDoFinalRoundScRsp));
    var output_called = false;
    var kcp = try Kcp.init(a, 1, 2, &output_called, unexpectedOutput);
    defer kcp.deinit();
    var session = sessionFor(&kcp, a);
    var message = std.ArrayList(u8).init(a);
    defer message.deinit();
    try appendRequest(&message, 8170, &.{});
    try appendRequest(&message, 44, &.{ 0x40, 0x7b });
    try session.onMessage(message.items);
    try std.testing.expect(!output_called);
    try std.testing.expectEqual(@as(usize, 2), kcp.snd_queue.items.len);
    // Independent descriptor: arrangement#12 present-empty; all scalars/lists default.
    // The login_init reply must precede the existing GetData DummyHandler's empty body.
    try std.testing.expectEqualSlices(u8, &.{ 0x9d, 0x74, 0xc7, 0x14, 0x1f, 0xf0, 0x00, 0x00, 0x00, 0x00, 0x00, 0x02, 0x62, 0x00, 0xd7, 0xa1, 0x52, 0xc8 }, kcp.snd_queue.items[0].data);
    var heartbeat = (try Packet.parse(kcp.snd_queue.items[1].data, a)).?;
    defer heartbeat.packet.deinit();
    try std.testing.expectEqual(@as(u16, 62), heartbeat.packet.cmd_id);
    var rsp = try heartbeat.packet.getProto(protocol.client.PlayerHeartBeatScRsp, a);
    defer rsp.deinit();
    try std.testing.expectEqual(@as(u64, 123), rsp.client_time_ms);
}

test "SocialPlayGetData request9641 queues nested9638 then heartbeat" {
    const a = std.testing.allocator;
    try std.testing.expectEqual(protocol.CmdID.CmdSocialPlayGetDataCsReq, try guard.resolve(9641));
    try std.testing.expectError(error.UnadaptedRequest, guard.resolve(9638));
    try std.testing.expectEqual(@as(u16, 9641), @intFromEnum(protocol.CmdID.CmdSocialPlayGetDataCsReq));
    var output_called = false;
    var kcp = try Kcp.init(a, 1, 2, &output_called, unexpectedOutput);
    defer kcp.deinit();
    var session = sessionFor(&kcp, a);
    var message = std.ArrayList(u8).init(a);
    defer message.deinit();
    try appendRequest(&message, 9641, &.{});
    try appendRequest(&message, 44, &.{ 0x40, 0x7b });
    try session.onMessage(message.items);
    try std.testing.expect(!output_called);
    try std.testing.expectEqual(@as(usize, 2), SessionTest.messageCount(&kcp));
    // Independent Python descriptor: root#7 {#14 {}} and root#11 {#2 {}, #6 {}}.
    try std.testing.expectEqualSlices(u8, &.{ 0x9d, 0x74, 0xc7, 0x14, 0x25, 0xa6, 0x00, 0x00, 0x00, 0x00, 0x00, 0x0a, 0x3a, 0x02, 0x72, 0x00, 0x5a, 0x04, 0x12, 0x00, 0x32, 0x00, 0xd7, 0xa1, 0x52, 0xc8 }, kcp.snd_queue.items[0].data);
    var social = try SessionTest.queuedPacket(&kcp, 0, a);
    defer social.deinit();
    try std.testing.expectEqual(@as(u16, 9638), social.cmd_id);
    var body = try social.getProto(protocol.client.login_initialization.SocialPlayGetDataScRsp, a);
    defer body.deinit();
    try std.testing.expect(body.PHNJLDALHPO != null);
    try std.testing.expect(body.PHNJLDALHPO.?.HDLBOOMPJLG != null);
    try std.testing.expect(body.KJHCGOCAHMM != null);
    try std.testing.expect(body.KJHCGOCAHMM.?.MMLDIBPDBOK != null);
    try std.testing.expect(body.KJHCGOCAHMM.?.DFIPEOCEEKJ != null);
    var heartbeat = try SessionTest.queuedPacket(&kcp, 1, a);
    defer heartbeat.deinit();
    try std.testing.expectEqual(@as(u16, 62), heartbeat.cmd_id);
    var rsp = try heartbeat.getProto(protocol.client.PlayerHeartBeatScRsp, a);
    defer rsp.deinit();
    try std.testing.expectEqual(@as(u64, 123), rsp.client_time_ms);
}

test "SocialPlayGetOnlineRoomData request9726 follows9641 then heartbeat" {
    const a = std.testing.allocator;
    try std.testing.expectEqual(protocol.CmdID.CmdSocialPlayGetOnlineRoomDataCsReq, try guard.resolve(9726));
    try std.testing.expectError(error.UnadaptedRequest, guard.resolve(9707));
    try std.testing.expectEqual(@as(u16, 9726), @intFromEnum(protocol.CmdID.CmdSocialPlayGetOnlineRoomDataCsReq));
    var output_called = false;
    var kcp = try Kcp.init(a, 1, 2, &output_called, unexpectedOutput);
    defer kcp.deinit();
    var session = sessionFor(&kcp, a);
    var message = std.ArrayList(u8).init(a);
    defer message.deinit();
    try appendRequest(&message, 9641, &.{});
    try appendRequest(&message, 9726, &.{});
    try appendRequest(&message, 44, &.{ 0x40, 0x7b });
    try session.onMessage(message.items);
    try std.testing.expect(!output_called);
    try std.testing.expectEqual(@as(usize, 3), kcp.snd_queue.items.len);
    try std.testing.expectEqualSlices(u8, &.{ 0x9d, 0x74, 0xc7, 0x14, 0x25, 0xa6, 0x00, 0x00, 0x00, 0x00, 0x00, 0x0a, 0x3a, 0x02, 0x72, 0x00, 0x5a, 0x04, 0x12, 0x00, 0x32, 0x00, 0xd7, 0xa1, 0x52, 0xc8 }, kcp.snd_queue.items[0].data);
    // Independent root descriptor: has-room#14=false skips room#7; retcode#12 ignored.
    try std.testing.expectEqualSlices(u8, &.{ 0x9d, 0x74, 0xc7, 0x14, 0x25, 0xeb, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0xd7, 0xa1, 0x52, 0xc8 }, kcp.snd_queue.items[1].data);
    var heartbeat = (try Packet.parse(kcp.snd_queue.items[2].data, a)).?;
    defer heartbeat.packet.deinit();
    try std.testing.expectEqual(@as(u16, 62), heartbeat.packet.cmd_id);
    var rsp = try heartbeat.packet.getProto(protocol.client.PlayerHeartBeatScRsp, a);
    defer rsp.deinit();
    try std.testing.expectEqual(@as(u64, 123), rsp.client_time_ms);
}

test "RogueTournPermanentTalent request6068 sends6077 with initialized empty talent tree" {
    const a = std.testing.allocator;
    try std.testing.expectEqual(protocol.CmdID.CmdRogueTournGetPermanentTalentInfoCsReq, try guard.resolve(6068));
    try std.testing.expectError(error.UnadaptedRequest, guard.resolve(6077));
    var output_called = false;
    var kcp = try Kcp.init(a, 1, 2, &output_called, unexpectedOutput);
    defer kcp.deinit();
    var session = sessionFor(&kcp, a);
    var message = std.ArrayList(u8).init(a);
    defer message.deinit();
    try appendRequest(&message, 6068, &.{});
    try session.onMessage(message.items);
    try std.testing.expectEqual(@as(usize, 1), kcp.snd_queue.items.len);
    var parsed = (try Packet.parse(kcp.snd_queue.items[0].data, a)).?;
    defer parsed.packet.deinit();
    try std.testing.expectEqual(@as(u16, 6077), parsed.packet.cmd_id);
    // Formal CCMNLLNLLOJ#1 / MDLPIFCHFPJ#9 presence; no fabricated talent nodes.
    try std.testing.expectEqualSlices(u8, &.{ 0x0a, 0x02, 0x4a, 0x00 }, parsed.packet.body);
    var response = try parsed.packet.getProto(protocol.client.login_initialization.RogueTournGetPermanentTalentInfoScRsp, a);
    defer response.deinit();
    try std.testing.expectEqual(@as(u32, 0), response.retcode);
    try std.testing.expect(response.talent_info.?.talent_tree != null);
}

test "Game scene bootstrap download is queued before tutorial initialization reply" {
    const a = std.testing.allocator;
    const C = @import("manager/config_mgr.zig");
    var output_called = false;
    var kcp = try Kcp.init(a, 1, 2, &output_called, unexpectedOutput);
    defer kcp.deinit();
    var session = sessionFor(&kcp, a);
    const TutorialRows = @TypeOf(C.global_game_config_cache.tutorial_config.tutorial_config);
    C.global_game_config_cache.tutorial_config = .{ .tutorial_config = TutorialRows.init(a) };
    defer C.global_game_config_cache.tutorial_config.tutorial_config.deinit();
    var message = std.ArrayList(u8).init(a);
    defer message.deinit();
    try appendRequest(&message, 1634, &.{});
    try session.onMessage(message.items);
    try std.testing.expect(!output_called);
    const fragments = @as(usize, kcp.snd_queue.items[0].frg) + 1;
    try std.testing.expectEqual(fragments + 1, kcp.snd_queue.items.len);
    var frame = std.ArrayList(u8).init(a);
    defer frame.deinit();
    for (kcp.snd_queue.items[0..fragments]) |segment| try frame.appendSlice(segment.data);
    var download = (try Packet.parse(frame.items, a)).?;
    defer download.packet.deinit();
    try std.testing.expectEqual(@as(u16, 62), download.packet.cmd_id);
    var script_reply = try download.packet.getProto(protocol.client.PlayerHeartBeatScRsp, a);
    defer script_reply.deinit();
    try std.testing.expect(script_reply.client_time_ms > 0);
    try std.testing.expect(script_reply.download_data != null);
    try std.testing.expectEqual(@as(u32, 59), script_reply.download_data.?.version);
    var tutorial = (try Packet.parse(kcp.snd_queue.items[fragments].data, a)).?;
    defer tutorial.packet.deinit();
    try std.testing.expectEqual(@as(u16, 1625), tutorial.packet.cmd_id);
}

const TestWire = protocol.client;

// Independent Python protobuf fixture: all28 fields, unknown enum127,
// max unsigned values, negative child int32 values and both nested messages.
const complete_body: []const u8 = &.{ 0x0a, 0x07, 0x66, 0x69, 0x65, 0x6c, 0x64, 0x2d, 0x31, 0x10, 0xff, 0xff, 0xff, 0xff, 0x0f, 0x18, 0x7f, 0x22, 0x07, 0x66, 0x69, 0x65, 0x6c, 0x64, 0x2d, 0x34, 0x28, 0xff, 0xff, 0xff, 0xff, 0x0f, 0x30, 0x90, 0xe4, 0xd0, 0xb2, 0x87, 0xd3, 0xae, 0xee, 0xfe, 0x01, 0x3a, 0x07, 0x66, 0x69, 0x65, 0x6c, 0x64, 0x2d, 0x37, 0x42, 0x07, 0x66, 0x69, 0x65, 0x6c, 0x64, 0x2d, 0x38, 0x4a, 0x07, 0x66, 0x69, 0x65, 0x6c, 0x64, 0x2d, 0x39, 0x50, 0x7f, 0x5a, 0x08, 0x66, 0x69, 0x65, 0x6c, 0x64, 0x2d, 0x31, 0x31, 0x62, 0x08, 0x66, 0x69, 0x65, 0x6c, 0x64, 0x2d, 0x31, 0x32, 0x6a, 0x08, 0x66, 0x69, 0x65, 0x6c, 0x64, 0x2d, 0x31, 0x33, 0x72, 0x08, 0x66, 0x69, 0x65, 0x6c, 0x64, 0x2d, 0x31, 0x34, 0x7a, 0x08, 0x66, 0x69, 0x65, 0x6c, 0x64, 0x2d, 0x31, 0x35, 0x8a, 0x0b, 0x09, 0x66, 0x69, 0x65, 0x6c, 0x64, 0x2d, 0x31, 0x37, 0x37, 0xa8, 0x19, 0x01, 0xda, 0x1f, 0x3f, 0x0a, 0x07, 0x66, 0x69, 0x65, 0x6c, 0x64, 0x2d, 0x31, 0x12, 0x07, 0x66, 0x69, 0x65, 0x6c, 0x64, 0x2d, 0x32, 0x1a, 0x07, 0x66, 0x69, 0x65, 0x6c, 0x64, 0x2d, 0x33, 0x22, 0x07, 0x66, 0x69, 0x65, 0x6c, 0x64, 0x2d, 0x34, 0x2a, 0x07, 0x66, 0x69, 0x65, 0x6c, 0x64, 0x2d, 0x35, 0x32, 0x07, 0x66, 0x69, 0x65, 0x6c, 0x64, 0x2d, 0x36, 0x3a, 0x07, 0x66, 0x69, 0x65, 0x6c, 0x64, 0x2d, 0x37, 0xaa, 0x35, 0x09, 0x66, 0x69, 0x65, 0x6c, 0x64, 0x2d, 0x38, 0x35, 0x33, 0x98, 0x3a, 0x01, 0xc2, 0x4e, 0x0a, 0x66, 0x69, 0x65, 0x6c, 0x64, 0x2d, 0x31, 0x32, 0x35, 0x36, 0x98, 0x69, 0xff, 0xff, 0xff, 0xff, 0x0f, 0xa2, 0x6d, 0x0a, 0x66, 0x69, 0x65, 0x6c, 0x64, 0x2d, 0x31, 0x37, 0x34, 0x38, 0xc2, 0x6d, 0x0a, 0x66, 0x69, 0x65, 0x6c, 0x64, 0x2d, 0x31, 0x37, 0x35, 0x32, 0xd2, 0x6f, 0x35, 0x0a, 0x07, 0x66, 0x69, 0x65, 0x6c, 0x64, 0x2d, 0x31, 0x10, 0xfe, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0x01, 0x18, 0xfd, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0x01, 0x20, 0xfc, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0x01, 0x28, 0xfb, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0x01, 0xd0, 0x72, 0xff, 0xff, 0xff, 0xff, 0x0f, 0xb0, 0x73, 0xff, 0xff, 0xff, 0xff, 0x0f, 0xda, 0x7f, 0x0a, 0x66, 0x69, 0x65, 0x6c, 0x64, 0x2d, 0x32, 0x30, 0x34, 0x33 };

test "login request complete4.5.51 fields own strings and roundtrip independent bytes" {
    const a = std.testing.allocator;
    const input = try a.dupe(u8, complete_body);
    defer a.free(input);
    var req = try TestWire.PlayerLoginCsReq.decode(input, a);
    defer req.deinit();
    @memset(input, 0);
    try std.testing.expectEqualStrings("field-1", req.cps.getSlice());
    try std.testing.expectEqual(@as(u32, 0xffffffff), req.HGPGDIDFCKG);
    try std.testing.expectEqual(@as(i32, 127), @intFromEnum(req.platform));
    try std.testing.expectEqualStrings("field-4", req.pak_type_version.getSlice());
    try std.testing.expectEqual(@as(u32, 0xffffffff), req.AOAJIJMPBBA);
    try std.testing.expectEqual(@as(u64, 0xfedcba9876543210), req.login_random);
    try std.testing.expectEqualStrings("field-7", req.device_uuid.getSlice());
    try std.testing.expectEqualStrings("field-8", req.CJGPGMNFKLN.getSlice());
    try std.testing.expectEqualStrings("field-9", req.ICNEHENFEAD.getSlice());
    try std.testing.expectEqual(@as(i32, 127), @intFromEnum(req.HOFEMNAIIHB));
    try std.testing.expectEqualStrings("field-11", req.resolution.getSlice());
    try std.testing.expectEqualStrings("field-12", req.BNDEJJNBLPM.getSlice());
    try std.testing.expectEqualStrings("field-13", req.OKBMHHFOEMO.getSlice());
    try std.testing.expectEqualStrings("field-14", req.signature.getSlice());
    try std.testing.expectEqualStrings("field-15", req.device_info.getSlice());
    try std.testing.expectEqualStrings("field-177", req.HFCEGDKGHHN.getSlice());
    try std.testing.expect(req.CPDPKMHHCGA);
    try std.testing.expect(req.FHIPAPFFHIA != null);
    try std.testing.expectEqualStrings("field-1", req.FHIPAPFFHIA.?.DNBBMAEJAKJ.getSlice());
    try std.testing.expectEqualStrings("field-2", req.FHIPAPFFHIA.?.INAPODBLEMG.getSlice());
    try std.testing.expectEqualStrings("field-3", req.FHIPAPFFHIA.?.FKOJHHJILFG.getSlice());
    try std.testing.expectEqualStrings("field-4", req.FHIPAPFFHIA.?.LFMCMGNAEHM.getSlice());
    try std.testing.expectEqualStrings("field-5", req.FHIPAPFFHIA.?.EHJPNDHJKEA.getSlice());
    try std.testing.expectEqualStrings("field-6", req.FHIPAPFFHIA.?.IGLDAPFJKJD.getSlice());
    try std.testing.expectEqualStrings("field-7", req.FHIPAPFFHIA.?.MHJMNOLIDNO.getSlice());
    try std.testing.expectEqualStrings("field-853", req.OOIMPECKGDH.getSlice());
    try std.testing.expect(req.LMFMFKIDLAE);
    try std.testing.expectEqualStrings("field-1256", req.local_timezone.getSlice());
    try std.testing.expectEqual(@as(u32, 0xffffffff), req.IFNCKPHGNHE);
    try std.testing.expectEqualStrings("field-1748", req.device_fingerprint.getSlice());
    try std.testing.expectEqualStrings("field-1752", req.OIDAFEIICDN.getSlice());
    try std.testing.expect(req.ALOCCGKADIB != null);
    try std.testing.expectEqualStrings("field-1", req.ALOCCGKADIB.?.PKBMCFMGEJH.getSlice());
    try std.testing.expectEqual(@as(i32, -2), req.ALOCCGKADIB.?.LBAFAALNEHB);
    try std.testing.expectEqual(@as(i32, -3), req.ALOCCGKADIB.?.OEGPNECLKLB);
    try std.testing.expectEqual(@as(i32, -4), req.ALOCCGKADIB.?.LOFKMBPIECD);
    try std.testing.expectEqual(@as(i32, -5), req.ALOCCGKADIB.?.OMLJJNIECNE);
    try std.testing.expectEqual(@as(u32, 0xffffffff), req.IFOCLPDBKPP);
    try std.testing.expectEqual(@as(u32, 0xffffffff), req.BHEEANODBOI);
    try std.testing.expectEqualStrings("field-2043", req.GFIBAAEEJCL.getSlice());
    const encoded = try req.encode(a);
    defer a.free(encoded);
    try std.testing.expectEqualSlices(u8, complete_body, encoded);
}

const QUERY = &.{ 0x22, 0x14, 0x22, 0x06, 0x50, 0xc1, 0x9a, 0x0c, 0x68, 0x03, 0x22, 0x06, 0x50, 0x81, 0x94, 0x09, 0x68, 0x03, 0x50, 0x81, 0x94, 0x09 };
const NOTIFY = &.{ 0x72, 0x14, 0x22, 0x06, 0x50, 0xc1, 0x9a, 0x0c, 0x68, 0x03, 0x22, 0x06, 0x50, 0x81, 0x94, 0x09, 0x68, 0x03, 0x50, 0x81, 0x94, 0x09 };

test "login completion routes use the same-version request, acknowledgement and content roots" {
    try std.testing.expectEqual(@as(?protocol.CmdID, .CmdPlayerLoginFinishCsReq), command_ids.fromWire(87));
    try std.testing.expectEqual(@as(u16, 63), try command_ids.toWire(.CmdPlayerLoginFinishScRsp));
    try std.testing.expectEqual(@as(u16, 7506), try command_ids.toWire(.CmdContentPackageGetDataScRsp));
    try std.testing.expectEqual(@as(u16, 7520), try command_ids.toWire(.CmdContentPackageSyncDataScNotify));
    try std.testing.expectEqual(@as(?protocol.CmdID, null), command_ids.fromWire(63));
    try std.testing.expectEqual(@as(u16, 7534), try command_ids.toWire(.CmdContentPackageGetDataCsReq));
    const a = std.testing.allocator;
    const framed = try Packet.encode(87, &.{}, @constCast(@as([]const u8, &.{})), a);
    defer a.free(framed);
    var parsed = (try Packet.parse(framed, a)).?;
    defer parsed.packet.deinit();
    try std.testing.expectEqual(framed.len, parsed.consumed);
    var req = try parsed.packet.getProto(TestWire.PlayerLoginFinishCsReq, a);
    defer req.deinit();
    const body = try req.encode(a);
    defer a.free(body);
    try std.testing.expectEqualSlices(u8, &.{}, body);
}

test "content query and login notification independently match descriptor bytes" {
    const a = std.testing.allocator;
    var query = try TestWire.login_finish.query(a, &.{ 200001, 150017 }, 150017);
    defer query.deinit();
    var notify = try TestWire.login_finish.notify(a, &.{ 200001, 150017 }, 150017);
    defer notify.deinit();
    const q = try query.encode(a);
    defer a.free(q);
    const n = try notify.encode(a);
    defer a.free(n);
    try std.testing.expectEqualSlices(u8, QUERY, q);
    try std.testing.expectEqualSlices(u8, NOTIFY, n);
    var decoded = try TestWire.ContentPackageGetDataScRsp.decode(QUERY, a);
    defer decoded.deinit();
    try std.testing.expectEqual(@as(u32, 150017), decoded.data.?.cur_content_id);
    try std.testing.expectEqual(@as(u32, 200001), decoded.data.?.content_package_list.items[0].content_id);
    try std.testing.expectEqual(@as(i32, 3), @intFromEnum(decoded.data.?.content_package_list.items[1].status));
}

test "content messages own IDs and empty data remains a present submessage" {
    const a = std.testing.allocator;
    var input = [_]u32{ 200001, 150017 };
    var query = try TestWire.login_finish.query(a, &input, 0);
    defer query.deinit();
    input[0] = 999;
    try std.testing.expectEqual(@as(u32, 200001), query.data.?.content_package_list.items[0].content_id);
    var empty_q = try TestWire.login_finish.query(a, &.{}, 0);
    defer empty_q.deinit();
    var empty_n = try TestWire.login_finish.notify(a, &.{}, 0);
    defer empty_n.deinit();
    const q = try empty_q.encode(a);
    defer a.free(q);
    const n = try empty_n.encode(a);
    defer a.free(n);
    try std.testing.expectEqualSlices(u8, &.{ 0x22, 0x00 }, q);
    try std.testing.expectEqualSlices(u8, &.{ 0x72, 0x00 }, n);
}

test "login acknowledgement retcode gates success and query omits the unconsumed retcode" {
    const a = std.testing.allocator;
    const success = TestWire.PlayerLoginFinishScRsp{};
    const failure = TestWire.PlayerLoginFinishScRsp{ .retcode = 7 };
    const ok = try success.encode(a);
    defer a.free(ok);
    const bad = try failure.encode(a);
    defer a.free(bad);
    try std.testing.expectEqualSlices(u8, &.{}, ok);
    try std.testing.expectEqualSlices(u8, &.{ 0x40, 0x07 }, bad);
    var decoded = try TestWire.PlayerLoginFinishScRsp.decode(&.{ 0x40, 0x07 }, a);
    defer decoded.deinit();
    try std.testing.expectEqual(@as(u32, 7), decoded.retcode);
    var projected = try TestWire.ContentPackageGetDataScRsp.decode(&.{ 0x22, 0x14, 0x22, 0x06, 0x50, 0xc1, 0x9a, 0x0c, 0x68, 0x03, 0x22, 0x06, 0x50, 0x81, 0x94, 0x09, 0x68, 0x03, 0x50, 0x81, 0x94, 0x09, 0x78, 0x07 }, a);
    defer projected.deinit();
    const encoded = try projected.encode(a);
    defer a.free(encoded);
    try std.testing.expectEqualSlices(u8, QUERY, encoded);
}

const REQUEST = &.{ 0x12, 0x10, 0x0a, 0x07, 0x69, 0x67, 0x6e, 0x6f, 0x72, 0x65, 0x64, 0x12, 0x05, 0x76, 0x61, 0x6c, 0x75, 0x65, 0x28, 0x7b, 0x40, 0xf0, 0xbd, 0xf3, 0xd5, 0x89, 0xcf, 0x95, 0x9a, 0x12 };
const RESPONSE = &.{ 0x18, 0xf0, 0xbd, 0xf3, 0xd5, 0x89, 0xcf, 0x95, 0x9a, 0x12, 0x52, 0x13, 0x08, 0x33, 0x10, 0xfe, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0x01, 0x1a, 0x04, 0x00, 0xff, 0x41, 0x80, 0x70, 0x81, 0xde, 0xb7, 0xde, 0x9a, 0xf1, 0xd9, 0xa2, 0x23 };
const BYTES = &.{ 0x00, 0xff, 0x41, 0x80 };

test "heartbeat framing reaches the recovered request and direction-specific IDs" {
    const a = std.testing.allocator;
    try std.testing.expectEqual(@as(?protocol.CmdID, .CmdPlayerHeartBeatCsReq), command_ids.fromWire(44));
    try std.testing.expectEqual(@as(u16, 62), try command_ids.toWire(.CmdPlayerHeartBeatScRsp));
    try std.testing.expectEqual(@as(?protocol.CmdID, null), command_ids.fromWire(62));
    const framed = try Packet.encode(44, &.{}, @constCast(@as([]const u8, REQUEST)), a);
    defer a.free(framed);
    var parsed = (try Packet.parse(framed, a)).?;
    defer parsed.packet.deinit();
    try std.testing.expectEqual(framed.len, parsed.consumed);
    var req = try parsed.packet.getProto(TestWire.PlayerHeartBeatCsReq, a);
    defer req.deinit();
    try std.testing.expectEqual(@as(u64, 0x123456789abcdef0), req.client_time_ms);
    try std.testing.expectEqual(@as(u32, 123), req.download_version);
    try std.testing.expectEqualStrings("ignored", req.sc_data.?.CLAHCINJGNA.getSlice());
    try std.testing.expectEqualStrings("value", req.sc_data.?.DFKHBNCHKBI.getSlice());
    const encoded = try req.encode(a);
    defer a.free(encoded);
    try std.testing.expectEqualSlices(u8, REQUEST, encoded);
}

test "heartbeat output matches descriptor bytes including full-width times and binary data" {
    const a = std.testing.allocator;
    var rsp = try TestWire.heartbeat.reply(a, 0x123456789abcdef0, 0x23456789abcdef01, -2, 51, BYTES);
    defer rsp.deinit();
    const encoded = try rsp.encode(a);
    defer a.free(encoded);
    try std.testing.expectEqualSlices(u8, RESPONSE, encoded);
    var decoded = try TestWire.PlayerHeartBeatScRsp.decode(RESPONSE, a);
    defer decoded.deinit();
    try std.testing.expectEqual(@as(u64, 0x23456789abcdef01), decoded.server_time_ms);
    try std.testing.expectEqual(@as(i64, -2), decoded.download_data.?.time);
    try std.testing.expectEqual(@as(u32, 51), decoded.download_data.?.version);
    try std.testing.expectEqualSlices(u8, BYTES, decoded.download_data.?.data.getSlice());
}

test "heartbeat owns download bytes and preserves present empty download data" {
    const a = std.testing.allocator;
    var source = [_]u8{ 0x00, 0xff, 0x41, 0x80 };
    var rsp = try TestWire.heartbeat.reply(a, 0, 0, 0, 0, &source);
    defer rsp.deinit();
    source[1] = 0;
    try std.testing.expectEqualSlices(u8, BYTES, rsp.download_data.?.data.getSlice());
    var empty = try TestWire.heartbeat.reply(a, 0, 0, 0, 0, &.{});
    defer empty.deinit();
    const encoded = try empty.encode(a);
    defer a.free(encoded);
    try std.testing.expectEqualSlices(u8, &.{ 0x52, 0x00 }, encoded);
}

test "heartbeat request decodes observed download version and uint32 limits" {
    const a = std.testing.allocator;
    // Independent same-version descriptor fixtures, including the DLL-observed 51.
    const fixtures = [_]struct { body: []const u8, version: u32 }{
        .{ .body = &.{}, .version = 0 },
        .{ .body = &.{ 0x28, 0x33 }, .version = 51 },
        .{ .body = &.{ 0x28, 0xff, 0xff, 0xff, 0xff, 0x0f }, .version = 0xffffffff },
    };
    for (fixtures) |fixture| {
        var req = try TestWire.PlayerHeartBeatCsReq.decode(fixture.body, a);
        defer req.deinit();
        try std.testing.expectEqual(fixture.version, req.download_version);
        try std.testing.expectEqual(@as(u64, 0), req.client_time_ms);
        try std.testing.expectEqual(@as(?TestWire.heartbeat.HeartBeatScData, null), req.sc_data);
        const encoded = try req.encode(a);
        defer a.free(encoded);
        try std.testing.expectEqualSlices(u8, fixture.body, encoded);
    }
}

const events = @import("services/events.zig");
const postLoginRequestsWire = protocol.client.post_login;
const test_allocator = std.testing.allocator;

fn output(ctx: *anyopaque, _: []const u8) void {
    const called: *bool = @ptrCast(@alignCast(ctx));
    called.* = true;
}
fn makeSession(kcp: *Kcp) Session {
    return sessionFor(kcp, test_allocator);
}
fn append(message: *std.ArrayList(u8), id: u16, body: []const u8) !void {
    const framed = try Packet.encode(id, &.{}, @constCast(body), test_allocator);
    defer test_allocator.free(framed);
    try message.appendSlice(framed);
}

// Full same-version Python protobuf descriptors, independent of these Zig structs.
const prefs_request: []const u8 = &.{ 0x7a, 0x0f, 0x18, 0x81, 0x80, 0x80, 0x80, 0x0f, 0x6a, 0x07, 0x00, 0xff, 0x70, 0x72, 0x65, 0x66, 0x73 };
const prefs_response: []const u8 = &.{ 0x10, 0x81, 0x80, 0x80, 0x80, 0x0f };
const join_request: []const u8 = &.{ 0x3a, 0x18, 0x3a, 0x0a, 0xe5, 0x90, 0x8d, 0xe5, 0xad, 0x97, 0xf0, 0x9f, 0x99, 0x82, 0x50, 0xc4, 0xe6, 0x88, 0x89, 0x01, 0x78, 0x81, 0x80, 0x80, 0x80, 0x0f, 0x3a, 0x04, 0x50, 0x07, 0x78, 0x08 };
const join_response: []const u8 = &.{ 0x12, 0x18, 0x3a, 0x0a, 0xe5, 0x90, 0x8d, 0xe5, 0xad, 0x97, 0xf0, 0x9f, 0x99, 0x82, 0x50, 0xc4, 0xe6, 0x88, 0x89, 0x01, 0x78, 0x81, 0x80, 0x80, 0x80, 0x0f, 0x12, 0x04, 0x50, 0x07, 0x78, 0x08 };
const shop_request: []const u8 = &.{ 0x60, 0x03 };
const shop_response: []const u8 = &.{ 0x40, 0x03 };
const prefs_empty_child: []const u8 = &.{ 0x7a, 0x00 };

test "PostLoginRequests logged request batch reaches actual Session and native responses" {
    var called = false;
    var kcp = try Kcp.init(test_allocator, 1, 2, &called, output);
    defer kcp.deinit();
    var session = makeSession(&kcp);
    var message = std.ArrayList(u8).init(test_allocator);
    defer message.deinit();
    try append(&message, 7434, &.{});
    try append(&message, 2223, &.{});
    try append(&message, 6160, prefs_request);
    try append(&message, 3860, join_request);
    try append(&message, 10088, &.{});
    try append(&message, 1534, shop_request);
    try append(&message, 5, &.{});
    try session.onMessage(message.items);
    try std.testing.expect(!called);
    const expected = [_]u16{ 7406, 2202, 6116, 3816, 10091, 1525 };
    const bodies = [_][]const u8{ &.{}, &.{}, prefs_response, join_response, &.{}, shop_response };
    try std.testing.expectEqual(expected.len, kcp.snd_queue.items.len);
    for (expected, bodies, kcp.snd_queue.items) |response, body, queued| {
        var parsed = (try Packet.parse(queued.data, test_allocator)).?;
        defer parsed.packet.deinit();
        try std.testing.expectEqual(response, parsed.packet.cmd_id);
        try std.testing.expectEqual(queued.data.len, parsed.consumed);
        try std.testing.expectEqualSlices(u8, body, parsed.packet.body);
        try std.testing.expectError(error.UnadaptedRequest, guard.resolve(response));
    }
    try std.testing.expectEqual(@as(u16, 93), @intFromEnum(protocol.CmdID.CmdPlayerLogoutCsReq));
    try std.testing.expectEqual(@as(u16, 5), try command_ids.toWire(.CmdPlayerLogoutCsReq));
}

test "PostLoginRequests repeated prefs updates ack IDs without consuming legacy field tags" {
    var called = false;
    var kcp = try Kcp.init(test_allocator, 1, 2, &called, output);
    defer kcp.deinit();
    var session = makeSession(&kcp);
    var message = std.ArrayList(u8).init(test_allocator);
    defer message.deinit();
    for (0..11) |_| try append(&message, 6160, prefs_request);
    try append(&message, 6160, prefs_empty_child);
    try append(&message, 3860, &.{});
    try append(&message, 1534, &.{});
    try session.onMessage(message.items);
    try std.testing.expectEqual(@as(usize, 14), kcp.snd_queue.items.len);
    for (kcp.snd_queue.items[0..11]) |queued| {
        var parsed = (try Packet.parse(queued.data, test_allocator)).?;
        defer parsed.packet.deinit();
        try std.testing.expectEqual(@as(u16, 6116), parsed.packet.cmd_id);
        try std.testing.expectEqualSlices(u8, prefs_response, parsed.packet.body);
    }
    for (kcp.snd_queue.items[11..]) |queued| {
        var parsed = (try Packet.parse(queued.data, test_allocator)).?;
        defer parsed.packet.deinit();
        try std.testing.expectEqual(@as(usize, 0), parsed.packet.body.len);
    }
}

test "PostLoginRequests prefs payload preserves binary bytes and TextJoin preserves Unicode and IDs" {
    var req = try postLoginRequestsWire.UpdateServerPrefsDataCsReq.decode(prefs_request, test_allocator);
    defer req.deinit();
    try std.testing.expectEqual(@as(u32, 0xf0000001), req.server_prefs.?.server_prefs_id);
    try std.testing.expectEqualSlices(u8, &.{ 0, 255, 'p', 'r', 'e', 'f', 's' }, req.server_prefs.?.data.getSlice());
    var join = try postLoginRequestsWire.TextJoinBatchSaveCsReq.decode(join_request, test_allocator);
    defer join.deinit();
    try std.testing.expectEqual(@as(usize, 2), join.values.items.len);
    try std.testing.expectEqualSlices(u8, &.{ 0xe5, 0x90, 0x8d, 0xe5, 0xad, 0x97, 0xf0, 0x9f, 0x99, 0x82 }, join.values.items[0].BALCBBEBHNB.getSlice());
    try std.testing.expectEqual(@as(u32, 0x11223344), join.values.items[0].NBKPPPJAOCE);
    try std.testing.expectEqual(@as(u32, 0xf0000001), join.values.items[0].HKBMDGDNEJO);
}

test "PostLoginRequests missing or truncated prefs and TextJoin do not queue success replies" {
    // Production handlers provide an arena: protobuf partial decode allocations are arena-owned.
    var arena = std.heap.ArenaAllocator.init(test_allocator);
    defer arena.deinit();
    const request_allocator = arena.allocator();
    var called = false;
    var kcp = try Kcp.init(test_allocator, 1, 2, &called, output);
    defer kcp.deinit();
    var session = makeSession(&kcp);
    const missing = Packet{ .allocator = test_allocator, .cmd_id = 6160, .head = @constCast(@as([]const u8, &.{})), .body = @constCast(@as([]const u8, &.{})) };
    try std.testing.expectError(error.UnadaptedRequest, events.onUpdateServerPrefsData(&session, &missing, request_allocator));
    const bad_prefs = Packet{ .allocator = test_allocator, .cmd_id = 6160, .head = @constCast(@as([]const u8, &.{})), .body = @constCast(prefs_request[0 .. prefs_request.len - 1]) };
    if (events.onUpdateServerPrefsData(&session, &bad_prefs, request_allocator)) |_| return error.MalformedPrefsAccepted else |_| {}
    const bad_join = Packet{ .allocator = test_allocator, .cmd_id = 3860, .head = @constCast(@as([]const u8, &.{})), .body = @constCast(join_request[0 .. join_request.len - 1]) };
    if (events.onTextJoinBatchSave(&session, &bad_join, request_allocator)) |_| return error.MalformedTextJoinAccepted else |_| {}
    try std.testing.expectEqual(@as(usize, 0), kcp.snd_queue.items.len);
}

// Generated by the full independent Python descriptor, not the Zig field descriptors.
const drink_response: []const u8 = &.{ 0x20, 0x01, 0x30, 0x0b };

test "DrinkMaker initialization reaches Session with valid Day1 Sequence11" {
    var called = false;
    var kcp = try Kcp.init(test_allocator, 1, 2, &called, output);
    defer kcp.deinit();
    var session = makeSession(&kcp);
    var message = std.ArrayList(u8).init(test_allocator);
    defer message.deinit();
    // A repeat must still use the populated override, bypassing the legacy empty DummyHandler.
    try append(&message, 6990, &.{});
    try append(&message, 6990, &.{});
    try session.onMessage(message.items);
    try std.testing.expect(!called);
    try std.testing.expectEqual(@as(usize, 2), kcp.snd_queue.items.len);
    for (kcp.snd_queue.items) |queued| {
        var parsed = (try Packet.parse(queued.data, test_allocator)).?;
        defer parsed.packet.deinit();
        try std.testing.expectEqual(@as(u16, 6996), parsed.packet.cmd_id);
        try std.testing.expectEqualSlices(u8, drink_response, parsed.packet.body);
    }
    try std.testing.expectEqual(protocol.CmdID.CmdGetDrinkMakerDataCsReq, try guard.resolve(6990));
    try std.testing.expectError(error.UnadaptedRequest, guard.resolve(6996));
    try std.testing.expectEqual(@as(u16, 6996), try command_ids.toWire(.CmdGetDrinkMakerDataScRsp));
}

test "DrinkMaker independent response uses native day and sequence tags" {
    var decoded = try postLoginRequestsWire.GetDrinkMakerDataScRsp.decode(drink_response, test_allocator);
    defer decoded.deinit();
    try std.testing.expectEqual(@as(u32, 1), decoded.day);
    try std.testing.expectEqual(@as(u32, 11), decoded.sequence_id);
    const encoded = try (postLoginRequestsWire.GetDrinkMakerDataScRsp{ .day = 1, .sequence_id = 11 }).encode(test_allocator);
    defer test_allocator.free(encoded);
    try std.testing.expectEqualSlices(u8, drink_response, encoded);
}

test "DrinkMakerCheers separate native waiter replies alongside original DrinkMaker" {
    var called = false;
    var kcp = try Kcp.init(test_allocator, 1, 2, &called, output);
    defer kcp.deinit();
    var session = makeSession(&kcp);
    var message = std.ArrayList(u8).init(test_allocator);
    defer message.deinit();
    try append(&message, 6983, &.{});
    try append(&message, 6990, &.{});
    try append(&message, 6983, &.{});
    try session.onMessage(message.items);
    try std.testing.expect(!called);
    try std.testing.expectEqual(@as(usize, 3), kcp.snd_queue.items.len);
    const expected = [_]u16{ 6999, 6996, 6999 };
    for (kcp.snd_queue.items, expected) |queued, id| {
        var parsed = (try Packet.parse(queued.data, test_allocator)).?;
        defer parsed.packet.deinit();
        try std.testing.expectEqual(id, parsed.packet.cmd_id);
        // Empty Cheers state is independently valid in OFANJNFJCGL; original needs day/sequence.
        try std.testing.expectEqualSlices(u8, if (id == 6996) drink_response else &.{}, parsed.packet.body);
    }
    try std.testing.expectEqual(protocol.CmdID.CmdDrinkMakerCheersGetDataCsReq, try guard.resolve(6983));
    try std.testing.expectError(error.UnadaptedRequest, guard.resolve(6999));
    try std.testing.expectEqual(@as(u16, 6999), try command_ids.toWire(.CmdDrinkMakerCheersGetDataScRsp));
}
