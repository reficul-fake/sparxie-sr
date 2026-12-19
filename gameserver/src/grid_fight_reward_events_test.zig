const SessionTest = @import("SessionTestSupport.zig");
const std = @import("std");
const protocol = @import("protocol");
const TestWire = protocol.client.grid_fight;
const Config = @import("GridFightConfig.zig");
const State = @import("GridFightState.zig");
const fixtures = @import("GridFightTestFixtures.zig");
const Cache = @import("manager/config_mgr.zig").GameConfigCache;
const Session = @import("Session.zig");
const Kcp = @import("Kcp.zig");
const Packet = @import("Packet.zig");

fn output(_: *anyopaque, _: []const u8) void {
    @panic("unexpected KCP flush");
}

fn load(a: std.mem.Allocator) !Config {
    var cfg = try Config.load(a, "../resources/GridFightSeasonModule.json", "../resources/GridFightDivisionInfo.json");
    cfg.bootstrap.?.normal.section_id = 1;
    cfg.bootstrap.?.test_mode.enabled = false;
    cfg.bootstrap.?.orb.all_colors = false;
    cfg.rewards.?.initial_pools.clearRetainingCapacity();
    return cfg;
}
fn pick(s: *Session, a: std.mem.Allocator, uid: u32) !void {
    var req = TestWire.GetOrbCsReq.init(a);
    defer req.deinit();
    try req.orb_uids.append(uid);
    const body = try req.encode(a);
    defer a.free(body);
    try SessionTest.request(s, 8741, body);
}

test "GridFight reward events add-orb uses independent exact-version delta fixture" {
    const a = std.testing.allocator;
    // Independent formal-descriptor fixture: Portal101/source11, Orb197/UID4242.
    const body = [_]u8{ 0x2a, 0x10, 0x0a, 0x01, 0x65, 0x10, 0x0b, 0x4a, 0x09, 0xa2, 0x05, 0x06, 0x18, 0xc5, 0x01, 0x38, 0x92, 0x21 };
    var msg = try TestWire.SyncUpdateResultScNotify.decode(&body, a);
    defer msg.deinit();
    const source = msg.sources.items[0];
    try std.testing.expectEqual(@as(u32, 11), source.source_kind);
    try std.testing.expectEqual(@as(u32, 101), source.source_args.items[0]);
    try std.testing.expectEqual(@as(u32, 197), source.updates.items[0].get_payload(.add_orb).?.orb_id);
    try std.testing.expectEqual(@as(u32, 4242), source.updates.items[0].get_payload(.add_orb).?.uid);
    const again = try msg.encode(a);
    defer a.free(again);
    try std.testing.expectEqualSlices(u8, &body, again);
}

test "GridFight reward events dynamic orbs preserve frozen rewards across pickup failure resume and retry" {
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
    fixtures.seedBoxes(state, cfg);
    const initial_count = state.active.?.orbs.items.len;
    for (0..9) |_| _ = try state.spawnOrb(cfg, 197);
    const role_orb = try state.spawnOrb(cfg, 200003);
    const chosen = state.active.?.orbs.items[state.active.?.orbs.items.len - 1].reward;
    try std.testing.expect(role_orb.uid > 8);
    try std.testing.expectEqual(initial_count + 10, state.active.?.orbs.items.len);
    state.active.?.role_count = 5;
    for (0..5) |i| state.active.?.roles[i] = .{ .uid = @intCast(1000 + i), .role_id = 1004, .star = 4, .pos_index = @intCast(18 + i) };
    const before_count = state.active.?.orbs.items.len;
    const failed_at = SessionTest.messageCount(&kcp);
    try pick(&session, a, role_orb.uid);
    var failed = try SessionTest.response(TestWire.GetOrbScRsp, &kcp, failed_at, 8492, a);
    defer failed.deinit();
    try std.testing.expect(failed.retcode != 0);
    try std.testing.expectEqual(before_count, state.active.?.orbs.items.len);
    try std.testing.expectEqualDeep(chosen, state.active.?.orbs.items[state.active.?.orbs.items.len - 1].reward);
    try state.resumeGame(state.active.?.session_uid);
    var snapshot = (try state.makeInfo(a, cfg.activity_module_id)).?;
    defer snapshot.deinit();
    var found: bool = false;
    for (snapshot.components.items) |component| if (component.get_payload(.orbs)) |orbs| {
        for (orbs.orbs.items) |orb| if (orb.uid == role_orb.uid) {
            try std.testing.expectEqual(@as(u32, 200003), orb.orb_id);
            found = true;
        };
    };
    try std.testing.expect(found);
    state.active.?.roles[0].pos_index = 1; // Make a bench cell available.
    const ok_at = SessionTest.messageCount(&kcp);
    try pick(&session, a, role_orb.uid);
    var ok = try SessionTest.response(TestWire.GetOrbScRsp, &kcp, ok_at, 8492, a);
    defer ok.deinit();
    try std.testing.expectEqual(@as(u32, 0), ok.retcode);
    try std.testing.expectEqual(chosen.role_id, state.active.?.roles[5].role_id);
    const after_count = state.active.?.orbs.items.len;
    const dup_at = SessionTest.messageCount(&kcp);
    try pick(&session, a, role_orb.uid);
    try std.testing.expectEqual(dup_at + 1, SessionTest.messageCount(&kcp));
    try std.testing.expectEqual(after_count, state.active.?.orbs.items.len);
    const next_id = state.active.?.next_orb_uid;
    state.active.?.roles[1].pos_index = 2;
    const box = try state.spawnOrb(cfg, 205); // Orb205 -> BasicBonus207 -> Basic Forge99999.
    try std.testing.expectEqual(next_id, box.uid);
    try pick(&session, a, box.uid);
    try std.testing.expectEqual(@as(usize, 5), state.active.?.forge_count);
    const equipment_before = state.active.?.equipment.items.len;
    const equipment_orb = try state.spawnOrb(cfg, 200029); // Basic equipment350201.
    try pick(&session, a, equipment_orb.uid);
    try std.testing.expectEqual(equipment_before + 1, state.active.?.equipment.items.len);
    try std.testing.expectEqual(@as(u32, 350201), state.active.?.equipment.items[equipment_before].info.item_id);
}

test "GridFight reward events pending action rolls back issued orbs and retries the same UIDs after freeing capacity" {
    const a = std.testing.allocator;
    var cache: Cache = undefined;
    cache.grid_fight_config = try load(a);
    defer cache.grid_fight_config.?.deinit();
    const cfg = &cache.grid_fight_config.?;
    var rewards = std.ArrayList(Config.Effects.Reward).init(a);
    try rewards.appendSlice(&.{ .{ .kind = .orb, .id = 197, .amount = 9 }, .{ .kind = .forge, .id = 99999, .amount = 6 } });
    try cfg.effects.?.rules.append(.{ .source = .portal, .id = 102, .event = .acquire, .rewards = rewards });
    var context: u8 = 0;
    var kcp = try Kcp.init(a, 1, 2, &context, output);
    defer kcp.deinit();
    var session = Session.init(std.net.Address.initIp4(.{ 127, 0, 0, 1 }, 0), &kcp, a, a, &cache);
    defer session.deinit();
    const state = &session.grid_fight_state;
    try state.start(a, cfg.*, .{ .season_id = cfg.season_id, .division_id = cfg.division_id });
    fixtures.seedBoxes(state, cfg.*);
    const before_count = state.active.?.orbs.items.len;
    const before_uid = state.active.?.next_orb_uid;
    const fail_at = SessionTest.messageCount(&kcp);
    state.active.?.portal_choices[0] = 102;
    try SessionTest.request(&session, 8477, &.{ 0x60, 0x01, 0xa2, 0x73, 0x02, 0x48, 0x66 });
    var failed = try SessionTest.response(TestWire.HandlePendingActionScRsp, &kcp, fail_at, 8757, a);
    defer failed.deinit();
    try std.testing.expect(failed.retcode != 0);
    try std.testing.expect(state.active.?.selected_portal_id == null);
    try std.testing.expectEqual(before_count, state.active.?.orbs.items.len);
    try std.testing.expectEqual(before_uid, state.active.?.next_orb_uid);
    try std.testing.expectEqual(@as(usize, 4), state.active.?.forge_count);
    var move = TestWire.UpdatePosCsReq.init(a);
    defer move.deinit();
    try move.positions.append(.{ .uid = state.active.?.forges[0].uid, .pos_index = 1 });
    const move_body = try move.encode(a);
    defer a.free(move_body);
    try SessionTest.request(&session, 8743, move_body);
    const ok_at = SessionTest.messageCount(&kcp);
    try SessionTest.request(&session, 8477, &.{ 0x60, 0x01, 0xa2, 0x73, 0x02, 0x48, 0x66 });
    var ok = try SessionTest.response(TestWire.HandlePendingActionScRsp, &kcp, ok_at, 8757, a);
    defer ok.deinit();
    try std.testing.expectEqual(@as(u32, 0), ok.retcode);
    try std.testing.expectEqual(before_count + 9, state.active.?.orbs.items.len);
    try std.testing.expectEqual(before_uid + 9, state.active.?.next_orb_uid);
    var updates = try SessionTest.response(TestWire.SyncUpdateResultScNotify, &kcp, ok_at + 1, 8711, a);
    defer updates.deinit();
    const effect = updates.sources.items[1];
    try std.testing.expectEqual(@as(u32, 11), effect.source_kind);
    try std.testing.expectEqual(@as(u32, 102), effect.source_args.items[0]);
    try std.testing.expectEqual(before_uid, effect.updates.items[0].get_payload(.add_orb).?.uid);
    const dup_at = SessionTest.messageCount(&kcp);
    try SessionTest.request(&session, 8477, &.{ 0x60, 0x01, 0xa2, 0x73, 0x02, 0x48, 0x66 });
    try std.testing.expectEqual(dup_at + 1, SessionTest.messageCount(&kcp));
    try std.testing.expectEqual(before_uid + 9, state.active.?.next_orb_uid);
}

fn testEffect(cfg: *Config, id: u32, event: Config.Effects.Event, source: Config.Effects.Source, values: []const Config.Effects.Reward) !void {
    var rewards = std.ArrayList(Config.Effects.Reward).init(cfg.effects.?.rules.allocator);
    errdefer rewards.deinit();
    try rewards.appendSlice(values);
    try cfg.effects.?.rules.append(.{ .source = source, .id = id, .event = event, .rewards = rewards });
}

test "GridFight reward events combination and specific avatar survive owned bundle rollback" {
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
    fixtures.seedBoxes(state, cfg);
    const gold = state.active.?.gold;
    const gold_orb = try state.spawnOrb(cfg, 123001); // Combo23001: Basic1 x30000/10000.
    try pick(&session, a, gold_orb.uid);
    try std.testing.expectEqual(gold + 3, state.active.?.gold);
    const specific = try state.spawnOrb(cfg, 101014); // scalarParam1013 differs from actual[1014,1].
    const specific_at = SessionTest.messageCount(&kcp);
    try pick(&session, a, specific.uid);
    var specific_rsp = try SessionTest.response(TestWire.GetOrbScRsp, &kcp, specific_at, 8492, a);
    defer specific_rsp.deinit();
    try std.testing.expectEqual(@as(u32, 0), specific_rsp.retcode);
    try std.testing.expectEqual(@as(u32, 1014), state.active.?.roles[0].role_id);

    const mixed = try state.spawnOrb(cfg, 123002); // Random rarity1 member plus one gold.
    var frozen = try state.active.?.orbs.items[state.active.?.orbs.items.len - 1].reward.clone();
    defer frozen.deinit();
    try std.testing.expect(frozen.extra != null);
    state.active.?.role_count = 5;
    for (0..5) |i| state.active.?.roles[i] = .{ .uid = @intCast(1000 + i), .role_id = 1004, .star = 4, .pos_index = @intCast(18 + i) };
    const before_gold = state.active.?.gold;
    const fail_at = SessionTest.messageCount(&kcp);
    try pick(&session, a, mixed.uid);
    var failed = try SessionTest.response(TestWire.GetOrbScRsp, &kcp, fail_at, 8492, a);
    defer failed.deinit();
    try std.testing.expect(failed.retcode != 0);
    const restored = state.active.?.orbs.items[state.active.?.orbs.items.len - 1].reward;
    try std.testing.expectEqual(frozen.role_id, restored.role_id);
    try std.testing.expectEqual(frozen.extra.?.items[0].gold, restored.extra.?.items[0].gold);
    try std.testing.expectEqual(before_gold, state.active.?.gold);
    state.active.?.roles[0].pos_index = 1;
    try pick(&session, a, mixed.uid);
    try std.testing.expectEqual(frozen.role_id, state.active.?.roles[5].role_id);
    try std.testing.expectEqual(before_gold + 1, state.active.?.gold);
}

