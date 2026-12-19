const std = @import("std");
const protobuf = @import("protobuf");
const fd = protobuf.fd;
const scene = @import("scene.zig");
const battle = @import("cur_battle.zig");

// Current enums retain raw names; existing policy uses numeric outcomes1/3/4.
pub const MonsterBattleType = @import("../generated/client.pb.zig").scene_cast_skill__MonsterBattleType;
pub const SkillExtraTag = @import("../generated/client.pb.zig").scene_cast_skill__SkillExtraTag;
pub const DynamicValue = @import("../generated/client.pb.zig").scene_cast_skill__DynamicValue;
pub const EntityGroup = @import("../generated/client.pb.zig").scene_cast_skill__EntityGroup;
// NetworkManager D910D40 sends this root as1460. Unconsumed fields stay typed.
pub const SceneCastSkillCsReq = @import("../generated/client.pb.zig").scene_cast_skill__SceneCastSkillCsReq;
pub const HitMonsterBattleInfo = @import("../generated/client.pb.zig").scene_cast_skill__HitMonsterBattleInfo;
pub const SceneCastSkillScRsp = @import("../generated/client.pb.zig").scene_cast_skill__SceneCastSkillScRsp;
fn contains(values: []const u32, target: u32) bool {
    for (values) |value| if (value == target) return true;
    return false;
}
fn outcome(id: u32, attacker: u32, skill: u32, challenge: bool, ignore: []const u32, skip: []const u32) MonsterBattleType {
    if (skill != 1 or (attacker >= 1 and attacker <= 1000)) return .DOLGJFJBLNI;
    if (attacker >= 100000) {
        const avatar = attacker - 100000;
        if (contains(ignore, avatar)) return .FPDHDGGANFB;
        if (contains(skip, avatar) and !challenge and id <= 1000000) return .LLKOKAKIHJB;
    }
    return .DOLGJFJBLNI;
}
// Preserve the original simulator target filter and configured outcome policy.
pub fn prepareResponse(a: std.mem.Allocator, req: SceneCastSkillCsReq, challenge: bool, ignore: []const u32, skip: []const u32) !SceneCastSkillScRsp {
    var rsp = SceneCastSkillScRsp.init(a);
    errdefer rsp.deinit();
    rsp.cast_entity_id = req.cast_entity_id;
    for (req.MOCFIAEMBFL.items) |id| {
        const attacker = req.attacked_by_entity_id;
        const selected = if (challenge) attacker <= 1000 or id < 1000 else attacker <= 1000 or attacker > 1000000 or id < 1000 or id > 1000000;
        if (selected) try rsp.monster_battle_info.append(.{ .target_monster_entity_id = id, .monster_battle_type = outcome(id, attacker, req.skill_index, challenge, ignore, skip) });
    }
    return rsp;
}
pub fn requiresBattle(rsp: SceneCastSkillScRsp) bool {
    for (rsp.monster_battle_info.items) |hit| if (hit.monster_battle_type == .DOLGJFJBLNI) return true;
    return false;
}
