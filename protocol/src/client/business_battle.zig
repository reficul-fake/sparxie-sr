const std = @import("std");
const protobuf = @import("protobuf");
const fd = protobuf.fd;
const battle = @import("cur_battle.zig");

// Named XLua sender -> nullable allocation -> Send5775; registered response5760.
pub const StartBattleCollegeCsReq = @import("../generated/client.pb.zig").business_battle__StartBattleCollegeCsReq;
pub const StartBattleCollegeScRsp = @import("../generated/client.pb.zig").business_battle__StartBattleCollegeScRsp;
pub fn collegeResponse(a: std.mem.Allocator, id: u32, source: anytype) !StartBattleCollegeScRsp {
    return .{ .id = id, .battle_info = try battle.copy(a, source) };
}

pub const CocoonStartParameter = @import("../generated/client.pb.zig").business_battle__CocoonStartParameter;

pub const StartQuickCocoonStageReq = @import("../generated/client.pb.zig").business_battle__StartQuickCocoonStageReq;

pub const StartQuickCocoonStageRsp = @import("../generated/client.pb.zig").business_battle__StartQuickCocoonStageRsp;

// Keep the current shared echo fields; custom start parameters retain the
// original handler policy and do not change the configured battle selection.
pub fn quickCocoonResponse(a: std.mem.Allocator, req: StartQuickCocoonStageReq, source: anytype) !StartQuickCocoonStageRsp {
    return .{ .ADEPENCCEMI = req.ADEPENCCEMI, .NLJHLLLBKLM = req.NLJHLLLBKLM, .battle_info = try battle.copy(a, source) };
}

// Ordinary FarmModule sender1432 and named registered response1484.
pub const StartCocoonStageCsReq = @import("../generated/client.pb.zig").business_battle__StartCocoonStageCsReq;

// Ordinary FarmModule sender1432 and named registered response1484.
pub const StartCocoonStageScRsp = @import("../generated/client.pb.zig").business_battle__StartCocoonStageScRsp;

// Preserve the original configured battle and echo policy. NLJ and the custom
// child retain their current structure; no challenge_cnt semantic is inferred.
pub fn cocoonResponse(a: std.mem.Allocator, req: StartCocoonStageCsReq, source: anytype) !StartCocoonStageScRsp {
    return .{ .prop_entity_id = req.prop_entity_id, .cocoon_id = req.cocoon_id, .wave = req.wave, .battle_info = try battle.copy(a, source) };
}
