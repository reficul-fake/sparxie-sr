const std = @import("std");
const protocol = @import("protocol");
const Session = @import("../Session.zig");
const Packet = @import("../Packet.zig");
const Data = @import("../data.zig");
const ConfigManager = @import("../manager/config_mgr.zig");
const Uid = @import("../utils/uid.zig");

const ArrayList = std.ArrayList;
const Allocator = std.mem.Allocator;
const CmdID = protocol.CmdID;

const ListAvatar = [_]u32{
    1415, 1001, 1310, 1303, 1501,
};

pub fn onGetPhoneData(session: *Session, _: *const Packet, allocator: Allocator) !void {
    var rsp = try protocol.client.queries.phoneReply(
        allocator,
        &Data.OwnedPhoneCases,
        &Data.OwnedPhoneThemes,
        &Data.OwnedChatBubbles,
        254001,
        0,
        0,
    );
    defer rsp.deinit();
    try session.send(CmdID.CmdGetPhoneDataScRsp, rsp);
}
pub fn onSelectPhoneTheme(session: *Session, packet: *const Packet, allocator: Allocator) !void {
    const req = try packet.getProto(protocol.client.SelectPhoneThemeCsReq, allocator);
    defer req.deinit();

    const rsp = protocol.client.SelectPhoneThemeScRsp{
        .retcode = 0,
        .cur_phone_theme = req.theme_id,
    };
    try session.send(CmdID.CmdSelectPhoneThemeScRsp, rsp);
}
pub fn onSelectChatBubble(session: *Session, packet: *const Packet, allocator: Allocator) !void {
    const req = try packet.getProto(protocol.client.SelectChatBubbleCsReq, allocator);
    defer req.deinit();

    const rsp = protocol.client.SelectChatBubbleScRsp{
        .retcode = 0,
        .cur_chat_bubble = req.bubble_id,
    };
    try session.send(CmdID.CmdSelectChatBubbleScRsp, rsp);
}
pub fn onGetPlayerBoardData(session: *Session, _: *const Packet, allocator: Allocator) !void {
    var source = protocol.GetPlayerBoardDataScRsp.init(allocator);
    defer source.deinit();
    source.display_avatar_vec = protocol.DisplayAvatarVec.init(allocator);
    const display_list = &source.display_avatar_vec.?;
    const player_icon_config = &ConfigManager.global_game_config_cache.player_icon_config;
    display_list.is_display = true;
    try source.IDMIHEHOBHP.appendSlice(&Data.OwnedPersonalCardSkin);
    source.current_personal_card_id = 253001;
    source.head_frame_info = .{
        .head_frame_expire_time = 4294967295,
        .head_frame_item_id = 226004,
    };
    source.signature = .{ .Const = "" };
    try source.assist_avatar_id_list.appendSlice(session.assist_state.own_support_ids[0..session.assist_state.own_support_count]);
    for (ListAvatar) |id| {
        var A_list = protocol.DisplayAvatarData.init(allocator);
        A_list.avatar_id = id;
        try display_list.display_avatar_list.append(A_list);
    }
    for (player_icon_config.player_icon_config.items) |head_id| {
        const head_icon = protocol.HeadIconData{
            .id = head_id.id,
        };
        try source.unlocked_head_icon_list.append(head_icon);
    }
    try session.send(CmdID.CmdGetPlayerBoardDataScRsp, source);
}
pub fn onSetAssistAvatar(session: *Session, packet: *const Packet, allocator: Allocator) !void {
    const req = try packet.getProto(protocol.client.business_actions.SetAssistAvatarCsReq, allocator);
    defer req.deinit();

    var own: [3]u32 = .{ 0, 0, 0 };
    const count = if (req.avatar_id_list.items.len != 0) req.avatar_id_list.items.len else if (req.avatar_id != 0) @as(usize, 1) else @as(usize, 0);
    if (count > own.len) return error.UnadaptedRequest;
    for (0..count) |i| {
        const id = if (req.avatar_id_list.items.len != 0) req.avatar_id_list.items[i] else req.avatar_id;
        try @import("../AssistState.zig").validateSupport(session.game_config_cache, id);
        for (own[0..i]) |other| if (other == id) return error.UnadaptedRequest;
        own[i] = id;
    }
    var rsp = protocol.client.business_actions.SetAssistAvatarScRsp.init(allocator);
    rsp.retcode = 0;
    rsp.avatar_id = req.avatar_id;
    rsp.avatar_id_list = req.avatar_id_list;
    try session.send(CmdID.CmdSetAssistAvatarScRsp, rsp);
    session.assist_state.own_support_ids = own;
    session.assist_state.own_support_count = count;
}
pub fn onSetDisplayAvatar(session: *Session, packet: *const Packet, allocator: Allocator) !void {
    const req = try packet.getProto(protocol.client.business_actions.SetDisplayAvatarCsReq, allocator);
    defer req.deinit();

    var rsp = protocol.client.business_actions.SetDisplayAvatarScRsp.init(allocator);
    rsp.retcode = 0;
    rsp.display_avatar_list = req.display_avatar_list;

    try session.send(CmdID.CmdSetDisplayAvatarScRsp, rsp);
}

