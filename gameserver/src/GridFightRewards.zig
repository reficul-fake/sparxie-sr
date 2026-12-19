const std = @import("std");
const Self = @This();
const Shop = @import("GridFightShop.zig");

// Parse the two opening arrays into a typed resource.bin entry, as other
// GridFight constant consumers do. The generic Value tree stays temporary.
const InitialSupply = struct {
    pools: []const u32,
    excluded_roles: []const u32,

    pub fn jsonParse(a: std.mem.Allocator, source: anytype, options: std.json.ParseOptions) std.json.ParseError(@TypeOf(source.*))!@This() {
        const rows = try std.json.innerParse(std.json.Value, a, source, options);
        var result = @This(){ .pools = &.{}, .excluded_roles = &.{} };
        for (rows.array.items) |row| {
            const name = row.object.get("ConstValueName").?.string;
            const pools = std.mem.eql(u8, name, "GridFight_InitRandomBonusPoolList");
            if (!pools and !std.mem.eql(u8, name, "GridFight_InitialExceptRoleIdList")) continue;
            const values = row.object.get("Value").?.object.get("Value").?.array.items;
            const ids = try a.alloc(u32, values.len);
            for (values, ids) |value, *id| id.* = @intCast(value.object.get("Value").?.integer);
            if (pools) result.pools = ids else result.excluded_roles = ids;
        }
        if (result.pools.len == 0) return error.MissingField;
        return result;
    }
};

pub const Grant = struct {
    gold: u32 = 0,
    role_id: u32 = 0,
    role_star: u32 = 0,
    item_id: u32 = 0,
    experience: u32 = 0,
    refreshes: u32 = 0,
    spawn_orb_id: u32 = 0,
    cyrene_poem_id: u32 = 0,
    role_equipment: [4]u32 = .{ 0, 0, 0, 0 },
};
pub const Reward = struct {
    orb_id: u32,
    gold: u32 = 0,
    role_id: u32 = 0,
    role_star: u32 = 0,
    item_id: u32 = 0,
    experience: u32 = 0,
    refreshes: u32 = 0,
    spawn_orb_id: u32 = 0,
    cyrene_poem_id: u32 = 0,
    role_equipment: [4]u32 = .{ 0, 0, 0, 0 },
    extra: ?std.ArrayList(Grant) = null,

    pub fn first(self: Reward) Grant {
        return .{ .gold = self.gold, .role_id = self.role_id, .role_star = self.role_star, .item_id = self.item_id, .experience = self.experience, .refreshes = self.refreshes, .spawn_orb_id = self.spawn_orb_id, .cyrene_poem_id = self.cyrene_poem_id, .role_equipment = self.role_equipment };
    }
    pub fn clone(self: Reward) !Reward {
        var copy = self;
        if (self.extra) |values| copy.extra = try values.clone();
        return copy;
    }
    pub fn deinit(self: *Reward) void {
        if (self.extra) |*values| values.deinit();
        self.extra = null;
    }
};
pub const Plan = struct {
    items: [4]Reward = [_]Reward{.{ .orb_id = 0 }} ** 4,
    count: u32 = 0,
};
pub const Candidate = struct {
    basic_bonus_id: u32,
    value: u32,
    max_number: u32,
    weight: u32,
    orb_id: u32,
    gold: u32 = 0,
    role_rarity: u32 = 0,
    role_star: u32 = 0,
};
pub const RoleDefinition = struct { role_id: u32, rarity: u32, traits: []const u32 = &.{} };
pub const ColorOrb = struct { orb_id: u32, gold: u32 = 0, role_rarity: u32 = 0, role_star: u32 = 0 };

