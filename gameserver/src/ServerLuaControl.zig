//! Loopback HTTP transport; the host serializes game access using its session mutex.
const std = @import("std");
const Events = @import("ServerLuaEvents.zig");
const A = std.mem.Allocator;
const Self = @This();
const log = std.log.scoped(.server_lua_control);
pub const Action = enum { status, load, unload, reload, enable, disable, eval };
pub const Request = struct {
    action: Action = .status,
    file: []const u8 = "",
    code: []const u8 = "",
    peer: ?[]const u8 = null,
};
pub const Host = struct {
    context: *anyopaque,
    handle: *const fn (*anyopaque, Request, A) anyerror![]const u8,
};
allocator: A,
listener: std.net.Server,
host: Host,

pub fn start(a: A, port: u16, host: Host) !void {
    const self = try a.create(Self);
    errdefer a.destroy(self);
    const address = try std.net.Address.parseIp4("127.0.0.1", port);
    self.* = .{ .allocator = a, .host = host, .listener = try address.listen(.{ .reuse_address = true }) };
    errdefer self.listener.deinit();
    log.info("server Lua control: http://{}", .{self.listener.listen_address});
    const thread = try std.Thread.spawn(.{}, run, .{self});
    thread.detach();
}
fn run(self: *Self) void {
    defer self.allocator.destroy(self);
    defer self.listener.deinit();
    while (true) {
        const connection = self.listener.accept() catch |err| {
            log.err("accept failed: {}", .{err});
            return;
        };
        self.serve(connection) catch |err| {
            log.warn("request failed: {}", .{err});
            Events.add(null, .@"error", @errorName(err));
        };
        connection.stream.close();
    }
}
fn respond(request: *std.http.Server.Request, status: std.http.Status, body: []const u8) !void {
    try request.respond(body, .{
        .status = status,
        .keep_alive = false,
        .extra_headers = &.{.{ .name = "content-type", .value = "application/json; charset=utf-8" }},
    });
}
fn serve(self: *Self, connection: std.net.Server.Connection) !void {
    var arena = std.heap.ArenaAllocator.init(self.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var header_buffer: [4096]u8 = undefined;
    var http = std.http.Server.init(connection, &header_buffer);
    var request = try http.receiveHead();
    const result = self.route(&request, a) catch |err| Response{
        .status = .bad_request,
        .body = try std.json.stringifyAlloc(a, .{ .ok = false, .error_name = @errorName(err) }, .{}),
    };
    try respond(&request, result.status, result.body);
}
const Response = struct { status: std.http.Status = .ok, body: []const u8 };
fn route(self: *Self, request: *std.http.Server.Request, a: A) !Response {
    var target = std.mem.splitScalar(u8, request.head.target, '?');
    const path = target.next().?;
    if (request.head.method == .GET and std.mem.eql(u8, path, "/lua/events")) {
        var after: u64 = 0;
        if (target.next()) |query| {
            var args = std.mem.splitScalar(u8, query, '&');
            while (args.next()) |arg| {
                if (std.mem.startsWith(u8, arg, "after=")) after = try std.fmt.parseInt(u64, arg[6..], 10);
            }
        }
        const body = try std.json.stringifyAlloc(a, .{ .ok = true, .events = try Events.snapshot(a, after) }, .{});
        return .{ .body = body };
    }
    if (request.head.method == .GET and (std.mem.eql(u8, path, "/lua") or std.mem.eql(u8, path, "/lua/status"))) {
        return .{ .body = try self.host.handle(self.host.context, .{}, a) };
    }
    if (request.head.method == .POST and std.mem.eql(u8, path, "/lua")) {
        const reader = try request.reader();
        const body = try reader.readAllAlloc(a, 1024 * 1024);
        const parsed = try std.json.parseFromSlice(Request, a, body, .{});
        return .{ .body = try self.host.handle(self.host.context, parsed.value, a) };
    }
    if (request.head.method == .GET and std.mem.eql(u8, path, "/")) {
        return .{ .body = "{\"status\":\"/lua/status\",\"events\":\"/lua/events?after=0\",\"control\":\"POST /lua\"}" };
    }
    return .{ .status = .not_found, .body = "{\"ok\":false,\"error\":\"unknown route\"}" };
}
