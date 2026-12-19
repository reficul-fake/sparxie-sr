//! Frozen monster loot for reward nodes and kill-crystal strategies.
const std = @import("std");
const Json = @import("data/json_resource.zig");
const Drop = @import("protocol").client.grid_fight_battle.MonsterDrop;
const Rewards = @import("GridFightRewards.zig");
const Self = @This();
const Parameter = struct { Value: f64 };
const Augment = struct { ID: u32, EffectParamList: []const Parameter = &.{} };
const Node = struct { NodeTemplateID: u32, ParamList: []const u32 = &.{} };
pub const WeightedOrb = struct { OrbID: u32, Weight: u32 };
pub const RewardProfile = struct {
    ID: u32,
    MonsterTiers: []const u32,
    OrbRollCount: u32,
    MinimumOrbPerMonster: u32 = 1,
    FormationWaveId: u32 = 5,
    RoleStar: u32 = 1,
    OrbWeights: []const WeightedOrb,
};
const Settings = struct { kill_crystal_weights: [3]u32, reward_profiles: []const RewardProfile, talent_trotter_profile_id: u32 = 900 };
settings: std.json.Parsed(Settings),
augments: std.json.Parsed([]const Augment),
nodes: std.json.Parsed([]const Node),

fn loadRows(comptime T: type, a: std.mem.Allocator, dir: []const u8, name: []const u8) !std.json.Parsed(T) {
    const path = try std.fs.path.join(a, &.{ dir, name });
    defer a.free(path);
    return Json.load(T, a, path);
}
pub fn load(a: std.mem.Allocator, dir: []const u8) !Self {
    const settings = try loadRows(Settings, a, dir, "GridFightMonsterLootConfig.json");
    errdefer settings.deinit();
    const augments = try loadRows([]const Augment, a, dir, "GridFightAugment.json");
    errdefer augments.deinit();
    const nodes = try loadRows([]const Node, a, dir, "GridFightNodeTemplate.json");
    return .{ .settings = settings, .augments = augments, .nodes = nodes };
}
pub fn deinit(self: *Self) void {
    self.nodes.deinit();
    self.augments.deinit();
    self.settings.deinit();
}
pub fn rewardProfile(self: *const Self, node_template_id: u32) *const RewardProfile {
    // Converted reward nodes have no original reward parameter; use the opening profile.
    const id: u32 = for (self.nodes.value) |row| {
        if (row.NodeTemplateID == node_template_id and row.ParamList.len != 0) break row.ParamList[0];
    } else 900;
    for (self.settings.value.reward_profiles) |*row| if (row.ID == id) return row;
    for (self.settings.value.reward_profiles) |*row| if (row.ID == 900) return row;
    unreachable;
}
fn add(out: *std.ArrayList(Drop), orb_id: u32) !void {
    for (out.items) |*drop| {
        if (@intFromEnum(drop.EICKOKLIKLL) == 6 and drop.HJFJAACGNJF == orb_id) {
            drop.BOHLIADLMJN += 1;
            return;
        }
    }
    try out.append(.{ .EICKOKLIKLL = @enumFromInt(6), .HJFJAACGNJF = orb_id, .BOHLIADLMJN = 1 });
}
fn rewardOrb(random: std.Random, profile: *const RewardProfile) !u32 {
    var total: u32 = 0;
    for (profile.OrbWeights) |row| total += row.Weight;
    if (total == 0) return error.EmptyGridFightRewardNodePool;
    var ticket = random.uintLessThan(u32, total);
    for (profile.OrbWeights) |row| {
        if (ticket < row.Weight) return row.OrbID;
        ticket -= row.Weight;
    }
    unreachable;
}
fn crystalOrb(self: *const Self, rewards: *const Rewards, random: std.Random, row: Augment) !u32 {
    // No authored colour weights were recovered. Use the shared5/3/2 simulation policy.
    const weights = self.settings.value.kill_crystal_weights;
    var ticket = random.uintLessThan(u32, weights[0] + weights[1] + weights[2]);
    const index: usize = for (weights, 0..) |weight, i| {
        if (ticket < weight) break i;
        ticket -= weight;
    } else unreachable;
    const bonus_id: u32 = @intFromFloat(row.EffectParamList[index + 1].Value);
    const orbs = rewards.orb_rows orelse return error.MissingGridFightOrbCatalog;
    for (orbs.value) |orb| if (orb.BonusID == bonus_id) return orb.OrbID;
    return error.InvalidGridFightOrb;
}
// No separate talent4011 loot pool was recovered. Reuse one roll from the
// configured reward-node profile, preserving its existing nonuniform weights.
pub fn appendTalentTrotter(self: *const Self, random: std.Random, out: *std.ArrayList(Drop)) !void {
    const profile = for (self.settings.value.reward_profiles) |*row| {
        if (row.ID == self.settings.value.talent_trotter_profile_id) break row;
    } else return error.MissingGridFightTrotterRewardProfile;
    try add(out, try rewardOrb(random, profile));
}

/// Freeze drops on each monster when building the saved battle. The client
/// reports kills by wave and slot even when its result omits the crystals.
pub fn append(self: *const Self, rewards: *const Rewards, random: std.Random, profile: ?*const RewardProfile, owned: []const u32, targets: []const *std.ArrayList(Drop)) !void {
    if (targets.len == 0) return;
    if (profile) |rule| {
        for (targets) |out| for (0..rule.MinimumOrbPerMonster) |_| try add(out, try rewardOrb(random, rule));
        const minimum = targets.len * rule.MinimumOrbPerMonster;
        const extra = @as(usize, rule.OrbRollCount) -| minimum;
        for (0..extra) |_| try add(targets[random.uintLessThan(usize, targets.len)], try rewardOrb(random, rule));
    }
    for (owned) |id| {
        switch (id) {
            102601, 202001, 301501 => {},
            else => continue,
        }
        const rule = for (self.augments.value) |row| {
            if (row.ID == id) break row;
        } else return error.InvalidGridFightAugment;
        if (rule.EffectParamList.len < 4) return error.InvalidGridFightKillCrystalParameters;
        for (targets) |out| {
            if (random.float(f64) < rule.EffectParamList[0].Value) try add(out, try self.crystalOrb(rewards, random, rule));
        }
    }
}
