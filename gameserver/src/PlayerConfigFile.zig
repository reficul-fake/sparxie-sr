//! Shared file operations for independent fields of the local player config.
const std = @import("std");

// Values borrow the supplied arena until the caller finishes its field update.
pub fn read(a: std.mem.Allocator, dir: std.fs.Dir, path: []const u8) !std.json.Value {
    const bytes = try dir.readFileAlloc(a, path, std.math.maxInt(usize));
    const root = (try std.json.parseFromSlice(std.json.Value, a, bytes, .{})).value;
    if (root != .object) return error.InvalidGameConfig;
    return root;
}
pub fn toJsonValue(a: std.mem.Allocator, value: anytype) !std.json.Value {
    const bytes = try std.json.stringifyAlloc(a, value, .{});
    return (try std.json.parseFromSlice(std.json.Value, a, bytes, .{})).value;
}
pub fn write(dir: std.fs.Dir, path: []const u8, root: std.json.Value) !void {
    var output = try dir.atomicFile(path, .{});
    defer output.deinit();
    try std.json.stringify(root, .{ .whitespace = .indent_2 }, output.file.writer());
    try output.file.writeAll("\n");
    try output.file.sync();
    try output.finish();
}
