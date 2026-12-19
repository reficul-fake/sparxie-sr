const std = @import("std");
const protocol = @import("protocol");
const Session = @import("../Session.zig");
const Packet = @import("../Packet.zig");
const LineupManager = @import("../manager/lineup_mgr.zig");
const SceneManager = @import("../manager/scene_mgr.zig");
const ConfigManager = @import("../manager/config_mgr.zig");
const Logic = @import("../utils/logic.zig");

const ArrayList = std.ArrayList;
const Allocator = std.mem.Allocator;
const CmdID = protocol.CmdID;

const log = std.log.scoped(.scene_service);

const entrance_config = &ConfigManager.global_game_config_cache.map_entrance_config;
const res_config = &ConfigManager.global_game_config_cache.res_config;

const SceneState = @import("../SceneState.zig");
const Entry = @import("../LineupState.zig").Entry;
pub const Relocation = struct {
    state: SceneState,
    notify: protocol.client.scene.EnterSceneByServerScNotify,
    pub fn deinit(self: *@This()) void {
        self.notify.deinit();
    }
};

fn ordinaryLineup(session: *const Session, allocator: Allocator) !Entry {
    if (session.lineup_state.regular()) |entry| return entry.*;
    var manager = LineupManager.LineupManager.init(allocator);
    var baseline = try manager.createLineup();
    defer baseline.deinit();
    if (session.game_config_cache.game_config.active_lineup == null) baseline.leader_slot = session.scene_state.leader_slot;
    return Entry.fromOrdinaryLineup(baseline);
}

// Temporary builders stay in this arena; the returned wire message owns its lists.
pub fn prepareRelocation(session: *const Session, allocator: Allocator, destination: SceneState) !Relocation {
    var source_arena = std.heap.ArenaAllocator.init(allocator);
    defer source_arena.deinit();
    const a = source_arena.allocator();
    const entry = try ordinaryLineup(session, a);
    const lineup = try entry.toWire(a, session.game_config_cache.game_config.avatarProfile());
    var manager = SceneManager.SceneManager.init(a);
    const source = try manager.createSceneWithLineup(destination.plane_id, destination.scene_identifier.floor_id, destination.entry_id, destination.teleport_id, &entry);
    var next = destination;
    next.leader_slot = entry.leader_slot;
    next.leader_entity_id = entry.leaderEntityId();
    next.bind(source);
    var notify = try protocol.client.scene.notify(allocator, source, lineup);
    errdefer notify.deinit();
    next.project(&notify.scene.?);
    session.scene_monsters.project(next, &notify.scene.?);
    return .{ .state = next, .notify = notify };
}

// A normal-world relocation publishes the snapshot before switching runtime modes.
pub fn publishRelocation(session: *Session, relocation: *const Relocation) !void {
    try session.send(CmdID.CmdEnterSceneByServerScNotify, relocation.notify);
    session.commitScene(relocation.state);
    Logic.Challenge().resetChallengeState();
}

pub fn onGroupStateChange(session: *Session, packet: *const Packet, allocator: Allocator) !void {
    const wire = protocol.client.scene_requests;
    var req = try packet.getProto(wire.GroupStateChangeCsReq, allocator);
    defer req.deinit();
    const info = req.group_state_info orelse return error.MissingGroupStateInfo;
    // The native callback checks group, entry, previous and target state before
    // setting RequestGroupStateChange complete. Empty success leaves it waiting.
    try session.send(.CmdGroupStateChangeScRsp, wire.GroupStateChangeScRsp{ .group_state_info = info });
    log.info("group state acknowledged: entry={d} group={d} {d}->{d}", .{ info.entry_id, info.group_id, info.previous_state, info.group_state });
}

