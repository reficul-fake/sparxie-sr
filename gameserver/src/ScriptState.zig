//! Live scalar access; containers keep their native ownership and operations.
const std = @import("std");
const Session = @import("Session.zig");
const Value = std.json.Value;
const A = std.mem.Allocator;

const roots = .{
    .{ "grid", "grid_fight_state" },  .{ "formations", "grid_fight_formations" },
    .{ "scene", "scene_state" },      .{ "inventory", "inventory" },
    .{ "lineup", "lineup_state" },    .{ "pet", "pet_state" },
    .{ "assist", "assist_state" },    .{ "world_level", "world_level" },
    .{ "battle", "ordinary_battle" },
};

pub fn get(session: *Session, path: []const u8, a: A) !Value {
    const part = split(path);
    inline for (roots) |root| if (std.mem.eql(u8, part.key, root[0])) {
        return read(&@field(session, root[1]), part.rest, a);
    };
    return error.UnknownStateRoot;
}

pub fn set(session: *Session, path: []const u8, value: Value, a: A) !void {
    const part = split(path);
    inline for (roots) |root| if (std.mem.eql(u8, part.key, root[0])) {
        try write(&@field(session, root[1]), part.rest, value, a);
        return;
    };
    return error.UnknownStateRoot;
}

fn split(path: []const u8) struct { key: []const u8, rest: []const u8 } {
    const end = std.mem.indexOfScalar(u8, path, '.') orelse path.len;
    return .{ .key = path[0..end], .rest = if (end == path.len) "" else path[end + 1 ..] };
}

// Compiler name lookup avoids scanning strings for every reflected field.
// Borrowed rule tables and allocators are not mutable gameplay state.
const OmittedFields = struct {
    allocator: void,
    backing_allocator: void,
    role_rules: void,
    property_rules: void,
    equipment_rules: void,
    effect_rules: void,
    battle_trait_rules: void,
    metadata: void,
};

fn read(ptr: anytype, path: []const u8, a: A) anyerror!Value {
    const T = @TypeOf(ptr.*);
    const part = split(path);
    switch (@typeInfo(T)) {
        .optional => {
            if (ptr.*) |*value| return read(value, path, a);
            return .null;
        },
        .@"struct" => {
            if (comptime @hasField(T, "items") and @hasField(T, "capacity")) return read(&ptr.items, path, a);
            if (path.len == 0) {
                var object = std.json.ObjectMap.init(a);
                inline for (std.meta.fields(T)) |field| {
                    if (comptime !@hasField(OmittedFields, field.name)) try object.put(field.name, try readMember(ptr, field.name, "", a));
                }
                return .{ .object = object };
            }
            inline for (std.meta.fields(T)) |field| {
                if (comptime !@hasField(OmittedFields, field.name)) if (std.mem.eql(u8, field.name, part.key)) return readMember(ptr, field.name, part.rest, a);
            }
        },
        .array => {
            if (path.len != 0) {
                const index = try std.fmt.parseInt(usize, part.key, 10);
                if (index >= ptr.len) return error.StateIndexOutOfBounds;
                return read(&ptr[index], part.rest, a);
            }
            var array = std.json.Array.init(a);
            for (ptr) |*value| try array.append(try read(value, "", a));
            return .{ .array = array };
        },
        .pointer => |p| {
            if (p.size == .slice) {
                if (path.len != 0) {
                    const index = try std.fmt.parseInt(usize, part.key, 10);
                    if (index >= ptr.len) return error.StateIndexOutOfBounds;
                    return read(&ptr.*[index], part.rest, a);
                }
                if (p.child == u8) return .{ .string = ptr.* };
                var array = std.json.Array.init(a);
                for (ptr.*) |*value| try array.append(try read(value, "", a));
                return .{ .array = array };
            }
            if (path.len == 0) return .null;
        },
        .int => if (path.len == 0) {
            return .{ .number_string = try std.fmt.allocPrint(a, "{d}", .{ptr.*}) };
        },
        .float => if (path.len == 0) {
            return .{ .float = @floatCast(ptr.*) };
        },
        .bool => if (path.len == 0) {
            return .{ .bool = ptr.* };
        },
        .@"enum" => if (path.len == 0) {
            return .{ .string = @tagName(ptr.*) };
        },
        else => if (path.len == 0) return .null,
    }
    return error.UnknownStatePath;
}

fn write(ptr: anytype, path: []const u8, value: Value, a: A) anyerror!void {
    const T = @TypeOf(ptr.*);
    const part = split(path);
    switch (@typeInfo(T)) {
        .int, .float, .bool, .@"enum" => {
            if (path.len != 0) return error.UnknownStatePath;
            const parsed = try std.json.parseFromValue(T, a, value, .{});
            defer parsed.deinit();
            ptr.* = parsed.value;
            return;
        },
        .optional => if (ptr.*) |*child| return write(child, path, value, a),
        .@"struct" => {
            if (comptime @hasField(T, "items") and @hasField(T, "capacity")) return write(&ptr.items, path, value, a);
            inline for (std.meta.fields(T)) |field| {
                if (comptime !@hasField(OmittedFields, field.name)) if (std.mem.eql(u8, field.name, part.key)) return writeMember(ptr, field.name, part.rest, value, a);
            }
        },
        .array => {
            const index = try std.fmt.parseInt(usize, part.key, 10);
            if (index >= ptr.len) return error.StateIndexOutOfBounds;
            return write(&ptr[index], part.rest, value, a);
        },
        .pointer => |p| if (p.size == .slice and !p.is_const) {
            const index = try std.fmt.parseInt(usize, part.key, 10);
            if (index >= ptr.len) return error.StateIndexOutOfBounds;
            return write(&ptr.*[index], part.rest, value, a);
        },
        else => {},
    }
    return error.StateRequiresNativeOperation;
}

const CountFields = struct {
    const roles = "role_count";
    const forges = "forge_count";
    const npcs = "npc_count";
};

fn readMember(ptr: anytype, comptime name: []const u8, path: []const u8, a: A) anyerror!Value {
    const T = @TypeOf(ptr.*);
    if (comptime @hasDecl(CountFields, name)) {
        const count_name = @field(CountFields, name);
        if (comptime @hasField(T, count_name)) {
            const live = @field(ptr, name)[0..@field(ptr, count_name)];
            return read(&live, path, a);
        }
    }
    return read(&@field(ptr, name), path, a);
}

fn writeMember(ptr: anytype, comptime name: []const u8, path: []const u8, value: Value, a: A) anyerror!void {
    const T = @TypeOf(ptr.*);
    if (comptime @hasDecl(CountFields, name)) {
        const count_name = @field(CountFields, name);
        if (comptime @hasField(T, count_name)) {
            var live = @field(ptr, name)[0..@field(ptr, count_name)];
            return write(&live, path, value, a);
        }
    }
    return write(&@field(ptr, name), path, value, a);
}
