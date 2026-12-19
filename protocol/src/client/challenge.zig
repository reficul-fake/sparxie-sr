// Same-version ChallengeModule and named challenge model consumer projection.
const std = @import("std");
const protobuf = @import("protobuf");
const fd = protobuf.fd;
const current = @import("root.zig");
const scene = @import("scene.zig");

pub const Challenge = @import("../generated/client.pb.zig").challenge__Challenge;

pub const ChallengeHistoryMaxLevel = @import("../generated/client.pb.zig").challenge__ChallengeHistoryMaxLevel;

pub const GetChallengeScRsp = @import("../generated/client.pb.zig").challenge__GetChallengeScRsp;

// Existing ID ranges and completion/score/level numbers are simulator policy.
// The old reward-display IDs must become actual target group enum values.
pub fn appendSimulated(rsp: *GetChallengeScRsp, id: u32) !void {
    const story = id > 20000 and id < 30000;
    const group_type: u32 = if (id <= 20000) 1 else if (story) 2 else 3;
    try rsp.challenge_list.ensureUnusedCapacity(1);
    try rsp.max_level_list.ensureUnusedCapacity(1);
    rsp.challenge_list.appendAssumeCapacity(.{
        .challenge_id = id,
        .target_bits = 7,
        .taken_reward_bits = 42,
        .score_first = if (story) 40000 else 0,
        .score_second = if (story) 40000 else 0,
    });
    rsp.max_level_list.appendAssumeCapacity(.{
        .group_type = group_type,
        .max_level = if (id <= 20000) 12 else 4,
    });
}

// Quit has no known fields; Leave's successful return code is field #4.
pub const QuitBattleScNotify = @import("../generated/client.pb.zig").challenge__QuitBattleScNotify;

pub const LeaveChallengeScRsp = @import("../generated/client.pb.zig").challenge__LeaveChallengeScRsp;

// Build every owned payload before the first send. Scene owns both nested copies.
// Named ChallengePeakModule -> network proxy waiter8932 -> send8929.
pub const LeaveChallengePeakCsReq = @import("../generated/client.pb.zig").challenge__LeaveChallengePeakCsReq;
pub const LeaveChallengePeakScRsp = @import("../generated/client.pb.zig").challenge__LeaveChallengePeakScRsp;

// Tierce request8998 is empty JPIMBJPMFBP; response8997 is HBFNNCGECMO, retcode tag7.
pub const LeaveChallengeTierceCsReq = @import("../generated/client.pb.zig").challenge__LeaveChallengeTierceCsReq;
pub const LeaveChallengeTierceScRsp = @import("../generated/client.pb.zig").challenge__LeaveChallengeTierceScRsp;

// Same-version named RestartChallengePeak and SetBossHardMode proxy paths.
pub const ReStartChallengePeakCsReq = @import("../generated/client.pb.zig").challenge__ReStartChallengePeakCsReq;

pub const ReStartChallengePeakScRsp = @import("../generated/client.pb.zig").challenge__ReStartChallengePeakScRsp;

pub const SetChallengePeakBossHardModeCsReq = @import("../generated/client.pb.zig").challenge__SetChallengePeakBossHardModeCsReq;

pub const SetChallengePeakBossHardModeScRsp = @import("../generated/client.pb.zig").challenge__SetChallengePeakBossHardModeScRsp;

