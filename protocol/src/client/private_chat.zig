const std = @import("std");
const protobuf = @import("protobuf");
const fd = protobuf.fd;

pub const GetPrivateChatHistoryCsReq = @import("../generated/client.pb.zig").private_chat__GetPrivateChatHistoryCsReq;

pub const GetPrivateChatHistoryScRsp = @import("../generated/client.pb.zig").private_chat__GetPrivateChatHistoryScRsp;

// Only the verified role1/kind1/oneof103 branch can be constructed through this input.
pub const Text = struct {
    text: []const u8,
    sender_uid: u32 = 2000,
    create_time: u64 = 0,
};

fn textMessage(a: std.mem.Allocator, input: Text) !ChatMessageData {
    var result = ChatMessageData.init(a);
    errdefer result.deinit();
    result.create_time = input.create_time;
    result.CKHPFFENOBE = .{ .KPOBMNLKLOK = @enumFromInt(1), .role_id = input.sender_uid };
    try result.message_datas.ensureTotalCapacity(1);
    const text = try protobuf.ManagedString.copy(input.text, a);
    result.message_datas.appendAssumeCapacity(.{
        .message_type = @enumFromInt(1),
        .chat_data = .{ .extend_type = .{ .message_text = text } },
    });
    return result;
}

/// Own all strings and nested lists; preserve order and duplicate messages.
pub fn fromTexts(a: std.mem.Allocator, contact_uid: u32, page: u32, texts: []const Text) !GetPrivateChatHistoryScRsp {
    var result = GetPrivateChatHistoryScRsp.init(a);
    errdefer result.deinit();
    result.contact_side = contact_uid;
    result.target_side = page;
    try result.chat_message_list.ensureTotalCapacity(texts.len);
    for (texts) |input| {
        result.chat_message_list.appendAssumeCapacity(try textMessage(a, input));
    }
    return result;
}

/// Existing simulator policy: ignored request, friend2000, page1, three hints, time0.
pub fn defaultReply(a: std.mem.Allocator) !GetPrivateChatHistoryScRsp {
    return fromTexts(a, 2000, 1, &.{
        .{ .text = "Use https://relic-builder.vercel.app/ to setup config" },
        .{ .text = "/help for command list" },
        .{ .text = "to use command, use '/' first" },
    });
}

pub const ChatMessageData = @import("../generated/client.pb.zig").compat__ChatMessageData__ChatMessageData;
