const SessionTest = @import("SessionTestSupport.zig");
const std = @import("std");
const protocol = @import("protocol");
const TestWire = protocol.client.grid_fight;
const Config = @import("GridFightConfig.zig");
const State = @import("GridFightState.zig");
const Save = @import("GridFightSave.zig");
const Formation = @import("GridFightFormation.zig");
const Session = @import("Session.zig");
const Cache = @import("manager/config_mgr.zig").GameConfigCache;
const Kcp = @import("Kcp.zig");
const Packet = @import("Packet.zig");

fn output(_: *anyopaque, _: []const u8) void {
    @panic("unexpected KCP flush");
}

fn send(a: std.mem.Allocator, session: *Session, req: TestWire.HandlePendingActionCsReq) !void {
    const body = try req.encode(a);
    defer a.free(body);
    const packet = try Packet.encode(8477, &.{}, body, a);
    defer a.free(packet);
    try session.onMessage(packet);
}
fn updatesAt(a: std.mem.Allocator, kcp: *const Kcp, index: usize) !TestWire.SyncUpdateResultScNotify {
    var bytes = std.ArrayList(u8).init(a);
    defer bytes.deinit();
    var number: usize = 0;
    for (kcp.snd_queue.items) |part| {
        if (number == index) try bytes.appendSlice(part.data);
        if (part.frg != 0) continue;
        if (number == index) {
            var packet = (try Packet.parse(bytes.items, a)).?;
            defer packet.packet.deinit();
            try std.testing.expectEqual(@as(u16, 8711), packet.packet.cmd_id);
            return packet.packet.getProto(TestWire.SyncUpdateResultScNotify, a);
        }
        number += 1;
    }
    return error.MissingExtraAugmentUpdates;
}
fn load(a: std.mem.Allocator) !Config {
    var cfg = try Config.load(a, "../resources/GridFightSeasonModule.json", "../resources/GridFightDivisionInfo.json");
    cfg.bootstrap.?.test_mode.enabled = false;
    cfg.bootstrap.?.orb.all_colors = false;
    cfg.bootstrap.?.augment_max_roll_times = 3;
    cfg.rewards.?.initial_pools.clearRetainingCapacity();
    return cfg;
}
fn startNode(cfg: *Config, oc: bool, chapter: u32, section: u32) !void {
    const node = if (oc) &cfg.bootstrap.?.over_charge else &cfg.bootstrap.?.normal;
    for (cfg.lifecycle.?.routes.value) |route| {
        if (route.ID != node.route_id or route.ChapterID != chapter or route.SectionID != section) continue;
        node.chapter_id = chapter;
        node.section_id = section;
        node.stage_id = (try cfg.lifecycle.?.node(route)).StageID;
        return;
    }
    return error.MissingExtraAugmentNode;
}
fn expectMasterIncome(notify: TestWire.SyncUpdateResultScNotify, selected_id: u32, balance: u32) !void {
    var own_activation: bool = false;
    var master_income: bool = false;
    for (notify.sources.items) |source| {
        if (source.source_kind == 10 and source.source_args.items.len != 0 and source.source_args.items[0] == selected_id) own_activation = true;
        if (source.source_kind == 11 and source.source_args.items.len != 0 and source.source_args.items[0] == 147) {
            for (source.updates.items) |update| if (update.get_payload(.gold_total)) |gold| {
                try std.testing.expectEqual(balance, gold);
                master_income = true;
            };
        }
    }
    try std.testing.expect(own_activation);
    try std.testing.expect(master_income);
}

test "GridFight extra augment Portal122 initializes configured opening rerolls saves and finishes once" {
    const a = std.testing.allocator;
    var cache: Cache = undefined;
    cache.grid_fight_config = try load(a);
    defer cache.grid_fight_config.?.deinit();
    const cfg = &cache.grid_fight_config.?;
    try startNode(cfg, false, 2, 6);
    // This check isolates choice routing from unrelated inventory-choice
    // rewards, while retaining the real catalog, metadata and Portal rules.
    for (cfg.effects.?.rules.items) |*rule| if (rule.source == .augment) rule.rewards.clearRetainingCapacity();
    var context: u8 = 0;
    var kcp = try Kcp.init(a, 1, 2, &context, output);
    defer kcp.deinit();
    var session = Session.init(std.net.Address.initIp4(.{ 127, 0, 0, 1 }, 0), &kcp, a, a, &cache);
    defer session.deinit();
    const state = &session.grid_fight_state;
    try state.start(a, cfg.*, .{ .season_id = cfg.season_id, .division_id = cfg.division_id });
    try std.testing.expect(!state.active.?.augment_required);
    state.active.?.portal_choices[0] = 122;
    const portal = TestWire.HandlePendingActionCsReq{ .action_id = 1, .payload = .{ .select_portal = .{ .portal_id = 122 } } };
    try send(a, &session, portal);
    var pending = (try state.makePendingAction(a)).?;
    defer pending.deinit();
    try std.testing.expectEqual(@as(u32, 2), pending.action_id);
    try std.testing.expectEqual(@as(usize, 3), pending.get_payload(.augment_selection).?.candidates.items.len);
    const original = state.active.?.augment_choices;
    try send(a, &session, .{ .action_id = 2, .payload = .{ .reroll_augment = .{ .augment_id = original[0] } } });
    try std.testing.expect(state.active.?.augment_choices[0] != original[0]);
    try std.testing.expectEqualSlices(u32, original[1..], state.active.?.augment_choices[1..]);
    const rerolled = state.active.?.augment_choices;
    var formations = Formation{};
    defer formations.deinit();
    const saved = try Save.encode(a, state, &formations, cfg.*);
    defer a.free(saved);
    try Save.decode(a, saved, state, &formations, cfg.*);
    try std.testing.expectEqualSlices(u32, &rerolled, &state.active.?.augment_choices);
    try std.testing.expectEqual(@as(u32, 1), state.active.?.augment_roll_times[0]);
    const duplicate_portal = SessionTest.messageCount(&kcp);
    try send(a, &session, portal);
    try std.testing.expectEqual(duplicate_portal + 1, SessionTest.messageCount(&kcp));
    try std.testing.expectEqualSlices(u32, &rerolled, &state.active.?.augment_choices);
    const choose = TestWire.HandlePendingActionCsReq{ .action_id = 2, .payload = .{ .select_augment = .{ .augment_id = rerolled[0] } } };
    try send(a, &session, choose);
    try std.testing.expectEqual(@as(usize, 1), state.active.?.augments.items.len);
    const balance = state.active.?.gold;
    const duplicate_choice = SessionTest.messageCount(&kcp);
    try send(a, &session, choose);
    try std.testing.expectEqual(duplicate_choice + 1, SessionTest.messageCount(&kcp));
    try std.testing.expectEqual(balance, state.active.?.gold);
    try send(a, &session, .{ .action_id = 3, .payload = .{ .round_begin = .{} } });
    try send(a, &session, .{ .action_id = 4, .payload = .{ .return_preparation = .{} } });
    try std.testing.expect(state.active.?.preparation_ready);
    try std.testing.expectEqual(@as(u32, 2), state.active.?.initial.node.chapter_id);
    try std.testing.expectEqual(@as(u32, 6), state.active.?.initial.node.section_id);
    try std.testing.expect((try state.makePendingAction(a)) == null);
}

