const std = @import("std");
const Json = @import("data/json_resource.zig");
const RoleStages = @import("GridFightRoleStages.zig");
const Self = @This();

pub const Offer = struct { role_id: u32, star: u32 = 1, price: u32, special_goods_id: u32 = 0 };
pub const Role = struct { base_role_id: u32 = 0, role_id: u32, rarity: u32, ordinary_pool: bool, expert: bool = false, traits: []const u32 = &.{} };
pub const TraitBias = struct { portal_id: u32, trait_id: u32, weight_bonus: u32 };
pub const RollOptions = struct {
    module_id: u32,
    random_state: ?*@import("GridFightShopRandom.zig") = null,
    preserve_slots: u8 = 0,
    stock: @import("GridFightShopStock.zig") = .{},
    unlocked_experts: []const u32 = &.{},
    portal_id: ?u32 = null,
    forced_rarity: ?u32 = null,
    forced_star: ?u32 = null,
    jingyuan_role_id: ?u32 = null,
    role_options: @import("GridFightRoleSwitch.zig").State = .{},
    market_vitality: bool = false,
    boosted_rarity: ?u32 = null,
    five_cost_bonus: f64 = 0,
    prank_enabled: bool = false,
    excluded_roles: [5]u32 = .{ 0, 0, 0, 0, 0 },
};
pub const StarChance = struct { base: f64, per_level: f64 };
pub const LevelWeights = struct { level: u32, weights: [5]u32 };
pub const Price = struct { rarity: u32, buy: [4]u32, sell: [4]u32 };
const Ban = struct { RoleId: u32, ModuleId: u32 };

roles: std.ArrayList(Role),
levels: std.ArrayList(LevelWeights),
prices: std.ArrayList(Price),
bans: std.ArrayList(Ban),
trait_biases: std.ArrayList(TraitBias),
slots: u32,
refresh_cost: u32,
portal_star_chance: ?StarChance = null,
market_star_chance: ?StarChance = null,

// Only retain the two scalar constants from the heterogeneous Excel table.
const Constants = struct {
    slots: u32,
    refresh_cost: u32,

    pub fn jsonParse(a: std.mem.Allocator, source: anytype, options: std.json.ParseOptions) std.json.ParseError(@TypeOf(source.*))!@This() {
        const rows = try std.json.innerParse(std.json.Value, a, source, options);
        var slots: ?u32 = null;
        var refresh_cost: ?u32 = null;
        for (rows.array.items) |row| {
            const name = row.object.get("ConstValueName").?.string;
            if (std.mem.eql(u8, name, "GridFight_CardNumberPerRefresh")) {
                slots = @intCast(row.object.get("Value").?.object.get("Value").?.integer);
            } else if (std.mem.eql(u8, name, "GridFight_LotteryRefreshGold")) {
                refresh_cost = @intCast(row.object.get("Value").?.object.get("Value").?.integer);
            }
        }
        return .{ .slots = slots orelse return error.MissingField, .refresh_cost = refresh_cost orelse return error.MissingField };
    }
};

fn loadRows(comptime Row: type, a: std.mem.Allocator, directory: []const u8, name: []const u8) !std.json.Parsed([]const Row) {
    const path = try std.fs.path.join(a, &.{ directory, name });
    defer a.free(path);
    return Json.load([]const Row, a, path);
}

