// Same-version assist roots; confirmed native roles, remaining request parameters stay raw.
const std = @import("std");
const protobuf = @import("protobuf");
const player = @import("response.zig");
const fd = protobuf.fd;
const List = std.ArrayList;
pub const RawFilter = @import("../generated/client.pb.zig").assist__RawFilter;
pub const DisplayEquipment = @import("../generated/client.pb.zig").assist__DisplayEquipment;

pub const DisplayRelic = @import("../generated/client.pb.zig").assist__DisplayRelic;

pub const DisplayAvatarDetailInfo = @import("../generated/client.pb.zig").assist__DisplayAvatarDetailInfo;

pub const AssistInfo = @import("../generated/client.pb.zig").assist__AssistInfo;

pub const SetAssistCsReq = @import("../generated/client.pb.zig").assist__SetAssistCsReq;

pub const SetAssistScRsp = @import("../generated/client.pb.zig").assist__SetAssistScRsp;

pub const CurAssistChangedNotify = @import("../generated/client.pb.zig").assist__CurAssistChangedNotify;

pub const GetCurAssistCsReq = @import("../generated/client.pb.zig").assist__GetCurAssistCsReq;

pub const GetCurAssistScRsp = @import("../generated/client.pb.zig").assist__GetCurAssistScRsp;

pub const GetAssistListCsReq = @import("../generated/client.pb.zig").assist__GetAssistListCsReq;

pub const GetAssistListScRsp = @import("../generated/client.pb.zig").assist__GetAssistListScRsp;

pub const GetFriendAssistListCsReq = @import("../generated/client.pb.zig").assist__GetFriendAssistListCsReq;

pub const GetFriendAssistListScRsp = @import("../generated/client.pb.zig").assist__GetFriendAssistListScRsp;
