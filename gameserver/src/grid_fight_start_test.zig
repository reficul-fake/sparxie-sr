const SessionTest = @import("SessionTestSupport.zig");
const std = @import("std");
const protocol = @import("protocol");
const TestWire = protocol.client.grid_fight;
const command_ids = protocol.client.commands;
const guard = @import("RequestGuard.zig");
const Packet = @import("Packet.zig");
const Session = @import("Session.zig");
const Kcp = @import("Kcp.zig");
const ConfigCache = @import("manager/config_mgr.zig").GameConfigCache;
const Config = @import("GridFightConfig.zig");
const State = @import("GridFightState.zig");
const fixtures = @import("GridFightTestFixtures.zig");

// Independent Python protobuf fixture: season1, OC=true, division10950.
const start_body = [_]u8{ 0x30, 0x01, 0x38, 0x01, 0x60, 0xc6, 0x55 };

fn configFor(a: std.mem.Allocator) !Config {
    return configForOpening(a, false);
}

fn configForOpening(a: std.mem.Allocator, opening: bool) !Config {
    var bootstrap = try @import("GridFightBootstrap.zig").load(a, "../resources/GridFightBootstrapConfig.json");
    // Action cases use a funded shop independently of the normal opening balance.
    if (!opening) bootstrap.player.gold = 1500;
    var rewards = try @import("GridFightRewards.zig").load(a, "../resources/GridFightRewardConfig.json");
    // Action-specific fixtures isolate their own rewards; the opening contract
    // test below enables the real constant-driven supply explicitly.
    if (!opening) rewards.initial_pools.clearRetainingCapacity();
    return .{
        .season_id = 1,
        .sub_season_id = 4,
        .division_id = 10950,
        .bootstrap = bootstrap,
        .rewards = rewards,
        .forge = try @import("GridFightForge.zig").load(a, "../resources"),
        .catalog = try @import("GridFightCatalog.zig").load(a, "../resources", 1),
        .difficulty = try @import("GridFightDifficulty.zig").load(a, "../resources", 1),
        .effects = try @import("GridFightEffects.zig").load(a, "../resources/GridFightEffectsConfig.json"),
        .consumables = try @import("GridFightConsumables.zig").load(a, "../resources"),
        .lifecycle = try @import("GridFightLifecycle.zig").load(a, "../resources"),
        .shop = try @import("GridFightShop.zig").load(a, "../resources", 1),
        .progression = try @import("GridFightProgression.zig").load(a, "../resources"),
        .role_rules = try @import("GridFightRoleRules.zig").load(a, "../resources", 1),
        .equipment_rules = try @import("GridFightEquipmentRules.zig").load(a, "../resources"),
        .battle_config = try Config.BattleConfig.load(a, "../resources"),
        .battle_traits = try Config.BattleTraits.load(a, "../resources"),
        .monster_waves = try Config.MonsterWaves.load(a, "../resources"),
        .encounters = try Config.Encounters.load(a, "../resources"),
    };
}

fn unexpectedOutput(ctx: *anyopaque, _: []const u8) void {
    const called: *bool = @ptrCast(@alignCast(ctx));
    called.* = true;
}

fn playerFrom(info: *const TestWire.SessionInfo) !*const TestWire.PlayerInfo {
    for (info.components.items) |*component| {
        if (component.get_payload(.player) != null) return component.get_payload_ptr(.player).?;
    }
    return error.MissingPlayerComponent;
}

fn stageFrom(info: *const TestWire.SessionInfo) !*const TestWire.StageInfo {
    for (info.components.items) |*component| {
        if (component.get_payload(.stage) != null) return component.get_payload_ptr(.stage).?;
    }
    return error.MissingStageComponent;
}

fn expectActive(info: *const TestWire.SessionInfo, gold: u32) !void {
    try std.testing.expectEqual(@as(u32, 1), info.session_uid);
    try std.testing.expectEqual(@as(u32, 1), info.season_id);
    try std.testing.expectEqual(@as(u32, 10950), info.division_id);
    try std.testing.expect(info.is_over_charge_mode);
    try std.testing.expect(info.modifiers != null);
    try std.testing.expect(info.context_data != null);
    var has_values = false;
    var has_collection = false;
    for (info.components.items) |component| {
        has_values = has_values or component.get_payload(.context_value) != null;
        has_collection = has_collection or component.get_payload(.pray_quest) != null;
    }
    try std.testing.expect(has_values);
    try std.testing.expect(has_collection);
    const stage = try stageFrom(info);
    try std.testing.expect(stage.battle_statistics != null);
    const player = try playerFrom(info);
    try std.testing.expectEqual(gold, player.gold);
    try std.testing.expect(player.tutorial_info != null);
    try std.testing.expectEqual(@as(usize, 0), player.tutorial_info.?.finished_task_ids.items.len);
}

test "GridFight actual Session lifecycle preserves active UID and mutable gold" {
    const a = std.testing.allocator;
    // Only grid_fight_config is accessed by these handlers.
    var cache: ConfigCache = undefined;
    cache.grid_fight_config = try configFor(a);
    defer cache.grid_fight_config.?.deinit();
    var output_called = false;
    var kcp = try Kcp.init(a, 1, 2, &output_called, unexpectedOutput);
    defer kcp.deinit();
    var session = Session.init(std.net.Address.initIp4(.{ 127, 0, 0, 1 }, 0), &kcp, a, a, &cache);
    defer session.deinit();

    const pairs = [_]struct { req: u16, rsp: u16, request_cmd: protocol.CmdID, response_cmd: protocol.CmdID }{
        .{ .req = 8794, .rsp = 8717, .request_cmd = .CmdGridFightStartGamePlayCsReq, .response_cmd = .CmdGridFightStartGamePlayScRsp },
        .{ .req = 8416, .rsp = 8783, .request_cmd = .CmdGridFightResumeGamePlayCsReq, .response_cmd = .CmdGridFightResumeGamePlayScRsp },
        .{ .req = 8680, .rsp = 8580, .request_cmd = .CmdGridFightGetDataCsReq, .response_cmd = .CmdGridFightGetDataScRsp },
        .{ .req = 8503, .rsp = 8629, .request_cmd = .CmdGridFightGetGameFormationsCsReq, .response_cmd = .CmdGridFightGetGameFormationsScRsp },
        .{ .req = 8462, .rsp = 8574, .request_cmd = .CmdGridFightQuitSettleCsReq, .response_cmd = .CmdGridFightQuitSettleScRsp },
        .{ .req = 8528, .rsp = 8671, .request_cmd = .CmdGridFightQuitLeaveGamePlayCsReq, .response_cmd = .CmdGridFightQuitLeaveGamePlayScRsp },
    };
    for (pairs) |pair| {
        try std.testing.expectEqual(pair.request_cmd, try guard.resolve(pair.req));
        try std.testing.expectEqual(pair.req, try command_ids.toWire(pair.request_cmd));
        try std.testing.expectEqual(pair.rsp, try command_ids.toWire(pair.response_cmd));
        try std.testing.expectError(error.UnadaptedRequest, guard.resolve(pair.rsp));
    }

    try SessionTest.request(&session, 8680, &.{});
    try std.testing.expectEqual(@as(usize, 1), SessionTest.messageCount(&kcp));
    {
        var before = try SessionTest.response(protocol.client.login_initialization.GridFightGetDataScRsp, &kcp, 0, 8580, a);
        defer before.deinit();
        try std.testing.expect(before.active_session == null);
        try std.testing.expect(session.grid_fight_state.active == null);
    }

    try SessionTest.request(&session, 8794, &start_body);
    try SessionTest.request(&session, 8680, &.{});
    try std.testing.expectEqual(@as(usize, 3), SessionTest.messageCount(&kcp));
    {
        var started = try SessionTest.response(TestWire.StartGameScRsp, &kcp, 1, 8717, a);
        defer started.deinit();
        try std.testing.expectEqual(@as(u32, 0), started.retcode);
        try std.testing.expect(started.active_session != null);
        try expectActive(&started.active_session.?, 0);
        var queried = try SessionTest.response(protocol.client.login_initialization.GridFightGetDataScRsp, &kcp, 2, 8580, a);
        defer queried.deinit();
        try std.testing.expect(queried.active_session != null);
        try expectActive(&queried.active_session.?, 0);
        const start_info = try started.active_session.?.encode(a);
        defer a.free(start_info);
        const query_info = try queried.active_session.?.encode(a);
        defer a.free(query_info);
        try std.testing.expectEqualSlices(u8, start_info, query_info);
    }

    session.grid_fight_state.active.?.gold = 37;
    for (0..2) |index| {
        try SessionTest.request(&session, 8680, &.{});
        try std.testing.expectEqual(@as(usize, 4) + index, SessionTest.messageCount(&kcp));
        var queried = try SessionTest.response(protocol.client.login_initialization.GridFightGetDataScRsp, &kcp, 3 + index, 8580, a);
        defer queried.deinit();
        try std.testing.expect(queried.active_session != null);
        try expectActive(&queried.active_session.?, 0);
    }
    // Independent Resume fixture: session UID1.
    try SessionTest.request(&session, 8416, &.{ 0x08, 0x01 });
    try SessionTest.request(&session, 8680, &.{});
    try std.testing.expectEqual(@as(usize, 7), SessionTest.messageCount(&kcp));
    {
        var resumed = try SessionTest.response(TestWire.ResumeGameScRsp, &kcp, 5, 8783, a);
        defer resumed.deinit();
        try std.testing.expectEqual(@as(u32, 0), resumed.retcode);
        var queried = try SessionTest.response(protocol.client.login_initialization.GridFightGetDataScRsp, &kcp, 6, 8580, a);
        defer queried.deinit();
        try std.testing.expect(queried.active_session != null);
        try expectActive(&queried.active_session.?, 0);
    }
    // Saved formations are separate from the active game and must not reset it.
    try SessionTest.request(&session, 8503, &.{});
    try std.testing.expectEqual(@as(usize, 8), SessionTest.messageCount(&kcp));
    {
        var formations = try SessionTest.response(TestWire.GetGameFormationsScRsp, &kcp, 7, 8629, a);
        defer formations.deinit();
        try std.testing.expectEqual(@as(u32, 0), formations.retcode);
        try std.testing.expectEqual(@as(u32, 0), formations.applied_formation_slot);
    }
    try std.testing.expectEqual(@as(u32, 1), session.grid_fight_state.active.?.session_uid);
    try std.testing.expectEqual(@as(u32, 37), session.grid_fight_state.active.?.gold);
    try SessionTest.request(&session, 8680, &.{});
    try std.testing.expectEqual(@as(usize, 9), SessionTest.messageCount(&kcp));
    {
        var queried = try SessionTest.response(protocol.client.login_initialization.GridFightGetDataScRsp, &kcp, 8, 8580, a);
        defer queried.deinit();
        try std.testing.expect(queried.active_session != null);
        try expectActive(&queried.active_session.?, 0);
    }
    // Response IDs must be rejected before attempting to decode this invalid body.
    for (pairs) |pair| try SessionTest.request(&session, pair.rsp, &.{0xff});
    try std.testing.expectEqual(@as(usize, 9), SessionTest.messageCount(&kcp));
    // A temporary LeaveState exit keeps the same game available to Resume.
    try SessionTest.request(&session, 8528, &.{});
    var temporary_leave = try SessionTest.response(TestWire.QuitLeaveGameScRsp, &kcp, 9, 8671, a);
    defer temporary_leave.deinit();
    try std.testing.expectEqual(@as(u32, 1), session.grid_fight_state.active.?.session_uid);
    try SessionTest.request(&session, 8416, &.{ 0x08, 0x01 });
    var reentered = try SessionTest.response(TestWire.ResumeGameScRsp, &kcp, 10, 8783, a);
    defer reentered.deinit();

    // Manual settlement publishes the result and clears the abandoned run immediately.
    try SessionTest.request(&session, 8462, &.{});
    var quit = try SessionTest.response(TestWire.QuitSettleScRsp, &kcp, 11, 8574, a);
    defer quit.deinit();
    var settlement = try SessionTest.response(TestWire.SettleNotify, &kcp, 12, 8739, a);
    defer settlement.deinit();
    try std.testing.expectEqual(@as(u32, 10950), settlement.division_id);
    const record = &settlement.record.?;
    try std.testing.expectEqual(@as(u32, 1), record.reason);
    try std.testing.expect(record.is_over_charge_mode);
    try std.testing.expect(record.excepted_roles != null);
    try std.testing.expect(record.context_data != null);
    try std.testing.expectEqual(@as(usize, 2), record.equipment.items.len);
    // Independent protobuf fixture: authored OverCharge route2200, HP80/100, gold37.
    var expected_stats = try TestWire.SettleStatistics.decode(&.{ 0x10, 0x01, 0x20, 0x64, 0x28, 0x50, 0x38, 0x98, 0x11, 0x50, 0x25, 0x58, 0xc6, 0x55, 0x68, 0x01 }, a);
    defer expected_stats.deinit();
    inline for (.{ "route_id", "left_hp", "total_coin", "section_id", "chapter_id", "division_id", "total_hp" }) |field| {
        try std.testing.expectEqual(@field(expected_stats, field), @field(record.statistics.?, field));
    }
    try std.testing.expect(session.grid_fight_state.active == null);
    try SessionTest.request(&session, 8462, &.{});
    try SessionTest.request(&session, 8462, &.{});
    try std.testing.expectEqual(@as(usize, 15), SessionTest.messageCount(&kcp));

    // A later leave is harmless; the next Start gets a fresh UID/state.
    try SessionTest.request(&session, 8528, &.{});
    var final_leave = try SessionTest.response(TestWire.QuitLeaveGameScRsp, &kcp, 15, 8671, a);
    defer final_leave.deinit();
    try SessionTest.request(&session, 8680, &.{});
    var finished = try SessionTest.response(protocol.client.login_initialization.GridFightGetDataScRsp, &kcp, 16, 8580, a);
    defer finished.deinit();
    try std.testing.expect(finished.active_session == null);
    try std.testing.expect(session.grid_fight_state.active == null);
    try SessionTest.request(&session, 8794, &start_body);
    var restarted = try SessionTest.response(TestWire.StartGameScRsp, &kcp, 17, 8717, a);
    defer restarted.deinit();
    try std.testing.expectEqual(@as(u32, 2), restarted.active_session.?.session_uid);
    try std.testing.expect(!session.grid_fight_state.active.?.settlement_pending);
    session.grid_fight_state.active.?.orbs.items[0].reward = .{ .orb_id = 197, .gold = 1 };
    try SessionTest.request(&session, 8741, &.{ 0x7a, 0x01, 0x01 });
    var claim = try SessionTest.response(TestWire.GetOrbScRsp, &kcp, 18, 8492, a);
    defer claim.deinit();
    var reward = try SessionTest.response(TestWire.SyncUpdateResultScNotify, &kcp, 19, 8711, a);
    defer reward.deinit();
    try std.testing.expectEqual(@as(u32, 1501), reward.sources.items[0].updates.items[0].get_payload(.gold_total).?);
    try std.testing.expect(!output_called);
}