test "GridFight reward events authored random pool respects budget caps and dispatches refresh and EXP" {
    const a = std.testing.allocator;
    var cache: Cache = undefined;
    cache.grid_fight_config = try load(a);
    defer cache.grid_fight_config.?.deinit();
    const cfg = &cache.grid_fight_config.?;
    cfg.bootstrap.?.player.level = 3;
    cfg.bootstrap.?.player.role_max_num = 3;
    var rng = std.Random.DefaultPrng.init(73);
    var rolled = try cfg.rewards.?.resolveBonus(a, rng.random(), 80001);
    defer rolled.deinit();
    var cost: u32 = rolled.gold;
    var counts = [_]u32{0} ** 5;
    if (rolled.role_id != 0) for (cfg.rewards.?.roles.items) |role| {
        if (role.role_id == rolled.role_id) {
            cost += role.rarity;
            counts[role.rarity - 1] += 1;
            break;
        }
    };
    if (rolled.extra) |extra| for (extra.items) |grant| {
        cost += grant.gold;
        if (grant.role_id != 0) for (cfg.rewards.?.roles.items) |role| {
            if (role.role_id == grant.role_id) {
                cost += role.rarity;
                counts[role.rarity - 1] += 1;
                break;
            }
        };
    };
    try std.testing.expectEqual(@as(u32, 20), cost);
    try std.testing.expect(counts[0] <= 2 and counts[1] <= 1 and counts[2] <= 1);
    try testEffect(cfg, 102, .acquire, .portal, &.{.{ .kind = .bonus, .id = 2000102, .amount = 1 }});
    try testEffect(cfg, 102, .round_begin, .portal, &.{.{ .kind = .bonus, .id = 3, .amount = 10 }});
    var context: u8 = 0;
    var kcp = try Kcp.init(a, 1, 2, &context, output);
    defer kcp.deinit();
    var session = Session.init(std.net.Address.initIp4(.{ 127, 0, 0, 1 }, 0), &kcp, a, a, &cache);
    defer session.deinit();
    const state = &session.grid_fight_state;
    try state.start(a, cfg.*, .{ .season_id = cfg.season_id, .division_id = cfg.division_id });
    fixtures.seedBoxes(state, cfg.*);
    state.active.?.portal_choices[0] = 102;
    try SessionTest.request(&session, 8477, &.{ 0x60, 0x01, 0xa2, 0x73, 0x02, 0x48, 0x66 });
    try std.testing.expectEqual(@as(u32, 2), state.active.?.shop_free_refreshes);
    try SessionTest.request(&session, 8477, &.{ 0x60, 0x03, 0xb2, 0x30, 0x00 });
    try std.testing.expectEqual(@as(u32, 5), state.active.?.level);
    try std.testing.expectEqual(@as(u32, 0), state.active.?.exp);
    try std.testing.expectEqual(cfg.progression.?.level(5).?.role_max_num, state.active.?.role_max_num);
}

test "GridFight reward events multiple augment ownership restores and reaches effects snapshot battle and settlement" {
    const a = std.testing.allocator;
    var cache: Cache = undefined;
    cache.grid_fight_config = try load(a);
    defer cache.grid_fight_config.?.deinit();
    const cfg = &cache.grid_fight_config.?;
    cfg.bootstrap.?.normal.section_id = 3; // First authored Normal augment node.
    try testEffect(cfg, 100101, .acquire, .augment, &.{.{ .kind = .bonus, .id = 40017, .amount = 1 }});
    try testEffect(cfg, 100101, .round_begin, .augment, &.{.{ .kind = .gold, .amount = 7 }});
    try testEffect(cfg, 100201, .acquire, .augment, &.{.{ .kind = .gold, .amount = 10 }});
    try testEffect(cfg, 100201, .round_begin, .augment, &.{.{ .kind = .gold, .amount = 10 }});
    var context: u8 = 0;
    var kcp = try Kcp.init(a, 1, 2, &context, output);
    defer kcp.deinit();
    var session = Session.init(std.net.Address.initIp4(.{ 127, 0, 0, 1 }, 0), &kcp, a, a, &cache);
    defer session.deinit();
    const state = &session.grid_fight_state;
    try state.start(a, cfg.*, .{ .season_id = cfg.season_id, .division_id = cfg.division_id });
    fixtures.seedBoxes(state, cfg.*);
    state.active.?.portal_choices[0] = 102;
    try SessionTest.request(&session, 8477, &.{ 0x60, 0x01, 0xa2, 0x73, 0x02, 0x48, 0x66 });
    state.active.?.role_count = 4;
    for (0..4) |i| state.active.?.roles[i] = .{ .uid = @intCast(1000 + i), .role_id = 1004, .star = 1, .pos_index = @intCast(18 + i) };
    var choice = TestWire.HandlePendingActionCsReq{ .action_id = 2, .payload = .{ .select_augment = .{ .augment_id = 100101 } } };
    const first = try choice.encode(a);
    defer a.free(first);
    const fail_at = SessionTest.messageCount(&kcp);
    try SessionTest.request(&session, 8477, first); // Only one free bench cell, combo needs two.
    var failed = try SessionTest.response(TestWire.HandlePendingActionScRsp, &kcp, fail_at, 8757, a);
    defer failed.deinit();
    try std.testing.expect(failed.retcode != 0);
    try std.testing.expectEqual(@as(usize, 0), state.active.?.augments.items.len);
    try std.testing.expect(state.active.?.selected_augment_id == null);
    var move = TestWire.UpdatePosCsReq.init(a);
    defer move.deinit();
    try move.positions.append(.{ .uid = 1000, .pos_index = 1 });
    const moved = try move.encode(a);
    defer a.free(moved);
    try SessionTest.request(&session, 8743, moved);
    try SessionTest.request(&session, 8477, first);
    try std.testing.expectEqualSlices(u32, &.{100101}, state.active.?.augments.items);
    try std.testing.expectEqual(@as(usize, 6), state.active.?.forge_count);
    // Simulate the next offer; actual node advancement remains outside this change.
    state.active.?.selected_augment_id = null;
    state.active.?.augment_choices = .{ 100201, 100401, 100101 };
    choice.payload = .{ .select_augment = .{ .augment_id = 100201 } };
    const second = try choice.encode(a);
    defer a.free(second);
    const gold = state.active.?.gold;
    try SessionTest.request(&session, 8477, second);
    try std.testing.expectEqual(gold + 10, state.active.?.gold); // Old acquire rule must not run.
    try std.testing.expectEqual(@as(usize, 6), state.active.?.forge_count);
    try std.testing.expectEqualSlices(u32, &.{ 100101, 100201 }, state.active.?.augments.items);
    const round_at = SessionTest.messageCount(&kcp);
    try SessionTest.request(&session, 8477, &.{ 0x60, 0x03, 0xb2, 0x30, 0x00 });
    try std.testing.expectEqual(gold + 27, state.active.?.gold); // Both owned round rules.
    var sync = try SessionTest.response(TestWire.SyncUpdateResultScNotify, &kcp, round_at + 1, 8711, a);
    defer sync.deinit();
    try std.testing.expectEqual(@as(u32, 100101), sync.sources.items[0].source_args.items[0]);
    try std.testing.expectEqual(@as(u32, 100201), sync.sources.items[1].source_args.items[0]);
    var info = (try state.makeInfo(a, cfg.activity_module_id)).?;
    defer info.deinit();
    for (info.components.items) |component| if (component.get_payload(.augments)) |owned| {
        try std.testing.expectEqual(@as(usize, 2), owned.owned.items.len);
    };
    var settled = (try state.makeManualSettlement(a, cfg.activity_module_id)).?;
    defer settled.deinit();
    try std.testing.expectEqual(@as(usize, 2), settled.record.?.augments.items.len);
    var trials = try @import("TrialState.zig").load(a, "../resources/TrialAvatarConfig.json");
    defer trials.deinit();
    var battle = try @import("GridFightBattle.zig").build(a, &state.active.?, cfg, .{ .trials = &trials }, 1, 42);
    defer battle.deinit();
    try std.testing.expectEqual(@as(usize, 2), battle.grid_fight_data.?.augments.items.len);
}

test "GridFight reward events equipped roles merge safely and random gear stays frozen on retry" {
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
    fixtures.seedBoxes(state, cfg);
    const equipment_before = state.active.?.equipment.items.len;
    var updates = TestWire.UpdateSource.init(a);
    defer updates.deinit();
    try state.applyBonus(a, cfg, 13011258, &updates);
    const survivor_uid = state.active.?.roles[0].uid;
    try state.applyBonus(a, cfg, 13011258, &updates);
    try state.applyBonus(a, cfg, 13011258, &updates);
    try std.testing.expectEqual(@as(usize, 1), state.active.?.role_count);
    try std.testing.expectEqual(survivor_uid, state.active.?.roles[0].uid);
    try std.testing.expectEqual(@as(u32, 2), state.active.?.roles[0].star);
    try std.testing.expectEqual(equipment_before + 3, state.active.?.equipment.items.len);
    var worn: usize = 0;
    for (state.active.?.equipment.items[equipment_before..]) |item| {
        try std.testing.expectEqual(@as(u32, 35030508), item.info.item_id);
        if (item.role_uid == survivor_uid) worn += 1;
    }
    try std.testing.expectEqual(@as(usize, 1), worn); // Unique copies stay in the bag.
    const last = updates.updates.items[updates.updates.items.len - 1].get_payload(.update_role).?;
    try std.testing.expectEqual(survivor_uid, last.uid);
    try std.testing.expectEqual(@as(usize, 1), last.equipment_uids.items.len);

    // A full bench must not reroll the three authored random Emblems.
    try state.start(a, cfg, .{ .season_id = cfg.season_id, .division_id = cfg.division_id });
    fixtures.seedBoxes(state, cfg);
    state.active.?.role_count = 5;
    for (0..5) |i| state.active.?.roles[i] = .{ .uid = @intCast(1000 + i), .role_id = 1004, .star = 4, .pos_index = @intCast(18 + i) };
    var rng = std.Random.DefaultPrng.init(137);
    var reward = try cfg.rewards.?.resolveBonus(a, rng.random(), 12011123);
    reward.orb_id = 197; // Fixture wrapping the real equipped-role Basic bonus.
    const fixed = reward.role_equipment;
    const orb = try state.addOrbReward(reward);
    const fail_at = SessionTest.messageCount(&kcp);
    try pick(&session, a, orb.uid);
    var failed = try SessionTest.response(TestWire.GetOrbScRsp, &kcp, fail_at, 8492, a);
    defer failed.deinit();
    try std.testing.expect(failed.retcode != 0);
    try std.testing.expectEqualSlices(u32, &fixed, &state.active.?.orbs.items[state.active.?.orbs.items.len - 1].reward.role_equipment);
    state.active.?.roles[0].pos_index = 1;
    const items_before = state.active.?.equipment.items.len;
    try pick(&session, a, orb.uid);
    try std.testing.expectEqual(@as(u32, 1201), state.active.?.roles[5].role_id);
    try std.testing.expectEqual(items_before + 3, state.active.?.equipment.items.len);
    for (state.active.?.equipment.items[items_before..], fixed[0..3]) |item, id| {
        try std.testing.expectEqual(id, item.info.item_id);
        const row = try cfg.equipment_rules.?.equipment(id);
        try std.testing.expectEqualStrings("Emblem", row.EquipCategory);
    }
    for ([_]u32{ 210, 211, 212, 213, 215, 217, 218, 219 }) |id| {
        var selected = try cfg.rewards.?.resolveBonus(a, rng.random(), id);
        defer selected.deinit();
        var found = false;
        for (cfg.rewards.?.equipment_rows.?.value) |row| if (row.ID == selected.item_id) {
            found = true;
            if (id == 218 or id == 219) try std.testing.expectEqualStrings(if (id == 218) "OriginEmblem" else "ClassEmblem", row.EquipFunc);
        };
        try std.testing.expect(found);
    }
}

test "GridFight reward events test profile forces only special startup choices without rerolls" {
    const a = std.testing.allocator;
    var cfg = try load(a);
    defer cfg.deinit();
    cfg.bootstrap.?.test_mode = .{
        .enabled = true,
        .portal_choices = .{ 102, 103, 104 },
        .augment_choices = .{ 100101, 100201, 100401 },
    };
    var state = State{};
    defer state.deinit();
    for ([_]bool{ false, true }) |over_charge| {
        try state.start(a, cfg, .{ .season_id = cfg.season_id, .division_id = cfg.division_id, .is_over_charge_mode = over_charge });
        var portal = (try state.makePendingAction(a)).?;
        defer portal.deinit();
        try std.testing.expectEqual(@as(u32, 1500), state.active.?.gold);
        try std.testing.expectEqual(cfg.rewards.?.color_orbs.len, state.active.?.orbs.items.len);
        try std.testing.expectEqualSlices(u32, &cfg.bootstrap.?.test_mode.portal_choices, portal.get_payload(.portal_selection).?.portal_ids.items);
        try std.testing.expectEqual(@as(u32, 0), portal.get_payload(.portal_selection).?.max_roll_times);
        try std.testing.expect(!(try state.rerollPortal(.{ .action_id = 1, .payload = .{ .reroll_portal = .{} } })));
        try std.testing.expectError(error.InvalidGridFightChoice, state.selectPortal(.{ .action_id = 1, .payload = .{ .select_portal = .{ .portal_id = 101 } } }));
        _ = try state.selectPortal(.{ .action_id = 1, .payload = .{ .select_portal = .{ .portal_id = 102 } } });
        var augment = (try state.makePendingAction(a)).?;
        defer augment.deinit();
        try std.testing.expectEqual(@as(u32, 2), augment.action_id);
        for (augment.get_payload(.augment_selection).?.candidates.items, [_]u32{ 100101, 100201, 100401 }) |candidate, id| {
            try std.testing.expectEqual(id, candidate.augment_id);
            try std.testing.expectEqual(@as(u32, 0), candidate.max_roll_times);
        }
        try std.testing.expect(!(try state.rerollAugment(.{ .action_id = 2, .payload = .{ .reroll_augment = .{ .augment_id = 100101 } } })));
    }
}

const Save = @import("GridFightSave.zig");
const Formation = @import("GridFightFormation.zig");

fn pickup(session: *Session, a: std.mem.Allocator, uids: []const u32) !TestWire.SyncUpdateResultScNotify {
    var req = TestWire.GetOrbCsReq.init(a);
    defer req.deinit();
    try req.orb_uids.appendSlice(uids);
    const body = try req.encode(a);
    defer a.free(body);
    const frame = try Packet.encode(8741, &.{}, body, a);
    defer a.free(frame);
    const first = SessionTest.messageCount(session.kcp);
    try session.onMessage(frame);
    var reply = try SessionTest.response(TestWire.GetOrbScRsp, session.kcp, first, 8492, a);
    defer reply.deinit();
    try std.testing.expectEqual(@as(u32, 0), reply.retcode);
    if (SessionTest.messageCount(session.kcp) == first + 1) return TestWire.SyncUpdateResultScNotify.init(a);
    return SessionTest.response(TestWire.SyncUpdateResultScNotify, session.kcp, first + 1, 8711, a);
}
fn contractSources(notify: TestWire.SyncUpdateResultScNotify) usize {
    var n: usize = 0;
    for (notify.sources.items) |group| {
        if (group.source_kind == 11 and std.mem.eql(u32, group.source_args.items, &.{128})) n += 1;
    }
    return n;
}

