//! Selected avatar paths, skins and enhanced modes owned by player configuration.
const std = @import("std");
const ConfigFile = @import("PlayerConfigFile.zig");
const Self = @This();
pub const Skin = struct { avatar_id: u32, skin_id: u32 };
const default_skins = [_]Skin{
    .{ .avatar_id = 1001, .skin_id = 1100101 },
    .{ .avatar_id = 1303, .skin_id = 1130301 },
    .{ .avatar_id = 1310, .skin_id = 1131001 },
    .{ .avatar_id = 1415, .skin_id = 1141501 },
    .{ .avatar_id = 1407, .skin_id = 1140701 },
};
const default_enhanced = [_]u32{ 1005, 1006, 1205, 1212, 1306, 1307, 1102, 1217, 1310, 1004 };

// Native base identity is shared by scene actors, roster records and path selection.
pub fn baseAvatarId(id: u32) u32 {
    return switch (id) {
        8001...8010 => 8001,
        1224 => 1001,
        else => id,
    };
}

pub const Document = struct {
    main_character: u32 = 8010,
    march_7th: u32 = 1224,
    skins: []const Skin = &default_skins,
    enhanced: []const u32 = &default_enhanced,

    pub fn gender(self: Document) u32 {
        return if (self.main_character % 2 == 0) 2 else 1;
    }
    pub fn resolveAvatarId(self: Document, id: u32) u32 {
        return switch (baseAvatarId(id)) {
            8001 => self.main_character,
            1001 => self.march_7th,
            else => id,
        };
    }
    pub fn skinFor(self: Document, id: u32) u32 {
        for (self.skins) |skin| if (skin.avatar_id == id) return skin.skin_id;
        return 0;
    }
    pub fn enhancedFor(self: Document, id: u32) bool {
        return std.mem.indexOfScalar(u32, self.enhanced, id) != null;
    }
};

main_character: u32,
march_7th: u32,
skins: std.ArrayList(Skin),
enhanced: std.ArrayList(u32),

pub fn init(a: std.mem.Allocator, doc: Document) !Self {
    var result = Self{ .main_character = doc.main_character, .march_7th = doc.march_7th, .skins = std.ArrayList(Skin).init(a), .enhanced = std.ArrayList(u32).init(a) };
    errdefer result.deinit();
    try result.skins.appendSlice(doc.skins);
    for (doc.enhanced) |id| try result.setEnhanced(id, true);
    return result;
}
pub fn parse(a: std.mem.Allocator, value: ?std.json.Value, defaults: Document) !Self {
    if (value) |v| {
        const parsed = try std.json.parseFromValue(Document, a, v, .{ .ignore_unknown_fields = true });
        defer parsed.deinit();
        return init(a, parsed.value);
    }
    return init(a, defaults);
}
pub fn deinit(self: *Self) void {
    self.skins.deinit();
    self.enhanced.deinit();
}
pub fn document(self: *const Self) Document {
    return .{ .main_character = self.main_character, .march_7th = self.march_7th, .skins = self.skins.items, .enhanced = self.enhanced.items };
}
pub fn setPath(self: *Self, id: u32) void {
    switch (id) {
        1001, 1224 => self.march_7th = id,
        else => self.main_character = id,
    }
}
pub fn setSkin(self: *Self, id: u32, skin_id: u32) !void {
    for (self.skins.items) |*skin| if (skin.avatar_id == id) {
        skin.skin_id = skin_id;
        return;
    };
    try self.skins.append(.{ .avatar_id = id, .skin_id = skin_id });
}
pub fn setEnhanced(self: *Self, id: u32, enabled: bool) !void {
    if (std.mem.indexOfScalar(u32, self.enhanced.items, id)) |index| {
        if (!enabled) _ = self.enhanced.orderedRemove(index);
    } else if (enabled) try self.enhanced.append(id);
}

// Preserve unrelated configuration; commit the complete profile in one write.
pub fn save(self: *const Self, allocator: std.mem.Allocator, dir: std.fs.Dir, path: []const u8) !void {
    var arena = std.heap.ArenaAllocator.init(allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var root = try ConfigFile.read(a, dir, path);
    try root.object.put("avatar_profile", try ConfigFile.toJsonValue(a, self.document()));
    try ConfigFile.write(dir, path, root);
}
