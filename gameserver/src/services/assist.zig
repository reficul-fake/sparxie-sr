const std = @import("std");
const protocol = @import("protocol");
const Session = @import("../Session.zig");
const Packet = @import("../Packet.zig");
const State = @import("../AssistState.zig");
const wire = protocol.client.assist;
const CmdID = protocol.CmdID;
const A = std.mem.Allocator;

pub fn onGetCurAssist(session: *Session, packet: *const Packet, a: A) !void {
    const req = try packet.getProto(wire.GetCurAssistCsReq, a);
    defer req.deinit();
    // Borrowed only for immediate encode/send; Session owns the snapshot.
    try session.send(CmdID.CmdGetCurAssistScRsp, wire.GetCurAssistScRsp{
        .assist = if (session.assist_state.current()) |value| value.* else null,
    });
}
pub fn onGetAssistList(session: *Session, packet: *const Packet, a: A) !void {
    const req = try packet.getProto(wire.GetAssistListCsReq, a);
    defer req.deinit();
    var rsp = wire.GetAssistListScRsp.init(a);
    defer rsp.deinit();
    var snapshot = try State.makeSnapshot(a, session.game_config_cache, State.OwnerUid, State.InitialAvatar);
    rsp.assist_list.append(snapshot) catch |err| {
        snapshot.deinit();
        return err;
    };
    // Local fixed roster policy; both decoded bool roles remain raw, not restored filtering.
    try session.send(CmdID.CmdGetAssistListScRsp, rsp);
}
pub fn onGetFriendAssistList(session: *Session, packet: *const Packet, a: A) !void {
    var arena = std.heap.ArenaAllocator.init(a);
    defer arena.deinit();
    const req = try packet.getProto(wire.GetFriendAssistListCsReq, arena.allocator());
    var rsp = wire.GetFriendAssistListScRsp.init(a);
    defer rsp.deinit();
    rsp.page_index = req.page_index;
    // One local friend page; raw lists/enum/bool are decoded but filtering is not implemented.
    if (req.page_index == 0) {
        var snapshot = try State.makeSnapshot(a, session.game_config_cache, State.OwnerUid, State.InitialAvatar);
        rsp.assist_list.append(snapshot) catch |err| {
            snapshot.deinit();
            return err;
        };
    }
    try session.send(CmdID.CmdGetFriendAssistListScRsp, rsp);
}
pub fn onSetAssist(session: *Session, packet: *const Packet, a: A) !void {
    const req = try packet.getProto(wire.SetAssistCsReq, a);
    defer req.deinit();
    const clear = req.owner_uid == 0 and req.avatar_id == 0;
    var next: ?wire.AssistInfo = if (clear) null else try State.makeSnapshot(session.allocator, session.game_config_cache, req.owner_uid, req.avatar_id);
    errdefer if (next) |snapshot| snapshot.deinit();
    var cleared_entry: ?@import("../LineupState.zig").Entry = null;
    if (clear) if (session.lineup_state.current()) |entry| {
        for (entry.slots[0..entry.count]) |slot| {
            if (@intFromEnum(slot.avatar_type) == 4) {
                cleared_entry = entry.*;
                cleared_entry.?.removeAssist();
                break;
            }
        }
    };
    // The client's ordinary scene reads current assist while it applies a type4 lineup.
    if (cleared_entry) |entry| {
        const source = try entry.toWire(a, session.game_config_cache.game_config.avatarProfile());
        defer source.deinit();
        try session.send(CmdID.CmdSyncLineupNotify, protocol.client.SyncLineupNotify{ .lineup = source });
    }
    try session.send(CmdID.CmdCurAssistChangedNotify, wire.CurAssistChangedNotify{ .assist = next });
    try session.send(CmdID.CmdSetAssistScRsp, wire.SetAssistScRsp{ .owner_uid = req.owner_uid, .avatar_id = req.avatar_id });
    session.assist_state.replace(next);
    next = null;
    if (clear) {
        var values = session.lineup_state.entries.valueIterator();
        while (values.next()) |entry| entry.removeAssist();
        if (cleared_entry) |_| if (session.lineup_state.current()) |entry| {
            session.scene_state.leader_slot = entry.leader_slot;
            session.scene_state.leader_entity_id = entry.leaderEntityId();
            session.scene_state.active = session.scene_state.active and entry.count != 0;
        };
    }
}
