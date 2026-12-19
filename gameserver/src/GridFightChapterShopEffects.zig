//! Company Selection's immediate shelf and once-per-entered-chapter renewal.
const std = @import("std");
const wire = @import("protocol").client.grid_fight;
const Economy = @import("GridFightEconomyEffects.zig");
const Shop = @import("GridFightShop.zig");

// Value-only anchors are included in Active rollback and reflected save scalars.
pub const State = struct {
    acquired: bool = false,
    last_paid_chapter: u32 = 0,
};

// Called by the chapter_shop acquire reward inside its existing source10 group.
// The caller owns the Active transaction, including subsequent reward failures.
pub fn acquire(state: anytype, a: std.mem.Allocator, config: anytype, source: *wire.UpdateSource) !void {
    const current = if (state.active) |*value| value else return error.MissingGridFightSession;
    if (current.chapter_shop_effects.acquired) return;
    try openShop(state, a, config, source);
    current.chapter_shop_effects = .{ .acquired = true, .last_paid_chapter = current.initial.node.chapter_id };
}

// Node entry also covers chapter shortcuts. The acquisition chapter has already
// been paid, so its following RoundBegin and ordinary nodes never pay again.
pub fn onNodeStart(state: anytype, a: std.mem.Allocator, config: anytype, notify: *wire.SyncUpdateResultScNotify) !usize {
    const current = if (state.active) |*value| value else return error.MissingGridFightSession;
    const effects = &current.chapter_shop_effects;
    if (!effects.acquired or current.initial.node.chapter_id <= effects.last_paid_chapter) return 0;
    var source = wire.UpdateSource.init(a);
    errdefer source.deinit();
    source.source_kind = @enumFromInt(10);
    try source.source_args.append(301401);
    try openShop(state, a, config, &source);
    try notify.sources.append(source);
    effects.last_paid_chapter = current.initial.node.chapter_id;
    return 1;
}

fn eligible(shop: *const Shop, role: Shop.Role, options: Shop.RollOptions) bool {
    return role.rarity == 4 and shop.eligible(role, options.module_id, options.unlocked_experts) and
        std.mem.indexOfScalar(u32, &options.excluded_roles, role.role_id) == null;
}

fn openShop(state: anytype, a: std.mem.Allocator, config: anytype, source: *wire.UpdateSource) !void {
    const current = &state.active.?;
    const shop = config.shop orelse return error.MissingGridFightShop;
    const options = Economy.shopOptions(current, config.activity_module_id, false);
    var candidates = std.ArrayList(u32).init(a);
    defer candidates.deinit();
    for (shop.roles.items) |base| {
        const role = shop.resolveRoleOptions(base, options.jingyuan_role_id, options.role_options) orelse continue;
        if (shop.isBanned(base.role_id, options.module_id)) continue;
        if (!eligible(&shop, role, options)) continue;
        if (std.mem.indexOfScalar(u32, candidates.items, role.role_id) == null) try candidates.append(role.role_id);
    }
    if (candidates.items.len < current.shop_offers.len) return error.MissingGridFightShopCandidates;
    var offers: [5]Shop.Offer = undefined;
    // Sample distinct full RoleIDs uniformly without replacement. This is
    // simulator policy; the authored effect supplies only five and four-cost.
    // Membership comes from the season-loaded Shop and its normal filters.
    for (&offers, 0..) |*offer, index| {
        const chosen = index + std.crypto.random.uintLessThan(usize, candidates.items.len - index);
        std.mem.swap(u32, &candidates.items[index], &candidates.items[chosen]);
        const id = candidates.items[index];
        offer.* = .{ .role_id = id, .star = 1, .price = try shop.buyPrice(id, 1) };
    }
    // Keep ordinary probability display even at levels whose four-cost weight
    // is zero: an authored special shelf bypasses only the rarity draw.
    const weights = try shop.configuredWeights(current.level, options);
    if (config.cyrene) |rules| try rules.rollPoem(std.crypto.random, current, &offers, &shop);
    @import("GridFightShopFeedback.zig").neutralReplacement(current, 31);
    current.shop_offers = offers;
    current.shop_weights = weights;
    current.shop_sold = 0;
    // This replaces locked shelves while preserving the lock marker. It spends
    // no gold, manual/free refreshes, free-purchase credits or purchase counters.
    try state.applyGrant(a, config, .{ .gold = 3 }, source);
    try source.updates.append(.{ .payload = .{ .shop = try state.makeShopUpdate(a) } });
}
