const std = @import("std");
const Cache = @import("resource_cache.zig");

// Keep input and parsed fields in one temporary arena. Retained fields are copied
// by callers, so both JSON and binary documents have the same ownership contract.
pub fn load(comptime Document: type, allocator: std.mem.Allocator, path: []const u8) !std.json.Parsed(Document) {
    const arena = try allocator.create(std.heap.ArenaAllocator);
    errdefer allocator.destroy(arena);
    arena.* = std.heap.ArenaAllocator.init(allocator);
    errdefer arena.deinit();
    const a = arena.allocator();
    if (Cache.read(Document, a, path) catch null) |value| return .{ .arena = arena, .value = value };
    const file = try Cache.openSource(path);
    defer file.close();
    const bytes = try file.readToEndAlloc(a, try file.getEndPos());
    const value = try std.json.parseFromSliceLeaky(Document, a, bytes, .{
        .ignore_unknown_fields = true,
        .allocate = .alloc_if_needed,
    });
    Cache.write(Document, path, value) catch |err| std.log.warn("Could not write resource cache for {s}: {s}", .{ path, @errorName(err) });
    return .{ .arena = arena, .value = value };
}
