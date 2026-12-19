const SessionTest = @import("SessionTestSupport.zig");
const std = @import("std");
const protocol = @import("protocol");
const TestWire = protocol.client.grid_fight;
const Config = @import("GridFightConfig.zig");
const State = @import("GridFightState.zig");
const Battle = @import("GridFightBattle.zig");
const Save = @import("GridFightSave.zig");
const Formation = @import("GridFightFormation.zig");
const Session = @import("Session.zig");
const Cache = @import("manager/config_mgr.zig").GameConfigCache;
const Packet = @import("Packet.zig");
const Kcp = @import("Kcp.zig");

fn output(_: *anyopaque, _: []const u8) void {
    @panic("unexpected KCP flush");
}

fn updatesAt(kcp: *const Kcp, index: usize, a: std.mem.Allocator) !TestWire.SyncUpdateResultScNotify {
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
    return error.MissingAffixUpdate;
}
fn selectPortal(a: std.mem.Allocator, session: *Session) !void {
    const req = TestWire.HandlePendingActionCsReq{ .action_id = 1, .payload = .{ .select_portal = .{ .portal_id = 146 } } };
    const body = try req.encode(a);
    defer a.free(body);
    const packet = try Packet.encode(8477, &.{}, body, a);
    defer a.free(packet);
    try session.onMessage(packet);
}
fn expectAffixRows(entries: []const TestWire.AffixInfo, removed: u32) !void {
    try std.testing.expectEqual(@as(usize, 2), entries.len);
    var removed_count: usize = 0;
    for (entries) |affix| {
        try std.testing.expectEqual(affix.affix_id == removed, affix.removed);
        if (affix.removed) removed_count += 1;
    }
    try std.testing.expectEqual(@as(usize, 1), removed_count);
}

