// Confirmed same-version slots. Echo and empty emoji list retain simulator policy.
const std = @import("std");
const protobuf = @import("protobuf");
const ManagedString = protobuf.ManagedString;
const fd = protobuf.fd;

pub const GetChatEmojiListScRsp = @import("../generated/client.pb.zig").simple_action__GetChatEmojiListScRsp;

pub const UpdateGroupPropertyCsReq = @import("../generated/client.pb.zig").simple_action__UpdateGroupPropertyCsReq;

pub const UpdateGroupPropertyScRsp = @import("../generated/client.pb.zig").simple_action__UpdateGroupPropertyScRsp;

pub fn emojiReply(a: std.mem.Allocator, ids: []const u32) !GetChatEmojiListScRsp {
    var rsp = GetChatEmojiListScRsp.init(a);
    errdefer rsp.deinit();
    try rsp.marked_emoji_ids.appendSlice(ids);
    return rsp;
}

pub fn groupQuery(a: std.mem.Allocator, body: []const u8) !UpdateGroupPropertyScRsp {
    var source_arena = std.heap.ArenaAllocator.init(a);
    defer source_arena.deinit();
    const req = try UpdateGroupPropertyCsReq.decode(body, source_arena.allocator());
    var rsp = UpdateGroupPropertyScRsp.init(a);
    errdefer rsp.deinit();
    // Shared recovered names have identical target types; original business names
    // are unconfirmed. Copying these values preserves the simulator echo policy.
    rsp.FLBKCMIIFFP = req.FLBKCMIIFFP;
    rsp.DKLCPIAINIK = req.DKLCPIAINIK;
    rsp.DNCBIIBLFOO = req.DNCBIIBLFOO;
    if (!req.FFMAAIAOIDK.isEmpty()) rsp.FFMAAIAOIDK = try ManagedString.copy(req.FFMAAIAOIDK.getSlice(), a);
    return rsp;
}