pub fn onSetSignature(session: *Session, packet: *const Packet, allocator: Allocator) !void {
    const req = try packet.getProto(protocol.client.business_actions.SetSignatureCsReq, allocator);
    defer req.deinit();

    var rsp = protocol.client.business_actions.SetSignatureScRsp.init(allocator);
    rsp.retcode = 0;
    rsp.signature = req.signature;
    try session.send(CmdID.CmdSetSignatureScRsp, rsp);
}
pub fn onSetGameplayBirthday(session: *Session, packet: *const Packet, allocator: Allocator) !void {
    const req = try packet.getProto(protocol.client.SetGameplayBirthdayCsReq, allocator);
    defer req.deinit();

    const rsp = protocol.client.SetGameplayBirthdayScRsp{
        .retcode = 0,
        .birthday = req.birthday,
    };
    try session.send(CmdID.CmdSetGameplayBirthdayScRsp, rsp);
}
pub fn onSetHeadIcon(session: *Session, packet: *const Packet, allocator: Allocator) !void {
    const req = try packet.getProto(protocol.client.SetHeadIconCsReq, allocator);
    defer req.deinit();

    const rsp = protocol.client.SetHeadIconScRsp{
        .retcode = 0,
        .current_head_icon_id = req.id,
    };
    std.debug.print("SET HEAD ICON ID: {}\n", .{req.id});
    try session.send(CmdID.CmdSetHeadIconScRsp, rsp);
}
pub fn onSelectPhoneCase(session: *Session, packet: *const Packet, allocator: Allocator) !void {
    const req = try packet.getProto(protocol.client.business_actions.SelectPhoneCaseCsReq, allocator);
    defer req.deinit();

    var rsp = protocol.client.business_actions.SelectPhoneCaseScRsp.init(allocator);
    rsp.retcode = 0;
    rsp.cur_phone_case = req.phone_case_id;
    std.debug.print("SET PHONE CASE ID: {}\n", .{req.phone_case_id});
    try session.send(CmdID.CmdSelectPhoneCaseScRsp, rsp);
}
pub fn onUpdatePlayerSetting(session: *Session, packet: *const Packet, allocator: Allocator) !void {
    const req = try packet.getProto(protocol.client.player_setting.UpdatePlayerSettingCsReq, allocator);
    defer req.deinit();

    try session.send(CmdID.CmdUpdatePlayerSettingScRsp, protocol.client.player_setting.UpdatePlayerSettingScRsp{
        .player_setting = req.player_setting,
        .retcode = 0,
    });
}
pub fn onGetPlayerDetailInfo(session: *Session, packet: *const Packet, allocator: Allocator) !void {
    const req = try packet.getProto(protocol.client.GetPlayerDetailInfoCsReq, allocator);
    defer req.deinit();
    var rsp = protocol.client.player_detail.reply(req.uid);
    defer rsp.deinit();
    try session.send(CmdID.CmdGetPlayerDetailInfoScRsp, rsp);
}
pub fn onSetPersonalCard(session: *Session, packet: *const Packet, allocator: Allocator) !void {
    const req = try packet.getProto(protocol.client.business_actions.SetPersonalCardCsReq, allocator);
    defer req.deinit();

    try session.send(CmdID.CmdSetPersonalCardScRsp, protocol.client.business_actions.SetPersonalCardScRsp{
        .current_personal_card_id = req.id,
        .retcode = 0,
    });
}
