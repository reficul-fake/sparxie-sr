const std = @import("std");
const Self = @This();
const Document = struct { format: []const u8, finished_sub_mission_ids: []const u32 };
finished_sub_mission_ids: std.ArrayList(u32),

pub fn parse(a: std.mem.Allocator, bytes: []const u8) !Self {
    const parsed = try std.json.parseFromSlice(Document, a, bytes, .{});
    defer parsed.deinit();
    return fromDocument(a, parsed.value);
}
fn fromDocument(a: std.mem.Allocator, doc: Document) !Self {
    if (!std.mem.eql(u8, doc.format, "MissionCompletionConfig/4.5.51/v1")) return error.InvalidMissionCompletionFormat;
    if (doc.finished_sub_mission_ids.len == 0) return error.EmptyMissionCompletion;
    for (doc.finished_sub_mission_ids, 0..) |id, i| {
        if (id == 0 or (i != 0 and id <= doc.finished_sub_mission_ids[i - 1])) return error.InvalidMissionCompletionId;
    }
    var ids = std.ArrayList(u32).init(a);
    errdefer ids.deinit();
    try ids.appendSlice(doc.finished_sub_mission_ids);
    return .{ .finished_sub_mission_ids = ids };
}
pub fn load(a: std.mem.Allocator, path: []const u8) !Self {
    const parsed = try @import("data/json_resource.zig").load(Document, a, path);
    defer parsed.deinit();
    return fromDocument(a, parsed.value);
}
pub fn deinit(self: *Self) void {
    self.finished_sub_mission_ids.deinit();
}