test "GridFight skill point contract native pickups repeat at20and30 without counting spawn replay or losing overflow rewards" {
    const a = std.testing.allocator;
    var cache: Cache = undefined;
    cache.grid_fight_config = try Config.load(a, "../resources/GridFightSeasonModule.json", "../resources/GridFightDivisionInfo.json");
    defer cache.grid_fight_config.?.deinit();
    cache.grid_fight_config.?.bootstrap.?.test_mode.enabled = false;
    cache.grid_fight_config.?.bootstrap.?.orb.all_colors = false;
    const cfg = cache.grid_fight_config.?;
    var context: u8 = 0;
    var kcp = try Kcp.init(a, 1, 2, &context, output);
    defer kcp.deinit();
    var session = Session.init(std.net.Address.initIp4(.{ 127, 0, 0, 1 }, 0), &kcp, a, a, &cache);
    defer session.deinit();
    const state = &session.grid_fight_state;
    try state.start(a, cfg, .{ .season_id = cfg.season_id, .division_id = cfg.division_id });
    state.active.?.selected_portal_id = 128;
    var opening = TestWire.SyncUpdateResultScNotify.init(a);
    defer opening.deinit();
    _ = try state.applyEffects(a, cfg, .acquire, .portal, &opening);
    var ids: [30]u32 = undefined;
    for (&ids) |*id| id.* = (try state.addOrbReward(.{ .orb_id = 197, .gold = 1 })).uid;
    try std.testing.expectEqual(@as(u32, 0), state.active.?.orb_contracts.opened);
    var first = try pickup(&session, a, ids[0..19]);
    defer first.deinit();
    try std.testing.expectEqual(@as(usize, 0), contractSources(first));
    try std.testing.expectEqual(@as(u32, 19), state.active.?.orb_contracts.opened);
    var duplicate = try pickup(&session, a, &.{ids[0]});
    defer duplicate.deinit();
    try std.testing.expectEqual(@as(usize, 0), duplicate.sources.items.len);
    try std.testing.expectEqual(@as(u32, 19), state.active.?.orb_contracts.opened);
    var formations = Formation{};
    defer formations.deinit();
    const before = try Save.encode(a, state, &formations, cfg);
    defer a.free(before);
    try Save.decode(a, before, state, &formations, cfg);
    for (cfg.shop.?.roles.items) |candidate| {
        if (!@import("GridFightBenchEffects.zig").canAdd(state.active.?)) break;
        if (candidate.role_id == 1501) continue;
        const owned = for (state.active.?.roles[0..state.active.?.role_count]) |role| {
            if (role.role_id == candidate.role_id) break true;
        } else false;
        if (!owned) _ = try state.addRole(candidate.role_id, 1);
    }
    try std.testing.expect(!@import("GridFightBenchEffects.zig").canAdd(state.active.?));
    const owned_count = state.active.?.role_count;
    var twentieth = try pickup(&session, a, &.{ids[19]});
    defer twentieth.deinit();
    try std.testing.expectEqual(@as(usize, 1), contractSources(twentieth));
    try std.testing.expectEqual(@as(u32, 20), state.active.?.orb_contracts.opened);
    try std.testing.expectEqual(@as(u32, 1), state.active.?.orb_contracts.payouts);
    try std.testing.expectEqual(owned_count, state.active.?.role_count);
    var thirtieth = try pickup(&session, a, ids[20..]);
    defer thirtieth.deinit();
    try std.testing.expectEqual(@as(usize, 1), contractSources(thirtieth));
    try std.testing.expectEqual(@as(u32, 30), state.active.?.orb_contracts.opened);
    try std.testing.expectEqual(@as(u32, 2), state.active.?.orb_contracts.payouts);
    // Start also rolls ordinary unopened rewards. Identify this contract's
    // gifts from its real source11 updates instead of classifying every Orb.
    var gift_uids: [4]u32 = undefined;
    var uid_count: usize = 0;
    for ([_]TestWire.SyncUpdateResultScNotify{ twentieth, thirtieth }) |notify| {
        for (notify.sources.items) |group| {
            if (group.source_kind != 11 or !std.mem.eql(u32, group.source_args.items, &.{128})) continue;
            for (group.updates.items) |update| {
                if (update.get_payload(.add_orb)) |orb| {
                    try std.testing.expect(uid_count < gift_uids.len);
                    gift_uids[uid_count] = orb.uid;
                    uid_count += 1;
                }
            }
        }
    }
    try std.testing.expectEqual(@as(usize, 4), uid_count);
    var gifts: [4]u32 = undefined;
    var gift_count: usize = 0;
    var sparxie_count: usize = 0;
    for (state.active.?.orbs.items) |orb| {
        if (std.mem.indexOfScalar(u32, &gift_uids, orb.uid) == null) continue;
        try std.testing.expect(gift_count < gifts.len);
        gifts[gift_count] = orb.reward.role_id;
        gift_count += 1;
        if (orb.reward.role_id == 1501) sparxie_count += 1;
        const role = for (cfg.shop.?.roles.items) |candidate| {
            if (candidate.role_id == orb.reward.role_id) break candidate;
        } else return error.MissingContractRole;
        try std.testing.expect(std.mem.indexOfScalar(u32, role.traits, 2011) != null);
        try std.testing.expect(cfg.shop.?.eligible(role, cfg.activity_module_id, state.active.?.unlocked_experts.items));
        try std.testing.expectEqual(@as(u32, 1), orb.reward.role_star);
    }
    try std.testing.expectEqual(@as(usize, 4), gift_count);
    try std.testing.expect(sparxie_count >= 2);
    const saved = try Save.encode(a, state, &formations, cfg);
    defer a.free(saved);
    try Save.decode(a, saved, state, &formations, cfg);
    gift_count = 0;
    for (state.active.?.orbs.items) |orb| {
        if (std.mem.indexOfScalar(u32, &gift_uids, orb.uid) == null) continue;
        try std.testing.expectEqual(gifts[gift_count], orb.reward.role_id);
        gift_count += 1;
    }
    try std.testing.expectEqual(@as(usize, 4), gift_count);
    var replay = try pickup(&session, a, ids[0..]);
    defer replay.deinit();
    try std.testing.expectEqual(@as(usize, 0), replay.sources.items.len);
    try std.testing.expectEqual(@as(u32, 30), state.active.?.orb_contracts.opened);
    try std.testing.expectEqual(@as(u32, 2), state.active.?.orb_contracts.payouts);
}

const Skip = @import("GridFightBattleSkipEffects.zig");

fn action(a: std.mem.Allocator, session: *Session, req: TestWire.HandlePendingActionCsReq) !void {
    const body = try req.encode(a);
    defer a.free(body);
    const frame = try Packet.encode(8477, &.{}, body, a);
    defer a.free(frame);
    try session.onMessage(frame);
}
fn repeated(a: std.mem.Allocator, session: *Session, req: TestWire.HandlePendingActionCsReq) !void {
    const before = SessionTest.messageCount(session.kcp);
    try action(a, session, req);
    try std.testing.expectEqual(before + 1, SessionTest.messageCount(session.kcp));
    var ack = try SessionTest.response(TestWire.HandlePendingActionScRsp, session.kcp, before, 8757, a);
    defer ack.deinit();
    try std.testing.expectEqual(@as(u32, 0), ack.retcode);
    try std.testing.expectEqual(req.action_id, ack.action_id);
}
fn cumulativeExp(state: *const State, cfg: Config) u32 {
    var total = state.active.?.exp;
    var level: u32 = 1;
    while (level < state.active.?.level) : (level += 1) total += cfg.progression.?.level(level).?.exp_to_next;
    return total;
}
fn expectTransition(sync: TestWire.SyncUpdateResultScNotify, completed_action: u32, section: u32, next_action: u32, choice: bool) !void {
    var activations: usize = 0;
    var nodes: usize = 0;
    var shops: usize = 0;
    var pending: usize = 0;
    var finished: usize = 0;
    for (sync.sources.items) |source| {
        if (source.source_kind == 10 and source.source_args.items.len == 1 and source.source_args.items[0] == 151301) activations += 1;
        for (source.updates.items) |update| {
            // Skips do not manufacture victory income or player EXP/HP/streak.
            try std.testing.expect(update.get_payload(.gold_total) == null and update.get_payload(.experience) == null and update.get_payload(.health) == null and update.get_payload(.keep_win_count) == null);
            if (update.get_payload_ptr(.node)) |node| {
                nodes += 1;
                try std.testing.expectEqual(@as(u32, 3), node.chapter_id);
                try std.testing.expectEqual(section, node.section_id);
                try std.testing.expect(node.node != null);
            }
            if (update.get_payload_ptr(.shop)) |shop| {
                shops += 1;
                try std.testing.expectEqual(@as(usize, 5), shop.goods.items.len);
                try std.testing.expect(shop.weights != null);
            }
            if (update.get_payload_ptr(.pending_action)) |next| {
                pending += 1;
                try std.testing.expectEqual(next_action, next.action_id);
                if (choice) try std.testing.expect(next.get_payload(.augment_selection) != null) else try std.testing.expect(next.get_payload(.round_begin) != null);
            }
            if (update.get_payload_ptr(.finished_action_id) != 0) {
                finished += 1;
                try std.testing.expectEqual(completed_action, update.get_payload(.finished_action_id));
            }
        }
    }
    try std.testing.expectEqual(@as(usize, 1), activations);
    try std.testing.expectEqual(@as(usize, 1), nodes);
    try std.testing.expectEqual(@as(usize, 1), shops);
    try std.testing.expectEqual(@as(usize, 1), pending);
    try std.testing.expectEqual(@as(usize, 1), finished);
}

