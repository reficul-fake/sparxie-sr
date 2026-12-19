const std = @import("std");
const protobuf = @import("protobuf");
const fd = protobuf.fd;
pub const SendMsgCsReq = @import("../generated/client.pb.zig").business_chat__SendMsgCsReq;
pub const SendMsgScRsp = @import("../generated/client.pb.zig").business_chat__SendMsgScRsp;
pub const GetAiPamChatHistoryScRsp = @import("../generated/client.pb.zig").business_chat__GetAiPamChatHistoryScRsp;
pub const RevcMsgScNotify = @import("../generated/client.pb.zig").business_chat__RevcMsgScNotify;

pub const MessageChatData = @import("../generated/client.pb.zig").compat__MessageChatData__MessageChatData;