test "GridFight initial Stage matches independent protobuf fixture and required children are present" {
    const a = std.testing.allocator;
    var state: State = .{};
    defer state.deinit();
    var config = try configFor(a);
    defer config.deinit();
    const packet = Packet{ .cmd_id = 8794, .head = &.{}, .body = @constCast(&start_body), .allocator = a };
    var start = try packet.getProto(TestWire.StartGameCsReq, a);
    // Keep random difficulty affixes out of this fixed Stage wire fixture.
    start.division_id = 10101;
    defer start.deinit();
    try state.start(a, config, start);
    var info = (try state.makeInfo(a, config.activity_module_id)).?;
    defer info.deinit();

    // Python protobuf encoding of OverCharge route2000/chapter1/section1, battle-node#325,
    // camp1, option1, wave1, monster100203025, star1, invasion0, empty statistics#14.
    const stage_fixture = [_]u8{
        0x2a, 0x02, 0x40, 0x01, 0x2a, 0x02, 0x40, 0x02, 0x2a, 0x02, 0x40, 0x04,
        0x30, 0xd0, 0x0f, 0x58, 0x01, 0x6a, 0x18, 0xaa, 0x14, 0x15, 0x20, 0x01,
        0x3a, 0x11, 0x40, 0x01, 0x4a, 0x0d, 0x42, 0x09, 0x08, 0x01, 0x10, 0x01,
        0x20, 0x91, 0xf4, 0xe3, 0x2f, 0x70, 0x01, 0x72, 0x00, 0x78, 0x01,
    };
    const stage = try stageFrom(&info);
    try std.testing.expect(stage.battle_statistics != null);
    const encoded_stage = try stage.encode(a);
    defer a.free(encoded_stage);
    try std.testing.expectEqualSlices(u8, &stage_fixture, encoded_stage);

    const player = try playerFrom(&info);
    try std.testing.expectEqual(@as(u32, 3), player.level);
    try std.testing.expectEqual(@as(u32, 100), player.hp);
    try std.testing.expectEqual(@as(u32, 100), player.max_hp);
    try std.testing.expect(player.lock_info != null);
    try std.testing.expect(player.tutorial_info != null);
    try std.testing.expectEqual(@as(usize, 0), player.tutorial_info.?.finished_task_ids.items.len);
    const encoded_player = try player.encode(a);
    defer a.free(encoded_player);
    // Independent tag285 length-delimited key and empty child; presence is required.
    try std.testing.expect(std.mem.indexOf(u8, encoded_player, &.{ 0xea, 0x11, 0x00 }) != null);
    // Independent tag1604 key: the tutorial child must be present even when empty.
    try std.testing.expect(std.mem.indexOf(u8, encoded_player, &.{ 0xa2, 0x64, 0x00 }) != null);
}

test "GridFight request mode selects its route through Start GetData and Resume" {
    const a = std.testing.allocator;
    var config = try configFor(a);
    defer config.deinit();
    for ([_]bool{ false, true }) |over_charge| {
        var state: State = .{};
        defer state.deinit();
        try state.start(a, config, .{ .season_id = 1, .division_id = 10950, .is_over_charge_mode = over_charge });
        var started = (try state.makeInfo(a, config.activity_module_id)).?;
        defer started.deinit();
        const expected: u32 = if (over_charge) 2200 else 1200;
        try std.testing.expectEqual(expected, (try stageFrom(&started)).route_id);
        try std.testing.expectEqual(over_charge, started.is_over_charge_mode);
        try state.resumeGame(started.session_uid);
        var resumed = (try state.makeInfo(a, config.activity_module_id)).?;
        defer resumed.deinit();
        try std.testing.expectEqual(expected, (try stageFrom(&resumed)).route_id);
        try std.testing.expectEqual(over_charge, resumed.is_over_charge_mode);
    }
}

fn augmentsFrom(info: *const TestWire.SessionInfo) !*const TestWire.AugmentState {
    for (info.components.items) |*component| if (component.get_payload(.augments) != null) return component.get_payload_ptr(.augments).?;
    return error.MissingAugmentComponent;
}
fn orbsFrom(info: *const TestWire.SessionInfo) !*const TestWire.OrbState {
    for (info.components.items) |*component| if (component.get_payload(.orbs) != null) return component.get_payload_ptr(.orbs).?;
    return error.MissingOrbComponent;
}

test "GridFight opening investment environment and gold orbs complete through Session and resume" {
    const a = std.testing.allocator;
    var cache: ConfigCache = undefined;
    cache.grid_fight_config = try configFor(a);
    defer cache.grid_fight_config.?.deinit();
    cache.grid_fight_config.?.bootstrap.?.orb.count_min = 2;
    cache.grid_fight_config.?.bootstrap.?.orb.count_max = 2;
    var called = false;
    var kcp = try Kcp.init(a, 1, 2, &called, unexpectedOutput);
    defer kcp.deinit();
    var session = Session.init(std.net.Address.initIp4(.{ 127, 0, 0, 1 }, 0), &kcp, a, a, &cache);
    defer session.deinit();
    try SessionTest.request(&session, 8794, &start_body);
    {
        var started = try SessionTest.response(TestWire.StartGameScRsp, &kcp, 0, 8717, a);
        defer started.deinit();
        const info = &started.active_session.?;
        try std.testing.expect(info.pending_action != null);
        try std.testing.expectEqual(@as(u32, 1), info.pending_action.?.action_id);
        try std.testing.expectEqualSlices(u32, &session.grid_fight_state.active.?.portal_choices, info.pending_action.?.get_payload(.portal_selection).?.portal_ids.items);
        try std.testing.expect(info.pending_action.?.get_payload(.augment_selection) == null);
        try std.testing.expectEqual(@as(usize, 0), (try orbsFrom(info)).orbs.items.len);
        try std.testing.expectEqual(@as(u32, 0), (try playerFrom(info)).gold);
    }
    // Independent Google protobuf fixtures, not this Zig encoder's request output.
    session.grid_fight_state.active.?.portal_choices[0] = 101;
    try SessionTest.request(&session, 8477, &.{ 0x60, 0x01, 0xa2, 0x73, 0x02, 0x48, 0x65 });
    var ack = try SessionTest.response(TestWire.HandlePendingActionScRsp, &kcp, 1, 8757, a);
    defer ack.deinit();
    try std.testing.expectEqual(@as(u32, 1), ack.action_id);
    var changed = try SessionTest.queuedPacket(&kcp, 2, a);
    defer changed.deinit();
    try std.testing.expectEqual(@as(u16, 8711), changed.cmd_id);
    var changed_info = try changed.getProto(TestWire.SyncUpdateResultScNotify, a);
    defer changed_info.deinit();
    try std.testing.expectEqual(@as(u32, 101), changed_info.sources.items[0].updates.items[0].get_payload(.add_portal).?.portal_id);
    var opening_orbs: usize = 0;
    for (changed_info.sources.items[0].updates.items) |update| if (update.get_payload(.add_orb)) |orb| {
        try std.testing.expectEqual(session.grid_fight_state.active.?.orbs.items[opening_orbs].uid, orb.uid);
        opening_orbs += 1;
    };
    try std.testing.expectEqual(@as(usize, 2), opening_orbs);
    try std.testing.expectEqual(@as(u32, 11), changed_info.sources.items[1].source_kind);
    try std.testing.expectEqualSlices(u32, &.{101}, changed_info.sources.items[1].source_args.items);
    try std.testing.expectEqual(@as(usize, 0), changed_info.sources.items[1].updates.items.len);
    try std.testing.expectEqual(@as(u32, 2), changed_info.sources.items[0].source_kind);
    const supply = changed_info.sources.items[0].updates.items;
    const first_box = supply[supply.len - 2].get_payload(.add_forge).?;
    const second_box = supply[supply.len - 1].get_payload(.add_forge).?;
    try std.testing.expectEqual(@as(u32, 99999), first_box.forge_id);
    try std.testing.expectEqual(@as(u32, 99999), second_box.forge_id);
    try std.testing.expect(first_box.uid != second_box.uid);
    try std.testing.expect(first_box.pos_index != second_box.pos_index);
    const control = &changed_info.sources.items[2];
    try std.testing.expectEqual(@as(u32, 1), control.updates.items[0].get_payload(.finished_action_id));
    try std.testing.expect(control.updates.items[1].get_payload(.pending_action).?.get_payload(.round_begin) != null);
    try SessionTest.request(&session, 8680, &.{});
    {
        var queried = try SessionTest.response(protocol.client.login_initialization.GridFightGetDataScRsp, &kcp, 3, 8580, a);
        defer queried.deinit();
        const info = &queried.active_session.?;
        try std.testing.expect(info.pending_action.?.get_payload(.round_begin) != null);
        try std.testing.expectEqual(@as(usize, 0), (try augmentsFrom(info)).owned.items.len);
        try std.testing.expectEqual(@as(u32, 101), (try stageFrom(info)).portals.items[0].portal_id);
    }
    session.grid_fight_state.active.?.orbs.items[0].reward = .{ .orb_id = 197, .gold = 1 };
    try SessionTest.request(&session, 8741, &.{ 0x7a, 0x01, 0x01 });
    var orb_ack = try SessionTest.response(TestWire.GetOrbScRsp, &kcp, 4, 8492, a);
    defer orb_ack.deinit();
    var awarded = try SessionTest.queuedPacket(&kcp, 5, a);
    defer awarded.deinit();
    try std.testing.expectEqual(@as(u16, 8711), awarded.cmd_id);
    try std.testing.expectEqualSlices(u8, &.{ 0x2a, 0x10, 0x0a, 0x01, 0x01, 0x10, 0x01, 0x4a, 0x04, 0xd0, 0x05, 0xdd, 0x0b, 0x4a, 0x03, 0xa8, 0x72, 0x01 }, awarded.body);
    // The consumed UID must not award gold again or reappear after Resume/GetData.
    try SessionTest.request(&session, 8741, &.{ 0x7a, 0x01, 0x01 });
    try std.testing.expectEqual(@as(usize, 7), SessionTest.messageCount(&kcp));
    try std.testing.expectEqual(@as(u32, 1501), session.grid_fight_state.active.?.gold);
    try SessionTest.request(&session, 8416, &.{ 0x08, 0x01 });
    try SessionTest.request(&session, 8680, &.{});
    var resumed = try SessionTest.response(protocol.client.login_initialization.GridFightGetDataScRsp, &kcp, 8, 8580, a);
    defer resumed.deinit();
    const info = &resumed.active_session.?;
    try std.testing.expect(info.pending_action.?.get_payload(.round_begin) != null);
    try std.testing.expectEqual(@as(usize, 0), (try augmentsFrom(info)).owned.items.len);
    try std.testing.expectEqual(@as(u32, 101), (try stageFrom(info)).portals.items[0].portal_id);
    const remaining = (try orbsFrom(info)).orbs.items;
    try std.testing.expectEqual(@as(usize, 1), remaining.len);
    try std.testing.expectEqual(@as(u32, 2), remaining[0].uid);
    try std.testing.expectEqual(@as(u32, 1501), (try playerFrom(info)).gold);
    try std.testing.expect(!called);
}

fn teamFrom(info: *const TestWire.SessionInfo) !*const TestWire.TeamState {
    for (info.components.items) |*component| if (component.get_payload(.team) != null) return component.get_payload_ptr(.team).?;
    return error.MissingTeamComponent;
}

test "GridFight role orb adds native role on bench and retains it on resume" {
    const a = std.testing.allocator;
    var cache: ConfigCache = undefined;
    cache.grid_fight_config = try configFor(a);
    defer cache.grid_fight_config.?.deinit();
    cache.grid_fight_config.?.bootstrap.?.orb.count_min = 1;
    cache.grid_fight_config.?.bootstrap.?.orb.count_max = 1;
    var called = false;
    var kcp = try Kcp.init(a, 1, 2, &called, unexpectedOutput);
    defer kcp.deinit();
    var session = Session.init(std.net.Address.initIp4(.{ 127, 0, 0, 1 }, 0), &kcp, a, a, &cache);
    defer session.deinit();
    try SessionTest.request(&session, 8794, &start_body);
    fixtures.seedBoxes(&session.grid_fight_state, cache.grid_fight_config.?);
    session.grid_fight_state.active.?.orbs.items[0].reward = .{ .orb_id = 200001, .role_id = 1001, .role_star = 1 };
    try SessionTest.request(&session, 8680, &.{});
    try SessionTest.request(&session, 8741, &.{ 0x7a, 0x01, 0x01 });
    var ack = try SessionTest.response(TestWire.GetOrbScRsp, &kcp, 2, 8492, a);
    defer ack.deinit();
    var granted = try SessionTest.queuedPacket(&kcp, 3, a);
    defer granted.deinit();
    try std.testing.expectEqual(@as(u16, 8711), granted.cmd_id);
    // Independent Google protobuf: source1/UID1, add-role1740, remove-orb1829.
    try std.testing.expectEqualSlices(u8, &.{ 0x2a, 0x18, 0x0a, 0x01, 0x01, 0x10, 0x01, 0x4a, 0x0c, 0xe2, 0x6c, 0x09, 0x08, 0x12, 0x18, 0x64, 0x38, 0xe9, 0x07, 0x50, 0x01, 0x4a, 0x03, 0xa8, 0x72, 0x01 }, granted.body);
    try SessionTest.request(&session, 8416, &.{ 0x08, 0x01 });
    try SessionTest.request(&session, 8680, &.{});
    var resumed = try SessionTest.response(protocol.client.login_initialization.GridFightGetDataScRsp, &kcp, 5, 8580, a);
    defer resumed.deinit();
    const info = &resumed.active_session.?;
    const roles = (try teamFrom(info)).roles.items;
    try std.testing.expectEqual(@as(usize, 1), roles.len);
    try std.testing.expectEqual(@as(u32, 1001), roles[0].role_id);
    try std.testing.expectEqual(@as(u32, 18), roles[0].pos_index);
    try std.testing.expectEqual(@as(u32, 1), roles[0].star);
    try std.testing.expectEqual(@as(usize, 0), (try orbsFrom(info)).orbs.items.len);
    try std.testing.expectEqual(@as(u32, 0), (try playerFrom(info)).gold);
    try std.testing.expect(!called);
}

