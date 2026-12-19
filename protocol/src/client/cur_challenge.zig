const std = @import("std");
const protobuf = @import("protobuf");
const lineup = @import("lineup.zig");
const fd = protobuf.fd;

// Recovered enum spellings; consumer names do not recover original proto names.
pub const FENMFIBCEMO = @import("../generated/client.pb.zig").cur_challenge__FENMFIBCEMO;

pub const StoryBuffList = @import("../generated/client.pb.zig").cur_challenge__StoryBuffList;

pub const BossBuffList = @import("../generated/client.pb.zig").cur_challenge__BossBuffList;

pub const CurrentBuffInfo = @import("../generated/client.pb.zig").cur_challenge__CurrentBuffInfo;

pub const CurChallenge = @import("../generated/client.pb.zig").cur_challenge__CurChallenge;

pub const GetCurChallengeScRsp = @import("../generated/client.pb.zig").cur_challenge__GetCurChallengeScRsp;

/// The response owns its buff lists, lineup strings and avatars after the source arena ends.
pub fn response(a: std.mem.Allocator, source: ?CurChallenge, source_lineups: []const lineup.LineupInfo) !GetCurChallengeScRsp {
    var result = GetCurChallengeScRsp.init(a);
    errdefer result.deinit();
    if (source) |cur| result.cur_challenge = try cur.dupe(a);
    try result.lineup_list.ensureTotalCapacity(source_lineups.len);
    for (source_lineups) |item| {
        result.lineup_list.appendAssumeCapacity(try item.dupe(a));
    }
    return result;
}