test "GridFight affix invalidation preserves native delta snapshots save rollback and active battle effects" {
    const a = std.testing.allocator;
    var cache: Cache = undefined;
    cache.grid_fight_config = try Config.load(a, "../resources/GridFightSeasonModule.json", "../resources/GridFightDivisionInfo.json");
    defer cache.grid_fight_config.?.deinit();
    cache.trial_config = try @import("TrialState.zig").load(a, "../resources/TrialAvatarConfig.json");
    defer cache.trial_config.?.deinit();
    const cfg = &cache.grid_fight_config.?;
    cfg.bootstrap.?.test_mode.enabled = false;
    cfg.bootstrap.?.orb.all_colors = false;
    cfg.rewards.?.initial_pools.clearRetainingCapacity();
    var context: u8 = 0;
    var kcp = try Kcp.init(a, 1, 2, &context, output);
    defer kcp.deinit();
    var session = Session.init(std.net.Address.initIp4(.{ 127, 0, 0, 1 }, 0), &kcp, a, a, &cache);
    defer session.deinit();
    const state = &session.grid_fight_state;
    try state.start(a, cfg.*, .{ .season_id = cfg.season_id, .division_id = cfg.division_id });
    state.active.?.portal_choices[0] = 146;
    // Real independent affixes with distinct direct battle buffs. Keep the
    // original list so native UpdateAffix finds the ID rather than a removed row.
    state.active.?.affix_plan = .{ .ids = .{ 1001, 1002, 0, 0 }, .count = 2 };
    state.active.?.role_count = 1;
    state.active.?.roles[0] = .{ .uid = 100, .role_id = 1004, .star = 1, .pos_index = 1 };
    const initial_hp = state.active.?.hp;
    var before = try Battle.build(a, &state.active.?, cfg, .{ .trials = &cache.trial_config.? }, 1, 1);
    defer before.deinit();
    try std.testing.expectEqual(@as(usize, 2), before.buff_list.items.len);
    try std.testing.expectEqual(state.active.?.division_id, before.grid_fight_data.?.division_id);
    try std.testing.expectEqual(state.active.?.initial.node.section_id, before.grid_fight_data.?.context.?.section_id);
    // Independent formal tags: MIP chapter2, section3; storage layout differs
    // from wire order, so a same-struct encode/decode cannot establish this.
    var native_context = try protocol.client.grid_fight_battle.ContextInfo.decode(&.{ 0x10, 0x02, 0x18, 0x05 }, a);
    defer native_context.deinit();
    try std.testing.expectEqual(@as(u32, 2), native_context.chapter_id);
    try std.testing.expectEqual(@as(u32, 5), native_context.section_id);
    var previous = try state.snapshotActive();
    defer State.discardActive(&previous);
    const selected_at = SessionTest.messageCount(&kcp);
    try selectPortal(a, &session);
    const removed = state.active.?.removed_affix_id;
    try std.testing.expect(removed == 1001 or removed == 1002);
    try std.testing.expectEqual(initial_hp, state.active.?.hp);
    try std.testing.expectEqual(@as(usize, 2), state.active.?.affix_plan.count);
    var delta = try updatesAt(&kcp, selected_at + 1, a);
    defer delta.deinit();
    var found: bool = false;
    for (delta.sources.items) |source| for (source.updates.items) |update| {
        if (update.get_payload(.affix)) |affix| {
            try std.testing.expectEqual(@as(u32, 11), source.source_kind);
            try std.testing.expectEqual(@as(u32, 146), source.source_args.items[0]);
            try std.testing.expectEqual(removed, affix.affix_id);
            try std.testing.expect(affix.removed);
            found = true;
        }
    };
    try std.testing.expect(found);
    // Independent formal descriptor fixture: Update810 -> Affix1001/removed.
    const binary = [_]u8{ 0xd2, 0x32, 0x05, 0x40, 0xe9, 0x07, 0x60, 0x01 };
    var fixture = try TestWire.Update.decode(&binary, a);
    defer fixture.deinit();
    try std.testing.expectEqual(@as(u32, 1001), fixture.get_payload(.affix).?.affix_id);
    try std.testing.expect(fixture.get_payload(.affix).?.removed);
    const again = try fixture.encode(a);
    defer a.free(again);
    try std.testing.expectEqualSlices(u8, &binary, again);
    const duplicate_at = SessionTest.messageCount(&kcp);
    try selectPortal(a, &session);
    try std.testing.expectEqual(duplicate_at + 1, SessionTest.messageCount(&kcp));
    try std.testing.expectEqual(removed, state.active.?.removed_affix_id);

    var formations = Formation{};
    defer formations.deinit();
    const saved = try Save.encode(a, state, &formations, cfg.*);
    defer a.free(saved);
    try Save.decode(a, saved, state, &formations, cfg.*);
    var snapshot = (try state.makeInfo(a, cfg.activity_module_id)).?;
    defer snapshot.deinit();
    try expectAffixRows(snapshot.components.items[1].get_payload(.stage).?.affixes.items, removed);
    var settlement = (try state.makeSettlement(a, cfg.activity_module_id, 1)).?;
    defer settlement.deinit();
    try expectAffixRows(settlement.record.?.affixes.items, removed);
    var after = try Battle.build(a, &state.active.?, cfg, .{ .trials = &cache.trial_config.? }, 2, 1);
    defer after.deinit();
    try std.testing.expectEqual(@as(usize, 1), after.buff_list.items.len);
    const removed_buff: u32 = if (removed == 1001) 35301001 else 35301002;
    try std.testing.expect(after.buff_list.items[0].id != removed_buff);

    // The real strategy acquisition must compose with the earlier Portal146
    // removal, rather than stopping at the old single-ID state representation.
    var second_notify = TestWire.SyncUpdateResultScNotify.init(a);
    defer second_notify.deinit();
    _ = try state.acquireOwnedAugment(a, cfg.*, 260601, false, &second_notify);
    try std.testing.expectEqual(removed, state.active.?.removed_affix_id);
    var second_delta: ?u32 = null;
    for (second_notify.sources.items) |source| for (source.updates.items) |update| {
        if (update.get_payload(.affix)) |affix| {
            try std.testing.expectEqual(@as(u32, 10), source.source_kind);
            try std.testing.expectEqual(@as(u32, 260601), source.source_args.items[0]);
            try std.testing.expect(affix.removed);
            second_delta = affix.affix_id;
        }
    };
    try std.testing.expectEqual(@as(?u32, if (removed == 1001) 1002 else 1001), second_delta);
    const two_saved = try Save.encode(a, state, &formations, cfg.*);
    defer a.free(two_saved);
    try Save.decode(a, two_saved, state, &formations, cfg.*);
    var two_snapshot = (try state.makeInfo(a, cfg.activity_module_id)).?;
    defer two_snapshot.deinit();
    for (two_snapshot.components.items[1].get_payload(.stage).?.affixes.items) |affix| try std.testing.expect(affix.removed);
    var two_settlement = (try state.makeSettlement(a, cfg.activity_module_id, 1)).?;
    defer two_settlement.deinit();
    for (two_settlement.record.?.affixes.items) |affix| try std.testing.expect(affix.removed);
    var two_battle = try Battle.build(a, &state.active.?, cfg, .{ .trials = &cache.trial_config.? }, 4, 1);
    defer two_battle.deinit();
    try std.testing.expectEqual(@as(usize, 0), two_battle.buff_list.items.len);
    state.restoreActive(&previous);
    try std.testing.expectEqual(@as(u32, 0), state.active.?.removed_affix_id);
    var restored = try Battle.build(a, &state.active.?, cfg, .{ .trials = &cache.trial_config.? }, 3, 1);
    defer restored.deinit();
    try std.testing.expectEqual(@as(usize, 2), restored.buff_list.items.len);
    try selectPortal(a, &session);
    try std.testing.expect(state.active.?.removed_affix_id != 0);

    // Authored low-tier empty plans still allow the opening selection to finish.
    const empty_division = for (cfg.difficulty.?.divisions.items) |division| {
        var total: u32 = 0;
        for (division.counts) |amount| total += amount;
        if (total == 0) break division.id;
    } else return error.MissingEmptyAffixDivision;
    try state.start(a, cfg.*, .{ .season_id = cfg.season_id, .division_id = empty_division });
    state.active.?.portal_choices[0] = 146;
    const empty_hp = state.active.?.hp;
    try selectPortal(a, &session);
    try std.testing.expectEqual(@as(?u32, 146), state.active.?.selected_portal_id);
    try std.testing.expectEqual(@as(u32, 0), state.active.?.removed_affix_id);
    try std.testing.expectEqual(empty_hp, state.active.?.hp);
}