fn inventoryFrom(info: *const TestWire.SessionInfo) !*const TestWire.InventoryState {
    for (info.components.items) |*component| if (component.get_payload(.inventory) != null) return component.get_payload_ptr(.inventory).?;
    return error.MissingInventoryComponent;
}

test "GridFight all equipment box tiers grant inventory, remove boxes and retain dress on resume" {
    const a = std.testing.allocator;
    var cache: ConfigCache = undefined;
    cache.grid_fight_config = try configFor(a);
    defer cache.grid_fight_config.?.deinit();
    cache.grid_fight_config.?.bootstrap.?.orb.count_min = 1;
    cache.grid_fight_config.?.bootstrap.?.orb.count_max = 1;
    var called = false;
    var kcp = try Kcp.init(a, 1, 2, &called, unexpectedOutput);
    defer kcp.deinit();
    var session = Session.init(std.net.Address.initIp4(.{ 127, 0, 0, 1 }, 0), &kcp, a, a, &cache);
    defer session.deinit();
    try SessionTest.request(&session, 8794, &start_body);
    fixtures.seedBoxes(&session.grid_fight_state, cache.grid_fight_config.?);
    {
        var started = try SessionTest.response(TestWire.StartGameScRsp, &kcp, 0, 8717, a);
        defer started.deinit();
        var prepared = (try session.grid_fight_state.makeInfo(a, 0)).?;
        defer prepared.deinit();
        const boxes = (try teamFrom(&prepared)).forges.items;
        const tiers = [_]u32{ 99999, 99998, 99997, 99991 };
        try std.testing.expectEqual(tiers.len, boxes.len);
        for (boxes, tiers) |box, tier| {
            try std.testing.expectEqual(tier, box.forge_id);
            try std.testing.expectEqual(@as(usize, 4), box.awards.items.len);
            for (box.awards.items, 0..) |award, i| {
                for (box.awards.items[0..i]) |previous| try std.testing.expect(previous.equipment.?.item_id != award.equipment.?.item_id);
            }
        }
        const gear = (try inventoryFrom(&started.active_session.?)).equipment.items;
        try std.testing.expectEqual(@as(usize, 2), gear.len);
        try std.testing.expect(gear[0].item_id != gear[1].item_id);
    }
    // First independent request: forgeUID1000 with default choice index0.
    session.grid_fight_state.active.?.forges[0].candidates[0] = 350201;
    for (0..4) |i| {
        const selected = session.grid_fight_state.active.?.forges[i].candidates[i];
        var input = TestWire.UseForgeCsReq{ .forge_uid = @intCast(1000 + i), .selection_index = @intCast(i) };
        const encoded = try input.encode(a);
        defer a.free(encoded);
        try SessionTest.request(&session, 8765, if (i == 0) &.{ 0x78, 0xe8, 0x07 } else encoded);
        var ack = try SessionTest.response(TestWire.UseForgeScRsp, &kcp, 1 + i * 2, 8495, a);
        defer ack.deinit();
        var notify = try SessionTest.response(TestWire.SyncUpdateResultScNotify, &kcp, 2 + i * 2, 8711, a);
        defer notify.deinit();
        try std.testing.expectEqual(selected, notify.sources.items[0].updates.items[0].get_payload(.items).?.equipment.items[0].item_id);
        try std.testing.expectEqual(@as(u32, @intCast(1000 + i)), notify.sources.items[0].updates.items[1].get_payload(.remove_forge_uid));
    }
    try SessionTest.request(&session, 8680, &.{});
    {
        var queried = try SessionTest.response(protocol.client.login_initialization.GridFightGetDataScRsp, &kcp, 9, 8580, a);
        defer queried.deinit();
        try std.testing.expectEqual(@as(usize, 0), (try teamFrom(&queried.active_session.?)).forges.items.len);
        try std.testing.expectEqual(@as(usize, 6), (try inventoryFrom(&queried.active_session.?)).equipment.items.len);
    }
    session.grid_fight_state.active.?.orbs.items[0].reward = .{ .orb_id = 200001, .role_id = 1001, .role_star = 1 };
    try SessionTest.request(&session, 8741, &.{ 0x7a, 0x01, 0x01 });
    // Dress equipmentUID2002 to roleUID100, then verify full resumed attachment.
    try SessionTest.request(&session, 8655, &.{ 0x28, 0x64, 0x30, 0xd2, 0x0f });
    var dressed = try SessionTest.response(TestWire.EquipDressScRsp, &kcp, 12, 8790, a);
    defer dressed.deinit();
    try SessionTest.request(&session, 8416, &.{ 0x08, 0x01 });
    try SessionTest.request(&session, 8680, &.{});
    var resumed = try SessionTest.response(protocol.client.login_initialization.GridFightGetDataScRsp, &kcp, 15, 8580, a);
    defer resumed.deinit();
    const info = &resumed.active_session.?;
    const team = try teamFrom(info);
    try std.testing.expectEqual(@as(usize, 0), team.forges.items.len);
    try std.testing.expectEqual(@as(u32, 14), team.roles.items[0].pos_index);
    try std.testing.expectEqualSlices(u32, &.{2002}, team.roles.items[0].equipment_uids.items);
    try std.testing.expectEqual(@as(usize, 6), (try inventoryFrom(info)).equipment.items.len);
    try std.testing.expect(!called);
}

test "GridFight four-color startup grants matching bonuses and removes all collected orbs" {
    const a = std.testing.allocator;
    var cache: ConfigCache = undefined;
    cache.grid_fight_config = try configFor(a);
    defer cache.grid_fight_config.?.deinit();
    cache.grid_fight_config.?.bootstrap.?.orb.all_colors = true;
    var called = false;
    var kcp = try Kcp.init(a, 1, 2, &called, unexpectedOutput);
    defer kcp.deinit();
    var session = Session.init(std.net.Address.initIp4(.{ 127, 0, 0, 1 }, 0), &kcp, a, a, &cache);
    defer session.deinit();
    try SessionTest.request(&session, 8794, &start_body);
    fixtures.seedBoxes(&session.grid_fight_state, cache.grid_fight_config.?);
    {
        var started = try SessionTest.response(TestWire.StartGameScRsp, &kcp, 0, 8717, a);
        defer started.deinit();
        try std.testing.expectEqual(@as(usize, 0), (try orbsFrom(&started.active_session.?)).orbs.items.len);
        const player = try playerFrom(&started.active_session.?);
        try std.testing.expectEqual(@as(u32, 3), player.level);
        try std.testing.expectEqual(@as(u32, 3), player.role_max_num);
        try std.testing.expectEqual(@as(u32, 0), player.exp);
    }
    // Portal103 has no extra fixture reward. Its InitialSupply must carry
    // all four pre-rolled UIDs only once, after the preparation flow starts.
    const orb_ids = [_]u32{ 197, 200003, 200005, 200027 };
    session.grid_fight_state.active.?.portal_choices[0] = 103;
    try SessionTest.request(&session, 8477, &.{ 0x60, 0x01, 0xa2, 0x73, 0x02, 0x48, 0x67 });
    var opening = try SessionTest.response(TestWire.SyncUpdateResultScNotify, &kcp, 2, 8711, a);
    defer opening.deinit();
    try std.testing.expectEqual(@as(u32, 2), opening.sources.items[0].source_kind);
    var orb_count: usize = 0;
    for (opening.sources.items[0].updates.items) |update| if (update.get_payload(.add_orb)) |orb| {
        try std.testing.expectEqual(@as(u32, @intCast(orb_count + 1)), orb.uid);
        try std.testing.expectEqual(orb_ids[orb_count], orb.orb_id);
        orb_count += 1;
    };
    try std.testing.expectEqual(@as(usize, 4), orb_count);
    const next_uid = session.grid_fight_state.active.?.next_orb_uid;
    const repeated_at = SessionTest.messageCount(&kcp);
    try SessionTest.request(&session, 8477, &.{ 0x60, 0x01, 0xa2, 0x73, 0x02, 0x48, 0x67 });
    try std.testing.expectEqual(repeated_at + 1, SessionTest.messageCount(&kcp));
    try std.testing.expectEqual(next_uid, session.grid_fight_state.active.?.next_orb_uid);
    const collect_at = SessionTest.messageCount(&kcp);
    // Independent packed request: collect UIDs1,2,3,4 together.
    try SessionTest.request(&session, 8741, &.{ 0x7a, 0x04, 0x01, 0x02, 0x03, 0x04 });
    var ack = try SessionTest.response(TestWire.GetOrbScRsp, &kcp, collect_at, 8492, a);
    defer ack.deinit();
    var notify = try SessionTest.response(TestWire.SyncUpdateResultScNotify, &kcp, collect_at + 1, 8711, a);
    defer notify.deinit();
    try std.testing.expectEqual(@as(usize, 4), notify.sources.items.len);
    try std.testing.expectEqual(@as(u32, 1501), notify.sources.items[0].updates.items[0].get_payload(.gold_total).?);
    const rarities = [_]u32{ 3, 5, 4 };
    const stars = [_]u32{ 1, 1, 3 };
    for (rarities, stars, 0..) |rarity, star, i| {
        const role = notify.sources.items[i + 1].updates.items[0].get_payload(.add_role).?;
        try std.testing.expectEqual(star, role.star);
        var matches = false;
        const config = &cache.grid_fight_config.?;
        const shop = &config.shop.?;
        for (shop.roles.items) |definition| {
            if (definition.role_id != role.role_id or definition.rarity != rarity) continue;
            matches = shop.eligible(definition, config.activity_module_id, &.{});
            break;
        }
        try std.testing.expect(std.mem.indexOfScalar(u32, config.rewards.?.initial_excluded_roles.items, role.role_id) == null);
        try std.testing.expect(matches);
    }
    try SessionTest.request(&session, 8680, &.{});
    var queried = try SessionTest.response(protocol.client.login_initialization.GridFightGetDataScRsp, &kcp, collect_at + 2, 8580, a);
    defer queried.deinit();
    const info = &queried.active_session.?;
    try std.testing.expectEqual(@as(usize, 0), (try orbsFrom(info)).orbs.items.len);
    const team = try teamFrom(info);
    try std.testing.expectEqual(@as(usize, 3), team.roles.items.len);
    try std.testing.expectEqual(@as(usize, 4), team.forges.items.len);
    for (team.roles.items, 0..) |role, i| try std.testing.expectEqual(@as(u32, @intCast(18 + i)), role.pos_index);
    try std.testing.expect(!called);
}

test "GridFight opening strategy is offered at its authored node after investment selection" {
    const a = std.testing.allocator;
    var cache: ConfigCache = undefined;
    cache.grid_fight_config = try configFor(a);
    defer cache.grid_fight_config.?.deinit();
    const catalog = &cache.grid_fight_config.?.catalog.?;
    try std.testing.expect(!catalog.isAugmentNode(1000, 1, 1));
    try std.testing.expect(catalog.isAugmentNode(1000, 1, 3));
    try std.testing.expect(!catalog.isAugmentNode(2000, 1, 1));
    try std.testing.expect(catalog.isAugmentNode(2000, 1, 2));
    cache.grid_fight_config.?.bootstrap.?.over_charge.section_id = 2;
    var called = false;
    var kcp = try Kcp.init(a, 1, 2, &called, unexpectedOutput);
    defer kcp.deinit();
    var session = Session.init(std.net.Address.initIp4(.{ 127, 0, 0, 1 }, 0), &kcp, a, a, &cache);
    defer session.deinit();
    try SessionTest.request(&session, 8794, &start_body);
    session.grid_fight_state.active.?.portal_choices[0] = 101;
    try SessionTest.request(&session, 8477, &.{ 0x60, 0x01, 0xa2, 0x73, 0x02, 0x48, 0x65 });
    var portal_done = try SessionTest.response(TestWire.SyncUpdateResultScNotify, &kcp, 2, 8711, a);
    defer portal_done.deinit();
    const next = portal_done.sources.items[portal_done.sources.items.len - 1].updates.items[1].get_payload_ptr(.pending_action).?;
    try std.testing.expectEqual(@as(u32, 2), next.action_id);
    try std.testing.expect(next.get_payload(.portal_selection) == null);
    try std.testing.expectEqual(@as(usize, 3), next.get_payload(.augment_selection).?.candidates.items.len);
    try SessionTest.request(&session, 8477, &.{ 0x60, 0x02, 0x82, 0x4b, 0x04, 0x18, 0x85, 0x8e, 0x06 });
    var strategy_done = try SessionTest.response(TestWire.SyncUpdateResultScNotify, &kcp, 4, 8711, a);
    defer strategy_done.deinit();
    try std.testing.expectEqual(@as(u32, 100101), strategy_done.sources.items[0].updates.items[0].get_payload(.add_augment).?.owned.?.augment_id);
    try std.testing.expectEqual(@as(u32, 10), strategy_done.sources.items[1].source_kind);
    try std.testing.expectEqualSlices(u32, &.{100101}, strategy_done.sources.items[1].source_args.items);
    try std.testing.expectEqual(@as(usize, 0), strategy_done.sources.items[1].updates.items.len);
    try SessionTest.request(&session, 8680, &.{});
    var data = try SessionTest.response(protocol.client.login_initialization.GridFightGetDataScRsp, &kcp, 5, 8580, a);
    defer data.deinit();
    try std.testing.expect(data.active_session.?.pending_action.?.get_payload(.round_begin) != null);
    try std.testing.expectEqual(@as(u32, 101), (try stageFrom(&data.active_session.?)).portals.items[0].portal_id);
    try std.testing.expect(!called);
}

