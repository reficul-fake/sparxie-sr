const std = @import("std");
const protocol = @import("protocol");
const TestWire = protocol.client.grid_fight;
const Config = @import("GridFightConfig.zig");
const State = @import("GridFightState.zig");
const Save = @import("GridFightSave.zig");
const Formation = @import("GridFightFormation.zig");
const Cache = @import("manager/config_mgr.zig").GameConfigCache;
const Session = @import("Session.zig");
const Kcp = @import("Kcp.zig");
const Packet = @import("Packet.zig");

fn load(a: std.mem.Allocator) !Config {
    var cfg = try Config.load(a, "../resources/GridFightSeasonModule.json", "../resources/GridFightDivisionInfo.json");
    cfg.bootstrap.?.test_mode.enabled = false;
    cfg.bootstrap.?.orb.all_colors = false;
    return cfg;
}
fn output(_: *anyopaque, _: []const u8) void {
    @panic("unexpected KCP flush");
}
fn request(session: *Session, value: TestWire.HandlePendingActionCsReq) !void {
    const a = session.allocator;
    const body = try value.encode(a);
    defer a.free(body);
    const encoded = try Packet.encode(8477, &.{}, body, a);
    defer a.free(encoded);
    try session.onMessage(encoded);
}
fn setNode(state: *State, cfg: Config, kind: []const u8) !void {
    const current = &state.active.?;
    const lifecycle = &cfg.lifecycle.?;
    for (lifecycle.routes.value) |route| {
        if (route.ID != current.initial.node.route_id) continue;
        const node = try lifecycle.node(route);
        if (!std.mem.eql(u8, node.NodeType, kind)) continue;
        current.initial.node.chapter_id = route.ChapterID;
        current.initial.node.section_id = route.SectionID;
        current.initial.node.stage_id = node.StageID;
        return;
    }
    return error.MissingTestNode;
}

test "GridFight UI effects configured rewards use existing grant paths" {
    const a = std.testing.allocator;
    var cfg = try load(a);
    defer cfg.deinit();
    for (cfg.effects.?.rules.items) |rule| {
        var state = State{};
        defer state.deinit();
        try state.start(a, cfg, .{ .season_id = cfg.season_id, .division_id = cfg.division_id });
        const current = &state.active.?;
        current.selected_portal_id = if (rule.source == .portal) rule.id else 109;
        if (rule.source == .augment) {
            current.selected_augment_id = rule.id;
            try current.augments.append(rule.id);
        }
        if (rule.chapter_id) |chapter| current.initial.node.chapter_id = chapter;
        if (rule.node_type) |kind| {
            // Low-tier route1000 has no encounters; use an authored encounter route.
            if (kind == .EliteBranch) current.initial.node.route_id = 1200;
            try setNode(&state, cfg, @tagName(kind));
        }
        var notify = TestWire.SyncUpdateResultScNotify.init(a);
        defer notify.deinit();
        const applied = state.applyEffects(a, cfg, rule.event, rule.source, &notify) catch |err| {
            std.debug.print("UI rule {s}/{d}/{s} failed: {s}\n", .{ @tagName(rule.source), rule.id, @tagName(rule.event), @errorName(err) });
            return err;
        };
        try std.testing.expect(applied != 0);
        try std.testing.expectEqual(rule.id, notify.sources.items[0].source_args.items[0]);
    }
}

test "GridFight UI effects level threshold discount survives save and selection replay" {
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
    state.active.?.augment_required = true;
    state.active.?.augment_choices = .{ 103701, 100201, 100401 };
    state.active.?.level = 7;
    state.active.?.exp = cfg.progression.?.level(7).?.exp_to_next - 1;
    const base_cost = state.active.?.initial.player.buy_exp_cost;
    try std.testing.expectEqual(base_cost, try state.buyExpCost());
    const pick = TestWire.HandlePendingActionCsReq{ .action_id = 2, .payload = .{ .select_augment = .{ .augment_id = 103701 } } };
    try request(&session, pick);
    try std.testing.expectEqual(@as(u32, 8), state.active.?.level);
    try std.testing.expectEqual(@as(u32, 3), state.active.?.exp);
    try std.testing.expectEqual(base_cost - 1, try state.buyExpCost());
    var info = (try state.makeInfo(a, cfg.activity_module_id)).?;
    defer info.deinit();
    try std.testing.expectEqual(base_cost - 1, info.components.items[0].get_payload(.player).?.buy_exp_cost);
    const before_gold = state.active.?.gold;
    const before_exp = state.active.?.exp;
    try request(&session, pick);
    try std.testing.expectEqual(before_gold, state.active.?.gold);
    try std.testing.expectEqual(before_exp, state.active.?.exp);
    try state.buyExp(cfg);
    try std.testing.expectEqual(before_gold - (base_cost - 1), state.active.?.gold);
    var formations = Formation{};
    defer formations.deinit();
    const saved = try Save.encode(a, state, &formations, cfg);
    defer a.free(saved);
    var restored = State{};
    defer restored.deinit();
    var restored_formations = Formation{};
    defer restored_formations.deinit();
    try Save.decode(a, saved, &restored, &restored_formations, cfg);
    try std.testing.expectEqual(base_cost - 1, try restored.buyExpCost());
}

