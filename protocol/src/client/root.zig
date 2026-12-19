//! Current-client generated aliases and business conversions. CmdID routing is owned here.
pub const avatar_equipment = @import("avatar_equipment.zig");
pub const commands = @import("commands.zig");
pub const grid_fight = @import("grid_fight.zig");
pub const grid_fight_elation = @import("grid_fight_elation.zig");
pub const grid_fight_enhance = @import("grid_fight_enhance.zig");
pub const grid_fight_fate_pray = @import("grid_fight_fate_pray.zig");
pub const grid_fight_role_options = @import("grid_fight_role_options.zig");
pub const grid_fight_partner = @import("grid_fight_partner.zig");
pub const grid_fight_hunter = @import("grid_fight_hunter.zig");

const std = @import("std");
const protobuf = @import("protobuf");
const ArrayList = std.ArrayList;
const ManagedString = protobuf.ManagedString;
const fd = protobuf.fd;
pub const interact_prop = @import("interact_prop.zig");
pub const activity_schedule = @import("activity_schedule.zig");
pub const video_version_key = @import("video_version_key.zig");
pub const replace_lineup = @import("replace_lineup.zig");
pub const player_setting = @import("player_setting.zig");
pub const npc_reward = @import("npc_reward.zig");
pub const avatar_enhanced = @import("avatar_enhanced.zig");
pub const avatar_skin = @import("avatar_skin.zig");
pub const assist = @import("assist.zig");
pub const trial = @import("trial.zig");
pub const friend_record = @import("friend_record.zig");
pub const post_login = @import("post_login.zig");

/// Same-version path selection request396 and response347.
pub const SetAvatarPathCsReq = avatar_path.SetAvatarPathCsReq;
pub const SetAvatarPathScRsp = @import("../generated/client.pb.zig").root__SetAvatarPathScRsp;

/// 4.5.51 wire layout for the scene identity carried by EnterScene.
pub const SceneIdentifier = @import("../generated/client.pb.zig").root__SceneIdentifier;

/// 4.5.51 wire layout for CmdEnterSceneCsReq (CmdID 1463).
pub const EnterSceneCsReq = @import("../generated/client.pb.zig").root__EnterSceneCsReq;

/// 4.5.51 wire layout for CmdEnterSceneScRsp (CmdID 1409).
pub const EnterSceneScRsp = @import("../generated/client.pb.zig").root__EnterSceneScRsp;

/// 4.5.51 mission custom-value entry used by FinishTalkMission.
pub const MissionCustomValue = @import("../generated/client.pb.zig").root__MissionCustomValue;

/// 4.5.51 wire layout for CmdFinishTalkMissionCsReq (CmdID 1205).
pub const FinishTalkMissionCsReq = @import("../generated/client.pb.zig").root__FinishTalkMissionCsReq;

/// 4.5.51 wire layout for CmdFinishTalkMissionScRsp (CmdID 1275).
pub const FinishTalkMissionScRsp = @import("../generated/client.pb.zig").root__FinishTalkMissionScRsp;

pub const login_initialization = @import("login_initialization.zig");

const login = @import("login.zig");
pub const PlayerGetTokenScRsp = login.PlayerGetTokenScRsp;
pub const PlayerLoginCsReq = login.PlayerLoginCsReq;
pub const PlayerBasicInfo = login.PlayerBasicInfo;
pub const PlayerLoginScRsp = login.PlayerLoginScRsp;

const consumer = @import("consumer.zig");
pub const HHJGMFEALEB = consumer.HHJGMFEALEB;
pub const AOCCEBGNPJA = consumer.AOCCEBGNPJA;
pub const JNLNCKDBOLK = consumer.JNLNCKDBOLK;
pub const GetBasicInfoScRsp = consumer.GetBasicInfoScRsp;
pub const makeGetBasicInfoScRsp = consumer.makeGetBasicInfoScRsp;
pub const Tutorial = consumer.Tutorial;
pub const TutorialGuide = consumer.TutorialGuide;
pub const GetTutorialScRsp = consumer.GetTutorialScRsp;
pub const GetTutorialGuideScRsp = consumer.GetTutorialGuideScRsp;
pub const UnlockTutorialScRsp = consumer.UnlockTutorialScRsp;
pub const UnlockTutorialGuideScRsp = consumer.UnlockTutorialGuideScRsp;
pub const Item = consumer.Item;
pub const ItemList = consumer.ItemList;
pub const ClientMail = consumer.ClientMail;
pub const GetMailScRsp = consumer.GetMailScRsp;

pub const response = @import("response.zig");
pub const PlayerSimpleInfo = response.PlayerSimpleInfo;
pub const FriendSimpleInfo = response.FriendSimpleInfo;
pub const GetFriendListInfoScRsp = response.GetFriendListInfoScRsp;
pub const BuyGoodsScRsp = response.BuyGoodsScRsp;
pub const TakeMailAttachmentScRsp = response.TakeMailAttachmentScRsp;

pub const request = @import("request.zig");
pub const BuyGoodsCsReq = request.BuyGoodsCsReq;
pub const TakeMailAttachmentCsReq = request.TakeMailAttachmentCsReq;

