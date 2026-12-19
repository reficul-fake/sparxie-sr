const std = @import("std");
const TestWire = @import("protocol").client.grid_fight;
const Config = @import("GridFightConfig.zig");
const State = @import("GridFightState.zig");
const Bench = @import("GridFightBenchEffects.zig");
const Save = @import("GridFightSave.zig");
const Formation = @import("GridFightFormation.zig");

fn roundBegin(state: *State, a: std.mem.Allocator, cfg: Config, notify: *TestWire.SyncUpdateResultScNotify) !usize {
    const current = &state.active.?;
    if (current.augment_required and current.selected_augment_id == null) current.selected_augment_id = current.augment_choices[0];
    const request = TestWire.HandlePendingActionCsReq{ .action_id = current.action_base + 3, .payload = .{ .round_begin = .{} } };
    if (state.repeatedAction(request)) return 0;
    try state.handleStage(request);
    return state.applyNodeStartEffects(a, cfg, notify);
}

fn move(state: *State, a: std.mem.Allocator, positions: []const TestWire.GridItemPosition) !void {
    var request = TestWire.UpdatePosCsReq.init(a);
    defer request.deinit();
    try request.positions.appendSlice(positions);
    try state.updatePositions(request);
}

fn rolePosition(state: *const State, uid: u32) !u32 {
    for (state.active.?.roles[0..state.active.?.role_count]) |role| if (role.uid == uid) return role.pos_index;
    return error.MissingRoleFixture;
}

fn boxPosition(state: *const State, uid: u32) !u32 {
    for (state.active.?.forges[0..state.active.?.forge_count]) |box| if (box.uid == uid and !box.opened) return box.pos_index;
    return error.MissingBoxFixture;
}

fn expectSnapshotSlots(state: *const State, a: std.mem.Allocator, cfg: Config, slots: u32) !void {
    var info = (try state.makeInfo(a, cfg.activity_module_id)).?;
    defer info.deinit();
    try std.testing.expectEqual(slots, info.components.items[0].get_payload(.player).?.max_bench_role_num);
}