test "GridFight extra augment Portal147 rewards ordinary and extra acquisitions and reaches OC boss" {
    const a = std.testing.allocator;
    var cache: Cache = undefined;
    cache.grid_fight_config = try load(a);
    defer cache.grid_fight_config.?.deinit();
    const cfg = &cache.grid_fight_config.?;
    const first = try cfg.lifecycle.?.firstAugment(cfg.bootstrap.?.normal.route_id, 1);
    try startNode(cfg, false, first.ChapterID, first.SectionID);
    var context: u8 = 0;
    var kcp = try Kcp.init(a, 1, 2, &context, output);
    defer kcp.deinit();
    var session = Session.init(std.net.Address.initIp4(.{ 127, 0, 0, 1 }, 0), &kcp, a, a, &cache);
    defer session.deinit();
    const state = &session.grid_fight_state;
    const start = TestWire.StartGameCsReq{ .season_id = cfg.season_id, .division_id = cfg.division_id };
    try state.start(a, cfg.*, start);
    state.active.?.portal_choices[0] = 147;
    try send(a, &session, .{ .action_id = 1, .payload = .{ .select_portal = .{ .portal_id = 147 } } });
    // Known empty-acquire fixtures expose loss of the strategy's own activation
    // if the environment reward is counted before the activation fallback.
    state.active.?.augment_choices[0] = 100501;
    const first_gold = state.active.?.gold;
    const first_at = SessionTest.messageCount(&kcp);
    try send(a, &session, .{ .action_id = 2, .payload = .{ .select_augment = .{ .augment_id = 100501 } } });
    var ordinary = try updatesAt(a, &kcp, first_at + 1);
    defer ordinary.deinit();
    try expectMasterIncome(ordinary, 100501, first_gold + 2);
    try std.testing.expectEqual(first_gold + 2, state.active.?.gold);
    // Two historical owned strategies make the extra selection the fourth.
    // Updating the node fixture then uses the production node-entry path.
    try state.active.?.augments.appendSlice(&.{ 100101, 100201 });
    try startNode(cfg, false, 3, 4);
    state.active.?.initial.node = cfg.bootstrap.?.normal;
    try std.testing.expect(try state.advanceNode(a, cfg.*));
    try std.testing.expectEqual(@as(u32, 5), state.active.?.initial.node.section_id);
    try std.testing.expect(!cfg.catalog.?.isAugmentNode(state.active.?.initial.node.route_id, 3, 5));
    var extra = (try state.makePendingAction(a)).?;
    defer extra.deinit();
    try std.testing.expect(extra.get_payload(.augment_selection) != null);
    for (extra.get_payload(.augment_selection).?.candidates.items) |candidate| try std.testing.expect(std.mem.indexOfScalar(u32, state.active.?.augments.items, candidate.augment_id) == null);
    state.active.?.augment_choices[0] = 301601;
    const before_extra = state.active.?.gold;
    const extra_at = SessionTest.messageCount(&kcp);
    const choose = TestWire.HandlePendingActionCsReq{ .action_id = extra.action_id, .payload = .{ .select_augment = .{ .augment_id = 301601 } } };
    try send(a, &session, choose);
    var bonus = try updatesAt(a, &kcp, extra_at + 1);
    defer bonus.deinit();
    try expectMasterIncome(bonus, 301601, before_extra + 8);
    try std.testing.expectEqual(@as(usize, 4), state.active.?.augments.items.len);
    const duplicate_at = SessionTest.messageCount(&kcp);
    try send(a, &session, choose);
    try std.testing.expectEqual(duplicate_at + 1, SessionTest.messageCount(&kcp));
    try std.testing.expectEqual(before_extra + 8, state.active.?.gold);

    try startNode(cfg, true, 3, 4);
    cfg.bootstrap.?.test_mode.enabled = true;
    cfg.bootstrap.?.test_mode.chapter_id = 3;
    try state.start(a, cfg.*, .{ .season_id = cfg.season_id, .division_id = cfg.division_id, .is_over_charge_mode = true });
    state.active.?.initial.node = cfg.bootstrap.?.over_charge;
    state.active.?.selected_portal_id = 147;
    try state.active.?.augments.appendSlice(&cfg.bootstrap.?.test_mode.augment_choices);
    try std.testing.expect(try state.advanceNode(a, cfg.*));
    try std.testing.expect(state.active.?.augment_required);
    const node = state.active.?.initial.node;
    const boss = try cfg.battle_config.?.stage(node.route_id, node.chapter_id, node.section_id);
    try std.testing.expect(boss.is_boss);
    var oc = (try state.makePendingAction(a)).?;
    defer oc.deinit();
    try std.testing.expectEqual(@as(usize, 3), oc.get_payload(.augment_selection).?.candidates.items.len);
    for (oc.get_payload(.augment_selection).?.candidates.items) |candidate| {
        try std.testing.expect(std.mem.indexOfScalar(u32, state.active.?.augments.items, candidate.augment_id) == null);
        try std.testing.expectEqual(@as(u32, 0), candidate.max_roll_times);
    }
}

const foresightWire = @import("protocol").client.grid_fight;

const Foresight = @import("GridFightForesightEffects.zig");

