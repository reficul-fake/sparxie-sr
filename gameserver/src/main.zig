const std = @import("std");
const builtin = @import("builtin");
const network = @import("network.zig");
const ConfigManager = @import("../src/manager/config_mgr.zig");

pub const std_options: std.Options = .{
    .log_level = switch (builtin.mode) {
        .Debug => .debug,
        else => .info,
    },
};

pub fn main() !void {
    var gpa = std.heap.GeneralPurposeAllocator(.{}){};
    defer _ = gpa.deinit();
    const allocator = gpa.allocator();
    const args = try std.process.argsAlloc(allocator);
    defer std.process.argsFree(allocator, args);
    const check_resources = args.len == 2 and std.mem.eql(u8, args[1], "--check-resources");
    if (args.len == 2 and (std.mem.eql(u8, args[1], "--help") or std.mem.eql(u8, args[1], "-h"))) {
        std.debug.print("Usage: gameserver [--check-resources]\nRun from the repository root. --check-resources loads and validates all resources, reports elapsed time, then exits without listening.\n", .{});
        return;
    }
    if (args.len != 1 and !check_resources) return error.InvalidArguments;
    var startup_timer = try std.time.Timer.start();
    try ConfigManager.initGameGlobals(allocator);
    defer ConfigManager.deinitGameGlobals();
    std.log.info("Configuration and resources loaded in {d} ms", .{startup_timer.read() / std.time.ns_per_ms});
    if (check_resources) return;
    try network.listen();
    std.log.info("Server listening for connections.", .{});
}
