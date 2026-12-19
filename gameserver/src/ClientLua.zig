//! Shared delivery of client Lua through the downloaded-data notification.
const std = @import("std");
const protocol = @import("protocol");
const Session = @import("Session.zig");
const log = std.log.scoped(.client_lua);

// Mirrors Danheng's file-based command, using the target-version notification.
pub fn sendFile(session: *Session, directory: std.fs.Dir, name: []const u8, a: std.mem.Allocator) !usize {
    const bytes = try directory.readFileAlloc(a, name, 0xFFFFFF);
    defer a.free(bytes);
    try send(session, bytes);
    log.info("queued Lua/{s}: bytes={d} wire=70 version=81", .{ name, bytes.len });
    return bytes.len;
}

pub fn send(session: *Session, bytes: []const u8) !void {
    const notify = protocol.client.ClientDownloadDataScNotify{
        .download_data = .{
            .version = 81,
            // Match this server's existing downloaded-Lua timestamp convention.
            .time = std.time.milliTimestamp(),
            .data = .{ .Const = bytes },
        },
    };
    try session.send(.CmdClientDownloadDataScNotify, notify);
}
