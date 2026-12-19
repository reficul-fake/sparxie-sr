const std = @import("std");
const Session = @import("../Session.zig");
const Scene = @import("../services/scene.zig");

pub fn handle(session: *Session, _: []const u8, allocator: std.mem.Allocator) !void {
    var relocation = try Scene.prepareRelocation(session, allocator, .{
        .plane_id = 20421,
        .entry_id = 2042101,
        .teleport_id = 2042106,
        .scene_identifier = .{ .floor_id = 20421001 },
    });
    defer relocation.deinit();
    try Scene.publishRelocation(session, &relocation);
}
