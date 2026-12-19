const std = @import("std");
const protocol = @import("protocol");
const Session = @import("../Session.zig");
const Packet = @import("../Packet.zig");
const Data = @import("../data.zig");

const SceneManager = @import("../manager/scene_mgr.zig");
const LineupManager = @import("../manager/lineup_mgr.zig");
const ChallengeManager = @import("../manager/challenge_mgr.zig");
const ConfigManager = @import("../manager/config_mgr.zig");
const Logic = @import("../utils/logic.zig");
const Scene = @import("scene.zig");

const ArrayList = std.ArrayList;
const Allocator = std.mem.Allocator;
const CmdID = protocol.CmdID;

const challenge_config = &ConfigManager.global_game_config_cache.challenge_maze_config;
const challenge_tierce = &ConfigManager.global_game_config_cache.challenge_tierce_config;
const peak_group = &ConfigManager.global_game_config_cache.challenge_peak_group_config;
const peak_boss = &ConfigManager.global_game_config_cache.challenge_peak_boss_config;

pub fn onGetChallenge(session: *Session, _: *const Packet, allocator: Allocator) !void {
    var rsp = protocol.client.GetChallengeScRsp.init(allocator);
    defer rsp.deinit();

    try rsp.max_level_list.ensureTotalCapacity(challenge_config.challenge_config.items.len);
    try rsp.challenge_list.ensureTotalCapacity(challenge_config.challenge_config.items.len);
    for (challenge_config.challenge_config.items) |entry| {
        try protocol.client.challenge.appendSimulated(&rsp, entry.id);
    }

    try session.send(CmdID.CmdGetChallengeScRsp, rsp);
}
pub fn onGetChallengeGroupStatistics(session: *Session, packet: *const Packet, allocator: Allocator) !void {
    const req = try packet.getProto(protocol.client.GetChallengeGroupStatisticsCsReq, allocator);
    defer req.deinit();
    const rsp = protocol.client.GetChallengeGroupStatisticsScRsp{
        .retcode = 0,
        .group_id = req.group_id,
    };
    try session.send(CmdID.CmdGetChallengeGroupStatisticsScRsp, rsp);
}
fn returnToOrdinaryScene(session: *Session, allocator: Allocator) !void {
    var relocation = try Scene.prepareRelocation(session, allocator, session.scene_state);
    defer relocation.deinit();
    try session.send(CmdID.CmdQuitBattleScNotify, protocol.client.challenge.QuitBattleScNotify{});
    try Scene.publishRelocation(session, &relocation);
}

pub fn onLeaveChallenge(session: *Session, _: *const Packet, allocator: Allocator) !void {
    try returnToOrdinaryScene(session, allocator);
    try session.send(CmdID.CmdLeaveChallengeScRsp, protocol.client.challenge.LeaveChallengeScRsp{});
}
pub fn onLeaveChallengePeak(session: *Session, packet: *const Packet, allocator: Allocator) !void {
    const req = try packet.getProto(protocol.client.challenge.LeaveChallengePeakCsReq, allocator);
    defer req.deinit();
    try returnToOrdinaryScene(session, allocator);
    try session.send(CmdID.CmdLeaveChallengePeakScRsp, protocol.client.challenge.LeaveChallengePeakScRsp{});
}
pub fn onLeaveChallengeTierce(session: *Session, packet: *const Packet, allocator: Allocator) !void {
    const req = try packet.getProto(protocol.client.challenge.LeaveChallengeTierceCsReq, allocator);
    defer req.deinit();
    try returnToOrdinaryScene(session, allocator);
    try session.send(CmdID.CmdLeaveChallengeTierceScRsp, protocol.client.challenge.LeaveChallengeTierceScRsp{});
}
pub fn onGetCurChallengeScRsp(session: *Session, _: *const Packet, allocator: Allocator) !void {
    // An inactive query must not execute the state-changing source builders.
    if (!Logic.Challenge().ChallengeMode()) {
        var empty = protocol.client.GetCurChallengeScRsp.init(allocator);
        defer empty.deinit();
        try session.send(CmdID.CmdGetCurChallengeScRsp, empty);
        return;
    }

    var source_arena = std.heap.ArenaAllocator.init(allocator);
    defer source_arena.deinit();
    const source_allocator = source_arena.allocator();
    var lineup_manager = LineupManager.ChallengeLineupManager.init(source_allocator);
    const lineup_info = try lineup_manager.createLineup(Logic.Challenge().GetAvatarIDs());
    var challenge_manager = ChallengeManager.ChallengeManager.init(source_allocator);
    const cur_challenge_info = try challenge_manager.createChallenge(
        Logic.Challenge().GetChallengeID(),
        Logic.Challenge().GetChallengeBuffID(),
    );
    var rsp = try protocol.client.cur_challenge.response(allocator, cur_challenge_info, &.{lineup_info});
    defer rsp.deinit();
    Logic.Challenge().GetCurChallengeStatus();
    try session.send(CmdID.CmdGetCurChallengeScRsp, rsp);
}

