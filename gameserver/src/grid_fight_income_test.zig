const SessionTest = @import("SessionTestSupport.zig");
const std = @import("std");
const protocol = @import("protocol");
const TestWire = protocol.client.grid_fight;
const pve = protocol.client.pve_battle_result;
const Config = @import("GridFightConfig.zig");
const State = @import("GridFightState.zig");
const Formation = @import("GridFightFormation.zig");
const Save = @import("GridFightSave.zig");
const Session = @import("Session.zig");
const Cache = @import("manager/config_mgr.zig").GameConfigCache;
const Kcp = @import("Kcp.zig");
const Packet = @import("Packet.zig");

fn output(_: *anyopaque, _: []const u8) void {
    @panic("unexpected KCP flush");
}
fn request(session: *Session, body: []const u8) !void {
    const framed = try Packet.encode(134, &.{}, @constCast(body), session.allocator);
    defer session.allocator.free(framed);
    try session.onMessage(framed);
}

fn resultAt(kcp: *const Kcp, index: usize, a: std.mem.Allocator) !protocol.client.grid_fight_battle.EndBattleStageNotify {
    return SessionTest.response(protocol.client.grid_fight_battle.EndBattleStageNotify, kcp, index, 8429, a);
}

fn load(a: std.mem.Allocator) !Config {
    var cfg = try Config.load(a, "../resources/GridFightSeasonModule.json", "../resources/GridFightDivisionInfo.json");
    cfg.bootstrap.?.test_mode.enabled = false;
    cfg.bootstrap.?.orb.all_colors = false;
    return cfg;
}
fn diamonds(state: *const State) usize {
    var total: usize = 0;
    for (state.active.?.equipment.items) |item| if (item.info.item_id == 350701) {
        total += 1;
    };
    return total;
}

test "GridFight income committed results use pre-income interest reset streak save and claim diamond once" {
    const a = std.testing.allocator;
    var cache: Cache = undefined;
    cache.grid_fight_config = try load(a);
    defer cache.grid_fight_config.?.deinit();
    const cfg = cache.grid_fight_config.?;
    var context: u8 = 0;
    var kcp = try Kcp.init(a, 1, 2, &context, output);
    defer kcp.deinit();
    var session = Session.init(std.net.Address.initIp4(.{ 127, 0, 0, 1 }, 0), &kcp, a, a, &cache);
    defer session.deinit();
    const state = &session.grid_fight_state;
    try state.start(a, cfg, .{ .season_id = cfg.season_id, .division_id = cfg.division_id });
    state.active.?.selected_portal_id = 104;
    state.active.?.gold = 9;
    try state.active.?.augments.append(103601);
    var formations = Formation{};
    defer formations.deinit();
    const progress_values = [_]u32{ 100, 100, 50, 100, 100, 100, 100, 100, 100, 100 };
    const streaks = [_]u32{ 1, 2, 0, 1, 2, 3, 4, 5, 6, 7 };
    const bonuses = [_]u32{ 1, 2, 1, 1, 2, 2, 2, 3, 4, 4 };
    for (progress_values, streaks, bonuses, 0..) |progress, streak, bonus, index| {
        const node = state.active.?.initial.node;
        const stage = try cfg.battle_config.?.stage(node.route_id, node.chapter_id, node.section_id);
        const before_gold = state.active.?.gold;
        const before_streak = state.active.?.keep_win_count;
        const exp_gold = cfg.battle_config.?.stageExp(stage, node.chapter_id, false);
        state.commitBattle(a, try a.dupe(u8, &.{}), state.next_battle_id, stage.stage_id);
        var req = pve.PVEBattleResultCsReq.init(a);
        defer req.deinit();
        req.battle_id = state.battle.?.battle_id;
        req.stage_id = stage.stage_id;
        req.end_status = @enumFromInt(1);
        req.stt = pve.BattleStatistics.init(a);
        req.stt.?.BBJPDFKAJEB = pve.MGMJOPHJCNL.init(a);
        req.stt.?.BBJPDFKAJEB.?.JIDPMKCLNJJ = progress;
        const body = try req.encode(a);
        defer a.free(body);
        const first_message = SessionTest.messageCount(&kcp);
        try request(&session, body);
        var result = try resultAt(&kcp, first_message + 2, a);
        defer result.deinit();
        const interest = @min(before_gold / 10, 5);
        try std.testing.expectEqual(interest, result.coin_interest);
        try std.testing.expectEqual(bonus, result.coin_keep_win);
        try std.testing.expectEqual(streak, result.keep_win_times);
        try std.testing.expectEqual(before_streak, result.last_keep_win_times);
        try std.testing.expectEqual(before_gold + stage.basic_gold + exp_gold + interest + bonus, state.active.?.gold);
        try std.testing.expectEqual(@as(usize, if (index >= 7) 1 else 0), diamonds(state));
        // Nine coins must not earn interest from the EXP conversion or current
        // battle income. The duplicate fifth-streak result must not pay twice.
        if (index == 0 or index == 7) {
            const paid_gold = state.active.?.gold;
            const duplicate_at = SessionTest.messageCount(&kcp);
            try request(&session, body);
            try std.testing.expectEqual(duplicate_at + 1, SessionTest.messageCount(&kcp));
            try std.testing.expectEqual(paid_gold, state.active.?.gold);
            try std.testing.expectEqual(streak, state.active.?.keep_win_count);
            try std.testing.expectEqual(@as(usize, if (index == 7) 1 else 0), diamonds(state));
        }
        if (index == 6) {
            const saved = try Save.encode(a, state, &formations, cfg);
            defer a.free(saved);
            try Save.decode(a, saved, state, &formations, cfg);
            var snapshot = (try state.makeInfo(a, cfg.activity_module_id)).?;
            defer snapshot.deinit();
            try std.testing.expectEqual(@as(u32, 4), snapshot.components.items[0].get_payload(.player).?.keep_win_count);
            try std.testing.expectEqual(@as(u32, 5), snapshot.components.items[0].get_payload(.player).?.max_interest_num);
        }
        if (index + 1 < progress_values.len) try std.testing.expect(try state.advanceNode(a, cfg));
    }
    // The new-version OC constant is0, unlike blindly copying old Normal5.
    try state.start(a, cfg, .{ .season_id = cfg.season_id, .division_id = cfg.division_id, .is_over_charge_mode = true });
    state.active.?.gold = 99;
    const node = state.active.?.initial.node;
    const stage = try cfg.battle_config.?.stage(node.route_id, node.chapter_id, node.section_id);
    state.commitBattle(a, try a.dupe(u8, &.{}), state.next_battle_id, stage.stage_id);
    var req = pve.PVEBattleResultCsReq.init(a);
    defer req.deinit();
    req.battle_id = state.battle.?.battle_id;
    req.stage_id = stage.stage_id;
    req.end_status = @enumFromInt(1);
    req.stt = pve.BattleStatistics.init(a);
    req.stt.?.BBJPDFKAJEB = pve.MGMJOPHJCNL.init(a);
    req.stt.?.BBJPDFKAJEB.?.JIDPMKCLNJJ = 100;
    const body = try req.encode(a);
    defer a.free(body);
    const first_message = SessionTest.messageCount(&kcp);
    try request(&session, body);
    var result = try resultAt(&kcp, first_message + 2, a);
    defer result.deinit();
    try std.testing.expectEqual(@as(u32, 0), result.coin_interest);
    try std.testing.expectEqual(@as(u32, 1), result.keep_win_times);
}

