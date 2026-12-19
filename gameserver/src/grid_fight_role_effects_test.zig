const std = @import("std");
const TestWire = @import("protocol").client.grid_fight;
const Config = @import("GridFightConfig.zig");
const State = @import("GridFightState.zig");
const Effects = @import("GridFightRoleEffects.zig");
const Shop = @import("GridFightShop.zig");

fn shopRow(config: Config, id: u32) !Shop.Role {
    for (config.shop.?.roles.items) |row| if (row.role_id == id) return row;
    return error.MissingFixtureRole;
}

fn owned(state: *const State, uid: u32) !State.Role {
    for (state.active.?.roles[0..state.active.?.role_count]) |role| if (role.uid == uid) return role;
    return error.MissingFixtureRole;
}

fn attach(state: *State, id: u32, uid: u32) !u32 {
    const item = try state.addEquipment(id, 0);
    state.active.?.equipment.items[state.active.?.equipment.items.len - 1].role_uid = uid;
    return item.uid;
}

fn equipmentOwner(state: *const State, uid: u32) !u32 {
    for (state.active.?.equipment.items) |item| if (item.info.uid == uid) return item.role_uid;
    return error.MissingFixtureEquipment;
}

test "GridFight role replacements freeze identities before merges and retain positions stars and gear" {
    const a = std.testing.allocator;
    var config = try Config.load(a, "../resources/GridFightSeasonModule.json", "../resources/GridFightDivisionInfo.json");
    defer config.deinit();
    config.bootstrap.?.test_mode.enabled = false;
    config.bootstrap.?.orb.all_colors = false;
    var state = State{};
    defer state.deinit();
    try state.start(a, config, .{ .season_id = config.season_id, .division_id = config.division_id });
    try state.active.?.unlocked_experts.appendSlice(&.{ 1106, 1003, 1201 });
    const plain = for (state.active.?.equipment_rules.equipment_rows.value) |row| {
        if (row.DressRule.len == 0 and !std.mem.eql(u8, row.EquipType, "Implants")) break row.ID;
    } else return error.MissingFixtureEquipment;

    // A one-candidate pool makes the production sampler deterministic while
    // retaining real season/module rules and the actual equipment migration.
    var pool = config.shop.?;
    pool.roles = std.ArrayList(Shop.Role).init(a);
    defer pool.roles.deinit();
    try pool.roles.append(try shopRow(config, 1106)); // 2-cost, no trait1001.
    try pool.roles.append(try shopRow(config, 1003)); // 3-cost, has trait1001.
    const five_source = for (config.shop.?.roles.items) |row| {
        if (row.rarity == 5 and config.shop.?.eligible(row, config.activity_module_id, &.{})) break row.role_id;
    } else return error.MissingFixtureRole;
    const five_target = for (config.shop.?.roles.items) |row| {
        if (row.rarity == 5 and row.role_id != five_source and config.shop.?.eligible(row, config.activity_module_id, &.{})) break row;
    } else return error.MissingFixtureRole;
    try pool.roles.append(five_target);
    var transform_config = config;
    transform_config.shop = pool;

    // Processing101 immediately would consume target102 before it can become
    // 3-cost. Replacing all IDs first instead merges101/104/106, then105/107.
    const fixture = [_]State.Role{
        .{ .uid = 101, .role_id = 1001, .star = 1, .pos_index = 1 },
        .{ .uid = 102, .role_id = 1106, .star = 1, .pos_index = 2 },
        .{ .uid = 104, .role_id = 1106, .star = 1, .pos_index = 14 },
        .{ .uid = 105, .role_id = 1106, .star = 2, .pos_index = 15 },
        .{ .uid = 106, .role_id = 1001, .star = 1, .pos_index = 3 },
        .{ .uid = 107, .role_id = 1106, .star = 2, .pos_index = 16 },
        .{ .uid = 108, .role_id = 1106, .star = 4, .pos_index = 13 },
        .{ .uid = 109, .role_id = five_source, .star = 2, .pos_index = 4 },
    };
    state.active.?.equipment.clearRetainingCapacity();
    @memcpy(state.active.?.roles[0..fixture.len], &fixture);
    state.active.?.role_count = fixture.len;
    state.active.?.next_role_uid = 500;
    const survivor_item = try attach(&state, plain, 101);
    const donor_item = try attach(&state, plain, 104);
    _ = try attach(&state, plain, 105);
    _ = try attach(&state, plain, 107);
    const invalid_emblem = try attach(&state, 35051001, 102);
    var source = TestWire.UpdateSource.init(a);
    defer source.deinit();
    var prng = std.Random.DefaultPrng.init(721);
    try std.testing.expectEqual(@as(usize, 4), try Effects.promoteDeployed(&state, a, transform_config, prng.random(), &source));
    try std.testing.expectEqual(@as(usize, 4), state.active.?.role_count);
    const promoted = try owned(&state, 101);
    try std.testing.expectEqual(@as(u32, 1106), promoted.role_id);
    try std.testing.expectEqual(@as(u32, 3), promoted.star);
    try std.testing.expectEqual(@as(u32, 1), promoted.pos_index);
    try std.testing.expectEqual(@as(u32, 1003), (try owned(&state, 102)).role_id);
    try std.testing.expectEqual(@as(u32, 1), (try owned(&state, 102)).star);
    try std.testing.expectEqual(@as(u32, 1106), (try owned(&state, 108)).role_id);
    try std.testing.expectEqual(@as(u32, 4), (try owned(&state, 108)).star);
    try std.testing.expectEqual(@as(u32, 13), (try owned(&state, 108)).pos_index);
    try std.testing.expectEqual(five_target.role_id, (try owned(&state, 109)).role_id);
    try std.testing.expectEqual(@as(u32, 2), (try owned(&state, 109)).star);
    try std.testing.expectEqual(@as(u32, 500), state.active.?.next_role_uid);
    try std.testing.expectEqual(@as(usize, 5), state.active.?.equipment.items.len);
    try std.testing.expectEqual(@as(u32, 101), try equipmentOwner(&state, survivor_item));
    try std.testing.expectEqual(@as(u32, 101), try equipmentOwner(&state, donor_item));
    try std.testing.expectEqual(@as(u32, 0), try equipmentOwner(&state, invalid_emblem));
    var equipped_count: usize = 0;
    var bag_count: usize = 0;
    for (state.active.?.equipment.items) |item| {
        if (item.role_uid == 101) equipped_count += 1;
        if (item.role_uid == 0) bag_count += 1;
    }
    try std.testing.expectEqual(@as(usize, 3), equipped_count);
    try std.testing.expectEqual(@as(usize, 2), bag_count);
    var remove_count: usize = 0;
    var update_count: usize = 0;
    for (source.updates.items) |update| {
        if (update.get_payload_ptr(.remove_role_uid) != 0) remove_count += 1;
        if (update.get_payload_ptr(.update_role)) |role| {
            update_count += 1;
            if (role.uid == 101) {
                try std.testing.expectEqual(@as(u32, 3), role.star);
                try std.testing.expectEqual(@as(usize, 3), role.equipment_uids.items.len);
            }
        }
        try std.testing.expect(update.get_payload(.remove_role_uid) != 0 or update.get_payload(.update_role) != null);
    }
    try std.testing.expectEqual(@as(usize, 4), remove_count);
    try std.testing.expectEqual(@as(usize, 3), update_count);

    // Fixed positions20..22 are the targets even when19/18 or deployed roles
    // remain occupied. The equipped rightmost survivor keeps its UID/position.
    try state.start(a, config, .{ .season_id = config.season_id, .division_id = config.division_id });
    try state.active.?.unlocked_experts.appendSlice(&.{ 1106, 1003, 1201 });
    state.active.?.equipment.clearRetainingCapacity();
    const bench_fixture = [_]State.Role{
        .{ .uid = 201, .role_id = 1001, .star = 2, .pos_index = 20 },
        .{ .uid = 202, .role_id = 1009, .star = 2, .pos_index = 21 },
        .{ .uid = 203, .role_id = 1013, .star = 2, .pos_index = 22 },
        .{ .uid = 204, .role_id = 1001, .star = 2, .pos_index = 19 },
        .{ .uid = 205, .role_id = 1106, .star = 3, .pos_index = 18 },
        .{ .uid = 206, .role_id = 1001, .star = 2, .pos_index = 1 },
    };
    @memcpy(state.active.?.roles[0..bench_fixture.len], &bench_fixture);
    state.active.?.role_count = bench_fixture.len;
    const bench_item = try attach(&state, plain, 203);
    pool.roles.clearRetainingCapacity();
    try pool.roles.append(try shopRow(config, 1201));
    transform_config.shop = pool;
    source.deinit();
    source = TestWire.UpdateSource.init(a);
    try std.testing.expectEqual(@as(usize, 3), try Effects.rerollRightmostBench(&state, a, transform_config, prng.random(), &source));
    try std.testing.expectEqual(@as(usize, 4), state.active.?.role_count);
    const rerolled = try owned(&state, 203);
    try std.testing.expectEqual(@as(u32, 1201), rerolled.role_id);
    try std.testing.expectEqual(@as(u32, 3), rerolled.star);
    try std.testing.expectEqual(@as(u32, 22), rerolled.pos_index);
    try std.testing.expectEqual(@as(u32, 203), try equipmentOwner(&state, bench_item));
    try std.testing.expectEqual(@as(u32, 1001), (try owned(&state, 204)).role_id);
    try std.testing.expectEqual(@as(u32, 19), (try owned(&state, 204)).pos_index);
    try std.testing.expectEqual(@as(u32, 1106), (try owned(&state, 205)).role_id);
    try std.testing.expectEqual(@as(u32, 1001), (try owned(&state, 206)).role_id);
    try std.testing.expectEqual(@as(u32, 1), (try owned(&state, 206)).pos_index);

    // A family stage belongs to the whole game, including fixed future grants,
    // rather than whichever same-name instance happens to be found first.
    const Stages = @import("GridFightRoleStages.zig");
    const Rewards = @import("GridFightRewards.zig");
    try state.start(a, config, .{ .season_id = config.season_id, .division_id = config.division_id });
    state.active.?.equipment.clearRetainingCapacity();
    const stage_fixture = [_]State.Role{
        .{ .uid = 301, .role_id = 1204, .star = 1, .pos_index = 1 },
        .{ .uid = 302, .role_id = 1204, .star = 2, .pos_index = 14 },
        .{ .uid = 303, .role_id = 1212, .star = 1, .pos_index = 5 },
    };
    @memcpy(state.active.?.roles[0..stage_fixture.len], &stage_fixture);
    state.active.?.role_count = stage_fixture.len;
    const stage_item = try attach(&state, plain, 301);
    const bench_stage_item = try attach(&state, plain, 302);
    const stage_orb_index = state.active.?.orbs.items.len;
    var fixed_reward = Rewards.Reward{ .orb_id = 200005, .role_id = 1204, .role_star = 2, .extra = std.ArrayList(Rewards.Grant).init(a) };
    try fixed_reward.extra.?.append(.{ .role_id = 12042, .role_star = 1 });
    _ = try state.addOrbReward(fixed_reward);
    try state.active.?.forge_choices.append(.{ .action_id = 9001, .forge_id = 99999, .expert = false, .count = 1, .candidates = .{ .{ .role_id = 1204, .star = 2 }, .{}, .{}, .{} } });
    state.active.?.supply.count = 1;
    state.active.?.supply.candidates[0].role_id = 1204;
    state.active.?.fixed_role_effects.investments[0].role_id = 1204;
    state.active.?.shop_offers[0] = .{ .role_id = 1204, .star = 2, .price = try config.shop.?.buyPrice(1204, 2) };
    state.active.?.shop_offers[1] = .{ .role_id = 1004, .star = 1, .price = try config.shop.?.buyPrice(1004, 1) };
    const other_offer = state.active.?.shop_offers[1];
    state.active.?.shop_sold = 1;
    state.active.?.shop_locked = true;
    try state.active.?.augments.append(352701);
    try std.testing.expect(try Stages.onAcquire(&state, a, config, 352701, &source));
    try std.testing.expectEqual(@as(?u32, 12041), Stages.currentJingYuanRoleId(&state.active.?));
    try std.testing.expectEqual(@as(u32, 12041), (try owned(&state, 301)).role_id);
    try std.testing.expectEqual(@as(u32, 1), (try owned(&state, 301)).star);
    try std.testing.expectEqual(@as(u32, 1), (try owned(&state, 301)).pos_index);
    try std.testing.expectEqual(@as(u32, 12041), (try owned(&state, 302)).role_id);
    try std.testing.expectEqual(@as(u32, 2), (try owned(&state, 302)).star);
    try std.testing.expectEqual(@as(u32, 14), (try owned(&state, 302)).pos_index);
    try std.testing.expectEqual(@as(u32, 301), try equipmentOwner(&state, stage_item));
    try std.testing.expectEqual(@as(u32, 302), try equipmentOwner(&state, bench_stage_item));
    try std.testing.expectEqual(@as(u32, 12041), state.active.?.orbs.items[stage_orb_index].reward.role_id);
    try std.testing.expectEqual(@as(u32, 2), state.active.?.orbs.items[stage_orb_index].reward.role_star);
    try std.testing.expectEqual(@as(u32, 12041), state.active.?.orbs.items[stage_orb_index].reward.extra.?.items[0].role_id);
    try std.testing.expectEqual(@as(u32, 12041), state.active.?.forge_choices.items[0].candidates[0].role_id);
    try std.testing.expectEqual(@as(u32, 12041), state.active.?.supply.candidates[0].role_id);
    try std.testing.expectEqual(@as(u32, 12041), state.active.?.fixed_role_effects.investments[0].role_id);
    try std.testing.expectEqual(@as(u32, 12041), state.active.?.shop_offers[0].role_id);
    try std.testing.expectEqual(try config.shop.?.buyPrice(12041, 2), state.active.?.shop_offers[0].price);
    try std.testing.expectEqualDeep(other_offer, state.active.?.shop_offers[1]);
    try std.testing.expectEqual(@as(u8, 1), state.active.?.shop_sold);
    try std.testing.expect(state.active.?.shop_locked);
    state.active.?.roles[2].star = 2;
    try std.testing.expect(try Stages.afterRoleChanges(&state, a, config, &source));
    try std.testing.expectEqual(@as(u32, 12042), (try owned(&state, 301)).role_id);
    try std.testing.expectEqual(try config.shop.?.buyPrice(12042, 2), state.active.?.shop_offers[0].price);
    var stage_formations = Formation{};
    defer stage_formations.deinit();
    try roundTrip(a, &state, config, &stage_formations);
    state.active.?.roles[2].star = 1;
    try std.testing.expect(!try Stages.afterRoleChanges(&state, a, config, &source));
    try std.testing.expectEqual(@as(?u32, 12042), Stages.currentJingYuanRoleId(&state.active.?));
    state.active.?.roles[2].star = 3;
    try std.testing.expect(try Stages.afterRoleChanges(&state, a, config, &source));
    try std.testing.expectEqual(@as(?u32, 1204), Stages.currentJingYuanRoleId(&state.active.?));
    try std.testing.expectEqual(@as(u32, 1204), state.active.?.orbs.items[stage_orb_index].reward.role_id);
    try std.testing.expectEqual(@as(u32, 1204), state.active.?.forge_choices.items[0].candidates[0].role_id);
    try std.testing.expectEqual(try config.shop.?.buyPrice(1204, 2), state.active.?.shop_offers[0].price);
    try std.testing.expectEqual(@as(u32, 1204), Stages.resolve(&state.active.?, 12041));
    try std.testing.expectEqual(@as(u32, 1004), Stages.resolve(&state.active.?, 1004));
    // A restored mixed batch is unified before its ordinary three-copy merge.
    const mixed_stages = [_]State.Role{
        .{ .uid = 301, .role_id = 12041, .star = 1, .pos_index = 1 },
        .{ .uid = 302, .role_id = 12042, .star = 1, .pos_index = 14 },
        .{ .uid = 304, .role_id = 1204, .star = 1, .pos_index = 15 },
    };
    @memcpy(state.active.?.roles[0..mixed_stages.len], &mixed_stages);
    state.active.?.role_count = mixed_stages.len;
    try std.testing.expect(try Stages.afterRoleChanges(&state, a, config, &source));
    try std.testing.expectEqual(@as(usize, 1), state.active.?.role_count);
    try std.testing.expectEqual(@as(u32, 301), state.active.?.roles[0].uid);
    try std.testing.expectEqual(@as(u32, 1204), state.active.?.roles[0].role_id);
    try std.testing.expectEqual(@as(u32, 2), state.active.?.roles[0].star);
    try std.testing.expectEqual(@as(u32, 1), state.active.?.roles[0].pos_index);
    try std.testing.expectEqual(@as(u32, 301), try equipmentOwner(&state, bench_stage_item));
    // Actual State acquisition/grant hooks use the same persistent resolver.
    try state.start(a, config, .{ .season_id = config.season_id, .division_id = config.division_id });
    const ordinary_jy = try state.addRole(1204, 2);
    var stage_notify = TestWire.SyncUpdateResultScNotify.init(a);
    defer stage_notify.deinit();
    _ = try state.acquireOwnedAugment(a, config, 352701, true, &stage_notify);
    try std.testing.expectEqual(@as(?u32, 12041), Stages.currentJingYuanRoleId(&state.active.?));
    try std.testing.expectEqual(@as(u32, 12041), (try owned(&state, ordinary_jy.role.uid)).role_id);
    try std.testing.expectEqual(@as(u32, 2), (try owned(&state, ordinary_jy.role.uid)).star);
    _ = try state.addRole(1212, 2);
    try state.flushRoleEffects(a, config, &stage_notify);
    try std.testing.expectEqual(@as(?u32, 12042), Stages.currentJingYuanRoleId(&state.active.?));
    _ = try state.acquireOwnedAugment(a, config, 352702, true, &stage_notify);
    var saw_yanqing = false;
    for (state.active.?.roles[0..state.active.?.role_count]) |role| {
        if (role.role_id == 1209) saw_yanqing = true;
        if (Stages.isJingYuanFamily(role.role_id)) try std.testing.expectEqual(@as(u32, 12042), role.role_id);
    }
    try std.testing.expect(saw_yanqing);
    _ = try state.addRole(1212, 3);
    try state.flushRoleEffects(a, config, &stage_notify);
    try std.testing.expectEqual(@as(?u32, 1204), Stages.currentJingYuanRoleId(&state.active.?));
    const resolved_grant = try state.addRole(12041, 1);
    try std.testing.expectEqual(@as(u32, 1204), resolved_grant.role.role_id);
    // Preparation traits need a real modifier, independently of battle traits.
    // Fixtures use the pinned formal Session-list9 / modifier1890 / update1457
    // and leaf role-list6 / trait12 layout, encoded independently in Python.
    const mentor_state_fixture = [_]u8{ 0x4a, 0x15, 0x10, 0xf6, 0x07, 0x92, 0x76, 0x0f, 0x32, 0x0a, 0xb4, 0x09, 0x89, 0x5e, 0x8a, 0x5e, 0xbc, 0x09, 0xb9, 0x09, 0x60, 0xf6, 0x07 };
    const mentor_update_fixture = [_]u8{ 0x8a, 0x5b, 0x15, 0x10, 0xf6, 0x07, 0x92, 0x76, 0x0f, 0x32, 0x0a, 0xb4, 0x09, 0x89, 0x5e, 0x8a, 0x5e, 0xbc, 0x09, 0xb9, 0x09, 0x60, 0xf6, 0x07 };
    var prepared = (try state.makeInfo(a, config.activity_module_id)).?;
    defer prepared.deinit();
    const modifier_state = prepared.modifiers orelse return error.MissingPreparationModifiers;
    try std.testing.expectEqual(@as(usize, 1), modifier_state.modifiers.items.len);
    const mentor_modifier = modifier_state.modifiers.items[0];
    try std.testing.expectEqual(@as(u32, 1014), mentor_modifier.uid);
    try std.testing.expectEqual(@as(u32, 1014), mentor_modifier.get_payload(.unlock_trait_member).?.trait_id);
    try std.testing.expectEqualSlices(u32, &.{ 1204, 12041, 12042, 1212, 1209 }, mentor_modifier.get_payload(.unlock_trait_member).?.role_ids.items);
    const modifier_bytes = try modifier_state.encode(a);
    defer a.free(modifier_bytes);
    try std.testing.expectEqualSlices(u8, &mentor_state_fixture, modifier_bytes);
    var decoded_modifier_update = try TestWire.Update.decode(&mentor_update_fixture, a);
    defer decoded_modifier_update.deinit();
    try std.testing.expectEqual(@as(u32, 1014), decoded_modifier_update.get_payload(.modifier).?.uid);
    try std.testing.expectEqualSlices(u32, mentor_modifier.get_payload(.unlock_trait_member).?.role_ids.items, decoded_modifier_update.get_payload(.modifier).?.get_payload(.unlock_trait_member).?.role_ids.items);
    var preparation_changes: usize = 0;
    for (stage_notify.sources.items) |change| {
        for (change.updates.items) |update| if (update.get_payload(.modifier)) |value| {
            try std.testing.expectEqual(@as(u32, 1014), value.uid);
            preparation_changes += 1;
        };
    }
    try std.testing.expectEqual(@as(usize, 2), preparation_changes);
    const prepared_bytes = try prepared.encode(a);
    defer a.free(prepared_bytes);
    var prepared_copy = try TestWire.SessionInfo.decode(prepared_bytes, a);
    defer prepared_copy.deinit();
    try std.testing.expectEqualSlices(u32, mentor_modifier.get_payload(.unlock_trait_member).?.role_ids.items, prepared_copy.modifiers.?.modifiers.items[0].get_payload(.unlock_trait_member).?.role_ids.items);
}

