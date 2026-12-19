const std = @import("std");
const TestWire = @import("protocol").client.grid_fight;
const Config = @import("GridFightConfig.zig");
const State = @import("GridFightState.zig");
const Economy = @import("GridFightEconomyEffects.zig");

fn refresh(a: std.mem.Allocator, state: *State, cfg: Config) !TestWire.SyncUpdateResultScNotify {
    var notify = TestWire.SyncUpdateResultScNotify.init(a);
    errdefer notify.deinit();
    const was_paid = state.shopRefreshWasPaid();
    try state.refreshShop(cfg);
    try state.applyShopRefreshEffects(a, cfg, was_paid, &notify);
    return notify;
}

fn expectThreeCostShop(cfg: Config, state: *const State) !void {
    for (state.active.?.shop_offers) |offer| {
        const rarity = for (cfg.shop.?.roles.items) |role| {
            if (role.role_id == offer.role_id) break role.rarity;
        } else return error.MissingGridFightTestShopRole;
        try std.testing.expectEqual(@as(u32, 3), rarity);
    }
}

test "GridFight effects batch economy refresh thresholds cycle and experience conversion" {
    const a = std.testing.allocator;
    var cfg = try Config.load(a, "../resources/GridFightSeasonModule.json", "../resources/GridFightDivisionInfo.json");
    defer cfg.deinit();
    cfg.bootstrap.?.test_mode.enabled = false;
    cfg.bootstrap.?.orb.all_colors = false;
    var state = State{};
    defer state.deinit();
    try state.start(a, cfg, .{ .season_id = cfg.season_id, .division_id = cfg.division_id });
    state.active.?.selected_portal_id = 120;
    state.active.?.gold = 200;
    state.active.?.shop_free_refreshes = 1;
    state.active.?.economy_effects.portal120_paid_refreshes = 29;
    const base_cost = Economy.refreshCost(state.active.?);
    const before_threshold = state.active.?.gold;
    var free = try refresh(a, &state, cfg);
    defer free.deinit();
    try std.testing.expectEqual(@as(u32, 29), state.active.?.economy_effects.portal120_paid_refreshes);
    try std.testing.expectEqual(before_threshold, state.active.?.gold);
    try std.testing.expect(!state.active.?.economy_effects.portal120_rewarded);

    var previous = try state.snapshotActive();
    defer State.discardActive(&previous);
    var threshold = try refresh(a, &state, cfg);
    defer threshold.deinit();
    try std.testing.expectEqual(before_threshold - base_cost + 20, state.active.?.gold);
    try std.testing.expect(state.active.?.economy_effects.portal120_rewarded);
    var shop = try state.makeShopState(a);
    defer shop.deinit();
    try std.testing.expectEqual(@as(u32, 1), shop.refresh_cost);
    const after_threshold = state.active.?.gold;
    var discounted = try refresh(a, &state, cfg);
    defer discounted.deinit();
    try std.testing.expectEqual(after_threshold - 1, state.active.?.gold);
    state.restoreActive(&previous);
    try std.testing.expectEqual(before_threshold, state.active.?.gold);
    try std.testing.expectEqual(base_cost, Economy.refreshCost(state.active.?));
    try std.testing.expect(!state.active.?.economy_effects.portal120_rewarded);
    var replay = try refresh(a, &state, cfg);
    defer replay.deinit();
    try std.testing.expectEqual(before_threshold - base_cost + 20, state.active.?.gold);

    // Acquisition uses the real rule; all five granted refreshes then exercise
    // the first and fifth forced shelves through the same manual refresh hook.
    state.active.?.selected_portal_id = 109;
    state.active.?.selected_augment_id = 102201;
    try state.active.?.augments.append(102201);
    var acquire = TestWire.SyncUpdateResultScNotify.init(a);
    defer acquire.deinit();
    _ = try state.applyEffects(a, cfg, .acquire, .augment, &acquire);
    try std.testing.expectEqual(@as(u32, 5), state.active.?.shop_free_refreshes);
    for (0..5) |index| {
        var rolled = try refresh(a, &state, cfg);
        defer rolled.deinit();
        if (index == 0 or index == 4) try expectThreeCostShop(cfg, &state);
    }

    // A paid refresh grants301601 EXP through applyGrant;103601 converts that
    // reward to gold, whereas buying EXP still advances normal progression.
    try state.active.?.augments.appendSlice(&.{ 103601, 301601 });
    state.active.?.level = 3;
    state.active.?.exp = 0;
    const before_conversion = state.active.?.gold;
    const refresh_cost = Economy.refreshCost(state.active.?);
    var converted = try refresh(a, &state, cfg);
    defer converted.deinit();
    try std.testing.expectEqual(before_conversion - refresh_cost + 2, state.active.?.gold);
    try std.testing.expectEqual(@as(u32, 0), state.active.?.exp);
    try std.testing.expectEqual(@as(u32, 3), state.active.?.level);
    const before_buy = state.active.?.gold;
    const buy_cost = try state.buyExpCost();
    try state.buyExp(cfg);
    try std.testing.expectEqual(before_buy - buy_cost, state.active.?.gold);
    try std.testing.expect(state.active.?.level > 3 or state.active.?.exp > 0);
}

fn owned(a: std.mem.Allocator, state: *State, cfg: Config, ids: []const u32, notify: *TestWire.SyncUpdateResultScNotify) !void {
    for (ids) |id| {
        try state.active.?.augments.append(id);
        @import("GridFightNodeEffects.zig").onAcquire(&state.active.?, .augment, id);
        _ = try state.applyAcquisitionEffects(a, cfg, .augment, id, notify);
    }
}
fn roleOfCost(cfg: Config, cost: u32) !u32 {
    for (cfg.shop.?.roles.items) |role| if (role.rarity == cost and cfg.shop.?.eligible(role, cfg.activity_module_id, &.{})) return role.role_id;
    return error.MissingEconomicTestRole;
}
fn buy(a: std.mem.Allocator, state: *State, cfg: Config, indices: []const u32, notify: *TestWire.SyncUpdateResultScNotify) !State.Purchase {
    var request = std.ArrayList(u32).init(a);
    defer request.deinit();
    try request.appendSlice(indices);
    const purchase = try state.buyGoods(request.items, .player);
    try Economy.onPurchase(state, a, cfg, purchase.offers[0..purchase.count], notify);
    _ = try state.applyEffects(a, cfg, .level_reached, null, notify);
    return purchase;
}

test "GridFight economic triggers preserve purchase batches level payouts chapters and refresh forcing" {
    const a = std.testing.allocator;
    var cfg = try Config.load(a, "../resources/GridFightSeasonModule.json", "../resources/GridFightDivisionInfo.json");
    defer cfg.deinit();
    cfg.bootstrap.?.test_mode.enabled = false;
    cfg.bootstrap.?.orb.all_colors = false;
    var state = State{};
    defer state.deinit();
    var notify = TestWire.SyncUpdateResultScNotify.init(a);
    defer notify.deinit();
    try state.start(a, cfg, .{ .season_id = cfg.season_id, .division_id = cfg.division_id });
    state.active.?.gold = 1000;
    try owned(a, &state, cfg, &.{ 103601, 200201, 101201, 101202, 202201 }, &notify);
    const four = try roleOfCost(cfg, 4);
    const five = try roleOfCost(cfg, 5);
    state.active.?.shop_offers[0] = .{ .role_id = four, .price = 4 };
    state.active.?.shop_offers[1] = .{ .role_id = four, .price = 4 };
    const before = state.active.?.gold;
    var invalid = std.ArrayList(u32).init(a);
    defer invalid.deinit();
    try invalid.appendSlice(&.{ 0, 0 });
    try std.testing.expectError(error.GridFightGoodsSold, state.buyGoods(invalid.items, .player));
    try std.testing.expectEqual(before, state.active.?.gold);
    try std.testing.expect(!state.active.?.economy_effects.promoted_four_cost);
    const promoted = try buy(a, &state, cfg, &.{0}, &notify);
    try std.testing.expectEqual(@as(u32, 2), promoted.grants[0].role.star);
    try std.testing.expectEqual(before - 4 + 7, state.active.?.gold); // Prime EXP converts.
    _ = try buy(a, &state, cfg, &.{1}, &notify);
    try std.testing.expectEqual(before - 8 + 7, state.active.?.gold);
    for (2..5) |index| state.active.?.shop_offers[index] = .{ .role_id = five, .price = 5 };
    const before_five = state.active.?.gold;
    _ = try buy(a, &state, cfg, &.{ 2, 3, 4 }, &notify);
    try std.testing.expectEqual(before_five - 15 + 11 + 6, state.active.?.gold);
    var formations = Formation{};
    defer formations.deinit();
    const saved = try Save.encode(a, &state, &formations, cfg);
    defer a.free(saved);
    try Save.decode(a, saved, &state, &formations, cfg);
    state.active.?.shop_sold = 0;
    state.active.?.shop_offers[0] = .{ .role_id = five, .price = 5 };
    const after_restore = state.active.?.gold;
    _ = try buy(a, &state, cfg, &.{0}, &notify);
    try std.testing.expectEqual(after_restore - 5, state.active.?.gold);
    try std.testing.expectEqualDeep([_]u32{ 4, 4 }, state.active.?.economy_effects.five_cost_purchases);

    // Both fixed-income tiers can coexist, and level rewards pay exactly once
    // after crossing9, including a jump caused by bought EXP.
    try state.start(a, cfg, .{ .season_id = cfg.season_id, .division_id = cfg.division_id });
    state.active.?.level = 8;
    state.active.?.exp = 0;
    state.active.?.gold = 100;
    try owned(a, &state, cfg, &.{ 101701, 130401, 201801, 201802 }, &notify);
    const initial_refreshes = state.active.?.shop_free_refreshes;
    _ = try state.applyNodeStartEffects(a, cfg, &notify);
    try std.testing.expectEqual(initial_refreshes, state.active.?.shop_free_refreshes);
    state.active.?.exp = cfg.progression.?.level(8).?.exp_to_next - 1;
    const balance = state.active.?.gold;
    const cost = try state.buyExpCost();
    try state.buyExp(cfg);
    _ = try state.applyEffects(a, cfg, .level_reached, null, &notify);
    try std.testing.expectEqual(balance - cost + 40, state.active.?.gold);
    var diamonds: usize = 0;
    for (state.active.?.equipment.items) |item| if (item.info.item_id == 350701) {
        diamonds += 1;
    };
    try std.testing.expectEqual(@as(usize, 1), diamonds);
    _ = try state.applyEffects(a, cfg, .level_reached, null, &notify);
    try std.testing.expectEqual(balance - cost + 40, state.active.?.gold);
    state.active.?.initial.test_continuous_chapters = true;
    state.active.?.preparation_ready = true;
    try std.testing.expect(try state.advanceTestChapter(cfg));
    _ = try state.applyNodeStartEffects(a, cfg, &notify);
    try std.testing.expectEqual(initial_refreshes + 5, state.active.?.shop_free_refreshes);
    _ = try state.applyNodeStartEffects(a, cfg, &notify);
    try std.testing.expectEqual(initial_refreshes + 5, state.active.?.shop_free_refreshes);

    try state.start(a, cfg, .{ .season_id = cfg.season_id, .division_id = cfg.division_id });
    state.active.?.level = 8;
    state.active.?.gold = 100;
    state.active.?.shop_free_refreshes = 100;
    try owned(a, &state, cfg, &.{ 201201, 303101, 102901 }, &notify);
    _ = try state.addRole(four, 1);
    const three = try roleOfCost(cfg, 3);
    // One identity per tested cost makes duplicate detection deterministic.
    for (cfg.shop.?.roles.items) |*role| {
        role.ordinary_pool = role.role_id == four or role.role_id == three;
        role.expert = false;
    }
    state.active.?.economy_effects.procurement_refreshes = .{ 6, 4 };
    const balance_before_roll = state.active.?.gold;
    var forced = try refresh(a, &state, cfg);
    defer forced.deinit();
    for (state.active.?.shop_offers) |offer| try std.testing.expectEqual(four, offer.role_id);
    try std.testing.expectEqual(balance_before_roll + 1, state.active.?.gold);
    try state.active.?.augments.append(102201);
    var intervention = try refresh(a, &state, cfg);
    defer intervention.deinit();
    try expectThreeCostShop(cfg, &state);
    try std.testing.expectEqual(balance_before_roll + 2, state.active.?.gold);
    const manual_count = state.active.?.economy_effects.procurement_refreshes;
    const free_count = state.active.?.shop_free_refreshes;
    try std.testing.expect(try state.advanceNode(a, cfg));
    try std.testing.expectEqualDeep(manual_count, state.active.?.economy_effects.procurement_refreshes);
    try std.testing.expectEqual(free_count, state.active.?.shop_free_refreshes);
    try std.testing.expectEqual(balance_before_roll + 2, state.active.?.gold);
}

