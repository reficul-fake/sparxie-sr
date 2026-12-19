const std = @import("std");
const wire = @import("protocol").client.grid_fight;
const Shop = @import("GridFightShop.zig");

// Scalar state is copied with Active snapshots and persisted with the session.
pub const State = struct {
    portal106_refreshes: u32 = 0,
    portal106_rewarded: bool = false,
    portal120_paid_refreshes: u32 = 0,
    portal120_rewarded: bool = false,
    portal126_interest_received: u32 = 0,
    portal126_rewarded: bool = false,
    augment102201_refreshes: u32 = 0,
    rotating_rarity: u32 = 0,
    procurement_refreshes: [2]u32 = .{ 0, 0 },
    five_cost_purchases: [2]u32 = .{ 0, 0 },
    prime_rarities: u8 = 0,
    promoted_four_cost: bool = false,
    free_role_purchases: u32 = 0,
    upgraded_role_ids: [5]u32 = .{ 0, 0, 0, 0, 0 },
    three_star_merges: u32 = 0,
    herta_rewards: u32 = 0,
    two_cost_merges: u32 = 0,
    quantum_merges: u32 = 0,
    duplicate_eight_paid: bool = false,
    insurance_hp_lost: u32 = 0,
    insurance_rewards_paid: u32 = 0,
    lethal_protection_used: bool = false,
    lethal_protection_pending: bool = false,
    gold_spent_this_node: bool = false,
    previous_node_spent_gold: bool = false,
};

// Record only actual interest payouts, not other gold grants. The caller owns
// the ordinary Active transaction and battle/node duplicate guard.
pub fn recordInterest(current: anytype, amount: u32) void {
    if (current.selected_portal_id != 126 or current.economy_effects.portal126_rewarded) return;
    current.economy_effects.portal126_interest_received += amount;
}

// Portal126: opening40024 gives Jade/Aventurine; the later40-interest reward
// is the same-version Topaz RoleID1112. Full benches retain a fixed-role Orb.
pub fn applyInterestContract(state: anytype, a: std.mem.Allocator, config: anytype, notify: *wire.SyncUpdateResultScNotify) !usize {
    const current = if (state.active) |*value| value else return error.MissingGridFightSession;
    const effects = &current.economy_effects;
    if (current.selected_portal_id != 126 or effects.portal126_rewarded or effects.portal126_interest_received < 40) return 0;
    var source = wire.UpdateSource.init(a);
    errdefer source.deinit();
    source.source_kind = @enumFromInt(11);
    try source.source_args.append(126);
    try state.grantRoleOrOrb(a, config, 1112, 1, &source);
    effects.portal126_rewarded = true;
    try notify.sources.append(source);
    return 1;
}

// Pure purchase terms shared by actual admission and intent opportunity checks.
// preceding counts purchases in the same automatic pair before this card.
pub fn purchasePrice(current: anytype, offer: Shop.Offer, preceding: u32) u32 {
    return if (current.economy_effects.free_role_purchases > preceding) 0 else offer.price;
}
pub const RolePurchase = struct { price: u32, rarity: u32, star: u32, promote_four: bool, promote_cost: bool };
pub fn rolePurchase(current: anytype, offer: Shop.Offer) !RolePurchase {
    const rarity = (current.role_rules.get(offer.role_id) orelse return error.InvalidGridFightRole).rarity;
    const promote_four = !current.economy_effects.promoted_four_cost and std.mem.indexOfScalar(u32, current.augments.items, 202201) != null and rarity == 4;
    const promote_cost = current.economy_effects.upgraded_role_ids[rarity - 1] == 0 and std.mem.indexOfScalar(u32, current.augments.items, 303901) != null;
    return .{
        .price = purchasePrice(current, offer, 0),
        .rarity = rarity,
        .star = if (promote_four or promote_cost) @max(offer.star, 2) else offer.star,
        .promote_four = promote_four,
        .promote_cost = promote_cost,
    };
}

pub fn refreshCost(current: anytype) u32 {
    if (current.selected_portal_id == 120 and current.economy_effects.portal120_rewarded) return 1;
    return current.shop_refresh_cost;
}