const Fixed = @import("GridFightFixedRoleEffects.zig");
const Save = @import("GridFightSave.zig");
const Formation = @import("GridFightFormation.zig");

fn acquire(state: *State, a: std.mem.Allocator, cfg: Config, id: u32, notify: *TestWire.SyncUpdateResultScNotify) !void {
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
    if (current.augment_required and current.selected_augment_id == null) current.selected_augment_id = current.augment_choices[0];
    const request = TestWire.HandlePendingActionCsReq{ .action_id = current.action_base + 3, .payload = .{ .round_begin = .{} } };
    if (state.repeatedAction(request)) return 0;
    try state.handleStage(request);
    return state.applyNodeStartEffects(a, cfg, notify);
}

fn fixedOrbs(state: *const State, id: u32, star: u32) usize {
    var count: usize = 0;
    for (state.active.?.orbs.items) |orb| if (orb.reward.role_id == id and orb.reward.role_star == star) {
        count += 1;
    };
    return count;
}

fn roundTrip(a: std.mem.Allocator, state: *State, cfg: Config, formations: *Formation) !void {
    const saved = try Save.encode(a, state, formations, cfg);
    defer a.free(saved);
    try Save.decode(a, saved, state, formations, cfg);
}

test "GridFight fixed role investments preserve identities Supply extras full bench orbs save and rollback" {
    const a = std.testing.allocator;
    var cfg = try Config.load(a, "../resources/GridFightSeasonModule.json", "../resources/GridFightDivisionInfo.json");
    defer cfg.deinit();
    cfg.bootstrap.?.test_mode.enabled = false;
    cfg.bootstrap.?.orb = .{ .count_min = 1, .count_max = 1, .all_colors = false };

    // Use two real eligible season/module identities to make the random result
    // decisive. Their shop-only removal flags must not remove reward candidates.
    const original_pool = cfg.shop.?.roles.items;
    defer cfg.shop.?.roles.items = original_pool;
    const one_cost = for (original_pool) |role| {
        if (role.rarity == 1 and cfg.shop.?.eligible(role, cfg.activity_module_id, &.{})) break role;
    } else return error.MissingOneCostFixture;
    const two_cost = for (original_pool) |role| {
        if (role.rarity == 2 and cfg.shop.?.eligible(role, cfg.activity_module_id, &.{})) break role;
    } else return error.MissingTwoCostFixture;
    var reward_pool = [_]Config.Shop.Role{ one_cost, two_cost };
    cfg.shop.?.roles.items = &reward_pool;

    var state = State{};
    defer state.deinit();
    try state.start(a, cfg, .{ .season_id = cfg.season_id, .division_id = cfg.division_id });
    state.active.?.selected_portal_id = 101;
    const initial_one_star = fixedOrbs(&state, one_cost.role_id, 1);
    const initial_two_star = fixedOrbs(&state, two_cost.role_id, 1);
    const initial_two_cost_two_star = fixedOrbs(&state, two_cost.role_id, 2);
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
    state.active.?.economy_effects.upgraded_role_ids[0] = one_cost.role_id;
    state.active.?.economy_effects.upgraded_role_ids[1] = two_cost.role_id;

    var notify = TestWire.SyncUpdateResultScNotify.init(a);
    defer notify.deinit();
    try acquire(&state, a, cfg, 200401, &notify);
    try std.testing.expectEqual(one_cost.role_id, state.active.?.fixed_role_effects.investments[0].role_id);
    try std.testing.expectEqual(@as(usize, 1), state.active.?.role_count);
    try std.testing.expectEqual(one_cost.role_id, state.active.?.roles[0].role_id);
    try std.testing.expectEqual(@as(u32, 2), state.active.?.roles[0].star);

    // Leave no matching one-star copies or free bench slots. Both the opening
    // two-star reward and future one-star copies must retain their fixed identity
    // when delivered through the production full-bench orb fallback.
    for (state.active.?.role_rules.entries.items) |entry| {
        if (state.active.?.role_count == 9) break;
        if (!entry.ordinary_pool or entry.role_id == one_cost.role_id or entry.role_id == two_cost.role_id) continue;
        _ = try state.addRole(entry.role_id, 1);
    }
    try std.testing.expectEqual(@as(usize, 9), state.active.?.role_count);
    try acquire(&state, a, cfg, 302601, &notify);
    try std.testing.expectEqual(two_cost.role_id, state.active.?.fixed_role_effects.investments[1].role_id);
    try std.testing.expectEqual(initial_two_cost_two_star + 1, fixedOrbs(&state, two_cost.role_id, 2));
    try std.testing.expectEqual(initial_one_star + 0, fixedOrbs(&state, one_cost.role_id, 1));
    try std.testing.expectEqual(initial_two_star + 0, fixedOrbs(&state, two_cost.role_id, 1));
    const opening = notify.sources.items[notify.sources.items.len - 1];
    try std.testing.expectEqual(@as(u32, 10), opening.source_kind);
    try std.testing.expectEqual(@as(u32, 302601), opening.source_args.items[0]);
    // Clear only the fixture shop bans so automatic shelves still have a pool.
    state.active.?.economy_effects.upgraded_role_ids = .{ 0, 0, 0, 0, 0 };

    try std.testing.expectEqual(@as(usize, 0), try roundBegin(&state, a, cfg, &notify));
    const before_first = state.active.?.orbs.items.len;
    const acquired_action = state.active.?.action_base;
    try std.testing.expect(try state.advanceNode(a, cfg));
    try std.testing.expectEqual(supply.SectionID, state.active.?.completed_section_id);
    try std.testing.expectEqual(acquired_action + 4, state.active.?.action_base);
    try std.testing.expectEqual(before_first, state.active.?.orbs.items.len);
    for (state.active.?.fixed_role_effects.investments) |investment| {
        try std.testing.expectEqual(@as(u32, 2), investment.pending_supply_bonus);
    }

    var formations = Formation{};
    defer formations.deinit();
    try roundTrip(a, &state, cfg, &formations);
    try std.testing.expectEqual(one_cost.role_id, state.active.?.fixed_role_effects.investments[0].role_id);
    try std.testing.expectEqual(two_cost.role_id, state.active.?.fixed_role_effects.investments[1].role_id);
    for (state.active.?.fixed_role_effects.investments) |investment| {
        try std.testing.expectEqual(@as(u32, 2), investment.pending_supply_bonus);
    }
    const supply_sources = notify.sources.items.len;
    _ = try roundBegin(&state, a, cfg, &notify);
    try std.testing.expectEqual(before_first + 6, state.active.?.orbs.items.len);
    try std.testing.expectEqual(initial_one_star + 3, fixedOrbs(&state, one_cost.role_id, 1));
    try std.testing.expectEqual(initial_two_star + 3, fixedOrbs(&state, two_cost.role_id, 1));
    try std.testing.expectEqual(@as(usize, 2), notify.sources.items.len - supply_sources);
    for (notify.sources.items[supply_sources..], [_]u32{ 200401, 302601 }) |source, id| {
        try std.testing.expectEqual(@as(u32, 10), source.source_kind);
        try std.testing.expectEqual(id, source.source_args.items[0]);
        try std.testing.expectEqual(@as(usize, 3), source.updates.items.len);
        for (source.updates.items) |update| try std.testing.expect(update.get_payload(.add_orb) != null);
    }
    const after_supply = state.active.?.orbs.items.len;
    try std.testing.expectEqual(@as(usize, 0), try roundBegin(&state, a, cfg, &notify));
    try std.testing.expectEqual(after_supply, state.active.?.orbs.items.len);
    for (state.active.?.fixed_role_effects.investments) |investment| {
        try std.testing.expectEqual(@as(u32, 0), investment.pending_supply_bonus);
    }

    try std.testing.expect(try state.advanceNode(a, cfg));
    _ = try roundBegin(&state, a, cfg, &notify);
    try std.testing.expectEqual(initial_one_star + 4, fixedOrbs(&state, one_cost.role_id, 1));
    try std.testing.expectEqual(initial_two_star + 4, fixedOrbs(&state, two_cost.role_id, 1));

    // Exercise the same Active snapshot transaction as a failed handler. Force
    // an error after the first strategy has emitted an orb, then discard that
    // notification and restore so retry pays neither a missing nor extra copy.
    try std.testing.expect(try state.advanceNode(a, cfg));
    var previous = try state.snapshotActive();
    defer State.discardActive(&previous);
    const before_failure = state.active.?.orbs.items.len;
    state.active.?.fixed_role_effects.investments[1].role_id = std.math.maxInt(u32);
    {
        var failed = TestWire.SyncUpdateResultScNotify.init(a);
        defer failed.deinit();
        try std.testing.expectError(error.InvalidGridFightRole, roundBegin(&state, a, cfg, &failed));
        try std.testing.expectEqual(before_failure + 1, state.active.?.orbs.items.len);
        state.restoreActive(&previous);
    }
    try std.testing.expectEqual(before_failure, state.active.?.orbs.items.len);
    try std.testing.expectEqual(two_cost.role_id, state.active.?.fixed_role_effects.investments[1].role_id);
    _ = try roundBegin(&state, a, cfg, &notify);
    try std.testing.expectEqual(initial_one_star + 5, fixedOrbs(&state, one_cost.role_id, 1));
    try std.testing.expectEqual(initial_two_star + 5, fixedOrbs(&state, two_cost.role_id, 1));

    // Frozen full RoleIDs survive later chapters and a second saved round.
    try roundTrip(a, &state, cfg, &formations);
    state.active.?.initial.test_continuous_chapters = true;
    for ([_]usize{ 6, 7 }) |expected| {
        state.active.?.preparation_ready = true;
        try std.testing.expect(try state.advanceTestChapter(cfg));
        _ = try roundBegin(&state, a, cfg, &notify);
        try std.testing.expectEqual(one_cost.role_id, state.active.?.fixed_role_effects.investments[0].role_id);
        try std.testing.expectEqual(two_cost.role_id, state.active.?.fixed_role_effects.investments[1].role_id);
        try std.testing.expectEqual(initial_one_star + expected, fixedOrbs(&state, one_cost.role_id, 1));
        try std.testing.expectEqual(initial_two_star + expected, fixedOrbs(&state, two_cost.role_id, 1));
        _ = try roundBegin(&state, a, cfg, &notify);
        try std.testing.expectEqual(initial_one_star + expected, fixedOrbs(&state, one_cost.role_id, 1));
    }
    var repeated = TestWire.UpdateSource.init(a);
    defer repeated.deinit();
    try Fixed.onAcquire(&state, a, cfg, 302601, &repeated);
    try std.testing.expectEqual(@as(usize, 0), repeated.updates.items.len);
    try std.testing.expectEqual(initial_two_cost_two_star + 1, fixedOrbs(&state, two_cost.role_id, 2));
}

