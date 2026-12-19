//! Camp-backed monster waves for the explicit server simulation policy.
//! Camp.MonsterList authors membership, not weights or a complete encounter.
//! FormationWave only supplies simultaneous-team limits1..5; it does not
//! author wave recipes. Battle wave parameter11 carries this simultaneous limit.
const std = @import("std");
const Json = @import("data/json_resource.zig");
const Self = @This();

pub const max_waves = 3;
pub const max_monsters = 12;
// Standalone Trotter entry; reward-theme BigPuman variants keep their HP-phase rewards.
pub const talent_trotter_id: u32 = 800205075;
// Standalone monster; native MonsterTag_4.0_1001 listens for this exact ID.
pub const time_assassin_id: u32 = 4032028;

pub const CampRow = struct {
    ID: u32,
    MonsterList: []const u32 = &.{},
    SeasonID: u32,
    IfRandomEnabled: u32 = 0,
    InitialRandomCode: u32 = 0,
};
const MonsterRow = struct { MonsterID: u32, MonsterTier: u32 };

pub const NodeType = enum {
    monster,
    camp_monster,
    elite_branch,
    boss,

    pub fn fromText(value: []const u8) !NodeType {
        if (std.mem.eql(u8, value, "Monster")) return .monster;
        if (std.mem.eql(u8, value, "CampMonster")) return .camp_monster;
        if (std.mem.eql(u8, value, "EliteBranch")) return .elite_branch;
        if (std.mem.eql(u8, value, "Boss")) return .boss;
        return error.InvalidGridFightMonsterNodeType;
    }
};

pub const RewardTheme = enum { puman, super_puman };

pub const Request = struct {
    season_id: u32,
    camp_id: u32,
    node_type: NodeType,
    // Explicit fixed stars are retained for fixtures; production uses random stars.
    star: ?u32 = null,
    chapter_id: u32 = 1,
    wave_count: usize = 2,
    reward_theme: ?RewardTheme = null,
    talent_trotter_chance: f64 = 0,
    time_assassin: bool = false,
    reward_profile: ?*const @import("GridFightMonsterLoot.zig").RewardProfile = null,
};

pub const Monster = struct { monster_id: u32 = 0, star: u32 = 0 };
pub const Wave = struct {
    count: usize = 0,
    max_teammate_count: u32 = 3,
    monsters: [max_monsters]Monster = [_]Monster{.{}} ** max_monsters,

    // Previous saves contain five array entries. Accept that stored prefix
    // rather than invalidating a game when the wave capacity grows to twelve.
    pub fn jsonParse(a: std.mem.Allocator, source: anytype, options: std.json.ParseOptions) std.json.ParseError(@TypeOf(source.*))!@This() {
        const Stored = struct { count: usize = 0, max_teammate_count: u32 = 3, monsters: []const Monster };
        const saved = try std.json.innerParse(Stored, a, source, options);
        if (saved.monsters.len > max_monsters or saved.count > saved.monsters.len) return error.UnexpectedToken;
        var result = @This(){ .count = saved.count, .max_teammate_count = saved.max_teammate_count };
        @memcpy(result.monsters[0..saved.monsters.len], saved.monsters);
        return result;
    }
};
/// Freeze once at node entry. Both preview and battle consume this same value;
/// saving or retrying a battle must not sample the camp again.
pub const Plan = struct {
    camp_id: u32 = 0,
    talent_trotter: bool = false,
    // Keep the original roster and freeze replacement slots. Removing Affix4013
    // then restores the original monsters without changing count or progress.
    time_assassin_mask: [max_waves]u16 = .{0} ** max_waves,
    wave_count: usize = 0,
    waves: [max_waves]Wave = [_]Wave{.{}} ** max_waves,

    fn soloBoss(camp_id: u32, monster: Monster) Plan {
        var result = Plan{ .camp_id = camp_id, .wave_count = 1 };
        result.waves[0] = .{ .count = 1, .max_teammate_count = 1 };
        result.waves[0].monsters[0] = monster;
        return result;
    }

    // The map preview already identified the first monster of the last wave
    // as the boss. Preserve its identity and star across a saved run.
    pub fn normalizeBoss(self: *Plan) void {
        if (self.wave_count == 0) return;
        self.* = soloBoss(self.camp_id, self.waves[self.wave_count - 1].monsters[0]);
    }
};