fn rpc(a: std.mem.Allocator, session: *Session, id: u16, body: []u8) !void {
    const packet = try Packet.encode(id, &.{}, body, a);
    defer a.free(packet);
    try session.onMessage(packet);
}
fn sendAugmentAction(a: std.mem.Allocator, session: *Session, request: foresightWire.HandlePendingActionCsReq) !void {
    const body = try request.encode(a);
    defer a.free(body);
    try rpc(a, session, 8477, body);
}
// Expected configuration failure exercises the same real transaction handler
// directly; Session's outer error logger is reserved for unexpected RPC errors.
fn failingTransaction(a: std.mem.Allocator, session: *Session, request: foresightWire.HandlePendingActionCsReq) !void {
    const body = try request.encode(a);
    defer a.free(body);
    const frame = try Packet.encode(8477, &.{}, body, a);
    defer a.free(frame);
    var parsed = (try Packet.parse(frame, a)).?;
    defer parsed.packet.deinit();
    try @import("services/grid_fight.zig").onHandlePendingAction(session, &parsed.packet, a);
}
fn syncAt(a: std.mem.Allocator, kcp: *const Kcp, index: usize) !foresightWire.SyncUpdateResultScNotify {
    var bytes = std.ArrayList(u8).init(a);
    defer bytes.deinit();
    var message: usize = 0;
    for (kcp.snd_queue.items) |part| {
        if (message == index) try bytes.appendSlice(part.data);
        if (part.frg != 0) continue;
        if (message == index) {
            var packet = (try Packet.parse(bytes.items, a)).?;
            defer packet.packet.deinit();
            try std.testing.expectEqual(@as(u16, 8711), packet.packet.cmd_id);
            return packet.packet.getProto(foresightWire.SyncUpdateResultScNotify, a);
        }
        message += 1;
    }
    return error.MissingForesightSync;
}
fn saveRestore(a: std.mem.Allocator, session: *Session, config: Config) !void {
    const saved = try Save.encode(a, &session.grid_fight_state, &session.grid_fight_formations, config);
    defer a.free(saved);
    try Save.decode(a, saved, &session.grid_fight_state, &session.grid_fight_formations, config);
}
fn restrictPool(config: *Config, full: anytype, opening: bool, prismatic: u32) !void {
    const pool = &config.catalog.?.augment_pool;
    pool.clearRetainingCapacity();
    for (full.items) |row| {
        if (row.quality == .Gold and opening and row.id != 203201) continue;
        if (row.quality == .Prismatic and row.id != prismatic and row.id != 303601 and row.id != 302201) continue;
        try pool.append(row);
    }
}
fn contains(state: *const State, id: u32) bool {
    return std.mem.indexOfScalar(u32, state.active.?.augments.items, id) != null;
}
fn hasActivation(sync: foresightWire.SyncUpdateResultScNotify, id: u32) bool {
    for (sync.sources.items) |source| {
        if (source.source_kind == 10 and source.source_args.items.len == 1 and source.source_args.items[0] == id) return true;
    }
    return false;
}
fn expectNoNormalSelection(sync: foresightWire.SyncUpdateResultScNotify, base: u32) !void {
    for (sync.sources.items) |source| for (source.updates.items) |update| {
        if (update.get_payload(.pending_action)) |pending| {
            try std.testing.expect(pending.action_id != base + 2 or pending.get_payload(.augment_selection) == null);
        }
    };
}
fn consumeIndependent(a: std.mem.Allocator, session: *Session) !void {
    const state = &session.grid_fight_state;
    while (true) {
        var pending = (try state.makePendingAction(a)) orelse return;
        defer pending.deinit();
        const choices = pending.get_payload(.augment_selection) orelse return;
        try std.testing.expect(pending.action_id != state.active.?.action_base + 2);
        try std.testing.expectEqual(@as(usize, 3), choices.candidates.items.len);
        try std.testing.expectEqual(@as(u32, 3), choices.candidates.items[0].max_roll_times);
        try sendAugmentAction(a, session, .{ .action_id = pending.action_id, .payload = .{ .select_augment = .{ .augment_id = choices.candidates.items[0].augment_id } } });
    }
}
// The completed-battle fixture feeds the real8619 transition without testing
// combat math or generating a PVE victory packet/income as part of this check.
fn finishNode(a: std.mem.Allocator, session: *Session) !usize {
    const state = &session.grid_fight_state;
    while (!state.active.?.preparation_ready) {
        try consumeIndependent(a, session);
        var pending = (try state.makePendingAction(a)) orelse return error.MissingForesightStageAction;
        defer pending.deinit();
        if (pending.get_payload(.round_begin) != null) {
            try sendAugmentAction(a, session, .{ .action_id = pending.action_id, .payload = .{ .round_begin = .{} } });
        } else if (pending.get_payload(.return_preparation) != null) {
            try sendAugmentAction(a, session, .{ .action_id = pending.action_id, .payload = .{ .return_preparation = .{} } });
        } else return error.UnexpectedForesightChoice;
    }
    const stage = state.active.?.initial.node.stage_id;
    state.commitBattle(a, try a.alloc(u8, 0), state.next_battle_id, stage);
    try state.recordBattleResult(state.battle.?.battle_id, stage, 1);
    const before = SessionTest.messageCount(session.kcp);
    try rpc(a, session, 8619, &.{});
    try std.testing.expectEqual(before + 2, SessionTest.messageCount(session.kcp));
    return before + 1;
}

