const std = @import("std");
const protocol = @import("protocol");
const Session = @import("../Session.zig");
const Packet = @import("../Packet.zig");
const State = @import("../LineupState.zig");
const LineupManager = @import("../manager/lineup_mgr.zig");

const Allocator = std.mem.Allocator;
const CmdID = protocol.CmdID;

fn ensureDefaults(session: *Session, a: Allocator) !void {
    var manager = LineupManager.LineupManager.init(a);
    const baseline = try manager.createLineup();
    defer baseline.deinit();
    try session.lineup_state.defaults(session.allocator, baseline);
}
fn save(session: *Session, state: *const State) !void {
    if (session.player_config_path) |path| try state.save(session.allocator, std.fs.cwd(), path);
    session.game_config_cache.game_config.syncLineup(state);
}
fn commit(session: *Session, next: State) void {
    session.lineup_state.deinit(session.allocator);
    session.lineup_state = next;
}
fn activate(session: *Session, entry: *const State.Entry) void {
    session.scene_state.leader_slot = entry.leader_slot;
    session.scene_state.leader_entity_id = entry.leaderEntityId();
    session.scene_state.active = session.scene_state.active and entry.count > 0;
}
fn sync(session: *Session, entry: *const State.Entry, a: Allocator) !void {
    var notify = protocol.client.SyncLineupNotify{ .lineup = try entry.toWire(a, session.game_config_cache.game_config.avatarProfile()) };
    defer notify.deinit();
    try session.send(.CmdSyncLineupNotify, notify);
}
// Publish the selected runtime lineup, or a read-only configured fallback.
pub fn syncCurrent(session: *Session, a: Allocator) !void {
    if (session.lineup_state.current()) |entry| return sync(session, entry, a);
    const legacy = try LineupManager.currentLineup(&session.lineup_state, session.scene_state.leader_slot, a);
    defer legacy.deinit();
    const entry = try State.Entry.fromOrdinaryLineup(legacy);
    try sync(session, &entry, a);
}

pub fn onGetAllLineupData(session: *Session, _: *const Packet, a: Allocator) !void {
    try ensureDefaults(session, a);
    var rsp = protocol.client.lineup.GetAllLineupDataScRsp.init(a);
    defer rsp.deinit();
    rsp.current_index = session.lineup_state.regular_index;
    var indices = std.ArrayList(u32).init(a);
    defer indices.deinit();
    var it = session.lineup_state.entries.keyIterator();
    while (it.next()) |key| if (State.ordinary(key.*)) {
        try indices.append(key.index);
    };
    std.mem.sort(u32, indices.items, {}, std.sort.asc(u32));
    for (indices.items) |index| {
        var lineup = try session.lineup_state.entries.get(State.regularKey(index)).?.toWire(a, session.game_config_cache.game_config.avatarProfile());
        errdefer lineup.deinit();
        try rsp.lineups.append(lineup);
    }
    try session.send(.CmdGetAllLineupDataScRsp, rsp);
}
pub fn onSwitchLineupIndex(session: *Session, packet: *const Packet, a: Allocator) !void {
    const req = try packet.getProto(protocol.client.lineup.SwitchLineupIndexCsReq, a);
    defer req.deinit();
    try ensureDefaults(session, a);
    const entry = session.lineup_state.entries.get(State.regularKey(req.index));
    if (entry == null or entry.?.count == 0) {
        try session.send(.CmdSwitchLineupIndexScRsp, protocol.client.lineup.SwitchLineupIndexScRsp{ .index = req.index, .retcode = 1 });
        return;
    }
    var next = try session.lineup_state.clone(session.allocator);
    errdefer next.deinit(session.allocator);
    next.store(entry.?, true);
    try save(session, &next);
    try sync(session, &entry.?, a);
    try session.send(.CmdSwitchLineupIndexScRsp, protocol.client.lineup.SwitchLineupIndexScRsp{ .index = req.index });
    commit(session, next);
    activate(session, &entry.?);
}

