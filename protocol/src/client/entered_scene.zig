// The named client consumes only floor IDs; entrance enumeration remains simulator policy.
const std = @import("std");
const protobuf = @import("protobuf");
const fd = protobuf.fd;

pub const EnteredFloor = @import("../generated/client.pb.zig").entered_scene__EnteredFloor;

pub const GetEnteredSceneScRsp = @import("../generated/client.pb.zig").entered_scene__GetEnteredSceneScRsp;

pub const EnteredSceneChangeScNotify = @import("../generated/client.pb.zig").entered_scene__EnteredSceneChangeScNotify;

pub fn queryReply(a: std.mem.Allocator, floor_ids: []const u32) !GetEnteredSceneScRsp {
    var rsp = GetEnteredSceneScRsp.init(a);
    errdefer rsp.deinit();
    for (floor_ids) |id| try rsp.entered_floors.append(.{ .floor_id = id });
    return rsp;
}

pub fn changeNotify(a: std.mem.Allocator, floor_ids: []const u32) !EnteredSceneChangeScNotify {
    var notify = EnteredSceneChangeScNotify.init(a);
    errdefer notify.deinit();
    for (floor_ids) |id| try notify.entered_floors.append(.{ .floor_id = id });
    return notify;
}
