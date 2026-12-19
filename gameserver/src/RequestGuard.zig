const std = @import("std");
const protocol = @import("protocol");
const ids = @import("protocol").client.commands;

pub const disconnect_magic: u32 = 0x00000194;
pub const disconnect_tail: u32 = 0x19419494;

pub fn resolve(wire_id: u16) error{UnadaptedRequest}!protocol.CmdID {
    return ids.fromWire(wire_id) orelse error.UnadaptedRequest;
}

pub fn shouldDisconnect(err: anyerror) bool {
    return switch (err) {
        error.UnadaptedRequest,
        error.UnconfirmedCommand,
        => true,
        else => false,
    };
}

/// Native transport control frame; no unconfirmed protobuf notification.
pub fn disconnectFrame(conv: u32, token: u32) [20]u8 {
    var frame: [20]u8 = undefined;
    std.mem.writeInt(u32, frame[0..4], disconnect_magic, .big);
    std.mem.writeInt(u32, frame[4..8], conv, .big);
    std.mem.writeInt(u32, frame[8..12], token, .big);
    std.mem.writeInt(u32, frame[12..16], 0, .big);
    std.mem.writeInt(u32, frame[16..20], disconnect_tail, .big);
    return frame;
}
