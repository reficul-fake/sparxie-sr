//! Same-version 4.5.51 GridFight startup projections. Field roles come from
//! GridFightGameSession.Sync / Player.SetData / Stage.RefreshMonsterData.
//! Player/Stage data plus required present-empty component variants are represented.
const std = @import("std");
const protobuf = @import("protobuf");
const fd = protobuf.fd;

pub const EmptyData = @import("../generated/client.pb.zig").grid_fight__EmptyData;

// IAABDBBJHOL /8794.
pub const StartGameCsReq = @import("../generated/client.pb.zig").grid_fight__StartGameCsReq;

// AAMEAOBEGKA /8416.
pub const ResumeGameCsReq = @import("../generated/client.pb.zig").grid_fight__ResumeGameCsReq;

// HGEAOCGDCHD / Player#1604. _SyncPlayerInfo dereferences the container;
// current-task#7 may be absent, and an empty finished-task list is accepted.
pub const TutorialInfo = @import("../generated/client.pb.zig").grid_fight__TutorialInfo;

// GMBMNFLMKPI; Player.SetData dereferences this child even with zero values.
pub const PlayerLockInfo = @import("../generated/client.pb.zig").grid_fight__PlayerLockInfo;

// NIHNGPKHEPC, component oneof#13.
pub const PlayerInfo = @import("../generated/client.pb.zig").grid_fight__PlayerInfo;

// AHKDPCIIELA. Runtime wave sync uses the parent node CampID.
pub const MonsterInfo = @import("../generated/client.pb.zig").grid_fight__MonsterInfo;

// PNAKHANCNGK. Protocol keys are 1-based; public client list indices are 0-based.
pub const MonsterWave = @import("../generated/client.pb.zig").grid_fight__MonsterWave;

// BCCONKJHDJL and CLPENACKJJE, read by GridFightBonusDropData.Create.
pub const BonusDrop = @import("../generated/client.pb.zig").BonusDrop;

pub const BonusDropList = @import("../generated/client.pb.zig").BonusDropList;

// KKBGIPCAGGH. Encounter cards read the first entry in bonus_drops.
pub const MonsterChoice = @import("../generated/client.pb.zig").grid_fight__MonsterChoice;

// MDJBBILMHLC.
pub const BattleNodeInfo = @import("../generated/client.pb.zig").grid_fight__BattleNodeInfo;

// NCKOKDHNJDC. ShowAugment reads bool#10 for the current node;
// future nodes use their authored IsAugment flag instead.
pub const NodeInfo = @import("../generated/client.pb.zig").grid_fight__NodeInfo;

// LAAMIAJFOMC: Stage affixes9 and settlement affix entries.
pub const AffixInfo = @import("../generated/client.pb.zig").grid_fight__AffixInfo;

// LHNCMINFONJ, the full Camp list consumed by MonsterRevealHintState.
pub const CampInfo = @import("../generated/client.pb.zig").grid_fight__CampInfo;

// KGMCLFHAJNJ. Ordered by chapter; GridFightStage indexes chapter_id - 1.
pub const BossInfo = @import("../generated/client.pb.zig").grid_fight__BossInfo;

// BEEFLEJAOCN, component oneof#2.
pub const StageInfo = @import("../generated/client.pb.zig").grid_fight__StageInfo;

// FIIJNPBFJBG. Component#4 is consumed by _SyncContextValue -> BAC8DA0.
// Its map#5 initializes the client's string -> FixPoint context dictionary.
pub const ContextValue = @import("../generated/client.pb.zig").grid_fight__ContextValue;

// Update#899 -> FADHEIGJENF#12; incremental global counter values.
pub const GlobalValueUpdate = @import("../generated/client.pb.zig").grid_fight__GlobalValueUpdate;

// ONKMLAEHDBO outgoing projection; each entry sets exactly one variant.
// MGBHKCMHDOK: type2 preparation state is its scalar oneof1371. A
// present zero must stay distinguishable from an absent variant.
pub const TraitEffectState = @import("../generated/client.pb.zig").grid_fight__TraitEffectState;