pub fn forcedRarity(current: anytype) ?u32 {
    // Market intervention takes priority if two forced-cost cycles coincide.
    if (std.mem.indexOfScalar(u32, current.augments.items, 102201) != null and current.economy_effects.augment102201_refreshes % 4 == 0) return 3;
    for ([_]u32{ 201201, 303101 }, [_]u32{ 7, 5 }, current.economy_effects.procurement_refreshes) |id, interval, count| {
        if (std.mem.indexOfScalar(u32, current.augments.items, id) == null or (count + 1) % interval != 0) continue;
        var left: ?u32 = null;
        var position: u32 = 23;
        for (current.roles[0..current.role_count]) |role| {
            if (role.pos_index < 14 or role.pos_index > 22 or role.pos_index >= position) continue;
            position = role.pos_index;
            left = role.role_id;
        }
        if (left) |role_id| return (current.role_rules.get(role_id) orelse return null).rarity;
    }
    return null;
}

// Cost forcing and concept-Portal trait weights compose in the same sampler.
// Automatic node shelves call it without forcing or counting a manual roll.
pub fn rollShop(config: anytype, random: std.Random, current: anytype, manual: bool, preserve_locked: bool, offers: []Shop.Offer) !void {
    const shop = &config.shop.?;
    var options = shopOptions(current, config.activity_module_id, manual);
    for (offers, current.shop_offers, 0..) |*offer, previous, slot| {
        offer.* = previous;
        if (preserve_locked and current.shop_locked and current.shop_sold & (@as(u8, 1) << @as(u3, @intCast(slot))) == 0) {
            options.preserve_slots |= @as(u8, 1) << @as(u3, @intCast(slot));
        }
    }
    if (options.preserve_slots & 16 == 0) if (config.cyrene) |rules| {
        if (rules.choosePoem(random, current)) |poem| {
            offers[4] = poem;
            options.preserve_slots |= 16;
        }
    };
    var next = current.shop_random;
    // Authored forced-cost effects bypass the ordinary probability batch and pity.
    if (options.forced_rarity == null) options.random_state = &next;
    try shop.rollConfigured(random, current.level, options, offers);
    if (options.preserve_slots & 1 == 0) try @import("GridFightCyrene.zig").applyLeftStar(current, offers, shop);
    current.shop_random = next;
    @import("GridFightShopFeedback.zig").replaced(current, offers, options.preserve_slots & (if (preserve_locked and current.shop_locked) ~current.shop_sold else @as(u8, 0)), options.forced_rarity == null);
}

pub fn shopOptions(current: anytype, module_id: u32, manual: bool) Shop.RollOptions {
    return .{
        .module_id = module_id,
        .jingyuan_role_id = @import("GridFightRoleStages.zig").currentJingYuanRoleId(current),
        .role_options = current.role_options,
        .stock = @import("GridFightShopStock.zig").fromCurrent(current),
        .unlocked_experts = current.unlocked_experts.items,
        .portal_id = current.selected_portal_id,
        .market_vitality = std.mem.indexOfScalar(u32, current.augments.items, 200801) != null,
        .excluded_roles = current.economy_effects.upgraded_role_ids,
        .prank_enabled = std.mem.indexOfScalar(u32, current.augments.items, 260701) != null,
        .forced_rarity = if (manual) forcedRarity(current) else null,
        .boosted_rarity = if (current.selected_portal_id == 114 and current.economy_effects.rotating_rarity != 0) current.economy_effects.rotating_rarity else null,
        .five_cost_bonus = @import("GridFightEnhance.zig").blackSwanParameter(current, 5),
    };
}

// Choose once when entering a preparation phase, never on a manual refresh or
// Resume. Uniform selection among nonzero, eligible costs is simulator policy.
pub fn beginPreparation(shop: *const Shop, random: std.Random, current: anytype, module_id: u32) !void {
    current.economy_effects.rotating_rarity = 0;
    if (current.selected_portal_id != 114) return;
    const weights = try shop.configuredWeights(current.level, shopOptions(current, module_id, false));
    var choices: [5]u32 = undefined;
    var count: usize = 0;
    for (weights, 0..) |weight, index| if (weight != 0) {
        choices[count] = @intCast(index + 1);
        count += 1;
    };
    if (count == 0) return error.MissingGridFightShopCandidates;
    current.economy_effects.rotating_rarity = choices[random.uintLessThan(usize, count)];
}

