const std = @import("std");
const protocol = @import("protocol");
const Session = @import("../Session.zig");
const Packet = @import("../Packet.zig");
const ids = @import("protocol").client.commands;
const CmdID = protocol.CmdID;
const wire = protocol.client.login_initialization;
const log = std.log.scoped(.login_initialization);

// The weekly reminder's seen preference must match this published cycle.
pub fn cycleScoreData() wire.CycleScoreData {
    return .{ .begin_time = 1664308800, .end_time = 4294967295 };
}

/// These optional queries are sent during login. Unknown requests still go through
/// the normal disconnect guard; this handles only independently identified roles.
pub fn handle(session: *Session, cmd: CmdID) !bool {
    switch (cmd) {
        // BlindBox clears pools and schedule watchers when the typed list is empty.
        .CmdBlindBoxGetDataCsReq => try session.send(.CmdBlindBoxGetDataScRsp, wire.BlindBoxGetDataScRsp{}),
        // _OnPetMarbleGetDataScRsp passes data.level_modes to _SyncLevelModes.
        .CmdPetMarbleGetDataCsReq => try session.send(.CmdPetMarbleGetDataScRsp, wire.PetMarbleGetDataScRsp{ .data = .{} }),
        // The typed full-sync query resolves with an empty level-record collection.
        .CmdLocalQuery10022CsReq => try session.send(.CmdLocalQuery10022ScRsp, wire.LocalQuery10022ScRsp{}),
        // Native empty success would look up nonexistent Day0/Sequence0; initial state uses 1/11.
        .CmdGetDrinkMakerDataCsReq => try session.send(.CmdGetDrinkMakerDataScRsp, protocol.client.post_login.GetDrinkMakerDataScRsp{ .day = 1, .sequence_id = 11 }),
        // Empty made-drink list and group0 take the native initialized-state branch;
        // OnCheersRefreshMadeDrinkData marks data prepared and sends its refresh notification.
        .CmdDrinkMakerCheersGetDataCsReq => try session.send_empty(.CmdDrinkMakerCheersGetDataScRsp),
        // Null MatchThree info is accepted by _SyncMatchThreeInfo; native response7406.
        .CmdMatchThreeGetDataDataCsReq => try session.send_empty(.CmdMatchThreeGetDataDataScRsp),
        // RefreshPetTradeInfo has a closed NLBAOLFBEGB response with an empty info list.
        .CmdBlindBoxTradeGetPetTradeInfoCsReq => try session.send_empty(.CmdBlindBoxTradeGetPetTradeInfoScRsp),
        // Default success with entries#14 empty; initialized module needs no singular child.
        .CmdGetVoracityInvasionDataCsReq => try session.send_empty(.CmdGetVoracityInvasionDataScRsp),
        // Empty stage/skill lists; exp0 uses the client's initialized level table.
        .CmdTeamTowersGetDataCsReq => try session.send_empty(.CmdTeamTowersGetDataScRsp),
        // Empty typed entries skip full-init item updates; bypass unadapted populated legacy payload.
        .CmdGetChallengeTierceDataCsReq => try session.send_empty(.CmdGetChallengeTierceDataScRsp),
        // Closed TRsp: empty drivers, absent display/cycle and client-constructed default challenge.
        .CmdLocalQuery9990CsReq => try session.send_empty(.CmdLocalQuery9990ScRsp),
        // Empty repeated fields; absent plan#3 is null-safe. Local refreshes and Notify still run.
        .CmdLimaoNewsGetDataCsReq => try session.send_empty(.CmdLimaoNewsGetDataScRsp),
        // Default employee-check time can trigger this separate report; its sender installs no Then.
        .CmdLimaoNewsReportEmployeeCheckRefreshCsReq => try session.send_empty(.CmdLimaoNewsReportEmployeeCheckRefreshScRsp),
        // Empty IDs/custom plans and absent target reset current selection; pending relic/snapshot stay unchanged.
        .CmdGetRelicBoxDataCsReq => try session.send_empty(.CmdGetRelicBoxDataScRsp),
        // Playing-info#12 stays present; its default list clears white-noise items.
        .CmdGetJukeboxDataCsReq => try session.send(.CmdGetJukeboxDataScRsp, wire.GetJukeboxDataScRsp{ .DELHEDACPLM = .{} }),
        // Empty collection entries#10 preserve groups; the client notifies and clears leaving-raid flags.
        .CmdRaidCollectionDataCsReq => try session.send_empty(.CmdRaidCollectionDataScRsp),
        // Empty maps#3/#10 clear paster counts; seen index#8 defaults to zero.
        .CmdTravelBrochureGetDataCsReq => try session.send_empty(.CmdTravelBrochureGetDataScRsp),
        // Successful empty activity IDs#3 skip all entry helpers and preserve Handbook state.
        .CmdGetPreAvatarActivityListCsReq => try session.send_empty(.CmdGetPreAvatarActivityListScRsp),
        // Empty Expedition lists clear both ID sets; local unlock checkers still run.
        .CmdGetExpeditionDataCsReq => try session.send_empty(.CmdGetExpeditionDataScRsp),
        // Empty SpaceZoo lists clear Cats/Cattery, then the client runs its local refresh.
        .CmdSpaceZooDataCsReq => try session.send_empty(.CmdSpaceZooDataScRsp),
        // ActivityRebate list#8 empty, retcode#13 zero: preserve the initialized dictionary.
        .CmdActivityRebateGetDataCsReq => try session.send_empty(.CmdActivityRebateGetDataScRsp),
        // EEOMNBBJDOG list#7 empty: typed continuation skips item updates.
        .CmdLocalQuery9328CsReq => try session.send_empty(.CmdLocalQuery9328ScRsp),
        // has-room#14 false skips room child#7 and takes existing session cleanup.
        .CmdSocialPlayGetOnlineRoomDataCsReq => try session.send_empty(.CmdSocialPlayGetOnlineRoomDataScRsp),
        // Both map consumers need their nested objects, even with no entries.
        .CmdSocialPlayGetDataCsReq => try session.send(.CmdSocialPlayGetDataScRsp, wire.SocialPlayGetDataScRsp{
            .PHNJLDALHPO = .{ .HDLBOOMPJLG = .{} },
            .KJHCGOCAHMM = .{ .MMLDIBPDBOK = .{}, .DFIPEOCEEKJ = .{} },
        }),
        // Default progress logs then returns; the callback still requires the data child.
        .CmdChenLingGetDataCsReq => try session.send(.CmdChenLingGetDataScRsp, wire.ChenLingGetDataScRsp{ .MBIKIHENEPK = .{}, .PAALOHCEIPF = .{} }),
        // Player data and rank are consumed unconditionally on retcode0; session may be absent.
        .CmdChimeraDuelGetDataCsReq => try session.send(.CmdChimeraDuelGetDataScRsp, wire.ChimeraDuelGetDataScRsp{ .IGCGKLAOHMO = .{ .OAMNOGIKFBM = .{} } }),
        // Chimera no-prefs path reads arrangement#12 even when all record lists are empty.
        .CmdGetDataCsReq => try session.send(.CmdGetDataScRsp, wire.ChimeraGetDataScRsp{ .MNJNMPKLFAI = .{} }),
        // Empty puzzle entries skip updates; the callback does not consume the scalar echo.
        .CmdGetSwitchMascotDataCsReq => try session.send_empty(.CmdGetSwitchMascotDataScRsp),
        // Empty score list skips updates and preserves the client's existing best scores.
        .CmdGetGunPlayDataCsReq => try session.send_empty(.CmdGetGunPlayDataScRsp),
        // Absent activity data selects the client's early return before stage updates.
        .CmdGetStrongChallengeActivityDataCsReq => try session.send_empty(.CmdGetStrongChallengeActivityDataScRsp),
        // The success callback requires all three children, even with no activity entries.
        .CmdGetAlleyInfoCsReq => try session.send(.CmdGetAlleyInfoScRsp, wire.GetAlleyInfoScRsp{ .BPMPCFGEIID = .{}, .NDLGOAMKNHD = .{}, .HGKDLDPLHIC = .{} }),
        // retcode0 resolves the typed waiter; an empty activity list completes its continuation.
        .CmdGetActivityHotDataCsReq => try session.send_empty(.CmdGetActivityHotDataScRsp),
        // The client requires game-info#14 even when all activity lists are empty.
        .CmdGetEvolveBuildQueryInfoCsReq => try session.send(.CmdGetEvolveBuildQueryInfoScRsp, wire.GetEvolveBuildQueryInfoScRsp{ .JIHIDBNIKAG = .{} }),
        .CmdGetPlayerForbidCsReq => try session.send_empty(.CmdGetPlayerForbidScRsp),
        .CmdBlindBoxTradeGetMyOrdersCsReq => try session.send_empty(.CmdBlindBoxTradeGetMyOrdersScRsp),
        .CmdChooseDeliveryGetDataCsReq => try session.send_empty(.CmdChooseDeliveryGetDataScRsp),
        .CmdFateRinGetDataCsReq => try session.send_empty(.CmdFateRinGetDataScRsp),
        .CmdQueryServerInfoCsReq => try session.send_empty(.CmdQueryServerInfoScRsp),
        .CmdGetAiPamChatInfoCsReq => try session.send_empty(.CmdGetAiPamChatInfoScRsp),
        .CmdGridFightGetDataCsReq => try onGridFightGetData(session),
        // No server group data and CurrentPeakGroupID=0; bypass the legacy populated payload.
        .CmdGetChallengePeakDataCsReq => try session.send_empty(.CmdGetChallengePeakDataScRsp),
        .CmdTrainPartyGetDataCsReq => try session.send(.CmdTrainPartyGetDataScRsp, wire.TrainPartyGetDataScRsp{ .KONAGLKOCML = .{ .DDKLHPNJGGP = .{}, .MNLAGECKDGA = 1 } }),
        .CmdGetMarkItemListCsReq => try session.send_empty(.CmdGetMarkItemListScRsp),
        .CmdGetRogueCommonDialogueDataCsReq => try session.send_empty(.CmdGetRogueCommonDialogueDataScRsp),
        .CmdGetRogueHandbookDataCsReq => try session.send(.CmdGetRogueHandbookDataScRsp, wire.GetRogueHandbookDataScRsp{ .NJELJGOHLOE = .{} }),
        .CmdGetRogueInfoCsReq => try session.send_empty(.CmdGetRogueInfoScRsp),
        .CmdChessRogueQueryCsReq => try session.send(.CmdChessRogueQueryScRsp, wire.ChessRogueQueryScRsp{ .MEPKGDLALCJ = .{ .PNFPNJLFGPC = .{}, .GMLPGJJJKDP = .{} } }),
        .CmdRogueTournQueryCsReq => try session.send(.CmdRogueTournQueryScRsp, wire.RogueTournQueryScRsp{ .OKBMHHFOEMO = .{ .DMLDONJHMFK = .{} } }),
        .CmdRogueTournGetPermanentTalentInfoCsReq => try session.send(.CmdRogueTournGetPermanentTalentInfoScRsp, wire.RogueTournGetPermanentTalentInfoScRsp{ .talent_info = .{ .talent_tree = .{} } }),
        .CmdRogueMagicQueryCsReq => try session.send_empty(.CmdRogueMagicQueryScRsp),
        .CmdGetHeartDialInfoCsReq => try session.send_empty(.CmdGetHeartDialInfoScRsp),
        .CmdGetVideoVersionKeyCsReq => try onGetVideoVersionKey(session),
        .CmdHeliobusActivityDataCsReq => try session.send_empty(.CmdHeliobusActivityDataScRsp),
        .CmdGetAetherDivideInfoCsReq => try session.send_empty(.CmdGetAetherDivideInfoScRsp),
        .CmdGetPamSkinDataCsReq => try session.send_empty(.CmdGetPamSkinDataScRsp),
        .CmdCycleScoreRewardGetDataCsReq => try session.send(.CmdCycleScoreRewardGetDataScRsp, wire.CycleScoreRewardGetDataScRsp{ .GAPDBIBJBAG = cycleScoreData() }),
        .CmdPixAirGetDataCsReq => try session.send(.CmdPixAirGetDataScRsp, wire.PixAirGetDataScRsp{ .retcode = 9 }),
        .CmdGetLevelRewardTakenListCsReq => try session.send_empty(.CmdGetLevelRewardTakenListScRsp),
        .CmdCommonRogueQueryCsReq => try onCommonRogueQuery(session),
        else => return false,
    }
    log.info("initialization request {d} ({s}): reply queued", .{ try ids.toWire(cmd), @tagName(cmd) });
    return true;
}

