const std = @import("std");
const protocol = @import("protocol");
const Session = @import("Session.zig");
const Packet = @import("Packet.zig");
const RequestGuard = @import("RequestGuard.zig");
const avatar = @import("services/avatar.zig");
const avatar_equipment = @import("services/avatar_equipment.zig");
const chat = @import("services/chat.zig");
const gacha = @import("services/gacha.zig");
const item = @import("services/item.zig");
const battle = @import("services/battle.zig");
const login = @import("services/login.zig");
const login_init = @import("services/login_init.zig");
const lineup = @import("services/lineup.zig");
const mail = @import("services/mail.zig");
const misc = @import("services/misc.zig");
const mission = @import("services/mission.zig");
const pet = @import("services/pet.zig");
const profile = @import("services/profile.zig");
const assist = @import("services/assist.zig");
const scene = @import("services/scene.zig");
const events = @import("services/events.zig");
const grid_fight = @import("services/grid_fight.zig");
const challenge = @import("services/challenge.zig");

const Allocator = std.mem.Allocator;
const ArenaAllocator = std.heap.ArenaAllocator;
const CmdID = protocol.CmdID;

const log = std.log.scoped(.handlers);

const Action = *const fn (*Session, *const Packet, Allocator) anyerror!void;
pub const Handler = struct {
    command: CmdID,
    action: Action,
    persist_grid_fight: bool = false,
};
pub const HandlerList = [_]Handler{
    .{ .command = .CmdGridFightStartGamePlayCsReq, .action = grid_fight.onStart, .persist_grid_fight = true },
    .{ .command = .CmdGridFightEnterBattleStageCsReq, .action = grid_fight.onEnterBattleStage, .persist_grid_fight = true },
    .{ .command = .CmdGridFightBackToPrepareCsReq, .action = grid_fight.onBackToPrepare, .persist_grid_fight = true },
    .{ .command = .CmdGridFightResumeGamePlayCsReq, .action = grid_fight.onResume, .persist_grid_fight = true },
    .{ .command = .CmdGridFightQuitSettleCsReq, .action = grid_fight.onQuitSettle, .persist_grid_fight = true },
    .{ .command = .CmdGridFightQuitLeaveGamePlayCsReq, .action = grid_fight.onQuitLeaveGame, .persist_grid_fight = true },
    .{ .command = .CmdGridFightHandlePendingActionCsReq, .action = grid_fight.onHandlePendingAction, .persist_grid_fight = true },
    .{ .command = .CmdGridFightTrackTraitCsReq, .action = @import("services/grid_fight_tracking.zig").onTrackTrait, .persist_grid_fight = true },
    .{ .command = .CmdGridFightUpdateEquipTrackCsReq, .action = @import("services/grid_fight_tracking.zig").onUpdate, .persist_grid_fight = true },
    .{ .command = .CmdGridFightSetMonsterHpRatioCsReq, .action = grid_fight.onSetMonsterHpRatio, .persist_grid_fight = true },
    .{ .command = .CmdGridFightUpdateEliteBranchSelectCsReq, .action = grid_fight.onUpdateEliteBranchSelect, .persist_grid_fight = true },
    .{ .command = .CmdGridFightGetOrbCsReq, .action = grid_fight.onGetOrb, .persist_grid_fight = true },
    .{ .command = .CmdGridFightUseConsumableCsReq, .action = grid_fight.onUseConsumable, .persist_grid_fight = true },
    .{ .command = .CmdGridFightUseForgeCsReq, .action = grid_fight.onUseForge, .persist_grid_fight = true },
    .{ .command = .CmdGridFightEquipDressCsReq, .action = grid_fight.onEquipDress, .persist_grid_fight = true },
    .{ .command = .CmdGridFightEquipCraftCsReq, .action = grid_fight.onEquipCraft, .persist_grid_fight = true },
    .{ .command = .CmdGridFightTraitUpdateCsReq, .action = grid_fight.onTraitUpdate, .persist_grid_fight = true },
    .{ .command = .CmdGridFightUpdatePosCsReq, .action = grid_fight.onUpdatePos, .persist_grid_fight = true },
    .{ .command = .CmdGridFightBuyExpCsReq, .action = grid_fight.onBuyExp, .persist_grid_fight = true },
    .{ .command = .CmdJBOOPAPNFDC, .action = grid_fight.onBuyGoods, .persist_grid_fight = true },
    .{ .command = .CmdGridFightRefreshShopCsReq, .action = grid_fight.onRefreshShop, .persist_grid_fight = true },
    .{ .command = .CmdGridFightLockShopCsReq, .action = grid_fight.onLockShop, .persist_grid_fight = true },
    .{ .command = .CmdGridFightRecycleRoleCsReq, .action = grid_fight.onRecycleRole, .persist_grid_fight = true },
    .{ .command = .CmdGridFightGetGameFormationsCsReq, .action = grid_fight.onGetFormations, .persist_grid_fight = true },
    .{ .command = .CmdUpdateGameFormation, .action = grid_fight.onSaveFormation, .persist_grid_fight = true },
    .{ .command = .CmdGridFightDeleteGameFormationCsReq, .action = grid_fight.onDeleteFormation, .persist_grid_fight = true },
    .{ .command = .CmdGridFightSetGameFormationCsReq, .action = grid_fight.onSetFormation, .persist_grid_fight = true },
    .{ .command = .CmdGetCurAssistCsReq, .action = assist.onGetCurAssist },
    .{ .command = .CmdGetAssistListCsReq, .action = assist.onGetAssistList },
    .{ .command = .CmdGetFriendAssistListCsReq, .action = assist.onGetFriendAssistList },
    .{ .command = .CmdSetAssistCsReq, .action = assist.onSetAssist },
    .{ .command = .CmdSetLineupNameCsReq, .action = lineup.onSetLineupName },
    .{ .command = .CmdGetMatchPlayDataCsReq, .action = login_init.onGetMatchPlayData },
    .{ .command = .CmdPlayerGetTokenCsReq, .action = login.onPlayerGetToken },
    .{ .command = .CmdPlayerLoginCsReq, .action = login.onPlayerLogin },
    .{ .command = .CmdPlayerHeartBeatCsReq, .action = misc.onPlayerHeartBeat },
    .{ .command = .CmdPlayerLoginFinishCsReq, .action = login.onPlayerLoginFinish },
    .{ .command = .CmdContentPackageGetDataCsReq, .action = login.onContentPackageGetData },
    .{ .command = .CmdSetClientPausedCsReq, .action = login.onSetClientPaused },
    .{ .command = .CmdGetArchiveDataCsReq, .action = login.onGetArchiveData },
    .{ .command = .CmdGetUpdatedArchiveDataCsReq, .action = login.onGetUpdatedArchiveData },
    //avatar
    .{ .command = .CmdGetAvatarDataCsReq, .action = avatar.onGetAvatarData },
    .{ .command = .CmdSetAvatarPathCsReq, .action = avatar.onSetAvatarPath },
    .{ .command = .CmdGetBasicInfoCsReq, .action = avatar.onGetBasicInfo },
    .{ .command = .CmdDressAvatarCsReq, .action = avatar_equipment.equipCone },
    .{ .command = .CmdTakeOffEquipmentCsReq, .action = avatar_equipment.takeOffCone },
    .{ .command = .CmdDressRelicAvatarCsReq, .action = avatar_equipment.equipRelics },
    .{ .command = .CmdTakeOffRelicCsReq, .action = avatar_equipment.takeOffRelics },
    .{ .command = .CmdTakeOffAvatarSkinCsReq, .action = avatar.onTakeOffAvatarSkin },
    .{ .command = .CmdDressAvatarSkinCsReq, .action = avatar.onDressAvatarSkin },
    .{ .command = .CmdGetBigDataAllRecommendCsReq, .action = avatar.onGetBigDataAll },
    .{ .command = .CmdGetBigDataRecommendCsReq, .action = avatar.onGetBigData },
    .{ .command = .CmdGetPreAvatarGrowthInfoCsReq, .action = avatar.onGetPreAvatarGrowthInfo },
    .{ .command = .CmdSetPlayerOutfitCsReq, .action = avatar.onSetPlayerOutfit },
    .{ .command = .CmdSetAvatarEnhancedIdCsReq, .action = avatar.onSetAvatarEnhancedId },
    //bag
    .{ .command = .CmdGetBagCsReq, .action = item.onGetBag },
    .{ .command = .CmdUseItemCsReq, .action = item.onUseItem },
    //lineup
    .{ .command = .CmdChangeLineupLeaderCsReq, .action = lineup.onChangeLineupLeader },
    .{ .command = .CmdReplaceLineupCsReq, .action = lineup.onReplaceLineup },
    .{ .command = .CmdGetAllLineupDataCsReq, .action = lineup.onGetAllLineupData },
    .{ .command = .CmdSwitchLineupIndexCsReq, .action = lineup.onSwitchLineupIndex },
    .{ .command = .CmdGetCurLineupDataCsReq, .action = lineup.onGetCurLineupData },
    //battle
    .{ .command = .CmdStartCocoonStageCsReq, .action = battle.onStartCocoonStage },
    .{ .command = .CmdPVEBattleResultCsReq, .action = battle.onPVEBattleResult, .persist_grid_fight = true },
    .{ .command = .CmdSceneCastSkillCsReq, .action = battle.onSceneCastSkill },
    .{ .command = .CmdSceneCastSkillCostMpCsReq, .action = battle.onSceneCastSkillCostMp },
    .{ .command = .CmdQuickStartCocoonStageCsReq, .action = battle.onQuickStartCocoonStage },
    .{ .command = .CmdQuickStartFarmElementCsReq, .action = battle.onQuickStartFarmElement },
    .{ .command = .CmdStartBattleCollegeCsReq, .action = battle.onStartBattleCollege },
    .{ .command = .CmdGetCurBattleInfoCsReq, .action = battle.onGetCurBattleInfo },
    .{ .command = .CmdSyncClientResVersionCsReq, .action = battle.onSyncClientResVersion },
    //gacha
    .{ .command = .CmdGetGachaInfoCsReq, .action = gacha.onGetGachaInfo },
    .{ .command = .CmdBuyGoodsCsReq, .action = gacha.onBuyGoods },
    .{ .command = .CmdExchangeHcoinCsReq, .action = gacha.onExchangeHcoin },
    .{ .command = .CmdDoGachaCsReq, .action = gacha.onDoGacha },
    //mail
    .{ .command = .CmdGetMailCsReq, .action = mail.onGetMail },
    .{ .command = .CmdTakeMailAttachmentCsReq, .action = mail.onTakeMailAttachment },
    //pet
    .{ .command = .CmdGetPetDataCsReq, .action = pet.onGetPetData },
    .{ .command = .CmdRecallPetCsReq, .action = pet.onRecallPet },
    .{ .command = .CmdSummonPetCsReq, .action = pet.onSummonPet },
    //profile
    .{ .command = .CmdGetPhoneDataCsReq, .action = profile.onGetPhoneData },
    .{ .command = .CmdSelectPhoneThemeCsReq, .action = profile.onSelectPhoneTheme },
    .{ .command = .CmdSelectChatBubbleCsReq, .action = profile.onSelectChatBubble },
    .{ .command = .CmdGetPlayerBoardDataCsReq, .action = profile.onGetPlayerBoardData },
    .{ .command = .CmdSetDisplayAvatarCsReq, .action = profile.onSetDisplayAvatar },
    .{ .command = .CmdSetAssistAvatarCsReq, .action = profile.onSetAssistAvatar },
    .{ .command = .CmdSetSignatureCsReq, .action = profile.onSetSignature },
    .{ .command = .CmdSetGameplayBirthdayCsReq, .action = profile.onSetGameplayBirthday },
    .{ .command = .CmdSetHeadIconCsReq, .action = profile.onSetHeadIcon },
    .{ .command = .CmdSelectPhoneCaseCsReq, .action = profile.onSelectPhoneCase },
    .{ .command = .CmdUpdatePlayerSettingCsReq, .action = profile.onUpdatePlayerSetting },
    .{ .command = .CmdGetPlayerDetailInfoCsReq, .action = profile.onGetPlayerDetailInfo },
    .{ .command = .CmdSetPersonalCardCsReq, .action = profile.onSetPersonalCard },
    //mission
    .{ .command = .CmdGetTutorialGuideCsReq, .action = mission.onGetTutorialGuideStatus },
    .{ .command = .CmdGetMissionStatusCsReq, .action = mission.onGetMissionStatus },
    .{ .command = .CmdGetMissionDataCsReq, .action = mission.onGetMissionData },
    .{ .command = .CmdUpdateTrackMainMissionIdCsReq, .action = mission.onUpdateTrackMainMission },
    .{ .command = .CmdGetTutorialCsReq, .action = mission.onGetTutorialStatus },
    .{ .command = .CmdUnlockTutorialGuideCsReq, .action = mission.onUnlockTutorialGuide },
    .{ .command = .CmdUnlockTutorialCsReq, .action = mission.onUnlockTutorial },
    .{ .command = .CmdFinishTalkMissionCsReq, .action = mission.onFinishTalkMission },
    .{ .command = .CmdGetQuestDataCsReq, .action = mission.onGetQuestData },
    //chat
    .{ .command = .CmdGetFriendListInfoCsReq, .action = chat.onGetFriendListInfo },
    .{ .command = .CmdGetPrivateChatHistoryCsReq, .action = chat.onPrivateChatHistory },
    .{ .command = .CmdGetChatEmojiListCsReq, .action = chat.onChatEmojiList },
    .{ .command = .CmdSendMsgCsReq, .action = chat.onSendMsg },
    .{ .command = .CmdTriggerAiPamSpeakCsReq, .action = chat.onTriggerAiPamSpeak },
    .{ .command = .CmdGetAiPamChatHistoryCsReq, .action = chat.onGetAiPamChatHistory },
    //scene
    .{ .command = .CmdGroupStateChangeCsReq, .action = scene.onGroupStateChange },
    .{ .command = .CmdGetCurSceneInfoCsReq, .action = scene.onGetCurSceneInfo },
    .{ .command = .CmdSceneEntityMoveCsReq, .action = scene.onSceneEntityMove },
    .{ .command = .CmdSceneUpdatePositionVersionNotify, .action = scene.onSceneUpdatePositionVersion },
    .{ .command = .CmdEnterSceneCsReq, .action = scene.onEnterScene },
    .{ .command = .CmdGetSceneMapInfoCsReq, .action = scene.onGetSceneMapInfo },
    .{ .command = .CmdGetUnlockTeleportCsReq, .action = scene.onGetUnlockTeleport },
    .{ .command = .CmdEnterSectionCsReq, .action = scene.onEnterSection },
    .{ .command = .CmdSceneEntityTeleportCsReq, .action = scene.onSceneEntityTeleport },
    .{ .command = .CmdGetFirstTalkNpcCsReq, .action = scene.onGetFirstTalkNpc },
    .{ .command = .CmdGetFirstTalkByPerformanceNpcCsReq, .action = scene.onGetFirstTalkByPerformanceNp },
    .{ .command = .CmdGetNpcTakenRewardCsReq, .action = scene.onGetNpcTakenReward },
    .{ .command = .CmdUpdateGroupPropertyCsReq, .action = scene.onUpdateGroupProperty },
    .{ .command = .CmdActivateFarmElementCsReq, .action = scene.onActivateFarmElement },
    .{ .command = .CmdDeactivateFarmElementCsReq, .action = scene.onDeactivateFarmElement },
    .{ .command = .CmdGetEnteredSceneCsReq, .action = scene.onGetEnteredScene },
    .{ .command = .CmdInteractPropCsReq, .action = scene.onInteractProp },
    .{ .command = .CmdChangeEraFlipperDataCsReq, .action = scene.onChangeEraFlipperData },
    .{ .command = .CmdSetTrainWorldIdCsReq, .action = scene.onSetTrainWorldId },
    //events
    .{ .command = .CmdGetActivityScheduleConfigCsReq, .action = events.onGetActivity },
    .{ .command = .CmdGetAllServerPrefsDataCsReq, .action = events.onGetAllServerPrefsData },
    .{ .command = .CmdUpdateServerPrefsDataCsReq, .action = events.onUpdateServerPrefsData },
    .{ .command = .CmdTextJoinBatchSaveCsReq, .action = events.onTextJoinBatchSave },
    .{ .command = .CmdGetShopListCsReq, .action = events.onGetShopList },
    .{ .command = .CmdPlayerLogoutCsReq, .action = login.onPlayerLogout },
    //challenge
    .{ .command = .CmdGetChallengeCsReq, .action = challenge.onGetChallenge },
    .{ .command = .CmdGetChallengeGroupStatisticsCsReq, .action = challenge.onGetChallengeGroupStatistics },
    .{ .command = .CmdStartChallengeCsReq, .action = challenge.onStartChallenge },
    .{ .command = .CmdLeaveChallengeCsReq, .action = challenge.onLeaveChallenge },
    .{ .command = .CmdLeaveChallengePeakCsReq, .action = challenge.onLeaveChallengePeak },
    .{ .command = .CmdLeaveChallengeTierceCsReq, .action = challenge.onLeaveChallengeTierce },
    .{ .command = .CmdGetCurChallengeCsReq, .action = challenge.onGetCurChallengeScRsp },
    .{ .command = .CmdGetChallengeTierceControllerCsReq, .action = challenge.onGetChallengeTierceController },
    .{ .command = .CmdGetCurChallengePeakCsReq, .action = challenge.onGetCurChallengePeak },
    .{ .command = .CmdTakeChallengeRewardCsReq, .action = challenge.onTakeChallengeReward },
    .{ .command = .CmdStartChallengePeakCsReq, .action = challenge.onStartChallengePeak },
    .{ .command = .CmdReStartChallengePeakCsReq, .action = challenge.onReStartChallengePeak },
    .{ .command = .CmdSetChallengePeakMobLineupAvatarCsReq, .action = challenge.onSetChallengePeakMobLineupAvatar },
    .{ .command = .CmdSetChallengePeakBossHardModeCsReq, .action = challenge.onSetChallengePeakBossHardMode },
    .{ .command = .CmdGetFriendBattleRecordDetailCsReq, .action = challenge.onGetFriendBattleRecordDetail },
    .{ .command = .CmdStartChallengeTierceCsReq, .action = challenge.onStartChallengeTierce },
    .{ .command = .CmdSetChallengeTierceLineupCsReq, .action = challenge.onSetChallengeTierceLineup },
};