fn nextNode(a: std.mem.Allocator, state: *State, cfg: Config) !void {
    try std.testing.expect(try state.advanceNode(a, cfg));
    var notify = TestWire.SyncUpdateResultScNotify.init(a);
    defer notify.deinit();
    _ = try state.applyNodeStartEffects(a, cfg, &notify);
}

test "GridFight income deposit rewards distinguish free refresh gross spending and rolled-back purchase" {
    const a = std.testing.allocator;
    var cfg = try load(a);
    defer cfg.deinit();
    var state = State{};
    defer state.deinit();
    try state.start(a, cfg, .{ .season_id = cfg.season_id, .division_id = cfg.division_id });
    state.active.?.selected_portal_id = 101;
    state.active.?.gold = 100;
    state.active.?.augment_required = true;
    state.active.?.augment_choices[0] = 100501;
    _ = try state.selectAugment(.{ .action_id = 2, .payload = .{ .select_augment = .{ .augment_id = 100501 } } });
    try nextNode(a, &state, cfg);
    try std.testing.expectEqual(@as(u32, 2), state.active.?.shop_free_refreshes);
    try state.refreshShop(cfg);
    try std.testing.expect(!state.active.?.economy_effects.gold_spent_this_node);
    try nextNode(a, &state, cfg);
    try std.testing.expectEqual(@as(u32, 3), state.active.?.shop_free_refreshes);
    const before_purchase = state.active.?.gold;
    var buy = std.ArrayList(u32).init(a);
    defer buy.deinit();
    try buy.append(0);
    const bought = try state.buyGoods(buy.items, .player);
    _ = try state.recycleRole(cfg, bought.grants[0].role.uid);
    try std.testing.expectEqual(before_purchase, state.active.?.gold);
    try std.testing.expect(state.active.?.economy_effects.gold_spent_this_node);
    try nextNode(a, &state, cfg);
    try std.testing.expectEqual(@as(u32, 3), state.active.?.shop_free_refreshes);
    try buy.append(99);
    try std.testing.expectError(error.InvalidGridFightGoods, state.buyGoods(buy.items, .player));
    try std.testing.expect(!state.active.?.economy_effects.gold_spent_this_node);
    var previous = try state.snapshotActive();
    defer State.discardActive(&previous);
    try state.buyExp(cfg);
    try std.testing.expect(state.active.?.economy_effects.gold_spent_this_node);
    state.restoreActive(&previous);
    try std.testing.expect(!state.active.?.economy_effects.gold_spent_this_node);
    try nextNode(a, &state, cfg);
    try std.testing.expectEqual(@as(u32, 5), state.active.?.shop_free_refreshes);
    try state.buyExp(cfg);
    try nextNode(a, &state, cfg);
    try std.testing.expectEqual(@as(u32, 5), state.active.?.shop_free_refreshes);
    state.active.?.shop_free_refreshes = 0;
    try state.refreshShop(cfg);
    try std.testing.expect(state.active.?.economy_effects.gold_spent_this_node);
    try nextNode(a, &state, cfg);
    try std.testing.expectEqual(@as(u32, 0), state.active.?.shop_free_refreshes);
}

