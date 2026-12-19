const std = @import("std");
const wire = @import("protocol").client.video_version_key;
const Self = @This();
const Document = struct {
    format: []const u8,
    video_keys: []const wire.VideoVersionKey,
    loop_cg_keys: []const wire.VideoVersionKey,
};
data: wire.GetVideoVersionKeyScRsp,

fn validate(entries: []const wire.VideoVersionKey) !void {
    for (entries, 0..) |entry, i| {
        if (entry.id == 0 or (i > 0 and entry.id <= entries[i - 1].id)) return error.InvalidVideoVersionKeyId;
        if (entry.parameter_6 == 0 and entry.parameter_8 == 0 and entry.parameter_13 == 0) return error.EmptyVideoVersionKeyParameters;
    }
}

pub fn parse(a: std.mem.Allocator, bytes: []const u8) !Self {
    const parsed = try std.json.parseFromSlice(Document, a, bytes, .{});
    defer parsed.deinit();
    return fromDocument(a, parsed.value);
}
fn fromDocument(a: std.mem.Allocator, doc: Document) !Self {
    if (!std.mem.eql(u8, doc.format, "VideoVersionKeyConfig/4.5.51/v1")) return error.InvalidVideoVersionKeyFormat;
    if (doc.video_keys.len == 0 and doc.loop_cg_keys.len == 0) return error.EmptyVideoVersionKeyIds;
    try validate(doc.video_keys);
    try validate(doc.loop_cg_keys);
    var data = wire.GetVideoVersionKeyScRsp.init(a);
    errdefer data.deinit();
    try data.video_keys.appendSlice(doc.video_keys);
    try data.loop_cg_keys.appendSlice(doc.loop_cg_keys);
    return .{ .data = data };
}

pub fn load(a: std.mem.Allocator, path: []const u8) !Self {
    const parsed = try @import("data/json_resource.zig").load(Document, a, path);
    defer parsed.deinit();
    return fromDocument(a, parsed.value);
}

// Replies own their list allocations; sending/deinitializing must not free the cache.
pub fn makeReply(self: *const Self, a: std.mem.Allocator) !wire.GetVideoVersionKeyScRsp {
    var reply = wire.GetVideoVersionKeyScRsp.init(a);
    errdefer reply.deinit();
    try reply.video_keys.appendSlice(self.data.video_keys.items);
    try reply.loop_cg_keys.appendSlice(self.data.loop_cg_keys.items);
    return reply;
}

pub fn deinit(self: *Self) void {
    self.data.deinit();
}