const EquipmentRow = struct { ID: u32, EquipCategory: []const u8, EquipFunc: []const u8 = "" };
const OrbRow = struct { OrbID: u32, BonusID: u32, Type: []const u8 = "" };
const BasicRow = struct { Value: u32 = 0, BonusID: u32, BonusType: []const u8 = "Gold", BonusTypeParam: u32 = 0, BonusTypeParamList: []const u32 = &.{} };
const CombinationRow = struct { BonusID: u32, CombinationBonusList: []const u32, BonusNumberList: []const u32 };
const PoolRow = struct { RandomBonusID: u32, TotalValue: u32, BonusList: []const u32, BonusMaxNumberList: []const u32, BonusWeightList: []const u32 };
pub const ConfiguredReward = struct {
    Value: u32,
    MaxValue: u32 = 0,
    BonusType: []const u8,
    BonusTypeParam: u32 = 0,
    BonusTypeParamList: []const u32 = &.{},
};
pub const ConfiguredVariant = struct { weight: u32 = 1, rewards: []const ConfiguredReward };
const ConfiguredOrb = struct { OrbId: u32, variants: []const ConfiguredVariant };
const ConfiguredColorPool = struct { name: []const u8, variants: []const ConfiguredVariant };
const OrbOverrides = struct {
    rows: []const ConfiguredOrb,
    color_pools: []const ConfiguredColorPool,
    use_color_fallback: bool,
    skip_color_fallback: []const u32,

    // Flatten the reference JSON dictionaries into normal typed slices. The
    // shared resource.bin cache stores data, not HashMap allocator internals.
    pub fn jsonParse(a: std.mem.Allocator, source: anytype, options: std.json.ParseOptions) std.json.ParseError(@TypeOf(source.*))!@This() {
        const raw = try std.json.innerParse(std.json.Value, a, source, options);
        const entries = raw.object.get("OrbRewards").?.object.values();
        const rows = try a.alloc(ConfiguredOrb, entries.len);
        for (entries, rows) |entry, *row| {
            const definition = if (entry.object.get("Pool")) |pool|
                raw.object.get("ColorPools").?.object.get(pool.string).?
            else
                entry;
            const bundles = definition.object.get("Rewards").?.object;
            const weights = entry.object.get("Weights") orelse definition.object.get("Weights");
            const extras = entry.object.get("ExtraRewards");
            const extra_count = if (extras) |values| values.object.count() else 0;
            const variants = try a.alloc(ConfiguredVariant, bundles.count() + extra_count);
            for (bundles.keys(), bundles.values(), variants[0..bundles.count()]) |key, bundle, *variant| {
                variant.* = .{
                    .rewards = try std.json.parseFromValueLeaky([]const ConfiguredReward, a, bundle, options),
                    .weight = if (weights) |values| if (values.object.get(key)) |weight| @intCast(weight.integer) else 1 else 1,
                };
            }
            if (extras) |values| {
                const extra_weights = entry.object.get("ExtraWeights");
                for (values.object.keys(), values.object.values(), variants[bundles.count()..]) |key, bundle, *variant| {
                    variant.* = .{
                        .rewards = try std.json.parseFromValueLeaky([]const ConfiguredReward, a, bundle, options),
                        .weight = if (extra_weights) |map| if (map.object.get(key)) |weight| @intCast(weight.integer) else 1 else 1,
                    };
                }
            }
            row.* = .{ .OrbId = @intCast(entry.object.get("OrbId").?.integer), .variants = variants };
        }
        const raw_pools = raw.object.get("ColorPools").?.object;
        const pools = try a.alloc(ConfiguredColorPool, raw_pools.count());
        for (raw_pools.keys(), raw_pools.values(), pools) |name, definition, *pool| {
            const bundles = definition.object.get("Rewards").?.object;
            const weights = definition.object.get("Weights");
            const variants = try a.alloc(ConfiguredVariant, bundles.count());
            for (bundles.keys(), bundles.values(), variants) |key, bundle, *variant| {
                variant.* = .{
                    .rewards = try std.json.parseFromValueLeaky([]const ConfiguredReward, a, bundle, options),
                    .weight = if (weights) |values| if (values.object.get(key)) |weight| @intCast(weight.integer) else 1 else 1,
                };
            }
            pool.* = .{ .name = name, .variants = variants };
        }
        return .{
            .rows = rows,
            .color_pools = pools,
            .use_color_fallback = if (raw.object.get("UseColorPoolsForMissingRoots")) |flag| flag.bool else false,
            .skip_color_fallback = if (raw.object.get("SkipColorFallback")) |values| try std.json.parseFromValueLeaky([]const u32, a, values, options) else &.{},
        };
    }
};
combination_rows: ?std.json.Parsed([]const CombinationRow) = null,
pool_rows: ?std.json.Parsed([]const PoolRow) = null,
orb_rows: ?std.json.Parsed([]const OrbRow) = null,
orb_overrides: ?std.json.Parsed(OrbOverrides) = null,
basic_rows: ?std.json.Parsed([]const BasicRow) = null,
equipment_rows: ?std.json.Parsed([]const EquipmentRow) = null,

pool_id: u32,
budget: u32,
// State sets this before issuing a level-up Orb so its EXP stays frozen.
level_up_exp: u32 = 1,
candidates: std.ArrayList(Candidate),
roles: std.ArrayList(RoleDefinition),
initial_pools: std.ArrayList(u32),
initial_excluded_roles: std.ArrayList(u32),
color_orbs: [4]ColorOrb = [_]ColorOrb{.{ .orb_id = 0 }} ** 4,