fn chooseIncomeAugment(a: std.mem.Allocator, session: *Session, cfg: Config, id: u32) !TestWire.SyncUpdateResultScNotify {
    const state = &session.grid_fight_state;
    while (!state.active.?.augment_required or state.active.?.selected_augment_id != null) {
        if (!try state.advanceNode(a, cfg)) return error.MissingIncomeStrategyNode;
    }
    state.active.?.augment_choices[0] = id;
    const req = TestWire.HandlePendingActionCsReq{ .action_id = state.active.?.action_base + 2, .payload = .{ .select_augment = .{ .augment_id = id } } };
    const body = try req.encode(a);
    defer a.free(body);
    const packet = try Packet.encode(8477, &.{}, body, a);
    defer a.free(packet);
    const first_message = SessionTest.messageCount(session.kcp);
    try session.onMessage(packet);
    return SessionTest.response(TestWire.SyncUpdateResultScNotify, session.kcp, first_message + 1, 8711, a);
}

fn expectInterestDelta(notify: TestWire.SyncUpdateResultScNotify, expected: u32) !void {
    for (notify.sources.items) |source| for (source.updates.items) |update| {
        if (update.get_payload(.max_interest_num)) |limit| {
            try std.testing.expectEqual(expected, limit);
            return;
        }
    };
    return error.MissingInterestCapDelta;
}

fn settleIncomeBattle(a: std.mem.Allocator, session: *Session, cfg: Config) !protocol.client.grid_fight_battle.EndBattleStageNotify {
    const state = &session.grid_fight_state;
    const node = state.active.?.initial.node;
    const stage = try cfg.battle_config.?.stage(node.route_id, node.chapter_id, node.section_id);
    state.commitBattle(a, try a.dupe(u8, &.{}), state.next_battle_id, stage.stage_id);
    var req = pve.PVEBattleResultCsReq.init(a);
    defer req.deinit();
    req.battle_id = state.battle.?.battle_id;
    req.stage_id = stage.stage_id;
    req.end_status = @enumFromInt(1);
    req.stt = pve.BattleStatistics.init(a);
    req.stt.?.BBJPDFKAJEB = pve.MGMJOPHJCNL.init(a);
    req.stt.?.BBJPDFKAJEB.?.JIDPMKCLNJJ = 100;
    const body = try req.encode(a);
    defer a.free(body);
    const first_message = SessionTest.messageCount(session.kcp);
    try request(session, body);
    return resultAt(session.kcp, first_message + 2, a);
}

