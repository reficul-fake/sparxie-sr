// Same-version QuestModule and QuestData consumer projection.
const std = @import("std");
const protobuf = @import("protobuf");
const fd = protobuf.fd;

// Preserve recovered enum names; simulator numeric policy is applied by the caller.
pub const QuestStatus = @import("../generated/client.pb.zig").quest__QuestStatus;

pub const Quest = @import("../generated/client.pb.zig").quest__Quest;

pub const GetQuestDataScRsp = @import("../generated/client.pb.zig").quest__GetQuestDataScRsp;

pub fn reply(allocator: std.mem.Allocator, source: []const Quest) !GetQuestDataScRsp {
    var result = GetQuestDataScRsp.init(allocator);
    errdefer result.deinit();
    try result.quest_list.ensureTotalCapacity(source.len);
    for (source) |entry| result.quest_list.appendAssumeCapacity(try entry.dupe(allocator));
    return result;
}
