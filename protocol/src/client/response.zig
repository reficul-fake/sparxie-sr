// Consumer projection of the independently audited 4.5.51 proto.
// Enum member names are retained; simulator output policy is defined in services.
const std = @import("std");
const protobuf = @import("protobuf");
const ArrayList = std.ArrayList;
const ManagedString = protobuf.ManagedString;
const fd = protobuf.fd;
const ItemList = @import("consumer.zig").ItemList;

pub const NLNNMHNOBEE = @import("../generated/client.pb.zig").response__NLNNMHNOBEE;

pub const PlatformType = @import("../generated/client.pb.zig").response__PlatformType;

pub const PlayerSimpleInfo = @import("../generated/client.pb.zig").response__PlayerSimpleInfo;

pub const FriendSimpleInfo = @import("../generated/client.pb.zig").response__FriendSimpleInfo;

pub const GetFriendListInfoScRsp = @import("../generated/client.pb.zig").response__GetFriendListInfoScRsp;

pub const BuyGoodsScRsp = @import("../generated/client.pb.zig").response__BuyGoodsScRsp;

pub const TakeMailAttachmentScRsp = @import("../generated/client.pb.zig").response__TakeMailAttachmentScRsp;

pub fn takeMailResponse(allocator: std.mem.Allocator, ids: []const u32) !TakeMailAttachmentScRsp {
    var rsp = TakeMailAttachmentScRsp.init(allocator);
    errdefer rsp.deinit();
    try rsp.succ_mail_id_list.appendSlice(ids);
    return rsp;
}