test "GridFight interest caps compose survive save zero delta rollback and buyout conversion" {
    const a = std.testing.allocator;
    var cache: Cache = undefined;
    cache.grid_fight_config = try load(a);
    defer cache.grid_fight_config.?.deinit();
    const cfg = cache.grid_fight_config.?;
    var context: u8 = 0;
    var kcp = try Kcp.init(a, 1, 2, &context, output);
    defer kcp.deinit();
    var session = Session.init(std.net.Address.initIp4(.{ 127, 0, 0, 1 }, 0), &kcp, a, a, &cache);
    defer session.deinit();
    const state = &session.grid_fight_state;
    try state.start(a, cfg, .{ .season_id = cfg.season_id, .division_id = cfg.division_id });
    state.active.?.selected_portal_id = 101;
    var high = try chooseIncomeAugment(a, &session, cfg, 300801);
    defer high.deinit();
    try expectInterestDelta(high, 10);
    var low = try chooseIncomeAugment(a, &session, cfg, 300101);
    defer low.deinit();
    try expectInterestDelta(low, 10);
    // The lower raise cannot reduce an already larger cap. Its no-spending
    // node grant uses the shared effective10, rather than a separate hardcoded9.
    const before_node = state.active.?.gold;
    try nextNode(a, state, cfg);
    try std.testing.expectEqual(before_node + 10, state.active.?.gold);
    state.active.?.gold = 199;
    var interest = try settleIncomeBattle(a, &session, cfg);
    defer interest.deinit();
    try std.testing.expectEqual(@as(u32, 10), interest.coin_interest);
    var formations = Formation{};
    defer formations.deinit();
    const saved = try Save.encode(a, state, &formations, cfg);
    defer a.free(saved);
    try Save.decode(a, saved, state, &formations, cfg);
    var snapshot = (try state.makeInfo(a, cfg.activity_module_id)).?;
    defer snapshot.deinit();
    try std.testing.expectEqual(@as(u32, 10), snapshot.components.items[0].get_payload(.player).?.max_interest_num);

    // Capture a complete Active rollback immediately before the third real
    // strategy selection; the saved replacement plan is unchanged by selecting.
    while (!state.active.?.augment_required or state.active.?.selected_augment_id != null) {
        if (!try state.advanceNode(a, cfg)) return error.MissingIncomeStrategyNode;
    }
    var previous = try state.snapshotActive();
    defer State.discardActive(&previous);
    var disabled = try chooseIncomeAugment(a, &session, cfg, 300901);
    defer disabled.deinit();
    try expectInterestDelta(disabled, 0);
    try std.testing.expectEqual(@as(u32, 0), state.interestLimit());
    // Independent formal oneof#496 fixture, retaining explicit zero presence.
    var zero = try TestWire.Update.decode(&.{ 0x80, 0x1f, 0x00 }, a);
    defer zero.deinit();
    try std.testing.expectEqual(@as(?u32, 0), zero.max_interest_num);
    const encoded = try zero.encode(a);
    defer a.free(encoded);
    try std.testing.expectEqualSlices(u8, &.{ 0x80, 0x1f, 0x00 }, encoded);
    state.restoreActive(&previous);
    try std.testing.expectEqual(@as(u32, 10), state.interestLimit());
    var replay = try chooseIncomeAugment(a, &session, cfg, 300901);
    defer replay.deinit();
    try expectInterestDelta(replay, 0);
    try state.active.?.augments.append(103601);
    const before_buyout = state.active.?.gold;
    const before_exp = state.active.?.exp;
    try nextNode(a, state, cfg);
    try std.testing.expectEqual(before_buyout + 4, state.active.?.gold);
    try std.testing.expectEqual(before_exp, state.active.?.exp);
    var no_interest = try settleIncomeBattle(a, &session, cfg);
    defer no_interest.deinit();
    try std.testing.expectEqual(@as(u32, 0), no_interest.coin_interest);
}

test "GridFight interest native streak update feeds next fifth-win diamond" {
    const a = std.testing.allocator;
    var cache: Cache = undefined;
    cache.grid_fight_config = try load(a);
    defer cache.grid_fight_config.?.deinit();
    const cfg = cache.grid_fight_config.?;
    var context: u8 = 0;
    var kcp = try Kcp.init(a, 1, 2, &context, output);
    defer kcp.deinit();
    var session = Session.init(std.net.Address.initIp4(.{ 127, 0, 0, 1 }, 0), &kcp, a, a, &cache);
    defer session.deinit();
    const state = &session.grid_fight_state;
    try state.start(a, cfg, .{ .season_id = cfg.season_id, .division_id = cfg.division_id });
    state.active.?.selected_portal_id = 104;
    var chosen = try chooseIncomeAugment(a, &session, cfg, 100901);
    defer chosen.deinit();
    var found: bool = false;
    for (chosen.sources.items) |source| for (source.updates.items) |update| {
        if (update.get_payload(.keep_win_count)) |streak| {
            try std.testing.expectEqual(@as(u32, 4), streak);
            found = true;
        }
    };
    try std.testing.expect(found);
    var fixture = try TestWire.Update.decode(&.{ 0xf0, 0x27, 0x04 }, a);
    defer fixture.deinit();
    try std.testing.expectEqual(@as(?u32, 4), fixture.keep_win_count);
    var result = try settleIncomeBattle(a, &session, cfg);
    defer result.deinit();
    try std.testing.expectEqual(@as(u32, 4), result.last_keep_win_times);
    try std.testing.expectEqual(@as(u32, 5), result.keep_win_times);
    try std.testing.expectEqual(@as(usize, 1), diamonds(state));
}