pub fn onStartChallenge(session: *Session, packet: *const Packet, allocator: Allocator) !void {
    const current = protocol.client.challenge;
    const req = try packet.getProto(current.StartChallengeCsReq, allocator);
    defer req.deinit();
    const first = Logic.CustomMode().FirstNode();
    var avatars = try @import("protocol").client.challenge.selectedLineup(req, allocator, first);
    defer avatars.deinit();
    const custom = Logic.CustomMode().CustomMode();
    const challenge_id = if (custom) Logic.CustomMode().GetCustomChallengeID() else req.challenge_id;
    const buff_id = if (custom) Logic.CustomMode().GetCustomBuffID() else try @import("protocol").client.challenge.selectedBuff(req, challenge_id, first);
    try ChallengeManager.ChallengeManager.validateChallengeScene(challenge_id, first);

    Logic.Challenge().resetChallengeState();
    errdefer Logic.Challenge().resetChallengeState();
    Logic.Challenge().SetChallengeID(challenge_id);
    Logic.Challenge().SetChallengeBuffID(buff_id);
    try Logic.Challenge().AddAvatar(avatars.items);
    var source_arena = std.heap.ArenaAllocator.init(allocator);
    defer source_arena.deinit();
    const source_allocator = source_arena.allocator();
    var lineup_manager = LineupManager.ChallengeLineupManager.init(source_allocator);
    const lineup_info = try lineup_manager.createLineup(Logic.Challenge().GetAvatarIDs());
    var challenge_manager = ChallengeManager.ChallengeManager.init(source_allocator);
    const cur_challenge_info = try challenge_manager.createChallenge(challenge_id, buff_id);
    const ids = Logic.Challenge().GetSceneIDs();
    var scene_manager = SceneManager.ChallengeSceneManager.init(source_allocator);
    const scene_info = try scene_manager.createScene(Logic.Challenge().GetAvatarIDs(), ids[0], ids[1], ids[2], ids[3], ids[4], ids[5], ids[6]);
    var messages = try current.startMessages(allocator, scene_info, lineup_info, cur_challenge_info, SceneManager.ChallengeSceneManager.getAnchorMotion(scene_info.entry_id));
    defer messages.deinit();
    // Ordinary Challenge retains the original response-before-relocation ordering.
    try session.send(CmdID.CmdStartChallengeScRsp, messages.response);
    for (messages.moves.items) |move| try session.send(CmdID.CmdSceneEntityMoveScNotify, move);
    Logic.Challenge().SetChallenge();
}
pub fn onTakeChallengeReward(session: *Session, packet: *const Packet, allocator: Allocator) !void {
    const current = protocol.client.challenge;
    const req = try packet.getProto(current.TakeChallengeRewardCsReq, allocator);
    defer req.deinit();
    var rsp = current.TakeChallengeRewardScRsp.init(allocator);
    defer rsp.deinit();
    rsp.group_id = req.group_id;
    // The client dereferences each reward's ItemList even when it has no items.
    // Reserve before constructing the owned child, so append cannot leak it.
    try rsp.taken_reward_list.ensureUnusedCapacity(1);
    rsp.taken_reward_list.appendAssumeCapacity(.{
        .star_count = if (req.group_id > 2000) 12 else 36,
        .reward = protocol.client.ItemList.init(allocator),
    });
    try session.send(CmdID.CmdTakeChallengeRewardScRsp, rsp);
}

