//! Opt-in diagnostics for messages created/decoded by this server.
const std = @import("std");
const builtin = @import("builtin");

pub const record_bytes = 32768;
pub const record_count = 8;
pub const list_limit = 64;
pub const depth_limit = 8;
const magic = "NovaProtocolTrace/v1\n";
const truncated = "\n[TRUNCATED: record byte limit]\n";
const Writer = std.io.FixedBufferStream([]u8).Writer;
const WriteError = error{NoSpaceLeft};

pub const Recent = struct {
    records: [record_count][record_bytes]u8 = undefined,
    lengths: [record_count]usize = [_]usize{0} ** record_count,
    next: usize = 0,
    count: usize = 0,

    pub fn append(self: *Recent, text: []const u8) void {
        std.debug.assert(text.len <= record_bytes);
        @memcpy(self.records[self.next][0..text.len], text);
        self.lengths[self.next] = text.len;
        self.next = (self.next + 1) % record_count;
        self.count = @min(self.count + 1, record_count);
    }

    pub fn exportTo(self: *const Recent, writer: anytype) !void {
        try writer.writeAll(magic);
        try writer.print("recent={d} capacity={d} list_limit={d} depth_limit={d}\n", .{
            self.count, record_count, list_limit, depth_limit,
        });
        const first = (self.next + record_count - self.count) % record_count;
        for (0..self.count) |i| {
            const slot = (first + i) % record_count;
            try writer.writeAll(self.records[slot][0..self.lengths[slot]]);
        }
    }
};

fn indent(writer: Writer, depth: usize) WriteError!void {
    for (0..depth) |_| try writer.writeAll("  ");
}

fn message(writer: Writer, value: anytype, depth: usize) WriteError!void {
    if (depth >= depth_limit) {
        try writer.writeAll("[DEPTH LIMIT]\n");
        return;
    }
    const T = @TypeOf(value);
    if (comptime @typeInfo(T) == .@"union") {
        // zig-protobuf ManagedStruct owns or borrows a recursive message.
        try message(writer, value.get(), depth);
        return;
    } else {
        inline for (@typeInfo(T).@"struct".fields) |field| {
            const desc = @field(T._desc_table, field.name);
            try indent(writer, depth);
            try writer.print("{s} tag={?d} kind={s} ", .{
                field.name, desc.field_number, @tagName(desc.ftype),
            });
            try fieldValue(writer, @field(value, field.name), desc, depth);
        }
    }
}

fn fieldValue(writer: Writer, value: anytype, comptime desc: anytype, depth: usize) WriteError!void {
    if (comptime @typeInfo(@TypeOf(value)) == .optional) {
        if (value) |present| {
            try writer.writeAll("present=true ");
            try fieldValue(writer, present, desc, depth);
        } else {
            try writer.writeAll("present=false\n");
        }
        return;
    }
    switch (desc.ftype) {
        .Varint, .FixedInt => {
            if (comptime @typeInfo(@TypeOf(value)) == .@"enum") {
                try writer.print("{d}\n", .{@intFromEnum(value)});
            } else {
                try std.json.stringify(value, .{}, writer);
                try writer.writeByte('\n');
            }
        },
        .String => {
            try std.json.stringify(value.getSlice(), .{}, writer);
            try writer.writeByte('\n');
        },
        .Bytes => try writer.print("hex={s}\n", .{std.fmt.fmtSliceHexLower(value.getSlice())}),
        .SubMessage => {
            try writer.writeAll("{\n");
            try message(writer, value, depth + 1);
            try indent(writer, depth);
            try writer.writeAll("}\n");
        },
        .List, .PackedList => |inner| {
            try writer.print("count={d} [\n", .{value.items.len});
            const take = @min(value.items.len, list_limit);
            for (value.items[0..take], 0..) |item, i| {
                try indent(writer, depth + 1);
                try writer.print("[{d}] ", .{i});
                const item_desc = comptime .{
                    .field_number = @as(?u32, null),
                    .ftype = @as(@TypeOf(desc.ftype), switch (inner) {
                        .Varint => |v| .{ .Varint = v },
                        .FixedInt => |v| .{ .FixedInt = v },
                        .String => .String,
                        .Bytes => .Bytes,
                        .SubMessage => .SubMessage,
                    }),
                };
                try fieldValue(writer, item, item_desc, depth + 1);
            }
            if (value.items.len > take) {
                try indent(writer, depth + 1);
                try writer.print("[OMITTED {d} items]\n", .{value.items.len - take});
            }
            try indent(writer, depth);
            try writer.writeAll("]\n");
        },
        .OneOf => |U| {
            const active = @tagName(value);
            try writer.print("active={s}\n", .{active});
            inline for (@typeInfo(@TypeOf(U._union_desc)).@"struct".fields) |field| {
                if (std.mem.eql(u8, field.name, active)) {
                    const choice = @field(U._union_desc, field.name);
                    try indent(writer, depth + 1);
                    try writer.print("{s} tag={?d} kind={s} ", .{
                        field.name, choice.field_number, @tagName(choice.ftype),
                    });
                    try fieldValue(writer, @field(value, field.name), choice, depth + 1);
                }
            }
        },
    }
}