// Call once after a successful explicit shop refresh, within the caller's
// refresh snapshot transaction. was_paid describes actual gold spent; consuming
// a free refresh does not progress Portal120. Node-entry auto-rolls do not call
// this hook. Acquisition's five free refreshes are a normal acquire rule.
pub fn onRefresh(state: anytype, a: std.mem.Allocator, config: anytype, was_paid: bool, notify: *wire.SyncUpdateResultScNotify) !void {
    const current = if (state.active) |*value| value else return error.MissingGridFightSession;
    if (std.mem.indexOfScalar(u32, current.augments.items, 102201) != null) current.economy_effects.augment102201_refreshes += 1;
    for ([_]u32{ 201201, 303101 }, &current.economy_effects.procurement_refreshes) |id, *count| {
        if (std.mem.indexOfScalar(u32, current.augments.items, id) != null) count.* += 1;
    }
    if (std.mem.indexOfScalar(u32, current.augments.items, 102901) != null) {
        var duplicate = false;
        for (current.shop_offers, 0..) |offer, index| {
            if (offer.special_goods_id != 0) continue;
            for (current.shop_offers[0..index]) |previous| if (previous.special_goods_id == 0 and previous.role_id == offer.role_id) {
                duplicate = true;
                break;
            };
        }
        if (duplicate) try grant(state, a, config, 102901, .{ .gold = 1 }, notify);
    }
    if (was_paid and std.mem.indexOfScalar(u32, current.augments.items, 301601) != null) {
        var source = wire.UpdateSource.init(a);
        errdefer source.deinit();
        source.source_kind = @enumFromInt(10);
        try source.source_args.append(301601);
        try state.applyGrant(a, config, .{ .experience = 2 }, &source);
        try notify.sources.append(source);
    }
    if (std.mem.indexOfScalar(u32, current.augments.items, 300401) != null and std.crypto.random.float(f64) < 0.45) {
        var source = wire.UpdateSource.init(a);
        errdefer source.deinit();
        source.source_kind = @enumFromInt(10);
        try source.source_args.append(300401);
        try state.applyGrant(a, config, .{ .refreshes = 1 }, &source);
        try notify.sources.append(source);
    }
    switch (current.selected_portal_id orelse 0) {
        106 => {
            const progress = &current.economy_effects;
            if (progress.portal106_rewarded) return;
            progress.portal106_refreshes += 1;
            if (progress.portal106_refreshes < 20) return;
            var source = wire.UpdateSource.init(a);
            errdefer source.deinit();
            source.source_kind = @enumFromInt(11);
            try source.source_args.append(106);
            // Portal106.DelayedShowBonus205 -> Item350105 (employee projector).
            try state.applyGrant(a, config, .{ .gold = 30, .item_id = 350105 }, &source);
            progress.portal106_rewarded = true;
            try notify.sources.append(source);
        },
        120 => {
            const progress = &current.economy_effects;
            if (progress.portal120_rewarded or !was_paid) return;
            progress.portal120_paid_refreshes += 1;
            if (progress.portal120_paid_refreshes < 30) return;
            var source = wire.UpdateSource.init(a);
            errdefer source.deinit();
            source.source_kind = @enumFromInt(11);
            try source.source_args.append(120);
            try state.applyGrant(a, config, .{ .gold = 20 }, &source);
            progress.portal120_rewarded = true;
            // The triggering refresh was paid at the old price. Only subsequent
            // refreshes use one gold, and the shelf update exposes that price.
            current.shop_refresh_cost = 1;
            try source.updates.append(.{ .payload = .{ .shop = try state.makeShopUpdate(a) } });
            try notify.sources.append(source);
        },
        else => {},
    }
}

fn grant(state: anytype, a: std.mem.Allocator, config: anytype, id: u32, reward: @import("GridFightRewards.zig").Grant, notify: *wire.SyncUpdateResultScNotify) !void {
    var source = wire.UpdateSource.init(a);
    errdefer source.deinit();
    source.source_kind = @enumFromInt(10);
    try source.source_args.append(id);
    try state.applyGrant(a, config, reward, &source);
    try notify.sources.append(source);
}

pub fn onPurchase(state: anytype, a: std.mem.Allocator, config: anytype, offers: []const Shop.Offer, notify: *wire.SyncUpdateResultScNotify) !void {
    const current = &state.active.?;
    for (offers) |offer| {
        const rarity = (current.role_rules.get(offer.role_id) orelse return error.InvalidGridFightRole).rarity;
        if (rarity == 5) for ([_]u32{ 101201, 101202 }, &current.economy_effects.five_cost_purchases) |id, *count| {
            if (std.mem.indexOfScalar(u32, current.augments.items, id) == null) continue;
            count.* += 1;
            if (count.* % 3 == 0) try grant(state, a, config, id, .{ .gold = 3 }, notify);
        };
        if (std.mem.indexOfScalar(u32, current.augments.items, 200201) != null) {
            const bit = @as(u8, 1) << @as(u3, @intCast(rarity - 1));
            if (current.economy_effects.prime_rarities & bit == 0) {
                current.economy_effects.prime_rarities |= bit;
                try grant(state, a, config, 200201, .{ .experience = ([_]u32{ 2, 3, 5, 7, 11 })[rarity - 1] }, notify);
            }
        }
    }
}

