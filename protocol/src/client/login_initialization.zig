// Minimal outgoing bodies for optional 4.5.51 login initialization queries.
// Empty protobuf child messages remain present; this projection does not accept gameplay data.
const std = @import("std");
const protobuf = @import("protobuf");
const fd = protobuf.fd;

pub const EmptyData = @import("../generated/client.pb.zig").login_initialization__EmptyData;

pub const BlindBoxGetDataCsReq = @import("../generated/client.pb.zig").login_initialization__BlindBoxGetDataCsReq;
pub const BlindBoxGetDataScRsp = @import("../generated/client.pb.zig").login_initialization__BlindBoxGetDataScRsp;
pub const PetMarbleGetDataCsReq = @import("../generated/client.pb.zig").login_initialization__PetMarbleGetDataCsReq;
pub const PetMarbleGetDataScRsp = @import("../generated/client.pb.zig").login_initialization__PetMarbleGetDataScRsp;
pub const LocalQuery10022CsReq = @import("../generated/client.pb.zig").login_initialization__LocalQuery10022CsReq;
pub const LocalQuery10022ScRsp = @import("../generated/client.pb.zig").login_initialization__LocalQuery10022ScRsp;

// Outgoing-only KLIPBCNOPNO: SyncServerData requires playing-info child#12.
pub const GetJukeboxDataScRsp = @import("../generated/client.pb.zig").login_initialization__GetJukeboxDataScRsp;

// Outgoing-only HAIFIDAHGJG: Pet area-list owner stays present.
pub const SocialPlayPetData = @import("../generated/client.pb.zig").login_initialization__SocialPlayPetData;

// Outgoing-only KPBCIIFIAGI: list#2 and layout#6 have constructor-initialized lists.
// Feature#8 stays absent; cold initialization uses zero expiry and empty entries.
pub const SocialPlayTrainData = @import("../generated/client.pb.zig").login_initialization__SocialPlayTrainData;

// Outgoing-only HHMGCCNGECJ; both concrete map handlers consume nested objects.
pub const SocialPlayGetDataScRsp = @import("../generated/client.pb.zig").login_initialization__SocialPlayGetDataScRsp;

// Outgoing-only PJFEPJKONAA subset. Both children are consumed without a null guard.
// Default progress takes the client's existing LogError/return branch; phase stays absent.
pub const ChenLingGetDataScRsp = @import("../generated/client.pb.zig").login_initialization__ChenLingGetDataScRsp;

// Outgoing-only PCBOLEAFMDN subset. Its rank#15 must remain present-empty;
// default rank ID 0 becomes client model rank 1; repeated fields are constructed empty.
pub const ChimeraDuelPlayerData = @import("../generated/client.pb.zig").login_initialization__ChimeraDuelPlayerData;

// Outgoing-only ALDPPBAIOEF subset. The success path requires player#8.
// Session#2 stays absent so TryCreate returns null before gameplay initialization.
pub const ChimeraDuelGetDataScRsp = @import("../generated/client.pb.zig").login_initialization__ChimeraDuelGetDataScRsp;

// Outgoing-only BBHANDBNKEJ subset. The no-prefs path consumes GCFGCHAMNOL#12;
// present-empty construction initializes its uint list and preserves default scalar values.
pub const ChimeraGetDataScRsp = @import("../generated/client.pb.zig").login_initialization__ChimeraGetDataScRsp;

// Outgoing-only OAJOMNJMJLE subset. The client requires all three child objects;
// their constructors initialize the empty repeated/map fields used by the callback.
pub const GetAlleyInfoScRsp = @import("../generated/client.pb.zig").login_initialization__GetAlleyInfoScRsp;

// Same-version LBPHINKJJIM. _UpdateStages consumes CJJHNFICDIM unconditionally.
// Outgoing-only subset: all nested lists remain empty after client construction.
pub const GetEvolveBuildQueryInfoScRsp = @import("../generated/client.pb.zig").login_initialization__GetEvolveBuildQueryInfoScRsp;

pub const GetRogueHandbookDataScRsp = @import("../generated/client.pb.zig").login_initialization__GetRogueHandbookDataScRsp;