test "GridFight battle skip uses real RoundBegin transitions twice preserves strategy UI save rollback and normal final settlement" {
    const a = std.testing.allocator;
    var cache: Cache = undefined;
    cache.grid_fight_config = try Config.load(a, "../resources/GridFightSeasonModule.json", "../resources/GridFightDivisionInfo.json");
    defer cache.grid_fight_config.?.deinit();
    const cfg = &cache.grid_fight_config.?;
    cfg.bootstrap.?.test_mode.enabled = false;
    cfg.bootstrap.?.orb.all_colors = false;
    const start = try cfg.lifecycle.?.firstAugment(cfg.bootstrap.?.normal.route_id, 3);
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
    // Portal147's authored extra3-5 strategy node is the second destination.
    // It must remain a real choice, rather than being skipped in the same call.
    state.active.?.selected_portal_id = 147;
    state.active.?.gold = 100;
    state.active.?.hp = 67;
    state.active.?.keep_win_count = 4;
    state.active.?.augment_choices[0] = 151301;
    const initial_exp = cumulativeExp(state, cfg.*);
    try action(a, &session, .{ .action_id = 2, .payload = .{ .select_augment = .{ .augment_id = 151301 } } });
    try std.testing.expectEqual(initial_exp + 30, cumulativeExp(state, cfg.*));
    try std.testing.expectEqual(@as(u32, 2), state.active.?.battle_skip_effects.remaining);
    try std.testing.expectEqual(start.SectionID, state.active.?.initial.node.section_id);
    const gold = state.active.?.gold;
    const exp = cumulativeExp(state, cfg.*);
    const first = TestWire.HandlePendingActionCsReq{ .action_id = 3, .payload = .{ .round_begin = .{} } };
    var before = try state.snapshotActive();
    defer State.discardActive(&before);
    var old_rounds = try state.snapshotAugmentRounds();
    defer if (old_rounds) |*rounds| rounds.deinit();
    const plan = if (state.augment_rounds) |rounds| try a.dupe([3]u32, rounds.items) else try a.alloc([3]u32, 0);
    defer a.free(plan);
    const first_at = SessionTest.messageCount(&kcp);
    try action(a, &session, first);
    try std.testing.expectEqual(first_at + 2, SessionTest.messageCount(&kcp));
    var first_sync = try SessionTest.response(TestWire.SyncUpdateResultScNotify, &kcp, first_at + 1, 8711, a);
    defer first_sync.deinit();
    try expectTransition(first_sync, first.action_id, 4, 7, false);
    try std.testing.expectEqual(@as(u32, 1), state.active.?.battle_skip_effects.remaining);
    try std.testing.expectEqual(@as(u32, 3), state.active.?.completed_section_id); // Empty Supply3-3 is handled by ordinary advanceNode.
    try std.testing.expectEqual(gold, state.active.?.gold);
    try std.testing.expectEqual(exp, cumulativeExp(state, cfg.*));
    try std.testing.expectEqual(@as(u32, 67), state.active.?.hp);
    try std.testing.expectEqual(@as(u32, 4), state.active.?.keep_win_count);
    try std.testing.expect(state.battle == null);

    // The same Active/augment-plan snapshots as the handler restore the use,
    // node, shop and historical ID together; the original request can retry.
    state.restoreActive(&before);
    state.restoreAugmentRounds(&old_rounds);
    try std.testing.expectEqual(@as(u32, 2), state.active.?.battle_skip_effects.remaining);
    try std.testing.expectEqual(start.SectionID, state.active.?.initial.node.section_id);
    try std.testing.expect(!Skip.repeated(state.active.?, first));
    if (state.augment_rounds) |rounds| try std.testing.expectEqualDeep(plan, rounds.items) else try std.testing.expectEqual(@as(usize, 0), plan.len);
    try action(a, &session, first);
    const saved = try Save.encode(a, state, &session.grid_fight_formations, cfg.*);
    defer a.free(saved);
    try Save.decode(a, saved, state, &session.grid_fight_formations, cfg.*);
    try repeated(a, &session, first);
    try std.testing.expectEqual(@as(u32, 1), state.active.?.battle_skip_effects.remaining);

    // A stale enter-battle request cannot receive success with empty SceneBattle.
    const stale_at = SessionTest.messageCount(&kcp);
    const stale = try Packet.encode(8722, &.{}, &.{}, a);
    defer a.free(stale);
    try session.onMessage(stale);
    var denied = try SessionTest.response(TestWire.EnterBattleStageScRsp, &kcp, stale_at, 8719, a);
    defer denied.deinit();
    try std.testing.expect(denied.retcode != 0 and denied.battle_info == null);
    const second = TestWire.HandlePendingActionCsReq{ .action_id = 7, .payload = .{ .round_begin = .{} } };
    const second_at = SessionTest.messageCount(&kcp);
    try action(a, &session, second);
    try std.testing.expectEqual(second_at + 2, SessionTest.messageCount(&kcp));
    var second_sync = try SessionTest.response(TestWire.SyncUpdateResultScNotify, &kcp, second_at + 1, 8711, a);
    defer second_sync.deinit();
    try expectTransition(second_sync, second.action_id, 5, 10, true);
    try std.testing.expectEqual(@as(u32, 0), state.active.?.battle_skip_effects.remaining);
    try std.testing.expectEqual(gold, state.active.?.gold);
    try std.testing.expectEqual(exp, cumulativeExp(state, cfg.*));
    try std.testing.expectEqual(@as(u32, 67), state.active.?.hp);
    try std.testing.expectEqual(@as(u32, 4), state.active.?.keep_win_count);
    try repeated(a, &session, first);
    try repeated(a, &session, second);
    const not_selected = SessionTest.messageCount(&kcp);
    try action(a, &session, .{ .action_id = 11, .payload = .{ .round_begin = .{} } });
    try std.testing.expectEqual(not_selected + 1, SessionTest.messageCount(&kcp));
    var wait = try SessionTest.response(TestWire.HandlePendingActionScRsp, &kcp, not_selected, 8757, a);
    defer wait.deinit();
    try std.testing.expect(wait.retcode != 0);
    try std.testing.expectEqual(@as(u32, 5), state.active.?.initial.node.section_id);
    state.active.?.augment_choices[0] = 100401;
    try action(a, &session, .{ .action_id = 10, .payload = .{ .select_augment = .{ .augment_id = 100401 } } });
    try action(a, &session, .{ .action_id = 11, .payload = .{ .round_begin = .{} } });
    try std.testing.expectEqual(@as(u32, 5), state.active.?.initial.node.section_id);
    try std.testing.expectEqual(@as(u32, 0), state.active.?.battle_skip_effects.remaining);
    try std.testing.expect(state.active.?.round_begin_handled);
    var pending = (try state.makePendingAction(a)).?;
    defer pending.deinit();
    try std.testing.expect(pending.get_payload(.return_preparation) != null);

    // A final-node skip follows the existing win settlement reason3, with the
    // skipped final position included in progress but no battle-result reward.
    try state.start(a, cfg.*, .{ .season_id = cfg.season_id, .division_id = cfg.division_id });
    const last = for (cfg.lifecycle.?.routes.value) |route| {
        if (route.ID == state.active.?.initial.node.route_id and cfg.lifecycle.?.next(route.ID, route.ChapterID, route.SectionID) == null) break route;
    } else return error.MissingFinalSkipNode;
    state.active.?.initial.node.chapter_id = last.ChapterID;
    state.active.?.initial.node.section_id = last.SectionID;
    state.active.?.initial.node.stage_id = (try cfg.lifecycle.?.node(last)).StageID;
    state.active.?.selected_portal_id = 109;
    state.active.?.augment_required = false;
    state.active.?.completed_chapter_id = last.ChapterID;
    state.active.?.completed_section_id = last.SectionID - 1;
    try state.active.?.augments.append(151301);
    Skip.onAcquire(&state.active.?, 151301);
    const final_gold = state.active.?.gold;
    const final_exp = cumulativeExp(state, cfg.*);
    const final_hp = state.active.?.hp;
    const final_at = SessionTest.messageCount(&kcp);
    try action(a, &session, first);
    try std.testing.expectEqual(final_at + 3, SessionTest.messageCount(&kcp));
    var final_sync = try SessionTest.response(TestWire.SyncUpdateResultScNotify, &kcp, final_at + 1, 8711, a);
    defer final_sync.deinit();
    for (final_sync.sources.items) |source| for (source.updates.items) |update| try std.testing.expect(update.get_payload(.pending_action) == null);
    var settled = try SessionTest.response(TestWire.SettleNotify, &kcp, final_at + 2, 8739, a);
    defer settled.deinit();
    try std.testing.expectEqual(@as(u32, 3), settled.record.?.reason);
    const finish = try cfg.lifecycle.?.reward(cfg.division_id, false, last.ChapterID, last.SectionID);
    try std.testing.expectEqual(finish.exp, settled.earned_exp_base);
    try std.testing.expectEqual(finish.weekly_score, settled.weekly_score);
    try std.testing.expectEqual(last.SectionID, state.active.?.completed_section_id);
    try std.testing.expectEqual(final_gold, state.active.?.gold);
    try std.testing.expectEqual(final_exp, cumulativeExp(state, cfg.*));
    try std.testing.expectEqual(final_hp, state.active.?.hp);
    try std.testing.expect(state.active.?.settlement_pending and state.battle == null);
    const final_saved = try Save.encode(a, state, &session.grid_fight_formations, cfg.*);
    defer a.free(final_saved);
    try Save.decode(a, final_saved, state, &session.grid_fight_formations, cfg.*);
    const paid_exp = state.season_exp;
    try repeated(a, &session, first);
    try std.testing.expectEqual(paid_exp, state.season_exp);
}

test "GridFight BlackSwan battle participation choices max star and shared properties persist without duplicate settlement" {
    const a = std.testing.allocator;
    const Enhance = @import("GridFightEnhance.zig");
    const Scene = protocol.client.cur_battle;
    const Pve = protocol.client.pve_battle_result;
    const Flow = struct {
        fn fight(session: *Session, cfg: *const Config, id: u32) ![]u8 {
            const state = &session.grid_fight_state;
            state.clearBattle();
            state.active.?.preparation_ready = true;
            state.active.?.round_begin_handled = true;
            var battle = try @import("GridFightBattle.zig").build(session.allocator, &state.active.?, cfg, .{ .trials = &session.game_config_cache.trial_config.? }, id, 19);
            defer battle.deinit();
            state.commitBattle(session.allocator, try battle.encode(session.allocator), id, battle.stage_id);
            var result = Pve.PVEBattleResultCsReq.init(session.allocator);
            defer result.deinit();
            result.battle_id = id;
            result.stage_id = battle.stage_id;
            result.end_status = @enumFromInt(1);
            result.stt = Pve.BattleStatistics.init(session.allocator);
            result.stt.?.BBJPDFKAJEB = Pve.MGMJOPHJCNL.init(session.allocator);
            result.stt.?.BBJPDFKAJEB.?.JIDPMKCLNJJ = 100;
            const body = try result.encode(session.allocator);
            errdefer session.allocator.free(body);
            try SessionTest.request(session, 134, body);
            return body;
        }
        fn prepare(session: *Session) !void {
            session.grid_fight_state.clearBattle();
            session.grid_fight_state.active.?.preparation_ready = true;
            session.grid_fight_state.active.?.round_begin_handled = true;
            var move = TestWire.UpdatePosCsReq.init(session.allocator);
            defer move.deinit();
            try move.positions.append(.{ .uid = 102, .pos_index = 5 });
            const body = try move.encode(session.allocator);
            defer session.allocator.free(body);
            try SessionTest.request(session, 8743, body);
        }
        fn pick(session: *Session, kcp: *Kcp, id: u32) !void {
            const act = session.grid_fight_state.active.?.enhance_state.action_id;
            const body = try (TestWire.HandlePendingActionCsReq{ .action_id = act, .payload = .{ .select_enhance = .{ .enhance_id = id } } }).encode(session.allocator);
            defer session.allocator.free(body);
            const at = SessionTest.messageCount(kcp);
            try SessionTest.request(session, 8477, body);
            const ack = try SessionTest.response(TestWire.HandlePendingActionScRsp, kcp, at, 8757, session.allocator);
            try std.testing.expectEqual(@as(u32, 0), ack.retcode);
        }
        fn property(rows: anytype, key: u32) u32 {
            for (rows) |row| if (row.key == key) return row.value;
            return 0;
        }
    };
    var cache: Cache = undefined;
    cache.grid_fight_config = try Config.load(a, "../resources/GridFightSeasonModule.json", "../resources/GridFightDivisionInfo.json");
    defer cache.grid_fight_config.?.deinit();
    cache.trial_config = try @import("TrialState.zig").load(a, "../resources/TrialAvatarConfig.json");
    defer cache.trial_config.?.deinit();
    const cfg = &cache.grid_fight_config.?;
    cfg.bootstrap.?.test_mode.enabled = false;
    cfg.bootstrap.?.orb.all_colors = false;
    var context: u8 = 0;
    var kcp = try Kcp.init(a, 1, 2, &context, output);
    defer kcp.deinit();
    var session = Session.init(std.net.Address.initIp4(.{ 127, 0, 0, 1 }, 0), &kcp, a, a, &cache);
    defer session.deinit();
    const state = &session.grid_fight_state;
    try state.start(a, cfg.*, .{ .season_id = cfg.season_id, .division_id = cfg.division_id });
    state.active.?.selected_portal_id = 109;
    state.active.?.gold = 100;
    state.active.?.role_count = 2;
    state.active.?.roles[0] = .{ .uid = 101, .role_id = 1004, .star = 1, .pos_index = 1 };
    state.active.?.roles[1] = .{ .uid = 102, .role_id = 1307, .star = 1, .pos_index = 5 };
    state.active.?.equipment.clearRetainingCapacity();
    state.active.?.forge_count = 0;
    var backend_baseline = try state.makeRole(a, state.active.?.roles[1]);
    defer backend_baseline.deinit();
    try std.testing.expectEqual(@as(u32, 0), Flow.property(backend_baseline.properties.items, 1020));
    // RoleID/star select native table properties; none are duplicated into
    // the server-owned extra-property map, even after moving front/back.
    try std.testing.expectEqual(@as(u32, 0), Flow.property(backend_baseline.properties.items, 1021));
    var speed_move = TestWire.UpdatePosCsReq.init(a);
    defer speed_move.deinit();
    try speed_move.positions.append(.{ .uid = 102, .pos_index = 2 });
    try state.updatePositions(speed_move);
    var foreground_baseline = try state.makeRole(a, state.active.?.roles[1]);
    defer foreground_baseline.deinit();
    try std.testing.expectEqual(@as(u32, 0), Flow.property(foreground_baseline.properties.items, 1020));
    speed_move.positions.items[0].pos_index = 5;
    try state.updatePositions(speed_move);
    const first = try Flow.fight(&session, cfg, 801);
    defer a.free(first);
    try std.testing.expectEqual(@as(u32, 1), state.active.?.enhance_state.black_swan_battles);
    const first_save = try Save.encode(a, state, &session.grid_fight_formations, cfg.*);
    defer a.free(first_save);
    try Save.decode(a, first_save, state, &session.grid_fight_formations, cfg.*);
    try SessionTest.request(&session, 134, first);
    try std.testing.expectEqual(@as(u32, 1), state.active.?.enhance_state.black_swan_battles);
    const second = try Flow.fight(&session, cfg, 802);
    defer a.free(second);
    try Flow.prepare(&session);
    const normal = state.active.?.enhance_state;
    try std.testing.expectEqual(@as(u32, 0), normal.black_swan_battles);
    try std.testing.expectEqual(@as(u32, 1), normal.black_swan_ready);
    try std.testing.expectEqual(@as(usize, 3), normal.option_count);
    try std.testing.expectEqual(@as(u32, 6), normal.options[0]);
    try std.testing.expect(!normal.final_upgrade);
    const paid = normal.options[1];
    const before_gold = state.active.?.gold;
    try Flow.pick(&session, &kcp, paid);
    try std.testing.expectEqual(before_gold - 5, state.active.?.gold);
    try std.testing.expectEqual(@as(u32, 1), Enhance.blackSwanCount(state.active.?.enhance_state, paid));
    const old_items = state.active.?.equipment.items.len;
    // Earlier ordinary selections must not suppress the MaxStar-only option7.
    state.active.?.roles[1].star = 3;
    try Flow.prepare(&session);
    const max_action = state.active.?.enhance_state.action_id;
    try std.testing.expectEqual(@as(u32, 7), state.active.?.enhance_state.options[0]);
    try std.testing.expect(state.active.?.enhance_state.final_upgrade);
    const gold_before_confirmation = state.active.?.gold;
    const activation_index = SessionTest.messageCount(&kcp);
    try Flow.pick(&session, &kcp, 7);
    try std.testing.expectEqual(old_items, state.active.?.equipment.items.len);
    try std.testing.expectEqual(@as(u32, 0x3f), state.active.?.enhance_state.black_swan_cards);
    try std.testing.expectEqualSlices(u32, &.{ 1, 2, 3 }, state.active.?.enhance_state.options[0..state.active.?.enhance_state.option_count]);
    var activation_sync = try SessionTest.response(TestWire.SyncUpdateResultScNotify, &kcp, activation_index + 1, 8711, a);
    defer activation_sync.deinit();
    var saw_first_page = false;
    var saw_activation_finish = false;
    for (activation_sync.sources.items) |source| for (source.updates.items) |update| {
        if (update.get_payload_ptr(.finished_action_id) == max_action) saw_activation_finish = true;
        if (update.get_payload(.pending_action)) |page_action| if (page_action.get_payload(.enhance_selection)) |page| {
            try std.testing.expect(saw_activation_finish);
            try std.testing.expect(page_action.action_id != max_action);
            try std.testing.expect(!page.is_get_all);
            try std.testing.expectEqualSlices(u32, &.{ 1, 2, 3 }, page.option_ids.items);
            saw_first_page = true;
        };
    };
    try std.testing.expect(saw_first_page);
    const repeat_activation = try (TestWire.HandlePendingActionCsReq{ .action_id = max_action, .payload = .{ .select_enhance = .{ .enhance_id = 7 } } }).encode(a);
    defer a.free(repeat_activation);
    try SessionTest.request(&session, 8477, repeat_activation);
    try std.testing.expectEqual(old_items, state.active.?.equipment.items.len);
    const saved_page_id = state.active.?.enhance_state.action_id;
    const page_save = try Save.encode(a, state, &session.grid_fight_formations, cfg.*);
    defer a.free(page_save);
    try Save.decode(a, page_save, state, &session.grid_fight_formations, cfg.*);
    try std.testing.expectEqual(saved_page_id, state.active.?.enhance_state.action_id);
    try std.testing.expectEqual(@as(u8, 1), state.active.?.enhance_state.black_swan_max_page);
    try Flow.pick(&session, &kcp, 2);
    try std.testing.expectEqualSlices(u32, &.{ 4, 5, 7 }, state.active.?.enhance_state.options[0..state.active.?.enhance_state.option_count]);
    try std.testing.expectEqual(@as(u8, 2), state.active.?.enhance_state.black_swan_max_page);
    try std.testing.expectEqual(old_items, state.active.?.equipment.items.len);
    // A second-page ability confirmation still gives no equipment and does not
    // increase a card count. Equipment stays as an explicit pending choice.
    try Flow.pick(&session, &kcp, 4);
    try std.testing.expectEqual(@as(u32, 1), Enhance.blackSwanCount(state.active.?.enhance_state, 4));
    try std.testing.expectEqualSlices(u32, &.{ 5, 7 }, state.active.?.enhance_state.options[0..state.active.?.enhance_state.option_count]);
    try std.testing.expectEqual(old_items, state.active.?.equipment.items.len);
    const equipment_action = state.active.?.enhance_state.action_id;
    try Flow.pick(&session, &kcp, 7);
    try std.testing.expectEqual(gold_before_confirmation, state.active.?.gold);
    try std.testing.expectEqual(old_items + 3, state.active.?.equipment.items.len);
    try std.testing.expectEqual(@as(u8, 0), state.active.?.enhance_state.black_swan_max_page);
    try std.testing.expect(!Enhance.hasPending(state.active.?.enhance_state));
    for (state.active.?.equipment.items[old_items..], [_]u32{ 35040107, 35040307, 35040205 }) |item, expected_id| {
        try std.testing.expectEqual(expected_id, item.info.item_id);
    }
    const repeat_bytes = try (TestWire.HandlePendingActionCsReq{ .action_id = equipment_action, .payload = .{ .select_enhance = .{ .enhance_id = 7 } } }).encode(a);
    defer a.free(repeat_bytes);
    try SessionTest.request(&session, 8477, repeat_bytes);
    try std.testing.expectEqual(old_items + 3, state.active.?.equipment.items.len);
    var front = try state.makeRole(a, state.active.?.roles[0]);
    defer front.deinit();
    var back = try state.makeRole(a, state.active.?.roles[1]);
    defer back.deinit();
    try std.testing.expectEqual(@as(u32, 160), Flow.property(front.properties.items, 1020));
    try std.testing.expectEqual(@as(u32, 160), Flow.property(back.properties.items, 1020));
    try std.testing.expectEqual(@as(u32, 250), Flow.property(back.properties.items, 1030));
    const shop_options = @import("GridFightEconomyEffects.zig").shopOptions(&state.active.?, cfg.activity_module_id, false);
    const weights = try cfg.shop.?.configuredWeights(state.active.?.level, shop_options);
    const base_weights = try cfg.shop.?.weights(state.active.?.level);
    try std.testing.expectEqual(base_weights[4] + 3, weights[4]);
    var forced = shop_options;
    forced.forced_rarity = 3;
    try std.testing.expectEqualSlices(u32, &.{ 0, 0, 100, 0, 0 }, &(try cfg.shop.?.configuredWeights(state.active.?.level, forced)));
    var battle = try @import("GridFightBattle.zig").build(a, &state.active.?, cfg, .{ .trials = &cache.trial_config.? }, 810, 11);
    defer battle.deinit();
    var decoded = try Scene.copy(a, battle);
    defer decoded.deinit();
    for (decoded.grid_fight_data.?.roles.items) |role| {
        try std.testing.expectEqual(@as(u32, 160), Flow.property(role.properties.items, 1020));
        try std.testing.expectEqual(@as(u32, 0), Flow.property(role.properties.items, 1021));
        if (role.role_id == 1307) try std.testing.expectEqual(@as(u32, 250), Flow.property(role.properties.items, 1030));
    }
    // The three Arcana/true-damage effects use their actual authored bindings,
    // independent of an UltraMode glove and of server attribute projections.
    for ([_]u32{ 35300211, 35300221, 35300231 }) |id| {
        var matches: usize = 0;
        for (decoded.buff_list.items) |buff| if (buff.id == id) {
            matches += 1;
            try std.testing.expectEqual(@as(u32, 1), buff.level);
            try std.testing.expectEqual(@as(u32, 0xffffffff), buff.wave_flag);
        };
        try std.testing.expectEqual(@as(usize, 1), matches);
    }
    const third = try Flow.fight(&session, cfg, 803);
    defer a.free(third);
    const fourth = try Flow.fight(&session, cfg, 804);
    defer a.free(fourth);
    try Flow.prepare(&session);
    try std.testing.expectEqual(@as(usize, 1), state.active.?.enhance_state.option_count);
    try std.testing.expectEqual(@as(u32, 6), state.active.?.enhance_state.options[0]);
    try Flow.pick(&session, &kcp, 6);
    const completed = try Save.encode(a, state, &session.grid_fight_formations, cfg.*);
    defer a.free(completed);
    try Save.decode(a, completed, state, &session.grid_fight_formations, cfg.*);
    var stacked = try state.makeRole(a, state.active.?.roles[1]);
    defer stacked.deinit();
    try std.testing.expectEqual(@as(u32, 500), Flow.property(stacked.properties.items, 1030));
    try std.testing.expectEqual(@as(u32, 0x3f), state.active.?.enhance_state.black_swan_cards);
    try std.testing.expect(state.active.?.enhance_state.black_swan_max_claimed);
    try std.testing.expect(!Enhance.hasPending(state.active.?.enhance_state));
}

