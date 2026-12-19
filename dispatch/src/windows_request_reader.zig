const std = @import("std");
const windows = std.os.windows;

handle: std.posix.socket_t,

// Zig 0.14.1 prints a stack trace before returning error.Unexpected for
// ERROR_SEM_TIMEOUT. Give httpz its normal read-timeout signal instead.
pub fn read(self: @This(), buffer: []u8) std.net.Stream.ReadError!usize {
    const len: windows.DWORD = @intCast(@min(buffer.len, std.math.maxInt(windows.DWORD)));
    var received: windows.DWORD = undefined;
    while (windows.kernel32.ReadFile(self.handle, buffer.ptr, len, &received, null) == 0) {
        switch (windows.GetLastError()) {
            .SEM_TIMEOUT => return error.WouldBlock,
            .OPERATION_ABORTED => continue,
            .BROKEN_PIPE, .HANDLE_EOF => return 0,
            .NETNAME_DELETED => return error.ConnectionResetByPeer,
            .LOCK_VIOLATION => return error.LockViolation,
            else => |err| return windows.unexpectedError(err),
        }
    }
    return received;
}