// SetChallengePeakMonsterLineups8918 -> waiter8938 and group notify8911.
// Aliases cover fields this operation consumes/populates, not all Peak models.
pub const PeakMonsterLineup = @import("../generated/client.pb.zig").challenge__PeakMonsterLineup;
pub const SetChallengePeakMobLineupAvatarCsReq = @import("../generated/client.pb.zig").challenge__SetChallengePeakMobLineupAvatarCsReq;
pub const SetChallengePeakMobLineupAvatarScRsp = @import("../generated/client.pb.zig").challenge__SetChallengePeakMobLineupAvatarScRsp;
pub const PeakLineupUpdate = @import("../generated/client.pb.zig").challenge__PeakLineupUpdate;
pub const PeakGroupLineupUpdate = @import("../generated/client.pb.zig").challenge__PeakGroupLineupUpdate;
pub const ChallengePeakGroupDataUpdateScNotify = @import("../generated/client.pb.zig").challenge__ChallengePeakGroupDataUpdateScNotify;
pub fn peakLineupUpdate(allocator: std.mem.Allocator, req: SetChallengePeakMobLineupAvatarCsReq) !ChallengePeakGroupDataUpdateScNotify {
    var result = ChallengePeakGroupDataUpdateScNotify.init(allocator);
    errdefer result.deinit();
    result.challenge_peak_group = PeakGroupLineupUpdate.init(allocator);
    const group = &result.challenge_peak_group.?;
    group.peak_group_id = req.peak_group_id;
    // Retain the original simulator's completion/statistics policy.
    group.max_passed_normal_levels = 3;
    group.max_finished_normal_targets = 9;
    for (req.lineup_list.items) |lineup| {
        const peak = try group.peaks.addOne();
        peak.* = PeakLineupUpdate.init(allocator);
        peak.peak_id = lineup.peak_id;
        try peak.peak_avatar_id_list.appendSlice(lineup.peak_avatar_id_list.items);
    }
    return result;
}

// Named StartChallengePeak proxy -> request8920 / waiter8931.
pub const StartChallengePeakCsReq = @import("../generated/client.pb.zig").challenge__StartChallengePeakCsReq;
pub const StartChallengePeakScRsp = @import("../generated/client.pb.zig").challenge__StartChallengePeakScRsp;
pub const PeakStartMessages = struct {
    notify: scene.EnterSceneByServerScNotify,
    moves: std.ArrayList(scene.SceneEntityMoveScNotify),
    response: StartChallengePeakScRsp = .{},
    pub fn deinit(self: *@This()) void {
        self.notify.deinit();
        self.moves.deinit();
    }
};
/// Construct every payload before any send; the scene and lineup own their copies.
pub fn peakStartMessages(allocator: std.mem.Allocator, source: scene.SceneInfo, source_lineup: current.LineupInfo, anchor: ?scene.MotionInfo) !PeakStartMessages {
    var result = PeakStartMessages{
        .notify = try scene.notify(allocator, source, source_lineup),
        .moves = std.ArrayList(scene.SceneEntityMoveScNotify).init(allocator),
    };
    errdefer result.deinit();
    if (anchor) |motion| {
        for (source.entity_group_list.items) |group| {
            for (group.entity_list.items) |entity| {
                if (entity.entity) |kind| if (kind == .actor) {
                    try result.moves.append(.{
                        .entry_id = source.entry_id,
                        .motion = .{ .pos = if (motion.pos) |v| .{ .x = v.x, .y = v.y, .z = v.z } else null, .rot = if (motion.rot) |v| .{ .x = v.x, .y = v.y, .z = v.z } else null },
                    });
                };
            }
        }
    }
    return result;
}

// Named EnterChallenge / EnterStoryChallenge / EnterBossChallenge -> send1705.
pub const StartAvatarIdentifier = @import("../generated/client.pb.zig").challenge__StartAvatarIdentifier;
pub const StartStoryBuff = @import("../generated/client.pb.zig").challenge__StartStoryBuff;
pub const StartBossBuff = @import("../generated/client.pb.zig").challenge__StartBossBuff;
pub const StartBuffInfo = @import("../generated/client.pb.zig").challenge__StartBuffInfo;
pub const StartChallengeCsReq = @import("../generated/client.pb.zig").challenge__StartChallengeCsReq;
pub const StartChallengeScRsp = @import("../generated/client.pb.zig").challenge__StartChallengeScRsp;
pub const StartMessages = struct {
    response: StartChallengeScRsp,
    moves: std.ArrayList(scene.SceneEntityMoveScNotify),
    pub fn deinit(self: *@This()) void {
        self.response.deinit();
        self.moves.deinit();
    }
};
pub fn startMessages(allocator: std.mem.Allocator, source: scene.SceneInfo, source_lineup: current.LineupInfo, source_cur: current.cur_challenge.CurChallenge, anchor: ?scene.MotionInfo) !StartMessages {
    var result = StartMessages{
        .response = StartChallengeScRsp.init(allocator),
        .moves = std.ArrayList(scene.SceneEntityMoveScNotify).init(allocator),
    };
    errdefer result.deinit();
    result.response.scene = try source.dupe(allocator);
    result.response.cur_challenge = try source_cur.dupe(allocator);
    try result.response.lineup_list.ensureTotalCapacity(1);
    result.response.lineup_list.appendAssumeCapacity(try source_lineup.dupe(allocator));
    if (anchor) |motion| {
        for (source.entity_group_list.items) |group| {
            for (group.entity_list.items) |entity| {
                if (entity.entity) |kind| if (kind == .actor) {
                    try result.moves.append(.{
                        .entry_id = source.entry_id,
                        .motion = .{ .pos = if (motion.pos) |v| .{ .x = v.x, .y = v.y, .z = v.z } else null, .rot = if (motion.rot) |v| .{ .x = v.x, .y = v.y, .z = v.z } else null },
                    });
                };
            }
        }
    }
    return result;
}

