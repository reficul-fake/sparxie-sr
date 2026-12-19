//! Exact 4.5.51 GridFight battle children.
//! SceneBattleInfo#1674 uses GridFightInfo. Common BattleAvatar is shared with
//! the independently confirmed current projection; do not use avatar tag15 as
//! a replacement for this scene-level branch.
const std = @import("std");
const protobuf = @import("protobuf");
const fd = protobuf.fd;

pub const BattleAvatar = @import("trial.zig").BattleAvatar;
pub const TeamTrait = @import("grid_fight_battle_traits.zig").TeamTrait;
pub const TraitEffect = @import("grid_fight_battle_traits.zig").TraitEffect;
pub const BonusCounterState = @import("grid_fight_battle_traits.zig").BonusCounterState;

// Entry and uploaded drops share the same authoritative generated type.
// The generated child retains the parameter oneof and enum identity as well.
pub const MonsterDrop = @import("../generated/current.pb.zig").BCCONKJHDJL;

// HNEBODEBELG -> CILNKGMHIIE, native156F9C90. The star is per monster,
// independent of roster stars and the battle's EnemyDifficultyLevel.
pub const GridFightMonsterData = @import("../generated/client.pb.zig").grid_fight_battle__GridFightMonsterData;

pub const UIntProperty = @import("../generated/client.pb.zig").grid_fight_battle__EquipmentData.DKHECDLNPLEEntry;

pub const DoubleProperty = @import("../generated/client.pb.zig").grid_fight_battle__EquipmentData.DCHECCANBICEntry;

// ACFLKPFDHIM -> BattleGridFightEquipData, native0x156FC120.
// The battle SrcType enum is0/1/2; inventory grant source5/8/9 is different.
pub const EquipmentData = @import("../generated/client.pb.zig").grid_fight_battle__EquipmentData;

// JJHJCIAPADP is cloned into BattleGridFightAvatarData.BattleExtInfo.
// It is nullable in the ordinary-role converter; absent is legal there.
pub const BattleExtInfo = @import("../generated/client.pb.zig").grid_fight_battle__BattleExtInfo;

// These variant values keep source names: their special-role semantics are
// outside the minimal ordinary deployment path.
pub const Ext101 = @import("../generated/client.pb.zig").grid_fight_battle__Ext101;

pub const Ext102 = @import("../generated/client.pb.zig").grid_fight_battle__Ext102;

// BJGJBNJDLIK -> BattleGridFightAvatarData, native0x156FBB90.
pub const RoleData = @import("../generated/client.pb.zig").grid_fight_battle__RoleData;

// PKDNDNABKII -> ABOOGEJAPHO; verified by both156FC1F0/156FCD20 converters.
pub const NpcData = @import("../generated/client.pb.zig").grid_fight_battle__NpcData;

// MIPDJDJLGPL: the root converter dereferences this submessage unconditionally.
// Keep it present even for a first battle; scalar roles not independently
// recovered here retain their exact source spelling.
pub const ContextInfo = @import("../generated/client.pb.zig").grid_fight_battle__ContextInfo;

pub const AugmentInfo = @import("../generated/client.pb.zig").grid_fight_battle__AugmentInfo;

pub const PortalInfo = @import("../generated/client.pb.zig").grid_fight_battle__PortalInfo;

pub const StringUIntProperty = @import("../generated/client.pb.zig").grid_fight_battle__GridFightInfo.ABHLIFEAGIGEntry;

// OJCBOMCCPDB -> GMMNMPCKJEM, native0x156FD4C0.
// Ordinary lists can be empty: the native protobuf ctor initializes them.
// Root#11 is different: callers must set context=.{} or provide its values.
// NPC#17 has its own data; projection#18 remains a separate unbound branch.
pub const GridFightInfo = @import("../generated/client.pb.zig").grid_fight_battle__GridFightInfo;

// NFPLDMFCLHA / GEEMFDBDMDH: both snapshots are dereferenced by _Sync.
pub const ResultExpState = @import("../generated/client.pb.zig").grid_fight_battle__ResultExpState;

pub const ResultExpChange = @import("../generated/client.pb.zig").grid_fight_battle__ResultExpChange;

// PLFKMENCDMM. The role identity is the gameplay RoleID, not AvatarID.
pub const ResultRoleDamage = @import("../generated/client.pb.zig").grid_fight_battle__ResultRoleDamage;
// KINJHHBJNJP. Effect layer comes from the entered battle's active traits.
pub const ResultTraitDamage = @import("../generated/client.pb.zig").grid_fight_battle__ResultTraitDamage;
// NFIDNDFHJGN. Keep the second uploaded damage measure's source name.
pub const ResultAugmentDamage = @import("../generated/client.pb.zig").grid_fight_battle__ResultAugmentDamage;
// BHBAILHMCOI: per-battle role, trait and augment damage summaries.
pub const ResultStatistics = @import("../generated/client.pb.zig").grid_fight_battle__ResultStatistics;

// GEDDNPGHNGP, confirmed by HpChangeInfo.Create0xD01DA10.
pub const HpChangeInfo = @import("../generated/client.pb.zig").grid_fight_battle__HpChangeInfo;

// ELDJBEKOLHB /8429, GridFightModule._OnGridFightEndBattleStageNotify.
// Root current_hp=0 is consumed as IsLose, not a harmless omitted counter.
pub const EndBattleStageNotify = @import("../generated/client.pb.zig").grid_fight_battle__EndBattleStageNotify;
