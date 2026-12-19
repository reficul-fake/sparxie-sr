const commandhandler = @import("../command.zig");
const std = @import("std");
const Session = @import("../Session.zig");
const LineupService = @import("../services/lineup.zig");

pub fn onRefill(session: *Session, _: []const u8, allocator: std.mem.Allocator) !void {
    try commandhandler.sendMessage(session, "Refill skill point\n", allocator);
    try LineupService.syncCurrent(session, allocator);
}