pub const lineup = @import("lineup.zig");
pub const AvatarType = lineup.AvatarType;
pub const ExtraLineupType = lineup.ExtraLineupType;
pub const SpBarInfo = lineup.SpBarInfo;
pub const LineupAvatar = lineup.LineupAvatar;
pub const LineupInfo = lineup.LineupInfo;
pub const GetCurLineupDataScRsp = lineup.GetCurLineupDataScRsp;
pub const SyncLineupNotify = lineup.SyncLineupNotify;
pub const ChangeLineupLeaderCsReq = lineup.ChangeLineupLeaderCsReq;
pub const ChangeLineupLeaderScRsp = lineup.ChangeLineupLeaderScRsp;

pub const bag = @import("bag.zig");
pub const Material = bag.Material;
pub const Equipment = bag.Equipment;
pub const RelicAffix = bag.RelicAffix;
pub const Relic = bag.Relic;
pub const GetBagScRsp = bag.GetBagScRsp;

pub const gacha_info = @import("gacha_info.zig");
pub const GachaCeilingAvatar = gacha_info.GachaCeilingAvatar;
pub const GachaCeiling = gacha_info.GachaCeiling;
pub const GachaInfo = gacha_info.GachaInfo;
pub const GetGachaInfoScRsp = gacha_info.GetGachaInfoScRsp;

pub const scene = @import("scene.zig");
pub const scene_cleanup = @import("scene_cleanup.zig");
pub const scene_requests = @import("scene_requests.zig");
pub const GetCurSceneInfoScRsp = scene.GetCurSceneInfoScRsp;
pub const EnterSceneByServerScNotify = scene.EnterSceneByServerScNotify;

pub const login_finish = @import("login_finish.zig");
pub const PlayerLoginFinishCsReq = login_finish.PlayerLoginFinishCsReq;
pub const PlayerLoginFinishScRsp = login_finish.PlayerLoginFinishScRsp;
pub const ContentPackageGetDataScRsp = login_finish.ContentPackageGetDataScRsp;
pub const ContentPackageSyncDataScNotify = login_finish.ContentPackageSyncDataScNotify;
pub const ContentPackageData = login_finish.ContentPackageData;
pub const ContentPackageInfo = login_finish.ContentPackageInfo;

pub const heartbeat = @import("heartbeat.zig");
pub const PlayerHeartBeatCsReq = heartbeat.PlayerHeartBeatCsReq;
pub const PlayerHeartBeatScRsp = heartbeat.PlayerHeartBeatScRsp;
pub const ClientDownloadData = heartbeat.ClientDownloadData;
pub const ClientDownloadDataScNotify = heartbeat.ClientDownloadDataScNotify;

pub const quest = @import("quest.zig");
pub const QuestStatus = quest.QuestStatus;
pub const Quest = quest.Quest;
pub const GetQuestDataScRsp = quest.GetQuestDataScRsp;

pub const mission_status = @import("mission_status.zig");
pub const MissionStatus = mission_status.MissionStatus;
pub const GetMissionStatusCsReq = mission_status.GetMissionStatusCsReq;
pub const GetMissionStatusScRsp = mission_status.GetMissionStatusScRsp;
pub const GetMissionDataScRsp = mission_status.GetMissionDataScRsp;
pub const Mission = mission_status.Mission;

pub const avatar = @import("avatar.zig");
pub const GetAvatarDataCsReq = avatar.GetAvatarDataCsReq;
pub const GetAvatarDataScRsp = avatar.GetAvatarDataScRsp;
pub const Avatar = avatar.Avatar;
pub const AvatarPathData = avatar.AvatarPathData;
pub const EquipRelic = avatar.EquipRelic;
pub const AvatarPathSkillTree = avatar.AvatarPathSkillTree;

pub const player_sync = @import("player_sync.zig");
pub const PlayerSyncScNotify = player_sync.PlayerSyncScNotify;
pub const AvatarSync = player_sync.AvatarSync;

pub const outfit = @import("outfit.zig");
pub const PlayerOutfit = outfit.PlayerOutfit;
pub const SetPlayerOutfitCsReq = outfit.SetPlayerOutfitCsReq;
pub const SetPlayerOutfitScRsp = outfit.SetPlayerOutfitScRsp;

pub const use_item = @import("use_item.zig");
pub const UseItemCsReq = use_item.UseItemCsReq;
pub const UseItemScRsp = use_item.UseItemScRsp;

pub const pre_avatar_growth = @import("pre_avatar_growth.zig");
pub const GetPreAvatarGrowthInfoScRsp = pre_avatar_growth.GetPreAvatarGrowthInfoScRsp;

pub const queries = @import("query.zig");
pub const ArchiveData = queries.ArchiveData;
pub const GetArchiveDataScRsp = queries.GetArchiveDataScRsp;
pub const GetUpdatedArchiveDataScRsp = queries.GetUpdatedArchiveDataScRsp;
pub const GetPhoneDataScRsp = queries.GetPhoneDataScRsp;
pub const GetFirstTalkNpcCsReq = queries.GetFirstTalkNpcCsReq;
pub const FirstNpcTalkInfo = queries.FirstNpcTalkInfo;
pub const GetFirstTalkNpcScRsp = queries.GetFirstTalkNpcScRsp;