test "GridFight final batch lethal protection precedes native death settlement and survives save" {
    const a = std.testing.allocator;
    var cache: Cache = undefined;
    cache.grid_fight_config = try load(a);
    defer cache.grid_fight_config.?.deinit();
    const cfg = cache.grid_fight_config.?;
    var context: u8 = 0;
    var kcp = try Kcp.init(a, 1, 2, &context, output);
    defer kcp.deinit();
    var session = Session.init(std.net.Address.initIp4(.{ 127, 0, 0, 1 }, 0), &kcp, a, a, &cache);
    defer session.deinit();
    const state = &session.grid_fight_state;
    try state.start(a, cfg, .{ .season_id = cfg.season_id, .division_id = cfg.division_id });
    state.active.?.selected_portal_id = 109;
    state.active.?.hp = 10;
    state.active.?.gold = 0;
    try state.active.?.augments.appendSlice(&.{ 302801, 103601, 130501 });
    const node = state.active.?.initial.node;
    const stage = try cfg.battle_config.?.stage(node.route_id, node.chapter_id, node.section_id);
    const base_exp = cfg.battle_config.?.stageExp(stage, node.chapter_id, false);
    state.commitBattle(a, try a.dupe(u8, &.{}), state.next_battle_id, stage.stage_id);
    var req = pve.PVEBattleResultCsReq.init(a);
    defer req.deinit();
    req.battle_id = state.battle.?.battle_id;
    req.stage_id = stage.stage_id;
    req.end_status = @enumFromInt(2);
    req.stt = pve.BattleStatistics.init(a);
    req.stt.?.BBJPDFKAJEB = pve.MGMJOPHJCNL.init(a);
    req.stt.?.BBJPDFKAJEB.?.JIDPMKCLNJJ = 0;
    req.stt.?.BBJPDFKAJEB.?.CCENLJNFIAH = 100;
    const body = try req.encode(a);
    defer a.free(body);
    try request(&session, body);
    try std.testing.expectEqual(@as(u32, 40), state.active.?.hp);
    try std.testing.expectEqual(stage.basic_gold + base_exp + 80 + 30, state.active.?.gold);
    try std.testing.expect(state.active.?.economy_effects.lethal_protection_used);
    try std.testing.expect(!state.active.?.economy_effects.lethal_protection_pending);
    try std.testing.expect(!state.active.?.settlement_pending);
    try std.testing.expectEqual(@as(u32, 0), state.active.?.economy_effects.insurance_hp_lost);
    var result = try resultAt(&kcp, 2, a);
    defer result.deinit();
    try std.testing.expectEqual(@as(u32, 40), result.current_hp);
    try std.testing.expectEqual(@as(usize, 0), result.hp_changes.items.len);
    var sync = try SessionTest.response(TestWire.SyncUpdateResultScNotify, &kcp, 1, 8711, a);
    defer sync.deinit();
    for (sync.sources.items) |source| {
        if (source.source_kind == 10 and std.mem.indexOfScalar(u32, source.source_args.items, 302801) != null) break;
    } else return error.MissingLethalProtectionSource;
    const balance = state.active.?.gold;
    try request(&session, body);
    try std.testing.expectEqual(balance, state.active.?.gold);
    var formations = Formation{};
    defer formations.deinit();
    const saved = try Save.encode(a, state, &formations, cfg);
    defer a.free(saved);
    try Save.decode(a, saved, state, &formations, cfg);
    try std.testing.expect(state.active.?.economy_effects.lethal_protection_used);
    state.commitBattle(a, try a.dupe(u8, &.{}), state.next_battle_id, stage.stage_id);
    req.battle_id = state.battle.?.battle_id;
    const second = try req.encode(a);
    defer a.free(second);
    try request(&session, second);
    try std.testing.expectEqual(@as(u32, 0), state.active.?.hp);
    try std.testing.expect(state.active.?.settlement_pending);
    try std.testing.expectEqual(@as(u32, 40), state.active.?.economy_effects.insurance_hp_lost);
    try std.testing.expectEqual(@as(u32, 2), state.active.?.economy_effects.insurance_rewards_paid);
}

fn advisorAction(a: std.mem.Allocator, session: *Session, req: TestWire.HandlePendingActionCsReq) !void {
    const body = try req.encode(a);
    defer a.free(body);
    const bytes = try Packet.encode(8477, &.{}, body, a);
    defer a.free(bytes);
    try session.onMessage(bytes);
}