// Named TakeCumulativeReward sender1768 and registered reward callback1764.
pub const TakeChallengeRewardCsReq = @import("../generated/client.pb.zig").challenge__TakeChallengeRewardCsReq;
pub const TakenChallengeRewardInfo = @import("../generated/client.pb.zig").challenge__TakenChallengeRewardInfo;
pub const TakeChallengeRewardScRsp = @import("../generated/client.pb.zig").challenge__TakeChallengeRewardScRsp;

// Tierce Start8983 / closed KLECENLPBJL response8973, named Start callback.
pub const TierceAvatarIdentifier = @import("../generated/client.pb.zig").challenge__TierceAvatarIdentifier;
pub const TierceStageInfo = @import("../generated/client.pb.zig").challenge__TierceStageInfo;
pub const StartChallengeTierceCsReq = @import("../generated/client.pb.zig").challenge__StartChallengeTierceCsReq;
// The original start has no pending settlement; optional raw PICLOAPOIBF#13 stays absent.
pub const TierceChallengeInfo = @import("../generated/client.pb.zig").challenge__TierceChallengeInfo;
pub const StartChallengeTierceScRsp = @import("../generated/client.pb.zig").challenge__StartChallengeTierceScRsp;
pub const TierceStartMessages = struct {
    response: StartChallengeTierceScRsp,
    moves: std.ArrayList(scene.SceneEntityMoveScNotify),
    pub fn deinit(self: *@This()) void {
        self.response.deinit();
        self.moves.deinit();
    }
};
pub fn tierceStartMessages(allocator: std.mem.Allocator, req: StartChallengeTierceCsReq, source: scene.SceneInfo, lineup: current.LineupInfo, anchor: ?scene.MotionInfo) !TierceStartMessages {
    var result = TierceStartMessages{ .response = StartChallengeTierceScRsp.init(allocator), .moves = std.ArrayList(scene.SceneEntityMoveScNotify).init(allocator) };
    errdefer result.deinit();
    result.response.challenge_tierce_info = TierceChallengeInfo.init(allocator);
    const info = &result.response.challenge_tierce_info.?;
    info.challenge_id = req.challenge_id;
    info.stage_index = req.stage_index;
    info.is_single_stage = req.is_single_stage;
    try info.lineup_list.ensureTotalCapacity(1);
    info.lineup_list.appendAssumeCapacity(try lineup.dupe(allocator));
    // GetChallengeLineupType's actual same-version three-entry table.
    info.lineup_list.items[0].extra_lineup_type = @enumFromInt(([_]i32{ 1, 3, 4 })[req.stage_index]);
    result.response.scene = try source.dupe(allocator);
    if (anchor) |motion| for (source.entity_group_list.items) |group| {
        for (group.entity_list.items) |entity| {
            if (entity.entity) |kind| if (kind == .actor) {
                try result.moves.append(.{ .entry_id = source.entry_id, .motion = .{ .pos = if (motion.pos) |v| .{ .x = v.x, .y = v.y, .z = v.z } else null, .rot = if (motion.rot) |v| .{ .x = v.x, .y = v.y, .z = v.z } else null } });
            };
        }
    };
    return result;
}