test "GridFight Foresight automatically grants filtered tiers while preserving independent investments save rollback and node transactions" {
    const a = std.testing.allocator;
    var cache: Cache = undefined;
    cache.grid_fight_config = try Config.load(a, "../resources/GridFightSeasonModule.json", "../resources/GridFightDivisionInfo.json");
    defer cache.grid_fight_config.?.deinit();
    const config = &cache.grid_fight_config.?;
    config.bootstrap.?.test_mode = .{ .enabled = true, .augment_choices = .{ 303601, 100101, 100301 } };
    config.bootstrap.?.orb.all_colors = false;
    config.rewards.?.initial_pools.clearRetainingCapacity();
    const full_pool = config.catalog.?.augment_pool;
    config.catalog.?.augment_pool = @TypeOf(full_pool).init(a);
    defer {
        config.catalog.?.augment_pool.deinit();
        config.catalog.?.augment_pool = full_pool;
    }
    // Fix the opening Gold to real203201 and the next Prismatic to real302201.
    // Keep their actual independent-investment rules and Portal147 income.
    // Unrelated Silver/Gold inventory payouts are outside this routing fixture.
    for (config.effects.?.rules.items) |*rule| {
        if (rule.source != .augment or rule.event != .acquire) continue;
        for (full_pool.items) |entry| {
            if (entry.id == rule.id and entry.quality != .Prismatic) rule.rewards.clearRetainingCapacity();
        }
    }
    try restrictPool(config, full_pool, true, 302201);
    var context: u8 = 0;
    var kcp = try Kcp.init(a, 1, 2, &context, output);
    defer kcp.deinit();
    var session = Session.init(std.net.Address.initIp4(.{ 127, 0, 0, 1 }, 0), &kcp, a, a, &cache);
    defer session.deinit();
    const state = &session.grid_fight_state;
    try state.start(a, config.*, .{ .season_id = config.season_id, .division_id = config.division_id });
    state.active.?.selected_portal_id = 147;
    state.active.?.gold = 100;
    const invasion = state.active.?.initial.node.invasion_level;
    const opening = foresightWire.HandlePendingActionCsReq{ .action_id = 2, .payload = .{ .select_augment = .{ .augment_id = 303601 } } };
    const opening_at = SessionTest.messageCount(&kcp);
    try sendAugmentAction(a, &session, opening);
    try std.testing.expectEqualSlices(u32, &.{ 303601, 203201 }, state.active.?.augments.items);
    try std.testing.expectEqual(@as(u32, 121), state.active.?.gold); //15 +147(count1)*2 +147(count2)*2.
    try std.testing.expect(state.active.?.foresight_effects.opening_paid);
    try std.testing.expect(state.active.?.foresight_effects.pending_augment_id == null);
    try std.testing.expectEqual(@as(?u32, 303601), state.active.?.selected_augment_id);
    var opening_sync = try syncAt(a, &kcp, opening_at + 1);
    defer opening_sync.deinit();
    var income: [2]u32 = undefined;
    var incomes: usize = 0;
    for (opening_sync.sources.items) |source| {
        if (source.source_kind != 11 or source.source_args.items.len != 1 or source.source_args.items[0] != 147) continue;
        for (source.updates.items) |update| if (update.get_payload(.gold_total)) |gold| {
            try std.testing.expect(incomes < income.len);
            income[incomes] = gold;
            incomes += 1;
        };
    }
    try std.testing.expectEqual(@as(usize, 2), incomes);
    try std.testing.expectEqualSlices(u32, &.{ 117, 121 }, &income);
    try saveRestore(a, &session, config.*);
    const repeated_at = SessionTest.messageCount(&kcp);
    try sendAugmentAction(a, &session, opening);
    try std.testing.expectEqual(repeated_at + 1, SessionTest.messageCount(&kcp));
    try std.testing.expectEqual(@as(u32, 121), state.active.?.gold);
    try consumeIndependent(a, &session); //203201 still offers its Silver choice.
    try std.testing.expect(!contains(state, 302201));
    try restrictPool(config, full_pool, false, 302201);

    // Normal BackToPrepare node publication pays once even with fixed test UI.
    var visited: usize = 0;
    var automatic_at: usize = 0;
    while (state.active.?.initial.node.chapter_id != 2 or state.active.?.initial.node.section_id != 2) {
        automatic_at = try finishNode(a, &session);
        visited += 1;
        try std.testing.expect(visited < 12);
    }
    try std.testing.expect(contains(state, 302201));
    try std.testing.expect(!state.active.?.augment_required);
    try std.testing.expectEqual(@as(usize, 0), state.active.?.augment_choice_count);
    try std.testing.expect(state.augment_rounds == null);
    try std.testing.expectEqual(invasion, state.active.?.initial.node.invasion_level);
    var automatic = try syncAt(a, &kcp, automatic_at);
    defer automatic.deinit();
    try std.testing.expect(hasActivation(automatic, 303601) and hasActivation(automatic, 302201));
    try expectNoNormalSelection(automatic, state.active.?.action_base);
    //302201's Gold investment remains independently selectable and refreshable.
    var gold_choice = (try state.makePendingAction(a)).?;
    defer gold_choice.deinit();
    try std.testing.expect(gold_choice.action_id != state.active.?.action_base + 2);
    try std.testing.expectEqual(@as(u32, 3), gold_choice.get_payload(.augment_selection).?.candidates.items[0].max_roll_times);
    const old_candidate = gold_choice.get_payload(.augment_selection).?.candidates.items[0].augment_id;
    try sendAugmentAction(a, &session, .{ .action_id = gold_choice.action_id, .payload = .{ .reroll_augment = .{ .augment_id = old_candidate } } });
    try saveRestore(a, &session, config.*);
    try consumeIndependent(a, &session);
    try std.testing.expectEqual(@as(?u32, 302201), state.active.?.selected_augment_id);
    const round = foresightWire.HandlePendingActionCsReq{ .action_id = state.active.?.action_base + 3, .payload = .{ .round_begin = .{} } };
    try sendAugmentAction(a, &session, round);
    state.active.?.initial.test_continuous_chapters = true;
    const next = foresightWire.HandlePendingActionCsReq{ .action_id = state.active.?.action_base + 4, .payload = .{ .return_preparation = .{} } };
    const rollback_gold = state.active.?.gold;
    const rollback_owned = state.active.?.augments.items.len;
    const rollback_base = state.active.?.action_base;
    // Only owned Prismatic IDs remain. Real transaction rollback must retain
    // the current node and never invent a replacement or consume an anchor.
    try std.testing.expectError(error.MissingGridFightAugmentCandidates, failingTransaction(a, &session, next));
    try std.testing.expectEqual(@as(u32, 2), state.active.?.initial.node.chapter_id);
    try std.testing.expectEqual(rollback_base, state.active.?.action_base);
    try std.testing.expectEqual(rollback_gold, state.active.?.gold);
    try std.testing.expectEqual(rollback_owned, state.active.?.augments.items.len);
    try std.testing.expect(!state.active.?.preparation_ready);

    try restrictPool(config, full_pool, false, 301002);
    var snapshot = try state.snapshotActive();
    defer State.discardActive(&snapshot);
    var old_rounds = try state.snapshotAugmentRounds();
    defer if (old_rounds) |*rows| rows.deinit();
    state.active.?.preparation_ready = true;
    try std.testing.expect(try state.advanceTestChapter(config.*));
    try std.testing.expectEqual(@as(?u32, 301002), state.active.?.foresight_effects.pending_augment_id);
    try std.testing.expect(!contains(state, 301002));
    try saveRestore(a, &session, config.*);
    try std.testing.expect(try Foresight.prepareNode(state, config.*));
    try std.testing.expectEqual(@as(?u32, 301002), state.active.?.foresight_effects.pending_augment_id);
    var frozen = foresightWire.SyncUpdateResultScNotify.init(a);
    defer frozen.deinit();
    _ = try Foresight.flush(state, a, config.*, &frozen);
    try std.testing.expectEqual(@as(usize, 0), try Foresight.flush(state, a, config.*, &frozen));
    try std.testing.expectEqual(rollback_gold + 45 + @as(u32, @intCast(2 * (rollback_owned + 1))), state.active.?.gold);
    state.restoreActive(&snapshot);
    state.restoreAugmentRounds(&old_rounds);
    try std.testing.expect(!contains(state, 301002));
    const next_at = SessionTest.messageCount(&kcp);
    try sendAugmentAction(a, &session, next);
    try std.testing.expectEqual(@as(u32, 3), state.active.?.initial.node.chapter_id);
    try std.testing.expect(contains(state, 301002));
    try std.testing.expectEqual(rollback_owned + 1, state.active.?.augments.items.len);
    try std.testing.expectEqual(rollback_gold + 45 + @as(u32, @intCast(2 * (rollback_owned + 1))), state.active.?.gold);
    var continuous = try syncAt(a, &kcp, next_at + 1);
    defer continuous.deinit();
    try std.testing.expect(hasActivation(continuous, 303601));
    try expectNoNormalSelection(continuous, state.active.?.action_base);
    const resumed_count = state.active.?.augments.items.len;
    try saveRestore(a, &session, config.*);
    // A stale transition cannot draw or pay another strategy after save/resume.
    try sendAugmentAction(a, &session, next);
    try std.testing.expectEqual(resumed_count, state.active.?.augments.items.len);

    //Portal147's authored extra3-5 coordinate is not a normal catalog node.
    _ = try finishNode(a, &session); //3-2 ->3-4, skipping the empty Supply.
    _ = try finishNode(a, &session); //3-4 ->3-5.
    try std.testing.expectEqual(@as(u32, 5), state.active.?.initial.node.section_id);
    try std.testing.expect(!try Foresight.prepareNode(state, config.*));
    var extra_node = (try state.makePendingAction(a)).?;
    defer extra_node.deinit();
    try std.testing.expectEqual(state.active.?.action_base + 2, extra_node.action_id);
    try std.testing.expect(extra_node.get_payload(.augment_selection) != null);
}