test "GridFight difficulty affixes follow requested division and persist through resume and settlement" {
    const a = std.testing.allocator;
    var config = try configFor(a);
    defer config.deinit();
    const cases = [_]struct { division: u32, count: usize, hp: u32 }{
        .{ .division = 10101, .count = 0, .hp = 100 },
        .{ .division = 10501, .count = 2, .hp = 100 },
        .{ .division = 10601, .count = 2, .hp = 80 },
        .{ .division = 10950, .count = 4, .hp = 80 },
    };
    for (cases) |case| {
        var state = State{};
        defer state.deinit();
        try state.start(a, config, .{ .season_id = 1, .division_id = case.division });
        var before = (try state.makeInfo(a, config.activity_module_id)).?;
        defer before.deinit();
        const stage = try stageFrom(&before);
        try std.testing.expectEqual(case.count, stage.affixes.items.len);
        try std.testing.expectEqual(case.hp, (try playerFrom(&before)).hp);
        try std.testing.expectEqual(@as(u32, 100), (try playerFrom(&before)).max_hp);
        for (stage.affixes.items) |affix| {
            try std.testing.expect(affix.affix_id != 0 and !affix.removed);
        }
        try state.resumeGame(state.active.?.session_uid);
        var after = (try state.makeInfo(a, config.activity_module_id)).?;
        defer after.deinit();
        const resumed = try stageFrom(&after);
        try std.testing.expectEqual(case.hp, (try playerFrom(&after)).hp);
        try std.testing.expectEqualSlices(TestWire.AffixInfo, stage.affixes.items, resumed.affixes.items);
        var settlement = (try state.makeManualSettlement(a, config.activity_module_id)).?;
        defer settlement.deinit();
        try std.testing.expectEqual(case.hp, settlement.record.?.statistics.?.left_hp);
        try std.testing.expectEqual(@as(u32, 100), settlement.record.?.statistics.?.total_hp);
        try std.testing.expectEqualSlices(TestWire.AffixInfo, stage.affixes.items, settlement.record.?.affixes.items);
    }
    // Independent Google protobuf sample: AffixID#8=1001, Removed#12=true.
    var removed = try TestWire.AffixInfo.decode(&.{ 0x40, 0xe9, 0x07, 0x60, 0x01 }, a);
    defer removed.deinit();
    try std.testing.expectEqual(@as(u32, 1001), removed.affix_id);
    try std.testing.expect(removed.removed);
}

test "GridFight Camp Stage snapshot follows the configured chapter through Resume" {
    const a = std.testing.allocator;
    var config = try configFor(a);
    defer config.deinit();
    for ([_]bool{ false, true }) |oc| {
        for (1..4) |chapter| {
            if (oc) config.bootstrap.?.over_charge.chapter_id = @intCast(chapter) else config.bootstrap.?.normal.chapter_id = @intCast(chapter);
            const node = config.bootstrap.?.select(oc).node;
            var state = State{};
            defer state.deinit();
            try state.start(a, config, .{ .season_id = 1, .division_id = 10101, .is_over_charge_mode = oc });
            var before = (try state.makeInfo(a, config.activity_module_id)).?;
            defer before.deinit();
            const stage = try stageFrom(&before);
            try std.testing.expectEqual(@as(usize, 3), stage.camps.items.len);
            for (stage.camps.items, node.chapter_camps) |camp_info, expected| try std.testing.expectEqual(expected.camp_id, camp_info.camp_id);
            const battle = stage.current_node.?.get_payload_ptr(.battle_node).?;
            const current = node.chapter_camps[chapter - 1];
            try std.testing.expectEqual(current.camp_id, battle.camp_id);
            const monster = battle.monster_choices.items[0].waves.items[0].monsters.items[0];
            try std.testing.expectEqual(current.camp_id, monster.camp_id);
            try std.testing.expectEqual(current.monster_id, monster.monster_id);
            try state.resumeGame(state.active.?.session_uid);
            var after = (try state.makeInfo(a, config.activity_module_id)).?;
            defer after.deinit();
            const before_bytes = try before.encode(a);
            defer a.free(before_bytes);
            const after_bytes = try after.encode(a);
            defer a.free(after_bytes);
            try std.testing.expectEqualSlices(u8, before_bytes, after_bytes);
        }
    }
}

test "GridFight reward opening effect stages grant once and preserve real rewards" {
    const a = std.testing.allocator;
    var cache: ConfigCache = undefined;
    cache.grid_fight_config = try configFor(a);
    defer cache.grid_fight_config.?.deinit();
    cache.grid_fight_config.?.bootstrap.?.over_charge.section_id = 2;
    // An explicit test rule demonstrates configured strategy execution; this
    // gold rule is not shipped as a guess about the original Augment script.
    var rewards = std.ArrayList(Config.Effects.Reward).init(a);
    try rewards.append(.{ .kind = .gold, .amount = 7 });
    try cache.grid_fight_config.?.effects.?.rules.append(.{ .source = .augment, .id = 100101, .event = .round_begin, .rewards = rewards });
    var called = false;
    var kcp = try Kcp.init(a, 1, 2, &called, unexpectedOutput);
    defer kcp.deinit();
    var session = Session.init(std.net.Address.initIp4(.{ 127, 0, 0, 1 }, 0), &kcp, a, a, &cache);
    defer session.deinit();
    try SessionTest.request(&session, 8794, &start_body);
    fixtures.seedBoxes(&session.grid_fight_state, cache.grid_fight_config.?);
    session.grid_fight_state.active.?.portal_choices[0] = 101;
    try SessionTest.request(&session, 8477, &.{ 0x60, 0x01, 0xa2, 0x73, 0x02, 0x48, 0x65 });
    try std.testing.expectEqual(@as(usize, 6), session.grid_fight_state.active.?.forge_count);
    const after_grant = SessionTest.messageCount(&kcp);
    // Repeating selection only acknowledges; no second pair of reward boxes.
    try SessionTest.request(&session, 8477, &.{ 0x60, 0x01, 0xa2, 0x73, 0x02, 0x48, 0x65 });
    try std.testing.expectEqual(after_grant + 1, SessionTest.messageCount(&kcp));
    try std.testing.expectEqual(@as(usize, 6), session.grid_fight_state.active.?.forge_count);
    try SessionTest.request(&session, 8477, &.{ 0x60, 0x02, 0x82, 0x4b, 0x04, 0x18, 0x85, 0x8e, 0x06 });
    try std.testing.expectEqual(@as(u32, 1500), session.grid_fight_state.active.?.gold);
    const begin_index = SessionTest.messageCount(&kcp);
    // Independent protobuf: action3 + present-empty RoundBegin oneof774.
    try SessionTest.request(&session, 8477, &.{ 0x60, 0x03, 0xb2, 0x30, 0x00 });
    var stage_update = try SessionTest.queuedPacket(&kcp, begin_index + 1, a);
    defer stage_update.deinit();
    try std.testing.expectEqual(@as(u16, 8711), stage_update.cmd_id);
    try std.testing.expectEqualSlices(u8, &.{ 0x2a, 0x0d, 0x0a, 0x03, 0x85, 0x8e, 0x06, 0x10, 0x0a, 0x4a, 0x04, 0xd0, 0x05, 0xe3, 0x0b, 0x2a, 0x0f, 0x4a, 0x03, 0xf0, 0x76, 0x03, 0x4a, 0x08, 0x92, 0x36, 0x05, 0x68, 0x04, 0xea, 0x5e, 0x00 }, stage_update.body);
    try std.testing.expectEqual(@as(u32, 1507), session.grid_fight_state.active.?.gold);
    const after_begin = SessionTest.messageCount(&kcp);
    try SessionTest.request(&session, 8477, &.{ 0x60, 0x03, 0xb2, 0x30, 0x00 });
    try std.testing.expectEqual(after_begin + 1, SessionTest.messageCount(&kcp));
    try std.testing.expectEqual(@as(u32, 1507), session.grid_fight_state.active.?.gold);
    try session.grid_fight_state.resumeGame(1);
    var data = (try session.grid_fight_state.makeInfo(a, 0)).?;
    defer data.deinit();
    try std.testing.expectEqual(@as(usize, 6), (try teamFrom(&data)).forges.items.len);
    try std.testing.expect(data.pending_action.?.get_payload(.return_preparation) != null);
    const awarded = session.grid_fight_state.active.?.forges[4];
    const item = try session.grid_fight_state.useForge(.{ .forge_uid = awarded.uid, .selection_index = 0 });
    try std.testing.expectEqual(awarded.candidates[0], item.item_id);
    try std.testing.expectEqual(@as(usize, 3), session.grid_fight_state.active.?.equipment.items.len);
    // Independent protobuf: action4 + present-empty ReturnPreparation oneof835.
    try SessionTest.request(&session, 8477, &.{ 0x60, 0x04, 0x9a, 0x34, 0x00 });
    var ready = (try session.grid_fight_state.makeInfo(a, 0)).?;
    defer ready.deinit();
    try std.testing.expect(ready.pending_action == null);
    try std.testing.expectEqual(@as(usize, 5), (try teamFrom(&ready)).forges.items.len);
    var known_forge = try TestWire.Update.decode(&.{ 0xda, 0x63, 0x06, 0x50, 0x01, 0x68, 0x9f, 0x8d, 0x06 }, a);
    defer known_forge.deinit();
    try std.testing.expectEqual(@as(u32, 99999), known_forge.get_payload(.add_forge).?.forge_id);
    try std.testing.expect(!called);
}

test "GridFight Portal reroll keeps the action and persists offers until selection" {
    const a = std.testing.allocator;
    var cache: ConfigCache = undefined;
    cache.grid_fight_config = try Config.load(a, "../resources/GridFightSeasonModule.json", "../resources/GridFightDivisionInfo.json");
    defer cache.grid_fight_config.?.deinit();
    cache.grid_fight_config.?.activity_module_id = 7110501;
    var called = false;
    var kcp = try Kcp.init(a, 1, 2, &called, unexpectedOutput);
    defer kcp.deinit();
    var session = Session.init(std.net.Address.initIp4(.{ 127, 0, 0, 1 }, 0), &kcp, a, a, &cache);
    defer session.deinit();
    const cfg = cache.grid_fight_config.?;
    const state = &session.grid_fight_state;
    try state.start(a, cfg, .{ .season_id = cfg.season_id, .division_id = cfg.division_id, .is_over_charge_mode = true });
    var started = (try state.makeInfo(a, cfg.activity_module_id)).?;
    defer started.deinit();
    const opening = started.pending_action.?.get_payload_ptr(.portal_selection).?;
    try std.testing.expectEqual(@as(u32, 0), opening.roll_times);
    try std.testing.expectEqual(@as(u32, 3), opening.max_roll_times);
    const run = &state.active.?;
    try std.testing.expectEqual(@as(u32, 0), run.gold);
    try std.testing.expect(run.orbs.items.len >= 1 and run.orbs.items.len <= 3);
    var previous = run.portal_choices;
    try std.testing.expectEqualSlices(u32, &previous, opening.portal_ids.items);
    // Independent Google protobuf fixture: action1 + empty reroll branch1652.
    for (1..4) |roll| {
        const index = SessionTest.messageCount(&kcp);
        try SessionTest.request(&session, 8477, &.{ 0x60, 0x01, 0xa2, 0x67, 0x00 });
        var ack = try SessionTest.response(TestWire.HandlePendingActionScRsp, &kcp, index, 8757, a);
        defer ack.deinit();
        try std.testing.expectEqual(@as(u32, 0), ack.retcode);
        var notify = try SessionTest.response(TestWire.SyncUpdateResultScNotify, &kcp, index + 1, 8711, a);
        defer notify.deinit();
        // Preparation coalesces duplicate actions into the last source.
        var offer: ?*TestWire.PortalSelection = null;
        for (notify.sources.items) |source| {
            for (source.updates.items) |*update| {
                const action = update.get_payload_ptr(.pending_action) orelse continue;
                const portal = action.get_payload_ptr(.portal_selection) orelse continue;
                try std.testing.expectEqual(@as(u32, 1), action.action_id);
                try std.testing.expect(offer == null);
                offer = portal;
            }
        }
        const selection = offer orelse return error.MissingPortalSelection;
        try std.testing.expectEqualSlices(u32, &session.grid_fight_state.portal_rounds.?.items[roll], selection.portal_ids.items);
        try std.testing.expectEqual(@as(u32, @intCast(roll)), selection.roll_times);
        try std.testing.expectEqual(@as(u32, 3), selection.max_roll_times);
        try std.testing.expectEqual(@as(usize, 3), selection.portal_ids.items.len);
        for (selection.portal_ids.items, 0..) |id, i| {
            try std.testing.expect(std.mem.indexOfScalar(u32, &previous, id) == null);
            try std.testing.expect(std.mem.indexOfScalar(u32, selection.portal_ids.items[0..i], id) == null);
            try std.testing.expect(id != 1202 and id != 1120);
        }
        @memcpy(&previous, selection.portal_ids.items);
    }
    const exhausted_index = SessionTest.messageCount(&kcp);
    try SessionTest.request(&session, 8477, &.{ 0x60, 0x01, 0xa2, 0x67, 0x00 });
    var exhausted = try SessionTest.response(TestWire.HandlePendingActionScRsp, &kcp, exhausted_index, 8757, a);
    defer exhausted.deinit();
    try std.testing.expectEqual(@as(u32, 6957), exhausted.retcode);
    try std.testing.expectEqual(exhausted_index + 1, SessionTest.messageCount(&kcp));
    try std.testing.expectEqualSlices(u32, &previous, &session.grid_fight_state.active.?.portal_choices);
    const Save = @import("GridFightSave.zig");
    const bytes = try Save.encode(a, state, &session.grid_fight_formations, cfg);
    defer a.free(bytes);
    var restored = State{};
    defer restored.deinit();
    var formations = @import("GridFightFormation.zig"){};
    defer formations.deinit();
    try Save.decode(a, bytes, &restored, &formations, cfg);
    try restored.resumeGame(state.active.?.session_uid);
    var resumed = (try restored.makeInfo(a, cfg.activity_module_id)).?;
    defer resumed.deinit();
    const saved = resumed.pending_action.?.get_payload_ptr(.portal_selection).?;
    try std.testing.expectEqualSlices(u32, &previous, saved.portal_ids.items);
    try std.testing.expectEqual(@as(u32, 3), saved.roll_times);
    // Selecting a newly offered ID must validate against the saved offers.
    try std.testing.expectEqual(previous[0], try restored.selectPortal(.{ .action_id = 1, .payload = .{ .select_portal = .{ .portal_id = previous[0] } } }));
    try std.testing.expect(!called);
}