pub fn load(a: std.mem.Allocator, path: []const u8) !Self {
    const Document = struct {
        format: []const u8,
        pool_id: u32,
        budget: u32,
        candidates: []const Candidate,
        roles: []const RoleDefinition,
        color_orbs: [4]ColorOrb,
    };
    const parsed = try @import("data/json_resource.zig").load(Document, a, path);
    defer parsed.deinit();
    if (!std.mem.eql(u8, parsed.value.format, "GridFightRewards/4.5.51/v1"))
        return error.InvalidGridFightRewards;
    var result = try fromRows(a, parsed.value.pool_id, parsed.value.budget, parsed.value.candidates, parsed.value.roles);
    errdefer result.deinit();
    result.color_orbs = parsed.value.color_orbs;
    const dir = std.fs.path.dirname(path) orelse ".";
    const orb_path = try std.fs.path.join(a, &.{ dir, "GridFightOrb.json" });
    defer a.free(orb_path);
    const basic_path = try std.fs.path.join(a, &.{ dir, "GridFightBasicBonusPoolV2.json" });
    defer a.free(basic_path);
    const Json = @import("data/json_resource.zig");
    result.orb_rows = try Json.load([]const OrbRow, a, orb_path);
    result.basic_rows = try Json.load([]const BasicRow, a, basic_path);
    const override_path = try std.fs.path.join(a, &.{ dir, "GridFightOrbRewardOverrides.json" });
    defer a.free(override_path);
    result.orb_overrides = try Json.load(OrbOverrides, a, override_path);
    const combo_path = try std.fs.path.join(a, &.{ dir, "GridFightCombinationBonus.json" });
    defer a.free(combo_path);
    const pool_path = try std.fs.path.join(a, &.{ dir, "GridFightBonusPoolV2.json" });
    defer a.free(pool_path);
    result.combination_rows = try Json.load([]const CombinationRow, a, combo_path);
    result.pool_rows = try Json.load([]const PoolRow, a, pool_path);
    const equipment_path = try std.fs.path.join(a, &.{ dir, "GridFightEquipment.json" });
    defer a.free(equipment_path);
    result.equipment_rows = try Json.load([]const EquipmentRow, a, equipment_path);
    const const_path = try std.fs.path.join(a, &.{ dir, "GridFightConstCommon.json" });
    defer a.free(const_path);
    const initial = try Json.load(InitialSupply, a, const_path);
    defer initial.deinit();
    try result.initial_pools.appendSlice(initial.value.pools);
    try result.initial_excluded_roles.appendSlice(initial.value.excluded_roles);
    return result;
}

fn fromRows(a: std.mem.Allocator, pool_id: u32, budget: u32, candidates: []const Candidate, roles: []const RoleDefinition) !Self {
    if (pool_id == 0 or budget == 0 or candidates.len == 0 or candidates.len > 4)
        return error.InvalidGridFightRewards;
    for (roles) |role| {
        if (role.role_id == 0 or role.rarity == 0 or role.rarity > 5)
            return error.InvalidGridFightRewards;
    }
    for (candidates) |row| {
        if (row.basic_bonus_id == 0 or row.value == 0 or row.max_number == 0 or
            row.weight == 0 or row.orb_id == 0) return error.InvalidGridFightRewards;
        if (row.role_rarity == 0) {
            if (row.gold == 0 or row.role_star != 0) return error.InvalidGridFightRewards;
        } else {
            if (row.gold != 0 or row.role_rarity > 5 or row.role_star == 0 or row.role_star > 3)
                return error.InvalidGridFightRewards;
            var has_role = false;
            for (roles) |role| {
                if (role.rarity == row.role_rarity) has_role = true;
            }
            if (!has_role) return error.MissingGridFightRewardRole;
        }
    }
    var result = Self{
        .pool_id = pool_id,
        .budget = budget,
        .candidates = std.ArrayList(Candidate).init(a),
        .roles = std.ArrayList(RoleDefinition).init(a),
        .initial_pools = std.ArrayList(u32).init(a),
        .initial_excluded_roles = std.ArrayList(u32).init(a),
    };
    errdefer result.deinit();
    try result.candidates.appendSlice(candidates);
    try result.roles.appendSlice(roles);
    return result;
}

pub fn deinit(self: *Self) void {
    if (self.orb_rows) |value| value.deinit();
    if (self.orb_overrides) |value| value.deinit();
    if (self.basic_rows) |value| value.deinit();
    if (self.combination_rows) |value| value.deinit();
    if (self.pool_rows) |value| value.deinit();
    if (self.equipment_rows) |value| value.deinit();
    self.candidates.deinit();
    self.roles.deinit();
    self.initial_pools.deinit();
    self.initial_excluded_roles.deinit();
    self.* = undefined;
}