pub fn onExperiencePurchase(state: anytype, a: std.mem.Allocator, config: anytype, notify: *wire.SyncUpdateResultScNotify) !void {
    const current = &state.active.?;
    if (std.mem.indexOfScalar(u32, current.augments.items, 301301) == null) return;
    var slots: [5]usize = undefined;
    var count: usize = 0;
    for (current.shop_offers, 0..) |offer, index| {
        if (current.shop_sold & (@as(u8, 1) << @as(u3, @intCast(index))) != 0 or offer.special_goods_id != 0) continue;
        const rarity = (current.role_rules.get(offer.role_id) orelse return error.InvalidGridFightRole).rarity;
        if (rarity >= 5) continue;
        var options = shopOptions(current, config.activity_module_id, false);
        options.forced_rarity = rarity + 1;
        options.forced_star = offer.star;
        for (try config.shop.?.configuredWeights(current.level, options)) |weight| {
            if (weight == 0) continue;
            slots[count] = index;
            count += 1;
            break;
        }
    }
    if (count == 0) return;
    const index = slots[std.crypto.random.uintLessThan(usize, count)];
    const cost = current.role_rules.get(current.shop_offers[index].role_id).?.rarity + 1;
    var options = shopOptions(current, config.activity_module_id, false);
    options.forced_rarity = cost;
    options.forced_star = current.shop_offers[index].star;
    var offers: [5]Shop.Offer = undefined;
    try config.shop.?.rollConfigured(std.crypto.random, current.level, options, &offers);
    current.shop_offers[index] = offers[0];
    @import("GridFightShopFeedback.zig").neutralReplacement(current, @as(u8, 1) << @as(u3, @intCast(index)));
    var source = wire.UpdateSource.init(a);
    errdefer source.deinit();
    source.source_kind = @enumFromInt(10);
    try source.source_args.append(301301);
    try source.updates.append(.{ .payload = .{ .shop = try state.makeShopUpdate(a) } });
    try notify.sources.append(source);
}

//302101: the visible description specifies50% for a lower grade. The two
//hidden parameters2/1 are interpreted as an independent2% chance for one
//Colorful Orb (simulator policy; the original strategy script is unavailable).
//Only the caller's newly completed pickup invokes this hook. Spawned rewards
//are frozen by the ordinary Orb path and can themselves trigger on later pickup.
pub fn onOrbCollected(state: anytype, a: std.mem.Allocator, config: anytype, orb_id: u32, random: std.Random, notify: *wire.SyncUpdateResultScNotify) !void {
    const current = if (state.active) |*value| value else return error.MissingGridFightSession;
    if (std.mem.indexOfScalar(u32, current.augments.items, 302101) == null) return;
    const rewards = config.rewards orelse return error.MissingGridFightRewards;
    if (rewards.orb_rows == null) return error.MissingGridFightOrbCatalog;
    const grade = rewards.orbGrade(orb_id) orelse return;
    var source = wire.UpdateSource.init(a);
    errdefer source.deinit();
    source.source_kind = @enumFromInt(10);
    try source.source_args.append(302101);
    const ordinary_orbs = [_]u32{ 100, 200, 300, 400 };
    if (grade != 0 and random.uintLessThan(u32, 100) < 50) {
        const orb = try state.spawnOrb(config, ordinary_orbs[grade - 1]);
        try source.updates.append(.{ .payload = .{ .add_orb = .{ .uid = orb.uid, .orb_id = orb.orb_id } } });
    }
    if (random.uintLessThan(u32, 100) < 2) {
        const orb = try state.spawnOrb(config, ordinary_orbs[3]);
        try source.updates.append(.{ .payload = .{ .add_orb = .{ .uid = orb.uid, .orb_id = orb.orb_id } } });
    }
    if (source.updates.items.len == 0) {
        source.deinit();
        return;
    }
    try notify.sources.append(source);
}
