const std = @import("std");
const TestWire = @import("protocol").client.grid_fight;
const Config = @import("GridFightConfig.zig");
const State = @import("GridFightState.zig");
const NodeEffects = @import("GridFightNodeEffects.zig");
const Save = @import("GridFightSave.zig");
const Formation = @import("GridFightFormation.zig");
const GlobalValues = @import("GridFightGlobalValues.zig");

test "GridFight effects batch node EXP threshold future supply and saved conversion" {
    const a = std.testing.allocator;
    var cfg = try Config.load(a, "../resources/GridFightSeasonModule.json", "../resources/GridFightDivisionInfo.json");
    defer cfg.deinit();
    cfg.bootstrap.?.test_mode.enabled = false;
    cfg.bootstrap.?.orb.all_colors = false;
    cfg.bootstrap.?.player.level = 7;
    cfg.bootstrap.?.player.role_max_num = cfg.progression.?.level(7).?.role_max_num;
    var state = State{};
    defer state.deinit();
    try state.start(a, cfg, .{ .season_id = cfg.season_id, .division_id = cfg.division_id });
    state.active.?.exp = cfg.progression.?.level(7).?.exp_to_next - 3;
    state.active.?.selected_portal_id = 138;
    NodeEffects.onAcquire(&state.active.?, .portal, 138);
    for ([_]u32{ 202601, 330501 }) |id| {
        try state.active.?.augments.append(id);
        NodeEffects.onAcquire(&state.active.?, .augment, id);
    }
    var notify = TestWire.SyncUpdateResultScNotify.init(a);
    defer notify.deinit();
    state.active.?.selected_augment_id = 330501;
    _ = try state.applyEffects(a, cfg, .acquire, .augment, &notify);
    try std.testing.expectEqual(@as(usize, 1), state.active.?.forge_count);
    const before_exp = state.active.?.exp;
    try std.testing.expectEqual(@as(usize, 0), try state.applyNodeStartEffects(a, cfg, &notify));
    try std.testing.expectEqual(before_exp, state.active.?.exp);
    try std.testing.expectEqual(@as(u32, 5), state.active.?.node_effects.supply.remaining);
    try std.testing.expectEqual(@as(usize, 1), state.active.?.forge_count);

    // A real new node grants only the bench-condition EXP; reaching 8 arms
    // Portal138 for later nodes, without paying its first twelve EXP here.
    try std.testing.expect(try state.advanceNode(a, cfg));
    _ = try state.applyNodeStartEffects(a, cfg, &notify);
    try std.testing.expectEqual(@as(u32, 8), state.active.?.level);
    try std.testing.expectEqual(@as(u32, 0), state.active.?.exp);
    try std.testing.expectEqual(@as(u32, 3), state.active.?.node_effects.experience_remaining);
    try std.testing.expectEqual(@as(u32, 4), state.active.?.node_effects.supply.remaining);
    try std.testing.expectEqual(@as(usize, 2), state.active.?.forge_count);
    try state.active.?.augments.append(103601);
    NodeEffects.onAcquire(&state.active.?, .augment, 103601);
    var formations = Formation{};
    defer formations.deinit();
    const saved = try Save.encode(a, &state, &formations, cfg);
    defer a.free(saved);
    try Save.decode(a, saved, &state, &formations, cfg);
    try std.testing.expectEqual(@as(u32, 3), state.active.?.node_effects.experience_remaining);
    try std.testing.expectEqual(@as(u32, 4), state.active.?.node_effects.supply.remaining);

    // Restored ownership converts both the ordinary three EXP and Portal138's
    // first twelve EXP into gold, while retaining each effect's normal counter.
    const before_gold = state.active.?.gold;
    try std.testing.expect(try state.advanceNode(a, cfg));
    _ = try state.applyNodeStartEffects(a, cfg, &notify);
    try std.testing.expectEqual(before_gold + 15, state.active.?.gold);
    try std.testing.expectEqual(@as(u32, 8), state.active.?.level);
    try std.testing.expectEqual(@as(u32, 0), state.active.?.exp);
    try std.testing.expectEqual(@as(u32, 2), state.active.?.node_effects.experience_remaining);
    try std.testing.expectEqual(@as(u32, 3), state.active.?.node_effects.supply.remaining);
    try std.testing.expectEqual(@as(usize, 3), state.active.?.forge_count);
    const payout = notify.sources.items[notify.sources.items.len - 1];
    try std.testing.expectEqual(@as(u32, 11), payout.source_kind);
    try std.testing.expectEqual(@as(u32, 138), payout.source_args.items[0]);
    try std.testing.expectEqual(@as(?u32, before_gold + 15), payout.updates.items[0].get_payload(.gold_total));
}

const LevelEffects = @import("GridFightLevelEffects.zig");

const Shop = @import("GridFightShop.zig");

fn roleRow(config: Config, id: u32) !Shop.Role {
    for (config.shop.?.roles.items) |row| if (row.role_id == id) return row;
    return error.MissingLevelTestRole;
}

fn ordinaryRole(config: Config, cost: u32) !Shop.Role {
    for (config.shop.?.roles.items) |row| {
        if (row.rarity == cost and config.shop.?.eligible(row, config.activity_module_id, &.{})) return row;
    }
    return error.MissingLevelTestRole;
}