// The cached pool supplies costs, caps and relative weights. Rolling only count
// times, wrapping rewards in equivalent orbs, and uniform role identity selection
// are explicit startup policies; they are not an official Orb color distribution.
fn roll(self: *const Self, random: std.Random, count: u32) !Plan {
    std.debug.assert(count >= 1 and count <= 3);
    var plan = Plan{};
    var remaining = self.budget;
    var used = [_]u32{0} ** 4;
    while (plan.count < count) {
        var total_weight: u64 = 0;
        for (self.candidates.items, 0..) |row, i| {
            if (row.value <= remaining and used[i] < row.max_number)
                total_weight += row.weight;
        }
        if (total_weight == 0) break;
        var ticket = random.uintLessThan(u64, total_weight);
        for (self.candidates.items, 0..) |row, i| {
            if (row.value > remaining or used[i] >= row.max_number) continue;
            if (ticket >= row.weight) {
                ticket -= row.weight;
                continue;
            }
            var reward = Reward{ .orb_id = row.orb_id, .gold = row.gold };
            if (row.role_rarity != 0) {
                reward.role_id = try self.chooseRole(random, row.role_rarity);
                reward.role_star = row.role_star;
            }
            plan.items[plan.count] = reward;
            plan.count += 1;
            used[i] += 1;
            remaining -= row.value;
            break;
        }
    }
    return plan;
}

// Explicit four-color test distribution, separate from the authored pool roll.
fn rollAllColors(self: *const Self, random: std.Random) !Plan {
    var plan = Plan{};
    for (self.color_orbs, 0..) |orb, i| {
        plan.items[i] = .{ .orb_id = orb.orb_id, .gold = orb.gold };
        if (orb.role_rarity != 0) {
            plan.items[i].role_id = try self.chooseRole(random, orb.role_rarity);
            plan.items[i].role_star = orb.role_star;
        }
    }
    plan.count = 4;
    return plan;
}

fn chooseRole(self: *const Self, random: std.Random, rarity: u32) !u32 {
    var eligible: usize = 0;
    for (self.roles.items) |role| {
        if (role.rarity == rarity) eligible += 1;
    }
    if (eligible == 0) return error.MissingGridFightRewardRole;
    var ticket = random.uintLessThan(usize, eligible);
    for (self.roles.items) |role| {
        if (role.rarity != rarity) continue;
        if (ticket == 0) return role.role_id;
        ticket -= 1;
    }
    unreachable;
}

test "reward sampler enforces per-candidate caps and remaining budget" {
    var capped = try fromRows(std.testing.allocator, 80001, 20, &.{
        .{ .basic_bonus_id = 1, .value = 1, .max_number = 1, .weight = 100, .orb_id = 197, .gold = 1 },
    }, &.{});
    defer capped.deinit();
    var prng = std.Random.DefaultPrng.init(17);
    const capped_plan = try capped.roll(prng.random(), 3);
    try std.testing.expectEqual(@as(u32, 1), capped_plan.count);
    try std.testing.expectEqual(@as(u32, 1), capped_plan.items[0].gold);

    var limited = try fromRows(std.testing.allocator, 80001, 3, &.{
        .{ .basic_bonus_id = 1, .value = 2, .max_number = 99, .weight = 100, .orb_id = 197, .gold = 2 },
    }, &.{});
    defer limited.deinit();
    const limited_plan = try limited.roll(prng.random(), 3);
    try std.testing.expectEqual(@as(u32, 1), limited_plan.count);
}

test "random role grants preserve native role IDs and filter by rarity" {
    var rewards = try fromRows(std.testing.allocator, 80001, 20, &.{
        .{ .basic_bonus_id = 9004, .value = 3, .max_number = 1, .weight = 100, .orb_id = 200003, .role_rarity = 3, .role_star = 1 },
    }, &.{
        .{ .role_id = 1001, .rarity = 1 },
        .{ .role_id = 15061, .rarity = 3 },
    });
    defer rewards.deinit();
    var prng = std.Random.DefaultPrng.init(29);
    const plan = try rewards.roll(prng.random(), 3);
    try std.testing.expectEqual(@as(u32, 1), plan.count);
    try std.testing.expectEqual(@as(u32, 15061), plan.items[0].role_id);
    try std.testing.expectEqual(@as(u32, 1), plan.items[0].role_star);
    try std.testing.expectEqual(@as(u32, 200003), plan.items[0].orb_id);
    try std.testing.expectEqual(@as(u32, 0), plan.items[0].gold);
}