const Paired = @import("GridFightPairedRoleEffects.zig");

fn pairedRoleAcquire(state: *State, a: std.mem.Allocator, cfg: Config, id: u32, notify: *TestWire.SyncUpdateResultScNotify) !void {
    const current = &state.active.?;
    current.selected_portal_id = 101;
    current.augment_required = true;
    current.selected_augment_id = null;
    current.augment_choices = .{ id, id, id };
    current.augment_choice_count = 1;
    _ = try state.selectAugment(.{ .action_id = current.action_base + 2, .payload = .{ .select_augment = .{ .augment_id = id } } });
    _ = try state.applyAcquisitionEffects(a, cfg, .augment, id, notify);
}

fn countRole(state: *const State, id: u32, star: u32) usize {
    var count: usize = 0;
    for (state.active.?.roles[0..state.active.?.role_count]) |role| if (role.role_id == id and role.star == star) {
        count += 1;
    };
    return count;
}

fn countOrb(state: *const State, id: u32, star: u32) usize {
    var count: usize = 0;
    for (state.active.?.orbs.items) |orb| if (orb.reward.role_id == id and orb.reward.role_star == star) {
        count += 1;
    };
    return count;
}

fn pairedRoleRoundTrip(state: *State, a: std.mem.Allocator, cfg: Config, formations: *Formation) !void {
    const saved = try Save.encode(a, state, formations, cfg);
    defer a.free(saved);
    try Save.decode(a, saved, state, formations, cfg);
}

