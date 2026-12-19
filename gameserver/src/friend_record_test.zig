const std = @import("std");
const protocol = @import("protocol");
const Session = @import("Session.zig");
const Packet = @import("Packet.zig");
const Kcp = @import("Kcp.zig");
const C = @import("manager/config_mgr.zig");
const challenge = @import("services/challenge.zig");
const FriendRecordWire = protocol.client.friend_record;
const test_allocator = std.testing.allocator;
// Independent Google protobuf fixtures using formal tags and named consumer roles.
const request_bytes: []const u8 = &.{ 0x28, 0x92, 0x21 };
const response_bytes: []const u8 = &.{ 0x3a, 0x16, 0x52, 0x12, 0x08, 0x4d, 0x30, 0x01, 0x4a, 0x07, 0x0a, 0x05, 0x08, 0x06, 0x10, 0xe4, 0x0b, 0x58, 0x01, 0x60, 0xbb, 0x17, 0x68, 0x65, 0x3a, 0x16, 0x52, 0x12, 0x08, 0x4d, 0x30, 0x01, 0x4a, 0x07, 0x0a, 0x05, 0x08, 0x06, 0x10, 0xe4, 0x0b, 0x58, 0x01, 0x60, 0xbb, 0x17, 0x68, 0x66, 0x58, 0x92, 0x21 };
const empty_response_bytes: []const u8 = &.{ 0x58, 0x92, 0x21 };

fn fixture(allocator: std.mem.Allocator) !void {
    var groups = std.ArrayList(C.ChallengeConfig.ChallengePeakGroup).init(allocator);
    for ([_]u32{ 101, 102 }) |id| try groups.append(.{ .id = id, .boss_level_id = 3003 });
    C.global_game_config_cache.challenge_peak_group_config = .{ .challenge_peak_group = groups };
    var bosses = std.ArrayList(C.ChallengeConfig.ChallengePeakBoss).init(allocator);
    var buffs = std.ArrayList(u32).init(allocator);
    try buffs.append(77);
    try bosses.append(.{ .id = 3003, .buff_list = buffs, .hard_tag_list = std.ArrayList(u32).init(allocator) });
    C.global_game_config_cache.challenge_peak_boss_config = .{ .challenge_peak_boss_config = bosses };
}
fn output(_: *anyopaque, _: []const u8) void {}
fn sessionFor(kcp: *Kcp) Session {
    return Session.init(std.net.Address.initIp4(.{ 127, 0, 0, 1 }, 0), kcp, test_allocator, test_allocator, &C.global_game_config_cache);
}
fn invoke(session: *Session, body: []const u8) !void {
    const packet = Packet{ .cmd_id = 2953, .head = &.{}, .body = @constCast(body), .allocator = test_allocator };
    try challenge.onGetFriendBattleRecordDetail(session, &packet, test_allocator);
}
fn expectReply(kcp: *Kcp, expected: []const u8) !void {
    try std.testing.expectEqual(@as(usize, 1), kcp.snd_queue.items.len);
    var parsed = (try Packet.parse(kcp.snd_queue.items[0].data, test_allocator)).?;
    defer parsed.packet.deinit();
    try std.testing.expectEqual(@as(u16, 2944), parsed.packet.cmd_id);
    try std.testing.expectEqualSlices(u8, expected, parsed.packet.body);
}
test "ExistingBusinessFriendRecord configured groups return current wire layout and valid Eidolon default" {
    var arena = std.heap.ArenaAllocator.init(test_allocator);
    defer arena.deinit();
    try fixture(arena.allocator());
    defer C.global_game_config_cache = undefined;
    var ctx: u8 = 0;
    var kcp = try Kcp.init(test_allocator, 1, 2, &ctx, output);
    defer kcp.deinit();
    var session = sessionFor(&kcp);
    const frame = try Packet.encode(2953, &.{}, @constCast(request_bytes), test_allocator);
    defer test_allocator.free(frame);
    try session.onMessage(frame);
    try expectReply(&kcp, response_bytes);
    var parsed = (try Packet.parse(kcp.snd_queue.items[0].data, test_allocator)).?;
    defer parsed.packet.deinit();
    var rsp = try FriendRecordWire.GetFriendBattleRecordDetailScRsp.decode(parsed.packet.body, test_allocator);
    defer rsp.deinit();
    try std.testing.expectEqual(@as(u32, 4242), rsp.uid);
    const first = &rsp.peak_records.items[0].boss_record.?.lineup.?.avatar_list.items[0];
    const second = &rsp.peak_records.items[1].boss_record.?.lineup.?.avatar_list.items[0];
    try std.testing.expectEqual(@as(u32, 0), first.eidolon_level);
    try std.testing.expectEqual(@as(u32, 1508), first.id);
    try std.testing.expectEqual(@as(i32, 6), @intFromEnum(first.avatar_type));
    first.id = 9999;
    try std.testing.expectEqual(@as(u32, 1508), second.id);
}
test "ExistingBusinessFriendRecord empty or unmatched groups succeed and malformed or missing buff fails" {
    var arena = std.heap.ArenaAllocator.init(test_allocator);
    defer arena.deinit();
    try fixture(arena.allocator());
    defer C.global_game_config_cache = undefined;
    var ctx: u8 = 0;
    for ([_]bool{ false, true }) |empty| {
        var kcp = try Kcp.init(test_allocator, 1, 2, &ctx, output);
        defer kcp.deinit();
        var session = sessionFor(&kcp);
        if (empty) C.global_game_config_cache.challenge_peak_group_config.challenge_peak_group.clearRetainingCapacity() else C.global_game_config_cache.challenge_peak_boss_config.challenge_peak_boss_config.items[0].id = 999;
        try invoke(&session, request_bytes);
        try expectReply(&kcp, empty_response_bytes);
    }
    try fixture(arena.allocator());
    C.global_game_config_cache.challenge_peak_boss_config.challenge_peak_boss_config.items[0].buff_list.clearRetainingCapacity();
    var kcp = try Kcp.init(test_allocator, 1, 2, &ctx, output);
    defer kcp.deinit();
    var session = sessionFor(&kcp);
    try std.testing.expectError(error.MissingChallengePeakBuffConfig, invoke(&session, request_bytes));
    if (invoke(&session, &.{ 0x28, 0x80 })) |_| return error.MalformedRequestAccepted else |_| {}
    try std.testing.expectEqual(@as(usize, 0), kcp.snd_queue.items.len);
}
