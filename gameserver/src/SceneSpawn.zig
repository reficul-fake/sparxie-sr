const std = @import("std");
const ConfigFile = @import("PlayerConfigFile.zig");
const Self = @This();

// Coordinates use the same signed integer units as the scene protocol/resources.
pub const Vector = struct { x: i32, y: i32, z: i32 };

plane_id: u32,
floor_id: u32,
entry_id: u32,
teleport_id: u32,
content_id: u32 = 0,
game_story_line_id: u32 = 0,
pos: ?Vector = null,
rot: ?Vector = null,

pub fn validate(self: Self) !void {
    if (self.plane_id == 0 or self.floor_id == 0 or self.entry_id == 0)
        return error.InvalidSceneSpawn;
    // Entry-default teleports have no map teleport ID; retain their actual transform.
    if (self.teleport_id == 0 and (self.pos == null or self.rot == null))
        return error.InvalidSceneSpawn;
}

pub fn parse(value: std.json.Value, allocator: std.mem.Allocator) !Self {
    const parsed = try std.json.parseFromValue(Self, allocator, value, .{});
    defer parsed.deinit();
    try parsed.value.validate();
    return parsed.value;
}

pub fn eql(self: Self, other: Self) bool {
    return std.meta.eql(self, other);
}

// Read the current document, changing only scene_spawn. Other configuration,
// including fields unknown to this server build, survives the write.
pub fn save(self: Self, allocator: std.mem.Allocator, dir: std.fs.Dir, path: []const u8) !void {
    try self.validate();
    var arena = std.heap.ArenaAllocator.init(allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var root = try ConfigFile.read(a, dir, path);
    const previous = root.object.get("scene_spawn") orelse return error.MissingSceneSpawn;
    _ = try parse(previous, a);
    try root.object.put("scene_spawn", try ConfigFile.toJsonValue(a, self));
    try ConfigFile.write(dir, path, root);
}
