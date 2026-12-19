const protobuf = @import("protobuf");
const fd = protobuf.fd;
const board = @import("player_board.zig");

pub const GetPlayerDetailInfoCsReq = @import("../generated/client.pb.zig").player_detail__GetPlayerDetailInfoCsReq;

// These children must be present. Their nonempty business fields are unprojected.
pub const RequiredEmpty = @import("../generated/client.pb.zig").player_detail__RequiredEmpty;

pub const PlayerDetailInfo = @import("../generated/client.pb.zig").player_detail__PlayerDetailInfo;

pub const GetPlayerDetailInfoScRsp = @import("../generated/client.pb.zig").player_detail__GetPlayerDetailInfoScRsp;

/// Preserve the simulator's UID echo and fixed display values.
/// This scalar/present-empty response borrows no memory from its request.
pub fn reply(uid: u32) GetPlayerDetailInfoScRsp {
    return .{ .detail_info = .{
        .uid = uid,
        .collection = .{},
        .level = 70,
        .world_level = 6,
        .head_frame_info = .{ .head_frame_item_id = 226004, .head_frame_expire_time = 4294967295 },
        .settings = .{},
    } };
}