pub fn onGetCurSceneInfo(session: *Session, _: *const Packet, allocator: Allocator) !void {
    // The legacy builder aliases grouped entities into its flat list. This arena owns both.
    var source_arena = std.heap.ArenaAllocator.init(allocator);
    defer source_arena.deinit();
    var scene_manager = SceneManager.SceneManager.init(source_arena.allocator());
    // Queries project the selected party; relocations explicitly restore the regular one.
    const entry = if (session.lineup_state.current()) |selected| selected.* else try ordinaryLineup(session, source_arena.allocator());
    var next = session.scene_state;
    next.leader_slot = entry.leader_slot;
    next.leader_entity_id = entry.leaderEntityId();
    const scene_info = try scene_manager.createSceneWithLineup(next.plane_id, next.scene_identifier.floor_id, next.entry_id, next.teleport_id, &entry);
    next.bind(scene_info);
    var rsp = try protocol.client.scene.query(allocator, scene_info);
    defer rsp.deinit();
    next.project(&rsp.scene.?);
    session.scene_monsters.project(next, &rsp.scene.?);
    try session.send(CmdID.CmdGetCurSceneInfoScRsp, rsp);
    session.scene_state = next;
}
pub fn onSceneEntityMove(session: *Session, packet: *const Packet, allocator: Allocator) !void {
    // Partial decodes and nested motion allocations belong to this request arena.
    var arena = std.heap.ArenaAllocator.init(allocator);
    defer arena.deinit();
    const req = try packet.getProto(protocol.client.scene_requests.SceneEntityMoveCsReq, arena.allocator());
    // Borrow the list until synchronous encoding finishes; the arena owns its storage.
    try session.send(CmdID.CmdSceneEntityMoveScRsp, protocol.client.scene_requests.SceneEntityMoveScRsp{
        .entity_motion_list = req.entity_motion_list,
    });
    // Commit only after the response was encoded and queued successfully.
    if (session.scene_state.active and !Logic.Challenge().ChallengeMode()) {
        for (req.entity_motion_list.items) |entity| {
            _ = session.scene_state.record(entity);
        }
    }
}

pub fn onEnterScene(session: *Session, packet: *const Packet, allocator: Allocator) !void {
    var request_arena = std.heap.ArenaAllocator.init(allocator);
    defer request_arena.deinit();
    const req = try packet.getProto(protocol.client.EnterSceneCsReq, request_arena.allocator());
    const identifier = req.scene_identifier orelse return error.MissingSceneIdentifier;
    const plane_id = for (session.game_config_cache.map_entrance_config.map_entrance_config.items) |entrance| {
        if (entrance.id == req.entry_id) break entrance.plane_id;
    } else return error.InvalidSceneEntry;
    var relocation = prepareRelocation(session, allocator, .{
        .plane_id = plane_id,
        .entry_id = req.entry_id,
        .teleport_id = req.teleport_id,
        .scene_identifier = identifier,
    }) catch |err| {
        log.err("scene entry failed: entry={d} plane={d} floor={d} teleport={d}: {s}", .{ req.entry_id, plane_id, identifier.floor_id, req.teleport_id, @errorName(err) });
        return err;
    };
    defer relocation.deinit();
    try session.send(CmdID.CmdEnterSceneScRsp, protocol.client.EnterSceneScRsp{
        .scene_identifier = identifier,
        .is_over_map = true,
        .is_close_map = req.is_close_map,
    });
    try publishRelocation(session, &relocation);
}
pub fn onSceneUpdatePositionVersion(session: *Session, packet: *const Packet, allocator: Allocator) !void {
    const req = try packet.getProto(protocol.client.scene_requests.SceneUpdatePositionVersionNotify, allocator);
    defer req.deinit();
    // Notification only: retain the client version for subsequent scene queries.
    session.scene_state.client_pos_version = req.version;
}