// FBNGHMHHHLL, within FFOGFOBHDEK. Recovered counter and Elation paths.
pub const TraitState = @import("../generated/client.pb.zig").grid_fight__TraitState;

pub const TraitStateComponent = @import("../generated/client.pb.zig").grid_fight__TraitStateComponent;

// JLKCBOIFJKC. IsRecover controls client restoration effects, not reward claims.
pub const TraitEffectUpdate = @import("../generated/client.pb.zig").grid_fight__TraitEffectUpdate;

pub const ComponentInfo = @import("../generated/client.pb.zig").grid_fight__ComponentInfo;

// HEHOBDGMMJM, consumed by GridFightUnlockTraitMember. Membership compares
// full gameplay RoleID, not AvatarID or a unit UID (native D1EF100).
pub const UnlockTraitMember = @import("../generated/client.pb.zig").grid_fight__UnlockTraitMember;

// GFOMAIAIDFA: EEMLGHKOPFA/13AED9D0 reads remaining5 for IsEasy/D167B30.
pub const EasyNodes = @import("../generated/client.pb.zig").grid_fight__EasyNodes;

// KPMOCBIIMHH / KGKCFDPJLBC. DelayGrantConstrait compares role UID#3
// and blocks deployment while remaining_nodes#6 is nonzero. The description
// compiler resolves role_id#2 through GridFightModule.GetRoleConfig.
pub const DelayedRole = @import("../generated/client.pb.zig").grid_fight__DelayedRole;

// NJKFOJJDGGG. Independently recovered modifier variants.
// Native modifier UpdateAdd uses uid as the stable instance key.
// LFOCLBEMIEM. CDAGBOJJOPO matches exact chapter/section (zero is wildcard),
// then source NodeType; GetModifiedNodeType returns target_type.
pub const ReplaceNode = @import("../generated/client.pb.zig").grid_fight__ReplaceNode;

// FAFBDGCEAHD / runtime HEBDCPNECAD. TraitID0 applies the population cap
// to every trait; the client reselects an authored tier from the capped count.
pub const LimitTraitLayer = @import("../generated/client.pb.zig").grid_fight__LimitTraitLayer;

// PIKKAEBHIKF, consumed by GridFightAutoAddBonusModifier.get_NpcUID.
pub const AutoAddBonus = @import("../generated/client.pb.zig").grid_fight__AutoAddBonus;

// OHBLOLLNHIC / modifier#1445. JGDJHBBGGEO feeds the RandomPropertyByRole
// and RandomPropertyByEquip remark parsers; it carries choice identity only.
pub const RandomTraitProperty = @import("../generated/client.pb.zig").grid_fight__RandomTraitProperty;

pub const Modifier = @import("../generated/client.pb.zig").grid_fight__Modifier;

// HKDACEAEDDE: Session#2 supplies its list#9 to the preparation modifier owner.
pub const ModifierState = @import("../generated/client.pb.zig").grid_fight__ModifierState;

// CLFABOEKMJI. GridFightAugment.GetDescDetailObject reads equipment IDs#8.
// Default comes from ConstValueCommon GridFight_PhainonEquipPreset.
pub const ContextData = @import("../generated/client.pb.zig").grid_fight__ContextData;

// MPIMAEMCEFH. PendingAction#7 may be absent; required components are sent explicitly.
pub const SessionInfo = @import("../generated/client.pb.zig").grid_fight__SessionInfo;

// DHOCOJLJPPA /8717. Pairing uses verified same-version generated ordering.
pub const StartGameScRsp = @import("../generated/client.pb.zig").grid_fight__StartGameScRsp;

// LPIJFPCGAKO /8629: empty saved GameRef presets. Repeated presets#12
// Saved recommendation slots are distinct from active-session team/grid data.

// FGMKGOIIFFL /8783.
pub const ResumeGameScRsp = @import("../generated/client.pb.zig").grid_fight__ResumeGameScRsp;

