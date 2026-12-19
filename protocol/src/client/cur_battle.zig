const std = @import("std");
const Allocator = std.mem.Allocator;

// Child messages share the canonical generated identities used by battle builders.
pub const BattleAvatar = @import("trial.zig").BattleAvatar;
pub const BattleBuff = @import("../generated/client.pb.zig").compat__BattleBuff__GMIIFDNHLFN;
// LOHBCIPAIPI tags1..3 match this retained leaf. Native FillPrimary preserves
// event ID/status; optional skill data is copied only when a builder supplies it.
pub const BattleEventBattleInfo = @import("../generated/client.pb.zig").compat__BattleEventBattleInfo__LOHBCIPAIPI;

pub const SceneMonsterWaveParam = @import("../generated/client.pb.zig").cur_battle__SceneMonsterWaveParam;

// MNDMNDKLKIE; its only formal4.5.51 oneof variant is GridFight#475.
pub const MonsterExtraInfo = @import("../generated/client.pb.zig").cur_battle__MonsterExtraInfo;

// AFJEOHMFDPG. The legacy extra-info branch#101 is a different layout.
pub const SceneMonster = @import("../generated/client.pb.zig").cur_battle__SceneMonster;

pub const SceneMonsterWave = @import("../generated/client.pb.zig").cur_battle__SceneMonsterWave;

pub const BattleTarget = @import("../generated/client.pb.zig").cur_battle__BattleTarget;

pub const BattleTargetList = @import("../generated/client.pb.zig").cur_battle__BattleTargetList;

pub const SceneBattleInfo = @import("../generated/client.pb.zig").cur_battle__SceneBattleInfo;

pub const GetCurBattleInfoScRsp = @import("../generated/client.pb.zig").cur_battle__GetCurBattleInfoScRsp;

pub const Mode = enum { none, ordinary, challenge };
pub fn selectMode(challenge: bool, on_battle: bool) Mode {
    return if (challenge) .challenge else if (on_battle) .ordinary else .none;
}

/// Own a generated snapshot in the caller's allocator, including all formal fields.
pub fn response(a: Allocator, source: ?SceneBattleInfo) !GetCurBattleInfoScRsp {
    var result = GetCurBattleInfoScRsp.init(a);
    // Adventure requires this child on success; zero stage/battle IDs clear BattleModule state.
    result.battle_info = if (source) |battle| try copy(a, battle) else SceneBattleInfo.init(a);
    return result;
}

/// Full generated snapshot copy across allocator ownership boundaries.
pub fn copy(a: Allocator, source: SceneBattleInfo) !SceneBattleInfo {
    const bytes = try source.encode(a);
    defer a.free(bytes);
    return SceneBattleInfo.decode(bytes, a);
}

pub const GetCurBattleInfoCsReq = @import("../generated/client.pb.zig").cur_battle__GetCurBattleInfoCsReq;