pub const simple_action = @import("simple_action.zig");
pub const GetChatEmojiListScRsp = simple_action.GetChatEmojiListScRsp;
pub const UpdateGroupPropertyCsReq = simple_action.UpdateGroupPropertyCsReq;
pub const UpdateGroupPropertyScRsp = simple_action.UpdateGroupPropertyScRsp;

pub const entered_scene = @import("entered_scene.zig");
pub const EnteredFloor = entered_scene.EnteredFloor;
pub const GetEnteredSceneScRsp = entered_scene.GetEnteredSceneScRsp;
pub const EnteredSceneChangeScNotify = entered_scene.EnteredSceneChangeScNotify;

pub const avatar_path = @import("avatar_path.zig");
pub const AvatarPathChangedNotify = avatar_path.AvatarPathChangedNotify;

pub const challenge = @import("challenge.zig");
pub const GetChallengeScRsp = challenge.GetChallengeScRsp;

pub const QuitBattleScNotify = challenge.QuitBattleScNotify;
pub const LeaveChallengeScRsp = challenge.LeaveChallengeScRsp;

pub const cur_challenge = @import("cur_challenge.zig");
pub const GetCurChallengeScRsp = cur_challenge.GetCurChallengeScRsp;

pub const player_board = @import("player_board.zig");
pub const GetPlayerBoardDataScRsp = player_board.GetPlayerBoardDataScRsp;

pub const grid_fight_battle = @import("grid_fight_battle.zig");
pub const cur_battle = @import("cur_battle.zig");
pub const GetCurBattleInfoScRsp = cur_battle.GetCurBattleInfoScRsp;

pub const gacha_draw = @import("gacha.zig");
pub const DoGachaCsReq = gacha_draw.DoGachaCsReq;
pub const DoGachaScRsp = gacha_draw.DoGachaScRsp;

pub const era_flipper = @import("era_flipper.zig");
pub const ChangeEraFlipperDataCsReq = era_flipper.ChangeEraFlipperDataCsReq;
pub const ChangeEraFlipperDataScRsp = era_flipper.ChangeEraFlipperDataScRsp;

pub const personalize = @import("personalize.zig");
pub const SelectPhoneThemeCsReq = personalize.SelectPhoneThemeCsReq;
pub const SelectPhoneThemeScRsp = personalize.SelectPhoneThemeScRsp;
pub const SelectChatBubbleCsReq = personalize.SelectChatBubbleCsReq;
pub const SelectChatBubbleScRsp = personalize.SelectChatBubbleScRsp;

pub const player_settings = @import("player_settings.zig");
pub const SetGameplayBirthdayCsReq = player_settings.SetGameplayBirthdayCsReq;
pub const SetGameplayBirthdayScRsp = player_settings.SetGameplayBirthdayScRsp;
pub const SetHeadIconCsReq = player_settings.SetHeadIconCsReq;
pub const SetHeadIconScRsp = player_settings.SetHeadIconScRsp;

pub const echo_consumer = @import("echo_consumer.zig");
pub const SyncClientResVersionCsReq = echo_consumer.SyncClientResVersionCsReq;
pub const SyncClientResVersionScRsp = echo_consumer.SyncClientResVersionScRsp;
pub const GetChallengeGroupStatisticsCsReq = echo_consumer.GetChallengeGroupStatisticsCsReq;
pub const GetChallengeGroupStatisticsScRsp = echo_consumer.GetChallengeGroupStatisticsScRsp;
pub const TriggerAiPamSpeakCsReq = echo_consumer.TriggerAiPamSpeakCsReq;
pub const TriggerAiPamSpeakScRsp = echo_consumer.TriggerAiPamSpeakScRsp;
pub const GetBigDataRecommendCsReq = echo_consumer.GetBigDataRecommendCsReq;
pub const GetBigDataRecommendScRsp = echo_consumer.GetBigDataRecommendScRsp;

pub const player_detail = @import("player_detail.zig");
pub const GetPlayerDetailInfoCsReq = player_detail.GetPlayerDetailInfoCsReq;
pub const GetPlayerDetailInfoScRsp = player_detail.GetPlayerDetailInfoScRsp;

pub const private_chat = @import("private_chat.zig");
pub const GetPrivateChatHistoryCsReq = private_chat.GetPrivateChatHistoryCsReq;
pub const GetPrivateChatHistoryScRsp = private_chat.GetPrivateChatHistoryScRsp;

/// HTTP gateway layout for the 4.5.51 client.
pub const GateServer = @import("gateway.zig").GateServer;

pub const business_actions = @import("business_actions.zig");

pub const business_chat = @import("business_chat.zig");

pub const business_battle = @import("business_battle.zig");

pub const farm_element = @import("farm_element.zig");

pub const pet = @import("pet.zig");

pub const scene_cast_skill = @import("scene_cast_skill.zig");

pub const pve_battle_result = @import("pve_battle_result.zig");