pub fn load(a: std.mem.Allocator, directory: []const u8, season_id: u32) !Self {
    const RoleRow = struct {
        ID: u32,
        Rarity: u32,
        SeasonID: u32 = 0,
        SeasonIDList: []const u32 = &.{},
        IsInPool: bool = false,
        IsExpert: u32 = 0,
        TraitList: []const u32 = &.{},
    };
    const ParamRow = struct { ID: u32, EffectParamList: []const struct { Value: f64 } = &.{} };
    const LevelRow = struct {
        PlayerLevel: u32,
        Rarity1Weight: u32,
        Rarity2Weight: u32,
        Rarity3Weight: u32,
        Rarity4Weight: u32,
        Rarity5Weight: u32,
    };
    const PriceRow = struct {
        Rarity: u32,
        BuyGoldStar1: u32,
        BuyGoldStar2: u32,
        BuyGoldStar3: u32,
        BuyGoldStar4: u32,
        SellGoldStar1: u32,
        SellGoldStar2: u32,
        SellGoldStar3: u32,
        SellGoldStar4: u32,
    };
    const role_rows = try loadRows(RoleRow, a, directory, "GridFightRoleBasicInfo.json");
    defer role_rows.deinit();
    const level_rows = try loadRows(LevelRow, a, directory, "GridFightPlayerLevel.json");
    defer level_rows.deinit();
    const price_rows = try loadRows(PriceRow, a, directory, "GridFightShopPrice.json");
    defer price_rows.deinit();
    const ban_rows = try loadRows(Ban, a, directory, "GridFightModuleBanRole.json");
    defer ban_rows.deinit();
    const portal_rows = try loadRows(ParamRow, a, directory, "GridFightPortalBuff.json");
    defer portal_rows.deinit();
    const augment_rows = try loadRows(ParamRow, a, directory, "GridFightAugment.json");
    defer augment_rows.deinit();
    const const_path = try std.fs.path.join(a, &.{ directory, "GridFightConstCommon.json" });
    defer a.free(const_path);
    const constants = try Json.load(Constants, a, const_path);
    defer constants.deinit();
    if (constants.value.slots == 0) return error.InvalidGridFightShopSlots;
    var result = Self{
        .roles = std.ArrayList(Role).init(a),
        .levels = std.ArrayList(LevelWeights).init(a),
        .prices = std.ArrayList(Price).init(a),
        .bans = std.ArrayList(Ban).init(a),
        .trait_biases = std.ArrayList(TraitBias).init(a),
        .slots = constants.value.slots,
        .refresh_cost = constants.value.refresh_cost,
    };
    errdefer result.deinit();
    for (role_rows.value) |row| {
        if (row.SeasonIDList.len != 0) {
            if (std.mem.indexOfScalar(u32, row.SeasonIDList, season_id) == null) continue;
        } else if (row.SeasonID != 0 and row.SeasonID != season_id) continue;
        if (row.ID == 0 or row.Rarity == 0 or row.Rarity > 5) return error.InvalidGridFightShopRole;
        // Keep Experts for prices and explicit invitation unlocks.
        // Ordinary rolls exclude them until that membership is supplied.
        const traits = try a.dupe(u32, row.TraitList);
        errdefer a.free(traits);
        try result.roles.append(.{ .role_id = row.ID, .rarity = row.Rarity, .ordinary_pool = row.IsInPool and row.IsExpert == 0, .expert = row.IsExpert != 0, .traits = traits });
    }
    const switches = try loadRows(@import("GridFightRoleRules.zig").SwitchRow, a, directory, "GridFightRoleSwitchConfig.json");
    defer switches.deinit();
    for (result.roles.items) |*role| for (switches.value) |row| {
        if (role.role_id == row.BaseRoleID or role.role_id == row.RoleID) role.base_role_id = row.BaseRoleID;
    };
    for (level_rows.value) |row| try result.levels.append(.{
        .level = row.PlayerLevel,
        .weights = .{ row.Rarity1Weight, row.Rarity2Weight, row.Rarity3Weight, row.Rarity4Weight, row.Rarity5Weight },
    });
    for (price_rows.value) |row| try result.prices.append(.{
        .rarity = row.Rarity,
        .buy = .{ row.BuyGoldStar1, row.BuyGoldStar2, row.BuyGoldStar3, row.BuyGoldStar4 },
        .sell = .{ row.SellGoldStar1, row.SellGoldStar2, row.SellGoldStar3, row.SellGoldStar4 },
    });
    for (augment_rows.value) |row| {
        if (row.ID != 200801) continue;
        if (row.EffectParamList.len != 2) return error.InvalidGridFightShopStarChance;
        result.market_star_chance = .{ .base = row.EffectParamList[0].Value, .per_level = row.EffectParamList[1].Value };
    }
    for (portal_rows.value) |row| {
        if (row.ID == 121) {
            if (row.EffectParamList.len != 2) return error.InvalidGridFightShopStarChance;
            result.portal_star_chance = .{ .base = row.EffectParamList[0].Value, .per_level = row.EffectParamList[1].Value };
        }
        if (row.ID < 1001 or row.ID > 1016) continue;
        if (row.EffectParamList.len != 3) return error.InvalidGridFightPortalShopBias;
        try result.trait_biases.append(.{
            .portal_id = row.ID,
            .trait_id = @intFromFloat(row.EffectParamList[1].Value),
            .weight_bonus = @intFromFloat(row.EffectParamList[2].Value),
        });
    }
    try result.bans.appendSlice(ban_rows.value);
    return result;
}