pub fn onGetCurChallengePeak(session: *Session, _: *const Packet, allocator: Allocator) !void {
    const rsp = protocol.schema.CIDMLLEGNNN.init(allocator);
    defer rsp.deinit();
    try session.send(CmdID.CmdGetCurChallengePeakScRsp, rsp);
}
pub fn onGetChallengeTierceController(session: *Session, _: *const Packet, allocator: Allocator) !void {
    const rsp = protocol.schema.LPIHJBELIBN.init(allocator);
    defer rsp.deinit();
    try session.send(CmdID.CmdGetChallengeTierceControllerScRsp, rsp);
}
pub fn onReStartChallengePeak(session: *Session, packet: *const Packet, allocator: Allocator) !void {
    const req = try packet.getProto(protocol.client.challenge.ReStartChallengePeakCsReq, allocator);
    defer req.deinit();
    try session.send(CmdID.CmdReStartChallengePeakScRsp, protocol.client.challenge.ReStartChallengePeakScRsp{});
}
pub fn onSetChallengePeakMobLineupAvatar(session: *Session, packet: *const Packet, allocator: Allocator) !void {
    const current = protocol.client.challenge;
    const req = try packet.getProto(current.SetChallengePeakMobLineupAvatarCsReq, allocator);
    defer req.deinit();
    var notify = try current.peakLineupUpdate(allocator, req);
    defer notify.deinit();
    for (req.lineup_list.items) |lineup| {
        try Logic.Challenge().SavePeakLineup(lineup.peak_id, lineup.peak_avatar_id_list.items);
    }
    try session.send(CmdID.CmdChallengePeakGroupDataUpdateScNotify, notify);
    try session.send(CmdID.CmdSetChallengePeakMobLineupAvatarScRsp, current.SetChallengePeakMobLineupAvatarScRsp{});
}
pub fn onStartChallengePeak(session: *Session, packet: *const Packet, allocator: Allocator) !void {
    const current = protocol.client.challenge;
    const req = try packet.getProto(current.StartChallengePeakCsReq, allocator);
    defer req.deinit();
    // A repeated entry must not append to the previous stage's active avatars/blessings.
    Logic.Challenge().resetChallengeState();
    errdefer Logic.Challenge().resetChallengeState();
    if (req.peak_avatar_id_list.items.len != 0) {
        Logic.Challenge().SetPeakBoss(true);
        try Logic.Challenge().AddAvatar(req.peak_avatar_id_list.items);
    } else {
        Logic.Challenge().SetPeakBoss(false);
        try Logic.Challenge().LoadPeakLineup(req.peak_id);
    }
    if (Logic.Challenge().GetAvatarIDs().items.len == 0) return error.EmptyChallengeLineup;
    var source_arena = std.heap.ArenaAllocator.init(allocator);
    defer source_arena.deinit();
    const source_allocator = source_arena.allocator();
    var challenge_manager = ChallengeManager.ChallengeManager.init(source_allocator);
    try challenge_manager.createChallengePeak(req.peak_id, req.DOIBANHCIIN);
    var lineup_manager = LineupManager.ChallengeLineupManager.init(source_allocator);
    const lineup_info = try lineup_manager.createPeakLineup(Logic.Challenge().GetAvatarIDs());
    const ids = Logic.Challenge().GetPeakSceneIDs();
    var scene_manager = SceneManager.ChallengeSceneManager.init(source_allocator);
    const scene_info = try scene_manager.createPeakScene(Logic.Challenge().GetAvatarIDs(), ids[0], ids[1], ids[2], ids[3], ids[4], ids[5]);
    var messages = try current.peakStartMessages(allocator, scene_info, lineup_info, SceneManager.ChallengeSceneManager.getAnchorMotion(scene_info.entry_id));
    defer messages.deinit();
    try session.send(CmdID.CmdEnterSceneByServerScNotify, messages.notify);
    for (messages.moves.items) |move| try session.send(CmdID.CmdSceneEntityMoveScNotify, move);
    try session.send(CmdID.CmdStartChallengePeakScRsp, messages.response);
    Logic.Challenge().SetChallenge();
}
pub fn onSetChallengePeakBossHardMode(session: *Session, packet: *const Packet, allocator: Allocator) !void {
    const req = try packet.getProto(protocol.client.challenge.SetChallengePeakBossHardModeCsReq, allocator);
    defer req.deinit();
    var rsp = protocol.client.challenge.SetChallengePeakBossHardModeScRsp.init(allocator);
    defer rsp.deinit();
    rsp.retcode = 0;
    rsp.is_hard_mode = req.is_hard_mode;
    rsp.peak_group_id = req.peak_group_id;
    Logic.Challenge().SetChallengePeakHard(req.is_hard_mode);
    try session.send(CmdID.CmdSetChallengePeakBossHardModeScRsp, rsp);
}
pub fn onGetFriendBattleRecordDetail(session: *Session, packet: *const Packet, allocator: Allocator) !void {
    const current = protocol.client.friend_record;
    const req = try packet.getProto(current.GetFriendBattleRecordDetailCsReq, allocator);
    defer req.deinit();
    var rsp = current.GetFriendBattleRecordDetailScRsp.init(allocator);
    defer rsp.deinit();
    rsp.uid = req.uid;

    const BossType = @TypeOf(peak_boss.challenge_peak_boss_config.items[0]);
    var boss_map = std.AutoHashMap(u32, *const BossType).init(allocator);
    defer boss_map.deinit();
    for (peak_boss.challenge_peak_boss_config.items) |*boss| try boss_map.put(boss.id, boss);
    for (peak_group.challenge_peak_group.items) |group| {
        if (boss_map.get(group.boss_level_id)) |boss| {
            if (boss.buff_list.items.len == 0) return error.MissingChallengePeakBuffConfig;
            try current.appendPeakRecord(&rsp, group.id, group.boss_level_id, boss.buff_list.items[0]);
        }
    }
    try session.send(CmdID.CmdGetFriendBattleRecordDetailScRsp, rsp);
}
pub fn onStartChallengeTierce(session: *Session, packet: *const Packet, allocator: Allocator) !void {
    const current = protocol.client.challenge;
    var source_arena = std.heap.ArenaAllocator.init(allocator);
    defer source_arena.deinit();
    const source_allocator = source_arena.allocator();
    // Arena also owns partial nested request allocations on decode errors.
    const req = try packet.getProto(current.StartChallengeTierceCsReq, source_allocator);
    try protocol.client.challenge.validateStartChallengeTierce(req);
    try ChallengeManager.ChallengeManager.validateTierceScene(req.challenge_id, req.stage_index);
    var ids = ArrayList(u32).init(source_allocator);
    var buff_id: u32 = 0;
    if (req.is_single_stage) {
        const selected = try Logic.Challenge().GetStageSelection(req.challenge_id, req.stage_index);
        try ids.appendSlice(selected.ids);
        buff_id = selected.buff_id;
    } else {
        const selected = req.stage_info_list.items[req.stage_index];
        for (selected.lineup.items) |avatar| try ids.append(avatar.id);
        buff_id = selected.buff_id;
    }
    for (ids.items) |id| {
        if (!ConfigManager.GameConfig.isOwnedAvatar(id, session.game_config_cache.game_config.avatar_config.items, Data.AllAvatars)) return error.MissingChallengeAvatarConfig;
    }
    if (!req.is_single_stage) try Logic.Challenge().SaveStageInfoList(req.challenge_id, req.stage_info_list);
    Logic.Challenge().resetChallengeState();
    errdefer Logic.Challenge().resetChallengeState();
    Logic.Challenge().SetChallengeID(req.challenge_id);
    Logic.Challenge().SetChallengeBuffID(buff_id);
    try Logic.Challenge().AddAvatar(ids.items);
    var lineup_manager = LineupManager.ChallengeLineupManager.init(source_allocator);
    const lineup_info = try lineup_manager.createLineup(Logic.Challenge().GetAvatarIDs());
    var challenge_manager = ChallengeManager.ChallengeManager.init(source_allocator);
    _ = try challenge_manager.createChallengeTierce(req.challenge_id, req.is_single_stage, req.stage_index, buff_id, lineup_info);
    const scene_ids = Logic.Challenge().GetSceneIDs();
    var scene_manager = SceneManager.ChallengeSceneManager.init(source_allocator);
    const scene_info = try scene_manager.createScene(Logic.Challenge().GetAvatarIDs(), scene_ids[0], scene_ids[1], scene_ids[2], scene_ids[3], scene_ids[4], scene_ids[5], scene_ids[6]);
    var messages = try current.tierceStartMessages(allocator, req, scene_info, lineup_info, SceneManager.ChallengeSceneManager.getAnchorMotion(scene_info.entry_id));
    defer messages.deinit();
    // Publish scene-bearing response first, matching ordinary StartChallenge.
    try session.send(CmdID.CmdStartChallengeTierceScRsp, messages.response);
    for (messages.moves.items) |move| try session.send(CmdID.CmdSceneEntityMoveScNotify, move);
    Logic.Challenge().SetChallenge();
}

pub fn onSetChallengeTierceLineup(session: *Session, packet: *const Packet, allocator: Allocator) !void {
    const current = protocol.client.challenge;
    var request_arena = std.heap.ArenaAllocator.init(allocator);
    defer request_arena.deinit();
    // Also release nested decode allocations when the body is malformed.
    const req = try packet.getProto(current.SetChallengeTierceLineupCsReq, request_arena.allocator());
    try protocol.client.challenge.validateSetChallengeTierceLineup(req);
    // Preserve the original local save-before-ack policy; no scene transition.
    try Logic.Challenge().SaveStageInfoList(req.challenge_id, req.stage_info_list);
    try session.send(CmdID.CmdSetChallengeTierceLineupScRsp, current.SetChallengeTierceLineupScRsp{});
}
