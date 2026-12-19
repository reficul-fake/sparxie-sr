// Same-version UseItem projection. The second UInt32 retains its recovered name.
const protobuf = @import("protobuf");
const fd = protobuf.fd;

pub const UseItemCsReq = @import("../generated/client.pb.zig").use_item__UseItemCsReq;

pub const UseItemScRsp = @import("../generated/client.pb.zig").use_item__UseItemScRsp;