test "GridFight final batch advisors retain opening grants and deliver quality after five nodes" {
    const a = std.testing.allocator;
    for ([_]u32{ 260101, 260201 }) |id| {
        var cache: Cache = undefined;
        cache.grid_fight_config = try load(a);
        defer cache.grid_fight_config.?.deinit();
        const cfg = &cache.grid_fight_config.?;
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
        state.active.?.selected_portal_id = 109;
        state.active.?.augment_choices[0] = id;
        try advisorAction(a, &session, .{ .action_id = 2, .payload = .{ .select_augment = .{ .augment_id = id } } });
        try std.testing.expectEqual(@as(usize, 1), state.active.?.extra_augment_choices.items.len);
        try std.testing.expectEqual(@as(u32, 5), state.active.?.extra_augment_choices.items[0].remaining_nodes);
        var copies: u32 = 0;
        for (state.active.?.roles[0..state.active.?.role_count]) |role| if (role.role_id == 1201) {
            copies += 1;
        };
        try std.testing.expectEqual(@as(u32, if (id == 260101) 1 else 2), copies);
        if (id == 260101) try std.testing.expect(std.mem.indexOfScalar(u32, state.active.?.unlocked_experts.items, 1201) != null);
        try advisorAction(a, &session, .{ .action_id = 3, .payload = .{ .round_begin = .{} } });
        try std.testing.expectEqual(@as(u32, 5), state.active.?.extra_augment_choices.items[0].remaining_nodes);
        for (1..6) |elapsed| {
            try std.testing.expect(try state.advanceNode(a, cfg.*));
            state.active.?.augment_required = false;
            const round = TestWire.HandlePendingActionCsReq{ .action_id = state.active.?.action_base + 3, .payload = .{ .round_begin = .{} } };
            try advisorAction(a, &session, round);
            try advisorAction(a, &session, round);
            try std.testing.expectEqual(@as(u32, @intCast(5 - elapsed)), state.active.?.extra_augment_choices.items[0].remaining_nodes);
            if (elapsed == 2) {
                var formations = Formation{};
                defer formations.deinit();
                const saved = try Save.encode(a, state, &formations, cfg.*);
                defer a.free(saved);
                try Save.decode(a, saved, state, &formations, cfg.*);
            }
        }
        var choice = (try state.makePendingAction(a)).?;
        defer choice.deinit();
        try std.testing.expectEqual(@as(usize, 3), choice.get_payload(.augment_selection).?.candidates.items.len);
        for (choice.get_payload(.augment_selection).?.candidates.items) |candidate| {
            try std.testing.expectEqual(@as(u32, 0), candidate.max_roll_times);
            const quality = for (cfg.catalog.?.augment_pool.items) |entry| {
                if (entry.id == candidate.augment_id) break @tagName(entry.quality);
            } else return error.MissingAdvisorCandidate;
            try std.testing.expectEqualStrings(if (id == 260101) "Gold" else "Prismatic", quality);
        }
    }
}

test "GridFight recommendation token redemption terminates advanced equipment replacement" {
    const a = std.testing.allocator;
    var cache: Cache = undefined;
    cache.grid_fight_config = try load(a);
    defer cache.grid_fight_config.?.deinit();
    const cfg = cache.grid_fight_config.?;
    var context: u8 = 0;
    var kcp = try Kcp.init(a, 1, 2, &context, output);
    defer kcp.deinit();
    var session = Session.init(std.net.Address.initIp4(.{ 127, 0, 0, 1 }, 0), &kcp, a, a, &cache);
    defer session.deinit();
    const state = &session.grid_fight_state;
    try state.start(a, cfg, .{ .season_id = cfg.season_id, .division_id = cfg.division_id });
    try state.active.?.augments.append(231601);
    const role_id = for (cfg.consumables.?.recommend.value) |entry| {
        if (cfg.role_rules.?.get(entry.RoleID) == null) continue;
        const front = cfg.battle_config.?.role(entry.RoleID) catch continue;
        if (!std.mem.eql(u8, front.FrontBackType, entry.FrontBackType)) continue;
        if (entry.FirstRecommendEquipList.len + entry.SecondRecommendEquipList.len >= 4) break entry.RoleID;
    } else return error.MissingRecommendedRoleFixture;
    const actor = try state.addRole(role_id, 1);
    const crafted = for (cfg.equipment_rules.?.equipment_rows.value) |item| {
        if (std.mem.eql(u8, item.EquipCategory, "Craftable")) break item.ID;
    } else return error.MissingCraftableFixture;
    var source = TestWire.UpdateSource.init(a);
    defer source.deinit();
    const equipment_count = state.active.?.equipment.items.len;
    try state.applyGrant(a, cfg, .{ .item_id = crafted }, &source);
    try std.testing.expectEqual(equipment_count, state.active.?.equipment.items.len);
    const token = for (state.active.?.consumables.items) |item| {
        if (item.item_id == 350107) break item;
    } else return error.MissingReplacementToken;
    const req = TestWire.UseConsumableCsReq{ .item_id = 350107, .group_id = token.group_id, .target = .{ .recommend = .{ .role_uid = actor.role.uid } } };
    const body = try req.encode(a);
    defer a.free(body);
    const frame = try Packet.encode(8672, &.{}, body, a);
    defer a.free(frame);
    try session.onMessage(frame);
    try std.testing.expectEqual(equipment_count + 4, state.active.?.equipment.items.len);
    for (state.active.?.consumables.items) |item| if (item.item_id == 350107 and item.count != 0) return error.RecursiveRecommendationToken;
    try session.onMessage(frame);
    try std.testing.expectEqual(equipment_count + 4, state.active.?.equipment.items.len);
}