pub fn onGetCurLineupData(session: *Session, _: *const Packet, allocator: Allocator) !void {
    const lineup = try LineupManager.currentLineup(&session.lineup_state, session.scene_state.leader_slot, allocator);
    var rsp = protocol.client.GetCurLineupDataScRsp{
        .lineup = lineup,
    };
    defer rsp.deinit();
    try session.send(CmdID.CmdGetCurLineupDataScRsp, rsp);
}

pub fn onChangeLineupLeader(session: *Session, packet: *const Packet, allocator: Allocator) !void {
    const req = try packet.getProto(protocol.client.ChangeLineupLeaderCsReq, allocator);
    defer req.deinit();

    const lineup = try LineupManager.currentLineup(&session.lineup_state, session.scene_state.leader_slot, allocator);
    defer lineup.deinit();
    var next = session.scene_state;
    var found = false;
    for (lineup.avatar_list.items) |avatar| {
        if (avatar.slot != req.slot) continue;
        const actor_id = if (session.lineup_state.current()) |entry|
            entry.actorId(entry.find(req.slot) orelse return error.InvalidLineupSlot)
        else if (@intFromEnum(avatar.avatar_type) == 3)
            @import("../SceneState.zig").baseAvatarId(avatar.id)
        else
            avatar.id;
        if (actor_id == 0) return error.UnadaptedRequest;
        next.leader_entity_id = actor_id + 100000;
        next.leader_slot = req.slot;
        found = true;
        break;
    }
    if (!found) return error.InvalidLineupSlot;
    try ensureDefaults(session, allocator);
    var state = try session.lineup_state.clone(session.allocator);
    errdefer state.deinit(session.allocator);
    state.changeLeader(req.slot);
    try save(session, &state);
    try session.send(CmdID.CmdChangeLineupLeaderScRsp, protocol.client.ChangeLineupLeaderScRsp{
        .slot = req.slot,
        .retcode = 0,
    });
    session.scene_state = next;
    commit(session, state);
}

pub fn onReplaceLineup(session: *Session, packet: *const Packet, allocator: Allocator) !void {
    var arena = std.heap.ArenaAllocator.init(allocator);
    defer arena.deinit();
    const req = try packet.getProto(protocol.client.replace_lineup.ReplaceLineupCsReq, arena.allocator());
    var entry = try @import("../LineupState.zig").Entry.fromRequest(req);
    if (entry.hasTrial()) {
        const trials = if (session.game_config_cache.trial_config) |*value| value else return error.UnadaptedRequest;
        try entry.bindTrials(trials, session.world_level);
    }
    try session.assist_state.validateLineup(&entry);
    if (session.lineup_state.entries.get(entry.key)) |previous| {
        entry.name = previous.name;
        entry.name_len = previous.name_len;
    }
    const active = !State.ordinary(entry.key) or session.lineup_state.current_key == null or std.meta.eql(session.lineup_state.current_key.?, entry.key);
    var next = try session.lineup_state.clone(session.allocator);
    errdefer next.deinit(session.allocator);
    try next.prepare(session.allocator);
    next.store(entry, active);
    try save(session, &next);
    try sync(session, &entry, allocator);
    try session.send(CmdID.CmdReplaceLineupScRsp, protocol.client.replace_lineup.ReplaceLineupScRsp{
        .index = entry.key.index,
        .retcode = 0,
    });
    commit(session, next);
    if (active) activate(session, &entry);
}

pub fn onSetLineupName(session: *Session, packet: *const Packet, allocator: Allocator) !void {
    const req = try packet.getProto(protocol.client.business_actions.SetLineupNameCsReq, allocator);
    defer req.deinit();

    try ensureDefaults(session, allocator);
    var next = try session.lineup_state.clone(session.allocator);
    errdefer next.deinit(session.allocator);
    try next.setName(req.KCIKBKIBOPB, req.IOGCODPGEEA.getSlice());
    try save(session, &next);
    try session.send(CmdID.CmdSetLineupNameScRsp, protocol.client.business_actions.SetLineupNameScRsp{
        .KCIKBKIBOPB = req.KCIKBKIBOPB,
        .IOGCODPGEEA = req.IOGCODPGEEA,
        .NAEACGPKNNH = 0,
    });
    commit(session, next);
}
