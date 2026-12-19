const std = @import("std");
const protocol = @import("protocol");
const TestWire = protocol.client.grid_fight;
const Config = @import("GridFightConfig.zig");
const State = @import("GridFightState.zig");
const Save = @import("GridFightSave.zig");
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
fn start(session: *Session, cfg: Config, augment: u32) !void {
    try session.grid_fight_state.start(session.allocator, cfg, .{ .season_id = cfg.season_id, .division_id = cfg.division_id });
    const current = &session.grid_fight_state.active.?;
    current.selected_portal_id = 109;
    current.augment_required = true;
    current.augment_choices = .{ augment, 100201, 100401 };
    try request(session, .{ .action_id = 2, .payload = .{ .select_augment = .{ .augment_id = augment } } });
}

test "GridFight forge choice role layouts queue save and selection replay" {
    const a = std.testing.allocator;
    // Independent bytes from native RoleID5/Star2 and Expert gold10/role12.
    var known = try TestWire.ForgeRoleCandidate.decode(&.{ 0x10, 0x01, 0x28, 0xe9, 0x07 }, a);
    defer known.deinit();
    try std.testing.expectEqual(@as(u32, 1001), known.role_id);
    try std.testing.expectEqual(@as(u32, 1), known.star);
    var gold_choice = try TestWire.ForgeExpertCandidate.decode(&.{ 0x50, 0x04 }, a);
    defer gold_choice.deinit();
    try std.testing.expectEqual(@as(?u32, 4), gold_choice.gold);
    var role_choice = try TestWire.ForgeExpertCandidate.decode(&.{ 0x62, 0x05, 0x10, 0x01, 0x28, 0xe9, 0x07 }, a);
    defer role_choice.deinit();
    try std.testing.expectEqual(@as(u32, 1001), role_choice.role.?.role_id);
    for ([_]u32{ 103101, 103102, 203301, 203302 }) |augment| {
        var cache: Cache = undefined;
        cache.grid_fight_config = try load(a);
        defer cache.grid_fight_config.?.deinit();
        const cfg = cache.grid_fight_config.?;
        var context: u8 = 0;
        var kcp = try Kcp.init(a, 1, 2, &context, output);
        defer kcp.deinit();
        var session = Session.init(std.net.Address.initIp4(.{ 127, 0, 0, 1 }, 0), &kcp, a, a, &cache);
        defer session.deinit();
        try start(&session, cfg, augment);
        const state = &session.grid_fight_state;
        try std.testing.expectEqual(@as(usize, 2), state.active.?.forge_choices.items.len);
        const choice = state.active.?.forge_choices.items[0];
        var pending = (try state.makePendingAction(a)).?;
        defer pending.deinit();
        try std.testing.expectEqual(choice.forge_id, pending.get_payload(.forge_role_selection).?.forge_id);
        try std.testing.expectEqual(choice.count, pending.get_payload(.forge_role_selection).?.candidates.items.len);
        const saved = try Save.encode(a, state, &session.grid_fight_formations, cfg);
        defer a.free(saved);
        try Save.decode(a, saved, state, &session.grid_fight_formations, cfg);
        try std.testing.expectEqualSlices(State.ForgeChoice, &.{choice}, state.active.?.forge_choices.items[0..1]);
        const select = TestWire.HandlePendingActionCsReq{ .action_id = choice.action_id, .payload = .{ .select_forge_role = .{ .selection_index = 0 } } };
        try request(&session, select);
        const count = state.active.?.role_count;
        try std.testing.expectEqual(@as(usize, 1), count);
        try std.testing.expectEqual(choice.candidates[0].role_id, state.active.?.roles[0].role_id);
        try request(&session, select);
        try std.testing.expectEqual(count, state.active.?.role_count);
        var next = (try state.makePendingAction(a)).?;
        defer next.deinit();
        try std.testing.expectEqual(state.active.?.forge_choices.items[1].action_id, next.action_id);
        try request(&session, .{ .action_id = next.action_id, .payload = .{ .select_forge_role = .{ .selection_index = 0 } } });
        var resumed = (try state.makePendingAction(a)).?;
        defer resumed.deinit();
        try std.testing.expect(resumed.get_payload(.round_begin) != null);
    }
}

test "GridFight forge choice Expert coin alternative and shop unlock" {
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
    try start(&session, cfg, 360201);
    const state = &session.grid_fight_state;
    const first = state.active.?.forge_choices.items[0];
    const before = state.active.?.gold;
    const coin_index: u32 = @intCast(first.count - 1);
    try request(&session, .{ .action_id = first.action_id, .payload = .{ .select_forge_expert = .{ .selection_index = coin_index } } });
    try std.testing.expectEqual(before + first.candidates[coin_index].gold, state.active.?.gold);
    try std.testing.expectEqual(@as(usize, 0), state.active.?.unlocked_experts.items.len);
    const second = state.active.?.forge_choices.items[1];
    try std.testing.expect(second.candidates[0].role_id != 0);
    const role_id = second.candidates[0].role_id;
    const shop_role = for (cfg.shop.?.roles.items) |entry| {
        if (entry.role_id == role_id) break entry;
    } else return error.MissingExpert;
    try std.testing.expect(!cfg.shop.?.eligible(shop_role, cfg.activity_module_id, state.active.?.unlocked_experts.items));
    try request(&session, .{ .action_id = second.action_id, .payload = .{ .select_forge_expert = .{ .selection_index = 0 } } });
    try std.testing.expect(cfg.shop.?.eligible(shop_role, cfg.activity_module_id, state.active.?.unlocked_experts.items));
    try std.testing.expectEqual(role_id, state.active.?.roles[0].role_id);
    const saved = try Save.encode(a, state, &session.grid_fight_formations, cfg);
    defer a.free(saved);
    try Save.decode(a, saved, state, &session.grid_fight_formations, cfg);
    try std.testing.expectEqualSlices(u32, &.{role_id}, state.active.?.unlocked_experts.items);
}

test "GridFight forge choice full bench retry can complete a merge" {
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
    try start(&session, cfg, 103101);
    const state = &session.grid_fight_state;
    const choice = state.active.?.forge_choices.items[0];
    const candidate = choice.candidates[0];
    for (state.active.?.forges[0..state.active.?.forge_count]) |*box| box.opened = true;
    for (cfg.role_rules.?.entries.items) |entry| {
        if (!entry.ordinary_pool or entry.role_id == candidate.role_id) continue;
        const i = state.active.?.role_count;
        state.active.?.roles[i] = .{ .uid = @intCast(i + 100), .role_id = entry.role_id, .star = 1, .pos_index = @intCast(i + 14) };
        state.active.?.role_count += 1;
        if (state.active.?.role_count == 9) break;
    }
    state.active.?.next_role_uid = 200;
    const select = TestWire.HandlePendingActionCsReq{ .action_id = choice.action_id, .payload = .{ .select_forge_role = .{ .selection_index = 0 } } };
    try request(&session, select);
    try std.testing.expect(state.active.?.forge_choices.items[0].selected == null);
    try std.testing.expectEqual(@as(usize, 9), state.active.?.role_count);
    state.active.?.roles[0].role_id = candidate.role_id;
    state.active.?.roles[1].role_id = candidate.role_id;
    try request(&session, select);
    try std.testing.expectEqual(@as(?u32, 0), state.active.?.forge_choices.items[0].selected);
    try std.testing.expectEqual(@as(usize, 8), state.active.?.role_count);
}