test "GridFight Cyrene three-star special shelf purchases hero balls and saved state" {
    const a = std.testing.allocator;
    const Cyrene = @import("GridFightCyrene.zig");
    const Battle = @import("GridFightBattle.zig");
    const Props = struct {
        fn get(rows: anytype, key: u32) u32 {
            for (rows) |value| if (value.key == key) return value.value;
            return 0;
        }
    };
    var cache: Cache = undefined;
    cache.grid_fight_config = try load(a);
    defer cache.grid_fight_config.?.deinit();
    cache.trial_config = try @import("TrialState.zig").load(a, "../resources/TrialAvatarConfig.json");
    defer cache.trial_config.?.deinit();
    const cfg = &cache.grid_fight_config.?;
    var context: u8 = 0;
    var kcp = try Kcp.init(a, 1, 2, &context, output);
    defer kcp.deinit();
    var session = Session.init(std.net.Address.initIp4(.{ 127, 0, 0, 1 }, 0), &kcp, a, a, &cache);
    defer session.deinit();
    const state = &session.grid_fight_state;
    try state.start(a, cfg.*, .{ .season_id = cfg.season_id, .division_id = cfg.division_id });
    state.active.?.selected_portal_id = 109;
    state.active.?.gold = 100;
    state.active.?.hp = 1;
    state.active.?.role_count = 2;
    state.active.?.roles[0] = .{ .uid = 101, .role_id = 1415, .star = 2, .pos_index = 1 };
    state.active.?.roles[1] = .{ .uid = 102, .role_id = 1415, .star = 2, .pos_index = 14 };
    state.active.?.next_role_uid = 103;
    state.active.?.equipment.clearRetainingCapacity();
    state.active.?.forge_count = 0;
    state.active.?.shop_offers = [_]Config.Shop.Offer{.{ .role_id = 1415, .star = 2, .price = 45 }} ** 5;
    var buy = TestWire.BuyGoodsCsReq.init(a);
    defer buy.deinit();
    buy.goods_indices.clearRetainingCapacity();
    try buy.goods_indices.append(0);
    var body = try buy.encode(a);
    var before = SessionTest.messageCount(&kcp);
    try SessionTest.request(&session, 8454, body);
    a.free(body);
    var reply = try SessionTest.response(TestWire.BuyGoodsScRsp, &kcp, before, 8546, a);
    defer reply.deinit();
    try std.testing.expectEqual(@as(u32, 0), reply.retcode);
    try std.testing.expectEqual(@as(usize, 1), state.active.?.role_count);
    try std.testing.expectEqual(@as(u32, 3), state.active.?.roles[0].star);
    var update = try SessionTest.response(TestWire.SyncUpdateResultScNotify, &kcp, before + 1, 8711, a);
    defer update.deinit();
    var saw_shelf = false;
    for (update.sources.items) |source| {
        if (source.source_kind != 22) continue;
        for (source.updates.items) |delta| if (delta.get_payload(.shop)) |shop| {
            for (shop.goods.items, 0..) |goods, index| {
                try std.testing.expect(goods.get_payload(.role) == null);
                try std.testing.expectEqual(@as(u32, @intCast(201 + index)), goods.get_payload(.special).?.goods_id);
            }
            saw_shelf = true;
        };
    }
    try std.testing.expect(saw_shelf);
    var extra = TestWire.SyncUpdateResultScNotify.init(a);
    defer extra.deinit();
    try std.testing.expect(!try Cyrene.synchronize(state, a, cfg.*, &extra));
    // Consume the actual five slots through8454, preserving the client-facing reply.
    const balls_before = state.active.?.orbs.items.len;
    for (0..5) |slot| {
        buy.goods_indices.clearRetainingCapacity();
        try buy.goods_indices.append(@intCast(slot));
        body = try buy.encode(a);
        defer a.free(body);
        before = SessionTest.messageCount(&kcp);
        try SessionTest.request(&session, 8454, body);
        var special_reply = try SessionTest.response(TestWire.BuyGoodsScRsp, &kcp, before, 8546, a);
        defer special_reply.deinit();
        try std.testing.expectEqual(@as(u32, 0), special_reply.retcode);
    }
    try std.testing.expectEqual(state.active.?.initial.player.max_hp, state.active.?.hp);
    try std.testing.expectEqual(@as(u32, 115), state.active.?.gold);
    try std.testing.expectEqual(@as(usize, 12), state.active.?.equipment.items.len);
    try std.testing.expectEqual(@as(usize, 1), state.active.?.role_count);
    try std.testing.expectEqual(balls_before + 13, state.active.?.orbs.items.len);
    for (state.active.?.orbs.items[balls_before..]) |orb| {
        try std.testing.expectEqual(@as(u32, 3), orb.reward.role_star);
        try std.testing.expect(orb.reward.role_id != 1415);
    }
    var role = try state.makeRole(a, state.active.?.roles[0]);
    defer role.deinit();
    try std.testing.expectEqual(@as(u32, 990), Props.get(role.properties.items, 1014));
    try std.testing.expectEqual(@as(u32, 990), Props.get(role.properties.items, 1018));
    state.active.?.preparation_ready = true;
    state.active.?.round_begin_handled = true;
    var battle = try Battle.build(a, &state.active.?, cfg, .{ .trials = &cache.trial_config.? }, 1, 19);
    defer battle.deinit();
    // Preparation and battle share the same additive properties.
    try std.testing.expectEqual(@as(u32, 990), Props.get(battle.grid_fight_data.?.roles.items[0].properties.items, 1018));
    const saved = try Save.encode(a, state, &session.grid_fight_formations, cfg.*);
    defer a.free(saved);
    try Save.decode(a, saved, state, &session.grid_fight_formations, cfg.*);
    try std.testing.expect(!try Cyrene.synchronize(state, a, cfg.*, &extra));
    before = SessionTest.messageCount(&kcp);
    try SessionTest.request(&session, 8454, body);
    var retry_reply = try SessionTest.response(TestWire.BuyGoodsScRsp, &kcp, before, 8546, a);
    defer retry_reply.deinit();
    try std.testing.expect(retry_reply.retcode != 0);
    try std.testing.expectEqual(balls_before + 13, state.active.?.orbs.items.len);
}