fn addRewardRule(config: *Config, a: std.mem.Allocator, source: Config.Effects.Source, id: u32, event: Config.Effects.Event, rows: []const Config.Effects.Reward) !void {
    var rewards = std.ArrayList(Config.Effects.Reward).init(a);
    errdefer rewards.deinit();
    try rewards.appendSlice(rows);
    try config.effects.?.rules.append(.{ .source = source, .id = id, .event = event, .rewards = rewards });
}

fn openRewardBoxes(session: *Session, a: std.mem.Allocator) !void {
    const count = session.grid_fight_state.active.?.forge_count;
    for (0..count) |i| {
        const box = session.grid_fight_state.active.?.forges[i];
        if (box.opened) continue;
        const body = try (TestWire.UseForgeCsReq{ .forge_uid = box.uid, .selection_index = 0 }).encode(a);
        defer a.free(body);
        try SessionTest.request(session, 8765, body);
    }
}

test "GridFight reward boxes reuse opened slots and keep inventory beyond eight items" {
    const a = std.testing.allocator;
    var cache: ConfigCache = undefined;
    cache.grid_fight_config = try configFor(a);
    defer cache.grid_fight_config.?.deinit();
    cache.grid_fight_config.?.bootstrap.?.normal.section_id = 1;
    try addRewardRule(&cache.grid_fight_config.?, a, .portal, 101, .round_begin, &.{.{ .kind = .forge, .id = 99999, .amount = 3 }});
    try addRewardRule(&cache.grid_fight_config.?, a, .portal, 101, .chapter_begin, &.{.{ .kind = .forge, .id = 99999, .amount = 3 }});
    var called = false;
    var kcp = try Kcp.init(a, 1, 2, &called, unexpectedOutput);
    defer kcp.deinit();
    var session = Session.init(std.net.Address.initIp4(.{ 127, 0, 0, 1 }, 0), &kcp, a, a, &cache);
    defer session.deinit();
    // Normal route starts outside an Augment node.
    try SessionTest.request(&session, 8794, &.{ 0x30, 0x01, 0x60, 0xc6, 0x55 });
    fixtures.seedBoxes(&session.grid_fight_state, cache.grid_fight_config.?);
    try openRewardBoxes(&session, a);
    try std.testing.expectEqual(@as(usize, 6), session.grid_fight_state.active.?.equipment.items.len);
    session.grid_fight_state.active.?.portal_choices[0] = 101;
    try SessionTest.request(&session, 8477, &.{ 0x60, 0x01, 0xa2, 0x73, 0x02, 0x48, 0x65 });
    // New rewards can reuse original opened slots, but never their old UIDs.
    try std.testing.expectEqual(@as(u32, 1004), session.grid_fight_state.active.?.forges[0].uid);
    try std.testing.expectEqual(@as(u32, 1005), session.grid_fight_state.active.?.forges[1].uid);
    try openRewardBoxes(&session, a);
    const before_round = SessionTest.messageCount(&kcp);
    try SessionTest.request(&session, 8477, &.{ 0x60, 0x03, 0xb2, 0x30, 0x00 });
    var update = try SessionTest.response(TestWire.SyncUpdateResultScNotify, &kcp, before_round + 1, 8711, a);
    defer update.deinit();
    var box_count: usize = 0;
    for (update.sources.items) |source| {
        for (source.updates.items) |change| {
            if (change.get_payload(.add_forge)) |box| {
                try std.testing.expectEqual(@as(u32, 11), source.source_kind);
                try std.testing.expectEqualSlices(u32, &.{101}, source.source_args.items);
                try std.testing.expectEqual(@as(u32, @intCast(1006 + box_count)), box.uid);
                try std.testing.expectEqual(@as(usize, 4), box.awards.items.len);
                box_count += 1;
            }
        }
    }
    try std.testing.expectEqual(@as(usize, 6), box_count);
    const after_round = SessionTest.messageCount(&kcp);
    try SessionTest.request(&session, 8477, &.{ 0x60, 0x03, 0xb2, 0x30, 0x00 });
    try std.testing.expectEqual(after_round + 1, SessionTest.messageCount(&kcp));
    try openRewardBoxes(&session, a);
    try session.grid_fight_state.resumeGame(1);
    var info = (try session.grid_fight_state.makeInfo(a, 0)).?;
    defer info.deinit();
    const inventory = try inventoryFrom(&info);
    try std.testing.expectEqual(@as(usize, 14), inventory.equipment.items.len);
    try std.testing.expectEqual(@as(usize, 0), (try teamFrom(&info)).forges.items.len);
    for (inventory.equipment.items, 0..) |item, i| try std.testing.expectEqual(@as(u32, @intCast(2000 + i)), item.uid);
    try std.testing.expect(!called);
}

test "GridFight reward triggers respect source, chapter start, action order and retries" {
    const a = std.testing.allocator;
    for ([_]u32{ 1, 2 }) |section| {
        var cache: ConfigCache = undefined;
        cache.grid_fight_config = try configFor(a);
        defer cache.grid_fight_config.?.deinit();
        cache.grid_fight_config.?.bootstrap.?.normal.section_id = section;
        try addRewardRule(&cache.grid_fight_config.?, a, .portal, 102, .acquire, &.{.{ .kind = .gold, .amount = 5 }});
        try addRewardRule(&cache.grid_fight_config.?, a, .portal, 102, .round_begin, &.{.{ .kind = .gold, .amount = 7 }});
        try addRewardRule(&cache.grid_fight_config.?, a, .portal, 102, .chapter_begin, &.{.{ .kind = .gold, .amount = 11 }});
        try addRewardRule(&cache.grid_fight_config.?, a, .portal, 103, .round_begin, &.{.{ .kind = .gold, .amount = 1000 }});
        try addRewardRule(&cache.grid_fight_config.?, a, .augment, 100101, .round_begin, &.{.{ .kind = .gold, .amount = 1000 }});
        var called = false;
        var kcp = try Kcp.init(a, 1, 2, &called, unexpectedOutput);
        defer kcp.deinit();
        var session = Session.init(std.net.Address.initIp4(.{ 127, 0, 0, 1 }, 0), &kcp, a, a, &cache);
        defer session.deinit();
        try SessionTest.request(&session, 8794, &.{ 0x30, 0x01, 0x60, 0xc6, 0x55 });
        // A stage cannot run before investment selection.
        const early_index = SessionTest.messageCount(&kcp);
        try SessionTest.request(&session, 8477, &.{ 0x60, 0x03, 0xb2, 0x30, 0x00 });
        var early = try SessionTest.response(TestWire.HandlePendingActionScRsp, &kcp, early_index, 8757, a);
        defer early.deinit();
        try std.testing.expectEqual(@as(u32, @intFromEnum(protocol.Retcode.RET_GRID_FIGHT_PARAM_NOT_MATCH)), early.retcode);
        try std.testing.expect(!session.grid_fight_state.active.?.round_begin_handled);
        session.grid_fight_state.active.?.portal_choices[0] = 102;
        try SessionTest.request(&session, 8477, &.{ 0x60, 0x01, 0xa2, 0x73, 0x02, 0x48, 0x66 });
        try std.testing.expectEqual(@as(u32, 1505), session.grid_fight_state.active.?.gold);
        const selected_count = SessionTest.messageCount(&kcp);
        try SessionTest.request(&session, 8477, &.{ 0x60, 0x01, 0xa2, 0x73, 0x02, 0x48, 0x66 });
        try std.testing.expectEqual(selected_count + 1, SessionTest.messageCount(&kcp));
        // ReturnPreparation must wait for RoundBegin.
        const out_of_order = SessionTest.messageCount(&kcp);
        try SessionTest.request(&session, 8477, &.{ 0x60, 0x04, 0x9a, 0x34, 0x00 });
        var blocked = try SessionTest.response(TestWire.HandlePendingActionScRsp, &kcp, out_of_order, 8757, a);
        defer blocked.deinit();
        try std.testing.expect(blocked.retcode != 0);
        try std.testing.expect(!session.grid_fight_state.active.?.preparation_ready);
        try SessionTest.request(&session, 8477, &.{ 0x60, 0x03, 0xb2, 0x30, 0x00 });
        const expected_gold: u32 = if (section == 1) 1523 else 1512;
        try std.testing.expectEqual(expected_gold, session.grid_fight_state.active.?.gold);
        const finished_count = SessionTest.messageCount(&kcp);
        try SessionTest.request(&session, 8477, &.{ 0x60, 0x03, 0xb2, 0x30, 0x00 });
        try std.testing.expectEqual(finished_count + 1, SessionTest.messageCount(&kcp));
        try SessionTest.request(&session, 8477, &.{ 0x60, 0x04, 0x9a, 0x34, 0x00 });
        try std.testing.expectEqual(expected_gold, session.grid_fight_state.active.?.gold);
        try std.testing.expect(session.grid_fight_state.active.?.preparation_ready);
        try std.testing.expect(!called);
    }
}

test "GridFight reward full bench rolls back a partial grant and permits retry after moving" {
    const a = std.testing.allocator;
    var cache: ConfigCache = undefined;
    cache.grid_fight_config = try configFor(a);
    defer cache.grid_fight_config.?.deinit();
    try addRewardRule(&cache.grid_fight_config.?, a, .portal, 101, .acquire, &.{
        .{ .kind = .gold, .amount = 7 },
        .{ .kind = .forge, .id = 99999, .amount = 1 },
    });
    var called = false;
    var kcp = try Kcp.init(a, 1, 2, &called, unexpectedOutput);
    defer kcp.deinit();
    var session = Session.init(std.net.Address.initIp4(.{ 127, 0, 0, 1 }, 0), &kcp, a, a, &cache);
    defer session.deinit();
    try SessionTest.request(&session, 8794, &start_body);
    fixtures.seedBoxes(&session.grid_fight_state, cache.grid_fight_config.?);
    const state = &session.grid_fight_state;
    state.active.?.role_count = 3;
    state.active.?.next_role_uid = 103;
    for (0..3) |i| state.active.?.roles[i] = .{
        .uid = @intCast(100 + i),
        .role_id = 1009,
        .star = 1,
        .pos_index = @intCast(18 + i),
    };
    var before = (try state.makeInfo(a, 0)).?;
    defer before.deinit();
    const before_bytes = try before.encode(a);
    defer a.free(before_bytes);
    const fail_index = SessionTest.messageCount(&kcp);
    session.grid_fight_state.active.?.portal_choices[0] = 101;
    try SessionTest.request(&session, 8477, &.{ 0x60, 0x01, 0xa2, 0x73, 0x02, 0x48, 0x65 });
    var failed = try SessionTest.response(TestWire.HandlePendingActionScRsp, &kcp, fail_index, 8757, a);
    defer failed.deinit();
    try std.testing.expectEqual(@as(u32, @intFromEnum(protocol.Retcode.RET_GRID_FIGHT_NO_EMPTY_POS)), failed.retcode);
    try std.testing.expectEqual(fail_index + 1, SessionTest.messageCount(&kcp));
    var after = (try state.makeInfo(a, 0)).?;
    defer after.deinit();
    const after_bytes = try after.encode(a);
    defer a.free(after_bytes);
    try std.testing.expectEqualSlices(u8, before_bytes, after_bytes);
    try std.testing.expectEqual(@as(u32, 1004), state.active.?.next_forge_uid);
    // A real placement request frees one bench position without dropping a role.
    var move = TestWire.UpdatePosCsReq.init(a);
    defer move.deinit();
    try move.positions.append(.{ .uid = 102, .pos_index = 1 });
    const move_body = try move.encode(a);
    defer a.free(move_body);
    try SessionTest.request(&session, 8743, move_body);
    try SessionTest.request(&session, 8477, &.{ 0x60, 0x01, 0xa2, 0x73, 0x02, 0x48, 0x65 });
    try std.testing.expectEqual(@as(u32, 1507), state.active.?.gold);
    try std.testing.expectEqual(@as(usize, 7), state.active.?.forge_count);
    try std.testing.expectEqual(@as(u32, 1007), state.active.?.next_forge_uid);
    const applied_count = SessionTest.messageCount(&kcp);
    try SessionTest.request(&session, 8477, &.{ 0x60, 0x01, 0xa2, 0x73, 0x02, 0x48, 0x65 });
    try std.testing.expectEqual(applied_count + 1, SessionTest.messageCount(&kcp));
    try std.testing.expectEqual(@as(u32, 1507), state.active.?.gold);
    // A gold orb followed by a role orb is also atomic when the bench is full.
    while (state.active.?.orbs.items.len < 2) _ = try state.addOrbReward(.{ .orb_id = 197 });
    state.active.?.orbs.shrinkRetainingCapacity(2);
    state.active.?.orbs.items[0].reward = .{ .orb_id = 197, .gold = 5 };
    state.active.?.orbs.items[1].reward = .{ .orb_id = 200001, .role_id = 1001, .role_star = 1 };
    const orb_index = SessionTest.messageCount(&kcp);
    try SessionTest.request(&session, 8741, &.{ 0x7a, 0x02, 0x01, 0x02 });
    var denied_orb = try SessionTest.response(TestWire.GetOrbScRsp, &kcp, orb_index, 8492, a);
    defer denied_orb.deinit();
    try std.testing.expectEqual(@as(u32, @intFromEnum(protocol.Retcode.RET_GRID_FIGHT_NO_EMPTY_POS)), denied_orb.retcode);
    try std.testing.expectEqual(orb_index + 1, SessionTest.messageCount(&kcp));
    try std.testing.expectEqual(@as(u32, 1507), state.active.?.gold);
    try std.testing.expectEqual(@as(usize, 2), state.active.?.orbs.items.len);
    try std.testing.expect(!called);
}