pub fn isBanned(self: *const Self, role_id: u32, module_id: u32) bool {
    for (self.bans.items) |ban| if (ban.RoleId == role_id and ban.ModuleId == module_id) return true;
    return false;
}
pub fn eligible(self: *const Self, role: Role, module_id: u32, unlocked: []const u32) bool {
    if (!role.ordinary_pool and !(role.expert and std.mem.indexOfScalar(u32, unlocked, role.role_id) != null)) return false;
    return !self.isBanned(role.role_id, module_id);
}

// Excel supplies rarity weights, membership, bans, prices and concept-Portal
// trait/weight parameters. Run-owned ordinary rolls use ShopRandom; one-off
// effect/reward callers without run state retain their independent draws.
pub fn roll(self: *const Self, random: std.Random, level: u32, over_charge: bool, module_id: u32, offers: []Offer) !void {
    return self.rollWithExperts(random, level, over_charge, module_id, &.{}, offers);
}

pub fn rollWithExperts(self: *const Self, random: std.Random, level: u32, over_charge: bool, module_id: u32, unlocked: []const u32, offers: []Offer) !void {
    // Installed role tables have no separate OC rarity weights.
    _ = over_charge;
    return self.rollConfigured(random, level, .{ .module_id = module_id, .unlocked_experts = unlocked }, offers);
}

// A stage replaces the one ordinary base identity before cost sampling. Hidden
// rows provide authored cost/traits/prices without adding parallel pool entries.
pub fn resolveStageRole(self: *const Self, row: Role, stage: ?u32) ?Role {
    // Higher-cost SilverWolf rows are metadata, not independent pool tickets.
    if (row.role_id == 15062 or row.role_id == 15063) return null;
    if (row.base_role_id != 0 and row.base_role_id != row.role_id) return null;
    if (!RoleStages.isJingYuanFamily(row.role_id)) return row;
    // These hidden rows also carry IsInPool=true in the installed table.
    // Only the base identity contributes an ordinary ticket, even unmodified.
    if (row.role_id != 1204) return null;
    const target_id = stage orelse return row;
    if (!RoleStages.isJingYuanFamily(target_id)) return null;
    for (self.roles.items) |target| {
        if (target.role_id != target_id) continue;
        var result = target;
        result.ordinary_pool = row.ordinary_pool;
        result.expert = row.expert;
        return result;
    }
    return null;
}

// Cost, traits and names all come from the selected authored row. The base
// row still owns the ordinary-pool ticket; aliases never add another draw.
pub fn resolveRoleOptions(self: *const Self, row: Role, stage: ?u32, role_options: @import("GridFightRoleSwitch.zig").State) ?Role {
    const base = self.resolveStageRole(row, stage) orelse return null;
    const selected_id = role_options.resolve(base.role_id);
    if (selected_id == base.role_id) return base;
    for (self.roles.items) |target| {
        if (target.role_id != selected_id) continue;
        var result = target;
        result.ordinary_pool = base.ordinary_pool;
        result.expert = base.expert;
        return result;
    }
    return null;
}

fn eligibleRoleOptions(self: *const Self, row: Role, stage: ?u32, module_id: u32, unlocked: []const u32, role_options: @import("GridFightRoleSwitch.zig").State) ?Role {
    const role = self.resolveRoleOptions(row, stage, role_options) orelse return null;
    if (!self.eligible(role, module_id, unlocked)) return null;
    if (row.role_id != role.role_id and self.isBanned(row.role_id, module_id)) return null;
    return role;
}

fn eligibleForRoll(self: *const Self, row: Role, options: RollOptions) ?Role {
    const role = self.eligibleRoleOptions(row, options.jingyuan_role_id, options.module_id, options.unlocked_experts, options.role_options) orelse return null;
    if (!options.stock.available(role.role_id, options.forced_star orelse 1)) return null;
    for (options.excluded_roles) |excluded| {
        if (options.role_options.resolve(excluded) == role.role_id) return null;
    }
    return role;
}

// Reward roles use the same season/module/Expert membership, without shop-only
// trait weighting or the removed-from-shop list.
pub fn chooseRole(self: *const Self, random: std.Random, cost: u32, module_id: u32, unlocked: []const u32) !u32 {
    return self.chooseRoleWithStage(random, cost, module_id, unlocked, null);
}