test "GridFight temporary bench cap preserves overflow merges shared boxes moves orbs saved expiry and rollback" {
    const a = std.testing.allocator;
    var cfg = try Config.load(a, "../resources/GridFightSeasonModule.json", "../resources/GridFightDivisionInfo.json");
    defer cfg.deinit();
    cfg.bootstrap.?.test_mode.enabled = false;
    cfg.bootstrap.?.orb.all_colors = false;
    var state = State{};
    defer state.deinit();
    try state.start(a, cfg, .{ .season_id = cfg.season_id, .division_id = cfg.division_id });
    state.active.?.selected_portal_id = 101;

    const lifecycle = &cfg.lifecycle.?;
    const before_supply = for (lifecycle.routes.value) |route| {
        if (route.ID != state.active.?.initial.node.route_id or route.ChapterID != 1) continue;
        const next = lifecycle.next(route.ID, route.ChapterID, route.SectionID) orelse continue;
        if (next.ChapterID == 1 and std.mem.eql(u8, (try lifecycle.node(next)).NodeType, "Supply")) break route;
    } else return error.MissingSupplyFixture;
    state.active.?.initial.node.chapter_id = before_supply.ChapterID;
    state.active.?.initial.node.section_id = before_supply.SectionID;
    state.active.?.initial.node.stage_id = (try lifecycle.node(before_supply)).StageID;

    var role_ids: [3]u32 = undefined;
    var chosen: usize = 0;
    for (state.active.?.role_rules.entries.items) |entry| {
        if (!entry.ordinary_pool or entry.max_star < 2) continue;
        role_ids[chosen] = entry.role_id;
        chosen += 1;
        if (chosen == role_ids.len) break;
    }
    try std.testing.expectEqual(role_ids.len, chosen);
    _ = try state.addRole(role_ids[0], 1);
    _ = try state.addRole(role_ids[0], 1);
    var setup = TestWire.UpdateSource.init(a);
    defer setup.deinit();
    try state.applyGrant(a, cfg, .{ .item_id = 99999 }, &setup);
    const first_box = state.active.?.forges[0].uid;
    const overflow_role = try state.addRole(role_ids[1], 1);
    try state.applyGrant(a, cfg, .{ .item_id = 99999 }, &setup);
    const overflow_box = state.active.?.forges[1].uid;
    const original_slots = Bench.activeSlots(state.active.?);
    try std.testing.expectEqual(@as(u32, 5), Bench.occupiedCount(state.active.?));
    try std.testing.expectEqual(@as(u32, 17), try rolePosition(&state, overflow_role.role.uid));
    try std.testing.expectEqual(@as(u32, 18), try boxPosition(&state, overflow_box));

    state.active.?.augment_required = true;
    state.active.?.augment_choices = .{ 101901, 101901, 101901 };
    state.active.?.augment_choice_count = 1;
    _ = try state.selectAugment(.{ .action_id = state.active.?.action_base + 2, .payload = .{ .select_augment = .{ .augment_id = 101901 } } });
    var notify = TestWire.SyncUpdateResultScNotify.init(a);
    defer notify.deinit();
    _ = try state.applyAcquisitionEffects(a, cfg, .augment, 101901, &notify);
    const acquired = notify.sources.items[0].updates.items[0];
    const bytes = try acquired.encode(a);
    defer a.free(bytes);
    try std.testing.expectEqualSlices(u8, &.{ 0xd8, 0x79, 0x03 }, bytes);
    try std.testing.expectEqual(@as(u32, 3), Bench.activeSlots(state.active.?));
    try std.testing.expectEqual(@as(u32, 5), Bench.occupiedCount(state.active.?));
    try std.testing.expectEqual(@as(u32, 17), try rolePosition(&state, overflow_role.role.uid));
    try std.testing.expectEqual(@as(u32, 18), try boxPosition(&state, overflow_box));
    try expectSnapshotSlots(&state, a, cfg, 3);
    try std.testing.expectError(error.GridFightBenchFull, state.addRole(role_ids[2], 1));
    try std.testing.expectError(error.GridFightBenchFull, state.applyGrant(a, cfg, .{ .item_id = 99999 }, &setup));

    // A virtual incoming copy can merge with existing bench copies despite
    // grandfathered overflow. No existing role or unopened box is displaced.
    const merged = try state.addRole(role_ids[0], 1);
    try std.testing.expectEqual(@as(u32, 2), merged.role.star);
    try std.testing.expectEqual(@as(u32, 4), Bench.occupiedCount(state.active.?));
    try std.testing.expectEqual(@as(u32, 18), try boxPosition(&state, overflow_box));
    try move(&state, a, &.{.{ .uid = overflow_role.role.uid, .pos_index = 1 }});
    try std.testing.expectEqual(@as(u32, 3), Bench.occupiedCount(state.active.?));
    try std.testing.expectError(error.GridFightBenchFull, move(&state, a, &.{.{ .uid = overflow_role.role.uid, .pos_index = 19 }}));
    try std.testing.expectEqual(@as(u32, 1), try rolePosition(&state, overflow_role.role.uid));
    try move(&state, a, &.{
        .{ .uid = merged.role.uid, .pos_index = 1 },
        .{ .uid = overflow_role.role.uid, .pos_index = merged.role.pos_index },
    });
    try move(&state, a, &.{.{ .uid = overflow_box, .pos_index = 22 }});
    // Cell15 is free, but the retained box22 still consumes one of three slots.
    try std.testing.expectEqual(@as(u32, 3), Bench.occupiedCount(state.active.?));
    try std.testing.expectError(error.GridFightBenchFull, state.addRole(role_ids[2], 1));

    var overflow = TestWire.UpdateSource.init(a);
    defer overflow.deinit();
    try state.grantRoleOrOrb(a, cfg, role_ids[2], 1, &overflow);
    const orb_uid = state.active.?.orbs.items[state.active.?.orbs.items.len - 1].uid;
    try std.testing.expectError(error.GridFightBenchFull, state.collectOrb(a, cfg, orb_uid));
    _ = try state.useForge(.{ .forge_uid = first_box, .selection_index = 0 });
    try std.testing.expectEqual(@as(u32, 2), Bench.occupiedCount(state.active.?));
    var collected = (try state.collectOrb(a, cfg, orb_uid)).?;
    defer collected.deinit();
    try std.testing.expectEqual(@as(u32, 3), Bench.occupiedCount(state.active.?));
    const collected_role = for (state.active.?.roles[0..state.active.?.role_count]) |role| {
        if (role.role_id == role_ids[2]) break role;
    } else return error.MissingCollectedRoleFixture;
    try std.testing.expectEqual(@as(u32, 15), collected_role.pos_index);
    _ = try state.recycleRole(cfg, collected_role.uid);
    try state.applyGrant(a, cfg, .{ .item_id = 99999 }, &setup);
    try std.testing.expectEqual(@as(u32, 3), Bench.occupiedCount(state.active.?));
    try std.testing.expectEqual(@as(u32, 22), try boxPosition(&state, overflow_box));
    const before_expiry_equipment = state.active.?.equipment.items.len;

    // Acquisition RoundBegin, saves and duplicate requests do not tick the cap.
    try std.testing.expectEqual(@as(usize, 0), try roundBegin(&state, a, cfg, &notify));
    try std.testing.expectEqual(@as(u32, 3), state.active.?.bench_effects.remaining_nodes);
    var formations = Formation{};
    defer formations.deinit();
    const saved = try Save.encode(a, &state, &formations, cfg);
    defer a.free(saved);
    try Save.decode(a, saved, &state, &formations, cfg);
    try std.testing.expectEqual(@as(u32, 3), state.active.?.bench_effects.remaining_nodes);
    try std.testing.expectEqual(@as(u32, 22), try boxPosition(&state, overflow_box));
    try expectSnapshotSlots(&state, a, cfg, 3);
    try std.testing.expectEqual(@as(usize, 0), try roundBegin(&state, a, cfg, &notify));
    const acquired_action = state.active.?.action_base;
    try std.testing.expect(try state.advanceNode(a, cfg));
    try std.testing.expectEqual(acquired_action + 4, state.active.?.action_base);
    _ = try roundBegin(&state, a, cfg, &notify);
    try std.testing.expectEqual(@as(u32, 2), state.active.?.bench_effects.remaining_nodes);
    try std.testing.expectEqual(before_expiry_equipment, state.active.?.equipment.items.len);
    try std.testing.expect(try state.advanceNode(a, cfg));
    _ = try roundBegin(&state, a, cfg, &notify);
    try std.testing.expectEqual(@as(u32, 1), state.active.?.bench_effects.remaining_nodes);

    // Failure after restoring the slots must roll back both the limit and the
    // pending reward, so the same accepted node can be retried successfully.
    try std.testing.expect(try state.advanceNode(a, cfg));
    var previous = try state.snapshotActive();
    defer State.discardActive(&previous);
    var failed_cfg = cfg;
    failed_cfg.rewards = null;
    {
        var failed = TestWire.SyncUpdateResultScNotify.init(a);
        defer failed.deinit();
        try std.testing.expectError(error.MissingGridFightRewards, roundBegin(&state, a, failed_cfg, &failed));
        state.restoreActive(&previous);
    }
    try std.testing.expectEqual(@as(u32, 1), state.active.?.bench_effects.remaining_nodes);
    try std.testing.expectEqual(@as(u32, 3), Bench.activeSlots(state.active.?));
    _ = try roundBegin(&state, a, cfg, &notify);
    try std.testing.expectEqual(@as(u32, 0), state.active.?.bench_effects.remaining_nodes);
    try std.testing.expectEqual(original_slots, Bench.activeSlots(state.active.?));
    try expectSnapshotSlots(&state, a, cfg, original_slots);
    try std.testing.expectEqual(before_expiry_equipment + 2, state.active.?.equipment.items.len);
    for (state.active.?.equipment.items[before_expiry_equipment..]) |item| {
        try std.testing.expectEqualStrings("Basic", (try state.active.?.equipment_rules.equipment(item.info.item_id)).EquipCategory);
    }
    const payout = notify.sources.items[notify.sources.items.len - 1];
    try std.testing.expectEqual(@as(u32, 10), payout.source_kind);
    try std.testing.expectEqual(@as(u32, 101901), payout.source_args.items[0]);
    try std.testing.expectEqual(@as(usize, 3), payout.updates.items.len);
    try std.testing.expectEqual(@as(?u32, original_slots), payout.updates.items[0].get_payload(.max_bench_role_num));
    _ = try roundBegin(&state, a, cfg, &notify);
    try std.testing.expectEqual(before_expiry_equipment + 2, state.active.?.equipment.items.len);
    _ = try state.addRole(role_ids[2], 1);
    try std.testing.expectEqual(@as(u32, 4), Bench.occupiedCount(state.active.?));
    var repeated = TestWire.UpdateSource.init(a);
    defer repeated.deinit();
    try Bench.onAcquire(&state, &repeated);
    try std.testing.expectEqual(@as(usize, 0), repeated.updates.items.len);
    try std.testing.expectEqual(original_slots, Bench.activeSlots(state.active.?));
}

