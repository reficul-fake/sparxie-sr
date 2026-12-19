const std = @import("std");
const builtin = @import("builtin");
const Allocator = std.mem.Allocator;
pub const Bundle = @import("resource_bundle.zig");

fn isList(comptime T: type) bool {
    return switch (@typeInfo(T)) {
        .@"struct" => @hasField(T, "items") and @hasField(T, "capacity") and @hasField(T, "allocator"),
        else => false,
    };
}
fn listSlice(comptime T: type) type {
    return @TypeOf(@as(T, undefined).items);
}
fn release(comptime T: type, a: Allocator, value: T) void {
    if (comptime plain(T)) return;
    if (comptime isList(T)) return release(listSlice(T), a, value.items);
    switch (@typeInfo(T)) {
        .pointer => |info| {
            if (comptime !plain(info.child)) for (value) |child| release(info.child, a, child);
            a.free(value);
        },
        .optional => |info| if (value) |child| release(info.child, a, child),
        .@"struct" => |info| inline for (info.fields) |field| release(field.type, a, @field(value, field.name)),
        else => {},
    }
}
// The packed projection is independent of the source JSON and its timestamps.
// Keep its schema tied to the Zig layout used by the native codec.
fn shape(comptime T: type, hash: *std.hash.Wyhash) void {
    hash.update(@tagName(@typeInfo(T)));
    std.hash.autoHash(hash, @as(usize, @sizeOf(T)));
    std.hash.autoHash(hash, @as(usize, @alignOf(T)));
    if (comptime isList(T)) return shape(listSlice(T), hash);
    switch (@typeInfo(T)) {
        .@"struct" => |info| inline for (info.fields) |field| {
            hash.update(field.name);
            shape(field.type, hash);
        },
        .pointer => |info| shape(info.child, hash),
        .array => |info| {
            std.hash.autoHash(hash, @as(usize, info.len));
            shape(info.child, hash);
        },
        .int => |info| {
            std.hash.autoHash(hash, info.bits);
            std.hash.autoHash(hash, @intFromEnum(info.signedness));
        },
        .optional => |info| shape(info.child, hash),
        .@"enum" => |info| inline for (info.fields) |field| {
            hash.update(field.name);
            std.hash.autoHash(hash, @as(i128, field.value));
        },
        else => {},
    }
}
fn schema(comptime T: type) u64 {
    @setEvalBranchQuota(100000);
    var hash = std.hash.Wyhash.init(1);
    hash.update(builtin.zig_version_string);
    hash.update(@tagName(builtin.cpu.arch));
    shape(T, &hash);
    return hash.final();
}

// Bulk-copy only types with no pointers, padding or invalid bit patterns.
fn plain(comptime T: type) bool {
    return switch (@typeInfo(T)) {
        .int => |info| info.bits % 8 == 0,
        .float => true,
        .array => |info| plain(info.child) and @sizeOf(T) == info.len * @sizeOf(info.child),
        .@"struct" => |info| blk: {
            var size: usize = 0;
            for (info.fields) |field| {
                if (!plain(field.type)) break :blk false;
                size += @sizeOf(field.type);
            }
            break :blk size == @sizeOf(T);
        },
        else => false,
    };
}
fn encode(comptime T: type, value: T, out: *std.ArrayList(u8)) Allocator.Error!void {
    if (comptime isList(T)) return encode(listSlice(T), value.items, out);
    if (comptime plain(T)) return out.appendSlice(std.mem.asBytes(&value));
    switch (@typeInfo(T)) {
        .int => |info| try out.writer().writeInt(std.meta.Int(info.signedness, @sizeOf(T) * 8), value, .little),
        .bool => try out.append(@intFromBool(value)),
        .@"enum" => try encode(@typeInfo(T).@"enum".tag_type, @intFromEnum(value), out),
        .optional => |info| {
            try out.append(@intFromBool(value != null));
            if (value) |child| try encode(info.child, child, out);
        },
        .pointer => |info| {
            if (info.size != .slice) @compileError("Resource cache supports slices only");
            try out.writer().writeInt(u64, value.len, .little);
            if (comptime plain(info.child)) {
                try out.appendSlice(std.mem.sliceAsBytes(value));
            } else for (value) |child| try encode(info.child, child, out);
        },
        .@"struct" => |info| inline for (info.fields) |field| try encode(field.type, @field(value, field.name), out),
        else => @compileError("Unsupported resource cache type: " ++ @typeName(T)),
    }
}
const Decoder = struct {
    bytes: []const u8,
    allocator: Allocator,
    fn take(self: *Decoder, count: usize) ![]const u8 {
        if (count > self.bytes.len) return error.InvalidResourceCache;
        const result = self.bytes[0..count];
        self.bytes = self.bytes[count..];
        return result;
    }
    fn read(self: *Decoder, comptime T: type) anyerror!T {
        if (comptime isList(T)) return T.fromOwnedSlice(self.allocator, try self.read(listSlice(T)));
        if (comptime plain(T)) {
            var result: T = undefined;
            @memcpy(std.mem.asBytes(&result), try self.take(@sizeOf(T)));
            return result;
        }
        return switch (@typeInfo(T)) {
            .int => |info| std.math.cast(T, std.mem.readInt(std.meta.Int(info.signedness, @sizeOf(T) * 8), (try self.take(@sizeOf(T)))[0..@sizeOf(T)], .little)) orelse error.InvalidResourceCache,
            .bool => switch ((try self.take(1))[0]) {
                0 => false,
                1 => true,
                else => error.InvalidResourceCache,
            },
            .@"enum" => |info| try std.meta.intToEnum(T, try self.read(info.tag_type)),
            .optional => |info| if (try self.read(bool)) try self.read(info.child) else null,
            .pointer => |info| blk: {
                const count = std.mem.readInt(u64, (try self.take(8))[0..8], .little);
                if (count > self.bytes.len) return error.InvalidResourceCache;
                const slice = try self.allocator.alloc(info.child, @intCast(count));
                var initialized: usize = 0;
                errdefer {
                    if (comptime !plain(info.child)) for (slice[0..initialized]) |child| release(info.child, self.allocator, child);
                    self.allocator.free(slice);
                }
                if (comptime plain(info.child)) {
                    @memcpy(std.mem.sliceAsBytes(slice), try self.take(std.math.mul(usize, slice.len, @sizeOf(info.child)) catch return error.InvalidResourceCache));
                } else for (slice) |*child| {
                    child.* = try self.read(info.child);
                    initialized += 1;
                }
                break :blk slice;
            },
            .@"struct" => |info| blk: {
                var result: T = undefined;
                var initialized: usize = 0;
                errdefer inline for (info.fields, 0..) |field, i| {
                    if (i < initialized) release(field.type, self.allocator, @field(result, field.name));
                };
                inline for (info.fields) |field| {
                    @field(result, field.name) = try self.read(field.type);
                    initialized += 1;
                }
                break :blk result;
            },
            else => @compileError("Unsupported resource cache type: " ++ @typeName(T)),
        };
    }
};
pub fn read(comptime T: type, a: Allocator, source: []const u8) !?T {
    const bundle = Bundle.active orelse return null;
    const payload = bundle.get(source, comptime schema(T)) orelse return null;
    var decoder = Decoder{ .bytes = payload, .allocator = a };
    const value = try decoder.read(T);
    errdefer release(T, a, value);
    if (decoder.bytes.len != 0) return error.InvalidResourceCache;
    return value;
}