pub fn chooseRoleWithStage(self: *const Self, random: std.Random, cost: u32, module_id: u32, unlocked: []const u32, jingyuan_role_id: ?u32) !u32 {
    return self.chooseRoleWithOptions(random, cost, module_id, unlocked, jingyuan_role_id, .{});
}

pub fn chooseRoleWithOptions(self: *const Self, random: std.Random, cost: u32, module_id: u32, unlocked: []const u32, jingyuan_role_id: ?u32, role_options: @import("GridFightRoleSwitch.zig").State) !u32 {
    var chosen: ?u32 = null;
    var count: usize = 0;
    for (self.roles.items) |row| {
        const role = self.eligibleRoleOptions(row, jingyuan_role_id, module_id, unlocked, role_options) orelse continue;
        if (role.rarity != cost) continue;
        count += 1;
        if (random.uintLessThan(usize, count) == 0) chosen = role.role_id;
    }
    return chosen orelse error.MissingGridFightShopCandidates;
}

pub fn portalBias(self: *const Self, portal_id: ?u32) ?TraitBias {
    const id = portal_id orelse return null;
    for (self.trait_biases.items) |bias| if (bias.portal_id == id) return bias;
    return null;
}

fn roleWeight(role: Role, bias: ?TraitBias, stock: @import("GridFightShopStock.zig")) u64 {
    // The original backend formula is absent. Treat the authored40/30 as a
    // relative identity-weight bonus: ordinary100, matching trait140/130.
    // Rarity probabilities come from configuredWeights, including authored card effects.
    const bonus: u64 = if (bias) |row|
        (if (std.mem.indexOfScalar(u32, role.traits, row.trait_id) != null) row.weight_bonus else 0)
    else
        0;
    const weight = 100 + bonus;
    // The expanded pool uses remaining-card identity weights within each cost.
    // This is simulator policy; these identity weights do not alter rarity odds.
    return if (stock.bonus_copies != 0) weight * stock.remaining(role.role_id) else weight;
}

// Manual rolls, forced-cost strategies and node-entry shelves share this pool.
// A forced cost only changes rarity; it never bypasses bans or Expert unlocks.
pub fn family(self: *const Self, role_id: u32) u32 {
    for (self.roles.items) |row| if (row.role_id == role_id and row.base_role_id != 0) return RoleStages.canonicalFamily(row.base_role_id);
    return RoleStages.canonicalFamily(role_id);
}

