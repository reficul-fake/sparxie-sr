const std = @import("std");
const protobuf = @import("protobuf");
const fd = protobuf.fd;

// Request argument names remain recovered until their business roles are proven.
pub const GetAvatarDataCsReq = @import("../generated/client.pb.zig").avatar__GetAvatarDataCsReq;

pub const Avatar = @import("../generated/client.pb.zig").avatar__Avatar;

pub const AvatarPathSkillTree = @import("../generated/client.pb.zig").avatar__AvatarPathSkillTree;

pub const EquipRelic = @import("../generated/client.pb.zig").avatar__EquipRelic;

pub const AvatarPathData = @import("../generated/client.pb.zig").avatar__AvatarPathData;

// Local purpose alias for MNFBHFDNOKF/Cmd325, whose avatar/skin consumers are proven.
// Enabled as an outgoing snapshot; the original response name/direct pair remain unrecovered.
pub const GetAvatarDataScRsp = @import("../generated/client.pb.zig").avatar__GetAvatarDataScRsp;