// FLHIDBDFFKG /8574; paired with named QuitSettle8462 by current registry order.
pub const QuitSettleScRsp = @import("../generated/client.pb.zig").grid_fight__QuitSettleScRsp;

// CHCHAJIANIM / IPFFLNPMCEG / IHGANLCNHBD: initial strategy choice.
pub const AugmentCandidate = @import("../generated/client.pb.zig").grid_fight__AugmentCandidate;
pub const AugmentSelection = @import("../generated/client.pb.zig").grid_fight__AugmentSelection;
// Same-version PGECGKEKFNC: D07CD40 swaps source18/1c into RoleID/Star.
pub const ForgeRoleCandidate = @import("../generated/client.pb.zig").grid_fight__ForgeRoleCandidate;
// FGLLAJMCPKM / PendingAction308.
pub const ForgeRoleSelection = @import("../generated/client.pb.zig").grid_fight__ForgeRoleSelection;
// FLFHACPLDJE / D07ABA0: gold10 or role12.
pub const ForgeExpertCandidate = @import("../generated/client.pb.zig").grid_fight__ForgeExpertCandidate;
// FKJMGFOPHHN / PendingAction1118.
pub const ForgeExpertSelection = @import("../generated/client.pb.zig").grid_fight__ForgeExpertSelection;
// LFONAPFHAOB / FNNFHNKHIDD: zero-based selected candidate.
pub const SelectForgeCandidate = @import("../generated/client.pb.zig").grid_fight__SelectForgeCandidate;

// HNPHLAHJPOB / PendingAction1811. Native storage swaps these two counters.
pub const EncounterSelection = @import("../generated/client.pb.zig").grid_fight__EncounterSelection;
// OHAINOHGKCM; native positions are1(left),2(right), not list indices.
pub const SelectEncounter = @import("../generated/client.pb.zig").grid_fight__SelectEncounter;
// KEPIEGKPFIJ / SyncUpdate1608.
pub const EncounterSelectionUpdate = @import("../generated/client.pb.zig").grid_fight__EncounterSelectionUpdate;
// NDAMFDIDKGB8486 and registeredAIDDODLHDLE8679.
pub const UpdateEliteBranchSelectCsReq = @import("../generated/client.pb.zig").grid_fight__UpdateEliteBranchSelectCsReq;
pub const UpdateEliteBranchSelectScRsp = @import("../generated/client.pb.zig").grid_fight__UpdateEliteBranchSelectScRsp;

// IAKEDFLIOFD / Draft2024; NBGDEFLFLMI candidates. Native D03E6C6
// maps source28/2c to max/current refresh and source24 to selection count.
pub const SupplyCandidate = @import("../generated/client.pb.zig").grid_fight__SupplyCandidate;
pub const SupplySelection = @import("../generated/client.pb.zig").grid_fight__SupplySelection;
// HMNMJKCHABE / select471. D03E65A assigns one-based candidate indices.
pub const SelectSupply = @import("../generated/client.pb.zig").grid_fight__SelectSupply;

pub const PendingAction = @import("../generated/client.pb.zig").grid_fight__PendingAction;
// PPGEBEBPMJC / KGFNICBCMOA, owned augmentation component#6.
pub const OwnedAugment = @import("../generated/client.pb.zig").grid_fight__OwnedAugment;
pub const AugmentState = @import("../generated/client.pb.zig").grid_fight__AugmentState;
pub const SelectAugment = @import("../generated/client.pb.zig").grid_fight__SelectAugment;
// GIOLAAKLDED / HandlePendingAction130. Reroll targets the current augment ID.
pub const RerollAugment = @import("../generated/client.pb.zig").grid_fight__RerollAugment;
// AFPDIFAPAEA /8477; supported selection, reroll and stage-confirmation actions.
pub const HandlePendingActionCsReq = @import("../generated/client.pb.zig").grid_fight__HandlePendingActionCsReq;
// CJLEJIGIKOF /8757: ack alone does not finish the selection.
pub const HandlePendingActionScRsp = @import("../generated/client.pb.zig").grid_fight__HandlePendingActionScRsp;
pub const AddAugment = @import("../generated/client.pb.zig").grid_fight__AddAugment;
// Experience payload carried by Update oneof#958.
pub const ExperienceUpdate = @import("../generated/client.pb.zig").grid_fight__ExperienceUpdate;
// FMJDDIHBELC / Update#424. _ProcessUpdateInfo0xD0C4600 passes
// current HP#13 and max HP#6 into GridFightPlayer.UpdateHP(int,uint).
pub const HealthUpdate = @import("../generated/client.pb.zig").grid_fight__HealthUpdate;

