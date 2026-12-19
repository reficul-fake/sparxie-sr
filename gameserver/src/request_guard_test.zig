const std = @import("std");
const guard = @import("RequestGuard.zig");
const command_ids = @import("protocol").client.commands;

test "RequestGuard permits adapted requests and rejects unadapted input" {
    try std.testing.expectEqual(.CmdPlayerLoginCsReq, try guard.resolve(34));
    try std.testing.expectEqual(.CmdPlayerHeartBeatCsReq, try guard.resolve(44));
    try std.testing.expectEqual(.CmdGetChallengeGroupStatisticsCsReq, try guard.resolve(1721));
    try std.testing.expectEqual(.CmdGetPlayerDetailInfoCsReq, try guard.resolve(2905));
    try std.testing.expectEqual(.CmdGetPrivateChatHistoryCsReq, try guard.resolve(3960));
    try std.testing.expectError(error.UnadaptedRequest, guard.resolve(2975));
    try std.testing.expectError(error.UnadaptedRequest, guard.resolve(3916));
    try std.testing.expectError(error.UnadaptedRequest, guard.resolve(65535));
    // A confirmed response is never an inbound request.
    try std.testing.expectError(error.UnadaptedRequest, guard.resolve(25));
    try std.testing.expectError(error.UnadaptedRequest, guard.resolve(325));
}

test "RequestGuard disconnects unconfirmed sends and leaves other errors to existing handling" {
    try std.testing.expect(guard.shouldDisconnect(error.UnadaptedRequest));
    try std.testing.expectError(error.UnconfirmedCommand, command_ids.toWire(.CmdMuseumRandomEventQueryScRsp));
    try std.testing.expect(guard.shouldDisconnect(error.UnconfirmedCommand));
    try std.testing.expect(!guard.shouldDisconnect(error.OutOfMemory));
    try std.testing.expect(!guard.shouldDisconnect(error.InvalidWireType));
    // Unknown names are not treated as an adaptation failure by a prefix heuristic.
    try std.testing.expect(!guard.shouldDisconnect(error.UnconfirmedUnrelatedFailure));
}

test "RequestGuard transport disconnect matches independent big endian bytes" {
    const frame = guard.disconnectFrame(0x12345678, 0x9abcdef0);
    try std.testing.expectEqualSlices(u8, &.{
        0x00, 0x00, 0x01, 0x94,
        0x12, 0x34, 0x56, 0x78,
        0x9a, 0xbc, 0xde, 0xf0,
        0x00, 0x00, 0x00, 0x00,
        0x19, 0x41, 0x94, 0x94,
    }, &frame);
}