camps: std.json.Parsed([]const CampRow),
monsters: std.json.Parsed([]const MonsterRow),

fn loadResource(comptime T: type, a: std.mem.Allocator, directory: []const u8, name: []const u8) !std.json.Parsed(T) {
    const path = try std.fs.path.join(a, &.{ directory, name });
    defer a.free(path);
    return Json.load(T, a, path);
}

pub fn load(a: std.mem.Allocator, directory: []const u8) !Self {
    const camps = try loadResource([]const CampRow, a, directory, "GridFightCamp.json");
    errdefer camps.deinit();
    const monsters = try loadResource([]const MonsterRow, a, directory, "GridFightMonster.json");
    return .{ .camps = camps, .monsters = monsters };
}

pub fn deinit(self: *Self) void {
    self.camps.deinit();
    self.monsters.deinit();
}

pub fn camp(self: *const Self, id: u32) !*const CampRow {
    for (self.camps.value) |*row| if (row.ID == id) return row;
    return error.InvalidGridFightCamp;
}

fn tier(self: *const Self, id: u32) ?u32 {
    for (self.monsters.value) |row| if (row.MonsterID == id) return row.MonsterTier;
    return null;
}

const Group = enum {
    small,
    small_one,
    small_two,
    elite,
    boss,
    final_boss,

    fn matches(self: Group, value: u32) bool {
        return switch (self) {
            .small => value == 1 or value == 2,
            .small_one => value == 1,
            .small_two => value == 2,
            .elite => value == 3,
            .boss => value == 5,
            .final_boss => value == 6,
        };
    }
};

fn candidates(self: *const Self, row: *const CampRow, group: Group) usize {
    var count: usize = 0;
    for (row.MonsterList, 0..) |id, index| {
        // Duplicate table entries do not silently introduce selection weights.
        if (std.mem.indexOfScalar(u32, row.MonsterList[0..index], id) != null) continue;
        if (group.matches(self.tier(id).?)) count += 1;
    }
    return count;
}

fn occurrences(selected: []const Monster, id: u32) usize {
    var count: usize = 0;
    for (selected) |entry| if (entry.monster_id == id) {
        count += 1;
    };
    return count;
}

/// Uniform among the least-used candidates of this group. An ID cannot repeat
/// before every eligible ID has appeared, and a sparse camp stays in its camp.
fn pick(self: *const Self, row: *const CampRow, group: Group, random: std.Random, selected: []const Monster) u32 {
    var minimum: usize = std.math.maxInt(usize);
    var count: usize = 0;
    for (row.MonsterList, 0..) |id, index| {
        if (std.mem.indexOfScalar(u32, row.MonsterList[0..index], id) != null) continue;
        if (!group.matches(self.tier(id).?)) continue;
        const used = occurrences(selected, id);
        if (used < minimum) {
            minimum = used;
            count = 1;
        } else if (used == minimum) count += 1;
    }
    std.debug.assert(count != 0);
    var chosen = random.uintLessThan(usize, count);
    for (row.MonsterList, 0..) |id, index| {
        if (std.mem.indexOfScalar(u32, row.MonsterList[0..index], id) != null) continue;
        if (!group.matches(self.tier(id).?) or occurrences(selected, id) != minimum) continue;
        if (chosen == 0) return id;
        chosen -= 1;
    }
    unreachable;
}