fn writeEvent(writer: Writer, direction: []const u8, wire_id: u16, label: []const u8, bytes: usize, value: anytype) WriteError!void {
    try writer.print("[protocol] {s} wire={d} message={s} bytes={d} time_ms={d}\n", .{
        direction, wire_id, label, bytes, std.time.milliTimestamp(),
    });
    try message(writer, value, 1);
}

pub fn render(storage: []u8, direction: []const u8, wire_id: u16, label: []const u8, bytes: usize, value: anytype) []const u8 {
    std.debug.assert(storage.len >= 128 + truncated.len);
    var stream = std.io.fixedBufferStream(storage[0 .. storage.len - truncated.len]);
    writeEvent(stream.writer(), direction, wire_id, label, bytes, value) catch {
        const size = stream.pos;
        @memcpy(storage[size .. size + truncated.len], truncated);
        return storage[0 .. size + truncated.len];
    };
    return stream.getWritten();
}

const State = struct {
    mutex: std.Thread.Mutex = .{},
    configured: bool = false,
    enabled: bool = false,
    export_enabled: bool = false,
    path: []const u8 = ".gpt/cache/protocol_trace.log",
    recent: Recent = .{},

    fn configure(self: *State) void {
        if (self.configured) return;
        self.configured = true;
        const option = std.process.getEnvVarOwned(std.heap.page_allocator, "NOVA_PROTO_LOG") catch return;
        defer std.heap.page_allocator.free(option);
        self.enabled = std.mem.eql(u8, option, "1");
        if (!self.enabled) return;
        self.path = std.process.getEnvVarOwned(std.heap.page_allocator, "NOVA_PROTO_LOG_FILE") catch self.path;
        self.export_enabled = true;
    }

    fn exportFile(self: *State) !void {
        if (std.fs.path.dirname(self.path)) |parent| try std.fs.cwd().makePath(parent);
        var file = try std.fs.cwd().createFile(self.path, .{ .read = true, .truncate = false });
        defer file.close();
        if ((try file.stat()).size != 0) {
            var prefix: [magic.len]u8 = undefined;
            const got = try file.readAll(&prefix);
            if (got != magic.len or !std.mem.eql(u8, &prefix, magic)) return error.UnrecognizedTraceFile;
        }
        try file.seekTo(0);
        var buffered = std.io.bufferedWriter(file.writer());
        try self.recent.exportTo(buffered.writer());
        try buffered.flush();
        try file.setEndPos(try file.getPos());
    }
};

var state: State = .{};

pub fn capture(direction: []const u8, wire_id: u16, label: []const u8, bytes: usize, value: anytype) void {
    // Unit tests use render/Recent directly; do not create runtime output.
    if (comptime builtin.is_test) return;
    // 4.5.51 heartbeat request/reply: omit routine traffic from diagnostics.
    if (wire_id == 44 or wire_id == 62) return;
    state.mutex.lock();
    defer state.mutex.unlock();
    state.configure();
    if (!state.enabled) return;
    var storage: [record_bytes]u8 = undefined;
    const text = render(&storage, direction, wire_id, label, bytes, value);
    state.recent.append(text);
    std.debug.print("{s}", .{text});
    if (state.export_enabled) state.exportFile() catch |err| {
        state.export_enabled = false;
        std.log.warn("protocol trace export failed: {}; console and recent buffer remain active", .{err});
    };
}