pub fn onGetSceneMapInfo(session: *Session, packet: *const Packet, allocator: Allocator) !void {
    var arena = std.heap.ArenaAllocator.init(allocator);
    defer arena.deinit();
    const req = try packet.getProto(protocol.client.scene_requests.GetMazeInfoCsReq, arena.allocator());
    if (req.scene_identifiers.items.len == 0) {
        var empty = protocol.client.scene_requests.GetSceneMapInfoScRsp.init(allocator);
        defer empty.deinit();
        try session.send(CmdID.CmdGetSceneMapInfoScRsp, empty);
        return;
    }
    var rsp = try protocol.client.scene_requests.mapReply(allocator, req.scene_identifiers.items, res_config.scene_config.items);
    defer rsp.deinit();
    try session.send(CmdID.CmdGetSceneMapInfoScRsp, rsp);
}

pub fn onGetUnlockTeleport(session: *Session, packet: *const Packet, allocator: Allocator) !void {
    var arena = std.heap.ArenaAllocator.init(allocator);
    defer arena.deinit();
    _ = try packet.getProto(protocol.client.scene_requests.GetUnlockTeleportCsReq, arena.allocator());
    var rsp = try protocol.client.scene_requests.unlockReply(allocator, res_config.scene_config.items);
    defer rsp.deinit();
    try session.send(CmdID.CmdGetUnlockTeleportScRsp, rsp);
}
pub fn onEnterSection(session: *Session, packet: *const Packet, allocator: Allocator) !void {
    _ = session;
    const req = try packet.getProto(protocol.client.scene_requests.EnterSectionCsReq, allocator);
    defer req.deinit();

    // The recovered sender returns void; no response pairing has been established.
    log.debug("EnterSection args: JEHBHEOHGLN={d} AAGAKAIKGCM={d}", .{ req.JEHBHEOHGLN, req.AAGAKAIKGCM });
}

pub fn onGetEnteredScene(session: *Session, _: *const Packet, allocator: Allocator) !void {
    var floor_ids = std.ArrayList(u32).init(allocator);
    defer floor_ids.deinit();
    // Preserve the existing entrance enumeration policy; plane roles are unconfirmed.
    for (entrance_config.map_entrance_config.items) |entrance| try floor_ids.append(entrance.floor_id);
    var rsp = try protocol.client.entered_scene.queryReply(allocator, floor_ids.items);
    defer rsp.deinit();
    var noti = try protocol.client.entered_scene.changeNotify(allocator, floor_ids.items);
    defer noti.deinit();
    try session.send(CmdID.CmdEnteredSceneChangeScNotify, noti);
    try session.send(CmdID.CmdGetEnteredSceneScRsp, rsp);
}

pub fn onSceneEntityTeleport(session: *Session, packet: *const Packet, allocator: Allocator) !void {
    var arena = std.heap.ArenaAllocator.init(allocator);
    defer arena.deinit();
    const req = try packet.getProto(protocol.client.scene_requests.SceneEntityTeleportCsReq, arena.allocator());
    // Borrow until synchronous encoding completes. Preserve the existing motion echo and version0.
    // entry_id is not a position version and must not be copied to response tag9.
    try session.send(CmdID.CmdSceneEntityTeleportScRsp, protocol.client.scene_requests.SceneEntityTeleportScRsp{
        .entity_motion = req.entity_motion,
    });
    if (req.entry_id == session.scene_state.entry_id and session.scene_state.active and !Logic.Challenge().ChallengeMode()) {
        if (req.entity_motion) |entity| {
            if (session.scene_state.record(entity)) {
                // Match the existing version0 teleport response, not the scene entry ID.
                session.scene_state.client_pos_version = 0;
            }
        }
    }
}

pub fn onGetFirstTalkNpc(session: *Session, packet: *const Packet, allocator: Allocator) !void {
    var rsp = try protocol.client.queries.firstTalkQuery(allocator, packet.body);
    defer rsp.deinit();
    try session.send(CmdID.CmdGetFirstTalkNpcScRsp, rsp);
}

pub fn onGetFirstTalkByPerformanceNp(session: *Session, packet: *const Packet, allocator: Allocator) !void {
    var arena = std.heap.ArenaAllocator.init(allocator);
    defer arena.deinit();
    const req = try packet.getProto(protocol.client.scene_requests.GetFirstTalkByPerformanceNpcCsReq, arena.allocator());
    var rsp = try protocol.client.scene_requests.performanceReply(allocator, req.performance_id_list.items);
    defer rsp.deinit();
    try session.send(CmdID.CmdGetFirstTalkByPerformanceNpcScRsp, rsp);
}