fn rollMonster(self: *const Self, id: u32, random: std.Random, fixed_star: ?u32) Monster {
    const monster_tier = self.tier(id).?;
    const cap = @max(@as(u32, 1), @min(monster_tier, 4));
    return .{ .monster_id = id, .star = fixed_star orelse random.intRangeAtMost(u32, 1, cap) };
}

fn append(self: *const Self, wave: *Wave, id: u32, random: std.Random, fixed_star: ?u32) void {
    wave.monsters[wave.count] = self.rollMonster(id, random, fixed_star);
    wave.count += 1;
}

// A saved CampMonster preview can still contain the encounter's elite slots.
// Replace just those slots before the first attempt, keeping the rest of the roll.
pub fn normalizeOrdinary(self: *const Self, plan: *Plan, random: std.Random) !void {
    const row = try self.camp(plan.camp_id);
    for (plan.waves[0..plan.wave_count]) |*wave| {
        const entries = wave.monsters[0..wave.count];
        for (entries) |*entry| {
            if (self.tier(entry.monster_id) != 3) continue;
            const id = self.pick(row, .small, random, entries);
            entry.* = self.rollMonster(id, random, null);
        }
    }
}

/// Draw enabled current-season families, then a variant within each family.
/// InitialRandomCode groups variants; a run does not repeat the same family.
/// Legacy fixtures/data without enabled rows retain their authored assignment.
pub fn rollChapterCamps(self: *const Self, random: std.Random, season_id: u32, authored: [3]@import("GridFightBootstrap.zig").Camp) ![3]@import("GridFightBootstrap.zig").Camp {
    const Camp = @import("GridFightBootstrap.zig").Camp;
    var enabled = false;
    for (self.camps.value) |row| if (eligibleCamp(row, season_id)) {
        enabled = true;
        break;
    };
    if (!enabled) return authored;
    var result: [3]Camp = undefined;
    var used: [3]u32 = undefined;
    for (&result, 0..) |*profile, chapter| {
        var families: usize = 0;
        var family: ?u32 = null;
        for (self.camps.value, 0..) |row, index| {
            if (!eligibleCamp(row, season_id)) continue;
            if (std.mem.indexOfScalar(u32, used[0..chapter], row.InitialRandomCode) != null) continue;
            var first = true;
            for (self.camps.value[0..index]) |earlier| {
                if (eligibleCamp(earlier, season_id) and earlier.InitialRandomCode == row.InitialRandomCode) {
                    first = false;
                    break;
                }
            }
            if (!first) continue;
            families += 1;
            if (random.uintLessThan(usize, families) == 0) family = row.InitialRandomCode;
        }
        const code = family orelse return error.MissingGridFightChapterCamps;
        var count: usize = 0;
        var chosen: ?*const CampRow = null;
        for (self.camps.value) |*row| {
            if (!eligibleCamp(row.*, season_id) or row.InitialRandomCode != code) continue;
            count += 1;
            if (random.uintLessThan(usize, count) == 0) chosen = row;
        }
        const row = chosen.?;
        used[chapter] = code;
        profile.* = .{ .camp_id = row.ID, .monster_id = self.pick(row, .small, random, &.{}) };
    }
    return result;
}

fn eligibleCamp(row: CampRow, season_id: u32) bool {
    return row.SeasonID == season_id and row.IfRandomEnabled != 0;
}