fn pairedRoleRoundBegin(state: *State, a: std.mem.Allocator, cfg: Config, notify: *TestWire.SyncUpdateResultScNotify) !usize {
    const current = &state.active.?;
    if (current.augment_required and current.selected_augment_id == null) current.selected_augment_id = current.augment_choices[0];
    const request = TestWire.HandlePendingActionCsReq{ .action_id = current.action_base + 3, .payload = .{ .round_begin = .{} } };
    if (state.repeatedAction(request)) return 0;
    try state.handleStage(request);
    const applied = try state.applyNodeStartEffects(a, cfg, notify);
    try state.flushRoleEffects(a, cfg, notify);
    return applied;
}

test "GridFight paired majority merges keep the right identity side and award saved once-only companions and delayed fixed orbs" {
    const a = std.testing.allocator;
    var cfg = try Config.load(a, "../resources/GridFightSeasonModule.json", "../resources/GridFightDivisionInfo.json");
    defer cfg.deinit();
    cfg.bootstrap.?.test_mode.enabled = false;
    cfg.bootstrap.?.orb.all_colors = false;
    cfg.bootstrap.?.player.level = 3;
    cfg.bootstrap.?.player.role_max_num = cfg.progression.?.level(3).?.role_max_num;
    var state = State{};
    defer state.deinit();
    var notify = TestWire.SyncUpdateResultScNotify.init(a);
    defer notify.deinit();
    var formations = Formation{};
    defer formations.deinit();

    // Without an owned pair, two1213plusone1414 stay separate. A later third
    // identical1213 follows the ordinary old UID preference and leaves1414.
    try state.start(a, cfg, .{ .season_id = cfg.season_id, .division_id = cfg.division_id });
    const legacy = try state.addRole(1213, 1);
    const unpaired = try state.addRole(1414, 1);
    _ = try state.addRole(1213, 1);
    try std.testing.expectEqual(@as(usize, 3), state.active.?.role_count);
    const legacy_merge = try state.addRole(1213, 1);
    try std.testing.expectEqual(legacy.role.uid, legacy_merge.role.uid);
    try std.testing.expectEqual(@as(u32, 2), legacy_merge.role.star);
    try std.testing.expectEqual(@as(u32, 1414), (try owned(&state, unpaired.role.uid)).role_id);

    // A better-equipped deployed Front minority must never survive as a
    // different Back identity on its Front cell. The majority Back keeps5.
    try state.start(a, cfg, .{ .season_id = cfg.season_id, .division_id = cfg.division_id });
    try pairedRoleAcquire(&state, a, cfg, 352301, &notify);
    try std.testing.expectEqual(@as(usize, 1), countRole(&state, 1213, 1));
    try std.testing.expectEqual(@as(usize, 1), countRole(&state, 1414, 1));
    state.active.?.roles[0] = .{ .uid = 101, .role_id = 1213, .star = 2, .pos_index = 1 };
    state.active.?.roles[1] = .{ .uid = 102, .role_id = 1414, .star = 2, .pos_index = 5 };
    state.active.?.role_count = 2;
    state.active.?.next_role_uid = 500;
    state.active.?.equipment.clearRetainingCapacity();
    const plain = for (state.active.?.equipment_rules.equipment_rows.value) |row| {
        if (row.DressRule.len == 0 and !std.mem.eql(u8, row.EquipType, "Implants")) break row.ID;
    } else return error.MissingFixtureEquipment;
    for ([_]u32{ 101, 101, 102 }) |uid| {
        const item = try state.addEquipment(plain, 0);
        _ = try state.dressEquipment(.{ .role_uid = uid, .equipment_uid = item.uid });
    }
    const majority = try state.addRole(1414, 2);
    try std.testing.expectEqual(@as(u32, 102), majority.role.uid);
    try std.testing.expectEqual(@as(u32, 1414), majority.role.role_id);
    try std.testing.expectEqual(@as(u32, 3), majority.role.star);
    try std.testing.expectEqual(@as(u32, 5), majority.role.pos_index);
    try std.testing.expectError(error.MissingFixtureRole, owned(&state, 101));
    try std.testing.expectEqual(@as(usize, 3), state.active.?.equipment.items.len);
    for (state.active.?.equipment.items) |item| try std.testing.expectEqual(@as(u32, 102), item.role_uid);
    try std.testing.expect(state.active.?.paired_role_effects.pairs[1].paid);
    try std.testing.expectEqual(@as(u32, 1213), state.active.?.paired_role_effects.pairs[1].pending_role_id);
    try pairedRoleRoundTrip(&state, a, cfg, &formations);
    const buddy_source = notify.sources.items.len;
    try state.flushRoleEffects(a, cfg, &notify);
    try std.testing.expectEqual(@as(usize, 1), countRole(&state, 1213, 3));
    try std.testing.expect(!Paired.hasPending(&state.active.?));
    try std.testing.expectEqual(buddy_source + 1, notify.sources.items.len);
    try std.testing.expectEqual(@as(u32, 352301), notify.sources.items[buddy_source].source_args.items[0]);
    try state.flushRoleEffects(a, cfg, &notify);
    try std.testing.expectEqual(buddy_source + 1, notify.sources.items.len);

    // A directly obtained3-star can be immediately consumed into4-star. Its
    // incoming identity still triggers the first companion despite no3-star
    // merge step. The seeded old3-stars predate acquiring the strategy.
    try state.start(a, cfg, .{ .season_id = cfg.season_id, .division_id = cfg.division_id });
    state.active.?.roles[0] = .{ .uid = 201, .role_id = 1213, .star = 3, .pos_index = 1 };
    state.active.?.roles[1] = .{ .uid = 202, .role_id = 1213, .star = 3, .pos_index = 14 };
    state.active.?.role_count = 2;
    state.active.?.next_role_uid = 500;
    try pairedRoleAcquire(&state, a, cfg, 352301, &notify);
    const direct = try state.addRole(1414, 3);
    try std.testing.expectEqual(@as(u32, 201), direct.role.uid);
    try std.testing.expectEqual(@as(u32, 1213), direct.role.role_id);
    try std.testing.expectEqual(@as(u32, 4), direct.role.star);
    try std.testing.expectEqual(@as(u32, 1), direct.role.pos_index);
    try std.testing.expectEqual(@as(u32, 1213), state.active.?.paired_role_effects.pairs[1].pending_role_id);
    try state.flushRoleEffects(a, cfg, &notify);
    try std.testing.expectEqual(@as(usize, 1), countRole(&state, 1213, 3));
    try std.testing.expectEqual(@as(usize, 1), countRole(&state, 1213, 4));
    try std.testing.expect(!Paired.hasPending(&state.active.?));

    // Full bench: a virtual mixed2-star arrival consumes a deployed minority,
    // so no bench cell is freed. The3-star companion must become a fixed orb.
    try state.start(a, cfg, .{ .season_id = cfg.season_id, .division_id = cfg.division_id });
    const initial_three_orbs = countOrb(&state, 1313, 3);
    const initial_one_orbs = countOrb(&state, 1313, 1);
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
    try pairedRoleAcquire(&state, a, cfg, 352201, &notify);
    const opening = state.active.?.roles[0];
    try std.testing.expectEqual(@as(u32, 1408), opening.role_id);
    state.active.?.roles[0] = .{ .uid = 301, .role_id = 1408, .star = 2, .pos_index = 1 };
    state.active.?.roles[1] = .{ .uid = 302, .role_id = 1313, .star = 2, .pos_index = 5 };
    state.active.?.roles[2] = .{ .uid = opening.uid, .role_id = 1408, .star = 1, .pos_index = 14 };
    state.active.?.role_count = 3;
    for (cfg.shop.?.roles.items) |role| {
        if (state.active.?.role_count == 11) break;
        if (role.role_id == 1408 or role.role_id == 1313 or !role.ordinary_pool or !cfg.shop.?.eligible(role, cfg.activity_module_id, &.{})) continue;
        const index = state.active.?.role_count;
        state.active.?.roles[index] = .{ .uid = @intCast(400 + index), .role_id = role.role_id, .star = 1, .pos_index = @intCast(12 + index) };
        state.active.?.role_count += 1;
    }
    try std.testing.expectEqual(@as(usize, 11), state.active.?.role_count);
    state.active.?.next_role_uid = 1000;
    const full_merge = try state.addRole(1408, 2);
    try std.testing.expectEqual(@as(u32, 301), full_merge.role.uid);
    try std.testing.expectEqual(@as(u32, 3), full_merge.role.star);
    try std.testing.expectEqual(@as(u32, 1), full_merge.role.pos_index);
    try std.testing.expectEqual(@as(u32, 1313), state.active.?.paired_role_effects.pairs[0].pending_role_id);
    try pairedRoleRoundTrip(&state, a, cfg, &formations);
    try std.testing.expectEqual(@as(u32, 3), state.active.?.paired_role_effects.pairs[0].remaining_nodes);
    try state.flushRoleEffects(a, cfg, &notify);
    try std.testing.expectEqual(initial_three_orbs + 1, countOrb(&state, 1313, 3));
    try std.testing.expectEqual(@as(usize, 0), countRole(&state, 1313, 3));
    try std.testing.expectEqual(@as(usize, 0), try pairedRoleRoundBegin(&state, a, cfg, &notify));
    try std.testing.expectEqual(@as(u32, 3), state.active.?.paired_role_effects.pairs[0].remaining_nodes);
    try std.testing.expect(try state.advanceNode(a, cfg));
    try std.testing.expectEqual(supply.SectionID, state.active.?.completed_section_id);
    _ = try pairedRoleRoundBegin(&state, a, cfg, &notify);
    try std.testing.expectEqual(@as(u32, 2), state.active.?.paired_role_effects.pairs[0].remaining_nodes);
    try std.testing.expectEqual(initial_one_orbs, countOrb(&state, 1313, 1));
    try std.testing.expect(try state.advanceNode(a, cfg));
    _ = try pairedRoleRoundBegin(&state, a, cfg, &notify);
    try std.testing.expectEqual(@as(u32, 1), state.active.?.paired_role_effects.pairs[0].remaining_nodes);
    try std.testing.expect(try state.advanceNode(a, cfg));
    const delay_source = notify.sources.items.len;
    _ = try pairedRoleRoundBegin(&state, a, cfg, &notify);
    try std.testing.expectEqual(@as(u32, 0), state.active.?.paired_role_effects.pairs[0].remaining_nodes);
    try std.testing.expectEqual(initial_one_orbs + 1, countOrb(&state, 1313, 1));
    try std.testing.expectEqual(initial_three_orbs + 1, countOrb(&state, 1313, 3));
    try std.testing.expectEqual(@as(u32, 10), notify.sources.items[delay_source].source_kind);
    try std.testing.expectEqual(@as(u32, 352201), notify.sources.items[delay_source].source_args.items[0]);
    const sources_after = notify.sources.items.len;
    try std.testing.expectEqual(@as(usize, 0), try pairedRoleRoundBegin(&state, a, cfg, &notify));
    try std.testing.expectEqual(sources_after, notify.sources.items.len);
    try std.testing.expectEqual(initial_one_orbs + 1, countOrb(&state, 1313, 1));
}

