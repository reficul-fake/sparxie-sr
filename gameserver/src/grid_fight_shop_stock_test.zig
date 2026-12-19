const std = @import("std");
const TestWire = @import("protocol").client.grid_fight;
const Config = @import("GridFightConfig.zig");
const State = @import("GridFightState.zig");
const Stock = @import("GridFightShopStock.zig");
const Economy = @import("GridFightEconomyEffects.zig");

test "GridFight shop stock caps merged copies rolls back batches and preserves special grants and sale returns" {
    const a = std.testing.allocator;
    var cfg = try Config.load(a, "../resources/GridFightSeasonModule.json", "../resources/GridFightDivisionInfo.json");
    defer cfg.deinit();
    cfg.bootstrap.?.test_mode.enabled = false;
    cfg.bootstrap.?.orb.all_colors = false;
    var state = State{};
    defer state.deinit();
    try state.start(a, cfg, .{ .season_id = cfg.season_id, .division_id = cfg.division_id });
    state.active.?.role_count = 0;
    state.active.?.gold = 1000;
    const shop = &cfg.shop.?;
    const id = for (shop.roles.items) |role| {
        if (role.rarity == 1 and shop.eligible(role, cfg.activity_module_id, &.{})) break role.role_id;
    } else return error.MissingTestRole;
    for (0..8) |_| _ = try state.addRole(id, 1);
    // A deployed two-star copy and bench copies share the same stock/merge pool.
    var deploy = TestWire.UpdatePosCsReq.init(a);
    defer deploy.deinit();
    try deploy.positions.append(.{ .uid = state.active.?.roles[0].uid, .pos_index = 1 });
    try state.updatePositions(deploy);
    try std.testing.expectEqual(@as(u32, 1), Stock.fromRoles(state.active.?.roles[0..state.active.?.role_count]).remaining(id));
    for (&state.active.?.shop_offers) |*offer| offer.* = .{ .role_id = id, .price = 1 };
    state.active.?.shop_sold = 0;
    var buy = std.ArrayList(u32).init(a);
    defer buy.deinit();
    try buy.appendSlice(&.{ 0, 1 });
    try std.testing.expectError(error.GridFightGoodsSold, state.buyGoods(buy.items, .player));
    try std.testing.expectEqual(@as(u32, 1000), state.active.?.gold);
    try std.testing.expectEqual(@as(u8, 0), state.active.?.shop_sold);
    try std.testing.expectEqual(@as(u32, 1), Stock.fromRoles(state.active.?.roles[0..state.active.?.role_count]).remaining(id));
    buy.shrinkRetainingCapacity(1);
    const ninth = try state.buyGoods(buy.items, .player);
    try std.testing.expectEqual(@as(u32, 3), ninth.grants[0].role.star);
    // Decode the actual wire projection: purchase arrival followed by both
    // merge stages, rather than deleting donors and updating a final star.
    var animated = TestWire.SyncUpdateResultScNotify.init(a);
    defer animated.deinit();
    try @import("GridFightRoleSync.zig").appendPurchase(a, &state, ninth, buy.items, &animated);
    const bytes = try animated.encode(a);
    defer a.free(bytes);
    var decoded = try TestWire.SyncUpdateResultScNotify.decode(bytes, a);
    defer decoded.deinit();
    try std.testing.expectEqual(@as(usize, 3), decoded.sources.items.len);
    try std.testing.expectEqual(@as(u32, 8), decoded.sources.items[0].source_kind);
    try std.testing.expectEqualSlices(u32, &.{0}, decoded.sources.items[0].source_args.items);
    try std.testing.expectEqual(@as(u32, 1), decoded.sources.items[0].updates.items[1].get_payload(.add_role).?.star);
    // This cascade has free bench space, but it must not first play a normal
    // buy-to-bench animation before the shop-origin merge.
    try std.testing.expect(ninth.grants[0].incoming.?.pos_index >= 14 and ninth.grants[0].incoming.?.pos_index <= 22);
    try std.testing.expectEqual(@as(u32, 23), decoded.sources.items[0].updates.items[1].get_payload(.add_role).?.pos_index);
    for (decoded.sources.items[1..], 2..) |merge, star| {
        try std.testing.expectEqual(@as(u32, 9), merge.source_kind);
        try std.testing.expectEqual(@as(usize, 4), merge.updates.items.len);
        for (merge.updates.items[0..3]) |update| try std.testing.expect(update.get_payload(.remove_role_uid) != 0);
        try std.testing.expectEqual(@as(u32, @intCast(star)), merge.updates.items[3].get_payload(.add_role).?.star);
    }

    var shelf = try state.makeShopUpdate(a);
    defer shelf.deinit();
    for (shelf.goods.items) |good| try std.testing.expect(good.sold);
    var offers: [5]Config.Shop.Offer = undefined;
    var random = std.Random.DefaultPrng.init(7);
    try shop.rollConfigured(random.random(), state.active.?.level, Economy.shopOptions(&state.active.?, cfg.activity_module_id, false), &offers);
    for (offers) |offer| try std.testing.expect(offer.role_id != id);
    const Save = @import("GridFightSave.zig");
    var formation = @import("GridFightFormation.zig"){};
    defer formation.deinit();
    const saved = try Save.encode(a, &state, &formation, cfg);
    defer a.free(saved);
    try Save.decode(a, saved, &state, &formation, cfg);
    try std.testing.expectError(error.GridFightGoodsSold, state.buyGoods(buy.items, .player));
    // Gifts use the ordinary grant/merge machinery without shop admission.
    var source = TestWire.UpdateSource.init(a);
    defer source.deinit();
    try state.grantRoleOrOrb(a, cfg, id, 1, &source);
    try std.testing.expectEqual(@as(usize, 2), state.active.?.role_count);
    var shelf_synced = false;
    for (source.updates.items) |update| if (update.get_payload(.shop) != null) {
        shelf_synced = true;
    };
    try std.testing.expect(shelf_synced);
    _ = try state.recycleRole(cfg, ninth.grants[0].role.uid);
    var returned = try state.makeShopUpdate(a);
    defer returned.deinit();
    try std.testing.expect(returned.goods.items[0].sold); // Actually purchased slot stays sold.
    try std.testing.expect(!returned.goods.items[1].sold); // Stock-only exclusion is reversible.
    try std.testing.expectEqual(@as(u32, 8), Stock.fromRoles(state.active.?.roles[0..state.active.?.role_count]).remaining(id));
    buy.items[0] = 1;
    const ordinary = try state.buyGoods(buy.items, .player);
    try std.testing.expectEqual(@as(usize, 0), ordinary.grants[0].merge_count);
    var ordinary_sync = TestWire.SyncUpdateResultScNotify.init(a);
    defer ordinary_sync.deinit();
    try @import("GridFightRoleSync.zig").appendPurchase(a, &state, ordinary, buy.items, &ordinary_sync);
    const ordinary_pos = ordinary_sync.sources.items[0].updates.items[1].get_payload(.add_role).?.pos_index;
    try std.testing.expect(ordinary_pos >= 14 and ordinary_pos <= 22);
    // A stale saved shelf cannot bypass Expert invitation membership.
    const expert = for (shop.roles.items) |role| {
        if (role.expert and !shop.isBanned(role.role_id, cfg.activity_module_id)) break role.role_id;
    } else return error.MissingTestExpert;
    state.active.?.shop_offers[0] = .{ .role_id = expert, .price = 1 };
    state.active.?.shop_sold = 0;
    buy.items[0] = 0;
    try std.testing.expectError(error.InvalidGridFightRole, state.buyGoods(buy.items, .player));
    var forbidden = try state.makeShopUpdate(a);
    defer forbidden.deinit();
    try std.testing.expect(forbidden.goods.items[0].sold);
    try state.active.?.unlocked_experts.append(expert);
    var invited = try state.makeShopUpdate(a);
    defer invited.deinit();
    try std.testing.expect(!invited.goods.items[0].sold);

    // Herta Epoch adds the authored216 cards to the ordinary pool and rewards
    // every newly obtained three-star copy, including a direct grant.
    try state.start(a, cfg, .{ .season_id = cfg.season_id, .division_id = cfg.division_id });
    state.active.?.selected_portal_id = 101;
    state.active.?.gold = 1000;
    try state.active.?.augments.append(352601);
    var herta_sync = TestWire.SyncUpdateResultScNotify.init(a);
    defer herta_sync.deinit();
    _ = try state.applyAcquisitionEffects(a, cfg, .augment, 352601, &herta_sync);
    try std.testing.expectEqual(@as(u32, 225), Stock.fromCurrent(&state.active.?).remaining(1013));
    for (0..8) |_| _ = try state.addRole(1013, 1);
    for (&state.active.?.shop_offers) |*offer| offer.* = .{ .role_id = 1013, .price = try shop.buyPrice(1013, 1) };
    state.active.?.shop_sold = 0;
    buy.items[0] = 0;
    const three_star_herta = try state.buyGoods(buy.items, .player);
    try std.testing.expectEqual(@as(u32, 3), three_star_herta.grants[0].role.star);
    try std.testing.expectEqual(@as(u32, 1), state.active.?.economy_effects.herta_rewards);
    try state.flushRoleEffects(a, cfg, &herta_sync);
    try std.testing.expectEqual(@as(u32, 216), Stock.fromCurrent(&state.active.?).remaining(1013));
    try std.testing.expectEqual(@as(u32, 7), Stock.fromCurrent(&state.active.?).remaining(1401));
    var still_available = try state.makeShopUpdate(a);
    defer still_available.deinit();
    try std.testing.expect(!still_available.goods.items[1].sold);

    // Isolate the identity while retaining the real price, cost and bonus model.
    var herta_pool = cfg.shop.?;
    herta_pool.roles = std.ArrayList(@import("GridFightShop.zig").Role).init(a);
    defer herta_pool.roles.deinit();
    for (shop.roles.items) |row| if (row.role_id == 1013) {
        try herta_pool.roles.append(row);
        break;
    };
    var herta_options = Economy.shopOptions(&state.active.?, cfg.activity_module_id, false);
    herta_options.forced_rarity = 1;
    var herta_offers: [5]@import("GridFightShop.zig").Offer = undefined;
    try herta_pool.rollConfigured(std.crypto.random, state.active.?.level, herta_options, &herta_offers);
    for (herta_offers) |offer| try std.testing.expectEqual(@as(u32, 1013), offer.role_id);

    _ = try state.addRole(1013, 3);
    try std.testing.expectEqual(@as(u32, 1), state.active.?.economy_effects.herta_rewards);
    const Formation = @import("GridFightFormation.zig");
    var formations = Formation{};
    defer formations.deinit();
    const pending_herta = try Save.encode(a, &state, &formations, cfg);
    defer a.free(pending_herta);
    try Save.decode(a, pending_herta, &state, &formations, cfg);
    try std.testing.expectEqual(@as(u32, 1), state.active.?.economy_effects.herta_rewards);
    try state.flushRoleEffects(a, cfg, &herta_sync);
    try std.testing.expectEqual(@as(u32, 6), Stock.fromCurrent(&state.active.?).remaining(1401));
    try state.flushRoleEffects(a, cfg, &herta_sync);
    try std.testing.expectEqual(@as(u32, 6), Stock.fromCurrent(&state.active.?).remaining(1401));

    // A direct third three-star copy may immediately merge to four-star, while
    // its one reward remains pending. Filling the bench must freeze that reward.
    _ = try state.addRole(1013, 3);
    try std.testing.expectEqual(@as(u32, 1), state.active.?.economy_effects.herta_rewards);
    try std.testing.expectEqual(@as(u32, 198), Stock.fromCurrent(&state.active.?).remaining(1013));
    const Bench = @import("GridFightBenchEffects.zig");
    for (state.active.?.role_rules.entries.items) |entry| {
        if (!entry.ordinary_pool or entry.role_id == 1013 or entry.role_id == 1401) continue;
        if (Bench.occupiedCount(state.active.?) == Bench.activeSlots(state.active.?)) break;
        _ = try state.addRole(entry.role_id, 1);
    }
    try std.testing.expectEqual(Bench.activeSlots(state.active.?), Bench.occupiedCount(state.active.?));
    const before_orbs = state.active.?.orbs.items.len;
    try state.flushRoleEffects(a, cfg, &herta_sync);
    try std.testing.expectEqual(before_orbs + 1, state.active.?.orbs.items.len);
    const reward_orb = state.active.?.orbs.items[state.active.?.orbs.items.len - 1];
    try std.testing.expectEqual(@as(u32, 1401), reward_orb.reward.role_id);
    try std.testing.expectEqual(@as(u32, 1), reward_orb.reward.role_star);
    try std.testing.expectEqual(@as(u32, 0), state.active.?.economy_effects.herta_rewards);

    // One base pool entry moves between authored costs before either shelf or
    // reward sampling. Hidden stage rows remain metadata, not extra tickets.
    var staged_pool = shop.*;
    staged_pool.roles = std.ArrayList(Config.Shop.Role).init(a);
    defer staged_pool.roles.deinit();
    const RoleStages = @import("GridFightRoleStages.zig");
    for (shop.roles.items) |row| if (RoleStages.isJingYuanFamily(row.role_id)) {
        try staged_pool.roles.append(row);
    };
    const mixed_family = [_]State.Role{
        .{ .uid = 3000, .role_id = 1204, .star = 1, .pos_index = 1 },
        .{ .uid = 3001, .role_id = 12041, .star = 2, .pos_index = 14 },
        .{ .uid = 3002, .role_id = 12042, .star = 2, .pos_index = 15 },
    };
    const ordinary_stock = Stock.fromRoles(&mixed_family);
    try std.testing.expectEqual(@as(u32, 8), ordinary_stock.remaining(1204));
    try std.testing.expectEqual(@as(u32, 6), ordinary_stock.remaining(12041));
    try std.testing.expectEqual(@as(u32, 6), ordinary_stock.remaining(12042));
    try std.testing.expectEqual(@as(u32, 1204), try staged_pool.chooseRole(random.random(), 5, cfg.activity_module_id, &.{}));
    try std.testing.expectError(error.MissingGridFightShopCandidates, staged_pool.chooseRole(random.random(), 1, cfg.activity_module_id, &.{}));
    try std.testing.expectError(error.MissingGridFightShopCandidates, staged_pool.chooseRole(random.random(), 3, cfg.activity_module_id, &.{}));
    for ([_]u32{ 12041, 12042, 1204 }, [_]u32{ 1, 3, 5 }) |stage_id, cost| {
        var stage_entries: usize = 0;
        for (staged_pool.roles.items) |row| {
            const resolved = staged_pool.resolveStageRole(row, stage_id) orelse continue;
            if (!staged_pool.eligible(resolved, cfg.activity_module_id, &.{})) continue;
            stage_entries += 1;
            try std.testing.expectEqual(stage_id, resolved.role_id);
            try std.testing.expectEqual(cost, resolved.rarity);
        }
        try std.testing.expectEqual(@as(usize, 1), stage_entries);
        var stage_options = Config.Shop.RollOptions{
            .module_id = cfg.activity_module_id,
            .jingyuan_role_id = stage_id,
            .forced_rarity = cost,
            .forced_star = 2,
        };
        const stage_weights = try staged_pool.configuredWeights(9, stage_options);
        for (stage_weights, 1..) |weight, rarity| try std.testing.expectEqual(@as(u32, if (rarity == cost) 100 else 0), weight);
        try staged_pool.rollConfigured(random.random(), 9, stage_options, &offers);
        for (offers) |offer| {
            try std.testing.expectEqual(stage_id, offer.role_id);
            try std.testing.expectEqual(@as(u32, 2), offer.star);
            try std.testing.expectEqual(try staged_pool.buyPrice(stage_id, 2), offer.price);
        }
        for ([_]u32{ 1, 3, 5 }) |reward_cost| {
            if (reward_cost == cost) {
                try std.testing.expectEqual(stage_id, try staged_pool.chooseRoleWithStage(random.random(), reward_cost, cfg.activity_module_id, &.{}, stage_id));
            } else try std.testing.expectError(error.MissingGridFightShopCandidates, staged_pool.chooseRoleWithStage(random.random(), reward_cost, cfg.activity_module_id, &.{}, stage_id));
        }
        var family_stock = ordinary_stock;
        family_stock.jingyuan_role_id = stage_id;
        for ([_]u32{ 1204, 12041, 12042 }) |family_id| try std.testing.expectEqual(@as(u32, 2), family_stock.remaining(family_id));
        stage_options.stock = family_stock;
        try std.testing.expectError(error.MissingGridFightShopCandidates, staged_pool.rollConfigured(random.random(), 9, stage_options, &offers));
    }
}

