const std = @import("std");
const wire = @import("protocol").client.grid_fight;

pub const State = struct {
    acquired: bool = false,
    acquired_action_base: u32 = 0,
};

pub fn onAcquire(current: anytype, id: u32) void {
    if (id != 260701 or current.prank_effects.acquired) return;
    current.prank_effects = .{ .acquired = true, .acquired_action_base = current.action_base };
}

// Shop, its options and the mutable offers are generic to avoid importing Shop
// or Config back into the post-sampling hook. Loaded shop membership already
// filters the season; eligible and excluded_roles retain module/Expert/bans.
pub fn transformOffers(shop: anytype, options: anytype, offers: anytype, random: std.Random) !void {
    if (!options.prank_enabled) return;
    for (offers) |*offer| {
        const rarity = for (shop.roles.items) |role| {
            if (role.role_id == offer.role_id) break role.rarity;
        } else return error.InvalidGridFightShopRole;
        const target_id: u32 = switch (rarity) {
            2 => 1306,
            4 => 1501,
            else => continue,
        };
        if (std.mem.indexOfScalar(u32, &options.excluded_roles, target_id) != null or !options.stock.available(target_id, offer.star)) continue;
        const target = for (shop.roles.items) |role| {
            if (role.role_id == target_id) break role;
        } else continue;
        if (target.rarity != rarity or !shop.eligible(target, options.module_id, options.unlocked_experts)) continue;
        if (random.float(f64) >= 0.2) continue;
        const price = try shop.buyPrice(target_id, offer.star);
        offer.role_id = target_id;
        offer.price = price;
    }
}

// Run before ordinary node effects capture bench conditions and opening gold.
// The caller owns RoundBegin's duplicate guard and the Active transaction.
pub fn onNodeStart(state: anytype, a: std.mem.Allocator, config: anytype, notify: *wire.SyncUpdateResultScNotify) !usize {
    const current = if (state.active) |*value| value else return error.MissingGridFightSession;
    if (!current.prank_effects.acquired or current.action_base == current.prank_effects.acquired_action_base) return 0;
    var source = wire.UpdateSource.init(a);
    errdefer source.deinit();
    source.source_kind = @enumFromInt(10);
    try source.source_args.append(260701);
    var index: usize = 0;
    while (index < current.role_count) {
        const role = current.roles[index];
        const coins: u32 = switch (role.role_id) {
            1306 => 2,
            1501 => 4,
            else => 0,
        };
        if (coins == 0 or role.star != 1 or role.pos_index < 14 or role.pos_index > 22) {
            index += 1;
            continue;
        }
        const gold_before = current.gold;
        // Reuse ordinary destruction/equipment detachment only. The authored
        // departure payout is independent of the normal role-sale price and
        // never invokes sale-triggered equipment dismantling or other bonuses.
        _ = try state.recycleRole(config, role.uid);
        current.gold = gold_before + coins;
        try source.updates.append(.{ .payload = .{ .remove_role_uid = role.uid } });
        // recycleRole swaps the final owned role into this array index.
    }
    if (source.updates.items.len == 0) {
        source.deinit();
        return 0;
    }
    try source.updates.append(.{ .payload = .{ .gold_total = current.gold } });
    try notify.sources.append(source);
    return 1;
}
