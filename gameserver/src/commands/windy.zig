const std = @import("std");
const Session = @import("../Session.zig");
const command = @import("../command.zig");

pub const sendFile = @import("../ClientLua.zig").sendFile;

fn listFiles(session: *Session, directory: std.fs.Dir, a: std.mem.Allocator) !void {
    var walker = try directory.walk(a);
    defer walker.deinit();
    var names = std.ArrayList([]const u8).init(a);
    defer {
        for (names.items) |name| a.free(name);
        names.deinit();
    }
    while (try walker.next()) |entry| {
        if (entry.kind != .file) continue;
        const extension = std.fs.path.extension(entry.basename);
        if (!std.ascii.eqlIgnoreCase(extension, ".lua") and !std.ascii.eqlIgnoreCase(extension, ".luac")) continue;
        const name = try a.dupe(u8, entry.path);
        errdefer a.free(name);
        for (name) |*char| if (char.* == '\\') {
            char.* = '/';
        };
        try names.append(name);
    }
    if (names.items.len == 0) return command.sendMessage(session, "Windy: no .lua or .luac files in Lua/", a);
    std.mem.sort([]const u8, names.items, {}, struct {
        fn lessThan(_: void, left: []const u8, right: []const u8) bool {
            return std.mem.lessThan(u8, left, right);
        }
    }.lessThan);
    var text = std.ArrayList(u8).init(a);
    defer text.deinit();
    try text.writer().print("Windy scripts (Lua/): {d}\n", .{names.items.len});
    for (names.items) |name| try text.writer().print("/windy {s}\n", .{name});
    try command.sendMessage(session, text.items, a);
}

pub fn handle(session: *Session, args: []const u8, a: std.mem.Allocator) !void {
    const name = std.mem.trim(u8, args, " \t\r\n\"");
    var directory = std.fs.cwd().openDir("Lua", .{ .iterate = true }) catch |err| {
        const text = try std.fmt.allocPrint(a, "Windy: cannot open Lua directory: {s}", .{@errorName(err)});
        defer a.free(text);
        return command.sendMessage(session, text, a);
    };
    defer directory.close();
    if (name.len == 0 or std.mem.eql(u8, name, "list")) {
        listFiles(session, directory, a) catch |err| {
            const text = try std.fmt.allocPrint(a, "Windy: cannot list Lua/: {s}", .{@errorName(err)});
            defer a.free(text);
            return command.sendMessage(session, text, a);
        };
        return;
    }
    const size = sendFile(session, directory, name, a) catch |err| {
        const text = try std.fmt.allocPrint(a, "Windy: Lua/{s}: {s}", .{ name, @errorName(err) });
        defer a.free(text);
        return command.sendMessage(session, text, a);
    };
    const text = try std.fmt.allocPrint(a, "Windy: sent Lua/{s} ({d} bytes)", .{ name, size });
    defer a.free(text);
    try command.sendMessage(session, text, a);
}