pub fn write(comptime T: type, source: []const u8, value: T) !void {
    const bundle = Bundle.active orelse return;
    var payload = std.ArrayList(u8).init(bundle.arena.allocator());
    try encode(T, value, &payload);
    try bundle.put(source, comptime schema(T), payload.items);
}

pub fn openSource(path: []const u8) !std.fs.File {
    return std.fs.cwd().openFile(path, .{}) catch |err| {
        if (Bundle.active) |bundle| {
            std.log.err("No usable entry for {s} in {s}, JSON fallback failed ({s})", .{ path, bundle.path, @errorName(err) });
        }
        return err;
    };
}

test "Resource bundle keeps multiple projections without source files" {
    const Document = struct {
        points: []const struct { id: u32, x: i32 },
        names: []const []const u8,
        groups: []const struct { id: u32, active: bool },
        optional: ?u32,
        candidates: [3]u32,
    };
    const value = Document{
        .points = &.{.{ .id = 42, .x = -99 }},
        .names = &.{ "scene", "\xe6\x98\x9f\xe7\xa9\xb9" },
        .groups = &.{ .{ .id = 5, .active = true }, .{ .id = 6, .active = false } },
        .optional = null,
        .candidates = .{ 100101, 100201, 100401 },
    };
    var temp = std.testing.tmpDir(.{});
    defer temp.cleanup();
    var previous = try std.fs.cwd().openDir(".", .{});
    defer previous.close();
    defer previous.setAsCwd() catch unreachable;
    try temp.dir.setAsCwd();
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    {
        var bundle = try Bundle.init(a, "resource.bin");
        try bundle.activate();
        defer bundle.deinit();
        try std.testing.expect(try read(Document, a, "input.json") == null);
        try write(Document, "input.json", value);
        try write(u32, "input.json", 42);
        try bundle.flush();
    }
    {
        var bundle = try Bundle.init(a, "resource.bin");
        try bundle.activate();
        defer bundle.deinit();
        const cached = (try read(Document, a, "input.json")).?;
        try std.testing.expectEqualDeep(value, cached);
        try std.testing.expectEqual(@as(u32, 42), (try read(u32, a, "input.json")).?);
        try std.testing.expect(try read(struct { different: u32 }, a, "input.json") == null);
        try std.testing.expectEqual(@as(usize, 2), bundle.entries.count());
        try std.testing.expect(!bundle.dirty);
    }
    var bytes = try temp.dir.readFileAlloc(a, "resource.bin", 4096);
    bytes[bytes.len - 1] ^= 1;
    try temp.dir.writeFile(.{ .sub_path = "resource.bin", .data = bytes });
    var damaged = try Bundle.init(a, "resource.bin");
    defer damaged.deinit();
    try std.testing.expectEqual(@as(usize, 0), damaged.entries.count());
}

test "ResourceCache owned lists and partial decode release allocations" {
    const Row = struct { name: []const u8, value: ?u32, kind: enum { first, second } };
    const Document = struct { rows: std.ArrayList(Row) };
    var rows = std.ArrayList(Row).init(std.testing.allocator);
    defer rows.deinit();
    try rows.append(.{ .name = "trial", .value = 42, .kind = .second });
    const value = Document{ .rows = rows };
    var payload = std.ArrayList(u8).init(std.testing.allocator);
    defer payload.deinit();
    try encode(Document, value, &payload);
    var decoder = Decoder{ .bytes = payload.items, .allocator = std.testing.allocator };
    const decoded = try decoder.read(Document);
    defer release(Document, std.testing.allocator, decoded);
    try std.testing.expectEqualDeep(value.rows.items, decoded.rows.items);
    decoder.bytes = payload.items[0 .. payload.items.len - 1];
    try std.testing.expectError(error.InvalidResourceCache, decoder.read(Document));
}
