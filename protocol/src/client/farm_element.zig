const std = @import("std");
const protobuf = @import("protobuf");
const fd = protobuf.fd;
const battle = @import("cur_battle.zig");

// Same-version original names differ from the retained server CmdID labels.
// Shared request/response scalar names are echoed without guessing old aliases.
// Native DGPHMHCOPPO: AMOPIFLCGOO at +0x18, encoded key0x40 (field8).
pub const DeactivateFarmElementCsReq = @import("../generated/client.pb.zig").farm_element__DeactivateFarmElementCsReq;

pub const ActiveFarmElementCsReq = @import("../generated/client.pb.zig").farm_element__ActiveFarmElementCsReq;

pub const ActiveFarmElementScRsp = @import("../generated/client.pb.zig").farm_element__ActiveFarmElementScRsp;

pub const StartQuickFarmElementReq = @import("../generated/client.pb.zig").farm_element__StartQuickFarmElementReq;

pub const StartQuickFarmElementRsp = @import("../generated/client.pb.zig").farm_element__StartQuickFarmElementRsp;

pub fn quickResponse(a: std.mem.Allocator, req: StartQuickFarmElementReq, source: anytype) !StartQuickFarmElementRsp {
    return .{ .CLHJJFPJKJN = req.CLHJJFPJKJN, .PLKGEBACJMA = req.PLKGEBACJMA, .battle_info = try battle.copy(a, source) };
}