fn acquire(state: *State, id: u32) !void {
    try state.active.?.augments.append(id);
    NodeEffects.onAcquire(&state.active.?, .augment, id);
}

fn bit(index: usize) u8 {
    return @as(u8, 1) << @as(u3, @intCast(index));
}

fn expectShelf(config: Config, shop: TestWire.ShopUpdate, level: u32) !void {
    try std.testing.expectEqual(@as(usize, 5), shop.goods.items.len);
    try std.testing.expect(shop.weights != null);
    const expected_weights = try config.shop.?.weights(level);
    for (shop.weights.?.entries.items, expected_weights) |entry, expected| try std.testing.expectEqual(expected, entry.weight);
    var prices: [5]u32 = undefined;
    for (shop.goods.items, 0..) |goods, index| {
        prices[index] = try config.shop.?.buyPrice(goods.get_payload(.role).?.role_id, goods.get_payload(.role).?.star);
        try std.testing.expectEqual(@as(u32, 1), goods.get_payload(.role).?.star);
        // Existing free-purchase credits affect display, never theft ranking.
        try std.testing.expectEqual(@as(u32, 0), goods.cost);
    }
    var expected_sold: u8 = 0;
    for (0..3) |_| {
        var best: ?usize = null;
        for (prices, 0..) |price, index| {
            if (expected_sold & bit(index) == 0 and (best == null or price > prices[best.?])) best = index;
        }
        expected_sold |= bit(best.?);
    }
    for (shop.goods.items, 0..) |goods, index| try std.testing.expectEqual(expected_sold & bit(index) != 0, goods.sold);
    try std.testing.expect(shop.is_locked);
    try std.testing.expectEqual(@as(u32, 3), shop.free_refresh_times);
}