fn owner(state: *const State, uid: u32) !u32 {
    for (state.active.?.equipment.items) |item| if (item.info.uid == uid) return item.role_uid;
    return error.MissingFixtureEquipment;
}

test "GridFight leftmost six fixed cells reroll together and preserve untouched boundaries stars and gear" {
    const a = std.testing.allocator;
    var cfg = try Config.load(a, "../resources/GridFightSeasonModule.json", "../resources/GridFightDivisionInfo.json");
    defer cfg.deinit();
    cfg.bootstrap.?.test_mode.enabled = false;
    cfg.bootstrap.?.orb.all_colors = false;
    var state = State{};
    defer state.deinit();
    try state.start(a, cfg, .{ .season_id = cfg.season_id, .division_id = cfg.division_id });

    // Retain the actual eligibility/star checks while making each cost have
    // exactly one legal target. Shop-only removed IDs do not ban role rewards.
    var pool = cfg.shop.?;
    pool.roles = std.ArrayList(Shop.Role).init(a);
    defer pool.roles.deinit();
    const one_cost = for (cfg.shop.?.roles.items) |row| {
        if (row.rarity == 1 and row.role_id != 1001 and row.role_id != 1009 and row.role_id != 1013 and cfg.shop.?.eligible(row, cfg.activity_module_id, &.{})) break row;
    } else return error.MissingFixtureRole;
    const two_cost = for (cfg.shop.?.roles.items) |row| {
        const rule = state.active.?.role_rules.get(row.role_id) orelse continue;
        if (row.rarity == 2 and row.role_id != 1106 and rule.max_star >= 4 and cfg.shop.?.eligible(row, cfg.activity_module_id, &.{})) break row;
    } else return error.MissingFixtureRole;
    const three_cost = for (cfg.shop.?.roles.items) |row| {
        if (row.rarity == 3 and row.role_id != 1003 and cfg.shop.?.eligible(row, cfg.activity_module_id, &.{})) break row;
    } else return error.MissingFixtureRole;
    try pool.roles.appendSlice(&.{ one_cost, two_cost, three_cost });
    var transform_cfg = cfg;
    transform_cfg.shop = pool;
    state.active.?.economy_effects.upgraded_role_ids[0] = one_cost.role_id;
    const fixture = [_]State.Role{
        .{ .uid = 101, .role_id = 1001, .star = 1, .pos_index = 14 },
        .{ .uid = 102, .role_id = 1009, .star = 1, .pos_index = 15 },
        .{ .uid = 103, .role_id = 1013, .star = 1, .pos_index = 16 },
        // Cell17 is empty. Leftmost means physical cells14..19, not the first
        // six occupied roles;20/22 and deployed1 must not shift into the range.
        .{ .uid = 104, .role_id = 1106, .star = 4, .pos_index = 18 },
        .{ .uid = 105, .role_id = 1003, .star = 2, .pos_index = 19 },
        .{ .uid = 106, .role_id = 1001, .star = 2, .pos_index = 20 },
        .{ .uid = 107, .role_id = 1009, .star = 3, .pos_index = 22 },
        .{ .uid = 108, .role_id = 1013, .star = 2, .pos_index = 1 },
    };
    @memcpy(state.active.?.roles[0..fixture.len], &fixture);
    state.active.?.role_count = fixture.len;
    state.active.?.next_role_uid = 500;
    state.active.?.equipment.clearRetainingCapacity();
    const plain = for (state.active.?.equipment_rules.equipment_rows.value) |row| {
        if (row.DressRule.len == 0 and !std.mem.eql(u8, row.EquipType, "Implants")) break row.ID;
    } else return error.MissingFixtureEquipment;
    const merge_gear = try state.addEquipment(plain, 0);
    state.active.?.equipment.items[0].role_uid = 103;
    const edge_gear = try state.addEquipment(plain, 0);
    state.active.?.equipment.items[1].role_uid = 105;
    var source = TestWire.UpdateSource.init(a);
    defer source.deinit();
    var prng = std.Random.DefaultPrng.init(352101);
    try std.testing.expectEqual(@as(usize, 5), try Effects.rerollLeftmostBench(&state, a, transform_cfg, prng.random(), &source));
    try std.testing.expectEqual(@as(usize, 6), state.active.?.role_count);
    const merged = try owned(&state, 103);
    try std.testing.expectEqual(one_cost.role_id, merged.role_id);
    try std.testing.expectEqual(@as(u32, 2), merged.star);
    try std.testing.expectEqual(@as(u32, 16), merged.pos_index);
    const four_star = try owned(&state, 104);
    try std.testing.expectEqual(two_cost.role_id, four_star.role_id);
    try std.testing.expectEqual(@as(u32, 4), four_star.star);
    try std.testing.expectEqual(@as(u32, 18), four_star.pos_index);
    const edge = try owned(&state, 105);
    try std.testing.expectEqual(three_cost.role_id, edge.role_id);
    try std.testing.expectEqual(@as(u32, 2), edge.star);
    try std.testing.expectEqual(@as(u32, 19), edge.pos_index);
    for (fixture[5..]) |unchanged| try std.testing.expectEqualDeep(unchanged, try owned(&state, unchanged.uid));
    try std.testing.expectEqual(@as(u32, 103), try owner(&state, merge_gear.uid));
    try std.testing.expectEqual(@as(u32, 105), try owner(&state, edge_gear.uid));
    try std.testing.expectEqual(@as(usize, 2), state.active.?.equipment.items.len);
    try std.testing.expectEqual(@as(u32, 500), state.active.?.next_role_uid);
    var removed: usize = 0;
    var updated: usize = 0;
    for (source.updates.items) |update| {
        if (update.get_payload(.remove_role_uid) != 0) {
            try std.testing.expect(update.get_payload(.remove_role_uid) == 101 or update.get_payload(.remove_role_uid) == 102);
            removed += 1;
        }
        if (update.get_payload(.update_role)) |role| {
            try std.testing.expect(role.uid == 103 or role.uid == 104 or role.uid == 105);
            updated += 1;
        }
    }
    try std.testing.expectEqual(@as(usize, 2), removed);
    try std.testing.expectEqual(@as(usize, 3), updated);
}