pub fn onGetNpcTakenReward(session: *Session, packet: *const Packet, allocator: Allocator) !void {
    const req = try packet.getProto(protocol.client.npc_reward.GetNpcTakenRewardCsReq, allocator);
    defer req.deinit();

    var rsp = protocol.client.npc_reward.GetNpcTakenRewardScRsp.init(allocator);
    defer rsp.deinit();
    const EventList = [_]u32{ 2136, 2134 };
    rsp.retcode = 0;
    rsp.npc_id = req.npc_id;
    try rsp.talk_event_list.appendSlice(&EventList);
    try session.send(CmdID.CmdGetNpcTakenRewardScRsp, rsp);
}
pub fn onUpdateGroupProperty(session: *Session, packet: *const Packet, allocator: Allocator) !void {
    var rsp = try protocol.client.simple_action.groupQuery(allocator, packet.body);
    defer rsp.deinit();
    try session.send(CmdID.CmdUpdateGroupPropertyScRsp, rsp);
}
pub fn onDeactivateFarmElement(_: *Session, packet: *const Packet, allocator: Allocator) !void {
    const req = try packet.getProto(protocol.client.farm_element.DeactivateFarmElementCsReq, allocator);
    defer req.deinit();

    // No 4.5.51 acknowledgement has been identified. The legacy ScRsp has no
    // confirmed wire mapping and failed every request with UnconfirmedCommand.
    // Accept this request without inventing a reply or changing farm state.
    log.debug("farm element deactivation requested: entity={}", .{req.AMOPIFLCGOO});
}
pub fn onActivateFarmElement(session: *Session, packet: *const Packet, allocator: Allocator) !void {
    const req = try packet.getProto(protocol.client.farm_element.ActiveFarmElementCsReq, allocator);
    defer req.deinit();
    try session.send(CmdID.CmdActivateFarmElementScRsp, protocol.client.farm_element.ActiveFarmElementScRsp{
        .PLKGEBACJMA = req.PLKGEBACJMA,
        .AMOPIFLCGOO = req.AMOPIFLCGOO,
    });
}
pub fn onInteractProp(session: *Session, packet: *const Packet, allocator: Allocator) !void {
    const wire = protocol.client.interact_prop;
    const req = try packet.getProto(wire.InteractPropCsReq, allocator);
    defer req.deinit();
    log.debug("prop interaction: entity={} interact={} map_runtime={}", .{ req.prop_entity_id, req.interact_id, req.map_runtime_id });
    // The task requires its entity echoed before retcode can complete it.
    // Preserve the existing acknowledgement policy; state/rewards are not implemented here.
    try session.send(CmdID.CmdInteractPropScRsp, wire.InteractPropScRsp{
        .prop_entity_id = req.prop_entity_id,
    });
}
pub fn onChangeEraFlipperData(session: *Session, packet: *const Packet, allocator: Allocator) !void {
    const req = try packet.getProto(protocol.client.ChangeEraFlipperDataCsReq, allocator);
    defer req.deinit();

    var rsp = try protocol.client.era_flipper.echo(allocator, req);
    defer rsp.deinit();
    try session.send(CmdID.CmdChangeEraFlipperDataScRsp, rsp);
}
pub fn onSetTrainWorldId(session: *Session, packet: *const Packet, allocator: Allocator) !void {
    const req = try packet.getProto(protocol.client.business_actions.SetTrainWorldIdCsReq, allocator);
    defer req.deinit();

    try session.send(CmdID.CmdSetTrainWorldIdScRsp, protocol.client.business_actions.SetTrainWorldIdScRsp{
        .retcode = 0,
        .CFDCEEMIOCO = req.CFDCEEMIOCO,
    });
}