// Tierce proxy8978 -> closed GGCBEKKJCJN response8999 and SetLineup callback.
pub const SetChallengeTierceLineupCsReq = @import("../generated/client.pb.zig").challenge__SetChallengeTierceLineupCsReq;
pub const SetChallengeTierceLineupScRsp = @import("../generated/client.pb.zig").challenge__SetChallengeTierceLineupScRsp;

pub fn selectedLineup(self: StartChallengeCsReq, allocator: std.mem.Allocator, first: bool) !std.ArrayList(u32) {
    const typed = if (first) self.avatar_lineup_first.items else self.avatar_lineup_second.items;
    const packed_ids = if (first) self.first_lineup.items else self.second_lineup.items;
    if (typed.len != 0 and packed_ids.len != 0) return error.AmbiguousChallengeLineup;
    const count = if (typed.len != 0) typed.len else packed_ids.len;
    if (count == 0) return error.EmptyChallengeLineup;
    if (count > 4) return error.InvalidChallengeLineup;
    var ids = std.ArrayList(u32).init(allocator);
    errdefer ids.deinit();
    if (typed.len != 0) {
        for (typed) |avatar| {
            // The existing simulator constructs formal avatars, never trial instances.
            if (@intFromEnum(avatar.avatar_type) != 3) return error.UnsupportedChallengeAvatarType;
            if (avatar.GEMFJILOPLL == 0) return error.InvalidChallengeLineup;
            try ids.append(avatar.GEMFJILOPLL);
        }
    } else {
        for (packed_ids) |id| {
            if (id == 0) return error.InvalidChallengeLineup;
            try ids.append(id);
        }
    }
    return ids;
}

pub fn selectedBuff(self: StartChallengeCsReq, challenge_id: u32, first: bool) !u32 {
    const story = challenge_id > 20000 and challenge_id < 30000;
    const boss = challenge_id > 30000;
    if (!story and !boss) return 0;
    const stage = self.stage_info orelse return error.MissingChallengeBuff;
    const mode = stage.mode orelse return error.MissingChallengeBuff;
    // Retain the original node selection policy; raw aliases do not claim original names.
    if (story) {
        if (mode != .story) return error.WrongChallengeBuffMode;
        return if (first) mode.story.JKEOJBIKIKE else mode.story.IDDJKMCKIHO;
    }
    if (mode != .boss) return error.WrongChallengeBuffMode;
    return if (first) mode.boss.JKEOJBIKIKE else mode.boss.IDDJKMCKIHO;
}

pub fn validateTierceStageInfo(self: TierceStageInfo) !void {
    if (self.lineup.items.len == 0) return error.EmptyChallengeLineup;
    if (self.lineup.items.len > 4) return error.InvalidChallengeLineup;
    for (self.lineup.items) |avatar| {
        if (avatar.id == 0) return error.InvalidChallengeLineup;
        if (@intFromEnum(avatar.avatar_type) != 3) return error.UnsupportedChallengeAvatarType;
    }
}

pub fn validateStartChallengeTierce(self: StartChallengeTierceCsReq) !void {
    if (self.challenge_id == 0 or self.stage_index >= 3) return error.InvalidChallengeTierceStage;
    if (self.is_single_stage) {
        if (self.stage_info_list.items.len != 0) return error.AmbiguousChallengeLineup;
    } else {
        if (self.stage_info_list.items.len > 3 or self.stage_index >= self.stage_info_list.items.len)
            return error.InvalidChallengeTierceStage;
        for (self.stage_info_list.items) |stage| try validateTierceStageInfo(stage);
    }
}

pub fn validateSetChallengeTierceLineup(self: SetChallengeTierceLineupCsReq) !void {
    if (self.challenge_id == 0 or self.stage_info_list.items.len > 3) return error.InvalidChallengeTierceStage;
    for (self.stage_info_list.items) |stage| {
        // Saving an empty team/list is allowed; entering it is checked separately.
        if (stage.lineup.items.len > 4) return error.InvalidChallengeLineup;
        for (stage.lineup.items) |avatar| {
            if (avatar.id == 0) return error.InvalidChallengeLineup;
            if (@intFromEnum(avatar.avatar_type) != 3) return error.UnsupportedChallengeAvatarType;
        }
    }
}
