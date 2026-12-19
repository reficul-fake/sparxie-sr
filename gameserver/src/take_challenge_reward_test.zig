const std = @import("std");
const protocol = @import("protocol");
const Session = @import("Session.zig");
const Packet = @import("Packet.zig");
const Kcp = @import("Kcp.zig");
const C = @import("manager/config_mgr.zig");
const challenge = @import("services/challenge.zig");
const ChallengeWire = protocol.client.challenge;
const test_allocator = std.testing.allocator;
// Independent Google protobuf fixtures; reward ItemList presence is required.
const request_0: []const u8 = &.{ 0x48, 0xd0, 0x0f };
const response_0: []const u8 = &.{ 0x10, 0xd0, 0x0f, 0x7a, 0x04, 0x48, 0x24, 0x5a, 0x00 };
const request_1: []const u8 = &.{ 0x48, 0xd1, 0x0f };
const response_1: []const u8 = &.{ 0x10, 0xd1, 0x0f, 0x7a, 0x04, 0x48, 0x0c, 0x5a, 0x00 };

fn output(_: *anyopaque, _: []const u8) void {}
fn sessionFor(kcp: *Kcp) Session {
    return Session.init(std.net.Address.initIp4(.{ 127, 0, 0, 1 }, 0), kcp, test_allocator, test_allocator, &C.global_game_config_cache);
}
test "ExistingBusinessTakeReward dispatch returns current stars and non-null empty rewards" {
    var ctx: u8 = 0;
    for ([_][]const u8{ request_0, request_1 }, [_][]const u8{ response_0, response_1 }, [_]u32{ 36, 12 }) |body, expected, stars| {
        var kcp = try Kcp.init(test_allocator, 1, 2, &ctx, output);
        defer kcp.deinit();
        var session = sessionFor(&kcp);
        const frame = try Packet.encode(1768, &.{}, @constCast(body), test_allocator);
        defer test_allocator.free(frame);
        try session.onMessage(frame);
        try std.testing.expectEqual(@as(usize, 1), kcp.snd_queue.items.len);
        var parsed = (try Packet.parse(kcp.snd_queue.items[0].data, test_allocator)).?;
        defer parsed.packet.deinit();
        try std.testing.expectEqual(@as(u16, 1764), parsed.packet.cmd_id);
        try std.testing.expectEqualSlices(u8, expected, parsed.packet.body);
        var rsp = try ChallengeWire.TakeChallengeRewardScRsp.decode(parsed.packet.body, test_allocator);
        defer rsp.deinit();
        try std.testing.expectEqual(@as(usize, 1), rsp.taken_reward_list.items.len);
        try std.testing.expectEqual(stars, rsp.taken_reward_list.items[0].star_count);
        const reward = rsp.taken_reward_list.items[0].reward orelse return error.NullReward;
        try std.testing.expectEqual(@as(usize, 0), reward.item_list.items.len);
    }
}
