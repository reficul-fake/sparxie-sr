const std = @import("std");
const protocol = @import("protocol");
const TestWire = protocol.client;
const C = @import("manager/config_mgr.zig");
const Completion = @import("MissionCompletion.zig");
const Session = @import("Session.zig");
const Packet = @import("Packet.zig");
const Kcp = @import("Kcp.zig");
const service = @import("services/mission.zig");
const test_allocator = std.testing.allocator;
// Independently encoded with Google protobuf, using formal KHKJONMCECE fields.
const reference = &[_]u8{ 0x4a, 0x03, 0x0a, 0xac, 0x02, 0x7a, 0x04, 0xc6, 0x8d, 0xa1, 0x32 };
const config_sample = "{\"format\":\"MissionCompletionConfig/4.5.51/v1\",\"finished_sub_mission_ids\":[105400006]}";
fn output(_: *anyopaque, _: []const u8) void {}

test "MissionData independent descriptor identifies login completion lists and retcode" {
    const rsp = try TestWire.mission_status.dataReply(test_allocator, &.{ 10, 300 }, &.{105400006});
    defer rsp.deinit();
    const bytes = try rsp.encode(test_allocator);
    defer test_allocator.free(bytes);
    try std.testing.expectEqualSlices(u8, reference, bytes);
    var decoded = try TestWire.GetMissionDataScRsp.decode(reference, test_allocator);
    defer decoded.deinit();
    try std.testing.expectEqualSlices(u32, &.{ 10, 300 }, decoded.finished_main_mission_id_list.items);
    try std.testing.expectEqualSlices(u32, &.{105400006}, decoded.finished_sub_mission_id_list.items);
    decoded.retcode = 7;
    const error_bytes = try decoded.encode(test_allocator);
    defer test_allocator.free(error_bytes);
    try std.testing.expectEqualSlices(u8, &.{ 0x30, 0x07, 0x4a, 0x03, 0x0a, 0xac, 0x02, 0x7a, 0x04, 0xc6, 0x8d, 0xa1, 0x32 }, error_bytes);
}

test "MissionData actual login request returns complete same-version resource through KCP" {
    const old = C.global_game_config_cache;
    defer C.global_game_config_cache = old;
    var arena = std.heap.ArenaAllocator.init(test_allocator);
    defer arena.deinit();
    C.global_game_config_cache.main_mission_config = try C.loadConfig(C.MiscConfig.MainMissionConfig, C.MiscConfig.parseMainMissionConfig, arena.allocator(), "../resources/MainMission.json");
    C.global_game_config_cache.mission_completion = try Completion.load(arena.allocator(), "../resources/MissionCompletionConfig.json");
    var context: u8 = 0;
    var kcp = try Kcp.init(test_allocator, 1, 2, &context, output);
    defer kcp.deinit();
    var session = Session.init(std.net.Address.initIp4(.{ 127, 0, 0, 1 }, 0), &kcp, test_allocator, test_allocator, &C.global_game_config_cache);
    defer session.deinit();
    const input = try Packet.encode(1234, &.{}, &.{}, test_allocator);
    defer test_allocator.free(input);
    try session.onMessage(input);
    // The real response is fragmented. Reconstruct its one framed message from
    // the ordered outbound queue, without a live socket or extra transport run.
    try std.testing.expect(kcp.snd_queue.items.len > 1);
    var joined = std.ArrayList(u8).init(test_allocator);
    defer joined.deinit();
    for (kcp.snd_queue.items, 0..) |segment, i| {
        try std.testing.expectEqual(@as(u8, @intCast(kcp.snd_queue.items.len - i - 1)), segment.frg);
        try joined.appendSlice(segment.data);
    }
    var parsed = (try Packet.parse(joined.items, test_allocator)).?;
    defer parsed.packet.deinit();
    try std.testing.expectEqual(@as(u16, 1225), parsed.packet.cmd_id);
    try std.testing.expectEqual(joined.items.len, parsed.consumed);
    var digest: [32]u8 = undefined;
    std.crypto.hash.sha2.Sha256.hash(parsed.packet.body, &digest, .{});
    const hex = std.fmt.bytesToHex(digest, .lower);
    // Full reference independently generated from the same source tables.
    try std.testing.expectEqualStrings("36f09164def026d436bcde0fc14405d33dff181f3576f512ab2cd60365dd3978", &hex);
    const rsp = try TestWire.GetMissionDataScRsp.decode(parsed.packet.body, test_allocator);
    defer rsp.deinit();
    try std.testing.expectEqual(@as(usize, 2181), rsp.finished_main_mission_id_list.items.len);
    try std.testing.expectEqual(@as(usize, 16016), rsp.finished_sub_mission_id_list.items.len);
    try std.testing.expectEqualSlices(u32, C.global_game_config_cache.mission_completion.?.finished_sub_mission_ids.items, rsp.finished_sub_mission_id_list.items);
    try std.testing.expect(std.mem.indexOfScalar(u32, rsp.finished_sub_mission_id_list.items, 105400006) != null);
    // Explicit finish tasks absent from the text-only SubMission Excel table.
    for ([_]u32{ 105441342, 105441343, 105441346, 801515507 }) |id| {
        try std.testing.expect(std.mem.indexOfScalar(u32, rsp.finished_sub_mission_id_list.items, id) != null);
    }
}

