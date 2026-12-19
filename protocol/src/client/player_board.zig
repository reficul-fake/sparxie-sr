const std = @import("std");
const protobuf = @import("protobuf");
const fd = protobuf.fd;

pub const DisplayAvatarData = @import("../generated/client.pb.zig").player_board__DisplayAvatarData;

pub const DisplayAvatarVec = @import("../generated/client.pb.zig").player_board__DisplayAvatarVec;

pub const HeadFrameInfo = @import("../generated/client.pb.zig").player_board__HeadFrameInfo;

pub const HeadIconData = @import("../generated/client.pb.zig").player_board__HeadIconData;

pub const GetPlayerBoardDataScRsp = @import("../generated/client.pb.zig").player_board__GetPlayerBoardDataScRsp;