test "GridFight current exchange action settles zero HP and loss streak uses uploaded penalty" {
    const a = std.testing.allocator;
    var cache: Cache = undefined;
    cache.grid_fight_config = try load(a);
    defer cache.grid_fight_config.?.deinit();
    const cfg = &cache.grid_fight_config.?;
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
    for ([_]u32{ 20, 200, 0 }) |coins| {
        try state.start(a, cfg.*, .{ .season_id = cfg.season_id, .division_id = cfg.division_id });
        state.active.?.hp = 30;
        state.active.?.initial.player.max_hp = 100;
        state.active.?.gold = coins;
        state.active.?.selected_portal_id = 109;
        state.active.?.augment_choices[0] = 303801;
        const first = SessionTest.messageCount(&kcp);
        const select = TestWire.HandlePendingActionCsReq{ .action_id = 2, .payload = .{ .select_augment = .{ .augment_id = 303801 } } };
        try advisorAction(a, &session, select);
        try std.testing.expectEqual(@min(@as(u32, 100), coins), state.active.?.hp);
        try std.testing.expectEqual(@as(u32, 30), state.active.?.gold);
        try std.testing.expectEqual(coins == 0, state.active.?.settlement_pending);
        var sync = try SessionTest.response(TestWire.SyncUpdateResultScNotify, &kcp, first + 1, 8711, a);
        defer sync.deinit();
        if (coins == 0) for (sync.sources.items) |source| {
            for (source.updates.items) |update| try std.testing.expect(update.get_payload(.pending_action) == null);
        };
        const messages = SessionTest.messageCount(&kcp);
        try advisorAction(a, &session, select);
        try std.testing.expectEqual(messages + 1, SessionTest.messageCount(&kcp));
        try std.testing.expectEqual(@as(u32, 30), state.active.?.gold);
    }
    try state.start(a, cfg.*, .{ .season_id = cfg.season_id, .division_id = cfg.division_id });
    state.active.?.hp = 100;
    state.active.?.initial.player.max_hp = 100;
    state.active.?.keep_win_count = 4;
    try state.active.?.augments.append(201701);
    const node = state.active.?.initial.node;
    const stage = try cfg.battle_config.?.stage(node.route_id, node.chapter_id, node.section_id);
    state.commitBattle(a, try a.dupe(u8, &.{}), state.next_battle_id, stage.stage_id);
    var req = pve.PVEBattleResultCsReq.init(a);
    defer req.deinit();
    req.battle_id = state.battle.?.battle_id;
    req.stage_id = stage.stage_id;
    req.end_status = @enumFromInt(2);
    req.stt = pve.BattleStatistics.init(a);
    req.stt.?.BBJPDFKAJEB = pve.MGMJOPHJCNL.init(a);
    req.stt.?.BBJPDFKAJEB.?.JIDPMKCLNJJ = 50;
    req.stt.?.BBJPDFKAJEB.?.CCENLJNFIAH = 7;
    const body = try req.encode(a);
    defer a.free(body);
    const before = SessionTest.messageCount(&kcp);
    try request(&session, body);
    var result = try resultAt(&kcp, before + 2, a);
    defer result.deinit();
    try std.testing.expectEqual(@as(u32, 4), state.active.?.keep_win_count);
    try std.testing.expectEqual(@as(u32, 4), result.keep_win_times);
    try std.testing.expectEqual(@as(u32, 2), result.coin_keep_win);
    try std.testing.expectEqual(@as(u32, 93), state.active.?.hp);
}