// MMEDLCAENAL / Update84. Incremental tags differ from the OrbInfo snapshot.
pub const AddOrbUpdate = @import("../generated/client.pb.zig").grid_fight__AddOrbUpdate;

// KFNCAIHIHCM: each update sets one variant; action IDs are nonzero.
// AINFNFIDGFF -> GridFightStage.UpdateNode0xD1620D0.
pub const NodeUpdate = @import("../generated/client.pb.zig").grid_fight__NodeUpdate;
pub const Update = @import("../generated/client.pb.zig").grid_fight__Update;
pub const UpdateSource = @import("../generated/client.pb.zig").grid_fight__UpdateSource;
// OILCMCPNBEO /8711.
pub const SyncUpdateResultScNotify = @import("../generated/client.pb.zig").grid_fight__SyncUpdateResultScNotify;

// IBPDPCOGDEP / DBONCGFHHDN, world-orb state component#1.
pub const OrbInfo = @import("../generated/client.pb.zig").grid_fight__OrbInfo;
pub const OrbState = @import("../generated/client.pb.zig").grid_fight__OrbState;
// IKMOCJBMGOJ /8741; observed manual single-orb click leaves#13=false.
pub const GetOrbCsReq = @import("../generated/client.pb.zig").grid_fight__GetOrbCsReq;
// PNHDGCBLPGD /8492, matched by the active BonusOrbPanel response waiter.
pub const GetOrbScRsp = @import("../generated/client.pb.zig").grid_fight__GetOrbScRsp;