const DummyCmdList = [_]struct { CmdID, CmdID }{
    .{ CmdID.CmdGetActiveActivityDataCsReq, CmdID.CmdGetActiveActivityDataScRsp },
    .{ CmdID.CmdGetLocalLegendDataCsReq, CmdID.CmdGetLocalLegendDataScRsp },
    .{ CmdID.CmdGetHipplenDataCsReq, CmdID.CmdGetHipplenDataScRsp },
    .{ CmdID.CmdGetDiceCombatSystemDataCsReq, CmdID.CmdGetDiceCombatSystemDataScRsp },
    .{ CmdID.CmdGetFiveDimMiniGameDataCsReq, CmdID.CmdGetFiveDimMiniGameDataScRsp },
    .{ CmdID.CmdGetFiveDimFluteDataCsReq, CmdID.CmdGetFiveDimFluteDataScRsp },
    .{ CmdID.CmdGetFiveDimGameDataCsReq, CmdID.CmdGetFiveDimGameDataScRsp },
    .{ CmdID.CmdGetFiveDimMoneyDataCsReq, CmdID.CmdGetFiveDimMoneyDataScRsp },
    // Absent badge data is accepted; the native callback skips synchronization.
    .{ CmdID.CmdGetBadgeInfoCsReq, CmdID.CmdGetBadgeInfoScRsp },
    .{ CmdID.CmdGetBagCsReq, CmdID.CmdGetBagScRsp },
    .{ CmdID.CmdGetMarkItemListCsReq, CmdID.CmdGetMarkItemListScRsp },
    .{ CmdID.CmdGetPlayerBoardDataCsReq, CmdID.CmdGetPlayerBoardDataScRsp },

    //.{ CmdID.CmdGetRogueCommonDialogueDataCsReq, CmdID.CmdGetRogueCommonDialogueDataScRsp },
    .{ CmdID.CmdGetRogueInfoCsReq, CmdID.CmdGetRogueInfoScRsp },
    //.{ CmdID.CmdGetRogueHandbookDataCsReq, CmdID.CmdGetRogueHandbookDataScRsp },
    .{ CmdID.CmdGetRogueEndlessActivityDataCsReq, CmdID.CmdGetRogueEndlessActivityDataScRsp },
    .{ CmdID.CmdChessRogueQueryCsReq, CmdID.CmdChessRogueQueryScRsp },
    .{ CmdID.CmdRogueTournQueryCsReq, CmdID.CmdRogueTournQueryScRsp },
    .{ CmdID.CmdDailyFirstMeetPamCsReq, CmdID.CmdDailyFirstMeetPamScRsp },
    .{ CmdID.CmdGetBattleCollegeDataCsReq, CmdID.CmdGetBattleCollegeDataScRsp },
    .{ CmdID.CmdGetNpcStatusCsReq, CmdID.CmdGetNpcStatusScRsp },
    .{ CmdID.CmdGetMissionMessageCsReq, CmdID.CmdGetMissionMessageScRsp },
    .{ CmdID.CmdGetSecretKeyInfoCsReq, CmdID.CmdGetSecretKeyInfoScRsp },
    .{ CmdID.CmdGetHeartDialInfoCsReq, CmdID.CmdGetHeartDialInfoScRsp },
    .{ CmdID.CmdGetVideoVersionKeyCsReq, CmdID.CmdGetVideoVersionKeyScRsp },
    .{ CmdID.CmdHeliobusActivityDataCsReq, CmdID.CmdHeliobusActivityDataScRsp },
    .{ CmdID.CmdGetAetherDivideInfoCsReq, CmdID.CmdGetAetherDivideInfoScRsp },
    .{ CmdID.CmdGetMapRotationDataCsReq, CmdID.CmdGetMapRotationDataScRsp },
    .{ CmdID.CmdPlayerReturnInfoQueryCsReq, CmdID.CmdPlayerReturnInfoQueryScRsp },
    .{ CmdID.CmdGetLevelRewardTakenListCsReq, CmdID.CmdGetLevelRewardTakenListScRsp },
    .{ CmdID.CmdGetMainMissionCustomValueCsReq, CmdID.CmdGetMainMissionCustomValueScRsp },
    .{ CmdID.CmdGetMaterialSubmitActivityDataCsReq, CmdID.CmdGetMaterialSubmitActivityDataScRsp },
    .{ CmdID.CmdRogueTournGetCurRogueCocoonInfoCsReq, CmdID.CmdRogueTournGetCurRogueCocoonInfoScRsp },
    .{ CmdID.CmdRogueMagicQueryCsReq, CmdID.CmdRogueMagicQueryScRsp },
    .{ CmdID.CmdMusicRhythmDataCsReq, CmdID.CmdMusicRhythmDataScRsp },
    //friendlist
    .{ CmdID.CmdGetFriendApplyListInfoCsReq, CmdID.CmdGetFriendApplyListInfoScRsp },
    .{ CmdID.CmdGetChatFriendHistoryCsReq, CmdID.CmdGetChatFriendHistoryScRsp },
    .{ CmdID.CmdGetFriendLoginInfoCsReq, CmdID.CmdGetFriendLoginInfoScRsp },
    .{ CmdID.CmdGetFriendDevelopmentInfoCsReq, CmdID.CmdGetFriendDevelopmentInfoScRsp },
    .{ CmdID.CmdGetFriendRecommendListInfoCsReq, CmdID.CmdGetFriendRecommendListInfoScRsp },
    .{ CmdID.CmdGetMonopolyFriendRankingListCsReq, CmdID.CmdGetMonopolyFriendRankingListScRsp },
    //add
    .{ CmdID.CmdSwitchHandDataCsReq, CmdID.CmdSwitchHandDataScRsp },
    .{ CmdID.CmdRogueArcadeGetInfoCsReq, CmdID.CmdRogueArcadeGetInfoScRsp },
    //.{ CmdID.CmdGetMissionMessageInfoCsReq, CmdID.CmdGetMissionMessageInfoScRsp },//
    .{ CmdID.CmdQueryProductInfoCsReq, CmdID.CmdQueryProductInfoScRsp },
    .{ CmdID.CmdGetPamSkinDataCsReq, CmdID.CmdGetPamSkinDataScRsp },
    //.{ CmdID.CmdGetRogueScoreRewardInfoCsReq, CmdID.CmdGetRogueScoreRewardInfoScRsp },
    .{ CmdID.CmdGetQuestRecordCsReq, CmdID.CmdGetQuestRecordScRsp },
    .{ CmdID.CmdGetDailyActiveInfoCsReq, CmdID.CmdGetDailyActiveInfoScRsp },
    .{ CmdID.CmdGetChessRogueNousStoryInfoCsReq, CmdID.CmdGetChessRogueNousStoryInfoScRsp },
    //.{ CmdID.CmdCommonRogueQueryCsReq, CmdID.CmdCommonRogueQueryScRsp },
    .{ CmdID.CmdGetFightActivityDataCsReq, CmdID.CmdGetFightActivityDataScRsp },
    .{ CmdID.CmdGetStarFightDataCsReq, CmdID.CmdGetStarFightDataScRsp },
    .{ CmdID.CmdGetMultipleDropInfoCsReq, CmdID.CmdGetMultipleDropInfoScRsp },
    .{ CmdID.CmdGetPlayerReturnMultiDropInfoCsReq, CmdID.CmdGetPlayerReturnMultiDropInfoScRsp },
    .{ CmdID.CmdGetShareDataCsReq, CmdID.CmdGetShareDataScRsp },
    .{ CmdID.CmdGetTreasureDungeonActivityDataCsReq, CmdID.CmdGetTreasureDungeonActivityDataScRsp },
    .{ CmdID.CmdGetAetherDivideChallengeInfoCsReq, CmdID.CmdGetAetherDivideChallengeInfoScRsp },
    //.{ CmdID.CmdGetStrongChallengeActivityDataCsReq, CmdID.CmdGetStrongChallengeActivityDataScRsp },//
    .{ CmdID.CmdGetOfferingInfoCsReq, CmdID.CmdGetOfferingInfoScRsp },
    .{ CmdID.CmdClockParkGetInfoCsReq, CmdID.CmdClockParkGetInfoScRsp },
    //.{ CmdID.CmdGetGunPlayDataCsReq, CmdID.CmdGetGunPlayDataScRsp },//
    .{ CmdID.CmdGetTrackPhotoActivityDataCsReq, CmdID.CmdGetTrackPhotoActivityDataScRsp },
    .{ CmdID.CmdGetSwordTrainingDataCsReq, CmdID.CmdGetSwordTrainingDataScRsp },
    .{ CmdID.CmdGetFightFestDataCsReq, CmdID.CmdGetFightFestDataScRsp },
    .{ CmdID.CmdDifficultyAdjustmentGetDataCsReq, CmdID.CmdDifficultyAdjustmentGetDataScRsp },
    .{ CmdID.CmdSpaceZooDataCsReq, CmdID.CmdSpaceZooDataScRsp },
    .{ CmdID.CmdGetExpeditionDataCsReq, CmdID.CmdGetExpeditionDataScRsp },
    .{ CmdID.CmdTravelBrochureGetDataCsReq, CmdID.CmdTravelBrochureGetDataScRsp },
    .{ CmdID.CmdRaidCollectionDataCsReq, CmdID.CmdRaidCollectionDataScRsp },
    .{ CmdID.CmdGetRaidInfoCsReq, CmdID.CmdGetRaidInfoScRsp },
    .{ CmdID.CmdGetLoginActivityCsReq, CmdID.CmdGetLoginActivityScRsp },
    .{ CmdID.CmdGetTrialActivityDataCsReq, CmdID.CmdGetTrialActivityDataScRsp },
    .{ CmdID.CmdGetJukeboxDataCsReq, CmdID.CmdGetJukeboxDataScRsp },
    .{ CmdID.CmdGetMuseumInfoCsReq, CmdID.CmdGetMuseumInfoScRsp },
    .{ CmdID.CmdGetTelevisionActivityDataCsReq, CmdID.CmdGetTelevisionActivityDataScRsp },
    .{ CmdID.CmdGetTrainVisitorRegisterCsReq, CmdID.CmdGetTrainVisitorRegisterScRsp },
    .{ CmdID.CmdGetBoxingClubInfoCsReq, CmdID.CmdGetBoxingClubInfoScRsp },
    .{ CmdID.CmdTextJoinQueryCsReq, CmdID.CmdTextJoinQueryScRsp },
    .{ CmdID.CmdGetLoginChatInfoCsReq, CmdID.CmdGetLoginChatInfoScRsp },
    .{ CmdID.CmdGetFeverTimeActivityDataCsReq, CmdID.CmdGetFeverTimeActivityDataScRsp },
    .{ CmdID.CmdGetSummonActivityDataCsReq, CmdID.CmdGetSummonActivityDataScRsp },
    .{ CmdID.CmdTarotBookGetDataCsReq, CmdID.CmdTarotBookGetDataScRsp },
    .{ CmdID.CmdGetMarkChestCsReq, CmdID.CmdGetMarkChestScRsp },
    //.{ CmdID.CmdMatchThreeGetDataCsReq, CmdID.CmdMatchThreeGetDataScRsp },//
    //.{ CmdID.CmdUpdateTrackMainMissionCsReq, CmdID.CmdUpdateTrackMainMissionScRsp },
    .{ CmdID.CmdGetNpcMessageGroupCsReq, CmdID.CmdGetNpcMessageGroupScRsp },
    .{ CmdID.CmdGetAllSaveRaidCsReq, CmdID.CmdGetAllSaveRaidScRsp },
    .{ CmdID.CmdGetAssistHistoryCsReq, CmdID.CmdGetAssistHistoryScRsp },
    //.{ CmdID.CmdGetEraFlipperDataCsReq, CmdID.CmdGetEraFlipperDataScRsp },//
    .{ CmdID.CmdGetRechargeGiftInfoCsReq, CmdID.CmdGetRechargeGiftInfoScRsp },
    .{ CmdID.CmdGetRechargeBenefitInfoCsReq, CmdID.CmdGetRechargeBenefitInfoScRsp },
    .{ CmdID.CmdRelicSmartWearGetPlanCsReq, CmdID.CmdRelicSmartWearGetPlanScRsp },
    .{ CmdID.CmdRelicSmartWearGetPinRelicCsReq, CmdID.CmdRelicSmartWearGetPinRelicScRsp },
    .{ CmdID.CmdSetGrowthTargetAvatarCsReq, CmdID.CmdSetGrowthTargetAvatarScRsp },
    .{ CmdID.CmdFateQueryCsReq, CmdID.CmdFateQueryScRsp },
    .{ CmdID.CmdGetPlanetFesDataCsReq, CmdID.CmdGetPlanetFesDataScRsp },
    .{ CmdID.CmdParkourGetDataCsReq, CmdID.CmdParkourGetDataScRsp },
    //.{ CmdID.CmdMatchThreeV2GetDataCsReq, CmdID.CmdMatchThreeV2GetDataScRsp },//
    .{ CmdID.CmdGetMonopolyInfoCsReq, CmdID.CmdGetMonopolyInfoScRsp },
    .{ CmdID.CmdMonopolyGetRegionProgressCsReq, CmdID.CmdMonopolyGetRegionProgressScRsp },
    .{ CmdID.CmdGetMbtiReportCsReq, CmdID.CmdGetMbtiReportScRsp },
    .{ CmdID.CmdGetDrinkMakerDataCsReq, CmdID.CmdGetDrinkMakerDataScRsp },
    .{ CmdID.CmdGetDataCsReq, CmdID.CmdGetDataScRsp },
    .{ CmdID.CmdMarbleGetDataCsReq, CmdID.CmdMarbleGetDataScRsp },
    .{ CmdID.CmdGetPreAvatarActivityListCsReq, CmdID.CmdGetPreAvatarActivityListScRsp },
    .{ CmdID.CmdGetUnreleasedBlockInfoCsReq, CmdID.CmdGetUnreleasedBlockInfoScRsp }, //
};

