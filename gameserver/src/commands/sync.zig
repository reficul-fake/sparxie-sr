const commandhandler = @import("../command.zig");
const std = @import("std");
const Session = @import("../Session.zig");
const protocol = @import("protocol");
const Packet = @import("../Packet.zig");
const AvatarManager = @import("../manager/avatar_mgr.zig");
const ConfigManager = @import("../manager/config_mgr.zig");
const LineupService = @import("../services/lineup.zig");

const ArrayList = std.ArrayList;
const Allocator = std.mem.Allocator;
const CmdID = protocol.CmdID;

pub fn syncItems(session: *Session, allocator: Allocator, equip_avatar: bool) !void {
    if (!equip_avatar) {
        if (session.player_config_path) |path| {
            try ConfigManager.UpdateGameConfigFrom(path);
            try session.reloadPlayerConfig(path);
        } else {
            session.inventory.deinit(session.allocator);
        }
    }
    try session.ensureInventory();
    var bag = protocol.client.PlayerSyncScNotify.init(allocator);
    defer bag.deinit();
    try session.inventory.appendBag(allocator, &bag);
    const equipment = bag.equipment_list;
    const relics = bag.relic_list;
    // The first notification clears old client bindings; canonical ownership
    // stays in inventory and the following equipped pass publishes it again.
    if (!equip_avatar) {
        for (equipment.items) |*item| item.dress_avatar_id = 0;
        for (relics.items) |*item| item.dress_avatar_id = 0;
    }
    try session.send(CmdID.CmdPlayerSyncScNotify, bag);
}

pub fn onGenerateAndSync(session: *Session, _: []const u8, allocator: Allocator) !void {
    try commandhandler.sendMessage(session, "Syncing inventory, lineups and avatar settings; start a new GridFight game for updated candidates\n", allocator);
    try syncItems(session, allocator, false);
    try syncItems(session, allocator, true);
    try AvatarManager.syncAvatarData(session, allocator);
    try LineupService.syncCurrent(session, allocator);
}