test "GridFight insurance counts gross HP loss across healing HP spending and restore" {
    const a = std.testing.allocator;
    var cfg = try Config.load(a, "../resources/GridFightSeasonModule.json", "../resources/GridFightDivisionInfo.json");
    defer cfg.deinit();
    cfg.bootstrap.?.test_mode.enabled = false;
    cfg.bootstrap.?.orb.all_colors = false;
    var state = State{};
    defer state.deinit();
    try state.start(a, cfg, .{ .season_id = cfg.season_id, .division_id = cfg.division_id });
    state.active.?.gold = 100;
    state.active.?.hp = 100;
    state.active.?.initial.player.max_hp = 100;
    state.active.?.level = 5;
    state.active.?.exp = 0;
    var notify = TestWire.SyncUpdateResultScNotify.init(a);
    defer notify.deinit();
    const items = state.active.?.equipment.items.len;
    try owned(a, &state, cfg, &.{ 130501, 301801, 130701 }, &notify);
    _ = try state.applyEffects(a, cfg, .level_reached, null, &notify);
    try std.testing.expectEqual(@as(u32, 80), state.active.?.hp);
    try std.testing.expectEqual(@as(u32, 105), state.active.?.gold);
    try std.testing.expectEqual(items + 1, state.active.?.equipment.items.len);
    try owned(a, &state, cfg, &.{303001}, &notify);
    _ = try state.applyEffects(a, cfg, .battle_end, null, &notify);
    try std.testing.expectEqual(@as(u32, 90), state.active.?.hp);
    try std.testing.expectEqual(@as(u32, 20), state.active.?.economy_effects.insurance_hp_lost);
    for (0..3) |_| try state.buyExp(cfg);
    _ = try state.applyEffects(a, cfg, .level_reached, null, &notify);
    try std.testing.expectEqual(@as(u32, 38), state.active.?.economy_effects.insurance_hp_lost);
    try std.testing.expectEqual(@as(u32, 1), state.active.?.economy_effects.insurance_rewards_paid);
    var formations = @import("GridFightFormation.zig"){};
    defer formations.deinit();
    const bytes = try Save.encode(a, &state, &formations, cfg);
    defer a.free(bytes);
    try Save.decode(a, bytes, &state, &formations, cfg);
    try state.buyExp(cfg);
    const balance = state.active.?.gold;
    _ = try state.applyEffects(a, cfg, .level_reached, null, &notify);
    try std.testing.expectEqual(balance + 5, state.active.?.gold);
    try std.testing.expectEqual(items + 2, state.active.?.equipment.items.len);
    try std.testing.expectEqual(@as(u32, 44), state.active.?.economy_effects.insurance_hp_lost);
    try std.testing.expectEqual(@as(u32, 2), state.active.?.economy_effects.insurance_rewards_paid);
    const sources = notify.sources.items.len;
    _ = try state.applyEffects(a, cfg, .level_reached, null, &notify);
    try std.testing.expectEqual(sources, notify.sources.items.len);
}

test "GridFight effects batch concept Portal rewards forced costs and locked node shelves" {
    const a = std.testing.allocator;
    var cfg = try Config.load(a, "../resources/GridFightSeasonModule.json", "../resources/GridFightDivisionInfo.json");
    defer cfg.deinit();
    cfg.bootstrap.?.test_mode.enabled = false;
    cfg.bootstrap.?.orb.all_colors = false;
    var state = State{};
    defer state.deinit();
    // These16 bundles have different nested reward roots. Exercise actual
    // acquisition so an unsupported bonus leaf is found before client testing.
    for (1001..1017) |id| {
        const portal_id: u32 = @intCast(id);
        try state.start(a, cfg, .{ .season_id = cfg.season_id, .division_id = cfg.division_id });
        state.active.?.portal_choices[0] = portal_id;
        _ = try state.selectPortal(.{ .action_id = 1, .payload = .{ .select_portal = .{ .portal_id = portal_id } } });
        var opening = TestWire.UpdateSource.init(a);
        defer opening.deinit();
        try state.applyInitialSupply(a, cfg, &opening);
        var rewards = TestWire.SyncUpdateResultScNotify.init(a);
        defer rewards.deinit();
        const applied = state.applyEffects(a, cfg, .acquire, .portal, &rewards) catch |err| {
            std.debug.print("concept Portal{d}: {s}\n", .{ portal_id, @errorName(err) });
            return err;
        };
        try std.testing.expectEqual(@as(usize, 1), applied);
        const balance = state.active.?.gold;
        const free_refreshes = state.active.?.shop_free_refreshes;
        try std.testing.expect(try state.preparePortalShop(cfg));
        try std.testing.expectEqual(balance, state.active.?.gold);
        try std.testing.expectEqual(free_refreshes, state.active.?.shop_free_refreshes);
        try std.testing.expect(state.active.?.role_count > 0);
        const bias = cfg.shop.?.portalBias(portal_id).?;
        if (portal_id == 1015) {
            // ShowBonus40016 grants two ordinary actors and no Basic gear;
            // EffectParam40015 describes a different reward bundle.
            try std.testing.expectEqual(@as(u32, 2003), bias.trait_id);
            try std.testing.expectEqual(@as(u32, 30), bias.weight_bonus);
            for (state.active.?.roles[0..state.active.?.role_count]) |role| {
                if (role.role_id == 1013 or role.role_id == 1403) break;
            } else return error.MissingConceptPortalAuthoredRole;
        }

        // The concept trait weight composes with all3-cost forced rolls.
        try state.active.?.augments.append(102201);
        var refreshed = TestWire.SyncUpdateResultScNotify.init(a);
        defer refreshed.deinit();
        const was_paid = state.shopRefreshWasPaid();
        try state.refreshShop(cfg);
        try state.applyShopRefreshEffects(a, cfg, was_paid, &refreshed);
        for (state.active.?.shop_offers) |offer| {
            for (cfg.shop.?.roles.items) |role| {
                if (role.role_id != offer.role_id) continue;
                try std.testing.expectEqual(@as(u32, 3), role.rarity);
                try std.testing.expect(cfg.shop.?.eligible(role, cfg.activity_module_id, state.active.?.unlocked_experts.items));
                try std.testing.expectEqual(try cfg.shop.?.buyPrice(role.role_id, 1), offer.price);
                break;
            } else return error.MissingConceptPortalShopRole;
        }
        const previous_shelf = state.active.?.shop_offers;
        const manual_rolls = state.active.?.economy_effects.augment102201_refreshes;
        const free_after_manual = state.active.?.shop_free_refreshes;
        state.active.?.shop_locked = true;
        state.active.?.shop_sold = 1;
        try std.testing.expect(try state.advanceNode(a, cfg));
        // Automatic replacement keeps unsold locked slots and does not charge
        // refreshes or consume a manual forced-cost cycle.
        for (state.active.?.shop_offers[1..], previous_shelf[1..]) |now, old| try std.testing.expectEqualDeep(old, now);
        try std.testing.expectEqual(manual_rolls, state.active.?.economy_effects.augment102201_refreshes);
        try std.testing.expectEqual(free_after_manual, state.active.?.shop_free_refreshes);
    }
}

test "GridFight Portal114 rotation persists across rolls save and levels and rerolls on node entry" {
    const a = std.testing.allocator;
    var cfg = try Config.load(a, "../resources/GridFightSeasonModule.json", "../resources/GridFightDivisionInfo.json");
    defer cfg.deinit();
    cfg.bootstrap.?.test_mode.enabled = false;
    cfg.bootstrap.?.orb.all_colors = false;
    var state = State{};
    defer state.deinit();
    try state.start(a, cfg, .{ .season_id = cfg.season_id, .division_id = cfg.division_id });
    state.active.?.level = 8;
    state.active.?.exp = 0;
    state.active.?.gold = 200;
    state.active.?.shop_free_refreshes = 2;
    state.active.?.portal_choices[0] = 114;
    _ = try state.selectPortal(.{ .action_id = 1, .payload = .{ .select_portal = .{ .portal_id = 114 } } });
    try std.testing.expect(try state.preparePortalShop(cfg));
    const boosted = state.active.?.economy_effects.rotating_rarity;
    try std.testing.expect(boosted >= 1 and boosted <= 5);
    const base = try cfg.shop.?.weights(8);
    const phase_weights = state.active.?.shop_weights;
    try std.testing.expectEqual(@min(@as(u32, 100), base[boosted - 1] * 2), phase_weights[boosted - 1]);
    var total: u32 = 0;
    for (phase_weights) |weight| total += weight;
    try std.testing.expectEqual(@as(u32, 100), total);
    try std.testing.expectEqual(@as(u32, 200), state.active.?.gold);
    try std.testing.expectEqual(@as(u32, 2), state.active.?.shop_free_refreshes);
    try std.testing.expect(!try state.preparePortalShop(cfg));

    // A forced shelf must still roll only3-cost roles. It does not erase the
    // ordinary phase probabilities or reselect the boost for later refreshes.
    try state.active.?.augments.append(102201);
    const refresh_cost = state.active.?.shop_refresh_cost;
    for (0..3) |index| {
        var notify = TestWire.SyncUpdateResultScNotify.init(a);
        defer notify.deinit();
        const was_paid = state.shopRefreshWasPaid();
        try state.refreshShop(cfg);
        try state.applyShopRefreshEffects(a, cfg, was_paid, &notify);
        try std.testing.expectEqual(boosted, state.active.?.economy_effects.rotating_rarity);
        try std.testing.expectEqualDeep(phase_weights, state.active.?.shop_weights);
        if (index == 0) for (state.active.?.shop_offers) |offer| {
            for (cfg.shop.?.roles.items) |role| {
                if (role.role_id == offer.role_id) {
                    try std.testing.expectEqual(@as(u32, 3), role.rarity);
                    break;
                }
            } else return error.MissingRotationShopRole;
        };
    }
    try std.testing.expectEqual(@as(u32, 200) - refresh_cost, state.active.?.gold);
    var shop = try state.makeShopState(a);
    defer shop.deinit();
    for (shop.weights.?.entries.items, phase_weights) |entry, weight| try std.testing.expectEqual(weight, entry.weight);

    var formations = Formation{};
    defer formations.deinit();
    const saved = try Save.encode(a, &state, &formations, cfg);
    defer a.free(saved);
    var restored = State{};
    defer restored.deinit();
    var restored_formations = Formation{};
    defer restored_formations.deinit();
    try Save.decode(a, saved, &restored, &restored_formations, cfg);
    try std.testing.expectEqual(boosted, restored.active.?.economy_effects.rotating_rarity);
    try std.testing.expectEqualDeep(state.active.?.shop_offers, restored.active.?.shop_offers);
    try std.testing.expect(!try restored.preparePortalShop(cfg));
    try restored.refreshShop(cfg);
    try std.testing.expectEqualDeep(phase_weights, restored.active.?.shop_weights);

    // Level changes recalculate the same selected cost, rather than retaining
    // a vector from the previous level or selecting a fresh phase early.
    try restored.grantExperience(cfg, cfg.progression.?.level(8).?.exp_to_next);
    try std.testing.expectEqual(@as(u32, 9), restored.active.?.level);
    try std.testing.expectEqual(boosted, restored.active.?.economy_effects.rotating_rarity);
    const upgraded_base = try cfg.shop.?.weights(9);
    try std.testing.expectEqual(@min(@as(u32, 100), upgraded_base[boosted - 1] * 2), restored.active.?.shop_weights[boosted - 1]);

    // A deterministic next-node fixture leaves only one different eligible
    // cost. This detects a missing phase transition without a flaky assertion
    // that two independent random choices must differ in normal play.
    const next_cost: u32 = if (boosted == 1) 2 else 1;
    for (cfg.shop.?.levels.items) |*row| if (row.level == 9) {
        row.weights = [_]u32{0} ** 5;
        row.weights[next_cost - 1] = 100;
    };
    const previous_shelf = restored.active.?.shop_offers;
    const manual_count = restored.active.?.economy_effects.augment102201_refreshes;
    const free_count = restored.active.?.shop_free_refreshes;
    restored.active.?.shop_locked = true;
    restored.active.?.shop_sold = 1;
    try std.testing.expect(try restored.advanceNode(a, cfg));
    try std.testing.expectEqual(next_cost, restored.active.?.economy_effects.rotating_rarity);
    try std.testing.expectEqual(@as(u32, 100), restored.active.?.shop_weights[next_cost - 1]);
    for (restored.active.?.shop_offers[1..], previous_shelf[1..]) |now, old| try std.testing.expectEqualDeep(old, now);
    try std.testing.expectEqual(manual_count, restored.active.?.economy_effects.augment102201_refreshes);
    try std.testing.expectEqual(free_count, restored.active.?.shop_free_refreshes);
}