test "GridFight level strategies pay every crossing once with free theft filtered two-star orbs and saved rollback anchors" {
    const a = std.testing.allocator;
    var config = try Config.load(a, "../resources/GridFightSeasonModule.json", "../resources/GridFightDivisionInfo.json");
    defer config.deinit();
    config.bootstrap.?.test_mode.enabled = false;
    config.bootstrap.?.orb.all_colors = false;
    var state = State{};
    defer state.deinit();
    try state.start(a, config, .{ .season_id = config.season_id, .division_id = config.division_id });
    state.active.?.level = 6;
    state.active.?.initial.player.level_limit = 10;
    state.active.?.exp = 0;
    state.active.?.gold = 100;
    const original_buy_cost = try state.buyExpCost();
    try acquire(&state, 300201);
    try acquire(&state, 301101);
    try std.testing.expectEqual(original_buy_cost - 1, try state.buyExpCost());
    try std.testing.expectEqual(@as(?u32, 6), state.active.?.level_effects.spy_level);
    try std.testing.expectEqual(@as(?u32, 6), state.active.?.level_effects.rising_level);
    var notify = TestWire.SyncUpdateResultScNotify.init(a);
    defer notify.deinit();
    _ = try state.applyEffects(a, config, .level_reached, null, &notify);
    try std.testing.expectEqual(@as(usize, 0), notify.sources.items.len);

    const initial_orbs = state.active.?.orbs.items.len;
    // Full benches preserve each award as a fixed role/star orb. Existing
    // maximum-star units cannot merge with these incoming one/two-star grants.
    const filler = try ordinaryRole(config, 1);
    const filler_star = state.active.?.role_rules.get(filler.role_id).?.max_star;
    for (0..9) |index| state.active.?.roles[index] = .{
        .uid = @intCast(100 + index),
        .role_id = filler.role_id,
        .star = filler_star,
        .pos_index = @intCast(14 + index),
    };
    state.active.?.role_count = 9;
    state.active.?.next_role_uid = 500;
    for (1..6) |cost| state.active.?.economy_effects.upgraded_role_ids[cost - 1] = (try ordinaryRole(config, @intCast(cost))).role_id;
    state.active.?.economy_effects.free_role_purchases = 2;
    state.active.?.shop_free_refreshes = 3;
    state.active.?.shop_locked = true;
    // Purchase-trigger strategies must not mistake stolen roles for purchases.
    try state.active.?.augments.appendSlice(&.{ 101201, 101202, 200201, 202201, 303901, 102201, 201201, 303101 });
    const economy_before = state.active.?.economy_effects;
    var exp: u32 = 0;
    for (6..10) |level| exp += config.progression.?.level(@intCast(level)).?.exp_to_next;
    try state.grantExperience(config, exp);
    try std.testing.expectEqual(@as(u32, 10), state.active.?.level);
    _ = try state.applyEffects(a, config, .level_reached, null, &notify);
    try std.testing.expectEqual(@as(u32, 104), state.active.?.gold);
    try std.testing.expectEqual(@as(usize, 8), notify.sources.items.len);
    try std.testing.expectEqual(initial_orbs + 16, state.active.?.orbs.items.len);
    try std.testing.expectEqual(@as(usize, 9), state.active.?.role_count);
    try std.testing.expectEqual(@as(u32, 3), state.active.?.shop_free_refreshes);
    try std.testing.expectEqualDeep(economy_before, state.active.?.economy_effects);
    try std.testing.expectEqual(@as(?u32, 10), state.active.?.level_effects.spy_level);
    try std.testing.expectEqual(@as(?u32, 10), state.active.?.level_effects.rising_level);
    var spy: usize = 0;
    var rising: usize = 0;
    for (notify.sources.items) |source| {
        try std.testing.expectEqual(@as(u32, 10), source.source_kind);
        try std.testing.expectEqual(@as(usize, 1), source.source_args.items.len);
        var orb_count: usize = 0;
        for (source.updates.items) |update| {
            if (update.get_payload_ptr(.add_orb)) |added| {
                orb_count += 1;
                const reward = for (state.active.?.orbs.items) |orb| {
                    if (orb.uid == added.uid) break orb.reward;
                } else return error.MissingLevelTestOrb;
                const row = try roleRow(config, reward.role_id);
                try std.testing.expect(config.shop.?.eligible(row, config.activity_module_id, &.{}));

                if (source.source_args.items[0] == 301101) {
                    try std.testing.expectEqual(([_]u32{ 3, 4, 5, 5 })[rising], row.rarity);
                    try std.testing.expectEqual(@as(u32, 2), reward.role_star);
                } else {
                    try std.testing.expect(std.mem.indexOfScalar(u32, &state.active.?.economy_effects.upgraded_role_ids, reward.role_id) == null);
                    try std.testing.expectEqual(@as(u32, 1), reward.role_star);
                }
            }
            if (update.get_payload(.shop)) |shop| try expectShelf(config, shop, @intCast(7 + spy));
        }
        if (source.source_args.items[0] == 300201) {
            try std.testing.expectEqual(@as(usize, 3), orb_count);
            spy += 1;
        } else {
            try std.testing.expectEqual(@as(u32, 301101), source.source_args.items[0]);
            try std.testing.expectEqual(@as(usize, 1), orb_count);
            rising += 1;
        }
    }
    try std.testing.expectEqual(@as(usize, 4), spy);
    try std.testing.expectEqual(@as(usize, 4), rising);

    var formations = Formation{};
    defer formations.deinit();
    const saved = try Save.encode(a, &state, &formations, config);
    defer a.free(saved);
    try Save.decode(a, saved, &state, &formations, config);
    _ = try state.applyEffects(a, config, .level_reached, null, &notify);
    try std.testing.expectEqual(@as(usize, 8), notify.sources.items.len);
    try std.testing.expectEqual(@as(u32, 104), state.active.?.gold);
    try std.testing.expectEqual(@as(?u32, 10), state.active.?.level_effects.spy_level);
    try std.testing.expectEqual(@as(?u32, 10), state.active.?.level_effects.rising_level);

    // A missing eligible4-cost makes rising fail after spy has granted. The
    // same deep Active snapshot used by callers restores shelves, orbs and both
    // scalar anchors; no source from a failed transaction is retained.
    var pool = config.shop.?;
    pool.roles = std.ArrayList(Shop.Role).init(a);
    defer pool.roles.deinit();
    for (config.shop.?.roles.items) |row| if (row.rarity == 1 or row.rarity == 5) try pool.roles.append(row);
    var incomplete = config;
    incomplete.shop = pool;
    state.active.?.level = 7;
    LevelEffects.onAcquire(&state.active.?, 300201);
    LevelEffects.onAcquire(&state.active.?, 301101);
    state.active.?.level = 8;
    const before_orbs = state.active.?.orbs.items.len;
    const before_offers = state.active.?.shop_offers;
    const before_sold = state.active.?.shop_sold;
    var previous = try state.snapshotActive();
    defer State.discardActive(&previous);
    var failed = TestWire.SyncUpdateResultScNotify.init(a);
    defer failed.deinit();
    try std.testing.expectError(error.MissingGridFightShopCandidates, LevelEffects.checkpoint(&state, a, incomplete, &failed));
    state.restoreActive(&previous);
    try std.testing.expectEqual(before_orbs, state.active.?.orbs.items.len);
    try std.testing.expectEqualDeep(before_offers, state.active.?.shop_offers);
    try std.testing.expectEqual(before_sold, state.active.?.shop_sold);
    try std.testing.expectEqual(@as(?u32, 7), state.active.?.level_effects.spy_level);
    try std.testing.expectEqual(@as(?u32, 7), state.active.?.level_effects.rising_level);
    try std.testing.expect(state.active.?.shop_locked);

    // Old saves have no cursors. Restoring their current ownership establishes
    // an anchor now, without manufacturing earlier level rewards.
    state.active.?.level_effects = .{};
    var legacy = TestWire.SyncUpdateResultScNotify.init(a);
    defer legacy.deinit();
    try LevelEffects.checkpoint(&state, a, config, &legacy);
    try std.testing.expectEqual(@as(usize, 0), legacy.sources.items.len);
    try std.testing.expectEqual(@as(?u32, 8), state.active.?.level_effects.spy_level);
    try std.testing.expectEqual(@as(?u32, 8), state.active.?.level_effects.rising_level);
}

const Temporary = @import("GridFightTemporaryEffects.zig");