fn investmentsSend(a: std.mem.Allocator, session: *Session, req: TestWire.HandlePendingActionCsReq) !void {
    const body = try req.encode(a);
    defer a.free(body);
    const bytes = try Packet.encode(8477, &.{}, body, a);
    defer a.free(bytes);
    try session.onMessage(bytes);
}

fn investmentsSaveRestore(a: std.mem.Allocator, session: *Session, cfg: Config) !void {
    var formations = Formation{};
    defer formations.deinit();
    const bytes = try Save.encode(a, &session.grid_fight_state, &formations, cfg);
    defer a.free(bytes);
    try Save.decode(a, bytes, &session.grid_fight_state, &formations, cfg);
}
fn expectQuality(cfg: Config, action: TestWire.PendingAction, quality: []const u8) !void {
    const selection = action.get_payload(.augment_selection) orelse return error.MissingInvestmentChoice;
    try std.testing.expectEqual(@as(usize, 3), selection.candidates.items.len);
    for (selection.candidates.items) |candidate| {
        try std.testing.expectEqual(@as(u32, 3), candidate.max_roll_times);
        const found = for (cfg.catalog.?.augment_pool.items) |entry| {
            if (entry.id == candidate.augment_id) break entry;
        } else return error.MissingInvestmentCandidate;
        try std.testing.expectEqualStrings(quality, @tagName(found.quality));
    }
}