const ChapterShop = @import("GridFightChapterShopEffects.zig");
const Shop = @import("GridFightShop.zig");
const Save = @import("GridFightSave.zig");
const Formation = @import("GridFightFormation.zig");

fn acquirePrank(state: *State, a: std.mem.Allocator, cfg: Config, notify: *TestWire.SyncUpdateResultScNotify) !void {
    const current = &state.active.?;
    current.augment_required = true;
    current.augment_choices = .{ 301401, 301401, 301401 };
    current.augment_choice_count = 1;
    current.selected_augment_id = null;
    try std.testing.expectEqual(@as(u32, 301401), try state.selectAugment(.{
        .action_id = current.action_base + 2,
        .payload = .{ .select_augment = .{ .augment_id = 301401 } },
    }));
    _ = try state.applyAcquisitionEffects(a, cfg, .augment, 301401, notify);
}

fn expectShelf(a: std.mem.Allocator, state: *const State, cfg: Config, allowed: []const u32, locked: bool) !void {
    const current = state.active.?;
    try std.testing.expectEqual(@as(u8, 0), current.shop_sold);
    try std.testing.expectEqual(locked, current.shop_locked);
    for (current.shop_offers, 0..) |offer, index| {
        try std.testing.expect(std.mem.indexOfScalar(u32, allowed, offer.role_id) != null);
        for (current.shop_offers[0..index]) |previous| try std.testing.expect(previous.role_id != offer.role_id);
        try std.testing.expectEqual(@as(u32, 1), offer.star);
        try std.testing.expectEqual(try cfg.shop.?.buyPrice(offer.role_id, 1), offer.price);
    }
    var shop = try state.makeShopState(a);
    defer shop.deinit();
    try std.testing.expect(shop.weights != null);
    try std.testing.expectEqual(@as(usize, 5), shop.goods.items.len);
    for (shop.goods.items) |goods| {
        try std.testing.expectEqual(@as(u32, 0), goods.cost); // Existing free-purchase credits.
        try std.testing.expect(!goods.sold);
    }
}

fn expectSource(source: TestWire.UpdateSource) !void {
    try std.testing.expectEqual(@as(u32, 10), source.source_kind);
    try std.testing.expectEqualSlices(u32, &.{301401}, source.source_args.items);
    var shops: usize = 0;
    var gold: usize = 0;
    for (source.updates.items) |update| {
        if (update.get_payload_ptr(.shop)) |shop| {
            shops += 1;
            try std.testing.expectEqual(@as(usize, 5), shop.goods.items.len);
            try std.testing.expect(shop.weights != null);
        }
        if (update.get_payload(.gold_total) != null) gold += 1;
    }
    try std.testing.expectEqual(@as(usize, 1), shops);
    try std.testing.expectEqual(@as(usize, 1), gold);
}

test "GridFight company selection opens five distinct filtered four-cost offers now and once per chapter with saved rollback anchors" {
    const a = std.testing.allocator;
    var config = try Config.load(a, "../resources/GridFightSeasonModule.json", "../resources/GridFightDivisionInfo.json");
    defer config.deinit();
    config.bootstrap.?.test_mode.enabled = false;
    config.bootstrap.?.orb.all_colors = false;
    var state = State{};
    defer state.deinit();
    try state.start(a, config, .{ .season_id = config.season_id, .division_id = config.division_id });

    // Keep real season rows and prices. Five allowed rows plus a shop-excluded
    // identity, a module-banned identity and a locked Expert make filtering
    // observable without depending on a lucky random draw.
    var ordinary: [7]Shop.Role = undefined;
    var ordinary_count: usize = 0;
    for (config.shop.?.roles.items) |row| {
        if (row.rarity != 4 or !row.ordinary_pool or !config.shop.?.eligible(row, config.activity_module_id, &.{})) continue;
        ordinary[ordinary_count] = row;
        ordinary_count += 1;
        if (ordinary_count == ordinary.len) break;
    }
    try std.testing.expectEqual(ordinary.len, ordinary_count);
    const expert = for (config.shop.?.roles.items) |row| {
        if (row.rarity == 4 and row.expert) break row;
    } else return error.MissingChapterShopExpert;
    const cheap = for (config.shop.?.roles.items) |row| {
        if (row.rarity == 1 and config.shop.?.eligible(row, config.activity_module_id, &.{})) break row;
    } else return error.MissingChapterShopCheapRole;
    var pool = config.shop.?;
    pool.roles = std.ArrayList(Shop.Role).init(a);
    defer pool.roles.deinit();
    pool.bans = try pool.bans.clone();
    defer pool.bans.deinit();
    try pool.roles.appendSlice(&ordinary);
    try pool.roles.appendSlice(&.{ expert, cheap });
    try pool.bans.append(.{ .RoleId = ordinary[6].role_id, .ModuleId = config.activity_module_id });
    var cfg = config;
    cfg.shop = pool;
    var allowed: [5]u32 = undefined;
    for (&allowed, ordinary[0..5]) |*id, row| id.* = row.role_id;

    state.active.?.selected_portal_id = 109;
    state.active.?.level = 2;
    try std.testing.expectEqual(@as(u32, 0), (try cfg.shop.?.weights(2))[3]);
    state.active.?.gold = 20;
    state.active.?.shop_locked = true;
    state.active.?.shop_sold = 31;
    state.active.?.shop_free_refreshes = 4;
    state.active.?.economy_effects.free_role_purchases = 2;
    state.active.?.economy_effects.upgraded_role_ids[3] = ordinary[5].role_id;
    state.active.?.economy_effects.augment102201_refreshes = 7;
    const economy_before = state.active.?.economy_effects;
    var before_acquire = try state.snapshotActive();
    defer State.discardActive(&before_acquire);
    var notify = TestWire.SyncUpdateResultScNotify.init(a);
    defer notify.deinit();
    try acquirePrank(&state, a, cfg, &notify);
    try std.testing.expect(state.active.?.chapter_shop_effects.acquired);
    try std.testing.expectEqual(@as(u32, 1), state.active.?.chapter_shop_effects.last_paid_chapter);
    try std.testing.expectEqual(@as(u32, 23), state.active.?.gold);
    try std.testing.expectEqual(@as(usize, 1), notify.sources.items.len);
    try expectSource(notify.sources.items[0]);
    try expectShelf(a, &state, cfg, &allowed, true);
    try std.testing.expectEqualDeep(economy_before, state.active.?.economy_effects);
    try std.testing.expectEqual(@as(u32, 4), state.active.?.shop_free_refreshes);

    // The caller's normal deep snapshot rolls back the paid marker and shelf
    // together. Retrying the actual selection can then award them exactly once.
    state.restoreActive(&before_acquire);
    try std.testing.expect(!state.active.?.chapter_shop_effects.acquired);
    try std.testing.expectEqual(@as(u32, 20), state.active.?.gold);
    try std.testing.expectEqual(@as(u8, 31), state.active.?.shop_sold);
    try acquirePrank(&state, a, cfg, &notify);
    const sources_after_acquire = notify.sources.items.len;
    const acquired_offers = state.active.?.shop_offers;
    _ = try state.applyAcquisitionEffects(a, cfg, .augment, 301401, &notify);
    _ = try state.applyNodeStartEffects(a, cfg, &notify);
    state.active.?.initial.node.section_id += 1;
    state.active.?.action_base += 4;
    _ = try state.applyNodeStartEffects(a, cfg, &notify);
    try std.testing.expectEqual(sources_after_acquire, notify.sources.items.len);
    try std.testing.expectEqual(@as(u32, 23), state.active.?.gold);
    try std.testing.expectEqualDeep(acquired_offers, state.active.?.shop_offers);

    var formations = Formation{};
    defer formations.deinit();
    const saved = try Save.encode(a, &state, &formations, cfg);
    defer a.free(saved);
    try Save.decode(a, saved, &state, &formations, cfg);
    try std.testing.expect(state.active.?.chapter_shop_effects.acquired);
    try std.testing.expectEqual(@as(u32, 1), state.active.?.chapter_shop_effects.last_paid_chapter);
    _ = try state.applyNodeStartEffects(a, cfg, &notify);
    try std.testing.expectEqual(sources_after_acquire, notify.sources.items.len);

    // Shortcuts reuse actual node initialization before the chapter reward.
    state.active.?.initial.test_continuous_chapters = true;
    state.active.?.preparation_ready = true;
    try std.testing.expect(try state.advanceTestChapter(cfg));
    state.active.?.shop_locked = true;
    state.active.?.shop_sold = 31;
    try std.testing.expectEqual(@as(usize, 1), try state.applyNodeStartEffects(a, cfg, &notify));
    try std.testing.expectEqual(@as(u32, 26), state.active.?.gold);
    try std.testing.expectEqual(@as(u32, 2), state.active.?.chapter_shop_effects.last_paid_chapter);
    try expectShelf(a, &state, cfg, &allowed, true);
    try expectSource(notify.sources.items[notify.sources.items.len - 1]);
    try std.testing.expectEqual(@as(usize, 0), try ChapterShop.onNodeStart(&state, a, cfg, &notify));
    state.active.?.preparation_ready = true;
    try std.testing.expect(try state.advanceTestChapter(cfg));
    try std.testing.expectEqual(@as(usize, 1), try state.applyNodeStartEffects(a, cfg, &notify));
    try std.testing.expectEqual(@as(u32, 29), state.active.?.gold);
    try std.testing.expectEqual(@as(u32, 3), state.active.?.chapter_shop_effects.last_paid_chapter);
    try expectShelf(a, &state, cfg, &allowed, false);
    try std.testing.expectEqual(@as(u32, 4), state.active.?.shop_free_refreshes);
    try std.testing.expectEqualDeep(economy_before, state.active.?.economy_effects);
}