fn placeGridItems(session: *Session, a: std.mem.Allocator, positions: []const TestWire.GridItemPosition) !void {
    var input = TestWire.UpdatePosCsReq.init(a);
    defer input.deinit();
    try input.positions.appendSlice(positions);
    const body = try input.encode(a);
    defer a.free(body);
    try SessionTest.request(session, 8743, body);
}

test "GridFight batch placement rejects occupied cells but accepts a final swap" {
    const a = std.testing.allocator;
    var cache: ConfigCache = undefined;
    cache.grid_fight_config = try configFor(a);
    defer cache.grid_fight_config.?.deinit();
    var called = false;
    var kcp = try Kcp.init(a, 1, 2, &called, unexpectedOutput);
    defer kcp.deinit();
    var session = Session.init(std.net.Address.initIp4(.{ 127, 0, 0, 1 }, 0), &kcp, a, a, &cache);
    defer session.deinit();
    try SessionTest.request(&session, 8794, &start_body);
    fixtures.seedBoxes(&session.grid_fight_state, cache.grid_fight_config.?);
    const current = &session.grid_fight_state.active.?;
    current.role_count = 2;
    current.roles[0] = .{ .uid = 100, .role_id = 1001, .star = 1, .pos_index = 18 };
    current.roles[1] = .{ .uid = 101, .role_id = 1009, .star = 1, .pos_index = 19 };
    for ([_]u32{ 19, 14 }) |destination| {
        const index = SessionTest.messageCount(&kcp);
        try placeGridItems(&session, a, &.{.{ .uid = 100, .pos_index = destination }});
        var reply = try SessionTest.response(TestWire.UpdatePosScRsp, &kcp, index, 8543, a);
        defer reply.deinit();
        try std.testing.expectEqual(@as(u32, @intFromEnum(protocol.Retcode.RET_GRID_FIGHT_POS_EXIST_ITEM)), reply.retcode);
        try std.testing.expectEqual(index + 1, SessionTest.messageCount(&kcp));
        try std.testing.expectEqual(@as(u32, 18), session.grid_fight_state.active.?.roles[0].pos_index);
    }
    const moved_index = SessionTest.messageCount(&kcp);
    try placeGridItems(&session, a, &.{ .{ .uid = 100, .pos_index = 14 }, .{ .uid = 1000, .pos_index = 18 } });
    var accepted = try SessionTest.response(TestWire.UpdatePosScRsp, &kcp, moved_index, 8543, a);
    defer accepted.deinit();
    try std.testing.expectEqual(@as(u32, 0), accepted.retcode);
    try std.testing.expectEqual(@as(usize, 2), accepted.positions.items.len);
    var moved = try SessionTest.response(TestWire.SyncUpdateResultScNotify, &kcp, moved_index + 1, 8711, a);
    defer moved.deinit();
    try std.testing.expectEqual(@as(u32, 14), moved.sources.items[0].updates.items[0].get_payload(.update_role).?.pos_index);
    try std.testing.expectEqual(@as(u32, 18), moved.sources.items[0].updates.items[1].get_payload(.update_forge).?.pos_index);
    try std.testing.expectEqual(@as(u32, 14), session.grid_fight_state.active.?.roles[0].pos_index);
    try std.testing.expectEqual(@as(u32, 18), session.grid_fight_state.active.?.forges[0].pos_index);
    // Opening the moved box releases the cell; its tombstone cannot block it.
    const body = try (TestWire.UseForgeCsReq{ .forge_uid = 1000 }).encode(a);
    defer a.free(body);
    try SessionTest.request(&session, 8765, body);
    try placeGridItems(&session, a, &.{.{ .uid = 101, .pos_index = 18 }});
    try std.testing.expectEqual(@as(u32, 18), session.grid_fight_state.active.?.roles[1].pos_index);
}

test "GridFight batch multi-buy restores merge equipment before a successful full-bench retry" {
    const a = std.testing.allocator;
    var cache: ConfigCache = undefined;
    cache.grid_fight_config = try configFor(a);
    defer cache.grid_fight_config.?.deinit();
    var called = false;
    var kcp = try Kcp.init(a, 1, 2, &called, unexpectedOutput);
    defer kcp.deinit();
    var session = Session.init(std.net.Address.initIp4(.{ 127, 0, 0, 1 }, 0), &kcp, a, a, &cache);
    defer session.deinit();
    try SessionTest.request(&session, 8794, &start_body);
    fixtures.seedBoxes(&session.grid_fight_state, cache.grid_fight_config.?);
    const state = &session.grid_fight_state;
    const current = &state.active.?;
    current.role_count = 6;
    current.next_role_uid = 106;
    current.roles[0] = .{ .uid = 100, .role_id = 1001, .star = 1, .pos_index = 1 };
    current.roles[1] = .{ .uid = 101, .role_id = 1001, .star = 1, .pos_index = 18 };
    for (2..6) |i| current.roles[i] = .{ .uid = @intCast(100 + i), .role_id = 1009, .star = 1, .pos_index = @intCast(17 + i) };
    current.equipment.items[0] = .{ .info = .{ .uid = 2000, .item_id = 350201 }, .role_uid = 100 };
    current.equipment.items[1] = .{ .info = .{ .uid = 2001, .item_id = 350202 }, .role_uid = 101 };
    try current.equipment.append(.{ .info = .{ .uid = 2002, .item_id = 350203 }, .role_uid = 101 });
    try current.equipment.append(.{ .info = .{ .uid = 2003, .item_id = 350204 }, .role_uid = 101 });
    current.shop_offers[0] = .{ .role_id = 1001, .price = 1 };
    current.shop_offers[1] = .{ .role_id = 1001, .price = 20000 };
    var before = (try state.makeInfo(a, 0)).?;
    defer before.deinit();
    const before_bytes = try before.encode(a);
    defer a.free(before_bytes);
    var buy = TestWire.BuyGoodsCsReq.init(a);
    defer buy.deinit();
    buy.goods_indices.clearRetainingCapacity();
    try buy.goods_indices.append(1);
    const bad = try buy.encode(a);
    defer a.free(bad);
    const failed_index = SessionTest.messageCount(&kcp);
    try SessionTest.request(&session, 8454, bad);
    var failed = try SessionTest.response(TestWire.BuyGoodsScRsp, &kcp, failed_index, 8546, a);
    defer failed.deinit();
    try std.testing.expectEqual(@as(u32, @intFromEnum(protocol.Retcode.RET_GRID_FIGHT_COIN_NOT_ENOUGH)), failed.retcode);
    try std.testing.expectEqual(failed_index + 1, SessionTest.messageCount(&kcp));
    var after = (try state.makeInfo(a, 0)).?;
    defer after.deinit();
    const after_bytes = try after.encode(a);
    defer a.free(after_bytes);
    try std.testing.expectEqualSlices(u8, before_bytes, after_bytes);
    try std.testing.expectEqual(@as(u32, 106), state.active.?.next_role_uid);
    buy.goods_indices.clearRetainingCapacity();
    try buy.goods_indices.append(0);
    const good = try buy.encode(a);
    defer a.free(good);
    const success_index = SessionTest.messageCount(&kcp);
    try SessionTest.request(&session, 8454, good);
    var sync = try SessionTest.response(TestWire.SyncUpdateResultScNotify, &kcp, success_index + 1, 8711, a);
    defer sync.deinit();
    try std.testing.expectEqual(@as(u32, 8), @intFromEnum(sync.sources.items[0].source_kind));
    try std.testing.expectEqualSlices(u32, &.{0}, sync.sources.items[0].source_args.items);
    try std.testing.expectEqual(@as(u32, 23), sync.sources.items[0].updates.items[1].get_payload(.add_role).?.pos_index);
    const merge = sync.sources.items[1];
    try std.testing.expectEqual(@as(u32, 9), @intFromEnum(merge.source_kind));
    try std.testing.expectEqual(@as(usize, 4), merge.updates.items.len);
    var removed: [3]u32 = undefined;
    for (merge.updates.items[0..3], &removed) |update, *uid| uid.* = update.get_payload(.remove_role_uid).?;
    // Client UpgradeEvent skips removed[0] and animates the two materials.
    try std.testing.expectEqualSlices(u32, &.{ 100, 106, 101 }, &removed);
    const role = merge.updates.items[3].get_payload(.add_role).?;
    try std.testing.expectEqual(@as(u32, 100), role.uid);
    try std.testing.expectEqual(@as(u32, 2), role.star);
    try std.testing.expectEqual(@as(u32, 1), role.pos_index);
    try std.testing.expectEqualSlices(u32, &.{ 2000, 2001, 2002 }, role.equipment_uids.items);
    // The bought slot and merge are synchronized without resending the shelf.
    try std.testing.expectEqual(@as(usize, 2), sync.sources.items[0].updates.items.len);
    for (sync.sources.items) |source| for (source.updates.items) |update| {
        try std.testing.expect(update.get_payload(.shop) == null);
    };
    try std.testing.expectEqual(@as(u32, 0), state.active.?.equipment.items[3].role_uid);
    try std.testing.expectEqual(@as(u32, 1499), state.active.?.gold);

    // All13 deployed cells and all9 bench cells are occupied, with exactly one
    // target copy. One click must buy the two shelf copies as one merge plan.
    const cfg = cache.grid_fight_config.?;
    state.active.?.forge_count = 0;
    state.active.?.equipment.clearRetainingCapacity();
    state.active.?.role_max_num = 13;
    state.active.?.initial.player.max_bench_role_num = 9;
    state.active.?.roles[0] = .{ .uid = 500, .role_id = 1001, .star = 1, .pos_index = 14 };
    var fill: usize = 1;
    for (cfg.shop.?.roles.items) |candidate| {
        if (candidate.role_id == 1001 or candidate.expert or !cfg.shop.?.eligible(candidate, cfg.activity_module_id, &.{})) continue;
        state.active.?.roles[fill] = .{ .uid = @intCast(500 + fill), .role_id = candidate.role_id, .star = 1, .pos_index = @intCast(if (fill <= 13) fill else fill + 1) };
        fill += 1;
        if (fill == 22) break;
    }
    try std.testing.expectEqual(@as(usize, 22), fill);
    state.active.?.role_count = fill;
    state.active.?.next_role_uid = 600;
    const kept = try state.addEquipment(350201, 0);
    state.active.?.equipment.items[0].role_uid = 500;
    for (&state.active.?.shop_offers) |*offer| offer.* = .{ .role_id = 1009, .price = 1 };
    state.active.?.shop_offers[1] = .{ .role_id = 1001, .price = 1 };
    state.active.?.shop_offers[3] = .{ .role_id = 1001, .price = 1 };
    state.active.?.shop_sold = 0;
    state.active.?.gold = 1;
    buy.goods_indices.clearRetainingCapacity();
    try buy.goods_indices.append(3);
    const poor_bytes = try buy.encode(a);
    defer a.free(poor_bytes);
    const poor_index = SessionTest.messageCount(&kcp);
    try SessionTest.request(&session, 8454, poor_bytes);
    var poor = try SessionTest.response(TestWire.BuyGoodsScRsp, &kcp, poor_index, 8546, a);
    defer poor.deinit();
    try std.testing.expectEqual(@as(u32, @intFromEnum(protocol.Retcode.RET_GRID_FIGHT_COIN_NOT_ENOUGH)), poor.retcode);
    try std.testing.expectEqual(@as(u32, 1), state.active.?.gold);
    try std.testing.expectEqual(@as(u8, 0), state.active.?.shop_sold);
    try std.testing.expectEqual(@as(u32, 600), state.active.?.next_role_uid);
    try std.testing.expectEqual(@as(usize, 22), state.active.?.role_count);
    const clicks = [_]u32{ 3, 1 };
    for (clicks) |index| {
        state.active.?.gold = 2;
        state.active.?.shop_sold = 0;
        for (state.active.?.roles[0..state.active.?.role_count]) |*owned| if (owned.uid == 500) {
            owned.star = 1;
        };
        const next_uid = state.active.?.next_role_uid;
        buy.goods_indices.clearRetainingCapacity();
        try buy.goods_indices.append(index);
        const bytes = try buy.encode(a);
        defer a.free(bytes);
        const pair_index = SessionTest.messageCount(&kcp);
        try SessionTest.request(&session, 8454, bytes);
        var bought_pair = try SessionTest.response(TestWire.BuyGoodsScRsp, &kcp, pair_index, 8546, a);
        defer bought_pair.deinit();
        try std.testing.expectEqual(@as(u32, 0), bought_pair.retcode);
        const other: u32 = if (index == 3) 1 else 3;
        try std.testing.expectEqualSlices(u32, &.{ index, other }, bought_pair.goods_indices.items);
        try std.testing.expectEqual(@as(u32, 0), state.active.?.gold);
        try std.testing.expectEqual(@as(u8, 0b01010), state.active.?.shop_sold);
        try std.testing.expectEqual(next_uid + 2, state.active.?.next_role_uid);
        try std.testing.expectEqual(@as(usize, 22), state.active.?.role_count);
        var pair_sync = try SessionTest.response(TestWire.SyncUpdateResultScNotify, &kcp, pair_index + 1, 8711, a);
        defer pair_sync.deinit();
        for (0..2) |arrival_index| {
            const arrival = pair_sync.sources.items[arrival_index];
            try std.testing.expectEqual(@as(u32, 8), @intFromEnum(arrival.source_kind));
            const slot = if (arrival_index == 0) index else other;
            try std.testing.expectEqualSlices(u32, &.{slot}, arrival.source_args.items);
            const incoming_role = arrival.updates.items[arrival.updates.items.len - 1].get_payload(.add_role).?;
            try std.testing.expectEqual(next_uid + @as(u32, @intCast(arrival_index)), incoming_role.uid);
            try std.testing.expectEqual(23 + slot, incoming_role.pos_index);
        }
        const merged_pair = pair_sync.sources.items[2];
        try std.testing.expectEqual(@as(u32, 9), merged_pair.source_kind);
        const survivor = merged_pair.updates.items[merged_pair.updates.items.len - 1].get_payload(.add_role).?;
        try std.testing.expectEqual(@as(u32, 500), survivor.uid);
        try std.testing.expectEqual(@as(u32, 2), survivor.star);
        try std.testing.expectEqual(@as(u32, 14), survivor.pos_index);
        try std.testing.expectEqualSlices(u32, &.{kept.uid}, survivor.equipment_uids.items);
        for (state.active.?.roles[0..state.active.?.role_count]) |owned| try std.testing.expect(owned.pos_index >= 1 and owned.pos_index <= 22);
    }
}

