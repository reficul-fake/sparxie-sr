// Same-version AvatarOutfit protocol projection; these are local purpose aliases.
const std = @import("std");
const protobuf = @import("protobuf");
const fd = protobuf.fd;

pub const PlayerOutfit = @import("../generated/client.pb.zig").outfit__PlayerOutfit;

pub const SetPlayerOutfitCsReq = @import("../generated/client.pb.zig").outfit__SetPlayerOutfitCsReq;

pub const SetPlayerOutfitScRsp = @import("../generated/client.pb.zig").outfit__SetPlayerOutfitScRsp;