const Prank = @import("GridFightPrankEffects.zig");

const FixedRandom = struct {
    byte: u8,
    fn fill(self: *@This(), buf: []u8) void {
        @memset(buf, self.byte);
    }
    fn random(self: *@This()) std.Random {
        return std.Random.init(self, fill);
    }
};

fn prankAcquire(state: *State, a: std.mem.Allocator, cfg: Config, id: u32, notify: *TestWire.SyncUpdateResultScNotify) !void {
    const current = &state.active.?;
    current.augment_required = true;
    current.augment_choices = .{ id, id, id };
    current.augment_choice_count = 1;
    current.selected_augment_id = null;
    _ = try state.selectAugment(.{ .action_id = current.action_base + 2, .payload = .{ .select_augment = .{ .augment_id = id } } });
    _ = try state.applyAcquisitionEffects(a, cfg, .augment, id, notify);
}

fn roundBegin(state: *State, a: std.mem.Allocator, cfg: Config, notify: *TestWire.SyncUpdateResultScNotify) !usize {
    const current = &state.active.?;
    if (current.augment_required and current.selected_augment_id == null) current.selected_augment_id = current.augment_choices[0];
    const request = TestWire.HandlePendingActionCsReq{ .action_id = current.action_base + 3, .payload = .{ .round_begin = .{} } };
    if (state.repeatedAction(request)) return 0;
    try state.handleStage(request);
    return state.applyNodeStartEffects(a, cfg, notify);
}

fn hasRole(state: *const State, uid: u32) bool {
    for (state.active.?.roles[0..state.active.?.role_count]) |role| if (role.uid == uid) return true;
    return false;
}

test "GridFight prank shop filters preserve offers and node departures precede bench snapshots with saved replay" {
    const a = std.testing.allocator;
    var cfg = try Config.load(a, "../resources/GridFightSeasonModule.json", "../resources/GridFightDivisionInfo.json");
    defer cfg.deinit();
    const shop = &cfg.shop.?;
    var hit = FixedRandom{ .byte = 0x11 }; // float is below0.2, bounded integer rolls terminate.
    var miss = FixedRandom{ .byte = 0xff };
    var options = Shop.RollOptions{ .module_id = cfg.activity_module_id, .prank_enabled = true };
    const source_two = for (shop.roles.items) |role| {
        if (role.rarity == 2 and role.role_id != 1306 and shop.eligible(role, cfg.activity_module_id, &.{})) break role.role_id;
    } else return error.MissingTwoCostFixture;
    const source_four = for (shop.roles.items) |role| {
        if (role.rarity == 4 and role.role_id != 1501 and shop.eligible(role, cfg.activity_module_id, &.{})) break role.role_id;
    } else return error.MissingFourCostFixture;
    const source_three = for (shop.roles.items) |role| {
        if (role.rarity == 3 and shop.eligible(role, cfg.activity_module_id, &.{})) break role.role_id;
    } else return error.MissingThreeCostFixture;
    const original = [_]Shop.Offer{
        .{ .role_id = source_two, .star = 2, .price = 999 },
        .{ .role_id = source_four, .star = 1, .price = 999 },
        .{ .role_id = source_three, .star = 1, .price = 17 },
    };
    var transformed = original;
    try Prank.transformOffers(shop, options, &transformed, hit.random());
    try std.testing.expectEqual(@as(u32, 1306), transformed[0].role_id);
    try std.testing.expectEqual(@as(u32, 2), transformed[0].star);
    try std.testing.expectEqual(try shop.buyPrice(1306, 2), transformed[0].price);
    try std.testing.expectEqual(@as(u32, 1501), transformed[1].role_id);
    try std.testing.expectEqual(try shop.buyPrice(1501, 1), transformed[1].price);
    try std.testing.expectEqualDeep(original[2], transformed[2]);
    transformed = original;
    try Prank.transformOffers(shop, options, &transformed, miss.random());
    try std.testing.expectEqualDeep(original, transformed);
    options.prank_enabled = false;
    try Prank.transformOffers(shop, options, &transformed, hit.random());
    try std.testing.expectEqualDeep(original, transformed);
    options.prank_enabled = true;

    // A transformed identity follows the same exclusion, season membership,
    // module ban and explicit Expert unlock requirements as the ordinary pool.
    options.excluded_roles[1] = 1306;
    transformed = original;
    try Prank.transformOffers(shop, options, &transformed, hit.random());
    try std.testing.expectEqualDeep(original[0], transformed[0]);
    try std.testing.expectEqual(@as(u32, 1501), transformed[1].role_id);
    options.excluded_roles[1] = 0;
    const target_index = for (shop.roles.items, 0..) |role, index| {
        if (role.role_id == 1306) break index;
    } else return error.MissingTargetFixture;
    {
        const target = shop.roles.items[target_index];
        defer shop.roles.items[target_index] = target;
        shop.roles.items[target_index].role_id = std.math.maxInt(u32);
        transformed = original;
        try Prank.transformOffers(shop, options, &transformed, hit.random());
        try std.testing.expectEqualDeep(original[0], transformed[0]);
        shop.roles.items[target_index] = target;
        shop.roles.items[target_index].ordinary_pool = false;
        shop.roles.items[target_index].expert = true;
        transformed = original;
        try Prank.transformOffers(shop, options, &transformed, hit.random());
        try std.testing.expectEqualDeep(original[0], transformed[0]);
        options.unlocked_experts = &.{1306};
        try Prank.transformOffers(shop, options, &transformed, hit.random());
        try std.testing.expectEqual(@as(u32, 1306), transformed[0].role_id);
        options.unlocked_experts = &.{};
    }
    {
        const previous_bans = shop.bans.items.len;
        defer shop.bans.shrinkRetainingCapacity(previous_bans);
        try shop.bans.append(.{ .RoleId = 1306, .ModuleId = cfg.activity_module_id });
        transformed = original;
        try Prank.transformOffers(shop, options, &transformed, hit.random());
        try std.testing.expectEqualDeep(original[0], transformed[0]);
    }

    // Exercise the real shared post-sampling entry. Forced3-cost remains3;
    // forced2/4-cost shelves transform without changing the forced rarity.
    var offers: [5]Shop.Offer = undefined;
    for ([_]u32{ 2, 4 }) |cost| {
        options.forced_rarity = cost;
        try shop.rollConfigured(hit.random(), 7, options, &offers);
        for (offers) |offer| {
            try std.testing.expectEqual(@as(u32, if (cost == 2) 1306 else 1501), offer.role_id);
            try std.testing.expectEqual(try shop.buyPrice(offer.role_id, offer.star), offer.price);
        }
    }
    options.forced_rarity = 3;
    try shop.rollConfigured(hit.random(), 7, options, &offers);
    for (offers) |offer| try std.testing.expect(offer.role_id != 1306 and offer.role_id != 1501);

    cfg.bootstrap.?.test_mode.enabled = false;
    cfg.bootstrap.?.orb.all_colors = false;
    var state = State{};
    defer state.deinit();
    try state.start(a, cfg, .{ .season_id = cfg.season_id, .division_id = cfg.division_id });
    state.active.?.selected_portal_id = 101;
    const leaving_two = try state.addRole(1306, 1);
    const leaving_four = try state.addRole(1501, 1);
    const deployed = try state.addRole(1306, 1);
    var move = TestWire.UpdatePosCsReq.init(a);
    defer move.deinit();
    try move.positions.append(.{ .uid = deployed.role.uid, .pos_index = 1 });
    try state.updatePositions(move);
    const kept_two = try state.addRole(1306, 2);
    const kept_four = try state.addRole(1501, 2);
    const ordinary_id = for (state.active.?.role_rules.entries.items) |role| {
        if (role.ordinary_pool and role.role_id != 1306 and role.role_id != 1501) break role.role_id;
    } else return error.MissingOrdinaryFixture;
    const ordinary = try state.addRole(ordinary_id, 1);
    const worn = try state.addEquipment(35030101, 1);
    _ = try state.dressEquipment(.{ .role_uid = leaving_two.role.uid, .equipment_uid = worn.uid });
    const equipment_count = state.active.?.equipment.items.len;
    var notify = TestWire.SyncUpdateResultScNotify.init(a);
    defer notify.deinit();
    try prankAcquire(&state, a, cfg, 260701, &notify);
    try prankAcquire(&state, a, cfg, 202601, &notify);
    try prankAcquire(&state, a, cfg, 301001, &notify);
    try state.active.?.augments.appendSlice(&.{ 103601, 230701 });
    try std.testing.expect(Economy.shopOptions(&state.active.?, cfg.activity_module_id, true).prank_enabled);
    state.active.?.gold = 54;
    const free_refreshes = state.active.?.shop_free_refreshes;
    try std.testing.expectEqual(@as(usize, 0), try roundBegin(&state, a, cfg, &notify));
    try std.testing.expect(hasRole(&state, leaving_two.role.uid));
    try std.testing.expect(hasRole(&state, leaving_four.role.uid));
    try std.testing.expectEqual(@as(u32, 54), state.active.?.gold);

    // Ordinary sell prices deliberately differ: departure must still leave2/4.
    const original_prices = shop.prices.items;
    const changed_prices = try a.dupe(Shop.Price, original_prices);
    defer a.free(changed_prices);
    shop.prices.items = changed_prices;
    defer shop.prices.items = original_prices;
    for (changed_prices) |*price| {
        if (price.rarity == 2) price.sell[0] = 19;
        if (price.rarity == 4) price.sell[0] = 37;
    }
    var formations = Formation{};
    defer formations.deinit();
    const saved = try Save.encode(a, &state, &formations, cfg);
    defer a.free(saved);
    try Save.decode(a, saved, &state, &formations, cfg);
    try std.testing.expect(state.active.?.prank_effects.acquired);
    const initial_sources = notify.sources.items.len;
    try std.testing.expectEqual(@as(usize, 0), try roundBegin(&state, a, cfg, &notify));
    try std.testing.expectEqual(initial_sources, notify.sources.items.len);
    try std.testing.expect(try state.advanceNode(a, cfg));
    const departure_start = notify.sources.items.len;
    _ = try roundBegin(&state, a, cfg, &notify);
    try std.testing.expect(!hasRole(&state, leaving_two.role.uid));
    try std.testing.expect(!hasRole(&state, leaving_four.role.uid));
    try std.testing.expect(hasRole(&state, deployed.role.uid));
    try std.testing.expect(hasRole(&state, kept_two.role.uid));
    try std.testing.expect(hasRole(&state, kept_four.role.uid));
    try std.testing.expect(hasRole(&state, ordinary.role.uid));
    // Departures leave three bench roles and60coins before ordinary effects:
    // 202601 grants3EXP converted to coins,301001 sees60and grants1refresh.
    try std.testing.expectEqual(@as(u32, 63), state.active.?.gold);
    try std.testing.expectEqual(free_refreshes + 1, state.active.?.shop_free_refreshes);
    try std.testing.expectEqual(equipment_count, state.active.?.equipment.items.len);
    const kept_equipment = for (state.active.?.equipment.items) |item| {
        if (item.info.uid == worn.uid) break item;
    } else return error.MissingEquipmentFixture;
    try std.testing.expectEqual(@as(u32, 35030101), kept_equipment.info.item_id);
    try std.testing.expectEqual(@as(u32, 0), kept_equipment.role_uid);
    const departure = notify.sources.items[departure_start];
    try std.testing.expectEqual(@as(u32, 10), departure.source_kind);
    try std.testing.expectEqual(@as(u32, 260701), departure.source_args.items[0]);
    try std.testing.expectEqual(@as(usize, 3), departure.updates.items.len);
    try std.testing.expectEqual(@as(?u32, 60), departure.updates.items[2].get_payload(.gold_total));
    for (departure.updates.items[0..2]) |update| {
        try std.testing.expect(update.get_payload(.remove_role_uid) == leaving_two.role.uid or update.get_payload(.remove_role_uid) == leaving_four.role.uid);
    }
    const after_departure = notify.sources.items.len;
    try std.testing.expectEqual(@as(usize, 0), try roundBegin(&state, a, cfg, &notify));
    try std.testing.expectEqual(after_departure, notify.sources.items.len);
    try std.testing.expectEqual(@as(u32, 63), state.active.?.gold);

    const later = try state.addRole(1501, 1);
    try std.testing.expect(try state.advanceNode(a, cfg));
    _ = try roundBegin(&state, a, cfg, &notify);
    try std.testing.expect(!hasRole(&state, later.role.uid));
    try std.testing.expectEqual(@as(u32, 70), state.active.?.gold); //4fixed departure+3converted EXP.
    try std.testing.expect(hasRole(&state, deployed.role.uid));
    try std.testing.expect(hasRole(&state, kept_two.role.uid));
    try std.testing.expect(hasRole(&state, kept_four.role.uid));
}

