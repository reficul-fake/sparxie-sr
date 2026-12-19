const commandhandler = @import("../command.zig");
const std = @import("std");
const Session = @import("../Session.zig");
const Scene = @import("../services/scene.zig");

const Allocator = std.mem.Allocator;

pub fn handle(session: *Session, args: []const u8, allocator: Allocator) !void {
    var arg_iter = std.mem.tokenizeAny(u8, args, " ");
    const entry_id_str = arg_iter.next() orelse {
        try commandhandler.sendMessage(session, "Error: Missing arguments.\nUsage: /tp <entry_id> [plane_id] [floor_id]", allocator);
        return;
    };
    const entry_id = std.fmt.parseInt(u32, entry_id_str, 10) catch {
        try commandhandler.sendMessage(session, "Error: Invalid entry ID. Please provide a valid unsigned 32-bit integer.", allocator);
        return;
    };
    var plane_id: ?u32 = null;
    if (arg_iter.next()) |plane_id_str| {
        plane_id = std.fmt.parseInt(u32, plane_id_str, 10) catch {
            try commandhandler.sendMessage(session, "Error: Invalid plane ID. Please provide a valid unsigned 32-bit integer.", allocator);
            return;
        };
    }
    var floor_id: ?u32 = null;
    if (arg_iter.next()) |floor_id_str| {
        floor_id = std.fmt.parseInt(u32, floor_id_str, 10) catch {
            try commandhandler.sendMessage(session, "Error: Invalid floor ID. Please provide a valid unsigned 32-bit integer.", allocator);
            return;
        };
    }
    const entrance = for (session.game_config_cache.map_entrance_config.map_entrance_config.items) |row| {
        if (row.id == entry_id) break row;
    } else {
        try commandhandler.sendMessage(session, "Error: Unknown scene entry.", allocator);
        return;
    };
    var relocation = try Scene.prepareRelocation(session, allocator, .{
        .plane_id = plane_id orelse entrance.plane_id,
        .entry_id = entry_id,
        .teleport_id = 0,
        .scene_identifier = .{ .floor_id = floor_id orelse entrance.floor_id },
    });
    defer relocation.deinit();
    try Scene.publishRelocation(session, &relocation);
    const message = try std.fmt.allocPrint(allocator, "Teleported to entry ID: {d}, plane ID: {d}, floor ID: {d}", .{
        entry_id, relocation.state.plane_id, relocation.state.scene_identifier.floor_id,
    });
    defer allocator.free(message);
    try commandhandler.sendMessage(session, message, allocator);
}