fn temporaryAcquire(state: *State, a: std.mem.Allocator, cfg: Config, id: u32, notify: *TestWire.SyncUpdateResultScNotify) !void {
    // Supply the selected candidate while keeping the real ownership/acquire path.
    const current = &state.active.?;
    current.augment_required = true;
    current.augment_choices = .{ id, id, id };
    current.augment_choice_count = 1;
    current.selected_augment_id = null;
    try std.testing.expectEqual(id, try state.selectAugment(.{
        .action_id = current.action_base + 2,
        .payload = .{ .select_augment = .{ .augment_id = id } },
    }));
    _ = try state.applyAcquisitionEffects(a, cfg, .augment, id, notify);
}

fn roundBegin(state: *State, a: std.mem.Allocator, cfg: Config, notify: *TestWire.SyncUpdateResultScNotify) !usize {
    const current = &state.active.?;
    // Unrelated choices on later authored strategy nodes are outside this fixture.
    if (current.augment_required and current.selected_augment_id == null) current.selected_augment_id = current.augment_choices[0];
    const request = TestWire.HandlePendingActionCsReq{ .action_id = current.action_base + 3, .payload = .{ .round_begin = .{} } };
    // Match the production handler's duplicate guard before invoking effect hooks.
    if (state.repeatedAction(request)) return 0;
    try state.handleStage(request);
    return state.applyNodeStartEffects(a, cfg, notify);
}

fn consumableCount(state: *const State, id: u32) u32 {
    var count: u32 = 0;
    for (state.active.?.consumables.items) |item| if (item.item_id == id) {
        count += item.count;
    };
    return count;
}

fn boxCount(state: *const State, id: u32) usize {
    var count: usize = 0;
    for (state.active.?.forges[0..state.active.?.forge_count]) |item| if (item.forge_id == id) {
        count += 1;
    };
    return count;
}

fn roundTrip(a: std.mem.Allocator, state: *State, cfg: Config, formations: *Formation) !void {
    const saved = try Save.encode(a, state, formations, cfg);
    defer a.free(saved);
    try Save.decode(a, saved, state, formations, cfg);
}