test "GridFight company contract counts paid interest and preserves its fixed reward across save" {
    const a = std.testing.allocator;
    var cache: Cache = undefined;
    cache.grid_fight_config = try load(a);
    defer cache.grid_fight_config.?.deinit();
    const cfg = cache.grid_fight_config.?;
    var context: u8 = 0;
    var kcp = try Kcp.init(a, 1, 2, &context, output);
    defer kcp.deinit();
    var session = Session.init(std.net.Address.initIp4(.{ 127, 0, 0, 1 }, 0), &kcp, a, a, &cache);
    defer session.deinit();
    const state = &session.grid_fight_state;
    try state.start(a, cfg, .{ .season_id = cfg.season_id, .division_id = cfg.division_id });
    state.active.?.selected_portal_id = 126;
    var opening = TestWire.SyncUpdateResultScNotify.init(a);
    defer opening.deinit();
    _ = try state.applyEffects(a, cfg, .acquire, .portal, &opening);
    var chosen = try chooseIncomeAugment(a, &session, cfg, 300101);
    defer chosen.deinit();
    // The opening roles and strategy's10coins do not count as interest.
    try std.testing.expectEqual(@as(u32, 0), state.active.?.economy_effects.portal126_interest_received);
    state.active.?.gold = 90;
    var formations = Formation{};
    defer formations.deinit();
    for (0..2) |index| {
        try nextNode(a, state, cfg);
        try std.testing.expectEqual(@as(u32, @intCast(index * 18 + 9)), state.active.?.economy_effects.portal126_interest_received);
        var result = try settleIncomeBattle(a, &session, cfg);
        defer result.deinit();
        try std.testing.expectEqual(@as(u32, 9), result.coin_interest);
        try std.testing.expectEqual(@as(u32, @intCast((index + 1) * 18)), state.active.?.economy_effects.portal126_interest_received);
        try std.testing.expect(!state.active.?.economy_effects.portal126_rewarded);
        // A real retransmitted134 result only ACKs, never recording it again.
        var duplicate = pve.PVEBattleResultCsReq.init(a);
        defer duplicate.deinit();
        duplicate.battle_id = state.battle.?.battle_id;
        duplicate.stage_id = state.battle.?.stage_id;
        duplicate.end_status = @enumFromInt(1);
        const bytes = try duplicate.encode(a);
        defer a.free(bytes);
        const queued = SessionTest.messageCount(&kcp);
        try request(&session, bytes);
        try std.testing.expectEqual(queued + 1, SessionTest.messageCount(&kcp));
        try std.testing.expectEqual(@as(u32, @intCast((index + 1) * 18)), state.active.?.economy_effects.portal126_interest_received);
        const saved = try Save.encode(a, state, &formations, cfg);
        defer a.free(saved);
        try Save.decode(a, saved, state, &formations, cfg);
    }
    // Fill the ordinary bench before crossing40: Topaz must stay as a fixed
    // saved reward rather than make the whole next-node transaction fail.
    for (cfg.shop.?.roles.items) |candidate| {
        if (!@import("GridFightBenchEffects.zig").canAdd(state.active.?)) break;
        if (candidate.role_id == 1112) continue;
        const already_owned = for (state.active.?.roles[0..state.active.?.role_count]) |role| {
            if (role.role_id == candidate.role_id) break true;
        } else false;
        if (!already_owned) _ = try state.addRole(candidate.role_id, 1);
    }
    try std.testing.expect(!@import("GridFightBenchEffects.zig").canAdd(state.active.?));
    try std.testing.expect(try state.advanceNode(a, cfg));
    var notify = TestWire.SyncUpdateResultScNotify.init(a);
    defer notify.deinit();
    _ = try state.applyNodeStartEffects(a, cfg, &notify);
    try std.testing.expectEqual(@as(u32, 45), state.active.?.economy_effects.portal126_interest_received);
    try std.testing.expect(state.active.?.economy_effects.portal126_rewarded);
    var activations: usize = 0;
    for (notify.sources.items) |source| {
        if (source.source_kind == 11 and std.mem.eql(u32, source.source_args.items, &.{126})) activations += 1;
    }
    try std.testing.expectEqual(@as(usize, 1), activations);
    var reward_uid: u32 = 0;
    for (state.active.?.orbs.items) |orb| if (orb.reward.role_id == 1112) {
        try std.testing.expectEqual(@as(u32, 1), orb.reward.role_star);
        try std.testing.expectEqual(@as(u32, 0), reward_uid);
        reward_uid = orb.uid;
    };
    try std.testing.expect(reward_uid != 0);
    const saved = try Save.encode(a, state, &formations, cfg);
    defer a.free(saved);
    try Save.decode(a, saved, state, &formations, cfg);
    try std.testing.expect(state.active.?.economy_effects.portal126_rewarded);
    try std.testing.expectEqual(@as(u32, 45), state.active.?.economy_effects.portal126_interest_received);
    try std.testing.expectEqual(@as(usize, 0), try @import("GridFightEconomyEffects.zig").applyInterestContract(state, a, cfg, &notify));
    const remove_uid = for (state.active.?.roles[0..state.active.?.role_count]) |role| {
        if (role.pos_index >= 14) break role.uid;
    } else return error.MissingCompanyBenchFixture;
    _ = try state.recycleRole(cfg, remove_uid);
    var picked = (try state.collectOrb(a, cfg, reward_uid)).?;
    defer picked.deinit();
    const topaz = for (state.active.?.roles[0..state.active.?.role_count]) |role| {
        if (role.role_id == 1112) break role;
    } else return error.MissingCompanyTopazReward;
    try std.testing.expectEqual(@as(u32, 1), topaz.star);
}
