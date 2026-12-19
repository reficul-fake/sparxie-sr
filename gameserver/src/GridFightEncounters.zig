//! Binary-encounter choices use the authored option IDs and native1/2 positions.
//! Uniform quality selection and Camp-backed compositions are simulator policy.
const std = @import("std");
const Json = @import("data/json_resource.zig");
const Waves = @import("GridFightMonsterWaves.zig");
const Rewards = @import("GridFightRewards.zig");
const Self = @This();
const NodeRow = struct { NodeTemplateID: u32, ParamList: []const u32 };
const Rule = struct { ID: u32, Quality: u32, PerformLevel: u32 };
const Division = struct { DivisionID: u32, BinaryNodeDiffAddRule: u32 };
const Delta = struct { ID: u32, Quality: u32, EnemyDifficultyAddValue: u32 };
pub const Choice = struct {
    option_id: u32 = 0,
    quality: u32 = 0,
    monsters: Waves.Plan = .{},
    rewards: RewardPlan = .{},
};
const Reward = struct { item_id: u32 = 0, orb_id: u32 = 0 };
pub const RewardPlan = struct {
    items: [2]Reward = [_]Reward{.{}} ** 2,
    count: usize = 0,

    pub fn drops(self: *const RewardPlan) []const Reward {
        return self.items[0..self.count];
    }
};
const RewardEntry = struct { bonus_id: u32, weight: u32 };
const RewardPools = struct { grades: []const []const RewardEntry };

pub const State = struct {
    active: bool = false,
    selected_pos: u32 = 0,
    refresh_times: u32 = 0,
    max_refresh_times: u32 = 3,
    difficulty_add: u32 = 0,
    choices: [2]Choice = [_]Choice{.{}} ** 2,
};
pub fn rewardMultiplier(augments: []const u32) u32 {
    // 武装突入, GridFightAugment.EffectParamList[0].
    return if (std.mem.indexOfScalar(u32, augments, 302001) != null) 2 else 1;
}

pub fn rollRewards(self: *const Self, a: std.mem.Allocator, rewards: *const Rewards, random: std.Random, quality: u32, augments: []const u32) !RewardPlan {
    const upgraded = std.mem.indexOfScalar(u32, augments, 103901) != null;
    const grade = @min(quality + @as(u32, @intFromBool(upgraded)), 4);
    var result = RewardPlan{ .count = 1 };
    result.items[0] = try rollReward(a, rewards, random, self.reward_pools.value.grades[grade - 1]);
    if (upgraded and quality == 4) {
        result.items[1] = try rollReward(a, rewards, random, self.reward_pools.value.grades[0]);
        result.count = 2;
    }
    return result;
}

fn rollReward(a: std.mem.Allocator, rewards: *const Rewards, random: std.Random, pool: []const RewardEntry) !Reward {
    var total_weight: u64 = 0;
    for (pool) |entry| total_weight += entry.weight;
    if (total_weight == 0) return error.EmptyGridFightEncounterRewardPool;
    var ticket = random.uintLessThan(u64, total_weight);
    for (pool) |entry| {
        if (ticket >= entry.weight) {
            ticket -= entry.weight;
            continue;
        }
        var rolled = try rewards.resolveBonus(a, random, entry.bonus_id);
        defer rolled.deinit();
        if (rolled.item_id == 0 or rolled.extra != null) return error.InvalidGridFightEncounterReward;
        return .{ .item_id = rolled.item_id, .orb_id = try rewards.itemOrbId(rolled.item_id) };
    }
    unreachable;
}

pub const Request = struct {
    node_template_id: u32,
    season_id: u32,
    camp_id: u32,
    star: ?u32 = null,
    chapter_id: u32 = 1,
    max_refresh_times: u32,
    max_quality: u32 = 0,
    talent_trotter_chance: f64 = 0,
    owned: []const u32,
};
nodes: std.json.Parsed([]const NodeRow),
rules: std.json.Parsed([]const Rule),
divisions: std.json.Parsed([]const Division),
deltas: std.json.Parsed([]const Delta),
reward_pools: std.json.Parsed(RewardPools),