fn remainingAcquire(a: std.mem.Allocator, state: *State, cfg: Config, id: u32, notify: *TestWire.SyncUpdateResultScNotify) !void {
    try state.active.?.augments.append(id);
    @import("GridFightNodeEffects.zig").onAcquire(&state.active.?, .augment, id);
    _ = try state.applyAcquisitionEffects(a, cfg, .augment, id, notify);
}
fn next(a: std.mem.Allocator, state: *State, cfg: Config, notify: *TestWire.SyncUpdateResultScNotify) !void {
    try std.testing.expect(try state.advanceNode(a, cfg));
    _ = try state.applyNodeStartEffects(a, cfg, notify);
    _ = try state.applyEffects(a, cfg, .round_begin, null, notify);
}
test "GridFight remaining clear grants freeze returns and separate gear and node conditions" {
    const a = std.testing.allocator;
    var cfg = try Config.load(a, "../resources/GridFightSeasonModule.json", "../resources/GridFightDivisionInfo.json");
    defer cfg.deinit();
    cfg.bootstrap.?.test_mode.enabled = false;
    cfg.bootstrap.?.orb.all_colors = false;
    var state = State{};
    defer state.deinit();
    var notify = TestWire.SyncUpdateResultScNotify.init(a);
    defer notify.deinit();
    try state.start(a, cfg, .{ .season_id = cfg.season_id, .division_id = cfg.division_id });
    state.active.?.equipment.clearRetainingCapacity(); // Opening gear is outside this fixture.
    state.active.?.gold = 121;
    try remainingAcquire(a, &state, cfg, 202501, &notify);
    try std.testing.expectEqual(@as(u32, 0), state.active.?.gold);
    _ = try state.applyNodeStartEffects(a, cfg, &notify);
    for (0..5) |elapsed| {
        state.active.?.gold += 3;
        try next(a, &state, cfg, &notify);
        if (elapsed == 2) {
            var formations = @import("GridFightFormation.zig"){};
            defer formations.deinit();
            const bytes = try Save.encode(a, &state, &formations, cfg);
            defer a.free(bytes);
            try Save.decode(a, bytes, &state, &formations, cfg);
        }
    }
    try std.testing.expectEqual(@as(u32, 15 + 121 + 70), state.active.?.gold);
    _ = try state.applyEffects(a, cfg, .round_begin, null, &notify);
    try std.testing.expectEqual(@as(u32, 206), state.active.?.gold);
    try state.start(a, cfg, .{ .season_id = cfg.season_id, .division_id = cfg.division_id });
    state.active.?.equipment.clearRetainingCapacity(); // Opening gear is outside this fixture.
    const hp = state.active.?.hp;
    try remainingAcquire(a, &state, cfg, 130701, &notify);
    try remainingAcquire(a, &state, cfg, 131101, &notify);
    try std.testing.expectEqual(hp - 20, state.active.?.hp);
    for (0..4) |_| try next(a, &state, cfg, &notify);
    try std.testing.expectEqual(@as(usize, 2), state.active.?.forge_count);
    try std.testing.expectEqual(@as(usize, 1), state.active.?.equipment.items.len);
    const diamond = state.active.?.equipment.items[0].info.item_id;
    try std.testing.expect(diamond == 350601 or diamond == 350602);

    for ([_]u32{ 130101, 230601, 330601 }) |id| {
        try state.start(a, cfg, .{ .season_id = cfg.season_id, .division_id = cfg.division_id });
        state.active.?.equipment.clearRetainingCapacity(); // Opening gear is outside this fixture.
        try remainingAcquire(a, &state, cfg, id, &notify);
        if (id == 330601) try std.testing.expectEqualStrings("Radiant", (try state.active.?.equipment_rules.equipment(state.active.?.equipment.items[0].info.item_id)).EquipCategory);
        const before = try a.dupe(State.Equipment, state.active.?.equipment.items);
        defer a.free(before);
        try next(a, &state, cfg, &notify);
        for (before, state.active.?.equipment.items) |old, new| {
            try std.testing.expectEqual(old.info.uid, new.info.uid);
            try std.testing.expect(old.info.item_id != new.info.item_id);
            try std.testing.expectEqualStrings((try state.active.?.equipment_rules.equipment(old.info.item_id)).EquipCategory, (try state.active.?.equipment_rules.equipment(new.info.item_id)).EquipCategory);
        }
    }
    try state.start(a, cfg, .{ .season_id = cfg.season_id, .division_id = cfg.division_id });
    state.active.?.equipment.clearRetainingCapacity(); // Opening gear is outside this fixture.
    state.active.?.level = 5;
    state.active.?.exp = 0;
    try remainingAcquire(a, &state, cfg, 202401, &notify);
    const actor = try state.addRole(cfg.shop.?.roles.items[0].role_id, 1);
    state.active.?.roles[0].pos_index = 1;
    state.active.?.equipment.items[0].role_uid = actor.role.uid;
    const equipped_id = state.active.?.equipment.items[0].info.item_id;
    try next(a, &state, cfg, &notify);
    try std.testing.expectEqual(@as(u32, 2), state.active.?.exp);
    try remainingAcquire(a, &state, cfg, 130101, &notify);
    // Remove the new unassigned item, isolating worn gear from bag/bench gear.
    _ = state.active.?.equipment.pop();
    try next(a, &state, cfg, &notify);
    try std.testing.expectEqual(equipped_id, state.active.?.equipment.items[0].info.item_id);
    state.active.?.equipment.items[0].role_uid = 0;
    const before_stored = state.active.?.exp;
    try next(a, &state, cfg, &notify);
    try std.testing.expectEqual(before_stored, state.active.?.exp);

    try state.start(a, cfg, .{ .season_id = cfg.season_id, .division_id = cfg.division_id });
    state.active.?.equipment.clearRetainingCapacity(); // Opening gear is outside this fixture.
    state.active.?.level = 9;
    try remainingAcquire(a, &state, cfg, 302901, &notify);
    try std.testing.expectEqual(@as(u32, 7), state.active.?.level);
    try std.testing.expectEqual(@as(u32, 7), state.active.?.initial.player.level_limit);
    try std.testing.expectError(error.GridFightLevelMax, state.buyExp(cfg));
    try state.start(a, cfg, .{ .season_id = cfg.season_id, .division_id = cfg.division_id });
    state.active.?.equipment.clearRetainingCapacity(); // Opening gear is outside this fixture.
    state.active.?.hp = 70;
    state.active.?.initial.player.max_hp = 100;
    state.active.?.gold = 0;
    for ([_]u32{ 200501, 200502, 102301, 303001 }) |id| try remainingAcquire(a, &state, cfg, id, &notify);
    try std.testing.expectEqual(@as(u32, 30), state.active.?.gold);
    const initial_gear = state.active.?.equipment.items.len;
    _ = try state.applyEffects(a, cfg, .battle_end, null, &notify);
    try std.testing.expectEqual(initial_gear, state.active.?.equipment.items.len);
    try std.testing.expectEqual(@as(u32, 80), state.active.?.hp);
    const boss = for (cfg.lifecycle.?.routes.value) |route| {
        if (route.ID != state.active.?.initial.node.route_id or route.ChapterID != 3) continue;
        if (std.mem.eql(u8, (try cfg.lifecycle.?.node(route)).NodeType, "Boss")) break route;
    } else return error.MissingFinalBossFixture;
    state.active.?.initial.node.chapter_id = boss.ChapterID;
    state.active.?.initial.node.section_id = boss.SectionID;
    state.active.?.initial.node.stage_id = (try cfg.lifecycle.?.node(boss)).StageID;
    _ = try state.applyEffects(a, cfg, .battle_end, null, &notify);
    try std.testing.expectEqual(initial_gear + 2, state.active.?.equipment.items.len);
    try std.testing.expectEqual(@as(u32, 100), state.active.?.hp);
}

fn noFlush(_: *anyopaque, _: []const u8) void {
    @panic("unexpected flush");
}

