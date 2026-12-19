const std = @import("std");
const protobuf = @import("protobuf");
const fd = protobuf.fd;
const Allocator = std.mem.Allocator;

pub const DoGachaCsReq = @import("../generated/client.pb.zig").gacha__DoGachaCsReq;

pub const Item = @import("../generated/client.pb.zig").gacha__Item;

pub const ItemList = @import("../generated/client.pb.zig").gacha__ItemList;

pub const GachaItem = @import("../generated/client.pb.zig").gacha__GachaItem;

pub const DoGachaScRsp = @import("../generated/client.pb.zig").gacha__DoGachaScRsp;
