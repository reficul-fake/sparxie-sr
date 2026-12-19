// Consumed lineup projection proven through named 4.5.51 client models.
// Original enum member names are not claimed; numbers preserve simulator policy.
const std = @import("std");
const protobuf = @import("protobuf");
const fd = protobuf.fd;
const ManagedString = protobuf.ManagedString;

pub const AvatarType = @import("../generated/client.pb.zig").lineup__AvatarType;

pub const ExtraLineupType = @import("../generated/client.pb.zig").lineup__ExtraLineupType;

pub const SpBarInfo = @import("../generated/client.pb.zig").lineup__SpBarInfo;

pub const LineupAvatar = @import("../generated/client.pb.zig").lineup__LineupAvatar;

pub const LineupInfo = @import("../generated/client.pb.zig").lineup__LineupInfo;

/// Scalar lineup-leader fields verified against the same-version native consumer.
pub const ChangeLineupLeaderCsReq = @import("../generated/client.pb.zig").lineup__ChangeLineupLeaderCsReq;

pub const ChangeLineupLeaderScRsp = @import("../generated/client.pb.zig").lineup__ChangeLineupLeaderScRsp;

pub const GetCurLineupDataScRsp = @import("../generated/client.pb.zig").lineup__GetCurLineupDataScRsp;

pub const SyncLineupNotify = @import("../generated/client.pb.zig").lineup__SyncLineupNotify;

pub const GetAllLineupDataScRsp = @import("../generated/client.pb.zig").lineup__GetAllLineupDataScRsp;
pub const SwitchLineupIndexCsReq = @import("../generated/client.pb.zig").lineup__SwitchLineupIndexCsReq;
pub const SwitchLineupIndexScRsp = @import("../generated/client.pb.zig").lineup__SwitchLineupIndexScRsp;

pub const GetCurLineupDataCsReq = @import("../generated/client.pb.zig").lineup__GetCurLineupDataCsReq;