// CDEAABODKCP / HKFECLCHBFJ: role UIDs and bench positions are GridFight-local.
// The client factory creates skill, equipment and property subobjects from ID/star.
pub const RoleInfo = @import("../generated/client.pb.zig").RoleInfo;
// GGAKNLJJNEI. D102970/Create and D1030F0/Update identify UID/config/position.
pub const NpcInfo = @import("../generated/client.pb.zig").grid_fight__NpcInfo;
// NJBGFHDPFNO, the ordinary role variant of a shop good.
pub const ShopRole = @import("../generated/client.pb.zig").grid_fight__ShopRole;
// HDEIAANGMDB: the list ordinal is the zero-based goods index.
// ELJOHIOHPMJ; D15D100 reads HDE.oneof1071 and looks up its ID.
pub const ShopSpecialGood = @import("../generated/client.pb.zig").grid_fight__ShopSpecialGood;
pub const ShopGoods = @import("../generated/client.pb.zig").grid_fight__ShopGoods;
// BOPHDCKJMMN: the current client reads weight#4; #3 keeps its source name.
pub const ShopRarityWeight = @import("../generated/client.pb.zig").grid_fight__ShopRarityWeight;
// MONJNCPINKN; entries are consumed in rarity 1..5 order.
pub const ShopRarityWeights = @import("../generated/client.pb.zig").grid_fight__ShopRarityWeights;
// POCJDMMANBM, component oneof#14. Sync dereferences weights.
pub const ShopState = @import("../generated/client.pb.zig").grid_fight__ShopState;
// HONNGJEMGGH, Update oneof#938. Goods replace the whole slot list.
// Update dereferences weights, so every shop update supplies the container.
pub const ShopUpdate = @import("../generated/client.pb.zig").grid_fight__ShopUpdate;
// JBOOPAPNFDC /8454. The bool's semantics are not yet recovered.
pub const BuyGoodsCsReq = @import("../generated/client.pb.zig").grid_fight__BuyGoodsCsReq;
// CBEEKLPIEMK /8546: indices also clear the client's pending-buy set.
pub const BuyGoodsScRsp = @import("../generated/client.pb.zig").grid_fight__BuyGoodsScRsp;
// IPHBHKOOGBJ /8718. Recycle targets the GridFight-local role UID.
pub const RecycleRoleCsReq = @import("../generated/client.pb.zig").grid_fight__RecycleRoleCsReq;
// JGAEMGBIAIK /8627, checked by the typed recycle response handler.
pub const RecycleRoleScRsp = @import("../generated/client.pb.zig").grid_fight__RecycleRoleScRsp;
// LKDMCPDHEGM /8459, an empty manual-refresh request.
pub const RefreshShopCsReq = EmptyData;
// CEGIAKADMHP /8656, the explicit manual-refresh response waiter.
pub const RefreshShopScRsp = @import("../generated/client.pb.zig").grid_fight__RefreshShopScRsp;
// CFHEKNFNMIP /8449.
pub const LockShopCsReq = @import("../generated/client.pb.zig").grid_fight__LockShopCsReq;
// CGBKKGNFMKL /8484, paired by same-version generated request/response order.
pub const LockShopScRsp = @import("../generated/client.pb.zig").grid_fight__LockShopScRsp;
// MHEGMHKHAAD: ordinary GridItem placement uses GridFight-local UIDs.
pub const GridItemPosition = @import("../generated/client.pb.zig").grid_fight__GridItemPosition;
// GEKBDAKFNHK /8743.
pub const UpdatePosCsReq = @import("../generated/client.pb.zig").grid_fight__UpdatePosCsReq;
// LMKKDOLLDJK /8543, the ordinary GridItem placement response.
pub const UpdatePosScRsp = @import("../generated/client.pb.zig").grid_fight__UpdatePosScRsp;
pub const TeamState = @import("../generated/client.pb.zig").grid_fight__TeamState;

// DDAMEHEPOBD, ordered candidate array; UseForge selects its zero-based index.
pub const ForgeInfo = @import("../generated/client.pb.zig").grid_fight__ForgeInfo;
pub const ForgeAward = @import("../generated/client.pb.zig").grid_fight__ForgeAward;
pub const ForgeEquipment = @import("../generated/client.pb.zig").grid_fight__ForgeEquipment;
// IJDLENJJBHJ; generated bindings include the additional-property map.
pub const EquipmentInfo = @import("../generated/client.pb.zig").EquipmentInfo;
// LALKBPJANIH snapshot and FLGMGNEOFBH delta use distinct tags.
pub const ConsumableInfo = @import("../generated/client.pb.zig").grid_fight__ConsumableInfo;
pub const ConsumableDelta = @import("../generated/client.pb.zig").grid_fight__ConsumableDelta;
// BDDDLOFNCHN / LMIF oneof1588: actual350102 wrench request.
pub const ConsumableRoleTarget = @import("../generated/client.pb.zig").grid_fight__ConsumableRoleTarget;
pub const ConsumableCopyTarget = @import("../generated/client.pb.zig").grid_fight__ConsumableCopyTarget;
pub const ConsumableUpgradeTarget = @import("../generated/client.pb.zig").grid_fight__ConsumableUpgradeTarget;
pub const ConsumableRollTarget = @import("../generated/client.pb.zig").grid_fight__ConsumableRollTarget;
pub const ConsumableRecommendTarget = @import("../generated/client.pb.zig").grid_fight__ConsumableRecommendTarget;
pub const ConsumableTarget = @import("../generated/client.pb.zig").grid_fight__ConsumableTarget;
// MOIONLDJGJI /8672: sender D8E1F80 copies ItemID/GroupID together.
pub const UseConsumableCsReq = @import("../generated/client.pb.zig").grid_fight__UseConsumableCsReq;
// KAHAOOJHJPK /8569: same-version generated request/response sequence.
pub const UseConsumableScRsp = @import("../generated/client.pb.zig").grid_fight__UseConsumableScRsp;
pub const InventoryState = @import("../generated/client.pb.zig").grid_fight__InventoryState;
pub const ItemUpdate = @import("../generated/client.pb.zig").grid_fight__ItemUpdate;
pub const UseForgeCsReq = @import("../generated/client.pb.zig").grid_fight__UseForgeCsReq;
// FHNLBDMKPEM8495, paired with named request8765 in the current registry order.
pub const UseForgeScRsp = @import("../generated/client.pb.zig").grid_fight__UseForgeScRsp;
pub const EquipDressCsReq = @import("../generated/client.pb.zig").grid_fight__EquipDressCsReq;
// JIOMOCFOMOA8790 is the explicit TryDressEquipToRole response waiter.
pub const EquipDressScRsp = @import("../generated/client.pb.zig").grid_fight__EquipDressScRsp;

