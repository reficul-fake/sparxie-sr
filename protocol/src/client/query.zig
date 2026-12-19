// Confirmed 4.5.51 query projections; returned values retain simulator policy.
const std = @import("std");
const protobuf = @import("protobuf");
const fd = protobuf.fd;

pub const ArchiveData = @import("../generated/client.pb.zig").query__ArchiveData;

pub const GetArchiveDataScRsp = @import("../generated/client.pb.zig").query__GetArchiveDataScRsp;

pub const GetUpdatedArchiveDataScRsp = @import("../generated/client.pb.zig").query__GetUpdatedArchiveDataScRsp;

pub const GetPhoneDataScRsp = @import("../generated/client.pb.zig").query__GetPhoneDataScRsp;

pub const GetFirstTalkNpcCsReq = @import("../generated/client.pb.zig").query__GetFirstTalkNpcCsReq;

pub const FirstNpcTalkInfo = @import("../generated/client.pb.zig").query__FirstNpcTalkInfo;

pub const GetFirstTalkNpcScRsp = @import("../generated/client.pb.zig").query__GetFirstTalkNpcScRsp;

pub fn archiveData(a: std.mem.Allocator, avatar_ids: []const u32, ignored_light_cone_ids: []const u32) !ArchiveData {
    var data = ArchiveData.init(a);
    errdefer data.deinit();
    try data.archive_avatar_id_list.appendSlice(avatar_ids);
    try data.ignored_light_cone_id_list.appendSlice(ignored_light_cone_ids);
    return data;
}

pub fn phoneReply(a: std.mem.Allocator, cases: []const u32, themes: []const u32, bubbles: []const u32, current_case: u32, current_theme: u32, current_bubble: u32) !GetPhoneDataScRsp {
    var rsp = GetPhoneDataScRsp.init(a);
    errdefer rsp.deinit();
    rsp.cur_phone_case = current_case;
    rsp.cur_phone_theme = current_theme;
    rsp.cur_chat_bubble = current_bubble;
    try rsp.owned_phone_cases.appendSlice(cases);
    try rsp.owned_phone_themes.appendSlice(themes);
    try rsp.owned_chat_bubbles.appendSlice(bubbles);
    return rsp;
}

pub fn firstTalkReply(a: std.mem.Allocator, series_ids: []const u32) !GetFirstTalkNpcScRsp {
    var rsp = GetFirstTalkNpcScRsp.init(a);
    errdefer rsp.deinit();
    try rsp.npc_meet_status_list.ensureTotalCapacity(series_ids.len);
    // The boolean contributes 0/1 to the client's named SeriesTalkCount.
    // Its original field name is unconfirmed; true preserves simulator policy.
    for (series_ids) |id| rsp.npc_meet_status_list.appendAssumeCapacity(.{
        .series_id = id,
        .NKDIPABDIIO = true,
    });
    return rsp;
}

pub fn firstTalkQuery(a: std.mem.Allocator, body: []const u8) !GetFirstTalkNpcScRsp {
    var source_arena = std.heap.ArenaAllocator.init(a);
    defer source_arena.deinit();
    const req = try GetFirstTalkNpcCsReq.decode(body, source_arena.allocator());
    return firstTalkReply(a, req.series_id_list.items);
}
