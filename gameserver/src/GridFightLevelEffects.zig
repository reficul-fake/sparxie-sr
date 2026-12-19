//! Per-level strategy rewards. Scalar anchors survive Active snapshots and saves.
const std = @import("std");
const wire = @import("protocol").client.grid_fight;
const Shop = @import("GridFightShop.zig");

pub const State = struct {
    spy_level: ?u32 = null,
    rising_level: ?u32 = null,
};

// Acquisition reserves the current level: only later actual level crossings pay.
pub fn onAcquire(current: anytype, id: u32) void {
    switch (id) {
        300201 => current.level_effects.spy_level = current.level,
        301101 => current.level_effects.rising_level = current.level,
        else => {},
    }
}

fn owns(current: anytype, id: u32) bool {
    return std.mem.indexOfScalar(u32, current.augments.items, id) != null;
}

// Invoke inside the caller's Active transaction, before draining merge rewards.
// A legacy save without anchors starts at its restored level without backpay.
pub fn checkpoint(state: anytype, a: std.mem.Allocator, config: anytype, notify: *wire.SyncUpdateResultScNotify) !void {
    const current = if (state.active) |*value| value else return error.MissingGridFightSession;
    if (owns(current, 300201)) {
        if (current.level_effects.spy_level == null) current.level_effects.spy_level = current.level;
        while (current.level_effects.spy_level.? < current.level) {
            const level = current.level_effects.spy_level.? + 1;
            try spyLevel(state, a, config, level, notify);
            current.level_effects.spy_level = level;
        }
    }
    if (owns(current, 301101)) {
        if (current.level_effects.rising_level == null) current.level_effects.rising_level = current.level;
        while (current.level_effects.rising_level.? < current.level) {
            const level = current.level_effects.rising_level.? + 1;
            try risingLevel(state, a, config, level, notify);
            current.level_effects.rising_level = level;
        }
    }
}

fn slotBit(index: usize) u8 {
    return @as(u8, 1) << @as(u3, @intCast(index));
}

fn spyLevel(state: anytype, a: std.mem.Allocator, config: anytype, level: u32, notify: *wire.SyncUpdateResultScNotify) !void {
    const current = &state.active.?;
    // Refresh every crossed level with that level's probabilities. Unlike node
    // refreshes, this replaces every slot even when the shelf is locked.
    const final_level = current.level;
    const locked = current.shop_locked;
    current.level = level;
    current.shop_locked = false;
    defer {
        current.level = final_level;
        current.shop_locked = locked;
    }
    try state.refreshShopFree(config);
    @import("GridFightShopFeedback.zig").neutralReplacement(current, 31);
    current.level = final_level;
    current.shop_locked = locked;

    var source = wire.UpdateSource.init(a);
    errdefer source.deinit();
    source.source_kind = @enumFromInt(10);
    try source.source_args.append(300201);
    // Authored parameter is three, ranked by actual offer price. Equal prices
    // take the lowest shelf index first for a stable, reproducible tie break.
    for (0..3) |_| {
        var best: ?usize = null;
        for (current.shop_offers, 0..) |offer, index| {
            // Poems and other special goods are not characters to steal.
            if (current.shop_sold & slotBit(index) != 0 or offer.special_goods_id != 0) continue;
            if (best == null or offer.price > current.shop_offers[best.?].price) best = index;
        }
        const index = best orelse break;
        const offer = current.shop_offers[index];
        try state.grantRoleOrOrb(a, config, offer.role_id, offer.star, &source);
        current.shop_sold |= slotBit(index);
    }
    // Theft is a grant, not a purchase: no gold, first-buy, purchase or manual
    // refresh counters are touched; all five original prices/stars stay intact.
    try source.updates.append(.{ .payload = .{ .shop = try state.makeShopUpdate(a) } });
    try notify.sources.append(source);
}

fn rewardEligible(shop: *const Shop, current: anytype, module_id: u32, role: Shop.Role) bool {
    if (!shop.eligible(role, module_id, current.unlocked_experts.items)) return false;

    const rule = current.role_rules.get(role.role_id) orelse return false;
    return rule.max_star >= 2;
}

fn risingRole(shop: *const Shop, current: anytype, module_id: u32, level: u32) !u32 {
    const desired = @max(level -| 4, 1);
    var maximum: u32 = 0;
    for (shop.roles.items) |role| {
        if (rewardEligible(shop, current, module_id, role)) maximum = @max(maximum, role.rarity);
    }
    if (maximum == 0) return error.MissingGridFightShopCandidates;
    // The installed pool stops at five cost. Clamp a higher requested cost to
    // the highest eligible cost (level10's six becomes five); uniformly sample
    // identities at that cost. This is explicit simulator policy.
    const cost = @min(desired, maximum);
    var count: usize = 0;
    var chosen: ?u32 = null;
    for (shop.roles.items) |role| {
        if (role.rarity != cost or !rewardEligible(shop, current, module_id, role)) continue;
        count += 1;
        if (std.crypto.random.uintLessThan(usize, count) == 0) chosen = role.role_id;
    }
    return chosen orelse error.MissingGridFightShopCandidates;
}

fn risingLevel(state: anytype, a: std.mem.Allocator, config: anytype, level: u32, notify: *wire.SyncUpdateResultScNotify) !void {
    const shop = config.shop orelse return error.MissingGridFightShop;
    const current = &state.active.?;
    const id = try risingRole(&shop, current, config.activity_module_id, level);
    var source = wire.UpdateSource.init(a);
    errdefer source.deinit();
    source.source_kind = @enumFromInt(10);
    try source.source_args.append(301101);
    try state.grantRoleOrOrb(a, config, id, 2, &source);
    try state.applyGrant(a, config, .{ .gold = 1 }, &source);
    try notify.sources.append(source);
}