test "GridFight batch orb merge cascades to the authored fourth star through Session" {
    const a = std.testing.allocator;
    var cache: ConfigCache = undefined;
    cache.grid_fight_config = try configFor(a);
    defer cache.grid_fight_config.?.deinit();
    var called = false;
    var kcp = try Kcp.init(a, 1, 2, &called, unexpectedOutput);
    defer kcp.deinit();
    var session = Session.init(std.net.Address.initIp4(.{ 127, 0, 0, 1 }, 0), &kcp, a, a, &cache);
    defer session.deinit();
    try SessionTest.request(&session, 8794, &start_body);
    fixtures.seedBoxes(&session.grid_fight_state, cache.grid_fight_config.?);
    try openRewardBoxes(&session, a);
    const state = &session.grid_fight_state;
    const current = &state.active.?;
    current.role_count = 6;
    current.next_role_uid = 106;
    for (0..6) |i| current.roles[i] = .{
        .uid = @intCast(100 + i),
        .role_id = 1001,
        .star = @intCast(1 + i / 2),
        .pos_index = if (i == 5) 1 else @intCast(14 + i),
    };
    current.equipment.items[0] = .{ .info = .{ .uid = 2000, .item_id = 350201 }, .role_uid = 100 };
    current.equipment.items[1] = .{ .info = .{ .uid = 2001, .item_id = 350202 }, .role_uid = 104 };
    current.orbs.shrinkRetainingCapacity(1);
    current.orbs.items[0].reward = .{ .orb_id = 200001, .role_id = 1001, .role_star = 1 };
    const index = SessionTest.messageCount(&kcp);
    try SessionTest.request(&session, 8741, &.{ 0x7a, 0x01, 0x01 });
    var sync = try SessionTest.response(TestWire.SyncUpdateResultScNotify, &kcp, index + 1, 8711, a);
    defer sync.deinit();
    var removed_count: usize = 0;
    for (sync.sources.items[0].updates.items) |update| {
        try std.testing.expect(update.get_payload(.add_role) == null);
        if (update.get_payload(.remove_role_uid) != 0) {
            try std.testing.expect(update.get_payload(.remove_role_uid) >= 100 and update.get_payload(.remove_role_uid) < 105);
            removed_count += 1;
        }
    }
    try std.testing.expectEqual(@as(usize, 5), removed_count);
    try std.testing.expectEqual(@as(usize, 1), state.active.?.role_count);
    try state.resumeGame(1);
    var info = (try state.makeInfo(a, 0)).?;
    defer info.deinit();
    const survivor = (try teamFrom(&info)).roles.items[0];
    try std.testing.expectEqual(@as(u32, 105), survivor.uid);
    try std.testing.expectEqual(@as(u32, 4), survivor.star);
    try std.testing.expectEqual(@as(u32, 1), survivor.pos_index);
    try std.testing.expectEqualSlices(u32, &.{ 2000, 2001 }, survivor.equipment_uids.items);
}

test "GridFight batch saved formations survive request arenas and active-game settlement" {
    const a = std.testing.allocator;
    var cache: ConfigCache = undefined;
    cache.grid_fight_config = try configFor(a);
    defer cache.grid_fight_config.?.deinit();
    var called = false;
    var kcp = try Kcp.init(a, 1, 2, &called, unexpectedOutput);
    defer kcp.deinit();
    var session = Session.init(std.net.Address.initIp4(.{ 127, 0, 0, 1 }, 0), &kcp, a, a, &cache);
    defer session.deinit();
    var save = TestWire.UpdateGameFormationCsReq{
        .slot = 2,
        .title = .{ .Const = "test" },
        .description = .{ .Const = "opaque" },
        .data = .{ .Const = &.{ 0, 0xff, 2, 0x80 } },
        .from_ref_id = .{ .Const = "reference" },
    };
    const body = try save.encode(a);
    defer a.free(body);
    try SessionTest.request(&session, 8455, body);
    var saved = try SessionTest.response(TestWire.UpdateGameFormationScRsp, &kcp, 0, 8536, a);
    defer saved.deinit();
    try std.testing.expectEqualSlices(u8, save.data.getSlice(), saved.formation.?.data.getSlice());
    try SessionTest.request(&session, 8513, &.{ 0x30, 0x01, 0x40, 0x02 });
    var applied = try SessionTest.response(TestWire.SetGameFormationScRsp, &kcp, 1, 8669, a);
    defer applied.deinit();
    try std.testing.expectEqual(@as(u32, 2), applied.applied_formation_slot);
    try SessionTest.request(&session, 8794, &start_body);
    try SessionTest.request(&session, 8462, &.{});
    try SessionTest.request(&session, 8528, &.{});
    try std.testing.expect(session.grid_fight_state.active == null);
    const query_index = SessionTest.messageCount(&kcp);
    try SessionTest.request(&session, 8503, &.{});
    var query = try SessionTest.response(TestWire.GetGameFormationsScRsp, &kcp, query_index, 8629, a);
    defer query.deinit();
    try std.testing.expectEqual(@as(usize, 1), query.presets.items.len);
    try std.testing.expectEqual(@as(u32, 2), query.applied_formation_slot);
    try std.testing.expectEqualSlices(u8, save.data.getSlice(), query.presets.items[0].data.getSlice());
    try std.testing.expectEqualStrings("reference", query.presets.items[0].from_ref_id.getSlice());
    const delete_index = SessionTest.messageCount(&kcp);
    try SessionTest.request(&session, 8559, &.{ 0x78, 0x02 });
    var deleted = try SessionTest.response(TestWire.DeleteGameFormationScRsp, &kcp, delete_index, 8490, a);
    defer deleted.deinit();
    try std.testing.expectEqual(@as(u32, 0), deleted.applied_formation_slot);
    const empty_index = SessionTest.messageCount(&kcp);
    try SessionTest.request(&session, 8503, &.{});
    var empty = try SessionTest.response(TestWire.GetGameFormationsScRsp, &kcp, empty_index, 8629, a);
    defer empty.deinit();
    try std.testing.expectEqual(@as(usize, 0), empty.presets.items.len);
}

fn requestCraft(session: *Session, a: std.mem.Allocator, target: u32, role_uid: u32, mode: u32) !void {
    var input = TestWire.EquipCraftCsReq.init(a);
    defer input.deinit();
    try input.cost_equipment_uids.appendSlice(&.{ 2001, 2000 });
    input.target_item_id = target;
    input.role_uid = role_uid;
    input.mode = mode;
    const body = try input.encode(a);
    defer a.free(body);
    try SessionTest.request(session, 8748, body);
}

test "GridFight Craft consumes exact material UIDs and never reuses a live inventory UID" {
    const a = std.testing.allocator;
    var cache: ConfigCache = undefined;
    cache.grid_fight_config = try configFor(a);
    defer cache.grid_fight_config.?.deinit();
    var called = false;
    var kcp = try Kcp.init(a, 1, 2, &called, unexpectedOutput);
    defer kcp.deinit();
    var session = Session.init(std.net.Address.initIp4(.{ 127, 0, 0, 1 }, 0), &kcp, a, a, &cache);
    defer session.deinit();
    try SessionTest.request(&session, 8794, &start_body);
    const state = &session.grid_fight_state;
    state.active.?.equipment.items[0] = .{ .info = .{ .uid = 2000, .item_id = 350201 } };
    state.active.?.equipment.items[1] = .{ .info = .{ .uid = 2001, .item_id = 350201 } };
    try state.active.?.equipment.append(.{ .info = .{ .uid = 2002, .item_id = 350203 } });
    state.active.?.next_equipment_uid = 2003;
    const rejected_index = SessionTest.messageCount(&kcp);
    try requestCraft(&session, a, 1, 0, 1);
    var rejected = try SessionTest.response(TestWire.EquipCraftScRsp, &kcp, rejected_index, 8550, a);
    defer rejected.deinit();
    try std.testing.expect(rejected.retcode != 0);
    try std.testing.expectEqual(rejected_index + 1, SessionTest.messageCount(&kcp));
    try std.testing.expectEqual(@as(usize, 3), state.active.?.equipment.items.len);
    try std.testing.expectEqual(@as(u32, 2003), state.active.?.next_equipment_uid);
    const success_index = SessionTest.messageCount(&kcp);
    try requestCraft(&session, a, 35030101, 0, 1);
    var notify = try SessionTest.response(TestWire.SyncUpdateResultScNotify, &kcp, success_index, 8711, a);
    defer notify.deinit();
    var success = try SessionTest.response(TestWire.EquipCraftScRsp, &kcp, success_index + 1, 8550, a);
    defer success.deinit();
    try std.testing.expectEqual(@as(u32, 0), success.retcode);
    const changes = notify.sources.items[0].updates.items;
    try std.testing.expectEqual(@as(usize, 2), changes[0].get_payload(.remove_items).?.equipment.items.len);
    try std.testing.expectEqual(@as(u32, 2001), changes[0].get_payload(.remove_items).?.equipment.items[0].uid);
    try std.testing.expectEqual(@as(u32, 2000), changes[0].get_payload(.remove_items).?.equipment.items[1].uid);
    const created = changes[1].items.?.equipment.items[0];
    try std.testing.expectEqual(@as(u32, 2003), created.uid);
    try std.testing.expectEqual(@as(u32, 35030101), created.item_id);
    try std.testing.expectEqual(@as(u32, 5), created.source_type);
    const box_body = try (TestWire.UseForgeCsReq{ .forge_uid = 1000 }).encode(a);
    defer a.free(box_body);
    try SessionTest.request(&session, 8765, box_body);
    try std.testing.expectEqual(@as(u32, 2004), state.active.?.equipment.items[2].info.uid);
    const retry_index = SessionTest.messageCount(&kcp);
    try requestCraft(&session, a, 35030101, 0, 1);
    var retry = try SessionTest.response(TestWire.EquipCraftScRsp, &kcp, retry_index, 8550, a);
    defer retry.deinit();
    try std.testing.expectEqual(@as(u32, @intFromEnum(protocol.Retcode.RET_GRID_FIGHT_EQUIP_NOT_EXIST)), retry.retcode);
    try std.testing.expectEqual(retry_index + 1, SessionTest.messageCount(&kcp));
    try state.resumeGame(1);
    var info = (try state.makeInfo(a, 0)).?;
    defer info.deinit();
    const kept = (try inventoryFrom(&info)).equipment.items;
    try std.testing.expectEqual(@as(usize, 3), kept.len);
    for (kept, [_]u32{ 2002, 2003, 2004 }) |item, uid| try std.testing.expectEqual(uid, item.uid);
}

test "GridFight Craft validates the target role before consuming dressed materials" {
    const a = std.testing.allocator;
    var cache: ConfigCache = undefined;
    cache.grid_fight_config = try configFor(a);
    defer cache.grid_fight_config.?.deinit();
    var called = false;
    var kcp = try Kcp.init(a, 1, 2, &called, unexpectedOutput);
    defer kcp.deinit();
    var session = Session.init(std.net.Address.initIp4(.{ 127, 0, 0, 1 }, 0), &kcp, a, a, &cache);
    defer session.deinit();
    try SessionTest.request(&session, 8794, &start_body);
    const state = &session.grid_fight_state;
    state.active.?.role_count = 2;
    state.active.?.roles[0] = .{ .uid = 100, .role_id = 1001, .star = 1, .pos_index = 18 };
    state.active.?.roles[1] = .{ .uid = 101, .role_id = 1009, .star = 1, .pos_index = 19 };
    state.active.?.equipment.items[0] = .{ .info = .{ .uid = 2000, .item_id = 350201 }, .role_uid = 100 };
    state.active.?.equipment.items[1] = .{ .info = .{ .uid = 2001, .item_id = 350201 }, .role_uid = 100 };
    try state.active.?.equipment.append(.{ .info = .{ .uid = 2002, .item_id = 350203 }, .role_uid = 100 });
    state.active.?.next_equipment_uid = 2003;
    const rejected_index = SessionTest.messageCount(&kcp);
    try requestCraft(&session, a, 35030101, 101, 3);
    var rejected = try SessionTest.response(TestWire.EquipCraftScRsp, &kcp, rejected_index, 8550, a);
    defer rejected.deinit();
    try std.testing.expectEqual(@as(u32, @intFromEnum(protocol.Retcode.RET_GRID_FIGHT_CRAFT_EQUIP_ON_DIFF_ROLE)), rejected.retcode);
    try std.testing.expectEqual(@as(usize, 3), state.active.?.equipment.items.len);
    try std.testing.expectEqual(@as(u32, 100), state.active.?.equipment.items[0].role_uid);
    const success_index = SessionTest.messageCount(&kcp);
    try requestCraft(&session, a, 35030101, 100, 2);
    var notify = try SessionTest.response(TestWire.SyncUpdateResultScNotify, &kcp, success_index, 8711, a);
    defer notify.deinit();
    var success = try SessionTest.response(TestWire.EquipCraftScRsp, &kcp, success_index + 1, 8550, a);
    defer success.deinit();
    try std.testing.expectEqual(@as(u32, 0), success.retcode);
    const role = notify.sources.items[0].updates.items[2].get_payload(.update_role).?;
    try std.testing.expectEqual(@as(u32, 100), role.uid);
    try std.testing.expectEqualSlices(u32, &.{ 2002, 2003 }, role.equipment_uids.items);
    try std.testing.expectEqual(@as(u32, 100), state.active.?.equipment.items[1].role_uid);
}

