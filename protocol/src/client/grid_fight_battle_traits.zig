//! Confirmed 4.5.51 GridFight battle trait fields.
//! NIEGDAPHKGC -> BattleGridFightTeamTraitData converter: 0x156FCF30.
const std = @import("std");
const protobuf = @import("protobuf");
const fd = protobuf.fd;
const Pve = @import("pve_battle_result.zig");

// MHFNFINKJKP. Native GetRoleIdListBySource reads role_id only when
// member_type==1, and selects source_type using GridFightTraitSourceMask.
pub const TraitMember = @import("../generated/client.pb.zig").grid_fight_battle_traits__TraitMember;

// FNDGNKPHLMP carries the persistent type2 counter and its preissued
// milestone -> drop-bundle plan. Result OB.map#5 reports only crossed entries.
pub const BonusCounterState = @import("../generated/client.pb.zig").grid_fight_battle_traits__BonusCounterState;

// IHIDPEDODEN: native RawTraitBonusCrossBattleCounter requires case103 even
// when a newly started game's actual counter is zero.
pub const TraitEffect = @import("../generated/client.pb.zig").grid_fight_battle_traits__TraitEffect;

pub const TeamTrait = @import("../generated/client.pb.zig").grid_fight_battle_traits__TeamTrait;