test "GridFight shop remaining Bronya goods follow faction switch including locked cells" {
    const a = std.testing.allocator;
    var cfg = try Config.load(a, "../resources/GridFightSeasonModule.json", "../resources/GridFightDivisionInfo.json");
    defer cfg.deinit();
    cfg.bootstrap.?.test_mode.enabled = false;
    cfg.bootstrap.?.orb.all_colors = false;
    var state = State{};
    defer state.deinit();
    try state.start(a, cfg, .{ .season_id = cfg.season_id, .division_id = cfg.division_id });
    const current = &state.active.?;
    current.roles[0] = .{ .uid = 1, .role_id = 11011, .star = 1, .pos_index = 1 };
    current.role_count = 1;
    current.shop_locked = true;
    current.shop_sold = 4;
    for (0..3) |slot| current.shop_offers[slot] = .{ .role_id = 11011, .star = 1, .price = 5 };
    var notify = @import("protocol").client.grid_fight.SyncUpdateResultScNotify.init(a);
    defer notify.deinit();
    try std.testing.expect(try @import("GridFightRoleSwitch.zig").synchronize(&state, a, cfg, &notify));
    try std.testing.expectEqual(@as(u32, 11012), current.shop_offers[0].role_id);
    try std.testing.expectEqual(@as(u32, 11012), current.shop_offers[1].role_id);
    try std.testing.expectEqual(@as(u32, 11011), current.shop_offers[2].role_id);
    var saw_shop = false;
    var saw_options = false;
    for (notify.sources.items) |source| for (source.updates.items) |update| {
        if (update.get_payload(.role_options) != null) saw_options = true;
        if (update.get_payload(.shop)) |shop| {
            try std.testing.expect(saw_options);
            try std.testing.expect(shop.is_locked);
            try std.testing.expectEqual(@as(u32, 11012), shop.goods.items[0].get_payload(.role).?.role_id);
            try std.testing.expect(!shop.goods.items[0].sold);
            try std.testing.expect(shop.goods.items[2].sold);
            saw_shop = true;
        }
    };
    try std.testing.expect(saw_shop);
}