/// Resolve all contents at issuance. The caller owns any extra grant list.
pub fn resolveOrb(self: *const Self, a: std.mem.Allocator, random: std.Random, orb_id: u32) !Reward {
    const rows = self.orb_rows orelse return error.MissingGridFightOrbCatalog;
    for (rows.value) |orb| if (orb.OrbID == orb_id) {
        if (!self.hasCatalogBonusRoot(orb.BonusID)) {
            if (self.configuredOrb(orb_id)) |configured| return self.resolveConfiguredOrb(a, random, configured);
        }
        var result = try self.resolveBonus(a, random, orb.BonusID);
        result.orb_id = orb_id;
        return result;
    };
    return error.InvalidGridFightOrb;
}

// Use the authored cost/star Orb as the display carrier. The stored reward
// freezes the actual RoleID, so pickup and save/restore never reroll it.
pub fn roleOrbId(self: *const Self, cost: u32, star: u32) !u32 {
    const rows = self.orb_rows orelse return error.MissingGridFightOrbCatalog;
    for (rows.value) |orb| {
        const leaf = self.basic(orb.BonusID) orelse continue;
        if (!std.mem.eql(u8, leaf.BonusType, "RandomAvatar") or leaf.BonusTypeParamList.len != 2) continue;
        if (leaf.BonusTypeParamList[0] == cost and leaf.BonusTypeParamList[1] == star) return orb.OrbID;
    }
    return error.MissingGridFightRoleOrb;
}

pub fn itemOrbId(self: *const Self, item_id: u32) !u32 {
    const rows = self.orb_rows orelse return error.MissingGridFightOrbCatalog;
    for (rows.value) |orb| {
        const leaf = self.basic(orb.BonusID) orelse continue;
        if (!std.mem.eql(u8, leaf.BonusType, "Item") or leaf.BonusTypeParamList.len == 0) continue;
        if (leaf.BonusTypeParamList[0] == item_id) return orb.OrbID;
    }
    return error.MissingGridFightItemOrb;
}

// Role and item orbs can have long IDs unrelated to their display color.
pub fn orbGrade(self: *const Self, orb_id: u32) ?usize {
    const rows = self.orb_rows orelse return null;
    for (rows.value) |row| {
        if (row.OrbID != orb_id) continue;
        for ([_][]const u8{ "White", "Blue", "Glod", "Colorful" }, 0..) |name, index| {
            if (std.mem.eql(u8, row.Type, name)) return index;
        }
        return null;
    }
    return null;
}

fn configuredOrb(self: *const Self, orb_id: u32) ?ConfiguredOrb {
    const rows = self.orb_overrides orelse return null;
    for (rows.value.rows) |row| if (row.OrbId == orb_id) return row;
    if (!rows.value.use_color_fallback or std.mem.indexOfScalar(u32, rows.value.skip_color_fallback, orb_id) != null) return null;
    const catalog = self.orb_rows orelse return null;
    const color = for (catalog.value) |row| {
        if (row.OrbID == orb_id) break row.Type;
    } else return null;
    // The extracted enum spells Gold as Glod; runtime configuration uses Gold.
    const name = if (std.mem.eql(u8, color, "Glod")) "Gold" else color;
    for (rows.value.color_pools) |pool| {
        if (std.mem.eql(u8, pool.name, name)) return .{ .OrbId = orb_id, .variants = pool.variants };
    }
    return null;
}

fn hasCatalogBonusRoot(self: *const Self, bonus_id: u32) bool {
    if (bonus_id == 20030 or self.basic(bonus_id) != null) return true;
    if (self.combination_rows) |combos| for (combos.value) |row| {
        if (row.BonusID == bonus_id) return true;
    };
    if (self.pool_rows) |pools| for (pools.value) |row| {
        if (row.RandomBonusID == bonus_id) return true;
    };
    return false;
}

pub fn hasOrbRoot(self: *const Self, orb_id: u32) bool {
    const rows = self.orb_rows orelse return false;
    for (rows.value) |orb| if (orb.OrbID == orb_id) {
        return self.hasCatalogBonusRoot(orb.BonusID) or self.configuredOrb(orb_id) != null;
    };
    return false;
}

// Resolve a gameplay pool with the same frozen bundle semantics as an Orb.
// The caller owns presentation; no artificial client OrbID is introduced.
pub fn resolveConfiguredPool(self: *const Self, a: std.mem.Allocator, random: std.Random, variants: []const ConfiguredVariant) !Reward {
    return self.resolveConfiguredOrb(a, random, .{ .OrbId = 0, .variants = variants });
}

