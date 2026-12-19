const std = @import("std");
const protobuf = @import("protobuf");
const fd = protobuf.fd;

pub const RegionData = @import("../generated/client.pb.zig").era_flipper__RegionData;

pub const EraFlipperData = @import("../generated/client.pb.zig").era_flipper__EraFlipperData;

pub const ChangeEraFlipperDataCsReq = @import("../generated/client.pb.zig").era_flipper__ChangeEraFlipperDataCsReq;

pub const ChangeEraFlipperDataScRsp = @import("../generated/client.pb.zig").era_flipper__ChangeEraFlipperDataScRsp;

/// Preserve the simulator's success echo, with independently owned response data.
pub fn echo(a: std.mem.Allocator, request: ChangeEraFlipperDataCsReq) !ChangeEraFlipperDataScRsp {
    var result = ChangeEraFlipperDataScRsp.init(a);
    errdefer result.deinit();
    if (request.data) |data| {
        result.data = EraFlipperData.init(a);
        try result.data.?.region_data_list.appendSlice(data.region_data_list.items);
    }
    return result;
}
