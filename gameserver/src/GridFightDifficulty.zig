const std = @import("std");
const Json = @import("data/json_resource.zig");
const Self = @This();

const Division = struct {
    id: u32,
    counts: [4]u32 = @splat(0),
    level: u32 = 0,
    enemy_level: u32 = 0,
};
const Quality = enum { Silver, Gold, Prismatic };
const AugmentDifficulty = struct { DivisionLevel: u32, Quality: Quality, EnemyDiffLvAdd: u32 };
pub const Plan = struct { ids: [4]u32 = undefined, count: usize = 0 };
divisions: std.ArrayList(Division),
pools: [4]std.ArrayList(u32),
augment_difficulty: std.ArrayList(AugmentDifficulty),
begin_injury_from: ?u32 = null,

pub fn load(a: std.mem.Allocator, directory: []const u8, season_id: u32) !Self {
    const DivisionRow = struct { DivisionID: u32, SeasonID: u32, AffixChooseNumList: []const u32, UniqueEnvironmentDescList: []const []const u8, EnemyDifficultyLevel: u32 = 0 };
    const DivisionInfo = struct { ID: u32, DivisionLevel: u32 };
    const AffixRow = struct { ID: u32 };
    const division_path = try std.fs.path.join(a, &.{ directory, "GridFightDivisionStage.json" });
    defer a.free(division_path);
    const affix_path = try std.fs.path.join(a, &.{ directory, "GridFightAffixConfig.json" });
    defer a.free(affix_path);
    const divisions = try Json.load([]const DivisionRow, a, division_path);
    defer divisions.deinit();
    const affixes = try Json.load([]const AffixRow, a, affix_path);
    defer affixes.deinit();
    const info_path = try std.fs.path.join(a, &.{ directory, "GridFightDivisionInfo.json" });
    defer a.free(info_path);
    const infos = try Json.load([]const DivisionInfo, a, info_path);
    defer infos.deinit();
    const augment_path = try std.fs.path.join(a, &.{ directory, "GridFightAugmentMonster.json" });
    defer a.free(augment_path);
    const augments = try Json.load([]const AugmentDifficulty, a, augment_path);
    defer augments.deinit();
    var result = Self{ .divisions = std.ArrayList(Division).init(a), .pools = undefined, .augment_difficulty = std.ArrayList(AugmentDifficulty).init(a) };
    for (&result.pools) |*pool| pool.* = std.ArrayList(u32).init(a);
    errdefer result.deinit();

    try result.augment_difficulty.appendSlice(augments.value);
    for (divisions.value) |row| {
        if (row.SeasonID != season_id) continue;
        // Unique descriptions introduce rules inherited by higher divisions.
        for (row.UniqueEnvironmentDescList) |desc| {
            if (std.mem.eql(u8, desc, "GridFight_EnvironmentDesc_BeginInjury")) {
                if (result.begin_injury_from == null or row.DivisionID < result.begin_injury_from.?) result.begin_injury_from = row.DivisionID;
            }
        }
        if (row.AffixChooseNumList.len > 4) return error.InvalidGridFightAffixCount;
        var division = Division{ .id = row.DivisionID, .enemy_level = row.EnemyDifficultyLevel };
        for (infos.value) |info| if (info.ID == row.DivisionID) {
            division.level = info.DivisionLevel;
            break;
        };
        @memcpy(division.counts[0..row.AffixChooseNumList.len], row.AffixChooseNumList);
        var total: u32 = 0;
        for (division.counts) |count| total += count;
        if (total > 4) return error.InvalidGridFightAffixCount;
        try result.divisions.append(division);
    }
    for (affixes.value) |row| {
        // ConstCommon.GridFight_TanTao_AffixList marks these as a special family.
        if (row.ID >= 1006 and row.ID <= 1009) continue;
        var base = row.ID;
        // 40140..40146 are valid fourth-group elemental variants, not group40.
        while (base >= 10000) base /= 10;
        const group = base / 1000;
        if (group >= 1 and group <= 4) try result.pools[group - 1].append(row.ID);
    }
    return result;
}

// BeginInjury reduces starting HP, not the maximum or every resume snapshot.
// The amount is simulator configuration while the backend script is unavailable.
pub fn startingHp(self: *const Self, division_id: u32, base_hp: u32, injury_cost: u32) u32 {
    if (self.begin_injury_from) |first| {
        if (division_id >= first) return base_hp -| injury_cost;
    }
    return base_hp;
}

// Difficulty is a client table index, not SceneMonsterParam.level. Keep the
// strategy-quality charge separate so Foresight can waive only its later grants.
pub fn augmentIncrease(self: *const Self, division_id: u32, quality: []const u8) !u32 {
    const wanted = std.meta.stringToEnum(Quality, quality) orelse return error.InvalidGridFightAugmentQuality;
    for (self.divisions.items) |division| {
        if (division.id != division_id) continue;
        for (self.augment_difficulty.items) |row| {
            if (row.DivisionLevel == division.level and row.Quality == wanted) return row.EnemyDiffLvAdd;
        }
        return error.MissingGridFightAugmentDifficulty;
    }
    return error.InvalidGridFightDivision;
}

pub fn enemyLevel(self: *const Self, division_id: u32, quality_increase: u32, owned: []const u32, streak: u32, boss_or_encounter: bool) !u32 {
    for (self.divisions.items) |division| {
        if (division.id != division_id) continue;
        var level: i64 = @as(i64, division.enemy_level) + quality_increase;
        for (owned) |id| switch (id) {
            151001 => level -= 3,
            151101 => if (boss_or_encounter) {
                level -= 4;
            },
            260601 => level -= 5,
            302401 => level += streak,
            else => {},
        };
        return @intCast(@max(0, level));
    }
    return error.InvalidGridFightDivision;
}

pub fn deinit(self: *Self) void {
    self.augment_difficulty.deinit();
    self.divisions.deinit();
    for (&self.pools) |*pool| pool.deinit();
}

// The authored counts are exact. Grouping by ID prefix and uniform sampling are
// simulator policy: the client does not contain the official backend's pools.
// Roll once per Start; snapshots and settlement reuse the resulting IDs.
pub fn roll(self: *const Self, random: std.Random, division_id: u32) !Plan {
    for (self.divisions.items) |division| {
        if (division.id != division_id) continue;
        var plan = Plan{};
        for (division.counts, self.pools) |count, pool| {
            if (count == 0) continue;
            if (count > pool.items.len) return error.MissingGridFightAffixCandidates;
            const selected = plan.ids[plan.count..][0..count];
            for (pool.items, 0..) |id, i| {
                if (i < count) selected[i] = id else {
                    const slot = random.uintLessThan(usize, i + 1);
                    if (slot < count) selected[slot] = id;
                }
            }
            plan.count += count;
        }
        return plan;
    }
    return error.InvalidGridFightDivision;
}
