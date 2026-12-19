const CmdID = @import("../root.zig").CmdID;

pub const Mapping = struct { semantic: CmdID, wire: u16, request: bool };
/// Explicit target-version roles, including documented local aliases; payloads are checked separately.
pub const mappings = [_]Mapping{
    // HLFJAELPOPL/PAMNDCBKJEI; reference names and serializer RVAs match this client.
    .{ .semantic = .CmdBlindBoxGetDataCsReq, .wire = 10038, .request = true },
    .{ .semantic = .CmdBlindBoxGetDataScRsp, .wire = 10059, .request = false },
    // AHJJOIHCOML/HLGIPNCDMKM; named PetMarble callback DA29160.
    .{ .semantic = .CmdPetMarbleGetDataCsReq, .wire = 10190, .request = true },
    .{ .semantic = .CmdPetMarbleGetDataScRsp, .wire = 10196, .request = false },
    // DFKLOFHDFDG.NKMGJGKOIID/E7A80E0 sends10022, returns IPromise<FIJJHJADLLM>.
    .{ .semantic = .CmdLocalQuery10022CsReq, .wire = 10022, .request = true },
    .{ .semantic = .CmdLocalQuery10022ScRsp, .wire = 10023, .request = false },
    .{ .semantic = .CmdGridFightTrackTraitCsReq, .wire = 8488, .request = true },
    .{ .semantic = .CmdGridFightTrackTraitScRsp, .wire = 8776, .request = false },
    // FDBMEIIMMJD; named GridFightModule callback D0FA140 casts KLLHNFLCDGF.
    .{ .semantic = .CmdGridFightUpdateEquipTrackCsReq, .wire = 8666, .request = true },
    .{ .semantic = .CmdGridFightUpdateEquipTrackScRsp, .wire = 8705, .request = false },
    // NativeD8E34F0 / AGOBLKJFJDL; EMFJDODNGIF is its adjacent retcode reply.
    // Response pairing is inferred from the same-version req/rsp declaration pair.
    .{ .semantic = .CmdGridFightSetMonsterHpRatioCsReq, .wire = 8606, .request = true },
    .{ .semantic = .CmdGridFightSetMonsterHpRatioScRsp, .wire = 8445, .request = false },
    // D8E3410 -> PHIFCNHKOAI; D0F9CF0 and typed registration -> IEKGANLHMHM.
    .{ .semantic = .CmdGridFightTraitUpdateCsReq, .wire = 8762, .request = true },
    .{ .semantic = .CmdGridFightTraitUpdateScRsp, .wire = 8485, .request = false },
    // NDAM8486; GridFightModule registration bindsAIDD8679 to the named reply.
    .{ .semantic = .CmdGridFightUpdateEliteBranchSelectCsReq, .wire = 8486, .request = true },
    .{ .semantic = .CmdGridFightUpdateEliteBranchSelectScRsp, .wire = 8679, .request = false },
    // Same-version NPGNDMDNPEM / download child6, registered in the Lua-data module.
    .{ .semantic = .CmdClientDownloadDataScNotify, .wire = 70, .request = false },
    // RequestGroupStateChange task -> native sender1466 and matched typed callback1486.
    .{ .semantic = .CmdGroupStateChangeCsReq, .wire = 1466, .request = true },
    .{ .semantic = .CmdGroupStateChangeScRsp, .wire = 1486, .request = false },
    // Verified Tierce SetLineup8978 / typed response8999.
    .{ .semantic = .CmdSetChallengeTierceLineupCsReq, .wire = 8978, .request = true },
    .{ .semantic = .CmdSetChallengeTierceLineupScRsp, .wire = 8999, .request = false },
    // Tierce proxy Start8983 / typed callback and explicit waiter8973.
    .{ .semantic = .CmdStartChallengeTierceCsReq, .wire = 8983, .request = true },
    .{ .semantic = .CmdStartChallengeTierceScRsp, .wire = 8973, .request = false },
    // Tierce proxy8998 / closed response8997 and bound Leave callback.
    .{ .semantic = .CmdLeaveChallengeTierceCsReq, .wire = 8998, .request = true },
    .{ .semantic = .CmdLeaveChallengeTierceScRsp, .wire = 8997, .request = false },
    // AdventureModule verified root EJJNPDFPIAP/1433; grouped entity delta notification.
    .{ .semantic = .CmdSceneGroupRefreshScNotify, .wire = 1433, .request = false },
    // Verified named PVE sender134 and four current response roots125.
    .{ .semantic = .CmdPVEBattleResultCsReq, .wire = 134, .request = true },
    .{ .semantic = .CmdPVEBattleResultScRsp, .wire = 125, .request = false },
    // Verified NetworkManager1460 and named AdventureModule response1416.
    .{ .semantic = .CmdSceneCastSkillCsReq, .wire = 1460, .request = true },
    .{ .semantic = .CmdSceneCastSkillScRsp, .wire = 1416, .request = false },
    // Native prop senders and typed task entity-match response consumer.
    .{ .semantic = .CmdInteractPropCsReq, .wire = 1405, .request = true },
    .{ .semantic = .CmdInteractPropScRsp, .wire = 1475, .request = false },
    // Named SetTeamMember/native sender704 and named ReplaceLineup response719.
    .{ .semantic = .CmdReplaceLineupCsReq, .wire = 704, .request = true },
    .{ .semantic = .CmdReplaceLineupScRsp, .wire = 719, .request = false },
    // Same-version setting sender and named PlayerModule response.
    .{ .semantic = .CmdUpdatePlayerSettingCsReq, .wire = 45, .request = true },
    .{ .semantic = .CmdUpdatePlayerSettingScRsp, .wire = 18, .request = false },
    // Same-version TalkModule NPC reward query and named response consumer.
    .{ .semantic = .CmdGetNpcTakenRewardCsReq, .wire = 2134, .request = true },
    .{ .semantic = .CmdGetNpcTakenRewardScRsp, .wire = 2125, .request = false },
    // SwitchEnhanced sender and typed generic response.
    .{ .semantic = .CmdSetAvatarEnhancedIdCsReq, .wire = 384, .request = true },
    .{ .semantic = .CmdSetAvatarEnhancedIdScRsp, .wire = 340, .request = false },
    // AvatarExtensions typed skin proxy request/response pairs.
    // Native AvatarHelper/HLKOBNFAMOI ordinary equipment sends and closed TRsp.
    .{ .semantic = .CmdDressAvatarCsReq, .wire = 383, .request = true },
    .{ .semantic = .CmdDressAvatarScRsp, .wire = 315, .request = false },
    .{ .semantic = .CmdTakeOffEquipmentCsReq, .wire = 342, .request = true },
    .{ .semantic = .CmdTakeOffEquipmentScRsp, .wire = 339, .request = false },
    .{ .semantic = .CmdDressRelicAvatarCsReq, .wire = 364, .request = true },
    .{ .semantic = .CmdDressRelicAvatarScRsp, .wire = 321, .request = false },
    .{ .semantic = .CmdTakeOffRelicCsReq, .wire = 312, .request = true },
    .{ .semantic = .CmdTakeOffRelicScRsp, .wire = 311, .request = false },
    .{ .semantic = .CmdDressAvatarSkinCsReq, .wire = 378, .request = true },
    .{ .semantic = .CmdDressAvatarSkinScRsp, .wire = 304, .request = false },
    .{ .semantic = .CmdTakeOffAvatarSkinCsReq, .wire = 319, .request = true },
    .{ .semantic = .CmdTakeOffAvatarSkinScRsp, .wire = 385, .request = false },
    // Named TakeCumulativeReward sender and registered ChallengeModule reward response.
    .{ .semantic = .CmdTakeChallengeRewardCsReq, .wire = 1768, .request = true },
    .{ .semantic = .CmdTakeChallengeRewardScRsp, .wire = 1764, .request = false },
    // FriendModule request and registered Peak-record detail response.
    .{ .semantic = .CmdGetFriendBattleRecordDetailCsReq, .wire = 2953, .request = true },
    .{ .semantic = .CmdGetFriendBattleRecordDetailScRsp, .wire = 2944, .request = false },
    // Named Challenge sender1705 / incoming object and registration1775.
    .{ .semantic = .CmdStartChallengeCsReq, .wire = 1705, .request = true },
    .{ .semantic = .CmdStartChallengeScRsp, .wire = 1775, .request = false },
    // StartChallengePeak named sender/waiter and Scene module move receiver.
    .{ .semantic = .CmdStartChallengePeakCsReq, .wire = 8920, .request = true },
    .{ .semantic = .CmdStartChallengePeakScRsp, .wire = 8931, .request = false },
    .{ .semantic = .CmdSceneEntityMoveScNotify, .wire = 1442, .request = false },
    // Named MonsterLineups proxy, exact waiter and populated group notify.
    .{ .semantic = .CmdSetChallengePeakMobLineupAvatarCsReq, .wire = 8918, .request = true },
    .{ .semantic = .CmdSetChallengePeakMobLineupAvatarScRsp, .wire = 8938, .request = false },
    .{ .semantic = .CmdChallengePeakGroupDataUpdateScNotify, .wire = 8911, .request = false },
    // FarmModule.ReEnterFarmWithStatInfo -> ordinary StartCocoon sender and response.
    .{ .semantic = .CmdStartCocoonStageCsReq, .wire = 1432, .request = true },
    // FarmModule.SendStartQuickCocoonStageReq -> current typed response.
    .{ .semantic = .CmdQuickStartCocoonStageCsReq, .wire = 1360, .request = true },
    .{ .semantic = .CmdQuickStartCocoonStageScRsp, .wire = 1316, .request = false },
    // ActiveFarmElement and StartQuickFarmElement: same-version named roots.
    .{ .semantic = .CmdActivateFarmElementCsReq, .wire = 1470, .request = true },
    .{ .semantic = .CmdActivateFarmElementScRsp, .wire = 1426, .request = false },
    .{ .semantic = .CmdQuickStartFarmElementCsReq, .wire = 1358, .request = true },
    .{ .semantic = .CmdQuickStartFarmElementScRsp, .wire = 1356, .request = false },
    // Existing ChallengePeak restart and hard-mode settings.
    .{ .semantic = .CmdReStartChallengePeakCsReq, .wire = 8947, .request = true },
    .{ .semantic = .CmdReStartChallengePeakScRsp, .wire = 8925, .request = false },
    .{ .semantic = .CmdSetChallengePeakBossHardModeCsReq, .wire = 8940, .request = true },
    .{ .semantic = .CmdSetChallengePeakBossHardModeScRsp, .wire = 8908, .request = false },
    // Existing ChallengePeak exit and BattleCollege business paths.
    .{ .semantic = .CmdLeaveChallengePeakCsReq, .wire = 8929, .request = true },
    .{ .semantic = .CmdLeaveChallengePeakScRsp, .wire = 8932, .request = false },
    .{ .semantic = .CmdStartBattleCollegeCsReq, .wire = 5775, .request = true },
    .{ .semantic = .CmdStartBattleCollegeScRsp, .wire = 5760, .request = false },
    .{ .semantic = .CmdGetBigDataAllRecommendCsReq, .wire = 2426, .request = true },
    .{ .semantic = .CmdGetBigDataAllRecommendScRsp, .wire = 2404, .request = false },
    // Existing chat commands and PhoneCase selection.
    .{ .semantic = .CmdSelectPhoneCaseCsReq, .wire = 5183, .request = true },
    .{ .semantic = .CmdSelectPhoneCaseScRsp, .wire = 5115, .request = false },
    .{ .semantic = .CmdSendMsgCsReq, .wire = 3934, .request = true },
    .{ .semantic = .CmdSendMsgScRsp, .wire = 3925, .request = false },
    .{ .semantic = .CmdRevcMsgScNotify, .wire = 3905, .request = false },
    .{ .semantic = .CmdGetAiPamChatHistoryCsReq, .wire = 9531, .request = true },
    .{ .semantic = .CmdGetAiPamChatHistoryScRsp, .wire = 9529, .request = false },
    // Existing business handlers, verified against same-version native roots.
    .{ .semantic = .CmdSetAssistAvatarCsReq, .wire = 2839, .request = true },
    .{ .semantic = .CmdSetAssistAvatarScRsp, .wire = 2861, .request = false },
    .{ .semantic = .CmdSetDisplayAvatarCsReq, .wire = 2860, .request = true },
    .{ .semantic = .CmdSetDisplayAvatarScRsp, .wire = 2816, .request = false },
    .{ .semantic = .CmdSetSignatureCsReq, .wire = 2815, .request = true },
    .{ .semantic = .CmdSetSignatureScRsp, .wire = 2842, .request = false },
    .{ .semantic = .CmdSetPersonalCardCsReq, .wire = 2808, .request = true },
    .{ .semantic = .CmdSetPersonalCardScRsp, .wire = 2868, .request = false },
    .{ .semantic = .CmdExchangeHcoinCsReq, .wire = 578, .request = true },
    .{ .semantic = .CmdExchangeHcoinScRsp, .wire = 504, .request = false },
    .{ .semantic = .CmdSceneCastSkillCostMpCsReq, .wire = 1408, .request = true },
    .{ .semantic = .CmdSceneCastSkillCostMpScRsp, .wire = 1468, .request = false },
    .{ .semantic = .CmdSetTrainWorldIdCsReq, .wire = 1489, .request = true },
    .{ .semantic = .CmdSetTrainWorldIdScRsp, .wire = 1401, .request = false },
    .{ .semantic = .CmdSetLineupNameCsReq, .wire = 712, .request = true },
    .{ .semantic = .CmdSetLineupNameScRsp, .wire = 711, .request = false },
    // Native/XLua request identities; tracking updates are accepted without a guessed response.
    .{ .semantic = .CmdUpdateTrackMainMissionIdCsReq, .wire = 1284, .request = true },
    .{ .semantic = .CmdSceneEntityTeleportCsReq, .wire = 1491, .request = true },
    .{ .semantic = .CmdSceneEntityTeleportScRsp, .wire = 1487, .request = false },
    .{ .semantic = .CmdGetUnlockTeleportCsReq, .wire = 1450, .request = true },
    .{ .semantic = .CmdGetUnlockTeleportScRsp, .wire = 1499, .request = false },
    // Position version is an incoming notification; pause and maze query reuse existing roles.
    .{ .semantic = .CmdSceneUpdatePositionVersionNotify, .wire = 1439, .request = true },
    .{ .semantic = .CmdSetClientPausedCsReq, .wire = 1441, .request = true },
    .{ .semantic = .CmdSetClientPausedScRsp, .wire = 1430, .request = false },
    // XLua names this GetMazeInfo; NavMap routes it through _SendGetSceneMapInfo.
    .{ .semantic = .CmdGetSceneMapInfoCsReq, .wire = 1495, .request = true },
    // Named XLua senders and same-version response types; reuse existing scene handlers.
    .{ .semantic = .CmdSceneEntityMoveCsReq, .wire = 1434, .request = true },
    .{ .semantic = .CmdSceneEntityMoveScRsp, .wire = 1425, .request = false },
    .{ .semantic = .CmdGetFirstTalkByPerformanceNpcCsReq, .wire = 2142, .request = true },
    .{ .semantic = .CmdGetFirstTalkByPerformanceNpcScRsp, .wire = 2139, .request = false },
    // DrinkMaker requires valid Day/Sequence config; its initialization handler sends populated fields.
    .{ .semantic = .CmdGetDrinkMakerDataCsReq, .wire = 6990, .request = true },
    .{ .semantic = .CmdGetDrinkMakerDataScRsp, .wire = 6996, .request = false },
    // Cheers callback creates INBGOEJNFLG/6983 and waits explicitly for OFANJNFJCGL/6999.
    .{ .semantic = .CmdDrinkMakerCheersGetDataCsReq, .wire = 6983, .request = true },
    .{ .semantic = .CmdDrinkMakerCheersGetDataScRsp, .wire = 6999, .request = false },
    // Seven logged requests: same-version XLua/native and typed-response evidence.
    .{ .semantic = .CmdMatchThreeGetDataDataCsReq, .wire = 7434, .request = true },
    .{ .semantic = .CmdMatchThreeGetDataDataScRsp, .wire = 7406, .request = false },
    .{ .semantic = .CmdGetAllSaveRaidCsReq, .wire = 2223, .request = true },
    .{ .semantic = .CmdGetAllSaveRaidScRsp, .wire = 2202, .request = false },
    .{ .semantic = .CmdUpdateServerPrefsDataCsReq, .wire = 6160, .request = true },
    .{ .semantic = .CmdUpdateServerPrefsDataScRsp, .wire = 6116, .request = false },
    .{ .semantic = .CmdTextJoinBatchSaveCsReq, .wire = 3860, .request = true },
    .{ .semantic = .CmdTextJoinBatchSaveScRsp, .wire = 3816, .request = false },
    .{ .semantic = .CmdBlindBoxTradeGetPetTradeInfoCsReq, .wire = 10088, .request = true },
    .{ .semantic = .CmdBlindBoxTradeGetPetTradeInfoScRsp, .wire = 10091, .request = false },
    .{ .semantic = .CmdGetShopListCsReq, .wire = 1534, .request = true },
    .{ .semantic = .CmdPlayerLogoutCsReq, .wire = 5, .request = true },
    // Empty invasion entries clear client farm IDs/types; local level maps remain unchanged.
    .{ .semantic = .CmdGetVoracityInvasionDataCsReq, .wire = 10270, .request = true },
    .{ .semantic = .CmdGetVoracityInvasionDataScRsp, .wire = 10276, .request = false },
    // Empty stage/skill lists and exp0; client refreshes initialized local TeamTowers config.
    .{ .semantic = .CmdTeamTowersGetDataCsReq, .wire = 9958, .request = true },
    .{ .semantic = .CmdTeamTowersGetDataScRsp, .wire = 9979, .request = false },
    // Local current-Peak query role; concrete response with peak0 returns before gameplay consumption.
    // Same-version GetData sender closes response8994; legacy enum8979 is a different role.
    .{ .semantic = .CmdGetChallengeTierceDataCsReq, .wire = 8979, .request = true },
    .{ .semantic = .CmdGetChallengeTierceDataScRsp, .wire = 8994, .request = false },
    .{ .semantic = .CmdLocalQuery9990CsReq, .wire = 9990, .request = true },
    .{ .semantic = .CmdLocalQuery9990ScRsp, .wire = 9996, .request = false },
    .{ .semantic = .CmdLimaoNewsGetDataCsReq, .wire = 9171, .request = true },
    .{ .semantic = .CmdLimaoNewsGetDataScRsp, .wire = 9173, .request = false },
    .{ .semantic = .CmdLimaoNewsReportEmployeeCheckRefreshCsReq, .wire = 9206, .request = true },
    .{ .semantic = .CmdLimaoNewsReportEmployeeCheckRefreshScRsp, .wire = 9202, .request = false },
    .{ .semantic = .CmdGetCurChallengePeakCsReq, .wire = 8934, .request = true },
    .{ .semantic = .CmdGetCurChallengePeakScRsp, .wire = 8914, .request = false },
    // Named MarkChest sender and concrete response; empty list clears the client's mark dictionary.
    .{ .semantic = .CmdGetMarkChestCsReq, .wire = 8190, .request = true },
    .{ .semantic = .CmdGetMarkChestScRsp, .wire = 8196, .request = false },
    // Named RelicBox module sender and concrete response; empty data resets current selection and IDs.
    .{ .semantic = .CmdGetRelicBoxDataCsReq, .wire = 8960, .request = true },
    .{ .semantic = .CmdGetRelicBoxDataScRsp, .wire = 8966, .request = false },
    // Named ChatFriendHistory sender and concrete response; local cached contact processing remains client-side.
    .{ .semantic = .CmdGetChatFriendHistoryCsReq, .wire = 3958, .request = true },
    .{ .semantic = .CmdGetChatFriendHistoryScRsp, .wire = 3956, .request = false },
    // Named TextJoin query sender and concrete tail registration; empty results retain client values.
    .{ .semantic = .CmdTextJoinQueryCsReq, .wire = 3805, .request = true },
    .{ .semantic = .CmdTextJoinQueryScRsp, .wire = 3875, .request = false },
    // BoxingClub query via actual NetworkManager sender; client still runs local level initialization/refresh.
    .{ .semantic = .CmdGetBoxingClubInfoCsReq, .wire = 4234, .request = true },
    .{ .semantic = .CmdGetBoxingClubInfoScRsp, .wire = 4225, .request = false },
    // Named TrainModule sender and concrete response; empty visitor lists require ordinary local refreshes.
    .{ .semantic = .CmdGetTrainVisitorRegisterCsReq, .wire = 3758, .request = true },
    .{ .semantic = .CmdGetTrainVisitorRegisterScRsp, .wire = 3756, .request = false },
    // Museum business field#4 defaults0: return before model updates or pending completion.
    .{ .semantic = .CmdGetMuseumInfoCsReq, .wire = 4334, .request = true },
    .{ .semantic = .CmdGetMuseumInfoScRsp, .wire = 4325, .request = false },
    // Local Jukebox request role; actual sender3134 and named concrete response3125.
    .{ .semantic = .CmdGetJukeboxDataCsReq, .wire = 3134, .request = true },
    .{ .semantic = .CmdGetJukeboxDataScRsp, .wire = 3125, .request = false },
    // Named TrialActivity pair; empty lists clear cached passes, taken rewards and played avatars.
    .{ .semantic = .CmdGetTrialActivityDataCsReq, .wire = 2613, .request = true },
    .{ .semantic = .CmdGetTrialActivityDataScRsp, .wire = 2623, .request = false },
    // Named GetLoginActivity pair; empty list#12 skips entries and still sends client Notify.
    .{ .semantic = .CmdGetLoginActivityCsReq, .wire = 2634, .request = true },
    .{ .semantic = .CmdGetLoginActivityScRsp, .wire = 2625, .request = false },
    // Named GetRaidInfo request; response2214 and its existing empty DummyHandler are reused.
    .{ .semantic = .CmdGetRaidInfoCsReq, .wire = 2248, .request = true },
    // Same-version named RaidCollection sender and concrete response; legacy enum values remain semantic.
    .{ .semantic = .CmdRaidCollectionDataCsReq, .wire = 6950, .request = true },
    .{ .semantic = .CmdRaidCollectionDataScRsp, .wire = 6956, .request = false },
    // Same-version named TravelBrochure sender and concrete response; legacy enum values remain semantic.
    .{ .semantic = .CmdTravelBrochureGetDataCsReq, .wire = 6434, .request = true },
    .{ .semantic = .CmdTravelBrochureGetDataScRsp, .wire = 6425, .request = false },
    // Original sender spells PreAvata; existing semantic roles use PreAvatar.
    .{ .semantic = .CmdGetPreAvatarActivityListCsReq, .wire = 379, .request = true },
    .{ .semantic = .CmdGetPreAvatarActivityListScRsp, .wire = 341, .request = false },
    // Same-version named Expedition sender and concrete response; default fields clear both sets.
    .{ .semantic = .CmdGetExpeditionDataCsReq, .wire = 2534, .request = true },
    .{ .semantic = .CmdGetExpeditionDataScRsp, .wire = 2506, .request = false },
    // Same-version named SpaceZoo sender and concrete response; legacy enum values remain semantic.
    .{ .semantic = .CmdSpaceZooDataCsReq, .wire = 6734, .request = true },
    .{ .semantic = .CmdSpaceZooDataScRsp, .wire = 6725, .request = false },
    // ActivityRebate Init binds sender10290 to response10296; empty list preserves model.
    .{ .semantic = .CmdActivityRebateGetDataCsReq, .wire = 10290, .request = true },
    .{ .semantic = .CmdActivityRebateGetDataScRsp, .wire = 10296, .request = false },
    // Closed typed Promise response, not a name/number-adjacency guess; empty list preserves model.
    .{ .semantic = .CmdLocalQuery9328CsReq, .wire = 9328, .request = true },
    .{ .semantic = .CmdLocalQuery9328ScRsp, .wire = 9349, .request = false },
    // OnlinePlayRoomModule refresh second request; no-room response selects cleanup.
    .{ .semantic = .CmdSocialPlayGetOnlineRoomDataCsReq, .wire = 9726, .request = true },
    .{ .semantic = .CmdSocialPlayGetOnlineRoomDataScRsp, .wire = 9707, .request = false },
    // SocialPlay cold initialization: Pet and train children remain present-empty.
    .{ .semantic = .CmdSocialPlayGetDataCsReq, .wire = 9641, .request = true },
    .{ .semantic = .CmdSocialPlayGetDataScRsp, .wire = 9638, .request = false },
    // ActivityActive GetData: empty protocol IDs remove existing local activity entries.
    .{ .semantic = .CmdGetActiveActivityDataCsReq, .wire = 9560, .request = true },
    .{ .semantic = .CmdGetActiveActivityDataScRsp, .wire = 9566, .request = false },
    // LocalLegend GetData: empty group entries preserve existing module data.
    .{ .semantic = .CmdGetLocalLegendDataCsReq, .wire = 6600, .request = true },
    .{ .semantic = .CmdGetLocalLegendDataScRsp, .wire = 6592, .request = false },
    // Hipplen GetData: cold initialization, optional collect/outfit/game children absent.
    .{ .semantic = .CmdGetHipplenDataCsReq, .wire = 9034, .request = true },
    .{ .semantic = .CmdGetHipplenDataScRsp, .wire = 9006, .request = false },
    // DiceCombatSystemData: empty avatar/dice maps, finished IDs preserved, V2 absent.
    .{ .semantic = .CmdGetDiceCombatSystemDataCsReq, .wire = 9294, .request = true },
    .{ .semantic = .CmdGetDiceCombatSystemDataScRsp, .wire = 9266, .request = false },
    // RechargeBenefitInfo: success with empty activity entries preserves ServerAgent data.
    .{ .semantic = .CmdGetRechargeBenefitInfoCsReq, .wire = 8364, .request = true },
    .{ .semantic = .CmdGetRechargeBenefitInfoScRsp, .wire = 8373, .request = false },
    // FiveDimMiniGameData: empty entries preserve the existing high-score dictionary.
    .{ .semantic = .CmdGetFiveDimMiniGameDataCsReq, .wire = 9090, .request = true },
    .{ .semantic = .CmdGetFiveDimMiniGameDataScRsp, .wire = 9058, .request = false },
    // FiveDimFluteData: empty lists clear valid teleport and finished flute ID sets.
    .{ .semantic = .CmdGetFiveDimFluteDataCsReq, .wire = 9073, .request = true },
    .{ .semantic = .CmdGetFiveDimFluteDataScRsp, .wire = 9052, .request = false },
    // FiveDimGameData: default MaxJumpEnergy0; callback ignores child/list fields.
    .{ .semantic = .CmdGetFiveDimGameDataCsReq, .wire = 2275, .request = true },
    .{ .semantic = .CmdGetFiveDimGameDataScRsp, .wire = 2267, .request = false },
    // FiveDimMoneyData: zero currency and weekly count; local config determines the limit flag.
    .{ .semantic = .CmdGetFiveDimMoneyDataCsReq, .wire = 2274, .request = true },
    .{ .semantic = .CmdGetFiveDimMoneyDataScRsp, .wire = 2252, .request = false },
    // Marble GetData: empty display/unlock lists and score0; existing DummyHandler reply.
    .{ .semantic = .CmdMarbleGetDataCsReq, .wire = 8280, .request = true },
    .{ .semantic = .CmdMarbleGetDataScRsp, .wire = 8286, .request = false },
    // ChenLing GetData: progress#14 and data#15 must both be present.
    .{ .semantic = .CmdChenLingGetDataCsReq, .wire = 9604, .request = true },
    .{ .semantic = .CmdChenLingGetDataScRsp, .wire = 9576, .request = false },
    // ChimeraDuel GetData: success requires player data#8 and nested rank#15.
    .{ .semantic = .CmdChimeraDuelGetDataCsReq, .wire = 9244, .request = true },
    .{ .semantic = .CmdChimeraDuelGetDataScRsp, .wire = 9216, .request = false },
    // ChimeraGetData: legacy GetData roles; arrangement child#12 must be present.
    .{ .semantic = .CmdGetDataCsReq, .wire = 8170, .request = true },
    .{ .semantic = .CmdGetDataScRsp, .wire = 8176, .request = false },
    // Named DifficultyAdjustment GetData sender and concrete response; default list clears collections.
    .{ .semantic = .CmdDifficultyAdjustmentGetDataCsReq, .wire = 4193, .request = true },
    .{ .semantic = .CmdDifficultyAdjustmentGetDataScRsp, .wire = 4173, .request = false },
    // SwitchMascot GetData query and concrete response; empty puzzle entries preserve state.
    .{ .semantic = .CmdGetSwitchMascotDataCsReq, .wire = 4140, .request = true },
    .{ .semantic = .CmdGetSwitchMascotDataScRsp, .wire = 4179, .request = false },
    // Named FightFestData query and concrete response; default lists preserve existing entries.
    .{ .semantic = .CmdGetFightFestDataCsReq, .wire = 7284, .request = true },
    .{ .semantic = .CmdGetFightFestDataScRsp, .wire = 7256, .request = false },
    // Named SwordTrainingData query and concrete response; initialized StoryInfo and no current game.
    .{ .semantic = .CmdGetSwordTrainingDataCsReq, .wire = 7456, .request = true },
    .{ .semantic = .CmdGetSwordTrainingDataScRsp, .wire = 7470, .request = false },
    // WolfBroShooting init binds this sender to the concrete response; empty scores preserve state.
    .{ .semantic = .CmdGetGunPlayDataCsReq, .wire = 4185, .request = true },
    .{ .semantic = .CmdGetGunPlayDataScRsp, .wire = 4107, .request = false },
    // MusicRhythm initialization query and concrete named response; standard empty-list contracts.
    .{ .semantic = .CmdMusicRhythmDataCsReq, .wire = 7578, .request = true },
    .{ .semantic = .CmdMusicRhythmDataScRsp, .wire = 7599, .request = false },
    // ClockPark initialization query and concrete named response; both default lists verified.
    .{ .semantic = .CmdClockParkGetInfoCsReq, .wire = 7234, .request = true },
    .{ .semantic = .CmdClockParkGetInfoScRsp, .wire = 7206, .request = false },
    // Named OfferingInfo query and registered response; empty server list preserves local rewards.
    .{ .semantic = .CmdGetOfferingInfoCsReq, .wire = 6930, .request = true },
    .{ .semantic = .CmdGetOfferingInfoScRsp, .wire = 6936, .request = false },
    // Named module sender and concrete activity response; absent data returns before updates.
    .{ .semantic = .CmdGetStrongChallengeActivityDataCsReq, .wire = 6634, .request = true },
    .{ .semantic = .CmdGetStrongChallengeActivityDataScRsp, .wire = 6625, .request = false },
    // Named AetherDivideChallengeInfo sender and concrete response; default lists verified.
    .{ .semantic = .CmdGetAetherDivideChallengeInfoCsReq, .wire = 4812, .request = true },
    .{ .semantic = .CmdGetAetherDivideChallengeInfoScRsp, .wire = 4805, .request = false },
    // Named AlleyInfo sender and concrete response; logistics/order/effects children required.
    .{ .semantic = .CmdGetAlleyInfoCsReq, .wire = 4734, .request = true },
    .{ .semantic = .CmdGetAlleyInfoScRsp, .wire = 4725, .request = false },
    // Named ActivityHot query, concrete registration and typed pending chain verified.
    .{ .semantic = .CmdGetActivityHotDataCsReq, .wire = 9112, .request = true },
    .{ .semantic = .CmdGetActivityHotDataScRsp, .wire = 9113, .request = false },
    // Named EvolveBuild query sender and concrete response registration; game-info#14 required.
    .{ .semantic = .CmdGetEvolveBuildQueryInfoCsReq, .wire = 7134, .request = true },
    .{ .semantic = .CmdGetEvolveBuildQueryInfoScRsp, .wire = 7106, .request = false },
    // Named PlayerReturnMultiDropInfo sender and concrete response registration verified.
    .{ .semantic = .CmdGetPlayerReturnMultiDropInfoCsReq, .wire = 4675, .request = true },
    .{ .semantic = .CmdGetPlayerReturnMultiDropInfoScRsp, .wire = 4660, .request = false },
    // Named MultipleDropInfo sender and concrete response registration verified.
    .{ .semantic = .CmdGetMultipleDropInfoCsReq, .wire = 4634, .request = true },
    .{ .semantic = .CmdGetMultipleDropInfoScRsp, .wire = 4625, .request = false },
    // Named FightActivityData sender and concrete response registration verified.
    .{ .semantic = .CmdGetFightActivityDataCsReq, .wire = 3634, .request = true },
    .{ .semantic = .CmdGetFightActivityDataScRsp, .wire = 3625, .request = false },
    // Named ChessRogueNousStoryInfo sender and concrete response registration verified.
    .{ .semantic = .CmdGetChessRogueNousStoryInfoCsReq, .wire = 5489, .request = true },
    .{ .semantic = .CmdGetChessRogueNousStoryInfoScRsp, .wire = 5523, .request = false },
    // FriendModule initialization sender; FriendLoginInfo request name/pairing inferred.
    .{ .semantic = .CmdGetFriendLoginInfoCsReq, .wire = 2996, .request = true },
    .{ .semantic = .CmdGetFriendLoginInfoScRsp, .wire = 2947, .request = false },
    // Named PlayerForbid sender and concrete response registration verified.
    .{ .semantic = .CmdGetPlayerForbidCsReq, .wire = 4113, .request = true },
    .{ .semantic = .CmdGetPlayerForbidScRsp, .wire = 4123, .request = false },
    // Named QuestRecord sender and concrete AchievementModule response registration verified.
    .{ .semantic = .CmdGetQuestRecordCsReq, .wire = 958, .request = true },
    .{ .semantic = .CmdGetQuestRecordScRsp, .wire = 956, .request = false },
    // Named XLua send and RechargeShopModule wait8376-before-send8370 verified.
    .{ .semantic = .CmdGetRechargeGiftInfoCsReq, .wire = 8370, .request = true },
    .{ .semantic = .CmdGetRechargeGiftInfoScRsp, .wire = 8376, .request = false },
    // GetMatchPlayData operation pairing; three concrete response registrations verified.
    .{ .semantic = .CmdGetMatchPlayDataCsReq, .wire = 1015, .request = true },
    .{ .semantic = .CmdGetMatchPlayDataRsp, .wire = 1042, .request = false },
    // RefreshMyOrders local aliases; actual sender closes DCNIDBKPPCK.
    .{ .semantic = .CmdBlindBoxTradeGetMyOrdersCsReq, .wire = 10065, .request = true },
    .{ .semantic = .CmdBlindBoxTradeGetMyOrdersScRsp, .wire = 10073, .request = false },
    // Named XLua sender and MissionModule response registration verified.
    .{ .semantic = .CmdGetMainMissionCustomValueCsReq, .wire = 1222, .request = true },
    .{ .semantic = .CmdGetMainMissionCustomValueScRsp, .wire = 1249, .request = false },
    // Same owner GetData pairing inferred; concrete ChooseDelivery response registration verified.
    .{ .semantic = .CmdChooseDeliveryGetDataCsReq, .wire = 9490, .request = true },
    .{ .semantic = .CmdChooseDeliveryGetDataScRsp, .wire = 9496, .request = false },
    // Named FateRin GetData sender; actual typed sender closes NCBOENDMDIC.
    .{ .semantic = .CmdFateRinGetDataCsReq, .wire = 9894, .request = true },
    .{ .semantic = .CmdFateRinGetDataScRsp, .wire = 9866, .request = false },
    // Actual sender closes PPFAMGCOOFP; QueryServerInfo is a local operation alias.
    .{ .semantic = .CmdQueryServerInfoCsReq, .wire = 10010, .request = true },
    .{ .semantic = .CmdQueryServerInfoScRsp, .wire = 10016, .request = false },
    // GetController typed response and IDs verified; original Tierce role names inferred.
    .{ .semantic = .CmdGetChallengeTierceControllerCsReq, .wire = 8991, .request = true },
    .{ .semantic = .CmdGetChallengeTierceControllerScRsp, .wire = 8982, .request = false },
    // Named AiPamChatInfo sender and concrete response registration verified.
    .{ .semantic = .CmdGetAiPamChatInfoCsReq, .wire = 9504, .request = true },
    .{ .semantic = .CmdGetAiPamChatInfoScRsp, .wire = 9548, .request = false },
    // Same-version named Start/Resume senders; response pairs checked against
    // seven independently named request/response pairs in generated type order.
    .{ .semantic = .CmdGridFightEnterBattleStageCsReq, .wire = 8722, .request = true },
    .{ .semantic = .CmdGridFightEnterBattleStageScRsp, .wire = 8719, .request = false },
    // GridFightModule._OnGridFightEndBattleStageNotify / ELDJBEKOLHB.
    .{ .semantic = .CmdGridFightEndBattleStageNotify, .wire = 8429, .request = false },
    .{ .semantic = .CmdGridFightBackToPrepareCsReq, .wire = 8619, .request = true },
    .{ .semantic = .CmdGridFightBackToPrepareScRsp, .wire = 8526, .request = false },
    .{ .semantic = .CmdGridFightStartGamePlayCsReq, .wire = 8794, .request = true },
    .{ .semantic = .CmdGridFightStartGamePlayScRsp, .wire = 8717, .request = false },
    .{ .semantic = .CmdGridFightResumeGamePlayCsReq, .wire = 8416, .request = true },
    .{ .semantic = .CmdGridFightResumeGamePlayScRsp, .wire = 8783, .request = false },
    // Native pending-action sender, response waiter and typed update notification.
    .{ .semantic = .CmdGridFightHandlePendingActionCsReq, .wire = 8477, .request = true },
    .{ .semantic = .CmdGridFightHandlePendingActionScRsp, .wire = 8757, .request = false },
    .{ .semantic = .CmdGridFightSyncUpdateResultScNotify, .wire = 8711, .request = false },
    // Current GetOrb sender8741 and active Lua response waiter8492.
    // D8E1F80 direct sender; response KAHAOOJHJPK by same-version generated pairing.
    .{ .semantic = .CmdGridFightUseConsumableCsReq, .wire = 8672, .request = true },
    .{ .semantic = .CmdGridFightUseConsumableScRsp, .wire = 8569, .request = false },
    .{ .semantic = .CmdGridFightGetOrbCsReq, .wire = 8741, .request = true },
    .{ .semantic = .CmdGridFightGetOrbScRsp, .wire = 8492, .request = false },
    // Native Forge sender8765;8495 paired by current registration/schema ordering.
    .{ .semantic = .CmdGridFightUseForgeCsReq, .wire = 8765, .request = true },
    .{ .semantic = .CmdGridFightUseForgeScRsp, .wire = 8495, .request = false },
    // TryDressEquipToRole sends8655 and explicitly waits for8790.
    .{ .semantic = .CmdGridFightEquipCraftCsReq, .wire = 8748, .request = true },
    .{ .semantic = .CmdGridFightEquipCraftScRsp, .wire = 8550, .request = false },
    .{ .semantic = .CmdGridFightEquipDressCsReq, .wire = 8655, .request = true },
    .{ .semantic = .CmdGridFightEquipDressScRsp, .wire = 8790, .request = false },
    // BuyExp sends the empty request8668 and waits for typed response8420.
    .{ .semantic = .CmdGridFightBuyExpCsReq, .wire = 8668, .request = true },
    .{ .semantic = .CmdGridFightBuyExpScRsp, .wire = 8420, .request = false },
    // BuyRole uses this same-version named request/response pair.
    .{ .semantic = .CmdJBOOPAPNFDC, .wire = 8454, .request = true },
    .{ .semantic = .CmdCBEEKLPIEMK, .wire = 8546, .request = false },
    // SellRole sends8718 and explicitly waits for typed recycle response8627.
    .{ .semantic = .CmdGridFightRecycleRoleCsReq, .wire = 8718, .request = true },
    .{ .semantic = .CmdGridFightRecycleRoleScRsp, .wire = 8627, .request = false },
    // Manual refresh has an explicit response waiter; lock uses generated pair order.
    .{ .semantic = .CmdGridFightRefreshShopCsReq, .wire = 8459, .request = true },
    .{ .semantic = .CmdGridFightRefreshShopScRsp, .wire = 8656, .request = false },
    .{ .semantic = .CmdGridFightLockShopCsReq, .wire = 8449, .request = true },
    .{ .semantic = .CmdGridFightLockShopScRsp, .wire = 8484, .request = false },
    // Ordinary GridItem placement sender8743 and typed response8543.
    .{ .semantic = .CmdGridFightUpdatePosCsReq, .wire = 8743, .request = true },
    .{ .semantic = .CmdGridFightUpdatePosScRsp, .wire = 8543, .request = false },
    // LeaveState direct-sends8528; adjacent generated response is8671.
    .{ .semantic = .CmdGridFightQuitLeaveGamePlayCsReq, .wire = 8528, .request = true },
    .{ .semantic = .CmdGridFightQuitLeaveGamePlayScRsp, .wire = 8671, .request = false },
    // Typed GridFightModule._OnGridFightSettleNotify registration.
    .{ .semantic = .CmdGridFightSettleNotify, .wire = 8739, .request = false },
    // Named QuitSettle8462; registered8574 pair follows the same generated ordering.
    .{ .semantic = .CmdGridFightQuitSettleCsReq, .wire = 8462, .request = true },
    .{ .semantic = .CmdGridFightQuitSettleScRsp, .wire = 8574, .request = false },
    // GameRef.ReqFormation sends8503; _OnGetGameFormation consumes8629.
    .{ .semantic = .CmdUpdateGameFormation, .wire = 8455, .request = true },
    .{ .semantic = .CmdGridFightUpdateGameFormationScRsp, .wire = 8536, .request = false },
    .{ .semantic = .CmdGridFightDeleteGameFormationCsReq, .wire = 8559, .request = true },
    .{ .semantic = .CmdGridFightDeleteGameFormationScRsp, .wire = 8490, .request = false },
    .{ .semantic = .CmdGridFightSetGameFormationCsReq, .wire = 8513, .request = true },
    .{ .semantic = .CmdGridFightSetGameFormationScRsp, .wire = 8669, .request = false },
    .{ .semantic = .CmdGridFightGetGameFormationsCsReq, .wire = 8503, .request = true },
    .{ .semantic = .CmdGridFightGetGameFormationsScRsp, .wire = 8629, .request = false },
    // Named GridFightGetData sender and concrete response registration verified.
    .{ .semantic = .CmdGridFightGetDataCsReq, .wire = 8680, .request = true },
    .{ .semantic = .CmdGridFightGetDataScRsp, .wire = 8580, .request = false },
    // Named ChallengePeak operation sender and registered response; exact request spelling inferred.
    .{ .semantic = .CmdGetChallengePeakDataCsReq, .wire = 8948, .request = true },
    .{ .semantic = .CmdGetChallengePeakDataScRsp, .wire = 8906, .request = false },
    // QueryProductInfo request role inferred from PayModule; response registration verified.
    .{ .semantic = .CmdQueryProductInfoCsReq, .wire = 96, .request = true },
    .{ .semantic = .CmdQueryProductInfoScRsp, .wire = 47, .request = false },
    // OFKBDMOJBCP: query role inferred; GetPetDataScRsp registration verified.
    .{ .semantic = .CmdGetPetDataCsReq, .wire = 7625, .request = true },
    .{ .semantic = .CmdGetPetDataScRsp, .wire = 7617, .request = false },
    // Named PetModule senders and independently registered current responses.
    .{ .semantic = .CmdSummonPetCsReq, .wire = 7616, .request = true },
    .{ .semantic = .CmdSummonPetScRsp, .wire = 7608, .request = false },
    .{ .semantic = .CmdRecallPetCsReq, .wire = 7604, .request = true },
    .{ .semantic = .CmdRecallPetScRsp, .wire = 7621, .request = false },
    // OJGADJHIANO: registered inactive-state response; original response-name pairing inferred.
    .{ .semantic = .CmdGetMapRotationDataCsReq, .wire = 6842, .request = true },
    .{ .semantic = .CmdGetMapRotationDataScRsp, .wire = 6839, .request = false },
    .{ .semantic = .CmdSwitchHandDataCsReq, .wire = 8110, .request = true },
    .{ .semantic = .CmdSwitchHandDataScRsp, .wire = 8116, .request = false },
    .{ .semantic = .CmdTrainPartyGetDataCsReq, .wire = 8034, .request = true },
    .{ .semantic = .CmdTrainPartyGetDataScRsp, .wire = 8025, .request = false },
    .{ .semantic = .CmdGetBadgeInfoCsReq, .wire = 7172, .request = true },
    .{ .semantic = .CmdGetBadgeInfoScRsp, .wire = 7173, .request = false },
    .{ .semantic = .CmdGetSecretKeyInfoCsReq, .wire = 31, .request = true },
    .{ .semantic = .CmdGetSecretKeyInfoScRsp, .wire = 91, .request = false },
    // NPC Message initialization roles; original request-name pairing remains inferred.
    .{ .semantic = .CmdGetNpcStatusCsReq, .wire = 2705, .request = true },
    .{ .semantic = .CmdGetNpcStatusScRsp, .wire = 2775, .request = false },
    .{ .semantic = .CmdGetNpcMessageGroupCsReq, .wire = 2734, .request = true },
    .{ .semantic = .CmdGetNpcMessageGroupScRsp, .wire = 2725, .request = false },
    .{ .semantic = .CmdGetMissionMessageCsReq, .wire = 2742, .request = true },
    .{ .semantic = .CmdGetMissionMessageScRsp, .wire = 2739, .request = false },
    .{ .semantic = .CmdGetBattleCollegeDataCsReq, .wire = 5734, .request = true },
    .{ .semantic = .CmdGetBattleCollegeDataScRsp, .wire = 5725, .request = false },
    .{ .semantic = .CmdGetMarkItemListCsReq, .wire = 522, .request = true },
    .{ .semantic = .CmdGetMarkItemListScRsp, .wire = 549, .request = false },
    .{ .semantic = .CmdGetActivityScheduleConfigCsReq, .wire = 2660, .request = true },
    .{ .semantic = .CmdGetActivityScheduleConfigScRsp, .wire = 2616, .request = false },
    .{ .semantic = .CmdGetRogueCommonDialogueDataCsReq, .wire = 5662, .request = true },
    .{ .semantic = .CmdGetRogueCommonDialogueDataScRsp, .wire = 5614, .request = false },
    .{ .semantic = .CmdGetRogueHandbookDataCsReq, .wire = 5684, .request = true },
    .{ .semantic = .CmdGetRogueHandbookDataScRsp, .wire = 5640, .request = false },
    .{ .semantic = .CmdGetRogueInfoCsReq, .wire = 1834, .request = true },
    .{ .semantic = .CmdGetRogueInfoScRsp, .wire = 1825, .request = false },
    .{ .semantic = .CmdDailyFirstMeetPamCsReq, .wire = 3405, .request = true },
    // LIHMMAPDCMN: local retcode-only ack alias inferred from the complete family.
    .{ .semantic = .CmdDailyFirstMeetPamScRsp, .wire = 3475, .request = false },
    .{ .semantic = .CmdChessRogueQueryCsReq, .wire = 5547, .request = true },
    .{ .semantic = .CmdChessRogueQueryScRsp, .wire = 5435, .request = false },
    .{ .semantic = .CmdRogueTournQueryCsReq, .wire = 6029, .request = true },
    .{ .semantic = .CmdRogueTournQueryScRsp, .wire = 6017, .request = false },
    // Named sender NHPGACAHCFP and registered permanent-talent callback CCMNLLNLLOJ.
    .{ .semantic = .CmdRogueTournGetPermanentTalentInfoCsReq, .wire = 6068, .request = true },
    .{ .semantic = .CmdRogueTournGetPermanentTalentInfoScRsp, .wire = 6077, .request = false },
    .{ .semantic = .CmdRogueTournGetCurRogueCocoonInfoCsReq, .wire = 6023, .request = true },
    .{ .semantic = .CmdRogueTournGetCurRogueCocoonInfoScRsp, .wire = 6033, .request = false },
    .{ .semantic = .CmdGetRogueEndlessActivityDataCsReq, .wire = 6002, .request = true },
    .{ .semantic = .CmdGetRogueEndlessActivityDataScRsp, .wire = 6003, .request = false },
    .{ .semantic = .CmdRogueArcadeGetInfoCsReq, .wire = 7666, .request = true },
    .{ .semantic = .CmdRogueArcadeGetInfoScRsp, .wire = 7661, .request = false },
    .{ .semantic = .CmdGetStarFightDataCsReq, .wire = 7162, .request = true },
    .{ .semantic = .CmdGetStarFightDataScRsp, .wire = 7163, .request = false },
    .{ .semantic = .CmdGetTelevisionActivityDataCsReq, .wire = 6970, .request = true },
    .{ .semantic = .CmdGetTelevisionActivityDataScRsp, .wire = 6976, .request = false },
    .{ .semantic = .CmdGetTrackPhotoActivityDataCsReq, .wire = 7552, .request = true },
    .{ .semantic = .CmdGetTrackPhotoActivityDataScRsp, .wire = 7553, .request = false },
    .{ .semantic = .CmdGetFeverTimeActivityDataCsReq, .wire = 7159, .request = true },
    .{ .semantic = .CmdGetFeverTimeActivityDataScRsp, .wire = 7154, .request = false },
    .{ .semantic = .CmdGetSummonActivityDataCsReq, .wire = 7562, .request = true },
    .{ .semantic = .CmdGetSummonActivityDataScRsp, .wire = 7563, .request = false },
    .{ .semantic = .CmdGetTreasureDungeonActivityDataCsReq, .wire = 4442, .request = true },
    .{ .semantic = .CmdGetTreasureDungeonActivityDataScRsp, .wire = 4439, .request = false },
    .{ .semantic = .CmdGetShareDataCsReq, .wire = 4105, .request = true },
    .{ .semantic = .CmdGetShareDataScRsp, .wire = 4175, .request = false },
    .{ .semantic = .CmdGetLoginChatInfoCsReq, .wire = 3968, .request = true },
    .{ .semantic = .CmdGetLoginChatInfoScRsp, .wire = 3964, .request = false },
    .{ .semantic = .CmdRogueMagicQueryCsReq, .wire = 7778, .request = true },
    .{ .semantic = .CmdRogueMagicQueryScRsp, .wire = 7704, .request = false },
    .{ .semantic = .CmdGetHeartDialInfoCsReq, .wire = 6334, .request = true },
    .{ .semantic = .CmdGetHeartDialInfoScRsp, .wire = 6325, .request = false },
    .{ .semantic = .CmdGetVideoVersionKeyCsReq, .wire = 9, .request = true },
    .{ .semantic = .CmdGetVideoVersionKeyScRsp, .wire = 27, .request = false },
    .{ .semantic = .CmdHeliobusActivityDataCsReq, .wire = 5834, .request = true },
    .{ .semantic = .CmdHeliobusActivityDataScRsp, .wire = 5825, .request = false },
    .{ .semantic = .CmdGetAetherDivideInfoCsReq, .wire = 4848, .request = true },
    .{ .semantic = .CmdGetAetherDivideInfoScRsp, .wire = 4814, .request = false },
    .{ .semantic = .CmdGetPamSkinDataCsReq, .wire = 8130, .request = true },
    .{ .semantic = .CmdGetPamSkinDataScRsp, .wire = 8136, .request = false },
    .{ .semantic = .CmdCycleScoreRewardGetDataCsReq, .wire = 4196, .request = true },
    .{ .semantic = .CmdCycleScoreRewardGetDataScRsp, .wire = 4147, .request = false },
    .{ .semantic = .CmdPixAirGetDataCsReq, .wire = 9804, .request = true },
    .{ .semantic = .CmdPixAirGetDataScRsp, .wire = 9776, .request = false },
    .{ .semantic = .CmdGetLevelRewardTakenListCsReq, .wire = 78, .request = true },
    .{ .semantic = .CmdGetLevelRewardTakenListScRsp, .wire = 4, .request = false },
    .{ .semantic = .CmdPlayerReturnInfoQueryCsReq, .wire = 4583, .request = true },
    .{ .semantic = .CmdPlayerReturnInfoQueryScRsp, .wire = 4515, .request = false },
    .{ .semantic = .CmdGetDailyActiveInfoCsReq, .wire = 3305, .request = true },
    .{ .semantic = .CmdGetDailyActiveInfoScRsp, .wire = 3375, .request = false },
    .{ .semantic = .CmdSetAssistCsReq, .wire = 2903, .request = true },
    .{ .semantic = .CmdSetAssistScRsp, .wire = 2929, .request = false },
    .{ .semantic = .CmdCurAssistChangedNotify, .wire = 2941, .request = false },
    .{ .semantic = .CmdGetFriendAssistListCsReq, .wire = 2910, .request = true },
    .{ .semantic = .CmdGetFriendAssistListScRsp, .wire = 2913, .request = false },
    .{ .semantic = .CmdGetAssistListCsReq, .wire = 2993, .request = true },
    .{ .semantic = .CmdGetAssistListScRsp, .wire = 2973, .request = false },
    .{ .semantic = .CmdGetCurAssistCsReq, .wire = 2922, .request = true },
    .{ .semantic = .CmdGetCurAssistScRsp, .wire = 2949, .request = false },
    .{ .semantic = .CmdGetAllServerPrefsDataCsReq, .wire = 6134, .request = true },
    .{ .semantic = .CmdGetAllServerPrefsDataScRsp, .wire = 6125, .request = false },
    .{ .semantic = .CmdCommonRogueQueryCsReq, .wire = 5697, .request = true },
    .{ .semantic = .CmdCommonRogueQueryScRsp, .wire = 5653, .request = false },
    .{ .semantic = .CmdGetFriendApplyListInfoCsReq, .wire = 2960, .request = true },
    .{ .semantic = .CmdGetFriendApplyListInfoScRsp, .wire = 2916, .request = false },
    .{ .semantic = .CmdGetAssistHistoryCsReq, .wire = 2982, .request = true },
    .{ .semantic = .CmdGetAssistHistoryScRsp, .wire = 2932, .request = false },
    .{ .semantic = .CmdGetMaterialSubmitActivityDataCsReq, .wire = 2621, .request = true },
    .{ .semantic = .CmdGetMaterialSubmitActivityDataScRsp, .wire = 2612, .request = false },
    .{ .semantic = .CmdTarotBookGetDataCsReq, .wire = 8150, .request = true },
    .{ .semantic = .CmdTarotBookGetDataScRsp, .wire = 8156, .request = false },
    .{ .semantic = .CmdGetPlayerDetailInfoCsReq, .wire = 2905, .request = true },
    .{ .semantic = .CmdGetPlayerDetailInfoScRsp, .wire = 2975, .request = false },
    .{ .semantic = .CmdGetPrivateChatHistoryCsReq, .wire = 3960, .request = true },
    .{ .semantic = .CmdGetPrivateChatHistoryScRsp, .wire = 3916, .request = false },
    .{ .semantic = .CmdGetChallengeGroupStatisticsCsReq, .wire = 1721, .request = true },
    .{ .semantic = .CmdGetChallengeGroupStatisticsScRsp, .wire = 1712, .request = false },
    .{ .semantic = .CmdTriggerAiPamSpeakCsReq, .wire = 9525, .request = true },
    .{ .semantic = .CmdTriggerAiPamSpeakScRsp, .wire = 9523, .request = false },
    .{ .semantic = .CmdGetBigDataRecommendCsReq, .wire = 2416, .request = true },
    .{ .semantic = .CmdGetBigDataRecommendScRsp, .wire = 2411, .request = false },
    .{ .semantic = .CmdSetGameplayBirthdayCsReq, .wire = 13, .request = true },
    .{ .semantic = .CmdSetGameplayBirthdayScRsp, .wire = 23, .request = false },
    .{ .semantic = .CmdSetHeadIconCsReq, .wire = 2805, .request = true },
    .{ .semantic = .CmdSetHeadIconScRsp, .wire = 2875, .request = false },
    .{ .semantic = .CmdSelectPhoneThemeCsReq, .wire = 5116, .request = true },
    .{ .semantic = .CmdSelectPhoneThemeScRsp, .wire = 5158, .request = false },
    .{ .semantic = .CmdSelectChatBubbleCsReq, .wire = 5105, .request = true },
    .{ .semantic = .CmdSelectChatBubbleScRsp, .wire = 5175, .request = false },
    .{ .semantic = .CmdUseItemCsReq, .wire = 558, .request = true },
    .{ .semantic = .CmdUseItemScRsp, .wire = 556, .request = false },
    .{ .semantic = .CmdSetPlayerOutfitCsReq, .wire = 330, .request = true },
    .{ .semantic = .CmdSetPlayerOutfitScRsp, .wire = 324, .request = false },
    .{ .semantic = .CmdAntiAddictScNotify, .wire = 11, .request = false },
    .{ .semantic = .CmdPlayerGetTokenScRsp, .wire = 16, .request = false },
    .{ .semantic = .CmdPlayerLoginScRsp, .wire = 25, .request = false },
    .{ .semantic = .CmdUpdateFeatureSwitchScNotify, .wire = 26, .request = false },
    .{ .semantic = .CmdPlayerLoginCsReq, .wire = 34, .request = true },
    .{ .semantic = .CmdPlayerGetTokenCsReq, .wire = 60, .request = true },
    .{ .semantic = .CmdGetBasicInfoScRsp, .wire = 67, .request = false },
    .{ .semantic = .CmdExchangeStaminaScRsp, .wire = 68, .request = false },
    .{ .semantic = .CmdGetBasicInfoCsReq, .wire = 80, .request = true },
    .{ .semantic = .CmdGetCurBattleInfoScRsp, .wire = 116, .request = false },
    .{ .semantic = .CmdSyncClientResVersionCsReq, .wire = 158, .request = true },
    // KHENECNMFPI is the typed version ack; ScRsp is a local purpose alias.
    .{ .semantic = .CmdSyncClientResVersionScRsp, .wire = 156, .request = false },
    .{ .semantic = .CmdQuitBattleScNotify, .wire = 183, .request = false },
    .{ .semantic = .CmdGetCurBattleInfoCsReq, .wire = 160, .request = true },
    .{ .semantic = .CmdGetPreAvatarGrowthInfoCsReq, .wire = 322, .request = true },
    .{ .semantic = .CmdGetPreAvatarGrowthInfoScRsp, .wire = 349, .request = false },
    // MNFBHFDNOKF is a registered Avatar snapshot; ScRsp is a local purpose alias.
    .{ .semantic = .CmdGetAvatarDataScRsp, .wire = 325, .request = false },
    .{ .semantic = .CmdGetAvatarDataCsReq, .wire = 334, .request = true },
    .{ .semantic = .CmdSetAvatarPathScRsp, .wire = 347, .request = false },
    .{ .semantic = .CmdSetAvatarPathCsReq, .wire = 396, .request = true },
    .{ .semantic = .CmdAvatarPathChangedNotify, .wire = 370, .request = false },
    .{ .semantic = .CmdGetBagScRsp, .wire = 525, .request = false },
    .{ .semantic = .CmdGetBagCsReq, .wire = 534, .request = true },
    .{ .semantic = .CmdPlayerSyncScNotify, .wire = 634, .request = false },
    .{ .semantic = .CmdGetCurLineupDataCsReq, .wire = 705, .request = true },
    .{ .semantic = .CmdChangeLineupLeaderCsReq, .wire = 708, .request = true },
    .{ .semantic = .CmdChangeLineupLeaderScRsp, .wire = 768, .request = false },
    // Named TeamModule.SetTeamIndex/E122E00 and exact registered response.
    .{ .semantic = .CmdSwitchLineupIndexCsReq, .wire = 764, .request = true },
    .{ .semantic = .CmdSwitchLineupIndexScRsp, .wire = 721, .request = false },
    .{ .semantic = .CmdGetAllLineupDataCsReq, .wire = 717, .request = true },
    .{ .semantic = .CmdGetAllLineupDataScRsp, .wire = 738, .request = false },
    .{ .semantic = .CmdSyncLineupNotify, .wire = 742, .request = false },
    .{ .semantic = .CmdGetCurLineupDataScRsp, .wire = 775, .request = false },
    .{ .semantic = .CmdDelMailScRsp, .wire = 816, .request = false },
    .{ .semantic = .CmdGetMailScRsp, .wire = 825, .request = false },
    .{ .semantic = .CmdGetMailCsReq, .wire = 834, .request = true },
    .{ .semantic = .CmdTakeMailAttachmentScRsp, .wire = 856, .request = false },
    .{ .semantic = .CmdTakeMailAttachmentCsReq, .wire = 858, .request = true },
    .{ .semantic = .CmdNewMailScNotify, .wire = 883, .request = false },
    .{ .semantic = .CmdGetQuestDataCsReq, .wire = 934, .request = true },
    .{ .semantic = .CmdGetMissionDataCsReq, .wire = 1234, .request = true },
    .{ .semantic = .CmdGetMissionDataScRsp, .wire = 1225, .request = false },
    .{ .semantic = .CmdFinishTalkMissionCsReq, .wire = 1205, .request = true },
    .{ .semantic = .CmdFinishTalkMissionScRsp, .wire = 1275, .request = false },
    .{ .semantic = .CmdEnterSceneScRsp, .wire = 1409, .request = false },
    .{ .semantic = .CmdEnterSceneByServerScNotify, .wire = 1427, .request = false },
    .{ .semantic = .CmdGetSceneMapInfoScRsp, .wire = 1437, .request = false },
    .{ .semantic = .CmdGetEnteredSceneCsReq, .wire = 1455, .request = true },
    .{ .semantic = .CmdGetEnteredSceneScRsp, .wire = 1448, .request = false },
    .{ .semantic = .CmdEnteredSceneChangeScNotify, .wire = 1420, .request = false },
    .{ .semantic = .CmdGetCurSceneInfoScRsp, .wire = 1456, .request = false },
    .{ .semantic = .CmdGetCurSceneInfoCsReq, .wire = 1458, .request = true },
    .{ .semantic = .CmdEnterSceneCsReq, .wire = 1463, .request = true },
    .{ .semantic = .CmdEnterSectionCsReq, .wire = 1481, .request = true },
    .{ .semantic = .CmdSavePointsInfoNotify, .wire = 1482, .request = false },
    .{ .semantic = .CmdStartCocoonStageScRsp, .wire = 1484, .request = false },
    .{ .semantic = .CmdDeactivateFarmElementCsReq, .wire = 1496, .request = true },
    .{ .semantic = .CmdUpdateGroupPropertyCsReq, .wire = 1498, .request = true },
    .{ .semantic = .CmdUpdateGroupPropertyScRsp, .wire = 1492, .request = false },
    .{ .semantic = .CmdBuyGoodsCsReq, .wire = 1505, .request = true },
    .{ .semantic = .CmdGetShopListScRsp, .wire = 1525, .request = false },
    .{ .semantic = .CmdCityShopInfoScNotify, .wire = 1558, .request = false },
    .{ .semantic = .CmdBuyGoodsScRsp, .wire = 1575, .request = false },
    .{ .semantic = .CmdGetTutorialGuideCsReq, .wire = 1605, .request = true },
    .{ .semantic = .CmdFinishTutorialScRsp, .wire = 1615, .request = false },
    .{ .semantic = .CmdUnlockTutorialScRsp, .wire = 1616, .request = false },
    .{ .semantic = .CmdGetTutorialScRsp, .wire = 1625, .request = false },
    .{ .semantic = .CmdGetTutorialCsReq, .wire = 1634, .request = true },
    .{ .semantic = .CmdFinishTutorialGuideScRsp, .wire = 1639, .request = false },
    .{ .semantic = .CmdUnlockTutorialGuideScRsp, .wire = 1656, .request = false },
    .{ .semantic = .CmdUnlockTutorialGuideCsReq, .wire = 1658, .request = true },
    .{ .semantic = .CmdUnlockTutorialCsReq, .wire = 1660, .request = true },
    .{ .semantic = .CmdGetTutorialGuideScRsp, .wire = 1675, .request = false },
    .{ .semantic = .CmdGetCurChallengeCsReq, .wire = 1715, .request = true },
    .{ .semantic = .CmdLeaveChallengeScRsp, .wire = 1716, .request = false },
    .{ .semantic = .CmdGetChallengeCsReq, .wire = 1734, .request = true },
    .{ .semantic = .CmdGetChallengeScRsp, .wire = 1725, .request = false },
    .{ .semantic = .CmdGetCurChallengeScRsp, .wire = 1742, .request = false },
    .{ .semantic = .CmdLeaveChallengeCsReq, .wire = 1760, .request = true },
    .{ .semantic = .CmdDoGachaCsReq, .wire = 1905, .request = true },
    .{ .semantic = .CmdGetGachaInfoScRsp, .wire = 1925, .request = false },
    .{ .semantic = .CmdGetGachaInfoCsReq, .wire = 1934, .request = true },
    .{ .semantic = .CmdDoGachaScRsp, .wire = 1975, .request = false },
    .{ .semantic = .CmdGetFirstTalkNpcCsReq, .wire = 2160, .request = true },
    .{ .semantic = .CmdGetFirstTalkNpcScRsp, .wire = 2116, .request = false },
    .{ .semantic = .CmdGetRaidInfoScRsp, .wire = 2214, .request = false },
    .{ .semantic = .CmdGetUpdatedArchiveDataCsReq, .wire = 2305, .request = true },
    .{ .semantic = .CmdGetUpdatedArchiveDataScRsp, .wire = 2375, .request = false },
    .{ .semantic = .CmdGetArchiveDataCsReq, .wire = 2334, .request = true },
    .{ .semantic = .CmdGetArchiveDataScRsp, .wire = 2325, .request = false },
    .{ .semantic = .CmdGetPlayerBoardDataScRsp, .wire = 2825, .request = false },
    .{ .semantic = .CmdGetPlayerBoardDataCsReq, .wire = 2834, .request = true },
    .{ .semantic = .CmdGetFriendListInfoScRsp, .wire = 2925, .request = false },
    .{ .semantic = .CmdGetFriendListInfoCsReq, .wire = 2934, .request = true },
    .{ .semantic = .CmdGetChatEmojiListCsReq, .wire = 3983, .request = true },
    .{ .semantic = .CmdGetChatEmojiListScRsp, .wire = 3915, .request = false },
    .{ .semantic = .CmdGetPhoneDataCsReq, .wire = 5134, .request = true },
    .{ .semantic = .CmdGetPhoneDataScRsp, .wire = 5125, .request = false },
    .{ .semantic = .CmdChangeEraFlipperDataScRsp, .wire = 6558, .request = false },
    .{ .semantic = .CmdChangeEraFlipperDataCsReq, .wire = 6566, .request = true },
    .{ .semantic = .CmdTakeRollShopRewardScRsp, .wire = 6913, .request = false },
    .{ .semantic = .CmdGetMonopolyFriendRankingListCsReq, .wire = 7023, .request = true },
    .{ .semantic = .CmdGetMonopolyFriendRankingListScRsp, .wire = 7076, .request = false },
    .{ .semantic = .CmdPlayerLoginFinishCsReq, .wire = 87, .request = true },
    .{ .semantic = .CmdPlayerLoginFinishScRsp, .wire = 63, .request = false },
    .{ .semantic = .CmdContentPackageGetDataScRsp, .wire = 7506, .request = false },
    // OKDGKOGDHBN; reference serializer1DD40670 matches the current client.
    .{ .semantic = .CmdContentPackageGetDataCsReq, .wire = 7534, .request = true },
    .{ .semantic = .CmdContentPackageSyncDataScNotify, .wire = 7520, .request = false },
    .{ .semantic = .CmdPlayerHeartBeatCsReq, .wire = 44, .request = true },
    .{ .semantic = .CmdPlayerHeartBeatScRsp, .wire = 62, .request = false },
    .{ .semantic = .CmdGetQuestDataScRsp, .wire = 925, .request = false },
    .{ .semantic = .CmdGetMissionStatusCsReq, .wire = 1217, .request = true },
    .{ .semantic = .CmdGetMissionStatusScRsp, .wire = 1238, .request = false },
};

/// Unknown target IDs cannot fall back to legacy semantic numbers.
pub fn fromWire(wire_id: u16) ?CmdID {
    inline for (mappings) |entry| {
        if (entry.request and entry.wire == wire_id) return entry.semantic;
    }
    return null;
}

pub fn toWire(cmd_id: CmdID) error{UnconfirmedCommand}!u16 {
    inline for (mappings) |entry| {
        if (entry.semantic == cmd_id) return entry.wire;
    }
    return error.UnconfirmedCommand;
}