test "GridFight temporary contracts mature once after accepted nodes and survive save and chapter shortcuts" {
    const a = std.testing.allocator;
    var cfg = try Config.load(a, "../resources/GridFightSeasonModule.json", "../resources/GridFightDivisionInfo.json");
    defer cfg.deinit();
    cfg.bootstrap.?.test_mode.enabled = false;
    cfg.bootstrap.?.orb.all_colors = false;
    var state = State{};
    defer state.deinit();
    try state.start(a, cfg, .{ .season_id = cfg.season_id, .division_id = cfg.division_id });
    state.active.?.selected_portal_id = 101;

    // Acquire immediately before an actual empty Supply checkpoint. Advancing
    // across it must remain one accepted node, rather than two delay ticks.
    const lifecycle = &cfg.lifecycle.?;
    const before_supply = for (lifecycle.routes.value) |route| {
        if (route.ID != state.active.?.initial.node.route_id or route.ChapterID != 1) continue;
        const next = lifecycle.next(route.ID, route.ChapterID, route.SectionID) orelse continue;
        if (next.ChapterID == 1 and std.mem.eql(u8, (try lifecycle.node(next)).NodeType, "Supply")) break route;
    } else return error.MissingSupplyFixture;
    const supply = lifecycle.next(before_supply.ID, before_supply.ChapterID, before_supply.SectionID).?;
    state.active.?.initial.node.chapter_id = before_supply.ChapterID;
    state.active.?.initial.node.section_id = before_supply.SectionID;
    state.active.?.initial.node.stage_id = (try lifecycle.node(before_supply)).StageID;

    // A previously owned projector stacks with the eight contract projectors;
    // a separate delayed group also has to expire. Other consumables stay owned.
    const old_projector = try state.addConsumable(cfg, 350105);
    try state.active.?.consumables.append(.{ .item_id = 350105, .group_id = 4000, .count = 2, .delay_round = 2 });
    _ = try state.addConsumable(cfg, 350106);
    const role_id = for (state.active.?.role_rules.entries.items) |entry| {
        if (entry.ordinary_pool and entry.rarity <= 3) break entry.role_id;
    } else return error.MissingCopyRoleFixture;
    const role = try state.addRole(role_id, 1);

    var notify = TestWire.SyncUpdateResultScNotify.init(a);
    defer notify.deinit();
    try temporaryAcquire(&state, a, cfg, 102001, &notify);
    try temporaryAcquire(&state, a, cfg, 301901, &notify);
    try temporaryAcquire(&state, a, cfg, 330901, &notify);
    try std.testing.expectEqual(@as(u32, 11), consumableCount(&state, 350105));
    try std.testing.expectEqual(@as(usize, 1), boxCount(&state, 99991));
    var used = TestWire.UpdateSource.init(a);
    defer used.deinit();
    try cfg.consumables.?.apply(&state, a, cfg, .{
        .item_id = 350105,
        .group_id = old_projector.group_id,
        .target = .{ .payload = .{ .copy = .{ .role_uid = role.role.uid } } },
    }, &used);
    try std.testing.expectEqual(@as(u32, 10), consumableCount(&state, 350105));
    const copied_roles = state.active.?.role_count;

    var buy = std.ArrayList(u32).init(a);
    defer buy.deinit();
    try buy.append(0);
    state.active.?.shop_free_refreshes = 2;
    const initial_gold = state.active.?.gold;
    try std.testing.expect(Temporary.shopLocked(state.active.?));
    try std.testing.expectError(error.GridFightShopLocked, state.buyGoods(buy.items, .player));
    try std.testing.expectError(error.GridFightShopLocked, state.refreshShop(cfg));
    try std.testing.expectEqual(@as(u32, 2), state.active.?.shop_free_refreshes);
    try std.testing.expectEqual(initial_gold, state.active.?.gold);

    // The acquisition-node RoundBegin pays nothing and does not expire items.
    try std.testing.expectEqual(@as(usize, 0), try roundBegin(&state, a, cfg, &notify));
    try std.testing.expectEqual(@as(u32, 3), state.active.?.temporary_effects.shop_lock_remaining_nodes);
    try std.testing.expectEqual(@as(u32, 10), consumableCount(&state, 350105));
    try std.testing.expectEqual(@as(usize, 1), boxCount(&state, 99991));
    var formations = Formation{};
    defer formations.deinit();
    try roundTrip(a, &state, cfg, &formations);
    try std.testing.expect(state.active.?.temporary_effects.projector_expiry_pending);
    try std.testing.expectEqual(@as(u32, 3), state.active.?.temporary_effects.shop_lock_remaining_nodes);
    const before_repeat = notify.sources.items.len;
    try std.testing.expectEqual(@as(usize, 0), try roundBegin(&state, a, cfg, &notify));
    try std.testing.expectEqual(before_repeat, notify.sources.items.len);

    const acquired_action = state.active.?.action_base;
    try std.testing.expect(try state.advanceNode(a, cfg));
    try std.testing.expectEqual(acquired_action + 4, state.active.?.action_base);
    try std.testing.expectEqual(supply.SectionID, state.active.?.completed_section_id);
    try std.testing.expect(state.active.?.initial.node.section_id > supply.SectionID);
    const expiry_start = notify.sources.items.len;
    _ = try roundBegin(&state, a, cfg, &notify);
    try std.testing.expectEqual(@as(u32, 2), state.active.?.temporary_effects.shop_lock_remaining_nodes);
    try std.testing.expect(!state.active.?.temporary_effects.projector_expiry_pending);
    try std.testing.expectEqual(@as(u32, 0), consumableCount(&state, 350105));
    try std.testing.expectEqual(@as(u32, 1), consumableCount(&state, 350106));
    try std.testing.expectEqual(copied_roles, state.active.?.role_count);
    var expired_groups: usize = 0;
    var expired_count: i32 = 0;
    for (notify.sources.items[expiry_start..]) |source| {
        try std.testing.expectEqual(@as(u32, 10), source.source_kind);
        try std.testing.expectEqual(@as(u32, 301901), source.source_args.items[0]);
        for (source.updates.items) |update| if (update.get_payload(.items)) |items| {
            for (items.consumables.items) |delta| {
                try std.testing.expectEqual(@as(u32, 350105), delta.item_id);
                try std.testing.expectEqual(@as(u32, 0), delta.count);
                try std.testing.expect(delta.change < 0);
                expired_groups += 1;
                expired_count += delta.change;
            }
        };
    }
    try std.testing.expectEqual(@as(usize, 2), expired_groups);
    try std.testing.expectEqual(@as(i32, -10), expired_count);
    try std.testing.expectEqual(@as(usize, 0), try roundBegin(&state, a, cfg, &notify));
    try std.testing.expectEqual(@as(u32, 2), state.active.?.temporary_effects.shop_lock_remaining_nodes);
    try std.testing.expectError(error.GridFightShopLocked, state.refreshShop(cfg));

    try std.testing.expect(try state.advanceNode(a, cfg));
    _ = try roundBegin(&state, a, cfg, &notify);
    try std.testing.expectEqual(@as(u32, 1), state.active.?.temporary_effects.shop_lock_remaining_nodes);
    try std.testing.expectError(error.GridFightShopLocked, state.buyGoods(buy.items, .player));
    try std.testing.expectEqual(initial_gold, state.active.?.gold);
    try std.testing.expect(try state.advanceNode(a, cfg));
    _ = try roundBegin(&state, a, cfg, &notify);
    try std.testing.expect(!Temporary.shopLocked(state.active.?));
    try std.testing.expectEqual(initial_gold + 20, state.active.?.gold);
    const payout = notify.sources.items[notify.sources.items.len - 1];
    try std.testing.expectEqual(@as(u32, 10), payout.source_kind);
    try std.testing.expectEqual(@as(u32, 102001), payout.source_args.items[0]);
    try std.testing.expectEqual(@as(?u32, initial_gold + 20), payout.updates.items[0].get_payload(.gold_total));
    try std.testing.expectEqual(@as(usize, 0), try roundBegin(&state, a, cfg, &notify));
    try std.testing.expectEqual(initial_gold + 20, state.active.?.gold);
    try state.refreshShop(cfg);
    try std.testing.expectEqual(@as(u32, 1), state.active.?.shop_free_refreshes);
    _ = try state.buyGoods(buy.items, .player);

    // Expiry is one-shot: a later independently obtained projector is retained.
    _ = try state.addConsumable(cfg, 350105);
    const after_purchase_gold = state.active.?.gold;
    try std.testing.expect(try state.advanceNode(a, cfg));
    _ = try roundBegin(&state, a, cfg, &notify);
    try std.testing.expectEqual(after_purchase_gold, state.active.?.gold);
    try std.testing.expectEqual(@as(u32, 1), consumableCount(&state, 350105));
    try std.testing.expectEqual(@as(usize, 1), boxCount(&state, 99991));

    // Continuous chapter testing skips to a real authored augment node. The
    // chapter reward still fires once there, including after a saved chapter.
    state.active.?.initial.test_continuous_chapters = true;
    state.active.?.preparation_ready = true;
    try std.testing.expect(try state.advanceTestChapter(cfg));
    _ = try roundBegin(&state, a, cfg, &notify);
    try std.testing.expectEqual(@as(u32, 2), state.active.?.temporary_effects.learning_rewarded_chapter);
    try std.testing.expectEqual(@as(usize, 2), boxCount(&state, 99991));
    try roundTrip(a, &state, cfg, &formations);
    _ = try roundBegin(&state, a, cfg, &notify);
    try std.testing.expectEqual(@as(usize, 2), boxCount(&state, 99991));
    state.active.?.preparation_ready = true;
    try std.testing.expect(try state.advanceTestChapter(cfg));
    _ = try roundBegin(&state, a, cfg, &notify);
    try std.testing.expectEqual(@as(u32, 3), state.active.?.temporary_effects.learning_rewarded_chapter);
    try std.testing.expectEqual(@as(usize, 3), boxCount(&state, 99991));
    const chapter_payout = notify.sources.items[notify.sources.items.len - 1];
    try std.testing.expectEqual(@as(u32, 10), chapter_payout.source_kind);
    try std.testing.expectEqual(@as(u32, 330901), chapter_payout.source_args.items[0]);
    _ = try roundBegin(&state, a, cfg, &notify);
    try std.testing.expectEqual(@as(usize, 3), boxCount(&state, 99991));
}

