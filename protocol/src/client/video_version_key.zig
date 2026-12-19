const std = @import("std");
const protobuf = @import("protobuf");
const fd = protobuf.fd;

// Same-version KAHKFFDIHNN consumer routes tag15 to VideoConfig IDs and tag14
// to LoopCGConfig IDs. Parameter names retain their verified protobuf tags.
pub const VideoVersionKey = @import("../generated/client.pb.zig").video_version_key__VideoVersionKey;

pub const GetVideoVersionKeyScRsp = @import("../generated/client.pb.zig").video_version_key__GetVideoVersionKeyScRsp;