test "GridFight UI effects boss entry condition and repeated action" {
    const a = std.testing.allocator;
    for ([_][]const u8{ "Monster", "Boss" }) |kind| {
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
        try setNode(state, cfg, kind);
        state.active.?.selected_portal_id = 109;
        state.active.?.selected_augment_id = 100101;
        state.active.?.augment_required = false;
        try state.active.?.augments.append(100101);
        const gold = state.active.?.gold;
        const begin = TestWire.HandlePendingActionCsReq{ .action_id = 3, .payload = .{ .round_begin = .{} } };
        try request(&session, begin);
        const expected = gold + @as(u32, if (std.mem.eql(u8, kind, "Boss")) 7 else 0);
        try std.testing.expectEqual(expected, state.active.?.gold);
        try request(&session, begin);
        try std.testing.expectEqual(expected, state.active.?.gold);
    }
}

test "GridFight one-shot boss equipment survives rollback and save" {
    const a = std.testing.allocator;
    var cfg = try load(a);
    defer cfg.deinit();
    var state = State{};
    defer state.deinit();
    try state.start(a, cfg, .{ .season_id = cfg.season_id, .division_id = cfg.division_id });
    try state.active.?.augments.append(303501);
    const equipment_before = state.active.?.equipment.items.len;
    var notify = TestWire.SyncUpdateResultScNotify.init(a);
    defer notify.deinit();

    try setNode(&state, cfg, "Monster");
    try std.testing.expectEqual(@as(usize, 0), try state.applyEffects(a, cfg, .battle_end, .augment, &notify));
    try std.testing.expectEqual(equipment_before, state.active.?.equipment.items.len);
    try setNode(&state, cfg, "Boss");
    const first_chapter = state.active.?.initial.node.chapter_id;
    var previous = try state.snapshotActive();
    defer State.discardActive(&previous);
    try std.testing.expectEqual(@as(usize, 1), try state.applyEffects(a, cfg, .battle_end, .augment, &notify));
    try std.testing.expectEqual(equipment_before + 8, state.active.?.equipment.items.len);
    state.restoreActive(&previous);
    try std.testing.expectEqual(equipment_before, state.active.?.equipment.items.len);
    try std.testing.expectEqual(@as(usize, 0), state.active.?.once_effects.items.len);

    try std.testing.expectEqual(@as(usize, 1), try state.applyEffects(a, cfg, .battle_end, .augment, &notify));
    const expected = [_]u32{ 350201, 350202, 350203, 350204, 350205, 350206, 350207, 350208 };
    for (state.active.?.equipment.items[equipment_before..], expected) |item, id| {
        try std.testing.expectEqual(id, item.info.item_id);
    }
    var formations = Formation{};
    defer formations.deinit();
    const saved = try Save.encode(a, &state, &formations, cfg);
    defer a.free(saved);
    var restored = State{};
    defer restored.deinit();
    var restored_formations = Formation{};
    defer restored_formations.deinit();
    try Save.decode(a, saved, &restored, &restored_formations, cfg);

    var next_boss = false;
    for (cfg.lifecycle.?.routes.value) |route| {
        if (route.ID != restored.active.?.initial.node.route_id or route.ChapterID <= first_chapter) continue;
        const node = try cfg.lifecycle.?.node(route);
        if (!std.mem.eql(u8, node.NodeType, "Boss")) continue;
        restored.active.?.initial.node.chapter_id = route.ChapterID;
        restored.active.?.initial.node.section_id = route.SectionID;
        restored.active.?.initial.node.stage_id = node.StageID;
        next_boss = true;
        break;
    }
    try std.testing.expect(next_boss);
    try std.testing.expectEqual(@as(usize, 0), try restored.applyEffects(a, cfg, .battle_end, .augment, &notify));
    try std.testing.expectEqual(equipment_before + 8, restored.active.?.equipment.items.len);
}