test "GridFight trait rewards retain Break tiers and pay the frozen battle milestone with saved mentor node growth" {
    const a = std.testing.allocator;
    var cfg = try Config.load(a, "../resources/GridFightSeasonModule.json", "../resources/GridFightDivisionInfo.json");
    defer cfg.deinit();
    cfg.bootstrap.?.test_mode.enabled = false;
    cfg.bootstrap.?.orb.all_colors = false;
    cfg.bootstrap.?.normal.section_id = 1;
    var state = State{};
    defer state.deinit();
    try state.start(a, cfg, .{ .season_id = cfg.season_id, .division_id = cfg.division_id });
    state.active.?.selected_portal_id = 142;
    state.active.?.role_count = 0;
    state.active.?.role_max_num = 13;
    state.active.?.equipment.clearRetainingCapacity();
    for (cfg.battle_traits.?.roles.value) |entry| {
        if (std.mem.indexOfScalar(u32, entry.TraitList, 2002) == null) continue;
        const index = state.active.?.role_count;
        if (index == 9) break;
        state.active.?.roles[index] = .{
            .uid = @intCast(300 + index),
            .role_id = entry.ID,
            .star = 1,
            .pos_index = @intCast(14 + index),
        };
        state.active.?.role_count += 1;
    }
    try std.testing.expectEqual(@as(usize, 9), state.active.?.role_count);
    var notify = TestWire.SyncUpdateResultScNotify.init(a);
    defer notify.deinit();
    for ([_]usize{ 2, 4, 9 }, [_]usize{ 1, 2, 4 }) |deployed, equipment_count| {
        var positions = TestWire.UpdatePosCsReq.init(a);
        defer positions.deinit();
        for (state.active.?.roles[0..state.active.?.role_count], 0..) |role, index| {
            try positions.positions.append(.{ .uid = role.uid, .pos_index = @intCast(if (index < deployed) index + 1 else 14 + index) });
        }
        try state.updatePositions(positions);
        _ = try @import("GridFightTraitEffects.zig").flushBreakRewards(&state, a, cfg, &notify);
        try std.testing.expectEqual(equipment_count, state.active.?.equipment.items.len);
        const source = notify.sources.items[notify.sources.items.len - 1];
        try std.testing.expectEqual(@as(u32, 11), source.source_kind);
        try std.testing.expectEqualSlices(u32, &.{142}, source.source_args.items);
    }
    for (state.active.?.equipment.items) |item| try std.testing.expectEqual(@as(u32, 350207), item.info.item_id);
    var formations = Formation{};
    defer formations.deinit();
    const saved_tiers = try Save.encode(a, &state, &formations, cfg);
    defer a.free(saved_tiers);
    try Save.decode(a, saved_tiers, &state, &formations, cfg);
    try std.testing.expectEqual(@as(u4, 0xf), state.active.?.portal_effects.break_tiers_rewarded);
    try std.testing.expectEqual(@as(usize, 0), try @import("GridFightTraitEffects.zig").flushBreakRewards(&state, a, cfg, &notify));
    try state.active.?.augments.append(200901);

    const Scene = @import("protocol").client.cur_battle;
    const Grid = @import("protocol").client.grid_fight_battle;
    var battle = Scene.SceneBattleInfo.init(a);
    defer battle.deinit();
    battle.grid_fight_data = Grid.GridFightInfo.init(a);
    const Trait = std.meta.Child(@TypeOf(battle.grid_fight_data.?.traits.items));
    // Seven active identities, one duplicate and one inactive row are insufficient.
    for (0..9) |index| {
        var trait = Trait.init(a);
        trait.team_trait_id = @intCast(if (index == 7) 2000 else 2000 + index);
        trait.active_layer = if (index == 8) 0 else 1;
        try battle.grid_fight_data.?.traits.append(trait);
    }
    const stage_id = state.active.?.initial.node.stage_id;
    state.commitBattle(a, try battle.encode(a), 1, stage_id);
    _ = try NodeEffects.onBattleEnd(&state, a, cfg, false, &notify);
    try std.testing.expectEqual(@as(?u32, null), state.active.?.node_effects.trait_milestone_action_base);
    var eighth = Trait.init(a);
    eighth.team_trait_id = 3001; // An activated independent trait also counts.
    eighth.active_layer = 1;
    try battle.grid_fight_data.?.traits.append(eighth);
    state.commitBattle(a, try battle.encode(a), 1, stage_id);
    _ = try NodeEffects.onBattleEnd(&state, a, cfg, false, &notify);
    try std.testing.expectEqual(@as(?u32, state.active.?.action_base), state.active.?.node_effects.trait_milestone_action_base);
    const before = state.active.?.equipment.items.len;
    _ = try NodeEffects.onNodeStart(&state, a, cfg, &notify);
    try std.testing.expectEqual(before, state.active.?.equipment.items.len);
    const saved_milestone = try Save.encode(a, &state, &formations, cfg);
    defer a.free(saved_milestone);
    try Save.decode(a, saved_milestone, &state, &formations, cfg);
    try state.recordBattleResult(1, stage_id, 2);
    try std.testing.expect(try state.advanceNode(a, cfg));
    _ = try NodeEffects.onNodeStart(&state, a, cfg, &notify);
    try std.testing.expectEqual(before + 5, state.active.?.equipment.items.len);
    for (state.active.?.equipment.items[before..]) |item| {
        try std.testing.expectEqualStrings("Emblem", (try state.active.?.equipment_rules.equipment(item.info.item_id)).EquipCategory);
    }
    try std.testing.expect(state.active.?.node_effects.trait_milestone_rewarded);
    _ = try NodeEffects.onNodeStart(&state, a, cfg, &notify);
    _ = try NodeEffects.onBattleEnd(&state, a, cfg, true, &notify);
    try std.testing.expectEqual(before + 5, state.active.?.equipment.items.len);
    try std.testing.expectEqual(@as(?u32, null), state.active.?.node_effects.trait_milestone_action_base);

    // Mentor growth preserves an existing saved total and only counts later
    // node entries with both actors deployed, including Jing Yuan's variants.
    state.active.?.selected_portal_id = 101;
    state.active.?.equipment.clearRetainingCapacity();
    state.active.?.roles[0] = .{ .uid = 2000, .role_id = 1209, .star = 1, .pos_index = 5 };
    state.active.?.roles[1] = .{ .uid = 2001, .role_id = 12041, .star = 1, .pos_index = 1 };
    state.active.?.role_count = 2;
    const mentor_key = "Augment352702_SavedValue01";
    try GlobalValues.setValue(&state.active.?.global_values, mentor_key, 7);
    try acquire(&state, 352702);
    const acquired_action = state.active.?.action_base;
    _ = try NodeEffects.onNodeStart(&state, a, cfg, &notify);
    try std.testing.expectEqual(@as(u32, 7), GlobalValues.getValue(state.active.?.global_values.items, mentor_key));
    try roundTrip(a, &state, cfg, &formations);
    try std.testing.expectEqual(@as(?u32, acquired_action), state.active.?.node_effects.mentor_acquired_action_base);

    try std.testing.expect(try state.advanceNode(a, cfg));
    state.active.?.roles[1].pos_index = 14;
    _ = try NodeEffects.onNodeStart(&state, a, cfg, &notify);
    try std.testing.expectEqual(@as(u32, 7), GlobalValues.getValue(state.active.?.global_values.items, mentor_key));
    state.active.?.roles[1].pos_index = 1;
    _ = try NodeEffects.onNodeStart(&state, a, cfg, &notify);
    try std.testing.expectEqual(@as(u32, 7), GlobalValues.getValue(state.active.?.global_values.items, mentor_key));
    try std.testing.expect(try state.advanceNode(a, cfg));
    state.active.?.roles[0].pos_index = 15;
    _ = try NodeEffects.onNodeStart(&state, a, cfg, &notify);
    try std.testing.expectEqual(@as(u32, 7), GlobalValues.getValue(state.active.?.global_values.items, mentor_key));

    state.active.?.roles[0].pos_index = 5;
    var expected: u32 = 7;
    for ([_]u32{ 1204, 12041, 12042 }) |jingyuan_id| {
        state.active.?.roles[1].role_id = jingyuan_id;
        try std.testing.expect(try state.advanceNode(a, cfg));
        _ = try NodeEffects.onNodeStart(&state, a, cfg, &notify);
        expected += 1;
        try std.testing.expectEqual(expected, GlobalValues.getValue(state.active.?.global_values.items, mentor_key));
        if (jingyuan_id == 1204) {
            const counted_action = state.active.?.action_base;
            try roundTrip(a, &state, cfg, &formations);
            try std.testing.expectEqual(@as(?u32, counted_action), state.active.?.node_effects.mentor_checked_action_base);
        }
        _ = try NodeEffects.onNodeStart(&state, a, cfg, &notify);
        try std.testing.expectEqual(expected, GlobalValues.getValue(state.active.?.global_values.items, mentor_key));
    }
}

