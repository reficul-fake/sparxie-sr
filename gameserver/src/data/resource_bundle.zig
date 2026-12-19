const std = @import("std");
const Self = @This();
const magic = "NOVApack2";

// A resource table may be decoded into several independent Zig types.
const Key = struct {
    name: []const u8,
    schema: u64,
};
const KeyContext = struct {
    pub fn hash(_: KeyContext, key: Key) u64 {
        return std.hash.Wyhash.hash(key.schema, key.name);
    }

    pub fn eql(_: KeyContext, left: Key, right: Key) bool {
        return left.schema == right.schema and std.mem.eql(u8, left.name, right.name);
    }
};
const Entries = std.HashMap(Key, []const u8, KeyContext, std.hash_map.default_max_load_percentage);

owner: std.mem.Allocator,
arena: *std.heap.ArenaAllocator,
path: []const u8,
entries: Entries,
dirty: bool = false,
pub var active: ?*Self = null;

pub fn init(a: std.mem.Allocator, path: []const u8) !Self {
    const arena = try a.create(std.heap.ArenaAllocator);
    errdefer a.destroy(arena);
    arena.* = std.heap.ArenaAllocator.init(a);
    errdefer arena.deinit();
    const storage = arena.allocator();
    var result = Self{
        .owner = a,
        .arena = arena,
        .path = try storage.dupe(u8, path),
        .entries = Entries.init(storage),
    };
    const bytes = std.fs.cwd().readFileAlloc(storage, path, std.math.maxInt(usize)) catch |err| switch (err) {
        error.FileNotFound => return result,
        else => {
            std.log.warn("Could not read {s}: {s}; rebuilding from JSON", .{ path, @errorName(err) });
            return result;
        },
    };
    result.unpack(bytes) catch |err| {
        result.entries.clearRetainingCapacity();
        std.log.warn("Invalid {s}: {s}; rebuilding from JSON", .{ path, @errorName(err) });
    };
    return result;
}

pub fn activate(self: *Self) !void {
    if (active != null) return error.ResourceBundleAlreadyActive;
    active = self;
}

pub fn deinit(self: *Self) void {
    if (active == self) active = null;
    self.arena.deinit();
    self.owner.destroy(self.arena);
}

fn unpack(self: *Self, bytes: []const u8) !void {
    var stream = std.io.fixedBufferStream(bytes);
    const reader = stream.reader();
    var signature: [magic.len]u8 = undefined;
    try reader.readNoEof(&signature);
    if (!std.mem.eql(u8, &signature, magic)) return error.InvalidResourceBundle;
    const checksum = try reader.readInt(u64, .little);
    if (std.hash.Wyhash.hash(0, bytes[stream.pos..]) != checksum) return error.InvalidResourceBundle;
    const count = try reader.readInt(u32, .little);
    for (0..count) |_| {
        const name_size = try reader.readInt(u32, .little);
        if (name_size > bytes.len - stream.pos) return error.InvalidResourceBundle;
        const name = bytes[stream.pos..][0..name_size];
        stream.pos += name_size;
        const tag = try reader.readInt(u64, .little);
        const payload_size = try reader.readInt(u64, .little);
        if (payload_size > bytes.len - stream.pos) return error.InvalidResourceBundle;
        const payload = bytes[stream.pos..][0..@intCast(payload_size)];
        stream.pos += @intCast(payload_size);
        const entry = try self.entries.getOrPut(.{ .name = name, .schema = tag });
        if (entry.found_existing) return error.InvalidResourceBundle;
        entry.value_ptr.* = payload;
    }
    if (stream.pos != bytes.len) return error.InvalidResourceBundle;
}

pub fn get(self: *const Self, source: []const u8, tag: u64) ?[]const u8 {
    return self.entries.get(.{ .name = std.fs.path.basename(source), .schema = tag });
}

// Source tables live in a flat directory. Only their names travel with the pack.
pub fn put(self: *Self, source: []const u8, tag: u64, payload: []const u8) !void {
    const name = try self.arena.allocator().dupe(u8, std.fs.path.basename(source));
    try self.entries.put(.{ .name = name, .schema = tag }, payload);
    self.dirty = true;
}

pub fn flush(self: *Self) !void {
    if (!self.dirty) return;
    var bytes = std.ArrayList(u8).init(self.arena.allocator());
    const writer = bytes.writer();
    try writer.writeInt(u32, self.entries.count(), .little);
    var iter = self.entries.iterator();
    while (iter.next()) |entry| {
        const key = entry.key_ptr.*;
        const payload = entry.value_ptr.*;
        try writer.writeInt(u32, @intCast(key.name.len), .little);
        try writer.writeAll(key.name);
        try writer.writeInt(u64, key.schema, .little);
        try writer.writeInt(u64, payload.len, .little);
        try writer.writeAll(payload);
    }
    var file = try std.fs.cwd().atomicFile(self.path, .{});
    defer file.deinit();
    const out = file.file.writer();
    try out.writeAll(magic);
    try out.writeInt(u64, std.hash.Wyhash.hash(0, bytes.items), .little);
    try out.writeAll(bytes.items);
    try file.finish();
    self.dirty = false;
}