fn onCommonRogueQuery(session: *Session) !void {
    var reply = wire.CommonRogueQueryScRsp.init(session.allocator);
    defer reply.deinit();
    try reply.OKBMHHFOEMO.append(.{ .payload = .{ .aBPOOCOOKCF = .{} } });
    try session.send(.CmdCommonRogueQueryScRsp, reply);
}

// An empty list cannot complete a single-mode Career promise. Echo a minimal
// record for each requested mode, with activity ID 0 and no gameplay oneof.
pub fn onGetMatchPlayData(session: *Session, packet: *const Packet, allocator: std.mem.Allocator) !void {
    var req = try packet.getProto(wire.GetMatchPlayDataCsReq, allocator);
    defer req.deinit();
    var rsp = wire.GetMatchPlayDataRsp.init(allocator);
    defer rsp.deinit();
    for (req.play_type_list.items) |play_type| {
        // Same-version FJPMJPEKLJL has only values 0..10.
        if (@intFromEnum(play_type) > 10) return error.UnadaptedRequest;
        try rsp.data_list.append(.{ .play_type = play_type });
    }
    try session.send(.CmdGetMatchPlayDataRsp, rsp);
}

pub fn onGridFightGetData(session: *Session) !void {
    try @import("grid_fight.zig").onGetData(session);
}

pub fn onGetVideoVersionKey(session: *Session) !void {
    const keys = if (session.game_config_cache.video_version_keys) |*value| value else return error.MissingVideoVersionKeyConfig;
    var rsp = try keys.makeReply(session.allocator);
    defer rsp.deinit();
    try session.send(.CmdGetVideoVersionKeyScRsp, rsp);
    log.info("video key reply27: video={d} loop_cg={d}", .{ rsp.video_keys.items.len, rsp.loop_cg_keys.items.len });
}