test "GridFight diamond growth persists per actor through recipe gear removal merge save and battle projection" {
    const a = std.testing.allocator;
    var cfg = try Config.load(a, "../resources/GridFightSeasonModule.json", "../resources/GridFightDivisionInfo.json");
    defer cfg.deinit();
    cfg.bootstrap.?.test_mode.enabled = false;
    cfg.bootstrap.?.orb.all_colors = false;
    var state = State{};
    defer state.deinit();
    try state.start(a, cfg, .{ .season_id = cfg.season_id, .division_id = cfg.division_id });
    state.active.?.selected_portal_id = 109;
    var notify = TestWire.SyncUpdateResultScNotify.init(a);
    defer notify.deinit();
    _ = try state.acquireOwnedAugment(a, cfg, 251601, false, &notify);
    const actor = try state.addRole(1001, 1);
    const diamond = for (state.active.?.equipment.items) |item| {
        if (item.info.item_id == 350601) break item.info;
    } else return error.MissingDiamond;
    const crown = try state.addEquipment(350701, 1);
    const ordinary = try state.addEquipment(350201, 1);
    for ([_]u32{ diamond.uid, crown.uid, ordinary.uid }) |uid| {
        _ = try state.dressEquipment(.{ .role_uid = actor.role.uid, .equipment_uid = uid });
    }
    _ = try state.addEquipment(350601, 1); // Bag-only diamond cannot grow this actor.
    try std.testing.expect(cfg.equipment_rules.?.containsIngredient(350701, 350601));
    try std.testing.expect(!cfg.equipment_rules.?.containsIngredient(350201, 350601));
    var formations = Formation{};
    defer formations.deinit();
    for (0..3) |node| {
        if (node != 0) try std.testing.expect(try state.advanceNode(a, cfg));
        const current = &state.active.?;
        if (current.augment_required and current.selected_augment_id == null) current.selected_augment_id = current.augment_choices[0];
        const begin = TestWire.HandlePendingActionCsReq{ .action_id = current.action_base + 3, .payload = .{ .round_begin = .{} } };
        try state.handleStage(begin);
        _ = try state.applyNodeStartEffects(a, cfg, &notify);
        _ = try state.applyEffects(a, cfg, .round_begin, null, &notify);
        const expected: u32 = switch (node) {
            0 => 0,
            1 => 60,
            else => 90,
        };
        const owned = for (state.active.?.roles[0..state.active.?.role_count]) |role| {
            if (role.uid == actor.role.uid) break role;
        } else return error.MissingGrowthActor;
        try std.testing.expectEqual(expected, owned.permanent_damage);
        try std.testing.expect(state.repeatedAction(begin));
        if (node == 1) {
            const saved = try Save.encode(a, &state, &formations, cfg);
            defer a.free(saved);
            try Save.decode(a, saved, &state, &formations, cfg);
            try std.testing.expect(state.repeatedAction(begin));
            // Removing one recipe item stops future gain, never prior growth.
            for (state.active.?.equipment.items) |*item| if (item.info.uid == crown.uid) {
                item.role_uid = 0;
            };
        }
    }
    const Properties = @import("GridFightProperties.zig");
    const prep = try Properties.preparation(a, &state.active.?, cfg.activity_module_id);
    try std.testing.expectEqual(@as(u32, 90), prep.get(actor.role.uid).damage);
    for (state.active.?.roles[0..state.active.?.role_count]) |*role| if (role.uid == actor.role.uid) {
        role.pos_index = 1;
    };
    const BattleWire = @import("protocol").client.grid_fight_battle;
    var projected = BattleWire.RoleData.init(a);
    defer projected.deinit();
    projected.uid = actor.role.uid;
    projected.role_id = 1001;
    projected.pos_index = 1;
    projected.star = 1;
    try Properties.appendBattle(&state.active.?, &.{}, @as(*[1]BattleWire.RoleData, &projected)[0..], try Properties.hertaValue(&state.active.?));
    const damage = for (projected.properties.items) |value| {
        if (value.key == 1014) break value.value;
    } else 0;
    try std.testing.expectEqual(@as(u32, 90), damage);
    const second = try state.addRole(1001, 1);
    for (state.active.?.roles[0..state.active.?.role_count]) |*role| if (role.uid == second.role.uid) {
        role.permanent_damage = 150;
    };
    const merged = try state.addRole(1001, 1);
    try std.testing.expectEqual(@as(u32, 2), merged.role.star);
    try std.testing.expectEqual(actor.role.uid, merged.role.uid);
    try std.testing.expectEqual(@as(u32, 150), merged.role.permanent_damage);
}
