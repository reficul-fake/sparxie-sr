//! Packet helpers shared by actual Session behavior tests.
const std = @import("std");
const Packet = @import("Packet.zig");
const Session = @import("Session.zig");
const Kcp = @import("Kcp.zig");

pub fn request(session: *Session, wire_id: u16, body: []const u8) !void {
    const framed = try Packet.encode(wire_id, &.{}, @constCast(body), session.allocator);
    defer session.allocator.free(framed);
    try session.onMessage(framed);
}

pub fn messageCount(kcp: *const Kcp) usize {
    var count: usize = 0;
    for (kcp.snd_queue.items) |part| if (part.frg == 0) {
        count += 1;
    };
    return count;
}

pub fn queuedPacket(kcp: *const Kcp, index: usize, a: std.mem.Allocator) !Packet {
    var bytes = std.ArrayList(u8).init(a);
    defer bytes.deinit();
    var current: usize = 0;
    for (kcp.snd_queue.items) |part| {
        if (current == index) try bytes.appendSlice(part.data);
        if (part.frg != 0) continue;
        if (current == index) {
            var parsed = (try Packet.parse(bytes.items, a)).?;
            errdefer parsed.packet.deinit();
            try std.testing.expectEqual(bytes.items.len, parsed.consumed);
            return parsed.packet;
        }
        current += 1;
    }
    return error.MissingQueuedPacket;
}

pub fn response(comptime T: type, kcp: *const Kcp, index: usize, wire_id: u16, a: std.mem.Allocator) !T {
    var packet = try queuedPacket(kcp, index, a);
    defer packet.deinit();
    try std.testing.expectEqual(wire_id, packet.cmd_id);
    return packet.getProto(T, a);
}