fn rewardGroup(tier_value: u32) !Group {
    return switch (tier_value) {
        1 => .small_one,
        2 => .small_two,
        3 => .elite,
        else => error.InvalidGridFightRewardMonsterTier,
    };
}
fn generateReward(self: *const Self, random: std.Random, request: Request, profile: *const @import("GridFightMonsterLoot.zig").RewardProfile) !Plan {
    const row = if (request.reward_theme) |theme|
        try self.camp(if (theme == .puman) 21 else 22)
    else value: {
        var count: usize = 0;
        for (self.camps.value) |camp_row| {
            if (camp_row.SeasonID == request.season_id and camp_row.IfRandomEnabled == 0 and camp_row.InitialRandomCode == profile.ID / 100) count += 1;
        }
        if (count == 0) return error.MissingGridFightRewardCamp;
        var ticket = random.uintLessThan(usize, count);
        for (self.camps.value) |*camp_row| {
            if (camp_row.SeasonID != request.season_id or camp_row.IfRandomEnabled != 0 or camp_row.InitialRandomCode != profile.ID / 100) continue;
            if (ticket == 0) break :value camp_row;
            ticket -= 1;
        }
        unreachable;
    };
    var result = Plan{ .camp_id = row.ID, .wave_count = 1 };
    const wave = &result.waves[0];
    wave.max_teammate_count = profile.FormationWaveId;
    for (profile.MonsterTiers, 0..) |tier_value, index| {
        const group = try rewardGroup(tier_value);
        if (self.candidates(row, group) == 0) return error.MissingGridFightRewardMonster;
        const id = if (index == 0 and request.reward_theme != null)
            (if (request.reward_theme.? == .puman) @as(u32, 800210901) else 800210902)
        else
            self.pick(row, group, random, wave.monsters[0..wave.count]);
        self.append(wave, id, random, request.star orelse profile.RoleStar);
    }
    return result;
}

// Talent4011 adds one bonus enemy without replacing the authored combat recipe.
// Freeze the draw with the plan; preview, reconnect and battle share the result.
fn addTalentTrotter(self: *const Self, random: std.Random, chance: f64, plan: *Plan) !void {
    if (chance <= 0 or plan.wave_count == 0) return;
    for (plan.waves[0..plan.wave_count]) |wave| for (wave.monsters[0..wave.count]) |monster| {
        if (monster.monster_id == talent_trotter_id or monster.monster_id == 800210901 or monster.monster_id == 800210902) return;
    };
    if (random.float(f64) >= chance) return;
    const wave = &plan.waves[0];
    if (wave.count == max_monsters) return;
    if (self.tier(talent_trotter_id) == null) return error.InvalidGridFightCampMonster;
    self.append(wave, talent_trotter_id, random, 1);
    plan.talent_trotter = true;
}

pub fn generate(self: *const Self, random: std.Random, request: Request) !Plan {
    if (request.star) |star| if (star < 1 or star > 4) return error.InvalidGridFightMonsterStar;
    if (request.wave_count == 0 or request.wave_count > max_waves) return error.InvalidGridFightMonsterWaveCount;
    if (request.node_type == .monster) if (request.reward_profile) |profile| {
        var reward = try self.generateReward(random, request, profile);
        try self.addTalentTrotter(random, request.talent_trotter_chance, &reward);
        return reward;
    };
    // Portal reward themes do not change ordinary combat/encounter/Boss nodes.
    const theme = if (request.node_type == .monster) request.reward_theme else null;
    const theme_camp: u32 = if (theme) |value| switch (value) {
        .puman => 21,
        .super_puman => 22,
    } else request.camp_id;
    const row = try self.camp(theme_camp);
    if (row.SeasonID != request.season_id) return error.InvalidGridFightCampSeason;
    for (row.MonsterList) |id| if (self.tier(id) == null) return error.InvalidGridFightCampMonster;
    if (request.node_type == .boss) {
        const group: Group = if (request.chapter_id == 3) .final_boss else .boss;
        if (self.candidates(row, group) == 0) return error.MissingGridFightBossMonsterCandidates;
        const id = self.pick(row, group, random, &.{});
        return Plan.soloBoss(row.ID, self.rollMonster(id, random, request.star));
    }
    if (self.candidates(row, .small) == 0) return error.MissingGridFightSmallMonsterCandidates;
    const elite_waves = request.node_type == .elite_branch;
    if (elite_waves and self.candidates(row, .elite) == 0) return error.MissingGridFightEliteMonsterCandidates;
    var result = Plan{ .camp_id = row.ID, .wave_count = request.wave_count };
    for (result.waves[0..result.wave_count], 0..) |*wave, wave_index| {
        wave.max_teammate_count = if (request.node_type == .monster) 5 else 3;
        const elite_count: usize = if (elite_waves) (if (wave_index == 0) 1 else 2) else 0;
        // Encounter waves use [3,2,2,2,2] and [3,3,2,2,2] when tier 2 is available.
        const small: Group = if (elite_waves and self.candidates(row, .small_two) != 0) .small_two else .small;
        for (0..5) |i| {
            const group: Group = if (i < elite_count) .elite else small;
            // Reuse the existing five-unit/two-wave simulation: one authored
            //theme Trotter and four ordinary members of its authored camp.
            const id = if (i == 0 and theme != null)
                (if (theme.? == .puman) @as(u32, 800210901) else 800210902)
            else
                self.pick(row, group, random, wave.monsters[0..wave.count]);
            self.append(wave, id, random, request.star);
        }
    }
    try self.addTalentTrotter(random, request.talent_trotter_chance, &result);
    // Affix4013: each same-tier ordinary monster in every wave independently
    // rolls15%. Replacing identity alone retains its star and progress category.
    if (request.time_assassin and request.node_type == .camp_monster) {
        const assassin_tier = self.tier(time_assassin_id) orelse return error.InvalidGridFightCampMonster;
        for (result.waves[0..result.wave_count], 0..) |wave, wave_index| {
            for (wave.monsters[0..wave.count], 0..) |monster, monster_index| {
                if (monster.monster_id == talent_trotter_id or self.tier(monster.monster_id).? != assassin_tier) continue;
                if (random.float(f64) < 0.15) result.time_assassin_mask[wave_index] |= @as(u16, 1) << @as(u4, @intCast(monster_index));
            }
        }
    }
    return result;
}