test "GridFight investments chain a quality choice and another on third accepted node" {
    const a = std.testing.allocator;
    for ([_]u32{ 203201, 302201 }) |investment| {
        var cache: Cache = undefined;
        cache.grid_fight_config = try Config.load(a, "../resources/GridFightSeasonModule.json", "../resources/GridFightDivisionInfo.json");
        defer cache.grid_fight_config.?.deinit();
        const cfg = &cache.grid_fight_config.?;
        cfg.bootstrap.?.test_mode.enabled = false;
        cfg.bootstrap.?.orb.all_colors = false;
        cfg.rewards.?.initial_pools.clearRetainingCapacity();
        // Isolate selection timing from unrelated role/equipment reward UIs.
        // Keep investment metadata and the real catalog/route filters.
        for (cfg.effects.?.rules.items) |*rule| if (rule.source == .augment) {
            rule.rewards.clearRetainingCapacity();
            // Randomly selected unrelated strategies must not enqueue another
            // investment inside this original two-choice timing fixture.
            if (rule.id != investment) rule.augment_investment = null;
        };
        const start = try cfg.lifecycle.?.firstAugment(cfg.bootstrap.?.normal.route_id, 1);
        cfg.bootstrap.?.normal.chapter_id = start.ChapterID;
        cfg.bootstrap.?.normal.section_id = start.SectionID;
        cfg.bootstrap.?.normal.stage_id = (try cfg.lifecycle.?.node(start)).StageID;
        var context: u8 = 0;
        var kcp = try Kcp.init(a, 1, 2, &context, output);
        defer kcp.deinit();
        var session = Session.init(std.net.Address.initIp4(.{ 127, 0, 0, 1 }, 0), &kcp, a, a, &cache);
        defer session.deinit();
        const state = &session.grid_fight_state;
        try state.start(a, cfg.*, .{ .season_id = cfg.season_id, .division_id = cfg.division_id });
        state.active.?.selected_portal_id = 147;
        state.active.?.augment_choices[0] = investment;
        const acquire = TestWire.HandlePendingActionCsReq{ .action_id = 2, .payload = .{ .select_augment = .{ .augment_id = investment } } };
        try investmentsSend(a, &session, acquire);
        try std.testing.expectEqual(@as(usize, 2), state.active.?.extra_augment_choices.items.len);
        try std.testing.expectEqual(@as(u32, 3), state.active.?.extra_augment_choices.items[1].remaining_nodes);
        const quality = if (investment == 203201) "Silver" else "Gold";
        var immediate = (try state.makePendingAction(a)).?;
        defer immediate.deinit();
        try expectQuality(cfg.*, immediate, quality);
        try std.testing.expect(immediate.action_id != 2);
        const before = immediate.get_payload(.augment_selection).?.candidates.items[0].augment_id;
        const untouched = immediate.get_payload(.augment_selection).?.candidates.items[1].augment_id;
        try investmentsSend(a, &session, .{ .action_id = immediate.action_id, .payload = .{ .reroll_augment = .{ .augment_id = before } } });
        try investmentsSaveRestore(a, &session, cfg.*);
        var rolled = (try state.makePendingAction(a)).?;
        defer rolled.deinit();
        try expectQuality(cfg.*, rolled, quality);
        const chosen = rolled.get_payload(.augment_selection).?.candidates.items[0];
        try std.testing.expect(chosen.augment_id != before);
        try std.testing.expectEqual(@as(u32, 1), chosen.roll_times);
        try std.testing.expectEqual(untouched, rolled.get_payload(.augment_selection).?.candidates.items[1].augment_id);
        // A concrete acquire reward catches routing against the node's old ID.
        var reward = std.ArrayList(Config.Effects.Reward).init(a);
        try reward.append(.{ .kind = .gold, .amount = 7 });
        try cfg.effects.?.rules.append(.{ .source = .augment, .id = chosen.augment_id, .event = .acquire, .rewards = reward });
        state.active.?.effect_rules = cfg.effects;
        const balance = state.active.?.gold;
        const select = TestWire.HandlePendingActionCsReq{ .action_id = rolled.action_id, .payload = .{ .select_augment = .{ .augment_id = chosen.augment_id } } };
        try investmentsSend(a, &session, select);
        try std.testing.expectEqual(balance + 7 + 4, state.active.?.gold);
        try std.testing.expectEqual(investment, state.active.?.selected_augment_id.?);
        const n = SessionTest.messageCount(&kcp);
        try investmentsSend(a, &session, select);
        try investmentsSend(a, &session, acquire);
        try std.testing.expectEqual(n + 2, SessionTest.messageCount(&kcp));
        try std.testing.expectEqual(balance + 11, state.active.?.gold);
        try investmentsSend(a, &session, .{ .action_id = 3, .payload = .{ .round_begin = .{} } });
        try std.testing.expectEqual(@as(u32, 3), state.active.?.extra_augment_choices.items[1].remaining_nodes);
        try investmentsSend(a, &session, .{ .action_id = 4, .payload = .{ .return_preparation = .{} } });
        for (1..4) |elapsed| {
            try std.testing.expect(try state.advanceNode(a, cfg.*));
            var action = (try state.makePendingAction(a)).?;
            defer action.deinit();
            if (action.get_payload_ptr(.augment_selection)) |selection| {
                const id = for (selection.candidates.items) |candidate| {
                    if (candidate.augment_id != 203201 and candidate.augment_id != 302201) break candidate.augment_id;
                } else return error.MissingOrdinaryChoice;
                try investmentsSend(a, &session, .{ .action_id = action.action_id, .payload = .{ .select_augment = .{ .augment_id = id } } });
            }
            const round = TestWire.HandlePendingActionCsReq{ .action_id = state.active.?.action_base + 3, .payload = .{ .round_begin = .{} } };
            try investmentsSend(a, &session, round);
            try investmentsSend(a, &session, round);
            try std.testing.expectEqual(@as(u32, @intCast(3 - elapsed)), state.active.?.extra_augment_choices.items[1].remaining_nodes);
            if (elapsed < 3) {
                try investmentsSend(a, &session, .{ .action_id = state.active.?.action_base + 4, .payload = .{ .return_preparation = .{} } });
                if (elapsed == 2) try investmentsSaveRestore(a, &session, cfg.*);
            } else {
                var delayed = (try state.makePendingAction(a)).?;
                defer delayed.deinit();
                try expectQuality(cfg.*, delayed, quality);
                try std.testing.expect(delayed.action_id != immediate.action_id);
                for (delayed.get_payload(.augment_selection).?.candidates.items) |candidate| try std.testing.expect(std.mem.indexOfScalar(u32, state.active.?.augments.items, candidate.augment_id) == null);
                try investmentsSend(a, &session, .{ .action_id = delayed.action_id, .payload = .{ .select_augment = .{ .augment_id = delayed.get_payload(.augment_selection).?.candidates.items[0].augment_id } } });
                try std.testing.expect(state.active.?.extra_augment_choices.items[1].selected != null);
                var next = (try state.makePendingAction(a)).?;
                defer next.deinit();
                try std.testing.expect(next.get_payload(.return_preparation) != null);
            }
        }
    }
}

fn ownedItemCount(state: anytype, id: u32) u32 {
    const current = state.active.?;
    var count: u32 = 0;
    for (current.consumables.items) |item| if (item.item_id == id) {
        count += item.count;
    };
    for (current.equipment.items) |item| if (item.info.item_id == id) {
        count += 1;
    };
    for (current.forges[0..current.forge_count]) |box| if (box.forge_id == id) {
        count += 1;
    };
    return count;
}