pub fn rollConfigured(self: *const Self, random: std.Random, level: u32, options: RollOptions, offers: []Offer) !void {
    if (offers.len != @as(usize, self.slots)) return error.InvalidGridFightShopSlots;
    const level_weights = try self.configuredWeights(level, options);
    const bias = self.portalBias(options.portal_id);
    var role_weights = [_]u64{0} ** 5;
    for (self.roles.items) |row| if (self.eligibleForRoll(row, options)) |role| {
        role_weights[role.rarity - 1] += roleWeight(role, bias, options.stock);
    };
    var total_weight: u64 = 0;
    for (level_weights, role_weights) |weight, identities| if (identities != 0) {
        total_weight += weight;
    };
    if (total_weight == 0) return error.MissingGridFightShopCandidates;
    const tracking = if (options.forced_rarity == null) options.random_state else null;
    var next = if (tracking) |value| value.* else @import("GridFightShopRandom.zig"){};
    // A family changing cost keeps purchase interest, but starts that cost
    // without absence assistance before the first new identity is sampled.
    if (tracking != null) for (self.roles.items) |row| {
        const role = self.eligibleForRoll(row, options) orelse continue;
        const id = self.family(role.role_id);
        if (next.intent.entry(id)) |entry| {
            if (entry.cost != 0 and entry.cost != role.rarity) next.intent.resetAssist(id);
        }
    };
    for (offers, 0..) |*offer, slot| {
        if (options.preserve_slots & (@as(u8, 1) << @as(u3, @intCast(slot))) != 0) continue;
        const rarity: u32 = if (tracking != null) next.rarity(random, level_weights) else value: {
            var ticket = random.uintLessThan(u64, total_weight);
            for (level_weights, role_weights, 1..) |weight, identities, cost| {
                if (identities == 0) continue;
                if (ticket < weight) break :value @intCast(cost);
                ticket -= weight;
            }
            unreachable;
        };
        var identity_total: u64 = 0;
        var base_total: u64 = 0;
        var target_base: u64 = 0;
        var target_weight: u64 = 0;
        for (self.roles.items) |row| {
            const role = self.eligibleForRoll(row, options) orelse continue;
            if (role.rarity != rarity) continue;
            const owned = options.stock.ownedCopies(role.role_id) != 0;
            const base = roleWeight(role, bias, options.stock);
            const weight = if (tracking != null) base * next.intent.factorQ4(self.family(role.role_id), owned) else base;
            identity_total += weight;
            base_total += base;
            if (owned or next.intent.interest(self.family(role.role_id)) > 0) {
                target_base += base;
                target_weight += weight;
            }
        }
        var target_scale: f64 = 1;
        var other_scale: f64 = 1;
        if (tracking != null and target_weight != 0 and target_weight < identity_total) {
            const natural = @as(f64, @floatFromInt(target_base)) / @as(f64, @floatFromInt(base_total));
            const boosted = @as(f64, @floatFromInt(target_weight)) / @as(f64, @floatFromInt(identity_total));
            const capped = @min(boosted, @max(natural, boosted * @import("GridFightShopIntent.zig").target_chance_scale));
            target_scale = capped / boosted;
            other_scale = (1 - capped) / (1 - boosted);
        }
        var role_ticket = random.float(f64) * @as(f64, @floatFromInt(identity_total));
        for (self.roles.items) |row| {
            const role = self.eligibleForRoll(row, options) orelse continue;
            if (role.rarity != rarity) continue;
            const base = roleWeight(role, bias, options.stock);
            const held = options.stock.ownedCopies(role.role_id) != 0;
            const target = held or next.intent.interest(self.family(role.role_id)) > 0;
            const raw_weight = if (tracking != null) base * next.intent.factorQ4(self.family(role.role_id), held) else base;
            const weight = @as(f64, @floatFromInt(raw_weight)) * (if (target) target_scale else other_scale);
            if (role_ticket < weight) {
                const star = options.forced_star orelse 1;
                offer.* = .{ .role_id = role.role_id, .star = star, .price = try self.buyPrice(role.role_id, star) };
                break;
            }
            role_ticket -= weight;
        }
        // Observe the visible final identity, including Prank's same-cost replacement.
        const single = offers[slot..][0..1];
        try @import("GridFightPrankEffects.zig").transformOffers(self, options, single, random);
        _ = try self.applyStarChance(random, level, options, single, 0);
    }
    // One bounded identity assist per completed ordinary shelf, never per cell.
    if (tracking) |value| {
        const Intent = @import("GridFightShopIntent.zig");
        var targets: [Intent.capacity]Intent.Target = undefined;
        var target_count: usize = 0;
        for (self.roles.items) |row| {
            const role = self.eligibleForRoll(row, options) orelse continue;
            const id = self.family(role.role_id);
            const held = options.stock.ownedCopies(role.role_id) != 0;
            if (!held and next.intent.interest(id) <= 0) continue;
            if (target_count == targets.len) break;
            targets[target_count] = .{ .family = id, .cost = role.rarity, .held = held };
            target_count += 1;
        }
        var visible: [5]Intent.Visible = undefined;
        var visible_count: usize = 0;
        for (offers, 0..) |offer, slot| {
            if (options.preserve_slots & (@as(u8, 1) << @as(u3, @intCast(slot))) != 0 or offer.special_goods_id != 0) continue;
            const role = for (self.roles.items) |row| {
                if (row.role_id == offer.role_id) break row;
            } else continue;
            visible[visible_count] = .{ .family = self.family(offer.role_id), .cost = role.rarity };
            visible_count += 1;
        }
        next.intent.observeShelf(targets[0..target_count], visible[0..visible_count]);
        value.* = next;
    }
}

// The installed rows supply base and level-growth parameters. Linear growth
// from level1 and independent Portal/strategy checks are simulator policy.
fn starChance(parameters: ?StarChance, level: u32) !f64 {
    const row = parameters orelse return error.MissingGridFightShopStarChance;
    return @min(1, row.base + row.per_level * @as(f64, @floatFromInt(level - 1)));
}