/// Apply frozen replacements to a copy. The saved base roster stays intact for
/// affix removal, while preview and battle share these exact identities/stars.
pub fn withTimeAssassin(original: Plan) Plan {
    var result = original;
    for (result.waves[0..result.wave_count], 0..) |*wave, wave_index| {
        for (wave.monsters[0..wave.count], 0..) |*monster, monster_index| {
            if (result.time_assassin_mask[wave_index] & (@as(u16, 1) << @as(u4, @intCast(monster_index))) != 0)
                monster.monster_id = time_assassin_id;
        }
    }
    return result;
}

test "GridFight monster waves preserve camp membership recipes and frozen multwave plans" {
    const a = std.testing.allocator;
    const camp_json =
        \\[ {"ID":7,"SeasonID":1,"MonsterList":[11,12,13,14,15,16,17,18,19]},
        \\  {"ID":8,"SeasonID":1,"MonsterList":[12,14]} ]
    ;
    const monster_json =
        \\[ {"MonsterID":11,"MonsterTier":1},{"MonsterID":12,"MonsterTier":2},
        \\  {"MonsterID":13,"MonsterTier":2},{"MonsterID":14,"MonsterTier":3},
        \\  {"MonsterID":15,"MonsterTier":3},{"MonsterID":16,"MonsterTier":5},
        \\  {"MonsterID":17,"MonsterTier":6},{"MonsterID":18,"MonsterTier":0},
        \\  {"MonsterID":19,"MonsterTier":4} ]
    ;
    var rules = Self{
        .camps = try std.json.parseFromSlice([]const CampRow, a, camp_json, .{}),
        .monsters = try std.json.parseFromSlice([]const MonsterRow, a, monster_json, .{}),
    };
    defer rules.deinit();
    var rng = std.Random.DefaultPrng.init(7081);
    var replay_rng = std.Random.DefaultPrng.init(7081);
    const request = Request{ .season_id = 1, .camp_id = 7, .node_type = .monster, .star = 2, .wave_count = 3 };
    const plan = try rules.generate(rng.random(), request);
    const replay = try rules.generate(replay_rng.random(), request);
    try std.testing.expectEqualDeep(plan, replay);
    try std.testing.expectEqual(@as(usize, 3), plan.wave_count);
    for (plan.waves[0..plan.wave_count]) |wave| {
        try std.testing.expectEqual(@as(usize, 5), wave.count);
        for (wave.monsters[0..wave.count], 0..) |entry, index| {
            try std.testing.expect(Group.small.matches(rules.tier(entry.monster_id).?));
            try std.testing.expectEqual(@as(u32, 2), entry.star);
            if (index < 3) try std.testing.expectEqual(@as(usize, 0), occurrences(wave.monsters[0..index], entry.monster_id));
        }
    }
    for ([_]NodeType{ .camp_monster, .elite_branch, .boss }) |kind| {
        const mixed = try rules.generate(rng.random(), .{ .season_id = 1, .camp_id = 7, .node_type = kind, .star = 3 });
        const wave = mixed.waves[0];
        if (kind == .camp_monster) {
            for (mixed.waves[0..mixed.wave_count]) |ordinary| for (ordinary.monsters[0..ordinary.count]) |entry| {
                try std.testing.expect(Group.small.matches(rules.tier(entry.monster_id).?));
            };
        } else try std.testing.expectEqual(@as(u32, if (kind == .boss) 5 else 3), rules.tier(wave.monsters[0].monster_id).?);
        for (wave.monsters[0..wave.count]) |entry| {
            try std.testing.expect(std.mem.indexOfScalar(u32, (try rules.camp(7)).MonsterList, entry.monster_id) != null);
            try std.testing.expectEqual(@as(u32, 3), entry.star);
        }
        if (kind != .boss) {
            try std.testing.expect(Group.small.matches(rules.tier(wave.monsters[1].monster_id).?));
            try std.testing.expect(Group.small.matches(rules.tier(wave.monsters[2].monster_id).?));
            try std.testing.expect(wave.monsters[1].monster_id != wave.monsters[2].monster_id);
        }
    }
    const final = try rules.generate(rng.random(), .{ .season_id = 1, .camp_id = 7, .node_type = .boss, .chapter_id = 3, .talent_trotter_chance = 1 });
    try std.testing.expectEqual(@as(usize, 1), final.waves[0].count);
    try std.testing.expectEqual(@as(u32, 17), final.waves[0].monsters[0].monster_id);
    for (final.waves[0..final.wave_count]) |wave| for (wave.monsters[0..wave.count]) |entry| {
        try std.testing.expect(entry.star >= 1 and entry.star <= @min(rules.tier(entry.monster_id).?, 4));
    };
    // Current saved five-entry waves remain readable after the capacity change.
    var old_wave = try std.json.parseFromSlice(Wave, a, "{\"count\":1,\"monsters\":[{\"monster_id\":11,\"star\":2},{},{},{},{}]}", .{});
    defer old_wave.deinit();
    try std.testing.expectEqual(@as(usize, 1), old_wave.value.count);
    try std.testing.expectEqual(@as(u32, 11), old_wave.value.monsters[0].monster_id);
    const sparse = try rules.generate(rng.random(), .{ .season_id = 1, .camp_id = 8, .node_type = .monster, .star = 1 });
    for (sparse.waves[0].monsters[0..sparse.waves[0].count]) |entry| try std.testing.expectEqual(@as(u32, 12), entry.monster_id);
    try std.testing.expectError(error.MissingGridFightBossMonsterCandidates, rules.generate(rng.random(), .{ .season_id = 1, .camp_id = 8, .node_type = .boss, .star = 1 }));
    try std.testing.expectError(error.InvalidGridFightCampSeason, rules.generate(rng.random(), .{ .season_id = 2, .camp_id = 7, .node_type = .monster, .star = 1 }));
    // The saved plan is independent of later draws and has no owned allocations.
    _ = try rules.generate(rng.random(), request);
    try std.testing.expectEqualDeep(plan, replay);
}