fn loadRows(comptime T: type, a: std.mem.Allocator, dir: []const u8, name: []const u8) !std.json.Parsed([]const T) {
    const path = try std.fs.path.join(a, &.{ dir, name });
    defer a.free(path);
    return Json.load([]const T, a, path);
}
pub fn load(a: std.mem.Allocator, dir: []const u8) !Self {
    const nodes = try loadRows(NodeRow, a, dir, "GridFightNodeTemplate.json");
    errdefer nodes.deinit();
    const rules = try loadRows(Rule, a, dir, "GridFightBinaryNodeRule.json");
    errdefer rules.deinit();
    const divisions = try loadRows(Division, a, dir, "GridFightDivisionStage.json");
    errdefer divisions.deinit();
    const deltas = try loadRows(Delta, a, dir, "GridFightBinaryDiffAddRule.json");
    errdefer deltas.deinit();
    const path = try std.fs.path.join(a, &.{ dir, "GridFightEncounterRewardPool.json" });
    defer a.free(path);
    const reward_pools = try Json.load(RewardPools, a, path);
    errdefer reward_pools.deinit();
    if (reward_pools.value.grades.len != 4) return error.InvalidGridFightEncounterRewardPool;
    return .{ .nodes = nodes, .rules = rules, .divisions = divisions, .deltas = deltas, .reward_pools = reward_pools };
}
pub fn deinit(self: *Self) void {
    self.nodes.deinit();
    self.rules.deinit();
    self.divisions.deinit();
    self.deltas.deinit();
    self.reward_pools.deinit();
}
// Action IDs are server-owned. Keep this extra phase separate from the four
// existing node phases and the inventory/investment choice-ID counter.
pub fn actionId(base: u32) u32 {
    return 0x3000_0000 + base;
}
pub fn generate(self: *const Self, a: std.mem.Allocator, waves: *const Waves, rewards: *const Rewards, random: std.Random, request: Request) !State {
    const prefix: u32 = for (self.nodes.value) |node| {
        if (node.NodeTemplateID != request.node_template_id) continue;
        if (node.ParamList.len == 0) return error.MissingGridFightEncounterRule;
        break node.ParamList[0];
    } else return error.MissingGridFightEncounterRule;
    const diode = std.mem.indexOfScalar(u32, request.owned, 103802) != null;
    var pool: [4]Rule = undefined;
    var count: usize = 0;
    for (self.rules.value) |row| {
        // Node ParamList103/203/303 selects authored10301..04/etc. This
        // grouping is the explicit simulator selection policy, not a server script.
        if (row.ID / 100 != prefix) continue;
        // Every authored group already includes Quality/PerformLevel4. A zero
        // limit preserves that source pool; talent3011's limit4 uses it intact.
        if (request.max_quality != 0 and row.Quality > request.max_quality) continue;
        if (diode and row.Quality != 1 and row.Quality != 4) continue;
        if (count == pool.len) return error.InvalidGridFightEncounterRule;
        pool[count] = row;
        count += 1;
    }
    if (count < 2) return error.MissingGridFightEncounterCandidates;
    var first = random.uintLessThan(usize, count);
    var second = random.uintLessThan(usize, count - 1);
    if (second >= first) second += 1;
    if (pool[first].PerformLevel > pool[second].PerformLevel) std.mem.swap(usize, &first, &second);
    var result = State{ .active = true, .max_refresh_times = request.max_refresh_times };
    for ([_]usize{ first, second }, &result.choices) |index, *choice| {
        const row = pool[index];
        choice.* = .{
            .option_id = row.ID,
            .quality = row.Quality,
            .rewards = try self.rollRewards(a, rewards, random, row.Quality, request.owned),
            .monsters = try waves.generate(random, .{
                .season_id = request.season_id,
                .camp_id = request.camp_id,
                .node_type = .elite_branch,
                .star = request.star,
                .chapter_id = request.chapter_id,
                .talent_trotter_chance = request.talent_trotter_chance,
            }),
        };
    }
    return result;
}
pub fn difficultyIncrease(self: *const Self, division_id: u32, quality: u32) !u32 {
    const rule: u32 = for (self.divisions.value) |division| {
        if (division.DivisionID == division_id) break division.BinaryNodeDiffAddRule;
    } else return error.InvalidGridFightDivision;
    if (rule == 0) return 0;
    for (self.deltas.value) |delta| {
        if (delta.ID == rule and delta.Quality == quality) return delta.EnemyDifficultyAddValue;
    }
    return error.MissingGridFightEncounterDifficulty;
}