test "GridFight Cyrene ordinary single poem front backend crystal and neighboring role purchases" {
    const a = std.testing.allocator;
    const Cyrene = @import("GridFightCyrene.zig");
    var cache: Cache = undefined;
    cache.grid_fight_config = try load(a);
    defer cache.grid_fight_config.?.deinit();
    cache.trial_config = try @import("TrialState.zig").load(a, "../resources/TrialAvatarConfig.json");
    defer cache.trial_config.?.deinit();
    const cfg = &cache.grid_fight_config.?;
    var context: u8 = 0;
    var kcp = try Kcp.init(a, 1, 2, &context, output);
    defer kcp.deinit();
    var session = Session.init(std.net.Address.initIp4(.{ 127, 0, 0, 1 }, 0), &kcp, a, a, &cache);
    defer session.deinit();
    const state = &session.grid_fight_state;
    try state.start(a, cfg.*, .{ .season_id = cfg.season_id, .division_id = cfg.division_id });
    state.active.?.selected_portal_id = 109;
    state.active.?.gold = 1000;
    state.active.?.role_count = 2;
    state.active.?.roles[0] = .{ .uid = 101, .role_id = 1004, .star = 1, .pos_index = 1 };
    state.active.?.roles[1] = .{ .uid = 102, .role_id = 1415, .star = 1, .pos_index = 5 };
    state.active.?.next_role_uid = 103;
    state.active.?.equipment.clearRetainingCapacity();
    state.active.?.forge_count = 0;
    state.active.?.preparation_ready = true;
    state.active.?.round_begin_handled = true;
    // The production battle builder excludes the bench while keeping both
    // deployed sides in GridFightData, even though backend is not a battle avatar.
    for ([_]u32{ 14, 5, 2 }) |position| {
        state.clearBattle();
        state.active.?.cyrene_state.poems_unlocked = false;
        state.active.?.roles[1].pos_index = position;
        var battle = try @import("GridFightBattle.zig").build(a, &state.active.?, cfg, .{ .trials = &cache.trial_config.? }, 1, 19);
        defer battle.deinit();
        state.commitBattle(a, try battle.encode(a), 1, battle.stage_id);
        var effects = TestWire.SyncUpdateResultScNotify.init(a);
        defer effects.deinit();
        _ = try Cyrene.onBattleEnd(state, a, cfg.*, true, 100, &effects);
        try std.testing.expectEqual(position != 14, state.active.?.cyrene_state.poems_unlocked);
        state.battle.?.result = 1;
        try std.testing.expectEqual(@as(usize, 0), try Cyrene.onBattleEnd(state, a, cfg.*, true, 100, &effects));
    }
    state.clearBattle();
    var rng = std.Random.DefaultPrng.init(1415);
    const ordinary = [_]Config.Shop.Offer{.{ .role_id = 1004, .price = 2 }} ** 5;
    var found = false;
    for (0..200) |_| {
        var offers = ordinary;
        try cfg.cyrene.?.rollPoem(rng.random(), &state.active.?, &offers, &cfg.shop.?);
        if (offers[4].special_goods_id == 0) continue;
        for (offers[0..4]) |offer| try std.testing.expectEqual(@as(u32, 1004), offer.role_id);
        try std.testing.expect(offers[4].special_goods_id >= 101 and offers[4].special_goods_id <= 138);
        found = true;
        break;
    }
    try std.testing.expect(found);
    // A regular role beside the poem must still use the role purchase route.
    state.active.?.shop_offers = ordinary;
    state.active.?.shop_offers[4] = .{ .role_id = 0, .special_goods_id = 106, .price = 5 };
    state.active.?.shop_sold = 0;
    var before = SessionTest.messageCount(&kcp);
    // Wire8454 uses packed tag15, independently of the named message encoder.
    try SessionTest.request(&session, 8454, &.{ 0x7a, 0x01, 0x00 });
    var role_reply = try SessionTest.response(TestWire.BuyGoodsScRsp, &kcp, before, 8546, a);
    defer role_reply.deinit();
    try std.testing.expectEqual(@as(u32, 0), role_reply.retcode);
    try std.testing.expectEqual(@as(usize, 3), state.active.?.role_count);
    const cap = state.active.?.initial.player.max_hp;
    const gold = state.active.?.gold;
    const orbs = state.active.?.orbs.items.len;
    var buy = TestWire.BuyGoodsCsReq.init(a);
    defer buy.deinit();
    try buy.goods_indices.append(4);
    const body = try buy.encode(a);
    defer a.free(body);
    before = SessionTest.messageCount(&kcp);
    try SessionTest.request(&session, 8454, body);
    var poem_reply = try SessionTest.response(TestWire.BuyGoodsScRsp, &kcp, before, 8546, a);
    defer poem_reply.deinit();
    try std.testing.expectEqual(@as(u32, 0), poem_reply.retcode);
    try std.testing.expectEqual(gold - 5, state.active.?.gold);
    try std.testing.expectEqual(cap, state.active.?.initial.player.max_hp);
    try std.testing.expectEqual(orbs + 1, state.active.?.orbs.items.len);
    const orb_uid = state.active.?.orbs.items[orbs].uid;
    try std.testing.expectEqual(@as(u32, 106), state.active.?.orbs.items[orbs].reward.cyrene_poem_id);
    const saved = try Save.encode(a, state, &session.grid_fight_formations, cfg.*);
    defer a.free(saved);
    try Save.decode(a, saved, state, &session.grid_fight_formations, cfg.*);
    try std.testing.expect(state.active.?.cyrene_state.poems_unlocked);
    try pick(&session, a, orb_uid);
    try std.testing.expectEqual(cap + 10, state.active.?.initial.player.max_hp);
    try std.testing.expectEqual(orbs, state.active.?.orbs.items.len);
    try pick(&session, a, orb_uid);
    try std.testing.expectEqual(cap + 10, state.active.?.initial.player.max_hp);
    before = SessionTest.messageCount(&kcp);
    try SessionTest.request(&session, 8454, body);
    var retry_reply = try SessionTest.response(TestWire.BuyGoodsScRsp, &kcp, before, 8546, a);
    defer retry_reply.deinit();
    try std.testing.expect(retry_reply.retcode != 0);
    try std.testing.expectEqual(orbs, state.active.?.orbs.items.len);

    // Earn the formerly deferred effects through the real purchase/crystal
    // route, then reconnect before building the actual outgoing battle.
    state.active.?.roles[1].pos_index = 5;
    state.active.?.roles[2] = .{ .uid = 103, .role_id = 8007, .star = 1, .pos_index = 2 };
    state.active.?.next_role_uid = 104;
    const Battle = @import("GridFightBattle.zig");
    const Values = @import("GridFightGlobalValues.zig");
    try Values.setValue(&state.active.?.global_values, "GP_Avatar_Cyrene_01", 3);
    var baseline = try Battle.build(a, &state.active.?, cfg, .{ .trials = &cache.trial_config.? }, 2, 19);
    defer baseline.deinit();
    for ([_]u32{ 121, 127, 128, 129, 132, 133, 135 }) |id| {
        state.active.?.shop_offers[4] = .{ .role_id = 0, .special_goods_id = id, .price = 0 };
        state.active.?.shop_sold = 0;
        const old_orbs = state.active.?.orbs.items.len;
        const old_damage = state.active.?.cyrene_state.poem_damage;
        try SessionTest.request(&session, 8454, body);
        try std.testing.expectEqual(old_damage, state.active.?.cyrene_state.poem_damage);
        const uid = state.active.?.orbs.items[old_orbs].uid;
        try std.testing.expectEqual(id, state.active.?.orbs.items[old_orbs].reward.cyrene_poem_id);
        try pick(&session, a, uid);
        try pick(&session, a, uid); // Repeated pickup cannot stack the saved effect.
    }
    const earned = try Save.encode(a, state, &session.grid_fight_formations, cfg.*);
    defer a.free(earned);
    try Save.decode(a, earned, state, &session.grid_fight_formations, cfg.*);
    // Existing star3 gifts must coexist with ordinary earned damage, even if
    // the star3 gift is acquired later (it assigns its own990, not the poem30).
    state.active.?.cyrene_state.damage = 990;
    state.active.?.cyrene_state.damage_reduce = 990;
    var outgoing = try Battle.build(a, &state.active.?, cfg, .{ .trials = &cache.trial_config.? }, 3, 19);
    defer outgoing.deinit();
    const encoded = try outgoing.encode(a);
    defer a.free(encoded);
    var decoded = try protocol.client.cur_battle.SceneBattleInfo.decode(encoded, a);
    defer decoded.deinit();
    const grid = &decoded.grid_fight_data.?;
    const Props = struct {
        fn get(rows: anytype, key: u32) u32 {
            for (rows) |row| if (row.key == key) return row.value;
            return 0;
        }
    };
    for (grid.roles.items) |role| {
        try std.testing.expectEqual(@as(u32, 1020), Props.get(role.properties.items, 1014));
        try std.testing.expectEqual(@as(u32, 1020), Props.get(role.properties.items, 1018));
        try std.testing.expectEqual(@as(u32, if (role.pos_index >= 5) 1030 else 30), Props.get(role.properties.items, 1020));
        try std.testing.expectEqual(@as(u32, if (role.role_id == 8007) 6000 else 0), Props.get(role.properties.items, 1027));
        const prepared = try state.makeRole(a, state.active.?.roles[role.uid - 101]);
        defer prepared.deinit();
        try std.testing.expectEqual(Props.get(role.properties.items, 1027), Props.get(prepared.properties.items, 1027));
        try std.testing.expectEqual(Props.get(role.properties.items, 1020), Props.get(prepared.properties.items, 1020));
    }
    for (decoded.battle_avatar_list.items, baseline.battle_avatar_list.items) |avatar, original| {
        try std.testing.expectEqual(@min(@as(u32, 6), original.rank + 1), avatar.rank);
    }
    try std.testing.expectEqual(baseline.grid_fight_data.?.lineup.items[0].rank, grid.lineup.items[0].rank);
    try std.testing.expectEqual(baseline.grid_fight_data.?.enemy_difficulty_level -| 1, grid.enemy_difficulty_level);
    const epic = for (grid.ABHLIFEAGIG.items) |entry| {
        if (std.mem.eql(u8, entry.key.getSlice(), "GP_Avatar_Cyrene_01")) break entry.value;
    } else return error.MissingCyreneEpic;
    try std.testing.expectEqual(@as(u32, 4), epic);
    const bench = state.active.?.roles[state.active.?.role_count - 1];
    try std.testing.expect(bench.pos_index >= 14);
    const prepared_bench = try state.makeRole(a, bench);
    defer prepared_bench.deinit();
    try std.testing.expectEqual(@as(u32, 0), Props.get(prepared_bench.properties.items, 1014));
}

test "GridFight Trotter drops settle once with phase rewards frozen ownership and Boss context" {
    const a = std.testing.allocator;
    const pve = protocol.client.pve_battle_result;
    const scene = protocol.client.cur_battle;
    const Inspect = struct {
        fn orbs(state: *const State) usize {
            var total: usize = 0;
            for (state.active.?.orbs.items) |orb| if (orb.reward.orb_id == 190299) {
                total += 1;
            };
            return total;
        }
    };
    var cache: Cache = undefined;
    cache.grid_fight_config = try Config.load(a, "../resources/GridFightSeasonModule.json", "../resources/GridFightDivisionInfo.json");
    defer cache.grid_fight_config.?.deinit();
    cache.trial_config = try @import("TrialState.zig").load(a, "../resources/TrialAvatarConfig.json");
    defer cache.trial_config.?.deinit();
    const cfg = &cache.grid_fight_config.?;
    cfg.bootstrap.?.test_mode.enabled = false;
    cfg.bootstrap.?.normal.section_id = 1;
    cfg.bootstrap.?.orb.all_colors = false;
    var context: u8 = 0;
    var kcp = try Kcp.init(a, 1, 2, &context, output);
    defer kcp.deinit();
    var session = Session.init(std.net.Address.initIp4(.{ 127, 0, 0, 1 }, 0), &kcp, a, a, &cache);
    defer session.deinit();
    const state = &session.grid_fight_state;
    try state.start(a, cfg.*, .{ .season_id = cfg.season_id, .division_id = cfg.division_id });
    state.active.?.selected_portal_id = 109;
    state.active.?.preparation_ready = true;
    state.active.?.round_begin_handled = true;
    state.active.?.role_max_num = 6;
    state.active.?.forge_count = 0;
    state.active.?.equipment.clearRetainingCapacity();
    state.active.?.roles[0] = .{ .uid = 800, .role_id = 1004, .star = 1, .pos_index = 1 };
    state.active.?.roles[1] = .{ .uid = 801, .role_id = 1006, .star = 1, .pos_index = 5 };
    state.active.?.role_count = 2;
    const item = try state.addEquipment(352506, 1);
    _ = try state.dressEquipment(.{ .role_uid = 801, .equipment_uid = item.uid });
    const initial_orbs = Inspect.orbs(state);
    var battle = try @import("GridFightBattle.zig").build(a, &state.active.?, cfg, .{ .trials = &cache.trial_config.? }, 950, 19);
    defer battle.deinit();
    const owned = try battle.encode(a);
    state.commitBattle(a, owned, battle.battle_id, battle.stage_id);
    var input = pve.PVEBattleResultCsReq.init(a);
    defer input.deinit();
    input.battle_id = battle.battle_id;
    input.stage_id = battle.stage_id;
    input.end_status = @enumFromInt(2);
    input.stt = pve.BattleStatistics.init(a);
    input.stt.?.BBJPDFKAJEB = pve.MGMJOPHJCNL.init(a);
    input.stt.?.BBJPDFKAJEB.?.JIDPMKCLNJJ = 60;
    try input.stt.?.BBJPDFKAJEB.?.DEOPGHMGJFH.appendSlice(&.{
        .{ .EICKOKLIKLL = @enumFromInt(6), .HJFJAACGNJF = 190299, .BOHLIADLMJN = 2 },
        .{ .EICKOKLIKLL = @enumFromInt(6), .HJFJAACGNJF = 190293, .BOHLIADLMJN = 1 },
        .{ .EICKOKLIKLL = @enumFromInt(6), .HJFJAACGNJF = 190281, .BOHLIADLMJN = 1 },
        .{ .EICKOKLIKLL = @enumFromInt(6), .HJFJAACGNJF = 190282, .BOHLIADLMJN = 1 },
        .{ .EICKOKLIKLL = @enumFromInt(6), .HJFJAACGNJF = 190283, .BOHLIADLMJN = 1 },
        .{ .EICKOKLIKLL = @enumFromInt(6), .HJFJAACGNJF = 190284, .BOHLIADLMJN = 1 },
        .{ .EICKOKLIKLL = @enumFromInt(6), .HJFJAACGNJF = 190285, .BOHLIADLMJN = 1 },
        .{ .EICKOKLIKLL = @enumFromInt(6), .HJFJAACGNJF = 199, .BOHLIADLMJN = 10 },
        .{ .EICKOKLIKLL = @enumFromInt(1), .HJFJAACGNJF = 0, .BOHLIADLMJN = 50 },
    });
    const bytes = try input.encode(a);
    defer a.free(bytes);
    const at = SessionTest.messageCount(&kcp);
    const gold_before = state.active.?.gold;
    try SessionTest.request(&session, 134, bytes);
    var update = try SessionTest.response(TestWire.SyncUpdateResultScNotify, &kcp, at + 1, 8711, a);
    defer update.deinit();
    var drops: usize = 0;
    for (update.sources.items) |source| for (source.updates.items) |entry| if (entry.get_payload(.add_orb)) |orb| {
        try std.testing.expect(orb.orb_id != 190293);
        drops += 1;
    };
    try std.testing.expectEqual(@as(usize, 12), drops); //2virus+5phases+3coin+2equipment.
    var receipt = try SessionTest.response(protocol.client.grid_fight_battle.EndBattleStageNotify, &kcp, at, 8429, a);
    defer receipt.deinit();
    try std.testing.expectEqual(gold_before + receipt.coin_basic + receipt.coin_interest + receipt.coin_keep_win + 6, state.active.?.gold);
    var coin_crystals: usize = 0;
    for (update.sources.items) |source| for (source.updates.items) |entry| if (entry.get_payload_ptr(.add_orb)) |orb| {
        if (orb.orb_id == 199) coin_crystals += 1;
    };
    try std.testing.expectEqual(@as(usize, 3), coin_crystals); //Not the generic uploaded10.
    const paid_gold = state.active.?.gold;
    try std.testing.expectEqual(initial_orbs + 2, Inspect.orbs(state));
    const save = try Save.encode(a, state, &session.grid_fight_formations, cfg.*);
    defer a.free(save);
    try Save.decode(a, save, state, &session.grid_fight_formations, cfg.*);
    try SessionTest.request(&session, 134, bytes);
    try std.testing.expectEqual(initial_orbs + 2, Inspect.orbs(state));
    try std.testing.expectEqual(paid_gold, state.active.?.gold);
    input.stt.?.BBJPDFKAJEB.?.DEOPGHMGJFH.shrinkRetainingCapacity(1);
    // A bench-only implant is not part of the frozen deployed roster. A drop
    // with this ID from another producer remains outside this scoped handler.
    for (state.active.?.roles[0..state.active.?.role_count]) |*role| if (role.uid == 801) {
        role.pos_index = 14;
    };
    var bench = try @import("GridFightBattle.zig").build(a, &state.active.?, cfg, .{ .trials = &cache.trial_config.? }, 951, 19);
    defer bench.deinit();
    state.commitBattle(a, try bench.encode(a), bench.battle_id, bench.stage_id);
    var excluded = TestWire.SyncUpdateResultScNotify.init(a);
    defer excluded.deinit();
    try std.testing.expectEqual(@as(usize, 0), try @import("GridFightBattleResult.zig").applyMonsterDrops(a, state, cfg.*, input.stt.?.BBJPDFKAJEB.?, &excluded));
    try std.testing.expectEqual(initial_orbs + 2, Inspect.orbs(state));
    state.clearBattle();
    // Boss node type is encoded, not left as0; the client uses4 for its filter.
    const route = state.active.?.initial.node.route_id;
    const boss_route = for (cfg.lifecycle.?.routes.value) |r| {
        if (r.ID == route and std.mem.eql(u8, (try cfg.lifecycle.?.node(r)).NodeType, "Boss")) break r;
    } else return error.MissingTrotterBoss;
    state.active.?.initial.node.chapter_id = boss_route.ChapterID;
    state.active.?.initial.node.section_id = boss_route.SectionID;
    state.active.?.initial.node.stage_id = (try cfg.lifecycle.?.node(boss_route)).StageID;
    for (state.active.?.roles[0..state.active.?.role_count]) |*role| if (role.uid == 801) {
        role.pos_index = 5;
    };
    var boss = try @import("GridFightBattle.zig").build(a, &state.active.?, cfg, .{ .trials = &cache.trial_config.? }, 952, 19);
    defer boss.deinit();
    const boss_bytes = try boss.encode(a);
    var decoded = try scene.SceneBattleInfo.decode(boss_bytes, a);
    defer decoded.deinit();
    try std.testing.expectEqual(@as(u32, 4), decoded.grid_fight_data.?.context.?.node_type);
    state.commitBattle(a, boss_bytes, boss.battle_id, boss.stage_id);
    try std.testing.expectEqual(@as(usize, 0), try @import("GridFightBattleResult.zig").applyMonsterDrops(a, state, cfg.*, input.stt.?.BBJPDFKAJEB.?, &excluded));
    try std.testing.expectEqual(initial_orbs + 2, Inspect.orbs(state));
    // Same authored phase in the other branch gives2coin crystals, not1.
    input.stt.?.BBJPDFKAJEB.?.DEOPGHMGJFH.items[0] = .{ .EICKOKLIKLL = @enumFromInt(6), .HJFJAACGNJF = 190272, .BOHLIADLMJN = 1 };
    const before_phase = state.active.?.orbs.items.len;
    const before_gold = state.active.?.gold;
    try std.testing.expectEqual(@as(usize, 4), try @import("GridFightBattleResult.zig").applyMonsterDrops(a, state, cfg.*, input.stt.?.BBJPDFKAJEB.?, &excluded));
    try std.testing.expectEqual(before_phase + 3, state.active.?.orbs.items.len);
    try std.testing.expectEqual(before_gold + 2, state.active.?.gold);
}

