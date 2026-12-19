const std = @import("std");
const protocol = @import("protocol");
const Session = @import("../Session.zig");
const Packet = @import("../Packet.zig");

const ConfigManager = @import("../manager/config_mgr.zig");

const ArrayList = std.ArrayList;
const Allocator = std.mem.Allocator;
const CmdID = protocol.CmdID;
const wire = protocol.client;
// Keep the simulator numeric status 2; the target enum business name is unconfirmed.
const simulated_tutorial_status: wire.HHJGMFEALEB = @enumFromInt(2);

pub fn onGetMissionData(session: *Session, _: *const Packet, allocator: Allocator) !void {
    const completion = if (session.game_config_cache.mission_completion) |*value| value else return error.MissingMissionCompletionConfig;
    var source_arena = std.heap.ArenaAllocator.init(allocator);
    defer source_arena.deinit();
    var main_ids = ArrayList(u32).init(source_arena.allocator());
    for (session.game_config_cache.main_mission_config.main_mission_config.items) |row| try main_ids.append(row.main_mission_id);
    var rsp = try wire.mission_status.dataReply(allocator, main_ids.items, completion.finished_sub_mission_ids.items);
    defer rsp.deinit();
    try session.send(CmdID.CmdGetMissionDataScRsp, rsp);
    std.log.scoped(.mission).info("login mission data1225: completed main={d} sub={d}", .{ main_ids.items.len, completion.finished_sub_mission_ids.items.len });
}

pub fn onGetMissionStatus(session: *Session, packet: *const Packet, allocator: Allocator) !void {
    var source_arena = std.heap.ArenaAllocator.init(allocator);
    defer source_arena.deinit();
    const source_allocator = source_arena.allocator();
    const req = try packet.getProto(wire.GetMissionStatusCsReq, source_allocator);
    var completed_main_ids = ArrayList(u32).init(source_allocator);
    const main_mission_config = &ConfigManager.global_game_config_cache.main_mission_config;
    // Preserve the simulator policy: all configured main missions are complete.
    for (main_mission_config.main_mission_config.items) |row| {
        try completed_main_ids.append(row.main_mission_id);
    }
    var rsp = try wire.mission_status.reply(allocator, req.sub_mission_id_list.items, completed_main_ids.items);
    defer rsp.deinit();
    try session.send(CmdID.CmdGetMissionStatusScRsp, rsp);
}

pub fn onGetTutorialGuideStatus(session: *Session, _: *const Packet, allocator: Allocator) !void {
    var rsp = wire.GetTutorialGuideScRsp.init(allocator);
    defer rsp.deinit();
    const tutorial_guide_config = &ConfigManager.global_game_config_cache.tutorial_guide_config;
    rsp.retcode = 0;
    for (tutorial_guide_config.tutorial_guide_config.items) |guideConf| {
        try rsp.tutorial_guide_list.append(wire.TutorialGuide{ .id = guideConf.guide_group_id, .status = simulated_tutorial_status });
    }

    try session.send(CmdID.CmdGetTutorialGuideScRsp, rsp);
}

pub fn onGetTutorialStatus(session: *Session, _: *const Packet, allocator: Allocator) !void {
    // This query runs in the Game loading context, before ActivityStartHint can enqueue.
    try @import("misc.zig").sendClientBootstrap(session, allocator);
    var rsp = wire.GetTutorialScRsp.init(allocator);
    defer rsp.deinit();
    const tutorial_guide_config = &ConfigManager.global_game_config_cache.tutorial_config;
    rsp.retcode = 0;
    for (tutorial_guide_config.tutorial_config.items) |tutorialConf| {
        try rsp.tutorial_list.append(wire.Tutorial{ .id = tutorialConf.tutorial_id, .status = simulated_tutorial_status });
    }
    try session.send(CmdID.CmdGetTutorialScRsp, rsp);
}
pub fn onFinishTalkMission(session: *Session, packet: *const Packet, allocator: Allocator) !void {
    const req = try packet.getProto(protocol.client.FinishTalkMissionCsReq, allocator);
    defer req.deinit();

    var rsp = protocol.client.FinishTalkMissionScRsp.init(allocator);
    rsp.sub_mission_id = req.sub_mission_id;
    rsp.custom_value_list = req.custom_value_list;
    rsp.talk_str = req.talk_str;
    rsp.retcode = 0;
    try session.send(CmdID.CmdFinishTalkMissionScRsp, rsp);
}
pub fn onGetQuestData(session: *Session, _: *const Packet, allocator: Allocator) !void {
    var source_arena = std.heap.ArenaAllocator.init(allocator);
    defer source_arena.deinit();
    const source_allocator = source_arena.allocator();
    var quests = ArrayList(protocol.Quest).init(source_allocator);
    const quest_config = &ConfigManager.global_game_config_cache.quest_config;
    for (quest_config.quest_config.items) |row| {
        var entry = protocol.Quest.init(source_allocator);
        entry.id = row.quest_id;
        entry.progress = 200;
        // Preserve the simulator's numeric policy; target enum names stay recovered.
        entry.status = @enumFromInt(switch (row.quest_id) {
            2200503, 2200504, 2200505, 2200506 => @as(i32, 2),
            else => @as(i32, 3),
        });
        try quests.append(entry);
    }
    var rsp = try wire.quest.reply(allocator, quests.items);
    defer rsp.deinit();
    try session.send(CmdID.CmdGetQuestDataScRsp, rsp);
}
// This simulator acknowledges unlocks; it does not consume the request fields.
pub fn onUnlockTutorialGuide(session: *Session, _: *const Packet, allocator: Allocator) !void {
    const rsp = wire.UnlockTutorialGuideScRsp.init(allocator);
    try session.send(CmdID.CmdUnlockTutorialGuideScRsp, rsp);
}
// This simulator acknowledges unlocks; it does not consume the request fields.
pub fn onUnlockTutorial(session: *Session, _: *const Packet, allocator: Allocator) !void {
    const rsp = wire.UnlockTutorialScRsp.init(allocator);
    try session.send(CmdID.CmdUnlockTutorialScRsp, rsp);
}

pub fn onUpdateTrackMainMission(_: *Session, packet: *const Packet, allocator: Allocator) !void {
    const req = try packet.getProto(wire.scene_requests.UpdateTrackMainMissionCsReq, allocator);
    defer req.deinit();
    // Tracking is already applied locally; the simulator has no authoritative mission state.
    // The request identity is proven, but response1240 is only a candidate, so send no guessed ack.
}