const SuppressLogList = [_]CmdID{
    CmdID.CmdSceneEntityMoveCsReq,
    CmdID.CmdSceneUpdatePositionVersionNotify,
    CmdID.CmdPlayerHeartBeatCsReq,
};

pub fn handle(session: *Session, packet: *const Packet) !void {
    var arena = ArenaAllocator.init(session.allocator);
    defer arena.deinit();

    const cmd_id = RequestGuard.resolve(packet.cmd_id) catch |err| {
        log.warn("unadapted wire request {d} from {}; skipped (disconnect middleware paused)", .{ packet.cmd_id, session.address });
        return err;
    };

    const is_login = switch (cmd_id) {
        .CmdPlayerGetTokenCsReq, .CmdPlayerLoginCsReq, .CmdPlayerLoginFinishCsReq => true,
        else => false,
    };
    if (is_login) log.info("login request {d} ({s}) received", .{ packet.cmd_id, @tagName(cmd_id) });
    if (try login_init.handle(session, cmd_id)) return;

    inline for (HandlerList) |handler| {
        if (handler.command == cmd_id) {
            try handler.action(session, packet, arena.allocator());
            if (is_login) log.info("login request {d} ({s}): handler completed", .{ packet.cmd_id, @tagName(cmd_id) });
            if (!std.mem.containsAtLeast(CmdID, &SuppressLogList, 1, &[_]CmdID{cmd_id})) {
                log.debug("packet {} was handled", .{cmd_id});
            }
            if (handler.persist_grid_fight) try session.saveGridFight();
            return;
        }
    }

    inline for (DummyCmdList) |pair| {
        if (pair[0] == cmd_id) {
            try session.send_empty(pair[1]);
            return;
        }
    }

    log.warn("confirmed request {} has no active handler; skipped for {} (disconnect middleware paused)", .{ cmd_id, session.address });
    return error.UnadaptedRequest;
}