// HMBDOOHKIBC /8420, paired with the empty LFEFLIMJOGO /8668 request.
pub const BuyExpScRsp = @import("../generated/client.pb.zig").grid_fight__BuyExpScRsp;
// GOCIGPCDKDJ; GridFightSettleRecord.Create copies these seven scalar fields.
pub const SettleStatistics = @import("../generated/client.pb.zig").grid_fight__SettleStatistics;

// OEDHMAHDECC. Stats and the excepted-role container are dereferenced by Create.
pub const SettleRecord = @import("../generated/client.pb.zig").grid_fight__SettleRecord;

// OLPFMPIKIPK /8739, registered to GridFightModule._OnGridFightSettleNotify.
pub const SettleNotify = @import("../generated/client.pb.zig").grid_fight__SettleNotify;

// CFIDOJGKBHB /8528 -> GGAMIKNEDGE /8671; named LeaveState direct sender.
pub const QuitLeaveGameScRsp = @import("../generated/client.pb.zig").grid_fight__QuitLeaveGameScRsp;

pub const HandbookRoles = @import("../generated/client.pb.zig").grid_fight__HandbookRoles;
pub const HandbookEquipment = @import("../generated/client.pb.zig").grid_fight__HandbookEquipment;
pub const HandbookMonsters = @import("../generated/client.pb.zig").grid_fight__HandbookMonsters;
pub const HandbookAugments = @import("../generated/client.pb.zig").grid_fight__HandbookAugments;
pub const HandbookPortals = @import("../generated/client.pb.zig").grid_fight__HandbookPortals;
// NMECHIFGKAD: the six UI tabs use five server-tracked categories. Traits use
// the client trait catalog rather than a sixth protobuf child.
pub const Handbook = @import("../generated/client.pb.zig").grid_fight__Handbook;

// PEFKOGMGEIC / pending-action765. GridFightPortalSelectAction.Sync copies
// proto +0x24/+0x28 into RollTimes/MaxRollTimes, respectively.
pub const PortalSelection = @import("../generated/client.pb.zig").grid_fight__PortalSelection;
// LAPOAFHDNCM / HandlePendingAction1844.
pub const SelectPortal = @import("../generated/client.pb.zig").grid_fight__SelectPortal;
// GIDEDMOPFKF / Stage.portals3 and settlement portals7.
pub const OwnedPortal = @import("../generated/client.pb.zig").grid_fight__OwnedPortal;
// MOENFCDKGMJ / update2025.
pub const PortalUpdate = @import("../generated/client.pb.zig").grid_fight__PortalUpdate;

// HENDEHGPKMF; queried through GetGameFormationsScRsp.presets#12.
pub const SavedFormation = @import("../generated/client.pb.zig").grid_fight__SavedFormation;

pub const GetGameFormationsScRsp = @import("../generated/client.pb.zig").grid_fight__GetGameFormationsScRsp;