test "GridFight sales purchases persistence and native HP experience promotion" {
    const Session = @import("Session.zig");
    const Cache = @import("manager/config_mgr.zig").GameConfigCache;
    const Kcp = @import("Kcp.zig");
    const Packet = @import("Packet.zig");
    const a = std.testing.allocator;
    var cache: Cache = undefined;
    cache.grid_fight_config = try Config.load(a, "../resources/GridFightSeasonModule.json", "../resources/GridFightDivisionInfo.json");
    defer cache.grid_fight_config.?.deinit();
    cache.grid_fight_config.?.bootstrap.?.test_mode.enabled = false;
    cache.grid_fight_config.?.bootstrap.?.orb.all_colors = false;
    const cfg = cache.grid_fight_config.?;
    var context: u8 = 0;
    var kcp = try Kcp.init(a, 1, 2, &context, noFlush);
    defer kcp.deinit();
    var session = Session.init(std.net.Address.initIp4(.{ 127, 0, 0, 1 }, 0), &kcp, a, a, &cache);
    defer session.deinit();
    const state = &session.grid_fight_state;
    var notify = TestWire.SyncUpdateResultScNotify.init(a);
    defer notify.deinit();
    const one = try cfg.shop.?.chooseRole(std.crypto.random, 1, cfg.activity_module_id, &.{});
    const four = try cfg.shop.?.chooseRole(std.crypto.random, 4, cfg.activity_module_id, &.{});
    try state.start(a, cfg, .{ .season_id = cfg.season_id, .division_id = cfg.division_id });
    const actor = try state.addRole(one, 1);
    _ = try state.addRole(four, 2);
    state.active.?.equipment.items[0].role_uid = actor.role.uid;
    const equipment_count = state.active.?.equipment.items.len;
    const balance = state.active.?.gold;
    const sales = (try cfg.shop.?.sellPrice(one, 1)) + (try cfg.shop.?.sellPrice(four, 2));
    try remainingAcquire(a, state, cfg, 202301, &notify);
    try std.testing.expectEqual(@as(usize, 0), state.active.?.role_count);
    try std.testing.expectEqual(balance + sales * 2, state.active.?.gold);
    try std.testing.expectEqual(equipment_count, state.active.?.equipment.items.len);
    for (state.active.?.equipment.items) |item| try std.testing.expectEqual(@as(u32, 0), item.role_uid);
    for (&state.active.?.shop_offers) |*offer| offer.* = .{ .role_id = one, .price = 1 };
    var shop = try state.makeShopState(a);
    defer shop.deinit();
    for (shop.goods.items) |offer| try std.testing.expectEqual(@as(u32, 0), offer.cost);
    var buy_request = std.ArrayList(u32).init(a);
    defer buy_request.deinit();
    try buy_request.appendSlice(&.{ 0, 1, 2, 3, 4 });
    _ = try state.buyGoods(buy_request.items, .player);
    try std.testing.expectEqual(balance + sales * 2, state.active.?.gold);
    try std.testing.expectEqual(@as(u32, 1), state.active.?.economy_effects.free_role_purchases);
    state.active.?.shop_sold = 0;
    buy_request.clearRetainingCapacity();
    try buy_request.appendSlice(&.{ 0, 6 });
    try std.testing.expectError(error.InvalidGridFightGoods, state.buyGoods(buy_request.items, .player));
    try std.testing.expectEqual(@as(u32, 1), state.active.?.economy_effects.free_role_purchases);
    var formations = Formation{};
    defer formations.deinit();
    const saved = try Save.encode(a, state, &formations, cfg);
    defer a.free(saved);
    try Save.decode(a, saved, state, &formations, cfg);
    buy_request.clearRetainingCapacity();
    try buy_request.append(0);
    _ = try state.buyGoods(buy_request.items, .player);
    try std.testing.expectEqual(@as(u32, 0), state.active.?.economy_effects.free_role_purchases);
    state.active.?.shop_sold = 0;
    _ = try state.buyGoods(buy_request.items, .player);
    try std.testing.expectEqual(balance + sales * 2 - 1, state.active.?.gold);

    try state.start(a, cfg, .{ .season_id = cfg.season_id, .division_id = cfg.division_id });
    _ = try state.addRole(four, 1);
    const before_restructure = state.active.?.gold;
    try remainingAcquire(a, state, cfg, 102801, &notify);
    try std.testing.expectEqual(before_restructure + (try cfg.shop.?.sellPrice(four, 1)), state.active.?.gold);
    var costs = [_]u32{0} ** 5;
    for (state.active.?.roles[0..state.active.?.role_count]) |role| {
        try std.testing.expectEqual(@as(u32, 2), role.star);
        costs[state.active.?.role_rules.get(role.role_id).?.rarity - 1] += 1;
    }
    try std.testing.expectEqualDeep([_]u32{ 2, 2, 1, 0, 0 }, costs);
    try state.start(a, cfg, .{ .season_id = cfg.season_id, .division_id = cfg.division_id });
    state.active.?.gold = 41;
    const original_orbs = state.active.?.orbs.items.len;
    try remainingAcquire(a, state, cfg, 203101, &notify);
    try std.testing.expectEqual(@as(u32, 17), state.active.?.gold);
    var units: u32 = 0;
    for (state.active.?.roles[0..state.active.?.role_count]) |role| {
        try std.testing.expectEqual(@as(u32, 4), state.active.?.role_rules.get(role.role_id).?.rarity);
        var value: u32 = 1;
        for (1..role.star) |_| value *= 3;
        units += value;
    }
    for (state.active.?.orbs.items[original_orbs..]) |orb| {
        try std.testing.expectEqual(@as(u32, 4), state.active.?.role_rules.get(orb.reward.role_id).?.rarity);
        var value: u32 = 1;
        for (1..orb.reward.role_star) |_| value *= 3;
        units += value;
    }
    try std.testing.expectEqual(@as(u32, 10), units);

    try state.start(a, cfg, .{ .season_id = cfg.season_id, .division_id = cfg.division_id });
    state.active.?.gold = 100;
    try remainingAcquire(a, state, cfg, 303901, &notify);
    state.active.?.shop_offers[0] = .{ .role_id = one, .price = 1 };
    const upgraded = try state.buyGoods(buy_request.items, .player);
    try std.testing.expectEqual(@as(u32, 2), upgraded.grants[0].role.star);
    try std.testing.expectEqual(one, state.active.?.economy_effects.upgraded_role_ids[0]);
    const original_roles = try a.dupe(Config.Shop.Role, cfg.shop.?.roles.items);
    defer a.free(original_roles);
    const alternative = for (cfg.shop.?.roles.items) |role| {
        if (role.rarity == 1 and role.role_id != one and cfg.shop.?.eligible(role, cfg.activity_module_id, &.{})) break role.role_id;
    } else return error.MissingAlternateOneCost;
    for (cache.grid_fight_config.?.shop.?.roles.items) |*role| {
        role.ordinary_pool = role.role_id == one or role.role_id == alternative;
        role.expert = false;
    }
    try state.refreshShop(cfg);
    for (state.active.?.shop_offers) |offer| try std.testing.expectEqual(alternative, offer.role_id);
    const normal = try state.buyGoods(buy_request.items, .player);
    try std.testing.expectEqual(@as(u32, 1), normal.grants[0].role.star);
    @memcpy(cache.grid_fight_config.?.shop.?.roles.items, original_roles);
    const saved_bans = try Save.encode(a, state, &formations, cfg);
    defer a.free(saved_bans);
    try Save.decode(a, saved_bans, state, &formations, cfg);
    try std.testing.expectEqual(one, state.active.?.economy_effects.upgraded_role_ids[0]);

    try state.start(a, cfg, .{ .season_id = cfg.season_id, .division_id = cfg.division_id });
    state.active.?.gold = 100;
    state.active.?.level = 5;
    state.active.?.exp = cfg.progression.?.level(5).?.exp_to_next - 1;
    state.active.?.hp = 80;
    state.active.?.initial.player.max_hp = 100;
    try remainingAcquire(a, state, cfg, 301301, &notify);
    try remainingAcquire(a, state, cfg, 301801, &notify);
    state.active.?.shop_offers[0] = .{ .role_id = one, .price = 1 };
    // An unsold poem shares the ordinary shelf. Buying EXP must promote a
    // role without trying to resolve the poem's role_id=0 as a character.
    state.active.?.shop_offers[4] = .{ .role_id = 0, .special_goods_id = 101, .price = 2 };
    state.active.?.shop_sold = 14;
    const untouched = state.active.?.shop_offers;
    const frame = try Packet.encode(8668, &.{}, &.{}, a);
    defer a.free(frame);
    try session.onMessage(frame);
    try std.testing.expectEqual(@as(u32, 74), state.active.?.hp);
    try std.testing.expectEqual(@as(u32, 6), state.active.?.level);
    try std.testing.expectEqual(@as(u32, 100), state.active.?.gold);
    try std.testing.expectEqual(@as(u32, 2), state.active.?.role_rules.get(state.active.?.shop_offers[0].role_id).?.rarity);
    for (state.active.?.shop_offers[1..], untouched[1..]) |now, old| try std.testing.expectEqualDeep(old, now);
    // With only the poem left unsold, EXP still succeeds and the shelf stays.
    state.active.?.shop_sold = 15;
    const promoted_shelf = state.active.?.shop_offers;
    try session.onMessage(frame);
    try std.testing.expectEqual(@as(u32, 68), state.active.?.hp);
    try std.testing.expectEqualDeep(promoted_shelf, state.active.?.shop_offers);
    state.active.?.hp = 6;
    const previous_exp = state.active.?.exp;
    try session.onMessage(frame);
    try std.testing.expectEqual(@as(u32, 6), state.active.?.hp);
    try std.testing.expectEqual(previous_exp, state.active.?.exp);
    _ = Economy;
    // Cash is King freezes only this batch's actual sale proceeds. Starting
    // wealth and later purchases/sales must not inflate its battle shield.
    try state.start(a, cfg, .{ .season_id = cfg.season_id, .division_id = cfg.division_id });
    state.active.?.gold = 100;
    const cash_front = try state.addRole(one, 1);
    _ = try state.addRole(four, 2);
    state.active.?.roles[0].pos_index = 1;
    state.active.?.equipment.items[0].role_uid = cash_front.role.uid;
    try @import("GridFightGlobalValues.zig").setValue(&state.active.?.global_values, "Augment250301_SavedValue01", 999);
    try remainingAcquire(a, state, cfg, 250301, &notify);
    try std.testing.expectEqual(@as(usize, 0), state.active.?.role_count);
    try std.testing.expectEqual(@as(u32, 100) + sales, state.active.?.gold);
    try std.testing.expectEqual(sales, @import("GridFightGlobalValues.zig").getValue(state.active.?.global_values.items, "Augment250301_SavedValue01"));
    for (state.active.?.equipment.items) |item| try std.testing.expectEqual(@as(u32, 0), item.role_uid);
    const cash_save = try Save.encode(a, state, &formations, cfg);
    defer a.free(cash_save);
    try Save.decode(a, cash_save, state, &formations, cfg);
    state.active.?.gold += 75;
    _ = try state.addRole(one, 1);
    var cash_battle = @import("protocol").client.grid_fight_battle.GridFightInfo.init(a);
    defer cash_battle.deinit();
    try @import("GridFightGlobalValues.zig").appendBattle(state.active.?.global_values.items, &cash_battle);
    try std.testing.expectEqual(@as(usize, 1), cash_battle.ABHLIFEAGIG.items.len);
    try std.testing.expectEqualStrings("Augment250301_SavedValue01", cash_battle.ABHLIFEAGIG.items[0].key.getSlice());
    try std.testing.expectEqual(sales, cash_battle.ABHLIFEAGIG.items[0].value);
}

test "GridFight sales merge rewards retain trigger identity and one-shot copy counts" {
    const a = std.testing.allocator;
    var cfg = try Config.load(a, "../resources/GridFightSeasonModule.json", "../resources/GridFightDivisionInfo.json");
    defer cfg.deinit();
    cfg.bootstrap.?.test_mode.enabled = false;
    cfg.bootstrap.?.orb.all_colors = false;
    var state = State{};
    defer state.deinit();
    try state.start(a, cfg, .{ .season_id = cfg.season_id, .division_id = cfg.division_id });
    state.active.?.selected_portal_id = 125;
    try state.active.?.augments.appendSlice(&.{ 104001, 201501 });
    for (0..3) |_| _ = try state.addRole(1306, 1);
    try std.testing.expectEqual(@as(u32, 1), state.active.?.economy_effects.quantum_merges);
    try std.testing.expectEqual(@as(u32, 1), state.active.?.economy_effects.two_cost_merges);
    var notify = TestWire.SyncUpdateResultScNotify.init(a);
    defer notify.deinit();
    _ = try state.applyEffects(a, cfg, .level_reached, null, &notify);
    var bonus: usize = 0;
    var granted_jingliu = false;
    for (state.active.?.roles[0..state.active.?.role_count]) |role| {
        if (role.role_id == 1208 or role.role_id == 1102) bonus += 1;
        if (role.role_id == 1304) granted_jingliu = true;
    }
    try std.testing.expectEqual(@as(usize, 1), bonus);
    try std.testing.expect(granted_jingliu);
    const balance = state.active.?.gold;
    for (0..3) |_| _ = try state.addRole(1306, 2);
    _ = try state.applyEffects(a, cfg, .level_reached, null, &notify);
    try std.testing.expectEqual(balance + 5, state.active.?.gold);
    try state.active.?.augments.append(101301);
    _ = try state.applyEffects(a, cfg, .level_reached, null, &notify);
    try std.testing.expect(state.active.?.economy_effects.duplicate_eight_paid);
    var count: u32 = 0;
    for (state.active.?.consumables.items) |item| if (item.item_id == 350106) {
        count += item.count;
    };
    try std.testing.expectEqual(@as(u32, 1), count);
    const sources = notify.sources.items.len;
    _ = try state.applyEffects(a, cfg, .level_reached, null, &notify);
    try std.testing.expectEqual(sources, notify.sources.items.len);
}

