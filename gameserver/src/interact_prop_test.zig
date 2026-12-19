const std = @import("std");
const protocol = @import("protocol");
const Session = @import("Session.zig");
const Packet = @import("Packet.zig");
const Kcp = @import("Kcp.zig");
const C = @import("manager/config_mgr.zig");
const guard = @import("RequestGuard.zig");
const TestWire = protocol.client.interact_prop;
const test_allocator = std.testing.allocator;
fn output(_: *anyopaque, _: []const u8) void {}
fn sessionFor(kcp: *Kcp, allocator: std.mem.Allocator, cfg: *C.GameConfigCache) Session {
    return Session.init(std.net.Address.initIp4(.{ 127, 0, 0, 1 }, 0), kcp, allocator, allocator, cfg);
}
test "ExistingBusinessInteractProp current fields reach dispatch and task entity echo" {
    // This acknowledgement does not access game configuration; Session itself is fully initialized.
    var cfg: C.GameConfigCache = undefined;
    var context: u8 = 0;
    var kcp = try Kcp.init(test_allocator, 1, 2, &context, output);
    defer kcp.deinit();
    var session = sessionFor(&kcp, test_allocator, &cfg);
    defer session.deinit();
    try std.testing.expectEqual(protocol.CmdID.CmdInteractPropCsReq, try guard.resolve(1405));
    try std.testing.expectError(error.UnadaptedRequest, guard.resolve(1475));
    const Fixture = struct { runtime: u64, body: []const u8 };
    // Independently generated Google protobuf fixtures; entity101, InteractID202.
    const fixtures = [_]Fixture{
        .{ .runtime = 0, .body = &.{ 0x20, 0x65, 0x28, 0xca, 0x01 } },
        .{ .runtime = 7, .body = &.{ 0x20, 0x65, 0x28, 0xca, 0x01, 0x40, 0x07 } },
        .{ .runtime = 4294967297, .body = &.{ 0x20, 0x65, 0x28, 0xca, 0x01, 0x40, 0x81, 0x80, 0x80, 0x80, 0x10 } },
    };
    for (fixtures, 0..) |fixture, index| {
        const req = try TestWire.InteractPropCsReq.decode(fixture.body, test_allocator);
        defer req.deinit();
        try std.testing.expectEqual(@as(u32, 101), req.prop_entity_id);
        try std.testing.expectEqual(@as(u32, 202), req.interact_id);
        try std.testing.expectEqual(fixture.runtime, req.map_runtime_id);
        const body = try req.encode(test_allocator);
        defer test_allocator.free(body);
        try std.testing.expectEqualSlices(u8, fixture.body, body);
        const frame = try Packet.encode(1405, &.{}, @constCast(fixture.body), test_allocator);
        defer test_allocator.free(frame);
        try session.onMessage(frame);
        var parsed = (try Packet.parse(kcp.snd_queue.items[index].data, test_allocator)).?;
        defer parsed.packet.deinit();
        try std.testing.expectEqual(@as(u16, 1475), parsed.packet.cmd_id);
        try std.testing.expectEqualSlices(u8, &.{ 0x50, 0x65 }, parsed.packet.body);
        const rsp = try TestWire.InteractPropScRsp.decode(parsed.packet.body, test_allocator);
        defer rsp.deinit();
        try std.testing.expectEqual(req.prop_entity_id, rsp.prop_entity_id);
        try std.testing.expectEqual(@as(u32, 0), rsp.retcode);
        try std.testing.expectEqual(@as(u32, 0), rsp.IIJIBDNBOPO);
    }
    try std.testing.expectEqual(fixtures.len, kcp.snd_queue.items.len);
    try std.testing.expect(!session.scene_state.active);
}