test "GridFight delayed grants and zero-reroll futures use later accepted nodes" {
    const a = std.testing.allocator;
    var cache: Cache = undefined;
    cache.grid_fight_config = try Config.load(a, "../resources/GridFightSeasonModule.json", "../resources/GridFightDivisionInfo.json");
    defer cache.grid_fight_config.?.deinit();
    const cfg = &cache.grid_fight_config.?;
    cfg.bootstrap.?.test_mode.enabled = false;
    cfg.bootstrap.?.orb.all_colors = false;
    cfg.rewards.?.initial_pools.clearRetainingCapacity();
    const start = try cfg.lifecycle.?.firstAugment(cfg.bootstrap.?.normal.route_id, 1);
    cfg.bootstrap.?.normal.chapter_id = start.ChapterID;
    cfg.bootstrap.?.normal.section_id = start.SectionID;
    cfg.bootstrap.?.normal.stage_id = (try cfg.lifecycle.?.node(start)).StageID;
    const cases = [_]struct { id: u32, delay: u32, item: u32, amount: u32 }{
        .{ .id = 101601, .delay = 4, .item = 350105, .amount = 1 },
        .{ .id = 101602, .delay = 3, .item = 350105, .amount = 1 },
        .{ .id = 130201, .delay = 7, .item = 99997, .amount = 1 },
        .{ .id = 130901, .delay = 3, .item = 350107, .amount = 1 },
        .{ .id = 231201, .delay = 3, .item = 99999, .amount = 1 },
        .{ .id = 231301, .delay = 3, .item = 99999, .amount = 1 },
        .{ .id = 260401, .delay = 4, .item = 350105, .amount = 2 },
    };
    for (cases) |case| {
        var context: u8 = 0;
        var kcp = try Kcp.init(a, 1, 2, &context, output);
        defer kcp.deinit();
        var session = Session.init(std.net.Address.initIp4(.{ 127, 0, 0, 1 }, 0), &kcp, a, a, &cache);
        defer session.deinit();
        const state = &session.grid_fight_state;
        try state.start(a, cfg.*, .{ .season_id = cfg.season_id, .division_id = cfg.division_id });
        state.active.?.selected_portal_id = 109;
        state.active.?.selected_augment_id = case.id;
        try state.active.?.augments.append(case.id);
        var notify = TestWire.SyncUpdateResultScNotify.init(a);
        defer notify.deinit();
        _ = try state.applyAcquisitionEffects(a, cfg.*, .augment, case.id, &notify);
        const before = ownedItemCount(state, case.item);
        try investmentsSend(a, &session, .{ .action_id = 3, .payload = .{ .round_begin = .{} } });
        try std.testing.expectEqual(case.delay, state.active.?.once_effects.items[0].remaining_nodes);
        for (1..case.delay + 1) |elapsed| {
            try std.testing.expect(try state.advanceNode(a, cfg.*));
            // Unrelated ordinary choice UI is outside this timing fixture.
            state.active.?.augment_required = false;
            const round = TestWire.HandlePendingActionCsReq{ .action_id = state.active.?.action_base + 3, .payload = .{ .round_begin = .{} } };
            try investmentsSend(a, &session, round);
            try investmentsSend(a, &session, round);
            try std.testing.expectEqual(before + if (elapsed == case.delay) case.amount else @as(u32, 0), ownedItemCount(state, case.item));
            if (elapsed + 1 == case.delay) try investmentsSaveRestore(a, &session, cfg.*);
        }
        try std.testing.expect(!state.active.?.once_effects.items[0].pending);
        // Reapplying the event after payment must not grant another item.
        _ = try state.applyEffects(a, cfg.*, .round_begin, .augment, &notify);
        try std.testing.expectEqual(before + case.amount, ownedItemCount(state, case.item));
    }
    for (cfg.effects.?.rules.items) |*rule| if (rule.source == .augment) rule.rewards.clearRetainingCapacity();
    for ([_]u32{ 101101, 101102, 201101, 201102 }) |id| {
        var context: u8 = 0;
        var kcp = try Kcp.init(a, 1, 2, &context, output);
        defer kcp.deinit();
        var session = Session.init(std.net.Address.initIp4(.{ 127, 0, 0, 1 }, 0), &kcp, a, a, &cache);
        defer session.deinit();
        const state = &session.grid_fight_state;
        try state.start(a, cfg.*, .{ .season_id = cfg.season_id, .division_id = cfg.division_id });
        state.active.?.selected_portal_id = 109;
        state.active.?.augment_choices[0] = id;
        try investmentsSend(a, &session, .{ .action_id = 2, .payload = .{ .select_augment = .{ .augment_id = id } } });
        const delay: u32 = if (id == 101101 or id == 201101) 5 else 4;
        try std.testing.expectEqual(@as(usize, 1), state.active.?.extra_augment_choices.items.len);
        try std.testing.expectEqual(delay, state.active.?.extra_augment_choices.items[0].remaining_nodes);
        try investmentsSend(a, &session, .{ .action_id = 3, .payload = .{ .round_begin = .{} } });
        for (1..delay + 1) |elapsed| {
            try std.testing.expect(try state.advanceNode(a, cfg.*));
            state.active.?.augment_required = false;
            try investmentsSend(a, &session, .{ .action_id = state.active.?.action_base + 3, .payload = .{ .round_begin = .{} } });
            if (elapsed + 1 == delay) try investmentsSaveRestore(a, &session, cfg.*);
        }
        var choice = (try state.makePendingAction(a)).?;
        defer choice.deinit();
        for (choice.get_payload(.augment_selection).?.candidates.items) |candidate| {
            try std.testing.expectEqual(@as(u32, 0), candidate.max_roll_times);
            const quality = for (cfg.catalog.?.augment_pool.items) |entry| {
                if (entry.id == candidate.augment_id) break @tagName(entry.quality);
            } else return error.MissingFutureCandidate;
            try std.testing.expectEqualStrings(if (id < 200000) "Gold" else "Prismatic", quality);
        }
        const first = choice.get_payload(.augment_selection).?.candidates.items[0].augment_id;
        try investmentsSend(a, &session, .{ .action_id = choice.action_id, .payload = .{ .reroll_augment = .{ .augment_id = first } } });
        try std.testing.expectEqual(@as(u32, 0), state.active.?.extra_augment_choices.items[0].roll_times[0]);
        try std.testing.expectEqual(first, state.active.?.extra_augment_choices.items[0].rounds[0][0]);
    }
}

const Portal = @import("GridFightPortalEffects.zig");

fn augmentQuality(config: Config, id: u32) ![]const u8 {
    for (config.catalog.?.augment_pool.items) |row| if (row.id == id) return @tagName(row.quality);
    return error.MissingTestAugment;
}