test "GridFight endpoints confirm only prepared state and reject incomplete battle entry explicitly" {
    const a = std.testing.allocator;
    var cache: ConfigCache = undefined;
    cache.grid_fight_config = try configFor(a);
    defer cache.grid_fight_config.?.deinit();
    var called = false;
    var kcp = try Kcp.init(a, 1, 2, &called, unexpectedOutput);
    defer kcp.deinit();
    var session = Session.init(std.net.Address.initIp4(.{ 127, 0, 0, 1 }, 0), &kcp, a, a, &cache);
    defer session.deinit();
    try SessionTest.request(&session, 8619, &.{});
    var absent = try SessionTest.response(TestWire.BackToPrepareScRsp, &kcp, 0, 8526, a);
    defer absent.deinit();
    try std.testing.expectEqual(@as(u32, @intFromEnum(protocol.Retcode.RET_GRID_FIGHT_NOT_IN_GAMEPLAY)), absent.retcode);
    try SessionTest.request(&session, 8794, &.{ 0x30, 0x01, 0x60, 0xc6, 0x55 });
    const unfinished_index = SessionTest.messageCount(&kcp);
    try SessionTest.request(&session, 8619, &.{});
    var unfinished = try SessionTest.response(TestWire.BackToPrepareScRsp, &kcp, unfinished_index, 8526, a);
    defer unfinished.deinit();
    try std.testing.expect(unfinished.retcode != 0);
    try std.testing.expect(session.grid_fight_state.active.?.selected_portal_id == null);
    session.grid_fight_state.active.?.portal_choices[0] = 102;
    try SessionTest.request(&session, 8477, &.{ 0x60, 0x01, 0xa2, 0x73, 0x02, 0x48, 0x66 });
    try SessionTest.request(&session, 8477, &.{ 0x60, 0x03, 0xb2, 0x30, 0x00 });
    try SessionTest.request(&session, 8477, &.{ 0x60, 0x04, 0x9a, 0x34, 0x00 });
    var before = (try session.grid_fight_state.makeInfo(a, 0)).?;
    defer before.deinit();
    const before_bytes = try before.encode(a);
    defer a.free(before_bytes);
    for (0..2) |_| {
        const index = SessionTest.messageCount(&kcp);
        try SessionTest.request(&session, 8619, &.{});
        var ready = try SessionTest.response(TestWire.BackToPrepareScRsp, &kcp, index, 8526, a);
        defer ready.deinit();
        try std.testing.expectEqual(@as(u32, 0), ready.retcode);
        try std.testing.expectEqual(index + 1, SessionTest.messageCount(&kcp));
    }
    var after = (try session.grid_fight_state.makeInfo(a, 0)).?;
    defer after.deinit();
    const after_bytes = try after.encode(a);
    defer a.free(after_bytes);
    try std.testing.expectEqualSlices(u8, before_bytes, after_bytes);
    const entry_index = SessionTest.messageCount(&kcp);
    try SessionTest.request(&session, 8722, &.{});
    var no_team = try SessionTest.response(TestWire.EnterBattleStageScRsp, &kcp, entry_index, 8719, a);
    defer no_team.deinit();
    try std.testing.expectEqual(@as(u32, @intFromEnum(protocol.Retcode.RET_GRID_FIGHT_ROLE_NOT_EXIST)), no_team.retcode);
    session.grid_fight_state.active.?.role_count = 1;
    session.grid_fight_state.active.?.roles[0] = .{ .uid = 100, .role_id = 1001, .star = 1, .pos_index = 1 };
    const blocked_index = SessionTest.messageCount(&kcp);
    try SessionTest.request(&session, 8722, &.{});
    var unsupported = try SessionTest.response(TestWire.EnterBattleStageScRsp, &kcp, blocked_index, 8719, a);
    defer unsupported.deinit();
    try std.testing.expectEqual(@as(u32, @intFromEnum(protocol.Retcode.RET_FAIL)), unsupported.retcode);
}

test "GridFight deferred Portal selection activates before finish and advances to test strategy" {
    const a = std.testing.allocator;
    for ([_]u8{ 101, 102, 103 }) |portal| {
        var cache: ConfigCache = undefined;
        cache.grid_fight_config = try configForOpening(a, true);
        defer cache.grid_fight_config.?.deinit();
        cache.grid_fight_config.?.bootstrap.?.test_mode.enabled = true;
        var called = false;
        var kcp = try Kcp.init(a, 1, 2, &called, unexpectedOutput);
        defer kcp.deinit();
        var session = Session.init(std.net.Address.initIp4(.{ 127, 0, 0, 1 }, 0), &kcp, a, a, &cache);
        defer session.deinit();
        try SessionTest.request(&session, 8794, &start_body);
        var started = try SessionTest.response(TestWire.StartGameScRsp, &kcp, 0, 8717, a);
        defer started.deinit();
        try std.testing.expectEqualSlices(u32, &.{ 101, 102, 103 }, started.active_session.?.pending_action.?.get_payload(.portal_selection).?.portal_ids.items);
        try std.testing.expectEqual(@as(usize, 0), session.grid_fight_state.active.?.forge_count);
        const reward_catalog = &cache.grid_fight_config.?.rewards.?;
        try std.testing.expectEqualSlices(u32, &.{ 80001, 3000102, 2000103 }, reward_catalog.initial_pools.items);
        // Leave one eligible role per cost plus the explicitly excluded 12041.
        // Expert rows still exist in the catalog but cannot fill the opening pool.
        for (cache.grid_fight_config.?.shop.?.roles.items) |*role| {
            if (role.ordinary_pool) role.ordinary_pool = switch (role.role_id) {
                1001, 1213, 1014, 12041 => true,
                else => false,
            };
        }
        for (@constCast(reward_catalog.pool_rows.?.value)) |*pool| {
            if (pool.RandomBonusID != 80001) continue;
            pool.TotalValue = 7;
            pool.BonusList = &.{ 9002, 9003, 9004 };
            pool.BonusMaxNumberList = &.{ 2, 1, 1 };
            pool.BonusWeightList = &.{ 100, 100, 100 };
        }
        const opening_gold = session.grid_fight_state.active.?.gold;
        const equipment_count = session.grid_fight_state.active.?.equipment.items.len;
        try std.testing.expect(opening_gold > 0);
        try std.testing.expectEqual(@as(u32, 0), (try playerFrom(&started.active_session.?)).gold);
        // Independent request fixture: action1, select_portal#1844/ID#9.
        try SessionTest.request(&session, 8477, &.{ 0x60, 0x01, 0xa2, 0x73, 0x02, 0x48, portal });
        var ack = try SessionTest.response(TestWire.HandlePendingActionScRsp, &kcp, 1, 8757, a);
        defer ack.deinit();
        try std.testing.expectEqual(@as(u32, 0), ack.retcode);
        var notify = try SessionTest.response(TestWire.SyncUpdateResultScNotify, &kcp, 2, 8711, a);
        defer notify.deinit();
        // Native HasInitialSupplyBonus requires an actual reward delta in source2.
        const supply = notify.sources.items[0];
        try std.testing.expectEqual(@as(u32, 2), supply.source_kind);
        try std.testing.expectEqual(opening_gold, supply.updates.items[1].get_payload(.gold_total).?);
        const current = &session.grid_fight_state.active.?;
        try std.testing.expectEqual(@as(usize, 4), current.role_count);
        for (current.roles[0..current.role_count]) |role| {
            try std.testing.expect(std.mem.indexOfScalar(u32, &.{ 1001, 1213, 1014 }, role.role_id) != null);
        }
        try std.testing.expectEqual(@as(usize, if (portal == 101) 2 else 0), current.forge_count);
        try std.testing.expectEqual(@as(u32, 3), current.shop_free_refreshes);
        try std.testing.expectEqual(equipment_count, current.equipment.items.len);
        var saw_role = false;
        var saw_refreshes = false;
        var boxes: usize = 0;
        for (supply.updates.items) |update| {
            if (update.get_payload_ptr(.add_role)) |_| saw_role = true;
            if (update.get_payload_ptr(.shop)) |shop| saw_refreshes = shop.free_refresh_times == 3;
            if (update.get_payload_ptr(.add_forge)) |box| {
                const saved = current.forges[boxes];
                try std.testing.expectEqual(@as(u32, 99999), box.forge_id);
                try std.testing.expectEqual(saved.uid, box.uid);
                try std.testing.expectEqual(@as(u32, saved.pos_index), box.pos_index);
                boxes += 1;
            }
        }
        try std.testing.expectEqual(current.forge_count, boxes);
        try std.testing.expect(saw_role and saw_refreshes);
        var info = (try session.grid_fight_state.makeInfo(a, 0)).?;
        defer info.deinit();
        try std.testing.expectEqual(opening_gold, (try playerFrom(&info)).gold);
        try std.testing.expectEqual(@as(u32, 11), notify.sources.items[1].source_kind);
        try std.testing.expectEqualSlices(u32, &.{portal}, notify.sources.items[1].source_args.items);
        const updates = notify.sources.items[2].updates.items;
        try std.testing.expectEqual(@as(u32, 1), updates[0].get_payload(.finished_action_id));
        const next = updates[1].get_payload_ptr(.pending_action).?;
        try std.testing.expectEqual(@as(u32, 2), next.action_id);
        try std.testing.expect(next.get_payload(.augment_selection) != null);
        const before = SessionTest.messageCount(&kcp);
        try SessionTest.request(&session, 8477, &.{ 0x60, 0x01, 0xa2, 0x73, 0x02, 0x48, portal });
        try std.testing.expectEqual(before + 1, SessionTest.messageCount(&kcp));
        try std.testing.expectEqual(@as(usize, 4), current.role_count);
        try std.testing.expectEqual(@as(u32, 3), current.shop_free_refreshes);
        try std.testing.expectEqual(equipment_count, current.equipment.items.len);
        try std.testing.expectEqual(opening_gold, session.grid_fight_state.active.?.gold);
    }
}

test "GridFight Portal chapter rewards grant a privileged box or one frozen gold pickup once" {
    const a = std.testing.allocator;
    for ([_]u8{ 102, 103 }) |portal| {
        var cache: ConfigCache = undefined;
        cache.grid_fight_config = try configFor(a);
        defer cache.grid_fight_config.?.deinit();
        cache.grid_fight_config.?.bootstrap.?.test_mode.enabled = false;
        cache.grid_fight_config.?.bootstrap.?.normal.section_id = 1;
        var called = false;
        var kcp = try Kcp.init(a, 1, 2, &called, unexpectedOutput);
        defer kcp.deinit();
        var session = Session.init(std.net.Address.initIp4(.{ 127, 0, 0, 1 }, 0), &kcp, a, a, &cache);
        defer session.deinit();
        try SessionTest.request(&session, 8794, &.{ 0x30, 0x01, 0x60, 0xc6, 0x55 });
        session.grid_fight_state.active.?.portal_choices[0] = portal;
        try SessionTest.request(&session, 8477, &.{ 0x60, 0x01, 0xa2, 0x73, 0x02, 0x48, portal });
        const state = &session.grid_fight_state;
        for ([_]u32{ 1, 2, 3 }) |chapter| {
            // Exercise each chapter entry through the actual stage handler.
            const current = &state.active.?;
            current.initial.node.chapter_id = chapter;
            current.initial.node.section_id = 1;
            current.action_base = (chapter - 1) * 8;
            current.round_begin_handled = false;
            current.preparation_ready = false;
            const initial_forges = current.forge_count;
            const initial_orbs = current.orbs.items.len;
            const stage = TestWire.HandlePendingActionCsReq{ .action_id = current.action_base + 3, .payload = .{ .round_begin = .{} } };
            const body = try stage.encode(a);
            defer a.free(body);
            const first = SessionTest.messageCount(&kcp);
            try SessionTest.request(&session, 8477, body);
            var ack = try SessionTest.response(TestWire.HandlePendingActionScRsp, &kcp, first, 8757, a);
            defer ack.deinit();
            try std.testing.expectEqual(@as(u32, 0), ack.retcode);
            if (portal == 102) {
                try std.testing.expectEqual(initial_orbs, current.orbs.items.len);
                try std.testing.expectEqual(initial_forges + @as(usize, if (chapter == 2) 1 else 0), current.forge_count);
                if (chapter == 2) try std.testing.expectEqual(@as(u32, 99997), current.forges[current.forge_count - 1].forge_id);
            } else {
                const amount = ([_]u32{ 6, 8, 12 })[chapter - 1];
                try std.testing.expectEqual(initial_orbs + 1, current.orbs.items.len);
                const orb = current.orbs.items[current.orbs.items.len - 1];
                try std.testing.expectEqual(amount, orb.reward.gold);
                const before_gold = current.gold;
                var pickup = TestWire.GetOrbCsReq.init(a);
                defer pickup.deinit();
                try pickup.orb_uids.append(orb.uid);
                const pickup_body = try pickup.encode(a);
                defer a.free(pickup_body);
                try SessionTest.request(&session, 8741, pickup_body);
                try std.testing.expectEqual(before_gold + amount, current.gold);
            }
            const count_after = current.orbs.items.len;
            const forges_after = current.forge_count;
            try SessionTest.request(&session, 8477, body); // A retry cannot pay the chapter reward again.
            try std.testing.expectEqual(count_after, current.orbs.items.len);
            try std.testing.expectEqual(forges_after, current.forge_count);
            current.initial.node.section_id = 2;
            current.action_base += 4;
            current.round_begin_handled = false;
            const ordinary = TestWire.HandlePendingActionCsReq{ .action_id = current.action_base + 3, .payload = .{ .round_begin = .{} } };
            const ordinary_body = try ordinary.encode(a);
            defer a.free(ordinary_body);
            try SessionTest.request(&session, 8477, ordinary_body);
            try std.testing.expectEqual(count_after, current.orbs.items.len);
            try std.testing.expectEqual(forges_after, current.forge_count);
        }
    }
}