// Complete bundles use configurable weights (default1). Value/MaxValue are
// quantities, unlike extracted BasicBonus.Value's budget valuation.
fn resolveConfiguredOrb(self: *const Self, a: std.mem.Allocator, random: std.Random, configured: ConfiguredOrb) !Reward {
    const variants = configured.variants;
    var total_weight: u64 = 0;
    for (variants) |variant| total_weight += variant.weight;
    if (total_weight == 0) return error.UnsupportedGridFightOrbReward;
    var ticket = random.uintLessThan(u64, total_weight);
    const selected = for (variants) |variant| {
        if (ticket < variant.weight) break variant.rewards;
        ticket -= variant.weight;
    } else unreachable;
    var grants = std.ArrayList(Grant).init(a);
    defer grants.deinit();
    for (selected) |row| {
        const count = if (row.MaxValue == 0) row.Value else random.intRangeAtMost(u32, row.Value, row.MaxValue);
        if (std.mem.eql(u8, row.BonusType, "Gold")) {
            try grants.append(.{ .gold = count });
        } else if (std.mem.eql(u8, row.BonusType, "Exp")) {
            try grants.append(.{ .experience = count });
        } else if (std.mem.eql(u8, row.BonusType, "Refresh")) {
            try grants.append(.{ .refreshes = count });
        } else if (std.mem.eql(u8, row.BonusType, "LevelUp")) {
            try grants.append(.{ .experience = self.level_up_exp * count });
        } else {
            const basic_row = BasicRow{ .BonusID = 0, .BonusType = row.BonusType, .BonusTypeParam = row.BonusTypeParam, .BonusTypeParamList = row.BonusTypeParamList };
            for (0..count) |_| try self.appendBasic(random, basic_row, &grants);
        }
    }
    return rewardFromGrants(&grants, configured.OrbId);
}

// Preserve this reward pool's membership while resolving its one base catalog
// entry before cost selection. The caller owns only the returned role list.
pub fn stageRoles(self: *const Self, a: std.mem.Allocator, shop: *const Shop, stage: ?u32) !std.ArrayList(RoleDefinition) {
    return self.stageRolesWithOptions(a, shop, stage, .{});
}

pub fn stageRolesWithOptions(self: *const Self, a: std.mem.Allocator, shop: *const Shop, stage: ?u32, role_options: @import("GridFightRoleSwitch.zig").State) !std.ArrayList(RoleDefinition) {
    var result = std.ArrayList(RoleDefinition).init(a);
    errdefer result.deinit();
    for (self.roles.items) |definition| {
        const base = for (shop.roles.items) |row| {
            if (row.role_id == definition.role_id) break row;
        } else continue;
        const role = shop.resolveRoleOptions(base, stage, role_options) orelse continue;
        try result.append(.{ .role_id = role.role_id, .rarity = role.rarity, .traits = role.traits });
    }
    return result;
}

fn openingRoles(self: *const Self, a: std.mem.Allocator, shop: *const Shop, module_id: u32) !std.ArrayList(RoleDefinition) {
    var eligible = std.ArrayList(RoleDefinition).init(a);
    errdefer eligible.deinit();
    for (shop.roles.items) |base| {
        const role = shop.resolveStageRole(base, null) orelse continue;
        if (!shop.eligible(role, module_id, &.{})) continue;
        if (std.mem.indexOfScalar(u32, self.initial_excluded_roles.items, role.role_id) != null) continue;
        try eligible.append(.{ .role_id = role.role_id, .rarity = role.rarity, .traits = role.traits });
    }
    return eligible;
}

pub fn rollOpening(self: *const Self, a: std.mem.Allocator, random: std.Random, shop: *const Shop, module_id: u32, all_colors: bool, count: u32) !Plan {
    var opening = self.*;
    opening.roles = try self.openingRoles(a, shop, module_id);
    defer opening.roles.deinit();
    return if (all_colors) opening.rollAllColors(random) else opening.roll(random, count);
}

pub fn resolveInitialBonus(self: *const Self, a: std.mem.Allocator, random: std.Random, shop: *const Shop, module_id: u32, bonus_id: u32) !Reward {
    var opening = self.*;
    opening.roles = try self.openingRoles(a, shop, module_id);
    defer opening.roles.deinit();
    return opening.resolveBonus(a, random, bonus_id);
}

pub fn resolveBonus(self: *const Self, a: std.mem.Allocator, random: std.Random, bonus_id: u32) !Reward {
    var grants = std.ArrayList(Grant).init(a);
    defer grants.deinit();
    try self.expandBonus(a, random, bonus_id, &grants);
    return rewardFromGrants(&grants, 0);
}

fn rewardFromGrants(grants: *std.ArrayList(Grant), orb_id: u32) Reward {
    if (grants.items.len == 0) return .{ .orb_id = orb_id };
    const primary = grants.orderedRemove(0);
    var result = Reward{
        .orb_id = orb_id,
        .gold = primary.gold,
        .role_id = primary.role_id,
        .role_star = primary.role_star,
        .item_id = primary.item_id,
        .experience = primary.experience,
        .refreshes = primary.refreshes,
        .spawn_orb_id = primary.spawn_orb_id,
        .cyrene_poem_id = primary.cyrene_poem_id,
        .role_equipment = primary.role_equipment,
    };
    if (grants.items.len != 0) {
        result.extra = grants.*;
        grants.* = std.ArrayList(Grant).init(grants.allocator);
    }
    return result;
}

