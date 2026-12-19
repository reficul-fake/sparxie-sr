//! Ordinary LightCone/Relic ownership and config-backed persistence.
const std = @import("std");
const protocol = @import("protocol");
const wire = protocol.client.avatar_equipment;
const Session = @import("../Session.zig");
const Packet = @import("../Packet.zig");
const Avatar = @import("../manager/avatar_mgr.zig");
const Operation = union(enum) { equip_cone: u32, takeoff_cone, equip_relics: []const wire.RelicSlot, takeoff_relics: []const u32 };
fn change(session: *Session, owner: u32, operation: Operation) !void {
    if (!@import("../data/game_config.zig").isOwnedAvatar(owner, session.game_config_cache.game_config.avatar_config.items, @import("../data.zig").AllAvatars)) return error.InvalidAvatar;
    try session.ensureInventory();
    var next = try session.inventory.clone(session.allocator);
    errdefer next.deinit(session.allocator);
    switch (operation) {
        .equip_cone => |uid| try next.equipCone(owner, uid),
        .takeoff_cone => next.takeOffCone(owner),
        .equip_relics => |slots| {
            var seen = [_]bool{false} ** 7;
            for (slots) |slot| {
                if (slot.type < 1 or slot.type > 6 or seen[slot.type]) return error.InvalidRelicSlot;
                seen[slot.type] = true;
                try next.equipRelic(owner, slot.unique_id, slot.type);
            }
        },
        .takeoff_relics => |slots| for (slots) |slot| {
            if (slot < 1 or slot > 6) return error.InvalidRelicSlot;
            next.takeOffRelic(owner, slot);
        },
    }
    if (session.player_config_path) |path| try next.save(session.allocator, std.fs.cwd(), path);
    try next.syncConfig(&session.game_config_cache.game_config);
    session.inventory.deinit(session.allocator);
    session.inventory = next;
}
pub fn synchronize(session: *Session, a: std.mem.Allocator) !void {
    try session.ensureInventory();
    var notify = protocol.client.PlayerSyncScNotify.init(a);
    defer notify.deinit();
    try session.inventory.appendBag(a, &notify);
    notify.avatar_sync = protocol.AvatarSync.init(a);
    for (session.game_config_cache.game_config.avatar_config.items) |cfg| {
        var path = try Avatar.createAvatarPathData(a, cfg);
        errdefer path.deinit();
        try session.inventory.applyPath(a, cfg.id, &path);
        try notify.avatar_sync.?.avatar_path_data_info_list.append(path);
    }
    try session.send(.CmdPlayerSyncScNotify, notify);
}

pub fn equipCone(session: *Session, packet: *const Packet, a: std.mem.Allocator) !void {
    const req = try packet.getProto(wire.EquipLightconeCsReq, a);
    defer req.deinit();
    change(session, req.avatar_id, .{ .equip_cone = req.equipment_uid }) catch {
        try session.send(.CmdDressAvatarScRsp, wire.EquipLightconeScRsp{ .retcode = 1 });
        return;
    };
    try synchronize(session, a);
    try session.send(.CmdDressAvatarScRsp, wire.EquipLightconeScRsp{});
}
pub fn takeOffCone(session: *Session, packet: *const Packet, a: std.mem.Allocator) !void {
    const req = try packet.getProto(wire.TakeOffLightconeCsReq, a);
    defer req.deinit();
    change(session, req.avatar_id, .takeoff_cone) catch {
        try session.send(.CmdTakeOffEquipmentScRsp, wire.TakeOffLightconeScRsp{ .retcode = 1 });
        return;
    };
    try synchronize(session, a);
    try session.send(.CmdTakeOffEquipmentScRsp, wire.TakeOffLightconeScRsp{});
}
pub fn equipRelics(session: *Session, packet: *const Packet, a: std.mem.Allocator) !void {
    const req = try packet.getProto(wire.EquipRelicsCsReq, a);
    defer req.deinit();
    change(session, req.avatar_id, .{ .equip_relics = req.relics.items }) catch {
        try session.send(.CmdDressRelicAvatarScRsp, wire.EquipRelicsScRsp{ .avatar_id = req.avatar_id, .retcode = 1 });
        return;
    };
    try synchronize(session, a);
    try session.send(.CmdDressRelicAvatarScRsp, wire.EquipRelicsScRsp{ .avatar_id = req.avatar_id });
}
pub fn takeOffRelics(session: *Session, packet: *const Packet, a: std.mem.Allocator) !void {
    const req = try packet.getProto(wire.TakeOffRelicsCsReq, a);
    defer req.deinit();
    change(session, req.avatar_id, .{ .takeoff_relics = req.types.items }) catch {
        try session.send(.CmdTakeOffRelicScRsp, wire.TakeOffRelicsScRsp{ .retcode = 1 });
        return;
    };
    try synchronize(session, a);
    try session.send(.CmdTakeOffRelicScRsp, wire.TakeOffRelicsScRsp{});
}