// IBEMBMGFDBJ/8455, exact named native SaveFormationToServer sender.
// bool11 is fixed false in the observed ordinary save call; retain raw name.
pub const UpdateGameFormationCsReq = @import("../generated/client.pb.zig").grid_fight__UpdateGameFormationCsReq;
// FKCIBPKMODK/8536, _OnUpdateGameFormation root-class check independently confirmed.
pub const UpdateGameFormationScRsp = @import("../generated/client.pb.zig").grid_fight__UpdateGameFormationScRsp;

// HKOAOCKBBJA/8559, exact named DeleteFormation sender.
pub const DeleteGameFormationCsReq = @import("../generated/client.pb.zig").grid_fight__DeleteGameFormationCsReq;
// OENNAOAFAMA/8490: adjacent generated response registration, no typed waiter needed by client delete.
pub const DeleteGameFormationScRsp = @import("../generated/client.pb.zig").grid_fight__DeleteGameFormationScRsp;

// CCGJDDBKIDE/8513; native ApplyFormation uses operation1, UnApplyFormation2.
pub const SetGameFormationCsReq = @import("../generated/client.pb.zig").grid_fight__SetGameFormationCsReq;
// JKGILKGILAI/8669: adjacent generated response registration.
pub const SetGameFormationScRsp = @import("../generated/client.pb.zig").grid_fight__SetGameFormationScRsp;

// BDNCOOANAEA/8748, named TryCraftEquip sender. Luau UI bindings independently
// identify TargetEquipItemID and optional TargetRoleUniqueID.
pub const EquipCraftCsReq = @import("../generated/client.pb.zig").grid_fight__EquipCraftCsReq;
// MFLDDCIFAJN/8550, independently recovered typed waiter.
pub const EquipCraftScRsp = @import("../generated/client.pb.zig").grid_fight__EquipCraftScRsp;

// LHDIOCPFGHJ/8722 and NGIPBCJPFPG/8719. The native consumer checks retcode
// before accessing battle_info#2. Success carries the dedicated scene#1674 data.
pub const EnterBattleStageScRsp = @import("../generated/client.pb.zig").grid_fight__EnterBattleStageScRsp;
// MEPDHDGCGKH/8619 -> LFDIMJCMNDJ/8526, already-prepared confirmation.
pub const BackToPrepareScRsp = @import("../generated/client.pb.zig").grid_fight__BackToPrepareScRsp;

// Current equipment tracking: request FDBMEIIMMJD / response KLLHNFLCDGF.
pub const EquipTrackRequestEntry = @import("../generated/client.pb.zig").grid_fight__EquipTrackRequestEntry;
pub const UpdateEquipTrackCsReq = @import("../generated/client.pb.zig").grid_fight__UpdateEquipTrackCsReq;
pub const UpdateEquipTrackScRsp = @import("../generated/client.pb.zig").grid_fight__UpdateEquipTrackScRsp;
// JJOBHGFOGHP; PlayerInfo#5 and update724 -> MDKHMNKAECP#8.
pub const EquipTrack = @import("../generated/client.pb.zig").grid_fight__EquipTrack;
pub const EquipTrackUpdate = @import("../generated/client.pb.zig").grid_fight__EquipTrackUpdate;

// MCDBJHOCGHI /8488; TrackTrait and UntrackTrait use the same bool.
pub const TrackTraitCsReq = @import("../generated/client.pb.zig").grid_fight__TrackTraitCsReq;
// IIFPPBCFBBC /8776.
pub const TrackTraitScRsp = @import("../generated/client.pb.zig").grid_fight__TrackTraitScRsp;
// FBCIJONDIJE / Update236; UpdateTrackTrait replaces the full list.
pub const TraitTrackUpdate = @import("../generated/client.pb.zig").grid_fight__TraitTrackUpdate;

// Native GridFightRecommendEquipSelection and its HandlePendingAction argument.
pub const RecommendedEquipmentSelection = @import("../generated/client.pb.zig").grid_fight__RecommendedEquipmentSelection;
pub const SelectRecommendedEquipment = @import("../generated/client.pb.zig").grid_fight__SelectRecommendedEquipment;
