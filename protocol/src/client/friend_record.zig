// FriendModule2953/2944 -> named PlayerChallengePeakRecordGroup/BossData.Sync.
const std = @import("std");
const protobuf = @import("protobuf");
const fd = protobuf.fd;
const lineup = @import("lineup.zig");

pub const GetFriendBattleRecordDetailCsReq = @import("../generated/client.pb.zig").friend_record__GetFriendBattleRecordDetailCsReq;
pub const RecordAvatar = @import("../generated/client.pb.zig").friend_record__RecordAvatar;
pub const RecordLineup = @import("../generated/client.pb.zig").friend_record__RecordLineup;
pub const PeakBossRecord = @import("../generated/client.pb.zig").friend_record__PeakBossRecord;
pub const PeakGroupRecord = @import("../generated/client.pb.zig").friend_record__PeakGroupRecord;
pub const GetFriendBattleRecordDetailScRsp = @import("../generated/client.pb.zig").friend_record__GetFriendBattleRecordDetailScRsp;
/// Each group owns its lineup. Retain the existing fixed avatar and both true flags.
/// The old "level80" at tag3 was actually EidolonLevel: use the valid default0.
pub fn appendPeakRecord(rsp: *GetFriendBattleRecordDetailScRsp, group_id: u32, peak_id: u32, buff_id: u32) !void {
    const allocator = rsp.peak_records.allocator;
    var group = PeakGroupRecord.init(allocator);
    errdefer group.deinit();
    group.group_id = group_id;
    group.boss_record = PeakBossRecord{
        .buff_id = buff_id,
        .peak_id = peak_id,
        .is_hard_pass = true,
        .is_color_medal_got = true,
        .lineup = RecordLineup.init(allocator),
    };
    try group.boss_record.?.lineup.?.avatar_list.append(.{
        .id = 1508,
        .avatar_type = @enumFromInt(6),
    });
    try rsp.peak_records.append(group);
}
