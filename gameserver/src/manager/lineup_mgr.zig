const std = @import("std");
const protocol = @import("protocol");
const ConfigManager = @import("../manager/config_mgr.zig");
const Logic = @import("../utils/logic.zig");

const ArrayList = std.ArrayList;
const Allocator = std.mem.Allocator;

const config = &ConfigManager.global_game_config_cache.game_config;

pub fn resolveAvatarId(id: u32) u32 {
    return config.avatarProfile().resolveAvatarId(id);
}
pub const BattleRoster = struct { ids: [4]u32 = .{ 0, 0, 0, 0 }, count: usize = 0, leader_index: u32 = 0 };
pub fn battleRoster(allocator: Allocator) !BattleRoster {
    var manager = LineupManager.init(allocator);
    const lineup = try manager.createLineup();
    defer lineup.deinit();
    var result = BattleRoster{};
    for (0..4) |position| for (lineup.avatar_list.items) |avatar| {
        if (avatar.slot != position) continue;
        if (avatar.slot == lineup.leader_slot) result.leader_index = @intCast(result.count);
        result.ids[result.count] = resolveAvatarId(avatar.id);
        result.count += 1;
    };
    return result;
}

// Query construction does not select or replace a battle lineup.
pub fn currentLineup(state: *const @import("../LineupState.zig"), fallback_leader: u32, allocator: Allocator) !protocol.LineupInfo {
    if (state.current()) |entry| return entry.toWire(allocator, config.avatarProfile());
    var manager = LineupManager.init(allocator);
    var lineup = try manager.createLineup();
    if (config.active_lineup == null) lineup.leader_slot = fallback_leader;
    return lineup;
}

pub const LineupManager = struct {
    allocator: Allocator,
    pub fn init(allocator: Allocator) LineupManager {
        return LineupManager{ .allocator = allocator };
    }
    pub fn createLineup(self: *LineupManager) !protocol.LineupInfo {
        if (config.active_lineup) |entry| return entry.toWire(self.allocator, config.avatarProfile());
        var ids = ArrayList(u32).init(self.allocator);
        defer ids.deinit();
        var picked_mc = false;
        var picked_m7th = false;
        for (config.avatar_config.items) |avatarConf| {
            if (ids.items.len >= 4) break;
            const id = switch (@import("../AvatarProfile.zig").baseAvatarId(avatarConf.id)) {
                8001 => if (!picked_mc) blk: {
                    picked_mc = true;
                    break :blk config.avatarProfile().main_character;
                } else continue,
                1001 => if (!picked_m7th) blk: {
                    picked_m7th = true;
                    break :blk config.avatarProfile().march_7th;
                } else continue,
                else => avatarConf.id,
            };
            try ids.append(id);
        }
        return try buildLineup(self.allocator, ids.items, null);
    }
};

pub const ChallengeLineupManager = struct {
    allocator: Allocator,
    pub fn init(allocator: Allocator) ChallengeLineupManager {
        return ChallengeLineupManager{ .allocator = allocator };
    }
    pub fn createPeakLineup(self: *ChallengeLineupManager, avatar_list: ArrayList(u32)) !protocol.LineupInfo {
        return try buildLineup(self.allocator, avatar_list.items, .LINEUP_CHALLENGE);
    }
    pub fn createLineup(self: *ChallengeLineupManager, avatar_list: ArrayList(u32)) !protocol.LineupInfo {
        const t = if (Logic.CustomMode().FirstNode())
            protocol.ExtraLineupType.LINEUP_CHALLENGE
        else
            protocol.ExtraLineupType.LINEUP_CHALLENGE_2;
        return try buildLineup(self.allocator, avatar_list.items, t);
    }
};

pub fn buildLineup(
    allocator: Allocator,
    ids: []const u32,
    extra_type: ?protocol.ExtraLineupType,
) !protocol.LineupInfo {
    var lineup = protocol.LineupInfo.init(allocator);
    errdefer lineup.deinit();
    lineup.mp = 5;
    lineup.max_mp = 5;
    if (extra_type) |t| {
        lineup.extra_lineup_type = @enumFromInt(@intFromEnum(t));
    } else {
        lineup.name = .{ .Const = "Himeko•NovaSR" };
    }

    for (ids, 0..) |id, idx| {
        var avatar = protocol.LineupAvatar.init(allocator);
        avatar.id = resolveAvatarId(id);
        if (id == 1408 or id == 1510) {
            lineup.mp = 7;
            lineup.max_mp = 7;
        }
        avatar.slot = @intCast(idx);
        avatar.satiety = 0;
        avatar.hp = 10000;
        avatar.sp_bar = .{ .cur_sp = 10000, .max_sp = 10000 };
        avatar.avatar_type = @enumFromInt(3);
        try lineup.avatar_list.append(avatar);
    }
    return lineup;
}
