const std = @import("std");

const protocol = @import("protocol");
const TestWire = protocol.client;
const command_ids = @import("protocol").client.commands;
const Packet = @import("Packet.zig");

test "confirmed command IDs and unknown commands" {
    @setEvalBranchQuota(20000);
    inline for (command_ids.mappings) |entry| {
        try std.testing.expectEqual(entry.wire, try command_ids.toWire(entry.semantic));
        if (entry.request) {
            try std.testing.expectEqual(@as(?protocol.CmdID, entry.semantic), command_ids.fromWire(entry.wire));
        } else {
            try std.testing.expectEqual(@as(?protocol.CmdID, null), command_ids.fromWire(entry.wire));
        }
    }
    try std.testing.expectEqual(@as(?protocol.CmdID, null), command_ids.fromWire(65535));
    try std.testing.expectError(error.UnconfirmedCommand, command_ids.toWire(.CmdMuseumRandomEventQueryScRsp));
    try std.testing.expectEqual(@as(?protocol.CmdID, .CmdPlayerLoginCsReq), command_ids.fromWire(34));
    try std.testing.expectEqual(@as(u16, 25), try command_ids.toWire(.CmdPlayerLoginScRsp));
}

test "GetToken response matches independent protobuf bytes" {
    const allocator = std.testing.allocator;
    const rsp = TestWire.PlayerGetTokenScRsp{ .retcode = 7, .authkey = .{ .Const = "key" }, .uid = 1 };
    const encoded = try rsp.encode(allocator);
    defer allocator.free(encoded);
    try std.testing.expectEqualSlices(u8, &.{ 0x18, 0x07, 0x2a, 0x03, 0x6b, 0x65, 0x79, 0x78, 0x01 }, encoded);
}

test "login response and nested basic info match independent protobuf bytes" {
    const allocator = std.testing.allocator;
    const rsp = TestWire.PlayerLoginScRsp{
        .retcode = 7,
        .stamina = 300,
        .server_timestamp_ms = 123456789,
        .cur_timezone = -480,
        .login_random = 0x123456789abcdef0,
        .basic_info = .{
            .nickname = .{ .Const = "test" },
            .level = 70,
            .exp = 10,
            .stamina = 300,
            .mcoin = 101,
            .hcoin = 102,
            .scoin = 103,
            .world_level = 6,
        },
    };
    const encoded = try rsp.encode(allocator);
    defer allocator.free(encoded);
    try std.testing.expectEqualSlices(u8, &.{ 0x22, 0x15, 0x0a, 0x04, 0x74, 0x65, 0x73, 0x74, 0x10, 0x46, 0x18, 0x0a, 0x20, 0xac, 0x02, 0x28, 0x65, 0x30, 0x66, 0x38, 0x67, 0x40, 0x06, 0x28, 0x07, 0x48, 0xac, 0x02, 0x58, 0x95, 0x9a, 0xef, 0x3a, 0x60, 0xa0, 0xfc, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0x01, 0x70, 0xf0, 0xbd, 0xf3, 0xd5, 0x89, 0xcf, 0x95, 0x9a, 0x12 }, encoded);
    var decoded = try TestWire.PlayerLoginScRsp.decode(encoded, allocator);
    defer decoded.deinit();
    try std.testing.expectEqual(rsp.login_random, decoded.login_random);
    try std.testing.expectEqual(rsp.cur_timezone, decoded.cur_timezone);
    try std.testing.expectEqual(rsp.basic_info.?.world_level, decoded.basic_info.?.world_level);
}

test "framed login packet reaches the target request decoder" {
    const allocator = std.testing.allocator;
    const framed = try Packet.encode(34, &.{}, @constCast(@as([]const u8, &.{ 0x0a, 0x14, 0x69, 0x67, 0x6e, 0x6f, 0x72, 0x65, 0x64, 0x20, 0x73, 0x6f, 0x75, 0x72, 0x63, 0x65, 0x20, 0x66, 0x69, 0x65, 0x6c, 0x64, 0x30, 0xf0, 0xbd, 0xf3, 0xd5, 0x89, 0xcf, 0x95, 0x9a, 0x12 })), allocator);
    defer allocator.free(framed);
    var result = (try Packet.parse(framed, allocator)).?;
    defer result.packet.deinit();
    try std.testing.expectEqual(framed.len, result.consumed);
    try std.testing.expectEqual(@as(?protocol.CmdID, .CmdPlayerLoginCsReq), command_ids.fromWire(result.packet.cmd_id));
    var req = try result.packet.getProto(TestWire.PlayerLoginCsReq, allocator);
    defer req.deinit();
    try std.testing.expectEqual(@as(u64, 0x123456789abcdef0), req.login_random);
}

test {
    _ = @import("activity_schedule_test.zig");
    _ = @import("assist_test.zig");
    _ = @import("avatar_test.zig");
    _ = @import("business_chat_test.zig");
    _ = @import("business_proxy_test.zig");
    _ = @import("challenge_start_test.zig");
    _ = @import("consumer_test.zig");
    _ = @import("cur_battle_test.zig");
    _ = @import("friend_record_test.zig");
    _ = @import("gacha_test.zig");
    _ = @import("interact_prop_test.zig");
    _ = @import("login_initialization_test.zig");
    _ = @import("mission_data_test.zig");
    _ = @import("nested_queries_test.zig");
    _ = @import("pet_test.zig");
    _ = @import("player_board_test.zig");
    _ = @import("pve_battle_result_test.zig");
    _ = @import("quest_test.zig");
    _ = @import("replace_lineup_test.zig");
    _ = @import("request_guard_test.zig");
    _ = @import("scene_test.zig");
    _ = @import("scene_battle_test.zig");
    _ = @import("scene_requests_test.zig");
    _ = @import("scene_state_test.zig");
    _ = @import("take_challenge_reward_test.zig");
    _ = @import("trial_runtime_test.zig");
    _ = @import("video_version_key_test.zig");
}
