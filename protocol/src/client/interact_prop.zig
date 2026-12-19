// Current native request sources: server entity ID, InteractID, MapRuntimeID.
const protobuf = @import("protobuf");
const fd = protobuf.fd;
pub const InteractPropCsReq = @import("../generated/client.pb.zig").interact_prop__InteractPropCsReq;
pub const InteractPropScRsp = @import("../generated/client.pb.zig").interact_prop__InteractPropScRsp;
