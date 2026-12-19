const std = @import("std");
const protocol = @import("protocol");
const Session = @import("../Session.zig");
const Packet = @import("../Packet.zig");

const ConfigManager = @import("../manager/config_mgr.zig");
const Logic = @import("../utils/logic.zig");

const ArrayList = std.ArrayList;
const Allocator = std.mem.Allocator;
const CmdID = protocol.CmdID;

const challenge_config = &ConfigManager.global_game_config_cache.challenge_maze_config;
const entrance_config = &ConfigManager.global_game_config_cache.map_entrance_config;
const maze_config = &ConfigManager.global_game_config_cache.maze_config;
const peak_config = &ConfigManager.global_game_config_cache.challenge_peak_config;
const challenge_tierce = &ConfigManager.global_game_config_cache.challenge_tierce_config;
const peak_boss_config = &ConfigManager.global_game_config_cache.challenge_peak_boss_config;

pub const ChallengeManager = struct {
    allocator: std.mem.Allocator,
    pub fn init(allocator: std.mem.Allocator) ChallengeManager {
        return ChallengeManager{ .allocator = allocator };
    }
    // Entry preflight prevents the old builder from publishing zero/stale scene IDs
    // or indexing an empty configured monster/event list. Queries keep their existing path.
    pub fn validateChallengeScene(challenge_id: u32, first: bool) !void {
        for (challenge_config.challenge_config.items) |row| {
            if (row.id != challenge_id) continue;
            const entry_id = if (first) row.map_entrance_id else row.map_entrance_id2;
            const group_id = if (first) row.maze_group_id1 else row.maze_group_id2 orelse return error.MissingChallengeSceneConfig;
            const monsters = if (first) row.npc_monster_id_list1.items else row.npc_monster_id_list2.items;
            const events = if (first) row.event_id_list1.items else row.event_id_list2.items;
            if (entry_id == 0 or group_id == 0 or monsters.len == 0 or events.len == 0)
                return error.MissingChallengeSceneConfig;
            for (entrance_config.map_entrance_config.items) |entrance| {
                if (entrance.id != entry_id) continue;
                for (maze_config.maze_plane_config.items) |maze| {
                    if (Logic.contains(&maze.floor_id_list, entrance.floor_id) and
                        entrance.floor_id != 0 and maze.challenge_plane_id != 0) return;
                }
            }
            return error.MissingChallengeSceneConfig;
        }
        return error.MissingChallengeSceneConfig;
    }
    pub fn createChallenge(
        self: *ChallengeManager,
        challenge_id: u32,
        buff_id: u32,
    ) !protocol.CurChallenge {
        var cur_challenge_info = protocol.CurChallenge.init(self.allocator);
        cur_challenge_info.challenge_id = challenge_id;
        cur_challenge_info.score_first = if (challenge_id > 20000 and challenge_id < 30000) 40000 else 0;
        cur_challenge_info.score_second = 0;
        cur_challenge_info.status = @enumFromInt(@intFromEnum(protocol.ChallengeStatus.CHALLENGE_DOING));
        cur_challenge_info.extra_lineup_type = @enumFromInt(@intFromEnum(if (Logic.CustomMode().FirstNode()) protocol.ExtraLineupType.LINEUP_CHALLENGE else protocol.ExtraLineupType.LINEUP_CHALLENGE_2));
        if (Logic.CustomMode().FirstNode()) {
            for (challenge_config.challenge_config.items) |challengeConf| {
                if (challengeConf.id == challenge_id) {
                    std.debug.print("TRACING CONFIG ID {} WITH CHALLENGE ID {}\n", .{ challengeConf.id, challenge_id });
                    for (entrance_config.map_entrance_config.items) |entrance| {
                        if (entrance.id == challengeConf.map_entrance_id) {
                            for (maze_config.maze_plane_config.items) |maze| {
                                if (Logic.contains(&maze.floor_id_list, entrance.floor_id)) {
                                    if (challenge_id > 20000 and challenge_id < 30000) {
                                        var story_buff = protocol.ChallengeStoryBuffList{
                                            .buff_list = ArrayList(u32).init(self.allocator),
                                        };
                                        try story_buff.buff_list.append(buff_id);
                                        try story_buff.buff_list.append(challengeConf.maze_buff_id);
                                        try Logic.Challenge().AddBlessing(story_buff.buff_list.items);
                                        cur_challenge_info.stage_info = .{
                                            .mode = .{
                                                .story = story_buff,
                                            },
                                        };
                                        Logic.Challenge().SetChallengeMode(1);
                                    } else if (challenge_id > 30000) {
                                        var boss_buff = protocol.ChallengeBossBuffList{
                                            .buff_list = ArrayList(u32).init(self.allocator),
                                            .OMKCOMCNOFP = 1,
                                        };
                                        try boss_buff.buff_list.append(buff_id);
                                        try boss_buff.buff_list.append(challengeConf.maze_buff_id);
                                        try Logic.Challenge().AddBlessing(boss_buff.buff_list.items);
                                        cur_challenge_info.stage_info = .{
                                            .mode = .{
                                                .boss = boss_buff,
                                            },
                                        };
                                        Logic.Challenge().SetChallengeMode(2);
                                    }
                                    Logic.Challenge().SetChallengeInfo(
                                        entrance.floor_id,
                                        maze.world_id,
                                        challengeConf.npc_monster_id_list1.items[challengeConf.npc_monster_id_list1.items.len - 1],
                                        challengeConf.event_id_list1.items[challengeConf.event_id_list1.items.len - 1],
                                        challengeConf.maze_group_id1,
                                        challengeConf.maze_group_id1,
                                        maze.challenge_plane_id,
                                        challengeConf.map_entrance_id,
                                    );
                                }
                            }
                        }
                    }
                }
            }
        } else {
            for (challenge_config.challenge_config.items) |challengeConf| {
                if (challengeConf.id == challenge_id) {
                    std.debug.print("TRACING CONFIG ID {} WITH CHALLENGE ID {}\n", .{ challengeConf.id, challenge_id });
                    for (entrance_config.map_entrance_config.items) |entrance| {
                        if (entrance.id == challengeConf.map_entrance_id2) {
                            for (maze_config.maze_plane_config.items) |maze| {
                                if (Logic.contains(&maze.floor_id_list, entrance.floor_id)) {
                                    if (challengeConf.maze_group_id2) |id| {
                                        if (challenge_id > 20000 and challenge_id < 30000) {
                                            var story_buff = protocol.ChallengeStoryBuffList{
                                                .buff_list = ArrayList(u32).init(self.allocator),
                                            };
                                            try story_buff.buff_list.append(challengeConf.maze_buff_id);
                                            try story_buff.buff_list.append(buff_id);
                                            try Logic.Challenge().AddBlessing(story_buff.buff_list.items);
                                            cur_challenge_info.stage_info = .{
                                                .mode = .{
                                                    .story = story_buff,
                                                },
                                            };
                                            Logic.Challenge().SetChallengeMode(1);
                                        } else if (challenge_id > 30000) {
                                            var boss_buff = protocol.ChallengeBossBuffList{
                                                .buff_list = ArrayList(u32).init(self.allocator),
                                                .OMKCOMCNOFP = 1,
                                            };
                                            try boss_buff.buff_list.append(challengeConf.maze_buff_id);
                                            try boss_buff.buff_list.append(buff_id);
                                            try Logic.Challenge().AddBlessing(boss_buff.buff_list.items);
                                            cur_challenge_info.stage_info = .{
                                                .mode = .{
                                                    .boss = boss_buff,
                                                },
                                            };
                                            Logic.Challenge().SetChallengeMode(2);
                                        }
                                        Logic.Challenge().SetChallengeInfo(
                                            entrance.floor_id,
                                            maze.world_id,
                                            challengeConf.npc_monster_id_list2.items[challengeConf.npc_monster_id_list2.items.len - 1],
                                            challengeConf.event_id_list2.items[challengeConf.event_id_list2.items.len - 1],
                                            id,
                                            id,
                                            maze.challenge_plane_id,
                                            challengeConf.map_entrance_id2,
                                        );
                                    } else {
                                        std.debug.print("THIS CHALLENGE ID: {} DOES NOT SUPPORT 2ND NODE. PLEASE DO COMMAND /node TO SWITCH BACK TO FIRST NODE\n", .{challenge_id});
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }
        return cur_challenge_info;
    }
    pub fn createChallengePeak(
        _: *ChallengeManager,
        challenge_peak_id: u32,
        buff_id: u32,
    ) !void {
        for (peak_config.challenge_peak.items) |peak| {
            if (peak.id == challenge_peak_id) {
                if (peak.map_entrance_id == 0 or peak.maze_group_id == 0 or
                    peak.npc_monster_id_list.items.len == 0 or peak.event_id_list.items.len == 0)
                {
                    return error.MissingChallengeSceneConfig;
                }
                for (entrance_config.map_entrance_config.items) |entrance| {
                    if (entrance.id == peak.map_entrance_id) {
                        if (buff_id != 0) try Logic.Challenge().AddBlessing(&[_]u32{buff_id});
                        if (Logic.Challenge().ChallengePeakHard()) {
                            for (peak_boss_config.challenge_peak_boss_config.items) |boss| {
                                if (boss.id == challenge_peak_id) try Logic.Challenge().AddBlessing(boss.hard_tag_list.items);
                            }
                        } else {
                            try Logic.Challenge().AddBlessing(peak.tag_list.items);
                        }
                        Logic.Challenge().SetChallengePeakInfo(
                            entrance.floor_id,
                            peak.npc_monster_id_list.items[peak.npc_monster_id_list.items.len - 1],
                            Logic.Challenge().CalChallengePeakEventID(peak.event_id_list.items[peak.event_id_list.items.len - 1]),
                            peak.maze_group_id,
                            peak.maze_group_id,
                            entrance.plane_id,
                            peak.map_entrance_id,
                        );
                        return;
                    }
                }
            }
        }
        return error.MissingChallengeSceneConfig;
    }
    pub fn validateTierceScene(challenge_id: u32, stage_index: u32) !void {
        if (challenge_id == 0 or stage_index >= 3) return error.InvalidChallengeTierceStage;
        for (challenge_tierce.challenge_tierce.items) |tierce| {
            if (tierce.id != challenge_id) continue;
            for (challenge_config.challenge_config.items) |row| {
                if (row.id != challenge_id - 1) continue;
                const monsters = switch (stage_index) {
                    0 => row.npc_monster_id_list1.items,
                    1 => row.npc_monster_id_list2.items,
                    2 => tierce.npc_monster_id_list.items,
                    else => unreachable,
                };
                const events = switch (stage_index) {
                    0 => row.event_id_list1.items,
                    1 => row.event_id_list2.items,
                    2 => tierce.event_id_list.items,
                    else => unreachable,
                };
                if (monsters.len == 0 or events.len == 0) return error.MissingChallengeSceneConfig;
                // Preserve the original Tierce start's entrance/group policy.
                if (row.map_entrance_id == 0 or row.maze_group_id1 == 0) return error.MissingChallengeSceneConfig;
                for (entrance_config.map_entrance_config.items) |entrance| {
                    if (entrance.id != row.map_entrance_id) continue;
                    for (maze_config.maze_plane_config.items) |maze| {
                        if (entrance.floor_id != 0 and maze.challenge_plane_id != 0 and
                            Logic.contains(&maze.floor_id_list, entrance.floor_id)) return;
                    }
                }
                return error.MissingChallengeSceneConfig;
            }
        }
        return error.MissingChallengeSceneConfig;
    }
    pub fn createChallengeTierce(
        self: *ChallengeManager,
        challenge_id: u32,
        is_single_stage: bool,
        stage_index: u32,
        buff_id: u32,
        lineup: protocol.LineupInfo,
    ) !protocol.client.challenge.TierceChallengeInfo {
        var challenge_tierce_info = protocol.client.challenge.TierceChallengeInfo.init(self.allocator);
        challenge_tierce_info.challenge_id = challenge_id;
        challenge_tierce_info.is_single_stage = is_single_stage;
        try challenge_tierce_info.lineup_list.append(lineup);

        for (challenge_config.challenge_config.items) |challengeConf| {
            for (challenge_tierce.challenge_tierce.items) |tierce| {
                if (challengeConf.id == challenge_id - 1 and tierce.id == challenge_id) {
                    std.debug.print("CHALLENGE CONFIG ID: {}, CHALLENGE TIERCE CONFIG ID: {} CHALLENGE TIERCE ID: {}\n", .{ challengeConf.id, tierce.id, challenge_id });
                    for (entrance_config.map_entrance_config.items) |entrance| {
                        if (entrance.id == challengeConf.map_entrance_id) {
                            for (maze_config.maze_plane_config.items) |maze| {
                                if (Logic.contains(&maze.floor_id_list, entrance.floor_id)) {
                                    if (challenge_id > 20000 and challenge_id < 30000) {
                                        var story_buff = ArrayList(u32).init(self.allocator);
                                        try story_buff.append(buff_id);
                                        try story_buff.append(challengeConf.maze_buff_id);
                                        try Logic.Challenge().AddBlessing(story_buff.items);
                                        Logic.Challenge().SetChallengeMode(1);
                                    } else if (challenge_id > 30000) {
                                        var boss_buff = ArrayList(u32).init(self.allocator);
                                        try boss_buff.append(buff_id);
                                        try boss_buff.append(challengeConf.maze_buff_id);
                                        try Logic.Challenge().AddBlessing(boss_buff.items);
                                        Logic.Challenge().SetChallengeMode(2);
                                    }
                                    const StageParams = struct {
                                        npc_monster_id: u32,
                                        event_id: u32,
                                        maze_group_id: u32,
                                        map_entrance_id: u32,
                                    };

                                    const params: ?StageParams = switch (stage_index) {
                                        0 => .{
                                            .npc_monster_id = challengeConf.npc_monster_id_list1.items[challengeConf.npc_monster_id_list1.items.len - 1],
                                            .event_id = challengeConf.event_id_list1.items[challengeConf.event_id_list1.items.len - 1],
                                            .maze_group_id = challengeConf.maze_group_id1,
                                            .map_entrance_id = challengeConf.map_entrance_id,
                                        },
                                        1 => .{
                                            .npc_monster_id = challengeConf.npc_monster_id_list2.items[challengeConf.npc_monster_id_list2.items.len - 1],
                                            .event_id = challengeConf.event_id_list2.items[challengeConf.event_id_list2.items.len - 1],
                                            .maze_group_id = challengeConf.maze_group_id1,
                                            .map_entrance_id = challengeConf.map_entrance_id,
                                        },
                                        2 => .{
                                            .npc_monster_id = tierce.npc_monster_id_list.items[tierce.npc_monster_id_list.items.len - 1],
                                            .event_id = tierce.event_id_list.items[tierce.event_id_list.items.len - 1],
                                            .maze_group_id = challengeConf.maze_group_id1,
                                            .map_entrance_id = challengeConf.map_entrance_id,
                                        },
                                        else => null,
                                    };

                                    if (params) |p| {
                                        Logic.Challenge().SetChallengeInfo(
                                            entrance.floor_id,
                                            maze.world_id,
                                            p.npc_monster_id,
                                            p.event_id,
                                            p.maze_group_id,
                                            p.maze_group_id,
                                            maze.challenge_plane_id,
                                            p.map_entrance_id,
                                        );
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }
        return challenge_tierce_info;
    }
};

pub fn deinitCurChallenge(challenge: *protocol.CurChallenge) void {
    challenge.deinit();
}