test "GridFight two-star shelves preserve price stock locked saves and cost upgrades" {
    const a = std.testing.allocator;
    var cfg = try Config.load(a, "../resources/GridFightSeasonModule.json", "../resources/GridFightDivisionInfo.json");
    defer cfg.deinit();
    cfg.bootstrap.?.test_mode.enabled = false;
    cfg.bootstrap.?.orb.all_colors = false;
    cfg.shop.?.market_star_chance = .{ .base = 1, .per_level = 0 };
    cfg.shop.?.portal_star_chance = .{ .base = 1, .per_level = 0 };
    const low = try roleOfCost(cfg, 1);
    const two_cost = try roleOfCost(cfg, 2);
    const three_cost = try roleOfCost(cfg, 3);
    const limited = for (cfg.shop.?.roles.items) |role| {
        if (role.rarity == 1 and role.role_id != low and cfg.shop.?.eligible(role, cfg.activity_module_id, &.{})) break role.role_id;
    } else return error.MissingSecondOneCostFixture;
    const ids = [_]u32{ low, two_cost, three_cost, low, limited };
    var state = State{};
    defer state.deinit();
    const start = TestWire.StartGameCsReq{ .season_id = cfg.season_id, .division_id = cfg.division_id };
    try state.start(a, cfg, start);
    state.active.?.selected_portal_id = 101;
    state.active.?.role_count = 0;
    state.active.?.equipment.clearRetainingCapacity();
    state.active.?.gold = 1000;
    _ = try state.addRole(limited, 2);
    _ = try state.addRole(limited, 2);
    _ = try state.addRole(limited, 1); // Seven held copies leave room for one-star offers.
    for (&state.active.?.shop_offers, ids) |*offer, id| {
        offer.* = .{ .role_id = id, .price = try cfg.shop.?.buyPrice(id, 1) };
    }
    state.active.?.shop_sold = 1 << 3;
    try state.active.?.augments.append(200801);
    var notify = TestWire.SyncUpdateResultScNotify.init(a);
    defer notify.deinit();
    _ = try state.applyAcquisitionEffects(a, cfg, .augment, 200801, &notify);
    for (state.active.?.shop_offers, [_]u32{ 2, 2, 1, 1, 1 }) |offer, star| {
        try std.testing.expectEqual(star, offer.star);
        try std.testing.expectEqual(try cfg.shop.?.buyPrice(offer.role_id, star), offer.price);
    }
    var advertised = try state.makeShopUpdate(a);
    defer advertised.deinit();
    try std.testing.expectEqual(@as(u32, 2), advertised.goods.items[0].get_payload(.role).?.star);
    try std.testing.expectEqual(try cfg.shop.?.buyPrice(low, 2), advertised.goods.items[0].cost);
    const price = state.active.?.shop_offers[0].price;
    const balance = state.active.?.gold;
    const purchased = try buy(a, &state, cfg, &.{0}, &notify);
    try std.testing.expectEqual(@as(u32, 2), purchased.grants[0].role.star);
    try std.testing.expectEqual(balance - price, state.active.?.gold);
    try std.testing.expectEqual(@as(u32, 6), @import("GridFightShopStock.zig").fromRoles(state.active.?.roles[0..state.active.?.role_count]).remaining(low));

    const locked = state.active.?.shop_offers;
    state.active.?.shop_locked = true;
    var formations = Formation{};
    defer formations.deinit();
    const saved = try Save.encode(a, &state, &formations, cfg);
    defer a.free(saved);
    try Save.decode(a, saved, &state, &formations, cfg);
    try std.testing.expect(try state.advanceNode(a, cfg));
    for ([_]usize{ 1, 2, 4 }) |index| try std.testing.expectEqualDeep(locked[index], state.active.?.shop_offers[index]);

    // A new Portal121 choice applies to its already generated shelf, including
    // a three-cost identity that Market Vitality intentionally left at one star.
    try state.start(a, cfg, start);
    state.active.?.portal_choices[0] = 121;
    _ = try state.selectPortal(.{ .action_id = 1, .payload = .{ .select_portal = .{ .portal_id = 121 } } });
    for (&state.active.?.shop_offers, ids) |*offer, id| {
        offer.* = .{ .role_id = id, .price = try cfg.shop.?.buyPrice(id, 1) };
    }
    try std.testing.expect(try state.preparePortalShop(cfg));
    for (state.active.?.shop_offers) |offer| try std.testing.expectEqual(@as(u32, 2), offer.star);
    state.active.?.gold = 1000;
    try state.refreshShop(cfg);
    for (state.active.?.shop_offers) |offer| {
        try std.testing.expectEqual(@as(u32, 2), offer.star);
        try std.testing.expectEqual(try cfg.shop.?.buyPrice(offer.role_id, 2), offer.price);
    }
    try state.active.?.augments.append(200801);
    _ = try state.applyAcquisitionEffects(a, cfg, .augment, 200801, &notify);
    for (state.active.?.shop_offers) |offer| try std.testing.expectEqual(@as(u32, 2), offer.star);

    // Cost-only changes retain stars even when both ordinary star chances are0.
    cfg.shop.?.market_star_chance = .{ .base = 0, .per_level = 0 };
    cfg.shop.?.portal_star_chance = .{ .base = 0, .per_level = 0 };
    try state.active.?.augments.append(301301);
    state.active.?.shop_offers[0] = .{ .role_id = low, .star = 2, .price = try cfg.shop.?.buyPrice(low, 2) };
    state.active.?.shop_sold = 0b11110;
    try state.buyExp(cfg);
    try Economy.onExperiencePurchase(&state, a, cfg, &notify);
    const upgraded = state.active.?.shop_offers[0];
    try std.testing.expectEqual(@as(u32, 2), state.active.?.role_rules.get(upgraded.role_id).?.rarity);
    try std.testing.expectEqual(@as(u32, 2), upgraded.star);
    try std.testing.expectEqual(try cfg.shop.?.buyPrice(upgraded.role_id, 2), upgraded.price);

    // An unavailable target cost leaves the shelf intact while XP is still bought.
    for (cfg.shop.?.roles.items) |role| {
        if (role.rarity == 2) try cfg.shop.?.bans.append(.{ .RoleId = role.role_id, .ModuleId = cfg.activity_module_id });
    }
    state.active.?.shop_offers[0] = .{ .role_id = low, .star = 2, .price = try cfg.shop.?.buyPrice(low, 2) };
    const unchanged = state.active.?.shop_offers[0];
    const coins = state.active.?.gold;
    const exp_cost = try state.buyExpCost();
    try state.buyExp(cfg);
    try Economy.onExperiencePurchase(&state, a, cfg, &notify);
    try std.testing.expectEqual(coins - exp_cost, state.active.?.gold);
    try std.testing.expectEqualDeep(unchanged, state.active.?.shop_offers[0]);
}

//Constant entropy selects both bonus branches (0x01) or neither (0x99),
//while reward contents still use the production spawn/resolve/freeze path.
const MinerRandom = struct {
    value: u8,
    fn fill(self: *MinerRandom, bytes: []u8) void {
        @memset(bytes, self.value);
    }
    fn random(self: *MinerRandom) std.Random {
        return std.Random.init(self, fill);
    }
};

test "GridFight yellow miner pickups compose with Portal128 freeze new rewards and reject replay" {
    const Contracts = @import("GridFightOrbContracts.zig");
    const a = std.testing.allocator;
    var cfg = try Config.load(a, "../resources/GridFightSeasonModule.json", "../resources/GridFightDivisionInfo.json");
    defer cfg.deinit();
    cfg.bootstrap.?.test_mode.enabled = false;
    cfg.bootstrap.?.orb.all_colors = false;
    var state = State{};
    defer state.deinit();
    try state.start(a, cfg, .{ .season_id = cfg.season_id, .division_id = cfg.division_id });
    state.active.?.role_count = 0;
    state.active.?.selected_portal_id = 128;
    var acquire = TestWire.SyncUpdateResultScNotify.init(a);
    defer acquire.deinit();
    const before = state.active.?.orbs.items.len;
    try remainingAcquire(a, &state, cfg, 302101, &acquire);
    try std.testing.expectEqual(before + 1, state.active.?.orbs.items.len);
    const opening = state.active.?.orbs.items[before];
    try std.testing.expectEqual(@as(u32, 300), opening.reward.orb_id);
    state.active.?.orb_contracts.opened = 19;
    var hit = MinerRandom{ .value = 0x01 };
    var miss = MinerRandom{ .value = 0x99 };
    var notify = TestWire.SyncUpdateResultScNotify.init(a);
    defer notify.deinit();
    try std.testing.expect((try Contracts.collectWithRandom(&state, a, cfg, opening.uid, hit.random(), &notify)) != null);
    try std.testing.expectEqual(@as(u32, 20), state.active.?.orb_contracts.opened);
    try std.testing.expectEqual(@as(u32, 1), state.active.?.orb_contracts.payouts);
    var bonus_uids: [2]u32 = undefined;
    var bonus_count: usize = 0;
    for (notify.sources.items) |source| {
        if (source.source_kind != 10 or !std.mem.eql(u32, source.source_args.items, &.{302101})) continue;
        for (source.updates.items) |update| if (update.get_payload(.add_orb)) |orb| {
            try std.testing.expect(bonus_count < bonus_uids.len);
            try std.testing.expectEqual(([_]u32{ 200, 400 })[bonus_count], orb.orb_id);
            bonus_uids[bonus_count] = orb.uid;
            bonus_count += 1;
        };
    }
    try std.testing.expectEqual(@as(usize, 2), bonus_count);
    var frozen = for (state.active.?.orbs.items) |orb| {
        if (orb.uid == bonus_uids[0]) break try orb.reward.clone();
    } else return error.MissingMinerReward;
    defer frozen.deinit();
    var replay = TestWire.SyncUpdateResultScNotify.init(a);
    defer replay.deinit();
    const issued = state.active.?.next_orb_uid;
    try std.testing.expect((try Contracts.collectWithRandom(&state, a, cfg, opening.uid, hit.random(), &replay)) == null);
    try std.testing.expectEqual(issued, state.active.?.next_orb_uid);
    try std.testing.expectEqual(@as(usize, 0), replay.sources.items.len);
    try std.testing.expectEqual(@as(u32, 20), state.active.?.orb_contracts.opened);
    var formations = Formation{};
    defer formations.deinit();
    const saved = try Save.encode(a, &state, &formations, cfg);
    defer a.free(saved);
    try Save.decode(a, saved, &state, &formations, cfg);
    const restored = for (state.active.?.orbs.items) |orb| {
        if (orb.uid == bonus_uids[0]) break orb.reward;
    } else return error.MissingMinerReward;
    try std.testing.expectEqualDeep(frozen.first(), restored.first());
    if (frozen.extra) |values| try std.testing.expectEqualDeep(values.items, restored.extra.?.items);
    //A bonus Orb is a fresh future pickup; a miss grants its frozen contents
    //without issuing more Orbs, and still advances the existing Portal contract.
    try std.testing.expect((try Contracts.collectWithRandom(&state, a, cfg, bonus_uids[0], miss.random(), &replay)) != null);
    try std.testing.expectEqual(issued, state.active.?.next_orb_uid);
    try std.testing.expectEqual(@as(u32, 21), state.active.?.orb_contracts.opened);
    //A200003 role Orb is Blue despite its numeric ID. Its lower reward is
    //White100, not a cost/ID-derived grade, and it can also yield Colorful400.
    const role_orb = try state.spawnOrb(cfg, 200003);
    const role_issued = state.active.?.next_orb_uid;
    try std.testing.expect((try Contracts.collectWithRandom(&state, a, cfg, role_orb.uid, hit.random(), &replay)) != null);
    try std.testing.expectEqual(role_issued + 2, state.active.?.next_orb_uid);
    const returned = state.active.?.orbs.items;
    try std.testing.expectEqual(@as(u32, 100), returned[returned.len - 2].reward.orb_id);
    try std.testing.expectEqual(@as(u32, 400), returned[returned.len - 1].reward.orb_id);
    //White has no lower grade. A rare hit can still produce one Colorful Orb.
    const white = try state.addOrbReward(.{ .orb_id = 197, .gold = 1 });
    const white_issued = state.active.?.next_orb_uid;
    try std.testing.expect((try Contracts.collectWithRandom(&state, a, cfg, white.uid, hit.random(), &replay)) != null);
    try std.testing.expectEqual(white_issued + 1, state.active.?.next_orb_uid);
    try std.testing.expectEqual(@as(u32, 400), state.active.?.orbs.items[state.active.?.orbs.items.len - 1].reward.orb_id);
}