test "GridFight Idol gift four pools pay once after node countdown or a perfect result and survive save" {
    const a = std.testing.allocator;
    const Fixture = struct {
        fn remaining(state: *const State) !u32 {
            for (state.active.?.once_effects.items) |entry| {
                if (entry.source == .augment and entry.id == 303401) return entry.remaining_nodes;
            }
            return error.MissingGiftTimer;
        }
        fn begin(state: *State, alloc: std.mem.Allocator, cfg: Config, notify: *TestWire.SyncUpdateResultScNotify) !void {
            const current = &state.active.?;
            current.round_begin_handled = false;
            current.preparation_ready = false;
            const request = TestWire.HandlePendingActionCsReq{ .action_id = current.action_base + 3, .payload = .{ .round_begin = .{} } };
            _ = try @import("GridFightActions.zig").apply(state, alloc, cfg, request, notify);
            const duplicate_result = try @import("GridFightActions.zig").apply(state, alloc, cfg, request, notify);
            try std.testing.expect(!duplicate_result.publish_update);
        }
        fn start(state: *State, alloc: std.mem.Allocator, cfg: Config, notify: *TestWire.SyncUpdateResultScNotify) !void {
            try state.start(alloc, cfg, .{ .season_id = cfg.season_id, .division_id = cfg.division_id });
            const current = &state.active.?;
            current.selected_portal_id = 109;
            current.initial.node.chapter_id = 2;
            current.initial.node.section_id = 1;
            current.augment_required = false;
            _ = try state.acquireOwnedAugment(alloc, cfg, 303401, false, notify);
        }
    };
    var cfg = try load(a);
    defer cfg.deinit();
    var state = State{};
    defer state.deinit();
    var formations = Formation{};
    defer formations.deinit();
    var notify = TestWire.SyncUpdateResultScNotify.init(a);
    defer notify.deinit();
    // Choose one category/bundle in memory, leaving production probabilities
    // unchanged. The question is payment behavior, not a random-frequency test.
    for (cfg.idol_gift.?.data.value.pools) |*pool| pool.weight = if (pool.kind == .gold) 1 else 0;
    try Fixture.start(&state, a, cfg, &notify);
    try std.testing.expectEqual(@as(u32, 1501), state.active.?.roles[0].role_id);
    try std.testing.expectEqual(@as(u32, 10), try Fixture.remaining(&state));
    const gold_before = state.active.?.gold;
    try Fixture.begin(&state, a, cfg, &notify);
    try std.testing.expectEqual(@as(u32, 10), try Fixture.remaining(&state));
    for (0..9) |_| {
        state.active.?.action_base += 100;
        try Fixture.begin(&state, a, cfg, &notify);
    }
    try std.testing.expectEqual(@as(u32, 1), try Fixture.remaining(&state));
    try std.testing.expectEqual(gold_before, state.active.?.gold);
    const saved = try Save.encode(a, &state, &formations, cfg);
    defer a.free(saved);
    try Save.decode(a, saved, &state, &formations, cfg);
    try std.testing.expectEqual(@as(u32, 1), try Fixture.remaining(&state));
    var battle = protocol.client.cur_battle.SceneBattleInfo.init(a);
    defer battle.deinit();
    battle.battle_id = 1;
    battle.stage_id = 70000003;
    battle.grid_fight_data = protocol.client.grid_fight_battle.GridFightInfo.init(a);
    state.commitBattle(a, try battle.encode(a), 1, 70000003);
    _ = try state.applyBattleEffects(a, cfg, true, 100, &notify);
    const gold_after = state.active.?.gold;
    try std.testing.expect(gold_after >= gold_before + 40 and gold_after <= gold_before + 60);
    try std.testing.expectEqual(@as(u32, 0), try Fixture.remaining(&state));
    try state.recordBattleResult(1, 70000003, 1);
    _ = try state.applyBattleEffects(a, cfg, true, 100, &notify);
    try std.testing.expectEqual(gold_after, state.active.?.gold);
    const paid_save = try Save.encode(a, &state, &formations, cfg);
    defer a.free(paid_save);
    try Save.decode(a, paid_save, &state, &formations, cfg);
    state.active.?.action_base += 100;
    try Fixture.begin(&state, a, cfg, &notify);
    try std.testing.expectEqual(gold_after, state.active.?.gold);

    // Other category payouts use the same natural node-expiry rule. Start at
    // the final pending node; the nine prior node advances were checked above.
    for (1..4) |selected| {
        for (cfg.idol_gift.?.data.value.pools, 0..) |*pool, index| {
            pool.weight = if (index == selected) 1 else 0;
            for (pool.variants, 0..) |*variant, variant_index| variant.weight = if (variant_index == 0) 1 else 0;
        }
        try Fixture.start(&state, a, cfg, &notify);
        for (state.active.?.once_effects.items) |*entry| {
            if (entry.source == .augment and entry.id == 303401) entry.remaining_nodes = 1;
        }
        const before_gold = state.active.?.gold;
        const before_items = state.active.?.equipment.items.len;
        const before_orbs = state.active.?.orbs.items.len;
        const before_roles = state.active.?.role_count;
        state.active.?.action_base += 100;
        try Fixture.begin(&state, a, cfg, &notify);
        try std.testing.expectEqual(before_gold, state.active.?.gold);
        try std.testing.expectEqual(before_roles, state.active.?.role_count);
        if (selected == 1) {
            try std.testing.expectEqual(before_orbs + 3, state.active.?.orbs.items.len);
            try std.testing.expectEqual(before_items, state.active.?.equipment.items.len);
            for (state.active.?.orbs.items[before_orbs..]) |orb| {
                try std.testing.expectEqual(@as(u32, 1501), orb.reward.role_id);
                try std.testing.expectEqual(@as(u32, 1), orb.reward.role_star);
            }
        } else {
            try std.testing.expectEqual(before_items + 2, state.active.?.equipment.items.len);
            try std.testing.expectEqual(before_orbs, state.active.?.orbs.items.len);
            for (state.active.?.equipment.items[before_items..]) |item| {
                const definition = try state.active.?.equipment_rules.equipment(item.info.item_id);
                try std.testing.expectEqualStrings(if (selected == 2) "Craftable" else "Emblem", definition.EquipCategory);
            }
        }
    }
}