test "GridFight SilverWolf star tiers and Elation contract reward only new prompts" {
    const a = std.testing.allocator;
    const Enhance = @import("GridFightEnhance.zig");
    var cfg = try Config.load(a, "../resources/GridFightSeasonModule.json", "../resources/GridFightDivisionInfo.json");
    defer cfg.deinit();
    cfg.bootstrap.?.test_mode.enabled = false;
    cfg.bootstrap.?.orb.all_colors = false;
    var state = State{};
    defer state.deinit();
    try state.start(a, cfg, .{ .season_id = cfg.season_id, .division_id = cfg.division_id });
    state.active.?.selected_portal_id = 1201;
    state.active.?.preparation_ready = true;
    state.active.?.round_begin_handled = true;
    state.active.?.role_count = 1;
    state.active.?.roles[0] = .{ .uid = 1, .role_id = 15061, .star = 2, .pos_index = 1 };
    state.active.?.next_role_uid = 100;
    var formations = @import("GridFightFormation.zig"){};
    defer formations.deinit();
    for ([_]u32{ 15061, 15062, 15063 }) |id| {
        for ([_]u32{ 2, 3 }) |star| {
            state.active.?.roles[0].role_id = id;
            state.active.?.roles[0].star = star;
            state.active.?.role_options.silverwolf_role_id = id;
            var notify = TestWire.SyncUpdateResultScNotify.init(a);
            defer notify.deinit();
            try std.testing.expect(try Enhance.synchronize(&state, a, cfg, &notify));
            const pending = state.active.?.enhance_state;
            try std.testing.expectEqual(star, pending.owner_star);
            if (id == 15063 and star == 3) {
                try std.testing.expect(pending.final_upgrade);
                try std.testing.expectEqualSlices(u32, &.{25}, pending.options[0..pending.option_count]);
            } else {
                try std.testing.expectEqual(@as(usize, 2), pending.option_count);
                if (star == 2 and id != 15063) {
                    try std.testing.expectEqual(@as(u32, if (id == 15061) 8 else 13), pending.options[0]);
                } else for (pending.options[0..pending.option_count]) |option| {
                    try std.testing.expect(option != 8 and option != 13 and option != 25);
                }
            }
            var saw_contract = false;
            for (notify.sources.items) |source| {
                if (source.source_kind != 11 or std.mem.indexOfScalar(u32, source.source_args.items, 1201) == null) continue;
                for (source.updates.items) |update| if (update.get_payload_ptr(.add_role) orelse update.get_payload_ptr(.update_role)) |role| {
                    if (role.role_id == 1501 or role.role_id == 8007 or role.role_id == 8009) saw_contract = true;
                };
            }
            try std.testing.expect(saw_contract);
            const saved = try Save.encode(a, &state, &formations, cfg);
            defer a.free(saved);
            try Save.decode(a, saved, &state, &formations, cfg);
            try std.testing.expectEqual(pending.action_id, state.active.?.enhance_state.action_id);
            var stable = TestWire.SyncUpdateResultScNotify.init(a);
            defer stable.deinit();
            try std.testing.expect(!try Enhance.synchronize(&state, a, cfg, &stable));
            try std.testing.expectEqual(@as(usize, 0), stable.sources.items.len);
            const option = pending.options[if (star == 2 and id != 15063) @as(usize, 1) else 0];
            const request = TestWire.HandlePendingActionCsReq{ .action_id = pending.action_id, .payload = .{ .select_enhance = .{ .enhance_id = option } } };
            var result = TestWire.UpdateSource.init(a);
            defer result.deinit();
            try Enhance.select(&state, a, cfg, request, &result);
            try std.testing.expect(Enhance.repeated(state.active.?.enhance_state, request));
            try std.testing.expect(!try Enhance.synchronize(&state, a, cfg, &stable));
        }
    }
}

test "GridFight dice production equip snapshot battle save and role sale share temporary items" {
    const a = std.testing.allocator;
    const Session = @import("Session.zig");
    const Kcp = @import("Kcp.zig");
    const Bridge = struct {
        fn output(_: *anyopaque, _: []const u8) void {}
        fn send(session: *Session, command: @import("protocol").CmdID, req: anytype) !void {
            const body = try req.encode(session.allocator);
            defer session.allocator.free(body);
            const Packet = @import("Packet.zig");
            const frame = try Packet.encode(try @import("protocol").client.commands.toWire(command), &.{}, body, session.allocator);
            defer session.allocator.free(frame);
            try session.onMessage(frame);
        }
    };
    var cache: @import("manager/config_mgr.zig").GameConfigCache = undefined;
    cache.grid_fight_config = try Config.load(a, "../resources/GridFightSeasonModule.json", "../resources/GridFightDivisionInfo.json");
    defer cache.grid_fight_config.?.deinit();
    cache.trial_config = try @import("TrialState.zig").load(a, "../resources/TrialAvatarConfig.json");
    defer cache.trial_config.?.deinit();
    const cfg = &cache.grid_fight_config.?;
    cfg.bootstrap.?.test_mode.enabled = false;
    cfg.bootstrap.?.orb.all_colors = false;
    var ctx: u8 = 0;
    var kcp = try Kcp.init(a, 1, 2, &ctx, Bridge.output);
    defer kcp.deinit();
    var session = Session.init(std.net.Address.initIp4(.{ 127, 0, 0, 1 }, 0), &kcp, a, a, &cache);
    defer session.deinit();
    const state = &session.grid_fight_state;
    try state.start(a, cfg.*, .{ .season_id = cfg.season_id, .division_id = cfg.division_id });
    state.active.?.selected_portal_id = 109;
    state.active.?.preparation_ready = true;
    state.active.?.round_begin_handled = true;
    state.active.?.role_count = 1;
    state.active.?.roles[0] = .{ .uid = 10, .role_id = 1508, .star = 1, .pos_index = 1 };
    state.active.?.equipment.clearRetainingCapacity();
    const dice = try state.addEquipment(35030404, 1);
    try Bridge.send(&session, .CmdGridFightEquipDressCsReq, TestWire.EquipDressCsReq{ .equipment_uid = dice.uid, .role_uid = 10 });
    try std.testing.expectEqual(@as(usize, 3), state.active.?.equipment.items.len);
    for (state.active.?.equipment.items) |item| {
        try std.testing.expectEqual(@as(u32, 10), item.role_uid);
        if (item.info.uid == dice.uid) continue;
        try std.testing.expect(item.info.is_temporary and item.info.source_type == 2);
        try std.testing.expectEqual(dice.uid, item.dice_parent_uid);
        try std.testing.expectError(error.GridFightEquipmentCannotDress, state.dressEquipment(.{ .equipment_uid = item.info.uid, .role_uid = 10 }));
    }
    var prepared = (try state.makeInfo(a, cfg.activity_module_id)).?;
    defer prepared.deinit();
    var battle = try @import("GridFightBattle.zig").build(a, &state.active.?, cfg, .{ .trials = &cache.trial_config.? }, 501, 1);
    defer battle.deinit();
    try std.testing.expectEqual(@as(usize, 3), battle.grid_fight_data.?.roles.items[0].equipment.items.len);
    const first_child = state.active.?.equipment.items[1].info.uid;
    const saved = try Save.encode(a, state, &session.grid_fight_formations, cfg.*);
    defer a.free(saved);
    try Save.decode(a, saved, state, &session.grid_fight_formations, cfg.*);
    try @import("services/grid_fight.zig").onGetData(&session);
    try std.testing.expectEqual(first_child, state.active.?.equipment.items[1].info.uid);
    // A role merge/form update can leave a child unbound while the die's
    // cached owner stays unchanged. Full reconnect data repairs that binding.
    state.active.?.equipment.items[1].role_uid = 0;
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    const dir = try tmp.dir.realpathAlloc(a, ".");
    defer a.free(dir);
    const path = try std.fs.path.join(a, &.{ dir, "run.json" });
    defer a.free(path);
    session.grid_fight_save_path = path;
    try session.saveGridFight();
    try @import("SessionTestSupport.zig").request(&session, try @import("protocol").client.commands.toWire(.CmdGridFightGetDataCsReq), &.{});
    try std.testing.expectEqual(first_child, state.active.?.equipment.items[1].info.uid);
    try std.testing.expectEqual(@as(u32, 10), state.active.?.equipment.items[1].role_uid);
    var restored: State = .{};
    defer restored.deinit();
    var formations: @import("GridFightFormation.zig") = .{};
    defer formations.deinit();
    try Save.load(path, a, &restored, &formations, cfg.*);
    try std.testing.expectEqual(first_child, restored.active.?.equipment.items[1].info.uid);
    try std.testing.expectEqual(@as(u32, 10), restored.active.?.equipment.items[1].role_uid);
    try state.active.?.augments.append(230701);
    try Bridge.send(&session, .CmdGridFightRecycleRoleCsReq, TestWire.RecycleRoleCsReq{ .role_uid = 10 });
    try std.testing.expectEqual(@as(usize, 0), state.active.?.role_count);
    //230701 legitimately splits the permanent die into its two Basic
    // ingredients. Its generated pair must disappear without extra materials.
    try std.testing.expectEqual(@as(usize, 2), state.active.?.equipment.items.len);
    for (state.active.?.equipment.items) |item| {
        try std.testing.expect(!item.info.is_temporary);
        try std.testing.expectEqual(@as(u32, 0), item.role_uid);
        try std.testing.expectEqualStrings("Basic", (try state.active.?.equipment_rules.equipment(item.info.item_id)).EquipCategory);
    }
}

