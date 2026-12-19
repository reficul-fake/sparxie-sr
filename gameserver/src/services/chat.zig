const std = @import("std");
const protocol = @import("protocol");
const Session = @import("../Session.zig");
const Packet = @import("../Packet.zig");
const commandhandler = @import("../command.zig");

const Allocator = std.mem.Allocator;
const CmdID = protocol.CmdID;

const EmojiList = [_]u32{};

pub fn onGetFriendListInfo(session: *Session, _: *const Packet, allocator: Allocator) !void {
    var rsp = protocol.client.GetFriendListInfoScRsp.init(allocator);
    defer rsp.deinit();
    // Publish the confirmed player core. Assist/frame/mark/playing-state roles remain unconfirmed.
    try rsp.friend_list.append(.{
        .player_info = .{
            .personal_card = 253001,
            .signature = .{ .Const = "https://discord.gg/reversedrooms" },
            .nickname = .{ .Const = "Himeko•NovaSR" },
            .level = 70,
            .uid = 2000,
            .head_icon = 200140,
            .chat_bubble_id = 220008,
            // Preserve the simulator's numeric policy; target enum business names remain unconfirmed.
            .platform = @enumFromInt(2),
            .online_status = @enumFromInt(1),
        },
    });
    try session.send(CmdID.CmdGetFriendListInfoScRsp, rsp);
}

pub fn onChatEmojiList(session: *Session, _: *const Packet, allocator: Allocator) !void {
    var rsp = try protocol.client.simple_action.emojiReply(allocator, &EmojiList);
    defer rsp.deinit();
    try session.send(CmdID.CmdGetChatEmojiListScRsp, rsp);
}
pub fn onPrivateChatHistory(session: *Session, _: *const Packet, allocator: Allocator) !void {
    var rsp = try protocol.client.private_chat.defaultReply(allocator);
    defer rsp.deinit();
    try session.send(CmdID.CmdGetPrivateChatHistoryScRsp, rsp);
}

pub fn onGetAiPamChatHistory(session: *Session, _: *const Packet, _: Allocator) !void {
    try session.send_empty(CmdID.CmdGetAiPamChatHistoryScRsp);
}

pub fn onSendMsg(session: *Session, packet: *const Packet, allocator: Allocator) !void {
    // Partial decode allocations are scoped to this request, including malformed nested text.
    var arena = std.heap.ArenaAllocator.init(allocator);
    defer arena.deinit();
    const req = try packet.getProto(protocol.client.business_chat.SendMsgCsReq, arena.allocator());
    if (req.message_datas) |message| {
        if (message.message_type != .MSG_TYPE_CUSTOM_TEXT) return error.UnadaptedRequest;
        if (message.chat_data) |data| {
            if (data.extend_type) |content| {
                if (content != .message_text) return error.UnadaptedRequest;
                const text = content.message_text.getSlice();
                if (text.len > 0) {
                    if (std.mem.startsWith(u8, text, "/")) {
                        try commandhandler.handleCommand(session, text, allocator);
                    } else {
                        try commandhandler.sendMessage(session, text, allocator);
                    }
                }
            }
        }
    }
    try session.send(CmdID.CmdSendMsgScRsp, protocol.client.business_chat.SendMsgScRsp{});
}

pub fn onTriggerAiPamSpeak(session: *Session, packet: *const Packet, allocator: Allocator) !void {
    const req = try packet.getProto(protocol.client.TriggerAiPamSpeakCsReq, allocator);
    defer req.deinit();
    try session.send(CmdID.CmdTriggerAiPamSpeakScRsp, protocol.client.TriggerAiPamSpeakScRsp{
        .JMPPMNAONHM = req.JMPPMNAONHM,
        .retcode = 0,
    });
}