fn basic(self: *const Self, id: u32) ?BasicRow {
    const rows = self.basic_rows orelse return null;
    for (rows.value) |row| if (row.BonusID == id) return row;
    return null;
}

fn appendBasic(self: *const Self, random: std.Random, row: BasicRow, grants: *std.ArrayList(Grant)) !void {
    const kind = row.BonusType;
    if (std.mem.eql(u8, kind, "Gold")) return grants.append(.{ .gold = row.BonusTypeParam });
    // Item ParamList[0] is authoritative; scalarParam is zero or a different ID on authored rows.
    if (std.mem.eql(u8, kind, "Item")) return grants.append(.{ .item_id = row.BonusTypeParamList[0] });
    if (std.mem.eql(u8, kind, "Exp")) return grants.append(.{ .experience = row.BonusTypeParam });
    if (std.mem.eql(u8, kind, "Refresh")) return grants.append(.{ .refreshes = row.BonusTypeParam });
    if (std.mem.eql(u8, kind, "Orb")) {
        if (row.BonusTypeParamList.len == 0) return error.UnsupportedGridFightOrbReward;
        // An Orb leaf spawns a new world orb; it is not opened inside its parent.
        return grants.append(.{ .spawn_orb_id = row.BonusTypeParamList[0] });
    }
    if (std.mem.eql(u8, kind, "RandomEquipByCategory") or std.mem.eql(u8, kind, "RandomEquipByFunc")) {
        if (row.BonusTypeParamList.len != 1) return error.UnsupportedGridFightOrbReward;
        return grants.append(.{ .item_id = try self.chooseEquipment(random, row.BonusTypeParamList[0], std.mem.eql(u8, kind, "RandomEquipByFunc")) });
    }
    if (std.mem.eql(u8, kind, "SpecificAvatarWithEquip") or std.mem.eql(u8, kind, "SpecificAvatarWithRandomEquip")) {
        const params = row.BonusTypeParamList;
        if (params.len < 3) return error.UnsupportedGridFightOrbReward;
        var grant = Grant{ .role_id = params[0], .role_star = params[1] };
        if (std.mem.eql(u8, kind, "SpecificAvatarWithEquip")) {
            if (params.len - 2 > grant.role_equipment.len) return error.UnsupportedGridFightOrbReward;
            @memcpy(grant.role_equipment[0 .. params.len - 2], params[2..]);
        } else {
            // Authored12011123 = [1201,1,3,3]: one1-star role and three Emblems.
            // Uniform independent draws within the requested category are server policy.
            if (params.len != 4 or params[2] > grant.role_equipment.len) return error.UnsupportedGridFightOrbReward;
            for (grant.role_equipment[0..params[2]]) |*id| id.* = try self.chooseEquipment(random, params[3], false);
        }
        return grants.append(grant);
    }
    if (std.mem.eql(u8, kind, "RandomAvatar") or std.mem.eql(u8, kind, "SpecificAvatar")) {
        if (row.BonusTypeParamList.len != 2) return error.UnsupportedGridFightOrbReward;
        const key = row.BonusTypeParamList[0];
        const star = row.BonusTypeParamList[1];
        if (std.mem.eql(u8, kind, "SpecificAvatar")) {
            // ParamList is authoritative; scalarParam differs on authored1014.
            return grants.append(.{ .role_id = key, .role_star = star });
        }
        const role_id = self.chooseRole(random, key) catch return error.UnsupportedGridFightOrbReward;
        return grants.append(.{ .role_id = role_id, .role_star = star });
    }
    return error.UnsupportedGridFightOrbReward;
}

// Numeric names are from the exact4.5.51 GridFightEquipCategory/EquipFuncType enums.
const equipment_categories = [_][]const u8{ "", "Basic", "Craftable", "Emblem", "Crown", "TraitSpecial", "Artifacts", "Radiant", "Support", "Other", "Material", "Trash", "GoldTrash", "Hack", "FateEquip" };
const equipment_functions = [_][]const u8{ "", "", "AvatarMaxNumberAdd", "Leader", "", "CraftableThiefGlove", "RadiantThiefGlove", "", "", "", "OriginEmblem", "ClassEmblem", "AddTraitLayer" };

pub fn equipmentCategoryName(key: u32) ![]const u8 {
    if (key == 0 or key >= equipment_categories.len) return error.UnsupportedGridFightOrbReward;
    return equipment_categories[key];
}