test "GridFight DoT contract consumes uploaded threshold once across saved result replay" {
    const a = std.testing.allocator;
    const Protocol = @import("protocol").client;
    const Values = @import("GridFightGlobalValues.zig");
    const Session = @import("Session.zig");
    const Kcp = @import("Kcp.zig");
    const Bridge = struct {
        fn output(_: *anyopaque, _: []const u8) void {}
        fn result(session: *Session, req: Protocol.pve_battle_result.PVEBattleResultCsReq) !void {
            const body = try req.encode(session.allocator);
            defer session.allocator.free(body);
            const Packet = @import("Packet.zig");
            const frame = try Packet.encode(134, &.{}, body, session.allocator);
            defer session.allocator.free(frame);
            try session.onMessage(frame);
        }
    };
    var cache: @import("manager/config_mgr.zig").GameConfigCache = undefined;
    cache.grid_fight_config = try Config.load(a, "../resources/GridFightSeasonModule.json", "../resources/GridFightDivisionInfo.json");
    defer cache.grid_fight_config.?.deinit();
    cache.trial_config = try @import("TrialState.zig").load(a, "../resources/TrialAvatarConfig.json");
    defer cache.trial_config.?.deinit();
    const cfg = &cache.grid_fight_config.?;
    cfg.bootstrap.?.test_mode.enabled = false;
    cfg.bootstrap.?.orb.all_colors = false;
    var ctx: u8 = 0;
    var kcp = try Kcp.init(a, 1, 2, &ctx, Bridge.output);
    defer kcp.deinit();
    var session = Session.init(std.net.Address.initIp4(.{ 127, 0, 0, 1 }, 0), &kcp, a, a, &cache);
    defer session.deinit();
    const state = &session.grid_fight_state;
    try state.start(a, cfg.*, .{ .season_id = cfg.season_id, .division_id = cfg.division_id });
    state.active.?.selected_portal_id = 127;
    state.active.?.preparation_ready = true;
    state.active.?.round_begin_handled = true;
    state.active.?.roles[0] = .{ .uid = 1, .role_id = 1508, .star = 1, .pos_index = 1 };
    state.active.?.role_count = 1;
    state.active.?.next_role_uid = 20;
    try Values.setValue(&state.active.?.global_values, "Portal127_SavedValue01", 179);
    var before = TestWire.SyncUpdateResultScNotify.init(a);
    defer before.deinit();
    _ = try state.applyEffects(a, cfg.*, .battle_end, .portal, &before);
    try std.testing.expectEqual(@as(usize, 1), state.active.?.role_count);
    var entered = try @import("GridFightBattle.zig").build(a, &state.active.?, cfg, .{ .trials = &cache.trial_config.? }, 701, 1);
    defer entered.deinit();
    state.commitBattle(a, try entered.encode(a), entered.battle_id, entered.stage_id);
    var req = Protocol.pve_battle_result.PVEBattleResultCsReq.init(a);
    defer req.deinit();
    req.battle_id = entered.battle_id;
    req.stage_id = entered.stage_id;
    req.end_status = @enumFromInt(1);
    req.stt = Protocol.pve_battle_result.BattleStatistics.init(a);
    req.stt.?.BBJPDFKAJEB = Protocol.pve_battle_result.MGMJOPHJCNL.init(a);
    req.stt.?.BBJPDFKAJEB.?.JIDPMKCLNJJ = 100;
    try req.stt.?.BBJPDFKAJEB.?.ABHLIFEAGIG.append(.{ .key = .{ .Const = "Portal127_SavedValue01" }, .value = 180 });
    try Bridge.result(&session, req);
    try std.testing.expectEqual(@as(u32, 180), Values.getValue(state.active.?.global_values.items, "Portal127_SavedValue01"));
    try std.testing.expectEqual(@as(usize, 2), state.active.?.role_count);
    try std.testing.expectEqual(@as(u32, 1307), state.active.?.roles[1].role_id);
    const saved = try Save.encode(a, state, &session.grid_fight_formations, cfg.*);
    defer a.free(saved);
    try Save.decode(a, saved, state, &session.grid_fight_formations, cfg.*);
    const next_uid = state.active.?.next_role_uid;
    try Bridge.result(&session, req);
    var after = TestWire.SyncUpdateResultScNotify.init(a);
    defer after.deinit();
    _ = try state.applyEffects(a, cfg.*, .battle_end, .portal, &after);
    try std.testing.expectEqual(next_uid, state.active.?.next_role_uid);
    try std.testing.expectEqual(@as(usize, 2), state.active.?.role_count);
    try std.testing.expectEqual(@as(usize, 0), after.sources.items.len);
}

test "GridFight reincarnator chapter grants context settlement inheritance and absence reset survive outer save" {
    const a = std.testing.allocator;
    var cfg = try Config.load(a, "../resources/GridFightSeasonModule.json", "../resources/GridFightDivisionInfo.json");
    defer cfg.deinit();
    cfg.bootstrap.?.test_mode.enabled = false;
    var state = State{};
    defer state.deinit();
    var formations = Formation{};
    defer formations.deinit();
    try state.start(a, cfg, .{ .season_id = cfg.season_id, .division_id = cfg.division_id });
    state.active.?.selected_portal_id = 101;
    try std.testing.expectEqualSlices(u32, &.{ 350202, 35030606 }, state.active.?.reincarnator_equipment.?.items());
    const starting_equipment_count = state.active.?.equipment.items.len;
    var notify = TestWire.SyncUpdateResultScNotify.init(a);
    defer notify.deinit();
    try acquire(&state, a, cfg, 332201, &notify);
    try std.testing.expectEqual(@as(usize, 1), state.active.?.role_count);
    try std.testing.expectEqual(@as(u32, 1408), state.active.?.roles[0].role_id);
    try std.testing.expectEqual(starting_equipment_count + 1, state.active.?.equipment.items.len);
    try std.testing.expect(std.mem.indexOfScalar(u32, &.{ 350202, 35030606 }, state.active.?.equipment.items[state.active.?.equipment.items.len - 1].info.item_id) != null);

    // Real RoundBegin execution, including duplicate acknowledgement, drives
    // each later chapter. Three one-star copies merge normally to two stars.
    for ([_]u32{ 2, 3 }) |chapter| {
        const current = &state.active.?;
        const route = for (cfg.lifecycle.?.routes.value) |row| {
            if (row.ID == current.initial.node.route_id and row.ChapterID == chapter and row.SectionID == 1) break row;
        } else return error.MissingChapterFixture;
        current.initial.node.chapter_id = chapter;
        current.initial.node.section_id = 1;
        current.initial.node.stage_id = (try cfg.lifecycle.?.node(route)).StageID;
        current.action_base += 100;
        current.augment_required = false;
        current.selected_augment_id = null;
        current.round_begin_handled = false;
        current.preparation_ready = false;
        const request = TestWire.HandlePendingActionCsReq{ .action_id = current.action_base + 3, .payload = .{ .round_begin = .{} } };
        _ = try @import("GridFightActions.zig").apply(&state, a, cfg, request, &notify);
        try std.testing.expectEqual(starting_equipment_count + chapter, current.equipment.items.len);
        _ = try @import("GridFightActions.zig").apply(&state, a, cfg, request, &notify);
        try std.testing.expectEqual(starting_equipment_count + chapter, current.equipment.items.len);
    }
    try std.testing.expectEqual(@as(usize, 1), state.active.?.role_count);
    try std.testing.expectEqual(@as(u32, 2), state.active.?.roles[0].star);
    const successor_uid = state.active.?.roles[0].uid;
    _ = try attach(&state, 35030203, successor_uid);
    _ = try attach(&state, 350204, successor_uid);
    _ = try attach(&state, 350201, successor_uid);
    state.active.?.equipment.items[state.active.?.equipment.items.len - 1].info.is_temporary = true;

    var settled = (try state.settleGame(a, cfg, 1)).?;
    defer settled.deinit();
    try std.testing.expectEqualSlices(u32, &.{ 35030203, 350204 }, state.reincarnator_equipment.?.items());
    // The settlement describes the completed run's frozen context, while the
    // outer inherited pool is reserved for the next run.
    try std.testing.expectEqualSlices(u32, &.{ 350202, 35030606 }, settled.record.?.context_data.?.reincarnator_equipment.items);
    try std.testing.expect((try state.settleGame(a, cfg, 1)) == null);
    try std.testing.expect(state.leaveGame());
    try std.testing.expect(state.active == null);
    try roundTrip(a, &state, cfg, &formations);
    try std.testing.expectEqualSlices(u32, &.{ 35030203, 350204 }, state.reincarnator_equipment.?.items());
    try state.start(a, cfg, .{ .season_id = cfg.season_id, .division_id = cfg.division_id });
    state.active.?.selected_portal_id = 101;
    var info = (try state.makeInfo(a, cfg.activity_module_id)).?;
    defer info.deinit();
    try std.testing.expectEqualSlices(u32, &.{ 35030203, 350204 }, info.context_data.?.reincarnator_equipment.items);
    const next_start_equipment_count = state.active.?.equipment.items.len;
    try acquire(&state, a, cfg, 332201, &notify);
    try std.testing.expectEqual(next_start_equipment_count + 1, state.active.?.equipment.items.len);
    try std.testing.expect(std.mem.indexOfScalar(u32, &.{ 35030203, 350204 }, state.active.?.equipment.items[state.active.?.equipment.items.len - 1].info.item_id) != null);

    // Selling the successor resets the next run to the authored default set.
    _ = try state.recycleRole(cfg, state.active.?.roles[0].uid);
    var reset = (try state.settleGame(a, cfg, 1)).?;
    defer reset.deinit();
    try std.testing.expect(state.reincarnator_equipment == null);
    try std.testing.expect(state.leaveGame());
    try state.start(a, cfg, .{ .season_id = cfg.season_id, .division_id = cfg.division_id });
    try std.testing.expectEqualSlices(u32, &.{ 350202, 35030606 }, state.active.?.reincarnator_equipment.?.items());
}

