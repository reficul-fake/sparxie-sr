// Full request layouts from the independently audited 4.5.51 proto.
// Buy aliases come from named ShopModule state fields and native stores.
// Other fields keep recovered names; no old-version field-number inference.
// Use a caller-owned request arena so decode failures release partial allocations.
const std = @import("std");
const protobuf = @import("protobuf");
const fd = protobuf.fd;

pub const BuyGoodsCsReq = @import("../generated/client.pb.zig").request__BuyGoodsCsReq;

pub const TakeMailAttachmentCsReq = @import("../generated/client.pb.zig").request__TakeMailAttachmentCsReq;