// Explicit-star replacements retain their advertised star. Ordinary new offers
// and one-time acquisitions use the same final-identity stock and price checks.
pub fn applyStarChance(self: *const Self, random: std.Random, level: u32, options: RollOptions, offers: []Offer, sold: u8) !bool {
    if (options.forced_star != null or (options.portal_id != 121 and !options.market_vitality)) return false;
    const portal_chance = if (options.portal_id == 121) try starChance(self.portal_star_chance, level) else 0;
    const market_chance = if (options.market_vitality) try starChance(self.market_star_chance, level) else 0;
    var changed = false;
    for (offers, 0..) |*offer, index| {
        if (sold & (@as(u8, 1) << @as(u3, @intCast(index))) != 0 or offer.star != 1 or !options.stock.available(offer.role_id, 2)) continue;
        const rarity = for (self.roles.items) |role| {
            if (role.role_id == offer.role_id) break role.rarity;
        } else return error.InvalidGridFightShopRole;
        const chance = if (rarity <= 2) 1 - (1 - portal_chance) * (1 - market_chance) else portal_chance;
        if (chance <= 0 or random.float(f64) >= chance) continue;
        offer.star = 2;
        offer.price = try self.buyPrice(offer.role_id, offer.star);
        changed = true;
    }
    return changed;
}

// Portal114 models the UI's probability doubling, not an original backend
// formula. Keep the total unchanged; proportionally shrink other costs and
// assign integer rounding remainder to the largest remaining cost.
pub fn configuredWeights(self: *const Self, level: u32, options: RollOptions) ![5]u32 {
    var result = try self.weights(level);
    var available = [_]bool{false} ** 5;
    for (self.roles.items) |row| if (self.eligibleForRoll(row, options)) |role| {
        available[role.rarity - 1] = true;
    };
    for (&result, available) |*weight, present| if (!present) {
        weight.* = 0;
    };
    // A one-off forced shelf takes precedence without changing the phase's
    // saved boosted cost or the ordinary probabilities displayed to the player.
    if (options.forced_rarity) |rarity| {
        if (rarity == 0 or rarity > 5) return error.InvalidGridFightShopRole;
        result = [_]u32{0} ** 5;
        if (available[rarity - 1]) result[rarity - 1] = 100;
        return result;
    }
    if (options.five_cost_bonus != 0 and available[4]) {
        var total: u64 = 0;
        for (result) |weight| total += weight;
        const extra: u64 = @intFromFloat(@round(@as(f64, @floatFromInt(total)) * options.five_cost_bonus));
        // Treat the authored3% as percentage points (simulator policy), while
        // preserving total weight and the relative lower-cost distribution.
        setRarityWeight(&result, 4, @as(u64, result[4]) + extra);
    }
    const rarity = options.boosted_rarity orelse return result;
    if (rarity == 0 or rarity > 5) return error.InvalidGridFightShopRole;
    const index = rarity - 1;
    if (result[index] != 0) setRarityWeight(&result, index, @as(u64, result[index]) * 2);
    return result;
}

fn setRarityWeight(result: *[5]u32, index: usize, target: u64) void {
    const original = result[index];
    var total: u64 = 0;
    for (result) |weight| total += weight;
    if (original == total) return;
    const chosen = @min(total, target);
    var assigned = chosen;
    var largest: usize = if (index == 0) 1 else 0;
    const before = result.*;
    for (result, before, 0..) |*weight, old_weight, other| {
        if (other == index) {
            weight.* = @intCast(chosen);
            continue;
        }
        if (old_weight > before[largest]) largest = other;
        weight.* = @intCast(@as(u64, old_weight) * (total - chosen) / (total - original));
        assigned += weight.*;
    }
    result[largest] += @intCast(total - assigned);
}

pub fn weights(self: *const Self, level: u32) ![5]u32 {
    for (self.levels.items) |row| if (row.level == level) return row.weights;
    return error.InvalidGridFightShopLevel;
}

pub fn buyPrice(self: *const Self, role_id: u32, star: u32) !u32 {
    return self.price(role_id, star, true);
}

pub fn sellPrice(self: *const Self, role_id: u32, star: u32) !u32 {
    return self.price(role_id, star, false);
}

fn price(self: *const Self, role_id: u32, star: u32, buying: bool) !u32 {
    if (star == 0 or star > 4) return error.InvalidGridFightShopStar;
    for (self.roles.items) |role| {
        if (role.role_id != role_id) continue;
        for (self.prices.items) |row| {
            if (row.rarity != role.rarity) continue;
            return if (buying) row.buy[star - 1] else row.sell[star - 1];
        }
        return error.MissingGridFightShopPrice;
    }
    return error.InvalidGridFightShopRole;
}

pub fn deinit(self: *Self) void {
    for (self.roles.items) |role| self.roles.allocator.free(role.traits);
    self.roles.deinit();
    self.levels.deinit();
    self.prices.deinit();
    self.bans.deinit();
    self.trait_biases.deinit();
}