const Population = @import("GridFightPopulationEffects.zig");

fn place(state: *State, a: std.mem.Allocator, positions: []const TestWire.GridItemPosition) !void {
    var request = TestWire.UpdatePosCsReq.init(a);
    defer request.deinit();
    try request.positions.appendSlice(positions);
    try state.updatePositions(request);
}

fn position(state: *const State, uid: u32) !u32 {
    for (state.active.?.roles[0..state.active.?.role_count]) |role| if (role.uid == uid) return role.pos_index;
    return error.MissingFixtureRole;
}

test "GridFight Moze owned strategy exempts population only and survives bench moves and save" {
    const a = std.testing.allocator;
    var cfg = try Config.load(a, "../resources/GridFightSeasonModule.json", "../resources/GridFightDivisionInfo.json");
    defer cfg.deinit();
    cfg.bootstrap.?.test_mode.enabled = false;
    cfg.bootstrap.?.orb.all_colors = false;
    cfg.bootstrap.?.player.level = 1;
    cfg.bootstrap.?.player.role_max_num = cfg.progression.?.level(1).?.role_max_num;
    var state = State{};
    defer state.deinit();
    try state.start(a, cfg, .{ .season_id = cfg.season_id, .division_id = cfg.division_id });
    try std.testing.expectEqual(@as(u32, 1), state.active.?.role_max_num);
    var ordinary_ids: [2]u32 = undefined;
    var count: usize = 0;
    for (cfg.shop.?.roles.items) |role| {
        if (role.role_id == 1223 or !role.ordinary_pool or !cfg.shop.?.eligible(role, cfg.activity_module_id, &.{})) continue;
        ordinary_ids[count] = role.role_id;
        count += 1;
        if (count == ordinary_ids.len) break;
    }
    try std.testing.expectEqual(ordinary_ids.len, count);
    const ordinary = try state.addRole(ordinary_ids[0], 1);
    const moze = try state.addRole(1223, 1);
    const extra = try state.addRole(ordinary_ids[1], 1);
    try state.active.?.unlocked_experts.append(1223);

    // Unlocking the Expert alone never grants the strategy's exemption. A
    // rejected complete placement leaves both intended moves uncommitted.
    const deployment = [_]TestWire.GridItemPosition{
        .{ .uid = ordinary.role.uid, .pos_index = 1 },
        .{ .uid = moze.role.uid, .pos_index = 5 },
    };
    try std.testing.expectError(error.GridFightPopulationFull, place(&state, a, &deployment));
    try std.testing.expectEqual(@as(u32, 14), try position(&state, ordinary.role.uid));
    try std.testing.expectEqual(@as(u32, 15), try position(&state, moze.role.uid));
    try state.active.?.augments.append(253501);
    try place(&state, a, &deployment);
    try std.testing.expectEqual(@as(u32, 1), try position(&state, ordinary.role.uid));
    try std.testing.expectEqual(@as(u32, 5), try position(&state, moze.role.uid));
    try std.testing.expectEqual(@as(u32, 1), Population.deployedCount(&state.active.?, state.active.?.roles[0..state.active.?.role_count]));
    try std.testing.expectEqual(@as(u32, 1), state.active.?.role_max_num);
    try std.testing.expectError(error.GridFightPopulationFull, place(&state, a, &.{.{ .uid = extra.role.uid, .pos_index = 2 }}));
    try std.testing.expectEqual(@as(u32, 16), try position(&state, extra.role.uid));

    // Returning Moze to a real bench cell still uses that physical cell. Save
    // restores ordinary owned AugmentIDs, so redeploying retains the exemption.
    try place(&state, a, &.{.{ .uid = moze.role.uid, .pos_index = 15 }});
    var formations = Formation{};
    defer formations.deinit();
    const saved = try Save.encode(a, &state, &formations, cfg);
    defer a.free(saved);
    try Save.decode(a, saved, &state, &formations, cfg);
    try std.testing.expectEqual(@as(u32, 15), try position(&state, moze.role.uid));
    try place(&state, a, &.{.{ .uid = moze.role.uid, .pos_index = 5 }});
    try std.testing.expectEqual(@as(u32, 1), Population.deployedCount(&state.active.?, state.active.?.roles[0..state.active.?.role_count]));
    try place(&state, a, &.{.{ .uid = ordinary.role.uid, .pos_index = 14 }});
    // A Moze-only board has zero charged population but is still a present
    // deployed role; the separate battle-presence predicate must retain him.
    try std.testing.expectEqual(@as(u32, 0), Population.deployedCount(&state.active.?, state.active.?.roles[0..state.active.?.role_count]));
    try std.testing.expectEqual(@as(u32, 5), try position(&state, moze.role.uid));
    try place(&state, a, &.{.{ .uid = extra.role.uid, .pos_index = 1 }});
    try std.testing.expectError(error.GridFightPopulationFull, place(&state, a, &.{.{ .uid = ordinary.role.uid, .pos_index = 2 }}));
    try std.testing.expectEqual(@as(u32, 14), try position(&state, ordinary.role.uid));
}