test "GridFight Entertainment Planet entry replaces future nonboss nodes and survives spending and save" {
    const a = std.testing.allocator;
    const Entertainment = @import("GridFightEntertainment.zig");
    const pve = protocol.client.pve_battle_result;
    var cache: Cache = undefined;
    cache.grid_fight_config = try load(a);
    defer cache.grid_fight_config.?.deinit();
    cache.game_config.avatar_config = std.ArrayList(@import("data/game_config.zig").Avatar).init(a);
    cache.trial_config = try @import("TrialState.zig").load(a, "../resources/TrialAvatarConfig.json");
    defer cache.trial_config.?.deinit();
    const cfg = &cache.grid_fight_config.?;
    var context: u8 = 0;
    var kcp = try Kcp.init(a, 1, 2, &context, output);
    defer kcp.deinit();
    var session = Session.init(std.net.Address.initIp4(.{ 127, 0, 0, 1 }, 0), &kcp, a, a, &cache);
    defer session.deinit();
    const state = &session.grid_fight_state;
    try state.start(a, cfg.*, .{ .season_id = cfg.season_id, .division_id = cfg.division_id });
    state.active.?.selected_portal_id = 109;
    state.active.?.roles[0] = .{ .uid = 800, .role_id = 1004, .star = 1, .pos_index = 1 };
    state.active.?.role_count = 1;
    var acquire = TestWire.SyncUpdateResultScNotify.init(a);
    defer acquire.deinit();
    const before_gold = state.active.?.gold;
    _ = try state.acquireOwnedAugment(a, cfg.*, 302301, false, &acquire);
    try std.testing.expectEqual(before_gold + 50, state.active.?.gold);
    // Enter a real ordinary combat node, not an already-reward opening node.
    while (!std.mem.eql(u8, (try cfg.battle_config.?.stage(state.active.?.initial.node.route_id, state.active.?.initial.node.chapter_id, state.active.?.initial.node.section_id)).node_type, "CampMonster")) {
        try std.testing.expect(try state.advanceNode(a, cfg.*));
    }
    state.active.?.preparation_ready = true;
    state.active.?.round_begin_handled = true;
    state.active.?.gold = 179;
    try SessionTest.request(&session, 8722, &.{});
    var ordinary = try SessionTest.response(TestWire.EnterBattleStageScRsp, &kcp, SessionTest.messageCount(&kcp) - 1, 8719, a);
    defer ordinary.deinit();
    try std.testing.expectEqual(@as(u32, 0), ordinary.retcode);
    try std.testing.expectEqual(@as(u32, 2), ordinary.battle_info.?.grid_fight_data.?.context.?.node_type);
    try std.testing.expect(!state.active.?.node_effects.entertainment.activated);
    state.clearBattle();
    state.active.?.preparation_ready = true;
    state.active.?.gold = 180;
    try SessionTest.request(&session, 8722, &.{});
    var converted = try SessionTest.response(TestWire.EnterBattleStageScRsp, &kcp, SessionTest.messageCount(&kcp) - 1, 8719, a);
    defer converted.deinit();
    try std.testing.expectEqual(@as(u32, 0), converted.retcode);
    try std.testing.expectEqual(@as(u32, 1), converted.battle_info.?.grid_fight_data.?.context.?.node_type);
    try std.testing.expectEqual(ordinary.battle_info.?.stage_id, converted.battle_info.?.stage_id);
    try std.testing.expectEqual(@as(u32, 180), state.active.?.gold);
    const activated_at = state.active.?.initial.node;
    var delta = try SessionTest.response(TestWire.SyncUpdateResultScNotify, &kcp, SessionTest.messageCount(&kcp) - 2, 8711, a);
    defer delta.deinit();
    var replacements: usize = 0;
    for (delta.sources.items) |source| for (source.updates.items) |change| if (change.get_payload(.modifier)) |modifier| {
        if (modifier.get_payload(.replace_node)) |node| {
            try std.testing.expectEqual(@as(u32, 1), node.target_type);
            replacements += 1;
        }
    };
    try std.testing.expect(replacements != 0);
    const frozen = state.active.?.monster_waves.?;
    const count_before_replay = replacements;
    try SessionTest.request(&session, 8722, &.{});
    try std.testing.expectEqualDeep(frozen, state.active.?.monster_waves.?);
    state.active.?.gold = 0; // Activation is permanent, not a live balance filter.
    const saved = try Save.encode(a, state, &session.grid_fight_formations, cfg.*);
    defer a.free(saved);
    try Save.decode(a, saved, state, &session.grid_fight_formations, cfg.*);
    var restored = (try state.makeInfo(a, cfg.activity_module_id)).?;
    defer restored.deinit();
    replacements = 0;
    for (restored.modifiers.?.modifiers.items) |modifier| {
        if (modifier.get_payload(.replace_node) != null) replacements += 1;
    }
    try std.testing.expectEqual(count_before_replay, replacements);
    try std.testing.expect(!Entertainment.replaces(state.active.?.node_effects.entertainment, activated_at.chapter_id, 1));
    state.clearBattle();
    var saw_supply = false;
    var saw_encounter = false;
    while (try state.advanceNode(a, cfg.*)) {
        const node = state.active.?.initial.node;
        const raw = try cfg.battle_config.?.stage(node.route_id, node.chapter_id, node.section_id);
        const effective = try Entertainment.stage(&state.active.?, &cfg.battle_config.?);
        if (raw.is_boss) {
            try std.testing.expectEqualStrings("Boss", effective.node_type);
            try std.testing.expect(!Entertainment.replaces(state.active.?.node_effects.entertainment, node.chapter_id, node.section_id));
            continue;
        }
        if (std.mem.eql(u8, raw.node_type, "Supply")) saw_supply = true;
        if (raw.is_encounter) saw_encounter = true;
        try std.testing.expectEqualStrings("Monster", effective.node_type);
        try std.testing.expect(!state.active.?.supply.active);
        try std.testing.expect(!state.active.?.encounter.active);
        try std.testing.expect(state.active.?.monster_waves.?.wave_count != 0);
    }
    try std.testing.expect(saw_supply and saw_encounter);
    // The last node is a real Boss, and the double-loss effect applies even
    // after activation and spending. Existing result accounting owns the HP.
    var boss = try @import("GridFightBattle.zig").build(a, &state.active.?, cfg, .{ .trials = &cache.trial_config.? }, 999, 19);
    defer boss.deinit();
    try std.testing.expectEqual(@as(u32, 4), boss.grid_fight_data.?.context.?.node_type);
    state.commitBattle(a, try boss.encode(a), boss.battle_id, boss.stage_id);
    state.active.?.hp = 100;
    var result = pve.PVEBattleResultCsReq.init(a);
    defer result.deinit();
    result.end_status = @enumFromInt(2);
    result.stt = pve.BattleStatistics.init(a);
    result.stt.?.BBJPDFKAJEB = pve.MGMJOPHJCNL.init(a);
    result.stt.?.BBJPDFKAJEB.?.CCENLJNFIAH = 6;
    result.stt.?.BBJPDFKAJEB.?.CMLKDIBPICE = 50;
    var settled = try @import("GridFightBattleResult.zig").apply(a, state, cfg, result);
    defer settled.deinit();
    try std.testing.expectEqual(@as(u32, 88), settled.current_hp);
}

test "GridFight evolution grows node-entry deployment and retains gains after benching and save" {
    const a = std.testing.allocator;
    var cfg = try load(a);
    defer cfg.deinit();
    var state = State{};
    defer state.deinit();
    var formations = Formation{};
    defer formations.deinit();
    var notify = TestWire.SyncUpdateResultScNotify.init(a);
    defer notify.deinit();
    try state.start(a, cfg, .{ .season_id = cfg.season_id, .division_id = cfg.division_id });
    state.active.?.selected_portal_id = 145;
    state.active.?.augment_required = false;
    _ = try state.addRole(1004, 1);
    _ = try state.addRole(1005, 1);
    state.active.?.roles[0].pos_index = 1;
    state.active.?.roles[1].pos_index = 14;
    _ = try state.applyAcquisitionEffects(a, cfg, .portal, 145, &notify);
    // Acquisition's current preparation is not another node.
    _ = try @import("GridFightActions.zig").apply(&state, a, cfg, .{ .action_id = 3, .payload = .{ .round_begin = .{} } }, &notify);
    try std.testing.expectEqual(@as(u32, 0), state.active.?.roles[0].portal_growth.front);
    for (0..2) |step| {
        state.active.?.action_base += 100;
        state.active.?.round_begin_handled = false;
        state.active.?.preparation_ready = false;
        if (step == 1) {
            state.active.?.roles[0].pos_index = 14;
            state.active.?.roles[1].pos_index = 1;
        }
        const req = TestWire.HandlePendingActionCsReq{ .action_id = state.active.?.action_base + 3, .payload = .{ .round_begin = .{} } };
        _ = try @import("GridFightActions.zig").apply(&state, a, cfg, req, &notify);
        _ = try @import("GridFightActions.zig").apply(&state, a, cfg, req, &notify);
    }
    const saved = try Save.encode(a, &state, &formations, cfg);
    defer a.free(saved);
    try Save.decode(a, saved, &state, &formations, cfg);
    const projected = try @import("GridFightProperties.zig").preparation(a, &state.active.?, cfg.activity_module_id);
    for (state.active.?.roles[0..2]) |role| {
        const properties = projected.get(role.uid);
        try std.testing.expectEqual(@as(u32, 40), properties.front);
        try std.testing.expectEqual(@as(u32, 40), properties.back);
        try std.testing.expectEqual(@as(u32, 20), properties.damage_reduce);
    }
}

test "GridFight timed shop expiry pushes while idle and clears other free gains before a paid refresh" {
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
    state.active.?.preparation_ready = true;
    var notify = TestWire.SyncUpdateResultScNotify.init(a);
    defer notify.deinit();
    _ = try state.acquireOwnedAugment(a, cfg, 301701, false, &notify);
    //Another ordinary reward in the same window is also removed at expiry.
    try notify.sources.append(TestWire.UpdateSource.init(a));
    try state.applyGrant(a, cfg, .{ .refreshes = 3 }, &notify.sources.items[notify.sources.items.len - 1]);
    const deadline = state.active.?.timed_shop.decision_deadline_ms;
    const messages = SessionTest.messageCount(&kcp);
    try session.onTick(deadline - 1);
    try std.testing.expectEqual(messages, SessionTest.messageCount(&kcp));
    //No request is dispatched: the normal session tick itself publishes it.
    try session.onTick(deadline);
    try std.testing.expect(SessionTest.messageCount(&kcp) > messages);
    try std.testing.expectEqual(@as(u32, 0), state.active.?.shop_free_refreshes);
    const after_expiry = SessionTest.messageCount(&kcp);
    try session.onTick(deadline + 1);
    try std.testing.expectEqual(after_expiry, SessionTest.messageCount(&kcp));
    const gold = state.active.?.gold;
    _ = try state.refreshShop(cfg);
    try std.testing.expect(state.active.?.gold < gold);
}

test "GridFight reviewed combat bindings and completed strategy rewards use frozen ownership" {
    const a = std.testing.allocator;
    const Grid = protocol.client.grid_fight_battle;
    const Pve = protocol.client.pve_battle_result;
    const Results = @import("GridFightBattleResult.zig");
    var cfg = try load(a);
    defer cfg.deinit();
    var trials = try @import("TrialState.zig").load(a, "../resources/TrialAvatarConfig.json");
    defer trials.deinit();
    var state = State{};
    defer state.deinit();
    try state.start(a, cfg, .{ .season_id = cfg.season_id, .division_id = cfg.division_id });
    state.active.?.selected_portal_id = 141;
    state.active.?.talents.bonuses.damage_reduce = 0;
    state.active.?.role_count = 1;
    state.active.?.roles[0] = .{ .uid = 100, .role_id = 1004, .star = 1, .pos_index = 1 };
    try state.active.?.augments.appendSlice(&.{ 150201, 350401, 351501, 351601, 252301, 203401 });
    var battle = try @import("GridFightBattle.zig").build(a, &state.active.?, &cfg, .{ .trials = &trials }, 901, 42);
    defer battle.deinit();
    const grid = &battle.grid_fight_data.?;
    for ([_]u32{ 35402002, 35402021, 35402036, 35402037, 35402040, 35500141 }) |id| {
        var found: usize = 0;
        for (battle.buff_list.items) |buff| if (buff.id == id) {
            found += 1;
        };
        try std.testing.expectEqual(@as(usize, 1), found);
    }
    const reduction = for (grid.roles.items[0].properties.items) |property| {
        if (property.key == 1018) break property.value;
    } else return error.MissingReviewedStrategyReduction;
    try std.testing.expectEqual(@as(u32, 330), reduction); // 8% global + 25%, excluding native conditional12%.
    // Model a frozen three-trait entry with Festival Stars and the eight-unit SP tier.
    for (grid.traits.items) |*trait| trait.deinit();
    grid.traits.clearRetainingCapacity();
    const third = for (cfg.battle_traits.?.parentTraits()) |row| {
        if (row.ID != 1010 and row.ID != 2011 and !std.mem.eql(u8, row.TraitType, "Unique")) break row.ID;
    } else return error.MissingStrategyTestTrait;
    for ([_]u32{ 1010, 2011, third }) |id| {
        var trait = Grid.TeamTrait.init(a);
        trait.team_trait_id = id;
        trait.active_layer = if (id == 2011) 8 else 2;
        try grid.traits.append(trait);
    }
    battle.monster_wave_list.items[0].monster_list.items[0].monster_id = 800210901;
    state.commitBattle(a, try battle.encode(a), battle.battle_id, battle.stage_id);
    var result = Grid.EndBattleStageNotify.init(a);
    defer result.deinit();
    result.statistics = Grid.ResultStatistics.init(a);
    var stats = Pve.BattleStatistics.init(a);
    defer stats.deinit();
    var notify = TestWire.SyncUpdateResultScNotify.init(a);
    defer notify.deinit();
    const equipment_before = state.active.?.equipment.items.len;
    try std.testing.expectEqual(@as(usize, 1), try Results.applyStatisticsRewards(a, &state, cfg, &result, stats, &notify));
    try std.testing.expectEqual(equipment_before + 1, state.active.?.equipment.items.len);
    try std.testing.expectEqual(@as(u32, 35051010), state.active.?.equipment.items[equipment_before].info.item_id);
    var formation = @import("GridFightFormation.zig"){};
    defer formation.deinit();
    const saved = try Save.encode(a, &state, &formation, cfg);
    defer a.free(saved);
    try Save.decode(a, saved, &state, &formation, cfg);
    try std.testing.expectEqual(@as(usize, 0), try Results.applyStatisticsRewards(a, &state, cfg, &result, stats, &notify));
    try std.testing.expectEqual(equipment_before + 1, state.active.?.equipment.items.len);
    // Four uploaded coins include two from the marked Trotter phase, leaving
    // two earned by SP expenditure. Never divide native reward coins by ten.
    var uploaded = Pve.MGMJOPHJCNL.init(a);
    defer uploaded.deinit();
    try uploaded.DEOPGHMGJFH.appendSlice(&.{
        .{ .EICKOKLIKLL = @enumFromInt(1), .BOHLIADLMJN = 4 },
        .{ .EICKOKLIKLL = @enumFromInt(6), .HJFJAACGNJF = 190281, .BOHLIADLMJN = 1 },
    });
    const gold_before = state.active.?.gold;
    _ = try Results.applyMonsterDrops(a, &state, cfg, uploaded, &notify);
    try std.testing.expectEqual(gold_before + 4, state.active.?.gold);
    // Two Trotter coins, six from the strategy, and one trait special award.
    uploaded.DEOPGHMGJFH.items[0].BOHLIADLMJN = 9;
    try std.testing.expectEqual(@as(u32, 7), @import("GridFightSkillPointRewards.zig").rewardGold(&cfg, grid, uploaded, 2));
    // Newly selected growth starts from its base, advances once per later node,
    // and survives a save without counting the same node a second time.
    for ([_]u32{ 250201, 351301, 253101 }) |id| _ = try state.acquireOwnedAugment(a, cfg, id, true, &notify);
    try state.recordBattleResult(battle.battle_id, battle.stage_id, 1);
    try std.testing.expect(try state.advanceNode(a, cfg));
    _ = try state.applyNodeStartEffects(a, cfg, &notify);
    _ = try state.applyNodeStartEffects(a, cfg, &notify);
    const growth_saved = try Save.encode(a, &state, &formation, cfg);
    defer a.free(growth_saved);
    try Save.decode(a, growth_saved, &state, &formation, cfg);
    _ = try state.applyNodeStartEffects(a, cfg, &notify);
    var growth_role = try state.makeRole(a, state.active.?.roles[0]);
    defer growth_role.deinit();
    for ([_]struct { id: u32, value: u32 }{ .{ .id = 1020, .value = 110 }, .{ .id = 1027, .value = 180 }, .{ .id = 1030, .value = 180 } }) |expected| {
        const actual = for (growth_role.properties.items) |property| {
            if (property.key == expected.id) break property.value;
        } else return error.MissingStrategyGrowthProperty;
        try std.testing.expectEqual(expected.value, actual);
    }
    var growth_battle = try @import("GridFightBattle.zig").build(a, &state.active.?, &cfg, .{ .trials = &trials }, state.next_battle_id, 43);
    defer growth_battle.deinit();
    try std.testing.expectEqual(@as(u32, 1), growth_battle.battle_avatar_list.items[0].rank);
}