test "GridFight effects batch Portal quality rerolls rollback and ordinal" {
    const a = std.testing.allocator;
    var config = try Config.load(a, "../resources/GridFightSeasonModule.json", "../resources/GridFightDivisionInfo.json");
    defer config.deinit();
    config.bootstrap.?.test_mode.enabled = false;
    const route = try config.lifecycle.?.firstAugment(config.bootstrap.?.normal.route_id, 1);
    config.bootstrap.?.normal.chapter_id = route.ChapterID;
    config.bootstrap.?.normal.section_id = route.SectionID;
    config.bootstrap.?.normal.stage_id = (try config.lifecycle.?.node(route)).StageID;
    var state = State{};
    defer state.deinit();
    const start = foresightWire.StartGameCsReq{ .season_id = config.season_id, .division_id = config.division_id };
    // A later weight change must not recolor a saved run, even at the extra
    // strategy node granted by Portal 122.
    const weights = config.catalog.?.augment_quality_weights;
    config.catalog.?.augment_quality_weights = .{ 1, 0, 0 };
    try state.start(a, config, start);
    state.active.?.selected_portal_id = 122;
    {
        var presets = Formation{};
        defer presets.deinit();
        const bytes = try Save.encode(a, &state, &presets, config);
        defer a.free(bytes);
        config.catalog.?.augment_quality_weights = .{ 0, 1, 0 };
        try Save.decode(a, bytes, &state, &presets, config);
        var visited: usize = 0;
        while (true) {
            if (state.active.?.augment_required) {
                visited += 1;
                for (state.augment_rounds.?.items) |round| {
                    for (round) |id| try std.testing.expectEqualStrings("Silver", try augmentQuality(config, id));
                }
            }
            if (state.active.?.initial.node.chapter_id == 3 and state.active.?.augment_required) break;
            try std.testing.expect(try state.advanceNode(a, config));
        }
        try std.testing.expectEqual(@as(usize, 4), visited);
    }
    config.catalog.?.augment_quality_weights = weights;
    try state.start(a, config, start);
    state.active.?.portal_choices[0] = 135;
    _ = try state.selectPortal(.{ .action_id = 1, .payload = .{ .select_portal = .{ .portal_id = 135 } } });
    try state.preparePortalAugments(config);
    const expected = [_][]const u8{ "Silver", "Gold", "Prismatic" };
    for (state.active.?.augment_choices, expected) |id, name| try std.testing.expectEqualStrings(name, try augmentQuality(config, id));
    var pending = (try state.makePendingAction(a)).?;
    defer pending.deinit();
    try std.testing.expectEqual(@as(u32, 5), pending.get_payload(.augment_selection).?.candidates.items[0].max_roll_times);
    const refresh = foresightWire.HandlePendingActionCsReq{ .action_id = 2, .payload = .{ .reroll_augment = .{ .augment_id = state.active.?.augment_choices[1] } } };
    try std.testing.expect(try state.rerollAugment(refresh));
    try std.testing.expectEqualStrings("Gold", try augmentQuality(config, state.active.?.augment_choices[1]));

    const old_choices = state.active.?.augment_choices;
    const old_round_count = state.augment_rounds.?.items.len;
    var previous = try state.snapshotActive();
    defer State.discardActive(&previous);
    var previous_rounds = try state.snapshotAugmentRounds();
    defer if (previous_rounds) |*rounds| rounds.deinit();
    state.active.?.selected_portal_id = 110;
    try state.preparePortalAugments(config);
    for (state.active.?.augment_choices) |id| try std.testing.expectEqualStrings("Prismatic", try augmentQuality(config, id));
    state.restoreActive(&previous);
    state.restoreAugmentRounds(&previous_rounds);
    try std.testing.expectEqualSlices(u32, &old_choices, &state.active.?.augment_choices);
    try std.testing.expectEqual(old_round_count, state.augment_rounds.?.items.len);

    try state.start(a, config, start);
    try state.active.?.augments.appendSlice(config.bootstrap.?.augment_choices[0..2]);
    state.active.?.portal_choices[0] = 124;
    _ = try state.selectPortal(.{ .action_id = 1, .payload = .{ .select_portal = .{ .portal_id = 124 } } });
    try state.preparePortalAugments(config);
    for (state.active.?.augment_choices) |id| try std.testing.expectEqualStrings("Prismatic", try augmentQuality(config, id));
    _ = try state.selectAugment(.{ .action_id = 2, .payload = .{ .select_augment = .{ .augment_id = state.active.?.augment_choices[0] } } });
    try std.testing.expect(!Portal.changesAugmentOffers(124, state.active.?.augments.items.len));

    config.bootstrap.?.test_mode.enabled = true;
    try state.start(a, config, start);
    state.active.?.portal_choices[0] = 135;
    const explicit = state.active.?.augment_choices;
    _ = try state.selectPortal(.{ .action_id = 1, .payload = .{ .select_portal = .{ .portal_id = 135 } } });
    try state.preparePortalAugments(config);
    try std.testing.expectEqualSlices(u32, &explicit, &state.active.?.augment_choices);
    try std.testing.expectEqual(@as(u32, 0), Portal.augmentRerollLimit(state.active.?));

    config.bootstrap.?.test_mode.enabled = false;
    try state.start(a, config, start);
    state.active.?.portal_choices[0] = 113;
    config.catalog.?.portal_pool.clearRetainingCapacity();
    config.catalog.?.portal_bans.clearRetainingCapacity();
    for ([_]u32{ 110, 111, 112 }) |id| try config.catalog.?.portal_pool.append(.{ .id = id, .oc_effective = true });
    const blue_ocean = TestWire.HandlePendingActionCsReq{ .action_id = 1, .payload = .{ .select_portal = .{ .portal_id = 113 } } };
    _ = try state.selectPortal(blue_ocean);
    const effective = try state.resolvePortalSelection(config);
    try std.testing.expect(effective >= 110 and effective <= 112);
    try std.testing.expect(state.repeatedAction(blue_ocean));
    var rewards = TestWire.SyncUpdateResultScNotify.init(a);
    defer rewards.deinit();
    _ = try state.applyAcquisitionEffects(a, config, .portal, effective, &rewards);
    const previous_gold = state.active.?.gold;
    _ = try state.applyAcquisitionEffects(a, config, .portal, 113, &rewards);
    try std.testing.expectEqual(previous_gold + 6, state.active.?.gold);
    try state.preparePortalAugments(config);
    const forced = switch (effective) {
        110 => "Prismatic",
        111 => "Gold",
        else => "Silver",
    };
    for (state.active.?.augment_choices) |id| try std.testing.expectEqualStrings(forced, try augmentQuality(config, id));
    var formations = Formation{};
    defer formations.deinit();
    const saved = try Save.encode(a, &state, &formations, config);
    defer a.free(saved);
    try Save.decode(a, saved, &state, &formations, config);
    try std.testing.expectEqual(effective, state.active.?.selected_portal_id.?);
    try std.testing.expectEqual(effective, try state.resolvePortalSelection(config));
    try std.testing.expect(state.repeatedAction(blue_ocean));
    try std.testing.expectEqual(previous_gold + 6, state.active.?.gold);
}
