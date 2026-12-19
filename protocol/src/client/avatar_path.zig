const protobuf = @import("protobuf");
const fd = protobuf.fd;

pub const SetAvatarPathCsReq = @import("../generated/client.pb.zig").avatar_path__SetAvatarPathCsReq;

// Same-version named role/path consumer, not a recovered original field name.
pub const AvatarPathChangedNotify = @import("../generated/client.pb.zig").avatar_path__AvatarPathChangedNotify;