pub fn chooseEquipment(self: *const Self, random: std.Random, key: u32, by_function: bool) !u32 {
    const names: []const []const u8 = if (by_function) &equipment_functions else &equipment_categories;
    if (key >= names.len or names[key].len == 0) return error.UnsupportedGridFightOrbReward;
    const rows = self.equipment_rows orelse return error.MissingGridFightEquipmentRules;
    var chosen: ?u32 = null;
    var seen: usize = 0;
    for (rows.value) |item| {
        const value = if (by_function) item.EquipFunc else item.EquipCategory;
        if (!std.mem.eql(u8, value, names[key])) continue;
        seen += 1;
        if (random.uintLessThan(usize, seen) == 0) chosen = item.ID;
    }
    return chosen orelse error.MissingGridFightEquipmentPool;
}

// User identified the missing catalog entries: silver/gold Night Demi-god
// crystals. Exact weights and coin counts are not exported. The simulator
// chooses uniformly among role/Gold/equipment, with6/12Gold respectively.
// Existing combination siblings (e.g.23103's Item205) remain intact.
fn appendNightCrystal(self: *const Self, random: std.Random, golden: bool, grants: *std.ArrayList(Grant)) !void {
    const cost: u32 = if (golden) 4 else 3;
    switch (random.uintLessThan(u32, 3)) {
        0 => {
            var selected: ?u32 = null;
            var seen: usize = 0;
            for (self.roles.items) |role| {
                if (role.rarity != cost or std.mem.indexOfScalar(u32, role.traits, 1012) == null) continue;
                seen += 1;
                if (random.uintLessThan(usize, seen) == 0) selected = role.role_id;
            }
            try grants.append(.{ .role_id = selected orelse return error.MissingGridFightRewardRole, .role_star = 1 });
        },
        1 => try grants.append(.{ .gold = if (golden) 12 else 6 }),
        2 => try grants.append(.{ .item_id = try self.chooseEquipment(random, if (golden) 2 else 1, false) }),
        else => unreachable,
    }
}

fn expandBonus(self: *const Self, a: std.mem.Allocator, random: std.Random, id: u32, grants: *std.ArrayList(Grant)) anyerror!void {
    // Explicit missing-row recovery from the user's gameplay identification.
    // Do not alter the extracted Excel files or infer other absent IDs.
    if (id == 20030) return grants.append(.{ .gold = 3 });
    if (id == 21041) return self.appendNightCrystal(random, false, grants);
    if (id == 21028) return self.appendNightCrystal(random, true, grants);
    if (self.basic(id)) |row| return self.appendBasic(random, row, grants);
    if (self.combination_rows) |combos| for (combos.value) |row| {
        if (row.BonusID != id) continue;
        if (row.CombinationBonusList.len != row.BonusNumberList.len) return error.InvalidGridFightBonus;
        for (row.CombinationBonusList, row.BonusNumberList) |child, count| {
            // Native preview D02A725..D02A751 truncates ten-thousandth counts.
            // Matching this count convention is the simulator's server policy.
            for (0..count / 10000) |_| try self.expandBonus(a, random, child, grants);
        }
        return;
    };
    if (self.pool_rows) |pools| for (pools.value) |row| {
        if (row.RandomBonusID != id) continue;
        if (row.BonusList.len != row.BonusWeightList.len or row.BonusList.len != row.BonusMaxNumberList.len) return error.InvalidGridFightBonus;
        const used = try a.alloc(u32, row.BonusList.len);
        defer a.free(used);
        @memset(used, 0);
        var remaining = row.TotalValue;
        // Sequential eligible-candidate sampling is explicit simulator policy:
        // exact authored weights/caps/costs, no overspending or equal-weight guess.
        while (true) {
            var total_weight: u64 = 0;
            for (row.BonusList, 0..) |child, i| {
                const leaf = self.basic(child) orelse return error.UnsupportedGridFightOrbReward;
                if (leaf.Value <= remaining and used[i] < row.BonusMaxNumberList[i]) total_weight += row.BonusWeightList[i];
            }
            if (total_weight == 0) break;
            var ticket = random.uintLessThan(u64, total_weight);
            for (row.BonusList, 0..) |child, i| {
                const leaf = self.basic(child).?;
                if (leaf.Value > remaining or used[i] >= row.BonusMaxNumberList[i]) continue;
                if (ticket >= row.BonusWeightList[i]) {
                    ticket -= row.BonusWeightList[i];
                    continue;
                }
                try self.appendBasic(random, leaf, grants);
                used[i] += 1;
                remaining -= leaf.Value;
                break;
            }
        }
        return;
    };
    return error.UnsupportedGridFightOrbReward;
}