test "MissionData malformed completion resources and missing cache cannot publish success" {
    try std.testing.expectError(error.EmptyMissionCompletion, Completion.parse(test_allocator, "{\"format\":\"MissionCompletionConfig/4.5.51/v1\",\"finished_sub_mission_ids\":[]}"));
    try std.testing.expectError(error.InvalidMissionCompletionId, Completion.parse(test_allocator, "{\"format\":\"MissionCompletionConfig/4.5.51/v1\",\"finished_sub_mission_ids\":[1,1]}"));
    try std.testing.expectError(error.InvalidMissionCompletionId, Completion.parse(test_allocator, "{\"format\":\"MissionCompletionConfig/4.5.51/v1\",\"finished_sub_mission_ids\":[0]}"));
    const old = C.global_game_config_cache;
    defer C.global_game_config_cache = old;
    C.global_game_config_cache.mission_completion = null;
    var context: u8 = 0;
    var kcp = try Kcp.init(test_allocator, 1, 2, &context, output);
    defer kcp.deinit();
    var session = Session.init(std.net.Address.initIp4(.{ 127, 0, 0, 1 }, 0), &kcp, test_allocator, test_allocator, &C.global_game_config_cache);
    defer session.deinit();
    const packet = Packet{ .cmd_id = 1234, .head = &.{}, .body = &.{}, .allocator = test_allocator };
    try std.testing.expectError(error.MissingMissionCompletionConfig, service.onGetMissionData(&session, &packet, test_allocator));
    try std.testing.expectEqual(@as(usize, 0), kcp.snd_queue.items.len);
}

const scene = @import("services/scene.zig");
const NpcRewardWire = protocol.client.npc_reward;

// Independent Google protobuf fixtures from the current formal descriptor.
const request_bytes: []const u8 = &.{ 0x10, 0x89, 0x27 };
const response_bytes: []const u8 = &.{ 0x10, 0x89, 0x27, 0x42, 0x04, 0xd8, 0x10, 0xd6, 0x10 };
const nonzero_response_bytes: []const u8 = &.{ 0x50, 0x07 };

fn sessionFor(kcp: *Kcp) Session {
    return Session.init(std.net.Address.initIp4(.{ 127, 0, 0, 1 }, 0), kcp, test_allocator, test_allocator, &C.global_game_config_cache);
}
test "ExistingBusinessNpcReward current dispatch retains NPC echo and fixed packed events" {
    var ctx: u8 = 0;
    var kcp = try Kcp.init(test_allocator, 1, 2, &ctx, output);
    defer kcp.deinit();
    var session = sessionFor(&kcp);
    const frame = try Packet.encode(2134, &.{}, @constCast(request_bytes), test_allocator);
    defer test_allocator.free(frame);
    try session.onMessage(frame);
    try std.testing.expectEqual(@as(usize, 1), kcp.snd_queue.items.len);
    var parsed = (try Packet.parse(kcp.snd_queue.items[0].data, test_allocator)).?;
    defer parsed.packet.deinit();
    try std.testing.expectEqual(@as(u16, 2125), parsed.packet.cmd_id);
    try std.testing.expectEqualSlices(u8, response_bytes, parsed.packet.body);
    var rsp = try NpcRewardWire.GetNpcTakenRewardScRsp.decode(parsed.packet.body, test_allocator);
    defer rsp.deinit();
    try std.testing.expectEqual(@as(u32, 5001), rsp.npc_id);
    try std.testing.expectEqual(@as(u32, 0), rsp.retcode);
    try std.testing.expectEqualSlices(u32, &.{ 2136, 2134 }, rsp.talk_event_list.items);
    var error_rsp = NpcRewardWire.GetNpcTakenRewardScRsp.init(test_allocator);
    defer error_rsp.deinit();
    error_rsp.retcode = 7;
    const encoded = try error_rsp.encode(test_allocator);
    defer test_allocator.free(encoded);
    try std.testing.expectEqualSlices(u8, nonzero_response_bytes, encoded);
}
test "ExistingBusinessNpcReward truncated NPC field queues no success response" {
    var ctx: u8 = 0;
    var kcp = try Kcp.init(test_allocator, 1, 2, &ctx, output);
    defer kcp.deinit();
    var session = sessionFor(&kcp);
    const packet = Packet{ .cmd_id = 2134, .head = &.{}, .body = @constCast(&[_]u8{ 0x10, 0x80 }), .allocator = test_allocator };
    if (scene.onGetNpcTakenReward(&session, &packet, test_allocator)) |_| return error.MalformedRequestAccepted else |_| {}
    try std.testing.expectEqual(@as(usize, 0), kcp.snd_queue.items.len);
}
