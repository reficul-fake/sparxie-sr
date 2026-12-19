const std = @import("std");
const protocol = @import("protocol");
const Session = @import("../Session.zig");
const Packet = @import("../Packet.zig");
const Data = @import("../data.zig");

const AvatarManager = @import("../manager/avatar_mgr.zig");
const LineupService = @import("lineup.zig");

const ArrayList = std.ArrayList;
const Allocator = std.mem.Allocator;
const CmdID = protocol.CmdID;

const Profile = @import("../AvatarProfile.zig");
const ProfileChange = union(enum) {
    path: u32,
    skin: Profile.Skin,
    enhanced: struct { id: u32, enabled: bool },
};
fn changeProfile(session: *Session, change: ProfileChange) !void {
    const config = &session.game_config_cache.game_config;
    var next = try Profile.init(config.avatar_config.allocator, config.avatarProfile());
    errdefer next.deinit();
    switch (change) {
        .path => |id| next.setPath(id),
        .skin => |skin| try next.setSkin(skin.avatar_id, skin.skin_id),
        .enhanced => |value| try next.setEnhanced(value.id, value.enabled),
    }
    if (session.player_config_path) |path| try next.save(session.allocator, std.fs.cwd(), path);
    config.replaceAvatarProfile(next);
}

pub fn onGetAvatarData(session: *Session, packet: *const Packet, allocator: Allocator) !void {
    const request = try packet.getProto(protocol.client.GetAvatarDataCsReq, allocator);
    defer request.deinit();
    var reply = protocol.GetAvatarDataScRsp.init(allocator);
    defer reply.deinit();
    try reply.skin_list.appendSlice(&Data.SkinList);
    try AvatarManager.appendSnapshot(session, allocator, &reply.avatar_list, &reply.avatar_path_data_info_list);
    try session.send(CmdID.CmdGetAvatarDataScRsp, reply);
}

pub fn onGetBasicInfo(session: *Session, _: *const Packet, allocator: Allocator) !void {
    _ = allocator;
    var rsp = protocol.client.makeGetBasicInfoScRsp(session.game_config_cache.game_config.avatarProfile().gender());
    defer rsp.deinit();
    try session.send(CmdID.CmdGetBasicInfoScRsp, rsp);
}

pub fn onSetAvatarPath(session: *Session, packet: *const Packet, allocator: Allocator) !void {
    var rsp = protocol.client.SetAvatarPathScRsp.init(allocator);
    const req = try packet.getProto(protocol.client.SetAvatarPathCsReq, allocator);
    defer req.deinit();
    const path: protocol.MultiPathAvatarType = @enumFromInt(@intFromEnum(req.avatar_id));
    rsp.avatar_id = @enumFromInt(@intFromEnum(req.avatar_id));
    try changeProfile(session, .{ .path = @intCast(@intFromEnum(req.avatar_id)) });
    var change = protocol.client.AvatarPathChangedNotify.init(allocator);
    defer change.deinit();
    switch (path) {
        protocol.MultiPathAvatarType.Mar_7thKnightType => change.base_avatar_id = 1001,
        protocol.MultiPathAvatarType.Mar_7thRogueType => change.base_avatar_id = 1001,
        else => change.base_avatar_id = 8001,
    }
    change.cur_multi_path_avatar_type = @enumFromInt(@intFromEnum(req.avatar_id));
    try session.send(CmdID.CmdAvatarPathChangedNotify, change);
    try AvatarManager.syncAvatarData(session, allocator);
    try LineupService.syncCurrent(session, allocator);
    try session.send(CmdID.CmdSetAvatarPathScRsp, rsp);
}
pub fn onSetPlayerOutfit(session: *Session, packet: *const Packet, allocator: Allocator) !void {
    const wire = protocol.client;
    var source_arena = std.heap.ArenaAllocator.init(allocator);
    defer source_arena.deinit();
    const req = try packet.getProto(wire.SetPlayerOutfitCsReq, source_arena.allocator());
    var sync = try wire.player_sync.fromOutfit(allocator, req.player_outfit);
    defer sync.deinit();
    try session.send(CmdID.CmdPlayerSyncScNotify, sync);
    try session.send(CmdID.CmdSetPlayerOutfitScRsp, wire.SetPlayerOutfitScRsp{
        .retcode = 0,
    });
}
pub fn onSetAvatarEnhancedId(session: *Session, packet: *const Packet, allocator: Allocator) !void {
    const req = try packet.getProto(protocol.client.avatar_enhanced.SetAvatarEnhancedIdCsReq, allocator);
    defer req.deinit();
    try changeProfile(session, .{ .enhanced = .{ .id = req.avatar_id, .enabled = req.enhanced_id != 0 } });
    try AvatarManager.syncAvatarData(session, allocator);
    try session.send(CmdID.CmdSetAvatarEnhancedIdScRsp, protocol.client.avatar_enhanced.SetAvatarEnhancedIdScRsp{
        .retcode = 0,
    });
}
pub fn onDressAvatarSkin(session: *Session, packet: *const Packet, allocator: Allocator) !void {
    const req = try packet.getProto(protocol.client.avatar_skin.DressAvatarSkinCsReq, allocator);
    defer req.deinit();
    try changeProfile(session, .{ .skin = .{ .avatar_id = req.avatar_id, .skin_id = req.skin_id } });
    try AvatarManager.syncAvatarData(session, allocator);
    try session.send(CmdID.CmdDressAvatarSkinScRsp, protocol.client.avatar_skin.DressAvatarSkinScRsp{
        .retcode = 0,
    });
}
pub fn onTakeOffAvatarSkin(session: *Session, packet: *const Packet, allocator: Allocator) !void {
    const req = try packet.getProto(protocol.client.avatar_skin.TakeOffAvatarSkinCsReq, allocator);
    defer req.deinit();
    try changeProfile(session, .{ .skin = .{ .avatar_id = req.avatar_id, .skin_id = 0 } });
    try AvatarManager.syncAvatarData(session, allocator);
    try session.send(CmdID.CmdTakeOffAvatarSkinScRsp, protocol.client.avatar_skin.TakeOffAvatarSkinScRsp{
        .retcode = 0,
    });
}
pub fn onGetBigDataAll(session: *Session, packet: *const Packet, allocator: Allocator) !void {
    const req = try packet.getProto(protocol.client.business_actions.GetBigDataAllRecommendCsReq, allocator);
    defer req.deinit();
    var rsp = protocol.client.business_actions.GetBigDataAllRecommendScRsp.init(allocator);
    rsp.retcode = 0;
    rsp.big_data_recommend_type = req.big_data_recommend_type;
    try session.send(CmdID.CmdGetBigDataAllRecommendScRsp, rsp);
}
pub fn onGetBigData(session: *Session, packet: *const Packet, allocator: Allocator) !void {
    const req = try packet.getProto(protocol.client.GetBigDataRecommendCsReq, allocator);
    defer req.deinit();
    const rsp = protocol.client.GetBigDataRecommendScRsp{
        .retcode = 0,
        .big_data_recommend_type = req.big_data_recommend_type,
        .equip_avatar = req.equip_avatar,
    };
    try session.send(CmdID.CmdGetBigDataRecommendScRsp, rsp);
}
pub fn onGetPreAvatarGrowthInfo(session: *Session, _: *const Packet, _: Allocator) !void {
    const rsp = protocol.client.GetPreAvatarGrowthInfoScRsp{};
    try session.send(CmdID.CmdGetPreAvatarGrowthInfoScRsp, rsp);
}