pub const ChessData = @import("../generated/client.pb.zig").login_initialization__ChessData;

pub const ChessRogueQueryScRsp = @import("../generated/client.pb.zig").login_initialization__ChessRogueQueryScRsp;

// Same-version CCMNLLNLLOJ/6077 -> MDLPIFCHFPJ -> FDBDLBAPDBE.
// Native PermanentTalentInfo.Sync needs the tree present, even with no unlocked nodes.
pub const TournPermanentTalentInfo = @import("../generated/client.pb.zig").login_initialization__TournPermanentTalentInfo;

pub const RogueTournGetPermanentTalentInfoScRsp = @import("../generated/client.pb.zig").login_initialization__RogueTournGetPermanentTalentInfoScRsp;

pub const TournData = @import("../generated/client.pb.zig").login_initialization__TournData;

pub const RogueTournQueryScRsp = @import("../generated/client.pb.zig").login_initialization__RogueTournQueryScRsp;

// Same-version GAAMBBFPCHB. CycleScore.Sync copies #4/#11 into
// BeginTimeStamp/EndTimeStamp. The shared weekly-exp UI closes immediately on
// EndTimeStamp=0; use the simulator's existing long-lived activity window.
pub const CycleScoreData = @import("../generated/client.pb.zig").login_initialization__CycleScoreData;

pub const CycleScoreRewardGetDataScRsp = @import("../generated/client.pb.zig").login_initialization__CycleScoreRewardGetDataScRsp;

pub const PixAirGetDataScRsp = @import("../generated/client.pb.zig").login_initialization__PixAirGetDataScRsp;

// A fixed single occurrence of response repeated field #12. Outgoing-only subset:
// oneof branch12 is present while all GANFMBPEJPF child collections remain empty.
pub const CommonRogueCollectionData = @import("../generated/client.pb.zig").login_initialization__CommonRogueCollectionData;

pub const CommonRogueQueryScRsp = @import("../generated/client.pb.zig").login_initialization__CommonRogueQueryScRsp;

pub const TrainPartyData = @import("../generated/client.pb.zig").login_initialization__TrainPartyData;

pub const TrainPartyGetDataScRsp = @import("../generated/client.pb.zig").login_initialization__TrainPartyGetDataScRsp;

// GridFightGetData requires both talent children and season experience data.
// Active sessions and handbook are projected by grid_fight.zig.
// GLIFOLCEMIN retains recovered names. The entrance weekly timer reads the
// shared CycleScoreData.EndTimeStamp, not these season-exp fields.
pub const GridFightWeeklyExpData = @import("../generated/client.pb.zig").login_initialization__GridFightWeeklyExpData;

// FMNKKAMOHEE: both permanent and season trees synchronize unlocked IDs#15.
pub const GridFightTalentTree = @import("../generated/client.pb.zig").login_initialization__GridFightTalentTree;

pub const GridFightSeasonData = @import("../generated/client.pb.zig").login_initialization__GridFightSeasonData;

pub const GridFightPermanentData = @import("../generated/client.pb.zig").login_initialization__GridFightPermanentData;

pub const GridFightData = @import("../generated/client.pb.zig").login_initialization__GridFightData;

pub const GridFightGetDataScRsp = @import("../generated/client.pb.zig").login_initialization__GridFightGetDataScRsp;

// Same-version GNHMFIJAGIP. u32 preserves the wire enum value so the handler
// can reject values absent from the verified enum.
pub const GetMatchPlayDataCsReq = @import("../generated/client.pb.zig").login_initialization__GetMatchPlayDataCsReq;

// Outgoing-only subset of PNEGDOHOLDN; gameplay oneof stays absent.
pub const MatchPlayDefaultRecord = @import("../generated/client.pb.zig").login_initialization__MatchPlayDefaultRecord;

// Same-version HIEKCDEJNIL. A zero-mode record must remain present as 1a00.
pub const GetMatchPlayDataRsp = @import("../generated/client.pb.zig").login_initialization__GetMatchPlayDataRsp;
