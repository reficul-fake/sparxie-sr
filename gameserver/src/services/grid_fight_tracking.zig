const std = @import("std");
const protocol = @import("protocol");
const Session = @import("../Session.zig");
const Packet = @import("../Packet.zig");
const wire = protocol.client.grid_fight;

pub fn onUpdate(session: *Session, packet: *const Packet, a: std.mem.Allocator) !void {
    const request = try packet.getProto(wire.UpdateEquipTrackCsReq, a);
    defer request.deinit();
    const current = if (session.grid_fight_state.active) |*value| value else return error.InvalidGridFightState;
    var previous = try current.equipment_tracking.clone();
    defer previous.deinit();
    errdefer {
        current.equipment_tracking.deinit();
        current.equipment_tracking = previous;
        previous = .{};
    }
    try current.equipment_tracking.apply(session.allocator, request);
    var notify = wire.SyncUpdateResultScNotify.init(a);
    defer notify.deinit();
    try notify.sources.append(wire.UpdateSource.init(a));
    {
        var track_update = wire.EquipTrackUpdate.init(a);
        errdefer track_update.deinit();
        try current.equipment_tracking.appendUpdate(a, &previous, &track_update.tracks);
        try notify.sources.items[0].updates.append(.{ .payload = .{ .equipment_tracks = track_update } });
    }
    try session.send(.CmdGridFightUpdateEquipTrackScRsp, wire.UpdateEquipTrackScRsp{});
    try session.send(.CmdGridFightSyncUpdateResultScNotify, notify);
}

pub fn onTrackTrait(session: *Session, packet: *const Packet, a: std.mem.Allocator) !void {
    const request = try packet.getProto(wire.TrackTraitCsReq, a);
    defer request.deinit();
    const current = if (session.grid_fight_state.active) |*value| value else return error.InvalidGridFightState;
    var previous = try current.tracked_traits.clone(session.allocator);
    defer previous.deinit(session.allocator);
    errdefer {
        current.tracked_traits.deinit(session.allocator);
        current.tracked_traits = previous;
        previous = .{};
    }
    const index = std.mem.indexOfScalar(u32, current.tracked_traits.items, request.trait_id);
    if (request.enabled) {
        if (index == null) try current.tracked_traits.append(session.allocator, request.trait_id);
    } else if (index) |found| {
        _ = current.tracked_traits.orderedRemove(found);
    }
    var notify = wire.SyncUpdateResultScNotify.init(a);
    defer notify.deinit();
    try notify.sources.append(wire.UpdateSource.init(a));
    {
        var update = wire.TraitTrackUpdate.init(a);
        errdefer update.deinit();
        try update.trait_ids.appendSlice(current.tracked_traits.items);
        try notify.sources.items[0].updates.append(.{ .payload = .{ .tracked_traits = update } });
    }
    try session.send(.CmdGridFightTrackTraitScRsp, wire.TrackTraitScRsp{});
    try session.send(.CmdGridFightSyncUpdateResultScNotify, notify);
}