test "GridFight Hunter contract uses frozen variants and retains the two-node delay through role and full-bench Orb saves" {
    const a = std.testing.allocator;
    const Protocol = @import("protocol").client;
    const Fixture = struct {
        fn freeze(state: *State, alloc: std.mem.Allocator, ids: []const u32) !void {
            var info = Protocol.cur_battle.SceneBattleInfo.init(alloc);
            defer info.deinit();
            info.battle_id = 1;
            info.stage_id = 70000003;
            info.grid_fight_data = Protocol.grid_fight_battle.GridFightInfo.init(alloc);
            for (ids, 0..) |id, i| {
                var role = Protocol.grid_fight_battle.RoleData.init(alloc);
                role.role_id = id;
                role.uid = @intCast(i + 1);
                role.pos_index = @intCast(i + 1);
                role.star = 1;
                try info.grid_fight_data.?.roles.append(role);
            }
            state.commitBattle(alloc, try info.encode(alloc), 1, 70000003);
        }
        fn remaining(state: *const State, alloc: std.mem.Allocator, cfg: Config) !u32 {
            var info = (try state.makeInfo(alloc, cfg.activity_module_id)).?;
            defer info.deinit();
            for (info.modifiers.?.modifiers.items) |modifier| {
                if (modifier.get_payload(.delayed_role)) |value| {
                    try std.testing.expectEqual(@as(u32, 1310), value.role_id);
                    try std.testing.expectEqual(state.active.?.portal_effects.hunter_role_uid, value.role_uid);
                    return value.remaining_nodes;
                }
            }
            return error.MissingDelayModifier;
        }
    };
    var cfg = try Config.load(a, "../resources/GridFightSeasonModule.json", "../resources/GridFightDivisionInfo.json");
    defer cfg.deinit();
    cfg.bootstrap.?.test_mode.enabled = false;
    var state = State{};
    defer state.deinit();
    var formations = Formation{};
    defer formations.deinit();
    var notify = TestWire.SyncUpdateResultScNotify.init(a);
    defer notify.deinit();
    try state.start(a, cfg, .{ .season_id = cfg.season_id, .division_id = cfg.division_id });
    state.active.?.selected_portal_id = 129;
    _ = try state.applyAcquisitionEffects(a, cfg, .portal, 129, &notify);
    _ = try state.addRole(1507, 1);
    _ = try state.addRole(15061, 1);
    try Fixture.freeze(&state, a, &.{ 1005, 15061 });
    _ = try state.applyBattleEffects(a, cfg, false, 50, &notify);
    try std.testing.expect(!state.active.?.portal_effects.hunter_rewarded);
    // A bench/current-roster member does not complete a missing battle member.
    // The accepted frozen battle can contain a later SilverWolf form instead.
    try Fixture.freeze(&state, a, &.{ 1005, 1507, 15063 });
    _ = try state.applyBattleEffects(a, cfg, false, 50, &notify);
    try std.testing.expect(state.active.?.portal_effects.hunter_rewarded);
    const firefly_uid = state.active.?.portal_effects.hunter_role_uid;
    try std.testing.expect(firefly_uid != 0);
    try std.testing.expectEqual(@as(usize, 4), state.active.?.role_count);
    try std.testing.expectEqual(@as(u32, 2), try Fixture.remaining(&state, a, cfg));
    _ = try state.applyBattleEffects(a, cfg, false, 50, &notify);
    try std.testing.expectEqual(@as(usize, 4), state.active.?.role_count);
    _ = try state.applyNodeStartEffects(a, cfg, &notify);
    try std.testing.expectEqual(@as(u32, 2), state.active.?.portal_effects.hunter_remaining);
    try state.recordBattleResult(1, 70000003, 2);
    var move = TestWire.UpdatePosCsReq.init(a);
    defer move.deinit();
    try move.positions.append(.{ .uid = firefly_uid, .pos_index = 1 });
    try std.testing.expectError(error.GridFightRoleDelayed, state.updatePositions(move));
    state.active.?.action_base += 100;
    _ = try state.applyNodeStartEffects(a, cfg, &notify);
    _ = try state.applyNodeStartEffects(a, cfg, &notify);
    try std.testing.expectEqual(@as(u32, 1), try Fixture.remaining(&state, a, cfg));
    try roundTrip(a, &state, cfg, &formations);
    try std.testing.expectEqual(@as(u32, 1), try Fixture.remaining(&state, a, cfg));
    try std.testing.expectError(error.GridFightRoleDelayed, state.updatePositions(move));
    state.active.?.action_base += 100;
    _ = try state.applyNodeStartEffects(a, cfg, &notify);
    try std.testing.expectEqual(@as(u32, 0), try Fixture.remaining(&state, a, cfg));
    try state.updatePositions(move);
    try std.testing.expectEqual(@as(u32, 1), (try owned(&state, firefly_uid)).pos_index);

    // Full bench uses the existing frozen-role Orb. Time continues in the bag;
    // claiming it after one node must retain the single remaining node.
    try state.start(a, cfg, .{ .season_id = cfg.season_id, .division_id = cfg.division_id });
    state.active.?.selected_portal_id = 129;
    _ = try state.applyAcquisitionEffects(a, cfg, .portal, 129, &notify);
    _ = try state.addRole(1205, 1);
    _ = try state.addRole(1006, 1);
    for (state.active.?.role_rules.entries.items) |entry| {
        if (state.active.?.role_count == 9) break;
        if (!entry.ordinary_pool or entry.role_id == 1310) continue;
        const exists = for (state.active.?.roles[0..state.active.?.role_count]) |role| {
            if (role.role_id == entry.role_id) break true;
        } else false;
        if (!exists) _ = try state.addRole(entry.role_id, 1);
    }
    try Fixture.freeze(&state, a, &.{ 1005, 1205, 1006 });
    _ = try state.applyBattleEffects(a, cfg, true, 100, &notify);
    const orb_uid = state.active.?.portal_effects.hunter_orb_uid;
    try std.testing.expect(orb_uid != 0);
    try std.testing.expectEqual(@as(u32, 0), state.active.?.portal_effects.hunter_role_uid);
    try state.recordBattleResult(1, 70000003, 1);
    state.active.?.action_base += 100;
    _ = try state.applyNodeStartEffects(a, cfg, &notify);
    try roundTrip(a, &state, cfg, &formations);
    try std.testing.expectEqual(orb_uid, state.active.?.portal_effects.hunter_orb_uid);
    _ = try state.recycleRole(cfg, state.active.?.roles[0].uid);
    var collected = (try state.collectOrb(a, cfg, orb_uid)).?;
    defer collected.deinit();
    move.positions.items[0].uid = state.active.?.portal_effects.hunter_role_uid;
    try std.testing.expect(move.positions.items[0].uid != 0);
    try std.testing.expectEqual(@as(u32, 1), try Fixture.remaining(&state, a, cfg));
    try std.testing.expectError(error.GridFightRoleDelayed, state.updatePositions(move));
    try std.testing.expect((try state.collectOrb(a, cfg, orb_uid)) == null);
    state.active.?.action_base += 100;
    _ = try state.applyNodeStartEffects(a, cfg, &notify);
    try state.updatePositions(move);
}