test "GridFight outcome augments use death history loss-only HP and one saved result transaction" {
    const Session = @import("Session.zig");
    const Cache = @import("manager/config_mgr.zig").GameConfigCache;
    const Kcp = @import("Kcp.zig");
    const Packet = @import("Packet.zig");
    const Pve = @import("protocol").client.pve_battle_result;
    const BattleWire = @import("protocol").client.grid_fight_battle;
    const a = std.testing.allocator;
    var cache: Cache = undefined;
    cache.grid_fight_config = try Config.load(a, "../resources/GridFightSeasonModule.json", "../resources/GridFightDivisionInfo.json");
    defer cache.grid_fight_config.?.deinit();
    cache.trial_config = try @import("TrialState.zig").load(a, "../resources/TrialAvatarConfig.json");
    defer cache.trial_config.?.deinit();
    const cfg = &cache.grid_fight_config.?;
    cfg.bootstrap.?.test_mode.enabled = false;
    cfg.bootstrap.?.orb.all_colors = false;
    cfg.bootstrap.?.normal.section_id = 1;
    cfg.catalog.?.season_talents.clearRetainingCapacity();
    var context: u8 = 0;
    var kcp = try Kcp.init(a, 1, 2, &context, noFlush);
    defer kcp.deinit();
    var session = Session.init(std.net.Address.initIp4(.{ 127, 0, 0, 1 }, 0), &kcp, a, a, &cache);
    defer session.deinit();
    const state = &session.grid_fight_state;
    const Case = struct { long_term_combat: bool = true, won: bool = true, progress: u32 = 100, died: bool = false, hardheaded: bool = true, uploaded_loss: u32 = 0, insurance: bool = false, protect: bool = false, blame: bool = false, carrier: bool = true, used: u32 = 0 };
    for ([_]Case{
        .{ .long_term_combat = false },
        .{ .died = true }, //A revived actor still has a death-history entry.
        .{ .won = false, .progress = 25, .uploaded_loss = 6 },
        .{ .won = true, .progress = 50, .uploaded_loss = 2 }, //Low progress alone is not a loss.
        .{ .won = false, .progress = 25, .uploaded_loss = 16, .insurance = true },
        .{ .won = false, .progress = 25, .uploaded_loss = 2, .insurance = true, .protect = true },
        .{ .won = false, .progress = 25, .uploaded_loss = 6, .hardheaded = false },
        .{ .won = false, .progress = 25, .uploaded_loss = 6, .blame = true },
        .{ .won = true, .progress = 50, .uploaded_loss = 2, .blame = true },
        .{ .won = false, .progress = 25, .uploaded_loss = 6, .blame = true, .carrier = false },
        .{ .won = false, .progress = 25, .uploaded_loss = 6, .blame = true, .used = 3 },
        .{ .blame = true },
    }, 0..) |scenario, index| {
        const unlocked = &cfg.catalog.?.permanent_talents;
        if (!scenario.long_term_combat) {
            const at = std.mem.indexOfScalar(u32, unlocked.items, 1081).?;
            _ = unlocked.orderedRemove(at);
        } else if (std.mem.indexOfScalar(u32, unlocked.items, 1081) == null) {
            try unlocked.append(1081);
        }
        try state.start(a, cfg.*, .{ .season_id = cfg.season_id, .division_id = cfg.division_id });
        state.active.?.selected_portal_id = 109;
        state.active.?.preparation_ready = true;
        state.active.?.round_begin_handled = true;
        state.active.?.role_count = 1;
        state.active.?.roles[0] = .{ .uid = 100, .role_id = 1004, .star = 1, .pos_index = 1 };
        state.active.?.equipment.clearRetainingCapacity();
        state.active.?.forge_count = 0;
        state.active.?.gold = 0;
        state.active.?.hp = if (scenario.protect) 4 else 80;
        state.active.?.initial.player.max_hp = 100;
        state.active.?.keep_win_count = 2;
        try state.active.?.augments.append(103001);
        if (scenario.hardheaded) try state.active.?.augments.append(201701);
        if (scenario.insurance) try state.active.?.augments.append(130501);
        if (scenario.protect) try state.active.?.augments.append(302801);
        state.active.?.perfect_substitute_uses = scenario.used;
        if (scenario.blame) {
            try state.active.?.augments.append(352801);
            const badge = try state.addEquipment(35051013, 1);
            if (scenario.carrier) _ = try state.dressEquipment(.{ .role_uid = 100, .equipment_uid = badge.uid });
        }

        var battle = try @import("GridFightBattle.zig").build(a, &state.active.?, cfg, .{ .trials = &cache.trial_config.? }, @intCast(900 + index), 17);
        defer battle.deinit();
        const payload = try battle.encode(a);
        state.commitBattle(a, payload, battle.battle_id, battle.stage_id);
        var result = Pve.PVEBattleResultCsReq.init(a);
        defer result.deinit();
        result.battle_id = battle.battle_id;
        result.stage_id = battle.stage_id;
        result.end_status = @enumFromInt(if (scenario.won) @as(u32, 1) else 2);
        result.stt = Pve.BattleStatistics.init(a);
        result.stt.?.BBJPDFKAJEB = Pve.MGMJOPHJCNL.init(a);
        result.stt.?.BBJPDFKAJEB.?.JIDPMKCLNJJ = scenario.progress;
        result.stt.?.BBJPDFKAJEB.?.CMLKDIBPICE = 50;
        result.stt.?.BBJPDFKAJEB.?.CCENLJNFIAH = scenario.uploaded_loss;
        if (scenario.died) {
            var death = Pve.HDKEPPDIDIH.init(a);
            death.LJDBCGPFFDH = 1004;
            try result.stt.?.JKMHPCEPCHP.append(death);
            var revived = Pve.DPMFBDHCNNO.init(a);
            revived.GEMFJILOPLL = 1004;
            revived.LCPDOEAKLJM = 1;
            revived.FIKNCICNHPO = 1;
            try result.stt.?.KLDDMNHOALB.append(revived);
        }
        const bytes = try result.encode(a);
        defer a.free(bytes);
        const frame = try Packet.encode(134, &.{}, bytes, a);
        defer a.free(frame);
        try session.onMessage(frame);
        try std.testing.expect(state.battle.?.result != null);
        var receipt = try BattleWire.EndBattleStageNotify.decode(state.battle.?.result_notice.?, a);
        defer receipt.deinit();
        const substituted = scenario.blame and scenario.carrier and scenario.used < 3 and scenario.progress < 100;
        const progress = if (substituted) 100 else scenario.progress;
        const extra: u32 = if (!scenario.won and scenario.hardheaded and !substituted) 5 else 0;
        const lost = if (substituted) 0 else scenario.uploaded_loss + extra;
        const heal: u32 = if (scenario.long_term_combat) 2 else 0;
        const hp: u32 = (if (scenario.protect) @as(u32, 40) else 80 - lost) + heal;
        try std.testing.expectEqual(hp, state.active.?.hp);
        try std.testing.expectEqual(hp, receipt.current_hp);
        try std.testing.expectEqual(@as(u32, progress), receipt.progress_percent);
        try std.testing.expectEqual(scenario.used + @as(u32, @intFromBool(substituted)), state.active.?.perfect_substitute_uses);
        try std.testing.expectEqual(@as(usize, if (substituted) 0 else 1), state.active.?.role_count);
        if (substituted) try std.testing.expectEqual(@as(u32, 0), state.active.?.equipment.items[0].role_uid);

        try std.testing.expectEqual(@as(u32, if (progress >= 100) 3 else if (scenario.hardheaded) 2 else 0), receipt.keep_win_times);
        var effect_loss: u32 = 0;
        for (receipt.hp_changes.items) |change| if (@intFromEnum(change.reason) == 4) {
            effect_loss += @intCast(change.before_hp - change.after_hp);
        };
        try std.testing.expectEqual(if (scenario.protect) @as(u32, 0) else extra, effect_loss);
        if (scenario.insurance) try std.testing.expectEqual(if (scenario.protect) @as(u32, 0) else lost, state.active.?.economy_effects.insurance_hp_lost);
        const strategy_gold: u32 = @intFromBool(!scenario.died);
        const insurance_gold: u32 = if (scenario.insurance and !scenario.protect) (lost / 20) * 5 else 0;
        const protected_gold: u32 = if (scenario.protect) 80 else 0;
        try std.testing.expectEqual(receipt.coin_basic + receipt.coin_interest + receipt.coin_keep_win + strategy_gold + insurance_gold + protected_gold + (if (substituted) try cfg.shop.?.sellPrice(1004, 1) else 0), state.active.?.gold);
        const settled_gold = state.active.?.gold;
        const settled_loss = state.active.?.economy_effects.insurance_hp_lost;
        try session.onMessage(frame);
        try std.testing.expectEqual(settled_gold, state.active.?.gold);
        try std.testing.expectEqual(hp, state.active.?.hp);
        var formations = Formation{};
        defer formations.deinit();
        const saved = try Save.encode(a, state, &formations, cfg.*);
        defer a.free(saved);
        try Save.decode(a, saved, state, &formations, cfg.*);
        try session.onMessage(frame);
        try std.testing.expectEqual(settled_gold, state.active.?.gold);
        try std.testing.expectEqual(hp, state.active.?.hp);
        try std.testing.expectEqual(settled_loss, state.active.?.economy_effects.insurance_hp_lost);
        try std.testing.expectEqual(scenario.used + @as(u32, @intFromBool(substituted)), state.active.?.perfect_substitute_uses);
    }
}
