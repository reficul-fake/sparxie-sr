const SessionTest = @import("SessionTestSupport.zig");
const std = @import("std");
const protocol = @import("protocol");
const TestWire = protocol.client.grid_fight;
const scene = protocol.client.cur_battle;
const pve = protocol.client.pve_battle_result;
const Kcp = @import("Kcp.zig");
const Session = @import("Session.zig");
const ConfigCache = @import("manager/config_mgr.zig").GameConfigCache;
const Config = @import("GridFightConfig.zig");
const Traits = @import("GridFightBattleTraits.zig");

// Independent Python protobuf encoding from the pinned formal descriptor.
// Includes present-empty context and an explicitly selected zero-valued oneof.
const independent_scene = [_]u8{ 0x60, 0x81, 0xbb, 0xb0, 0x21, 0x68, 0x07, 0xd2, 0x68, 0x53, 0x3a, 0x10, 0x08, 0xf3, 0x07, 0x10, 0x02, 0x2a, 0x07, 0x10, 0x01, 0x18, 0xec, 0x07, 0x20, 0x02, 0x38, 0x04, 0x42, 0x31, 0x08, 0xec, 0x07, 0x10, 0x02, 0x18, 0x01, 0x3a, 0x1c, 0x10, 0xf9, 0xaf, 0x15, 0x22, 0x04, 0x08, 0x0a, 0x10, 0x0c, 0x28, 0xd0, 0x0f, 0x32, 0x0b, 0x08, 0x09, 0x11, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0xe0, 0x3f, 0x40, 0x02, 0x40, 0xec, 0x07, 0x58, 0x7b, 0x62, 0x05, 0xb2, 0x06, 0x02, 0x08, 0x00, 0x5a, 0x00, 0xa2, 0x01, 0x09, 0x0a, 0x05, 0x70, 0x72, 0x6f, 0x62, 0x65, 0x10, 0x63 };

const independent_result = [_]u8{ 0x10, 0x01, 0x28, 0x01, 0x5a, 0x00, 0x60, 0xe8, 0x07, 0xb0, 0x35, 0x64, 0xba, 0x64, 0x10, 0x12, 0x06, 0x38, 0x06, 0x48, 0x02, 0x78, 0x03, 0x6a, 0x06, 0x38, 0x06, 0x48, 0x02, 0x78, 0x03, 0xa0, 0x6c, 0x64 };

fn unexpectedOutput(_: *anyopaque, _: []const u8) void {
    @panic("test unexpectedly flushed KCP");
}

fn expectReplay(a: std.mem.Allocator, expected: []const u8, battle: scene.SceneBattleInfo) !void {
    const encoded = try battle.encode(a);
    defer a.free(encoded);
    try std.testing.expectEqualSlices(u8, expected, encoded);
}

test "GridFight battle descriptor fixture and owned copy preserve dedicated fields" {
    const a = std.testing.allocator;
    var copied = copied: {
        var source = try scene.SceneBattleInfo.decode(&independent_scene, a);
        defer source.deinit();
        break :copied try scene.copy(a, source);
    };
    defer copied.deinit();
    const grid = &copied.grid_fight_data.?;
    try std.testing.expect(grid.context != null);
    try std.testing.expectEqual(@as(u32, 1004), grid.roles.items[0].role_id);
    try std.testing.expectEqual(@as(u32, 123), grid.roles.items[0].uid);
    const equipment = grid.roles.items[0].equipment.items[0];
    try std.testing.expectEqual(@as(u32, 12), equipment.properties.items[0].value);
    try std.testing.expectEqual(@as(f64, 0.5), equipment.parameters.items[0].value);
    try std.testing.expectEqual(@as(u32, 2), equipment.source_type);
    const special = grid.roles.items[0].ext.?.BIHAPBIFHKH.?;
    try std.testing.expect(special.value != null);
    try std.testing.expectEqual(@as(u32, 0), special.value.?.eAGPOCAGMCA);
    try std.testing.expectEqual(@as(i32, 2), grid.traits.items[0].members.items[0].source_type);
    try std.testing.expectEqualStrings("probe", grid.ABHLIFEAGIG.items[0].key.getSlice());
    try expectReplay(a, &independent_scene, copied);

    const result_wire = protocol.client.grid_fight_battle;
    try std.testing.expectEqual(@as(u16, 8429), try protocol.client.commands.toWire(.CmdGridFightEndBattleStageNotify));
    var result = try result_wire.EndBattleStageNotify.decode(&independent_result, a);
    defer result.deinit();
    try std.testing.expect(result.statistics != null);
    try std.testing.expectEqual(@as(u32, 1000), result.route_id);
    try std.testing.expectEqual(@as(u32, 100), result.current_hp);
    try std.testing.expectEqual(@as(u32, 3), result.level_change.?.before.?.level);
    try std.testing.expectEqual(@as(u32, 2), result.level_change.?.after.?.exp);
    const result_encoded = try result.encode(a);
    defer a.free(result_encoded);
    try std.testing.expectEqualSlices(u8, &independent_result, result_encoded);
}

test "GridFight reward events across actual Session battle entry replay result and return" {
    const a = std.testing.allocator;
    // These handlers access only the two configured caches.
    var cache: ConfigCache = undefined;
    cache.grid_fight_config = try Config.load(a, "../resources/GridFightSeasonModule.json", "../resources/GridFightDivisionInfo.json");
    defer cache.grid_fight_config.?.deinit();
    cache.game_config.avatar_config = std.ArrayList(@import("data/game_config.zig").Avatar).init(a);
    cache.trial_config = try @import("TrialState.zig").load(a, "../resources/TrialAvatarConfig.json");
    defer cache.trial_config.?.deinit();
    const config = &cache.grid_fight_config.?;
    config.bootstrap.?.normal.section_id = 1;
    config.bootstrap.?.test_mode.enabled = false;
    config.bootstrap.?.player.level = 3;
    config.bootstrap.?.player.role_max_num = 3;
    config.bootstrap.?.orb.all_colors = false;
    const inputs = &config.battle_config.?;
    try std.testing.expectEqual(@as(u32, 2), inputs.stageExp(try inputs.stage(1000, 1, 1), 1, false));
    try std.testing.expectEqual(@as(u32, 12), inputs.stageExp(try inputs.stage(2000, 3, 1), 3, true));
    try std.testing.expectEqual(@as(u32, 16), inputs.stageExp(try inputs.stage(2000, 3, 5), 3, true));
    // Explicit test-only rules; default gameplay bindings are not fabricated.
    for ([_]struct { event: Config.Effects.Event, orb_id: u32, amount: u32 }{
        .{ .event = .battle_start, .orb_id = 197, .amount = 9 },
        .{ .event = .battle_win, .orb_id = 200003, .amount = 1 },
        .{ .event = .battle_loss, .orb_id = 205, .amount = 1 },
        .{ .event = .battle_perfect, .orb_id = 197, .amount = 1 },
    }) |rule| {
        var rewards = std.ArrayList(Config.Effects.Reward).init(a);
        try rewards.append(.{ .kind = .orb, .id = rule.orb_id, .amount = rule.amount });
        try config.effects.?.rules.append(.{ .source = .portal, .id = 102, .event = rule.event, .rewards = rewards });
    }
    var output_ctx: u8 = 0;
    var kcp = try Kcp.init(a, 1, 2, &output_ctx, unexpectedOutput);
    defer kcp.deinit();
    var session = Session.init(std.net.Address.initIp4(.{ 127, 0, 0, 1 }, 0), &kcp, a, a, &cache);
    defer session.deinit();
    const state = &session.grid_fight_state;
    const start = TestWire.StartGameCsReq{ .season_id = config.season_id, .division_id = config.division_id };
    const start_bytes = try start.encode(a);
    defer a.free(start_bytes);
    try SessionTest.request(&session, 8794, start_bytes);
    state.active.?.portal_choices[0] = 102;
    try SessionTest.request(&session, 8477, &.{ 0x60, 0x01, 0xa2, 0x73, 0x02, 0x48, 0x66 });
    try SessionTest.request(&session, 8477, &.{ 0x60, 0x03, 0xb2, 0x30, 0x00 });
    try SessionTest.request(&session, 8477, &.{ 0x60, 0x04, 0x9a, 0x34, 0x00 });
    try std.testing.expect(state.active.?.preparation_ready);
    const elation_template = state.active.?.elation_state.template_id;
    try std.testing.expect(elation_template != 0);
    state.active.?.role_count = 1;
    state.active.?.roles[0] = .{ .uid = 100, .role_id = 1004, .star = 2, .pos_index = 14 };
    state.active.?.next_role_uid = 101;
    state.active.?.equipment.clearRetainingCapacity();
    try state.active.?.equipment.append(.{ .info = .{ .item_id = 350201, .uid = 2000 }, .role_uid = 100 });
    // A bench-only roster is rejected; physical backend deployment is supported.
    {
        const index = SessionTest.messageCount(&kcp);
        try SessionTest.request(&session, 8722, &.{});
        var rsp = try SessionTest.response(TestWire.EnterBattleStageScRsp, &kcp, index, 8719, a);
        defer rsp.deinit();
        try std.testing.expect(rsp.retcode != 0);
        try std.testing.expect(rsp.battle_info == null);
        try std.testing.expect(state.battle == null);
        try std.testing.expect(state.active.?.preparation_ready);
    }
    state.active.?.roles[0].pos_index = 1;
    var zero_damage_ids: [2]u32 = undefined;
    var added_roles: usize = 0;
    for ([_]u32{ 1013, 1401 }) |role_id| {
        _ = try state.addRole(role_id, 1);
        state.active.?.roles[state.active.?.role_count - 1].pos_index = @intCast(added_roles + 2);
        zero_damage_ids[added_roles] = role_id;
        added_roles += 1;
    }
    try std.testing.expectEqual(zero_damage_ids.len, added_roles);
    try state.active.?.augments.appendSlice(&.{ 103201, 103202, 202801, 202901, 203001 });
    state.active.?.initial.player.max_hp = 100;
    state.active.?.hp = 90;
    state.active.?.exp = config.progression.?.level(3).?.exp_to_next - 1;
    // Imported reference configuration fills missing Orb roots; contents must
    // freeze on issuance and survive the same real Session save/replay path.
    const adopted_orb = try state.spawnOrb(config.*, 206);
    const adopted_role = state.active.?.orbs.items[state.active.?.orbs.items.len - 1].reward.role_id;
    const adopted_definition = for (config.rewards.?.roles.items) |row| {
        if (row.role_id == adopted_role) break row;
    } else return error.MissingAdoptedRole;
    try std.testing.expectEqual(@as(u32, 3), adopted_definition.rarity);
    for ([_]u32{ 100, 200, 300, 400, 121012, 190291, 102, 103, 199, 203, 204, 205, 206, 207, 208, 305, 120031, 190271, 190272, 190273, 190274, 190275, 190281, 190282, 190283, 190284, 190285, 190299 }) |id| {
        try std.testing.expect(config.rewards.?.hasOrbRoot(id));
        var reward = try config.rewards.?.resolveOrb(a, std.crypto.random, id);
        defer reward.deinit();
        if (id == 199) try std.testing.expectEqual(@as(u32, 2), reward.gold);
        if (id == 120031) try std.testing.expectEqual(@as(u32, 99998), reward.item_id);
    }
    try std.testing.expect(config.rewards.?.hasOrbRoot(121009));
    try std.testing.expect(config.rewards.?.hasOrbRoot(121010));
    const opening_orbs = state.active.?.orbs.items.len;
    const entered_at = SessionTest.messageCount(&kcp);
    try SessionTest.request(&session, 8722, &.{});
    var entered = try SessionTest.response(TestWire.EnterBattleStageScRsp, &kcp, entered_at + 1, 8719, a);
    try std.testing.expectEqual(opening_orbs + 9, state.active.?.orbs.items.len);
    defer entered.deinit();
    try std.testing.expectEqual(@as(u32, 0), entered.retcode);
    const battle = entered.battle_info orelse return error.MissingBattleInfo;
    try std.testing.expectEqual(@as(u32, 70000001), battle.stage_id);
    try std.testing.expectEqual(@as(u32, 3701004), battle.battle_avatar_list.items[0].id);
    try std.testing.expectEqual(@as(usize, 3), battle.battle_avatar_list.items.len);
    const grid = battle.grid_fight_data.?;
    try std.testing.expectEqual(@as(usize, 0), grid.lineup.items.len);
    try std.testing.expect(grid.context != null);
    try std.testing.expectEqual(@as(u32, 1004), grid.roles.items[0].avatar_id);
    try std.testing.expectEqual(@as(u32, 2), grid.roles.items[0].star);
    try std.testing.expectEqual(@as(u32, 100), grid.roles.items[0].uid);
    try std.testing.expectEqual(@as(u32, 2000), grid.roles.items[0].equipment.items[0].uid);
    try std.testing.expect(grid.traits.items.len > 0);
    try std.testing.expectEqual(@as(u32, 102), grid.portals.items[0].portal_id);
    try std.testing.expect(!state.active.?.preparation_ready);
    try std.testing.expect((try state.makePendingAction(a)) == null);
    const saved = try a.dupe(u8, state.battle.?.payload);
    defer a.free(saved);
    try expectReplay(a, saved, battle);
    {
        var owned = try scene.copy(a, battle);
        defer owned.deinit();
        try expectReplay(a, saved, owned);
    }
    {
        // Activate the real mode trait and exercise the reconnect battle copy.
        var roles: [3]Traits.Role = undefined;
        var count: usize = 0;
        for (config.shop.?.roles.items) |row| {
            if (std.mem.indexOfScalar(u32, row.traits, 2012) == null) continue;
            roles[count] = .{ .uid = @intCast(count + 1), .role_id = row.role_id, .pos_index = @intCast(count + 1) };
            count += 1;
            if (count == roles.len) break;
        }
        try std.testing.expectEqual(roles.len, count);
        var owned = try scene.copy(a, battle);
        defer owned.deinit();
        Traits.deinitTraits(&owned.grid_fight_data.?.traits);
        owned.grid_fight_data.?.traits = try config.battle_traits.?.build(a, &roles, &.{}, config.activity_module_id);
        try @import("GridFightElation.zig").appendBattle(a, &config.battle_traits.?, state.active.?.elation_state, state.active.?.equipment.items, owned.grid_fight_data.?.traits.items);
        var replay = try scene.copy(a, owned);
        defer replay.deinit();
        const effect = for (replay.grid_fight_data.?.traits.items) |trait| {
            if (trait.team_trait_id == 2012) break trait.effects.items[0];
        } else return error.MissingElationBattleState;
        try std.testing.expectEqual(@as(u32, 20121), effect.effect_id);
        try std.testing.expectEqual(elation_template, effect.get_payload(.elation).?.template_id);
        try std.testing.expectEqual(@as(usize, 0), effect.get_payload(.elation).?.slots.items.len);
        try std.testing.expectEqual(@as(usize, 0), effect.get_payload(.elation).?.equipment.items.len);
    }
    {
        const index = SessionTest.messageCount(&kcp);
        try SessionTest.request(&session, 8722, &.{});
        var replay = try SessionTest.response(TestWire.EnterBattleStageScRsp, &kcp, index, 8719, a);
        defer replay.deinit();
        try expectReplay(a, saved, replay.battle_info.?);
        try std.testing.expectEqual(battle.battle_id + 1, state.next_battle_id);
    }
    session.ordinary_battle.active = true;

    session.ordinary_battle.stage_id = 999;
    {
        const index = SessionTest.messageCount(&kcp);
        try SessionTest.request(&session, 160, &.{});
        var current = try SessionTest.response(scene.GetCurBattleInfoScRsp, &kcp, index, 116, a);
        defer current.deinit();
        try expectReplay(a, saved, current.battle_info.?);
    }
    var result = pve.PVEBattleResultCsReq.init(a);
    defer result.deinit();
    result.battle_id = battle.battle_id + 1;
    result.stage_id = battle.stage_id;
    result.end_status = @enumFromInt(1);
    {
        const bytes = try result.encode(a);
        defer a.free(bytes);
        const index = SessionTest.messageCount(&kcp);
        try SessionTest.request(&session, 134, bytes);
        var rsp = try SessionTest.response(pve.PVEBattleResultScRsp, &kcp, index, 125, a);
        defer rsp.deinit();
        try std.testing.expect(rsp.retcode != 0);
        try std.testing.expect(state.battle.?.result == null);
    }
    // Independent formal-layout fixtures: battle103 and preparation1371 in
    // Update1045. The latter deliberately selects a scalar zero variant.
    const bonus_counter_fixture = [_]u8{ 0x08, 0xaf, 0x4e, 0xba, 0x06, 0x02, 0x08, 0x25 };
    const recovery_counter_fixture = [_]u8{ 0xaa, 0x41, 0x0d, 0x30, 0xeb, 0x07, 0x60, 0x01, 0x72, 0x06, 0x60, 0xaf, 0x4e, 0xd8, 0x55, 0x00 };
    var decoded_bonus = try protocol.client.grid_fight_battle.TraitEffect.decode(&bonus_counter_fixture, a);
    defer decoded_bonus.deinit();
    try std.testing.expectEqual(@as(u32, 10031), decoded_bonus.effect_id);
    try std.testing.expectEqual(@as(u32, 37), decoded_bonus.get_payload(.bonus_counter).?.counter);
    var decoded_recovery = try TestWire.Update.decode(&recovery_counter_fixture, a);
    defer decoded_recovery.deinit();
    try std.testing.expectEqual(@as(u32, 1003), decoded_recovery.get_payload(.trait_effect).?.trait_id);
    try std.testing.expect(decoded_recovery.get_payload(.trait_effect).?.is_recover);
    try std.testing.expectEqual(@as(?u32, 0), decoded_recovery.get_payload(.trait_effect).?.effect.?.get_payload(.counter));
    const Counters = @import("GridFightTraitBonusState.zig");
    const type2 = for (grid.traits.items) |trait| {
        if (trait.team_trait_id != 1003) continue;
        try std.testing.expectEqual(@as(u32, 2), trait.active_layer);
        try std.testing.expectEqual(@as(u32, 10031), trait.effects.items[0].effect_id);
        break trait.effects.items[0].get_payload(.bonus_counter) orelse return error.MissingInitialBonusCounter;
    } else return error.MissingBonusTrait;
    try std.testing.expectEqual(@as(u32, 0), type2.counter);
    try std.testing.expectEqual(@as(usize, 9), type2.reward_plan.items.len);
    var crossed_orbs: usize = 0;
    for (type2.reward_plan.items) |entry| {
        if (entry.key > 37) continue;
        for (entry.value.?.PCMEBEOHJCK.items) |drop| {
            try std.testing.expectEqual(@as(i32, 6), @intFromEnum(drop.EICKOKLIKLL));
            crossed_orbs += drop.BOHLIADLMJN;
        }
    }
    // Bonus23031 is one orb;23032 is three plus one, not one per threshold.
    try std.testing.expectEqual(@as(usize, 5), crossed_orbs);
    // The user's identification recovers the extra white Orb as3Gold.
    const delivered_trait_orbs = crossed_orbs;
    {
        var white = try config.rewards.?.resolveOrb(a, std.crypto.random, 120030);
        defer white.deinit();
        try std.testing.expectEqual(@as(u32, 3), white.gold);
        try std.testing.expect(config.rewards.?.hasOrbRoot(120030));
        for ([_]u32{ 123103, 123105 }) |id| {
            var crystal = try config.rewards.?.resolveOrb(a, std.crypto.random, id);
            defer crystal.deinit();
            // The existing silver combination carries its known Item sibling
            // as well as the recovered choice; golden has only the choice.
            const choice = if (id == 123103) crystal.extra.?.items[0] else crystal.first();
            if (choice.role_id != 0) {
                const cost: u32 = if (id == 123103) 3 else 4;
                const role = for (config.shop.?.roles.items) |row| {
                    if (row.role_id == choice.role_id) break row;
                } else return error.InvalidCrystalRole;
                try std.testing.expectEqual(cost, role.rarity);
                try std.testing.expect(std.mem.indexOfScalar(u32, role.traits, 1012) != null);
            } else try std.testing.expect(choice.gold != 0 or choice.item_id != 0);
        }
    }
    result.battle_id = battle.battle_id;
    result.stt = pve.BattleStatistics.init(a);
    result.stt.?.BBJPDFKAJEB = pve.MGMJOPHJCNL.init(a);
    result.stt.?.BBJPDFKAJEB.?.JIDPMKCLNJJ = 100;
    result.stt.?.BBJPDFKAJEB.?.APLPAIKFCMI = 137;
    try result.stt.?.BBJPDFKAJEB.?.ABHLIFEAGIG.append(.{ .key = .{ .Const = "Portal127_SavedValue01" }, .value = 37 });
    var counter_trait = pve.ADHGIJPHLEB.init(a);
    counter_trait.MJIMFDKFGDE = 1003;
    var counter_effect = pve.OBIMHNFFLEM.init(a);
    counter_effect.ODCKBAEKGJG = 10031;
    try counter_effect.AFNHANNCAMC.append(37);
    // The result map is a report, not authority. An unrelated reported Orb ID
    // must not replace the frozen reward plan or become a grant.
    var reported_plan = pve.CLPENACKJJE.init(a);
    try reported_plan.PCMEBEOHJCK.append(.{ .EICKOKLIKLL = @enumFromInt(6), .HJFJAACGNJF = 999999, .BOHLIADLMJN = 1 });
    try counter_effect.BFEOPMGKICK.append(.{ .key = 6, .value = reported_plan });
    try counter_trait.NBDHLNFOENM.append(counter_effect);
    const counter_row_index = result.stt.?.BBJPDFKAJEB.?.BNJGANLOAFP.items.len;
    try result.stt.?.BBJPDFKAJEB.?.BNJGANLOAFP.append(counter_trait);
    var role_damage = pve.CPNCAPLOIHI.init(a);
    role_damage.PPNELLDGNPC = 1004;
    role_damage.BCLKCLDFMOA = 1234.5;
    try result.stt.?.BBJPDFKAJEB.?.KKAOBDGDCAG.append(role_damage);
    for ([_]u32{ zero_damage_ids[0], zero_damage_ids[1], 999999 }) |id| {
        var zero_damage = pve.CPNCAPLOIHI.init(a);
        zero_damage.PPNELLDGNPC = id;
        try result.stt.?.BBJPDFKAJEB.?.KKAOBDGDCAG.append(zero_damage);
    }
    var trait_damage = pve.ADHGIJPHLEB.init(a);
    trait_damage.MJIMFDKFGDE = grid.traits.items[0].team_trait_id;
    trait_damage.BCLKCLDFMOA = 234.5;
    try result.stt.?.BBJPDFKAJEB.?.BNJGANLOAFP.append(trait_damage);
    try result.stt.?.BBJPDFKAJEB.?.GNMAONIGACH.append(.{ .BGGMKOBGPDA = 100101, .BCLKCLDFMOA = 34.5, .LEOIDKJCJML = 12.5 });
    {
        const bytes = try result.encode(a);
        defer a.free(bytes);
        const index = SessionTest.messageCount(&kcp);
        try SessionTest.request(&session, 134, bytes);
        var rsp = try SessionTest.response(pve.PVEBattleResultScRsp, &kcp, index + 2, 125, a);
        defer rsp.deinit();
        try std.testing.expectEqual(@as(u32, 0), rsp.retcode);
        try std.testing.expectEqual(battle.battle_id, rsp.EEBKDMBJHEC);
        try std.testing.expectEqual(@as(?i32, 1), state.battle.?.result);
        var delta = try SessionTest.response(TestWire.SyncUpdateResultScNotify, &kcp, index + 1, 8711, a);
        defer delta.deinit();
        try std.testing.expectEqual(@as(u32, 18), delta.sources.items[0].source_kind);
        try std.testing.expectEqualSlices(u32, &.{ 1, 1 }, delta.sources.items[0].source_args.items);
        var finished = try SessionTest.response(protocol.client.grid_fight_battle.EndBattleStageNotify, &kcp, index, 8429, a);
        defer finished.deinit();
        try std.testing.expect(finished.statistics != null);
        try std.testing.expectEqual(@as(u32, 2), finished.exp_gain);
        try std.testing.expectEqual(@as(u32, 2), finished.level_change.?.exp_gain);
        try std.testing.expectEqual(@as(usize, 3), finished.statistics.?.roles.items.len);
        try std.testing.expectEqual(@as(u32, 1004), finished.statistics.?.roles.items[0].role_id);
        try std.testing.expectEqual(@as(u32, 2), finished.statistics.?.roles.items[0].star);
        try std.testing.expectEqual(@as(f64, 1234.5), finished.statistics.?.roles.items[0].damage);
        const damage_trait = for (finished.statistics.?.traits.items) |trait| {
            if (trait.trait_id == grid.traits.items[0].team_trait_id) break trait;
        } else return error.MissingDamageTrait;
        try std.testing.expectEqual(grid.traits.items[0].active_layer, damage_trait.layer);
        try std.testing.expectEqual(@as(f64, 234.5), damage_trait.damage);
        try std.testing.expectEqual(@as(u32, 100101), finished.statistics.?.augments.items[0].augment_id);
        try std.testing.expectEqual(@as(f64, 34.5), finished.statistics.?.augments.items[0].damage);
        // No BackToPrepare was sent: the settlement itself must move and queue
        // the next node, shelf and pending action.
        try std.testing.expect(state.battle.?.node_advanced);
        try std.testing.expectEqual(finished.section_id + 1, state.active.?.initial.node.section_id);
        const preparation = delta.sources.items[delta.sources.items.len - 1];
        try std.testing.expectEqual(finished.section_id + 1, preparation.updates.items[0].get_payload(.node).?.section_id);
        try std.testing.expect(preparation.updates.items[1].get_payload(.shop) != null);
        try std.testing.expect(preparation.updates.items[2].get_payload(.pending_action) != null);
        try std.testing.expectEqual(@as(u32, 3), finished.level_change.?.before.?.level);
        try std.testing.expectEqual(@as(u32, 4), finished.level_change.?.after.?.level);
        try std.testing.expectEqual(@as(u32, 3), state.active.?.exp);
        try std.testing.expectEqual(state.active.?.hp, finished.current_hp);
        try std.testing.expectEqual(@as(u32, 100), delta.sources.items[0].updates.items[1].get_payload(.health).?.hp);
        try std.testing.expectEqual(@as(i32, 101), @intFromEnum(finished.hp_changes.items[0].reason));
        try std.testing.expectEqual(@as(i32, 90), finished.hp_changes.items[0].before_hp);
        try std.testing.expectEqual(@as(i32, 92), finished.hp_changes.items[0].after_hp);
        try std.testing.expectEqual(@as(i32, 102), @intFromEnum(finished.hp_changes.items[1].reason));
        try std.testing.expectEqual(@as(i32, 100), finished.hp_changes.items[1].after_hp);
        var stats_sources: usize = 0;
        for (delta.sources.items) |reward_source| {
            if (reward_source.source_kind != 10 or reward_source.source_args.items.len != 1) continue;
            const id = reward_source.source_args.items[0];
            if (id == 103201 or id == 103202) {
                try std.testing.expect(reward_source.updates.items[0].get_payload(.experience) != null);
                stats_sources += 1;
            } else if (id == 202801) {
                try std.testing.expectEqual(@as(u32, 4), reward_source.updates.items[0].get_payload(.gold_total).? - delta.sources.items[0].updates.items[0].get_payload(.gold_total).?);
                stats_sources += 1;
            }
        }
        try std.testing.expectEqual(@as(usize, 3), stats_sources);
        try std.testing.expectEqual(@as(usize, 1), state.active.?.trait_bonus_counters.items.len);
        try std.testing.expectEqual(@as(u32, 37), state.active.?.trait_bonus_counters.items[0].counter);
        var saw_counter_update = false;
        for (delta.sources.items[0].updates.items) |update| if (update.get_payload(.trait_effect)) |value| {
            if (value.trait_id != 1003) continue;
            saw_counter_update = true;
            try std.testing.expect(!value.is_recover);
            try std.testing.expectEqual(@as(?u32, 37), value.effect.?.get_payload(.counter));
        };
        try std.testing.expect(saw_counter_update);
        try std.testing.expectEqual(@as(usize, 1), state.active.?.global_values.items.len);
        try std.testing.expectEqualStrings("Portal127_SavedValue01", state.active.?.global_values.items[0].key);
        try std.testing.expectEqual(@as(u32, 37), state.active.?.global_values.items[0].value);
        var preparation_snapshot = (try state.makeInfo(a, config.activity_module_id)).?;
        defer preparation_snapshot.deinit();
        const preparation_bytes = try preparation_snapshot.encode(a);
        defer a.free(preparation_bytes);
        var decoded_preparation = try TestWire.SessionInfo.decode(preparation_bytes, a);
        defer decoded_preparation.deinit();
        const prepared_values = decoded_preparation.components.items[2].get_payload(.context_value).?.global_values.items;
        try std.testing.expectEqual(@as(usize, 1), prepared_values.len);
        try std.testing.expectEqualStrings("Portal127_SavedValue01", prepared_values[0].key.getSlice());
        try std.testing.expectEqual(@as(u32, 37), prepared_values[0].value);
        const prepared_traits = decoded_preparation.components.items[9].get_payload(.traits).?.traits.items;
        var saw_prepared_elation = false;
        for (prepared_traits) |trait| {
            if (trait.trait_id != 2012) continue;
            saw_prepared_elation = true;
            const elation = trait.effects.items[0].get_payload(.elation).?;
            try std.testing.expectEqual(elation_template, elation.template_id);
            try std.testing.expectEqual(@as(usize, 0), elation.slots.items.len);
            try std.testing.expectEqual(@as(usize, 0), elation.properties.items.len);
        }
        try std.testing.expect(saw_prepared_elation);
        var saw_prepared_counter = false;
        for (prepared_traits) |trait| {
            if (trait.trait_id != 1003) continue;
            saw_prepared_counter = true;
            try std.testing.expectEqual(@as(?u32, 37), trait.effects.items[0].get_payload(.counter));
        }
        try std.testing.expect(saw_prepared_counter);
        const settled = state.active.?;
        try std.testing.expectEqual(opening_orbs + 11 + delivered_trait_orbs, settled.orbs.items.len);
        var trait_groups: usize = 0;
        for (delta.sources.items) |reward_source| {
            if (reward_source.source_kind != 5) continue;
            trait_groups += 1;
            try std.testing.expectEqualSlices(u32, &.{ 1003, 10031 }, reward_source.source_args.items);
            try std.testing.expectEqual(delivered_trait_orbs, reward_source.updates.items.len);
            for (reward_source.updates.items) |update| try std.testing.expect(update.get_payload(.add_orb) != null and update.get_payload(.add_orb).?.orb_id != 999999);
        }
        try std.testing.expectEqual(@as(usize, 1), trait_groups);
        for (state.active.?.trait_bonus_plans.items) |plan| {
            if (plan.trait_id != 1003 or plan.threshold != 24) continue;
            try std.testing.expect(plan.claimed and !plan.pending);
            try std.testing.expectEqual(@as(u32, 4), plan.delivered_orbs);
        }
        const plan_snapshot = try std.json.stringifyAlloc(a, state.active.?.trait_bonus_plans.items, .{});
        defer a.free(plan_snapshot);
        const duplicate_at = SessionTest.messageCount(&kcp);
        try SessionTest.request(&session, 134, bytes);
        try std.testing.expectEqual(duplicate_at + 3, SessionTest.messageCount(&kcp));
        var receipt = try SessionTest.response(protocol.client.grid_fight_battle.EndBattleStageNotify, &kcp, duplicate_at, 8429, a);
        defer receipt.deinit();
        const expected_receipt = try finished.encode(a);
        defer a.free(expected_receipt);
        const replayed_receipt = try receipt.encode(a);
        defer a.free(replayed_receipt);
        try std.testing.expectEqualSlices(u8, expected_receipt, replayed_receipt);
        // Reproduce restart both with the new receipt and the user's old save
        // that retained result1 but no notification bytes. Neither may reward
        // the replay again, and both must resend a usable settlement chain.
        for ([_]bool{ false, true }) |legacy| {
            if (legacy) {
                state.battle.?.allocator.free(state.battle.?.result_notice.?);
                state.battle.?.result_notice = null;
                state.battle.?.node_advanced = false;
                state.active.?.initial.node.chapter_id = finished.chapter_id;
                state.active.?.initial.node.section_id = finished.section_id;
                state.active.?.initial.node.stage_id = battle.stage_id;
                state.active.?.action_base -= 4;
            }
            const save = try @import("GridFightSave.zig").encode(a, state, &session.grid_fight_formations, config.*);
            defer a.free(save);
            try @import("GridFightSave.zig").decode(a, save, state, &session.grid_fight_formations, config.*);
            const recovered_plans = try std.json.stringifyAlloc(a, state.active.?.trait_bonus_plans.items, .{});
            defer a.free(recovered_plans);
            try std.testing.expectEqualStrings(plan_snapshot, recovered_plans);
            try std.testing.expectEqual(elation_template, state.active.?.elation_state.template_id);
            const recovered_role = for (state.active.?.orbs.items) |orb| {
                if (orb.uid == adopted_orb.uid) break orb.reward.role_id;
            } else return error.MissingAdoptedOrb;
            try std.testing.expectEqual(adopted_role, recovered_role);
            const restarted_at = SessionTest.messageCount(&kcp);
            try SessionTest.request(&session, 134, bytes);
            try std.testing.expectEqual(restarted_at + 3, SessionTest.messageCount(&kcp));
            var restored = try SessionTest.response(protocol.client.grid_fight_battle.EndBattleStageNotify, &kcp, restarted_at, 8429, a);
            defer restored.deinit();
            try std.testing.expectEqual(@as(u32, 100), restored.progress_percent);
            try std.testing.expectEqual(settled.hp, restored.current_hp);
            try std.testing.expect(state.battle.?.node_advanced);
            try std.testing.expectEqual(finished.section_id + 1, state.active.?.initial.node.section_id);
            try std.testing.expect(restored.statistics != null and restored.level_change != null);
            try std.testing.expectEqual(@as(usize, 3), restored.statistics.?.roles.items.len);
            try std.testing.expectEqual(@as(f64, 1234.5), restored.statistics.?.roles.items[0].damage);
            try std.testing.expectEqual(finished.statistics.?.traits.items.len, restored.statistics.?.traits.items.len);
            try std.testing.expectEqual(@as(usize, 1), restored.statistics.?.augments.items.len);
            var synced = try SessionTest.response(TestWire.SyncUpdateResultScNotify, &kcp, restarted_at + 1, 8711, a);
            defer synced.deinit();
            try std.testing.expectEqual(@as(u32, 18), synced.sources.items[0].source_kind);
            try std.testing.expectEqual(settled.gold, synced.sources.items[0].updates.items[0].get_payload(.gold_total).?);
            var ack = try SessionTest.response(pve.PVEBattleResultScRsp, &kcp, restarted_at + 2, 125, a);
            defer ack.deinit();
            try std.testing.expectEqual(@as(u32, 0), ack.retcode);
            try std.testing.expectEqual(settled.gold, state.active.?.gold);
            try std.testing.expectEqual(@as(u32, 37), state.active.?.trait_bonus_counters.items[0].counter);
            var saw_recovered_counter = false;
            for (synced.sources.items[0].updates.items) |update| if (update.get_payload(.trait_effect)) |value| {
                if (value.trait_id != 1003) continue;
                saw_recovered_counter = true;
                try std.testing.expect(value.is_recover);
                try std.testing.expectEqual(@as(?u32, 37), value.effect.?.get_payload(.counter));
            };
            try std.testing.expect(saw_recovered_counter);
            try std.testing.expectEqual(@as(u32, 37), state.active.?.global_values.items[0].value);
            try std.testing.expectEqualStrings("Portal127_SavedValue01", state.active.?.global_values.items[0].key);
            try std.testing.expectEqual(settled.hp, state.active.?.hp);
            try std.testing.expectEqual(settled.orbs.items.len, state.active.?.orbs.items.len);
        }
        try std.testing.expectEqual(settled.exp, state.active.?.exp);
        try std.testing.expectEqual(settled.gold, state.active.?.gold);
        try std.testing.expectEqual(settled.orbs.items.len, state.active.?.orbs.items.len);
        try std.testing.expect(session.ordinary_battle.active);
        try std.testing.expectEqual(@as(?u32, 999), session.ordinary_battle.stage_id);
    }
    const previous_node = state.active.?.initial.node;
    const previous_gold = state.active.?.gold;
    for (0..2) |_| {
        const index = SessionTest.messageCount(&kcp);
        try SessionTest.request(&session, 8619, &.{});
        var rsp = try SessionTest.response(TestWire.BackToPrepareScRsp, &kcp, index, 8526, a);
        defer rsp.deinit();
        try std.testing.expectEqual(@as(u32, 0), rsp.retcode);
        try std.testing.expect(state.battle.?.node_advanced);
        if (!state.active.?.preparation_ready) {
            const base = state.active.?.action_base;
            try state.handleStage(.{ .action_id = base + 3, .payload = .{ .round_begin = .{} } });
            try state.handleStage(.{ .action_id = base + 4, .payload = .{ .return_preparation = .{} } });
        }
        try std.testing.expectEqual(previous_node.section_id, state.active.?.initial.node.section_id);
        try std.testing.expectEqual(previous_gold, state.active.?.gold);
    }
    state.active.?.initial.node.section_id = 9; // Authored normal Boss node.
    const next_at = SessionTest.messageCount(&kcp);
    try SessionTest.request(&session, 8722, &.{});
    var next = try SessionTest.response(TestWire.EnterBattleStageScRsp, &kcp, next_at + 1, 8719, a);
    defer next.deinit();
    try std.testing.expectEqual(@as(u32, 0), next.retcode);
    try std.testing.expectEqual(battle.battle_id + 1, next.battle_info.?.battle_id);
    const next_traits = next.battle_info.?.grid_fight_data.?.traits.items;
    var saw_next_counter = false;
    for (next_traits) |trait| {
        if (trait.team_trait_id != 1003) continue;
        saw_next_counter = true;
        try std.testing.expectEqual(@as(u32, 37), trait.effects.items[0].get_payload(.bonus_counter).?.counter);
        const next_plan = trait.effects.items[0].get_payload(.bonus_counter).?.reward_plan.items;
        try std.testing.expectEqual(type2.reward_plan.items.len, next_plan.len);
        for (type2.reward_plan.items, next_plan) |original, continued| {
            try std.testing.expectEqual(original.key, continued.key);
            const expected = try original.value.?.encode(a);
            defer a.free(expected);
            const actual = try continued.value.?.encode(a);
            defer a.free(actual);
            try std.testing.expectEqualSlices(u8, expected, actual);
        }
    }
    try std.testing.expect(saw_next_counter);
    // An omitted effect is not a clear; inactive traits are omitted by native.
    for (result.stt.?.BBJPDFKAJEB.?.BNJGANLOAFP.items[counter_row_index].NBDHLNFOENM.items) |*effect| effect.deinit();
    result.stt.?.BBJPDFKAJEB.?.BNJGANLOAFP.items[counter_row_index].NBDHLNFOENM.clearRetainingCapacity();
    const returned_values = next.battle_info.?.grid_fight_data.?.ABHLIFEAGIG.items;
    try std.testing.expectEqual(@as(usize, 1), returned_values.len);
    try std.testing.expectEqualStrings("Portal127_SavedValue01", returned_values[0].key.getSlice());
    try std.testing.expectEqual(@as(u32, 37), returned_values[0].value);
    result.stt.?.BBJPDFKAJEB.?.ABHLIFEAGIG.clearRetainingCapacity();
    try result.stt.?.BBJPDFKAJEB.?.ABHLIFEAGIG.append(.{ .key = .{ .Const = "Augment203001_SavedValue01" }, .value = 1 });
    result.battle_id = next.battle_info.?.battle_id;
    result.stage_id = next.battle_info.?.stage_id;
    result.end_status = @enumFromInt(2);
    result.stt.?.BBJPDFKAJEB.?.JIDPMKCLNJJ = 50;
    result.stt.?.BBJPDFKAJEB.?.APLPAIKFCMI = 0;
    result.stt.?.BBJPDFKAJEB.?.CMLKDIBPICE = 33;
    result.stt.?.BBJPDFKAJEB.?.CCENLJNFIAH = 15; // Boss rule:10+10*(1-0.5).
    const loss_bytes = try result.encode(a);
    defer a.free(loss_bytes);
    const loss_at = SessionTest.messageCount(&kcp);
    try SessionTest.request(&session, 134, loss_bytes);
    var lost = try SessionTest.response(protocol.client.grid_fight_battle.EndBattleStageNotify, &kcp, loss_at, 8429, a);
    defer lost.deinit();
    try std.testing.expectEqual(@as(u32, 85), state.active.?.hp);
    try std.testing.expectEqual(@as(u32, 85), lost.current_hp);
    try std.testing.expectEqual(@as(u32, 50), lost.progress_percent);
    try std.testing.expect(!lost.is_perfect_finish);
    try std.testing.expectEqual(@as(usize, 2), lost.hp_changes.items.len);
    try std.testing.expectEqual(@as(i32, 1), lost.hp_changes.items[0].reason);
    try std.testing.expectEqual(@as(i32, 2), lost.hp_changes.items[1].reason);
    try std.testing.expectEqual(@as(usize, 1), state.active.?.global_values.items.len);
    try std.testing.expectEqualStrings("Augment203001_SavedValue01", state.active.?.global_values.items[0].key);
    var loss_delta = try SessionTest.response(TestWire.SyncUpdateResultScNotify, &kcp, loss_at + 1, 8711, a);
    defer loss_delta.deinit();
    var threshold_paid = false;
    for (loss_delta.sources.items) |reward_source| {
        if (reward_source.source_kind != 10 or reward_source.source_args.items.len != 1 or reward_source.source_args.items[0] != 203001) continue;
        threshold_paid = true;
        try std.testing.expectEqual(@as(u32, 30), reward_source.updates.items[0].get_payload(.gold_total).? - loss_delta.sources.items[0].updates.items[0].get_payload(.gold_total).?);
    }
    try std.testing.expect(threshold_paid);
    const paid_gold = state.active.?.gold;
    try SessionTest.request(&session, 134, loss_bytes);
    try std.testing.expectEqual(paid_gold, state.active.?.gold);
    var repeated_effects = TestWire.SyncUpdateResultScNotify.init(a);
    defer repeated_effects.deinit();
    _ = try state.applyEffects(a, config.*, .battle_end, null, &repeated_effects);
    try std.testing.expectEqual(paid_gold, state.active.?.gold);
    var cleared_preparation = (try state.makeInfo(a, config.activity_module_id)).?;
    defer cleared_preparation.deinit();
    try std.testing.expectEqual(@as(usize, 1), cleared_preparation.components.items[2].get_payload(.context_value).?.global_values.items.len);
    try std.testing.expectEqualStrings("Augment203001_SavedValue01", cleared_preparation.components.items[2].get_payload(.context_value).?.global_values.items[0].key.getSlice());
    try std.testing.expectEqualStrings("Portal127_SavedValue01", returned_values[0].key.getSlice());
    try std.testing.expectEqual(@as(u32, 37), state.active.?.trait_bonus_counters.items[0].counter);
    // Presence of a scalar zero, unlike omission, replaces the saved value.
    var explicit_zero = pve.OBIMHNFFLEM.init(a);
    explicit_zero.ODCKBAEKGJG = 10031;
    try explicit_zero.AFNHANNCAMC.append(0);
    try result.stt.?.BBJPDFKAJEB.?.BNJGANLOAFP.items[counter_row_index].NBDHLNFOENM.append(explicit_zero);
    try Counters.capture(&state.active.?.trait_bonus_counters, &config.battle_traits.?, result.stt.?.BBJPDFKAJEB.?.BNJGANLOAFP.items);
    try std.testing.expectEqual(@as(u32, 0), state.active.?.trait_bonus_counters.items[0].counter);
    // Exercise the actual pickup path for the high-value bundles. Force each
    // configured branch instead of hoping rare role/forge/EXP cases are drawn.
    for ([_]u32{ 121009, 121011, 122006, 122007 }) |orb_id| {
        const variants = for (config.rewards.?.orb_overrides.?.value.rows) |row| {
            if (row.OrbId == orb_id) break @constCast(row.variants);
        } else return error.MissingHighValueOrb;
        const weights = try a.alloc(u32, variants.len);
        defer a.free(weights);
        for (variants, weights) |variant, *weight| weight.* = variant.weight;
        defer for (variants, weights) |*variant, weight| {
            variant.weight = weight;
        };
        for (variants, 0..) |_, index| {
            // Ordinary color branches are already exercised above. Here only
            // force the two new special garbage-bag branches.
            if ((orb_id == 122006 or orb_id == 122007) and index + 1 != variants.len) continue;
            for (variants) |*variant| variant.weight = 0;
            variants[index].weight = 1;
            var previous = try state.snapshotActive();
            defer @import("GridFightState.zig").discardActive(&previous);
            const before = state.active.?;
            const orb = try state.spawnOrb(config.*, orb_id);
            const prepared = state.active.?.orbs.items[state.active.?.orbs.items.len - 1].reward;
            if (orb_id == 121011 and index == 0) try std.testing.expect(prepared.gold >= 42 and prepared.gold <= 60);
            if (orb_id == 121011 and index == 1) try std.testing.expect(prepared.refreshes >= 20 and prepared.refreshes <= 40);
            if (orb_id == 121011 and (index == 2 or index == 3)) try std.testing.expectEqual(@as(u32, 3), prepared.role_star);
            if (orb_id == 121011 and index == 4) try std.testing.expectEqual(@as(u32, 2), prepared.role_star);
            if (orb_id == 121011 and index == 5) try std.testing.expectEqual(@as(u32, 35030203), prepared.item_id);
            if (orb_id == 122006) try std.testing.expectEqual(@as(u32, 352101), prepared.item_id);
            if (orb_id == 122007) try std.testing.expectEqual(@as(u32, 352201), prepared.item_id);
            var picked = (try state.collectOrb(a, config.*, orb.uid)).?;
            defer picked.deinit();
            try std.testing.expectEqual(before.orbs.items.len, state.active.?.orbs.items.len);
            if (orb_id == 121011 and index == 0) try std.testing.expectEqual(before.gold + prepared.gold, state.active.?.gold);
            if (orb_id == 121011 and index == 1) try std.testing.expectEqual(before.shop_free_refreshes + prepared.refreshes, state.active.?.shop_free_refreshes);
            if (orb_id == 121011 and index == 5) try std.testing.expectEqual(before.equipment.items.len + 4, state.active.?.equipment.items.len);
            if (orb_id == 121011 and index == 6) try std.testing.expectEqual(before.level + 1, state.active.?.level);
            if (orb_id == 122006 or orb_id == 122007) {
                try std.testing.expectEqual(before.equipment.items.len + 1, state.active.?.equipment.items.len);
                try std.testing.expectEqual(prepared.item_id, state.active.?.equipment.items[state.active.?.equipment.items.len - 1].info.item_id);
            }
            state.restoreActive(&previous);
        }
    }
    // Strategy acquisition pays Holiday immediately; Rainbow waits for the
    // first completed battle reward and cannot be paid by later repeats.
    for ([_]u32{ 301201, 301202, 302701 }) |id| {
        var previous = try state.snapshotActive();
        defer @import("GridFightState.zig").discardActive(&previous);
        var notice = TestWire.SyncUpdateResultScNotify.init(a);
        defer notice.deinit();
        const count = state.active.?.orbs.items.len;
        _ = try state.acquireOwnedAugment(a, config.*, id, true, &notice);
        if (id == 302701) {
            try std.testing.expectEqual(count + 1, state.active.?.orbs.items.len);
            _ = try state.acquireOwnedAugment(a, config.*, id, true, &notice);
        } else {
            try std.testing.expectEqual(count, state.active.?.orbs.items.len);
            _ = try state.applyEffects(a, config.*, .battle_end, .augment, &notice);
            try std.testing.expectEqual(count + 1, state.active.?.orbs.items.len);
            _ = try state.applyEffects(a, config.*, .battle_end, .augment, &notice);
        }
        try std.testing.expectEqual(count + 1, state.active.?.orbs.items.len);
        state.restoreActive(&previous);
    }
    // Real trait request route: a Basic material creates one owned Aha item,
    // publishes its inventory before the slot delta, and persists across restart.
    {
        const Elation = protocol.client.grid_fight_elation;
        state.clearBattle();
        state.active.?.elation_state = .{ .template_id = 1 }; // Three350201 bases.
        state.active.?.role_count = 0;
        for (config.shop.?.roles.items) |row| {
            if (std.mem.indexOfScalar(u32, row.traits, 2012) == null) continue;
            const i = state.active.?.role_count;
            state.active.?.roles[i] = .{ .uid = @intCast(900 + i), .role_id = row.role_id, .star = 1, .pos_index = @intCast(1 + i) };
            state.active.?.role_count += 1;
            if (state.active.?.role_count == 3) break;
        }
        const material = try state.addEquipment(350202, 0);
        const count = state.active.?.equipment.items.len;
        const input = Elation.TraitUpdateCsReq{ .trait_id = 2012, .effect_id = 20121, .payload = .{ .composite = .{ .equipment_uid = material.uid } } };
        const encoded = try input.encode(a);
        defer a.free(encoded);
        const index = SessionTest.messageCount(&kcp);
        try SessionTest.request(&session, 8762, encoded);
        var delta = try SessionTest.response(TestWire.SyncUpdateResultScNotify, &kcp, index, 8711, a);
        defer delta.deinit();
        var reply = try SessionTest.response(Elation.TraitUpdateScRsp, &kcp, index + 1, 8485, a);
        defer reply.deinit();
        try std.testing.expectEqual(@as(u32, 0), reply.retcode);
        try std.testing.expectEqual(count, state.active.?.equipment.items.len);
        const slot = state.active.?.elation_state.slots[0];
        try std.testing.expectEqual(@as(u32, 35030102), slot.recipe_item_id);
        try std.testing.expectEqual(material.uid, delta.sources.items[0].updates.items[0].get_payload(.remove_items).?.equipment.items[0].uid);
        const created = delta.sources.items[0].updates.items[1].get_payload(.items).?.equipment.items[0];
        try std.testing.expectEqual(@as(u32, 6), created.source_type);
        try std.testing.expectEqual(slot.equipment_uid, created.uid);
        const update = delta.sources.items[0].updates.items[2].get_payload(.trait_effect).?;
        try std.testing.expectEqual(slot.equipment_uid, update.effect.?.get_payload(.elation).?.slots.items[0].equipment_uid);
        const duplicate_index = SessionTest.messageCount(&kcp);
        try SessionTest.request(&session, 8762, encoded);
        var duplicate = try SessionTest.response(Elation.TraitUpdateScRsp, &kcp, duplicate_index, 8485, a);
        defer duplicate.deinit();
        try std.testing.expect(duplicate.retcode != 0);
        try std.testing.expectEqual(count, state.active.?.equipment.items.len);
        // Neither Elation crafting nor the separate Pinacony role-choice branch may
        // consume a Trash item or manufacture persistent stat bonuses.
        for ([_]u32{ 352101, 352201 }, 0..) |bag_id, bag_index| {
            const bag = try state.addEquipment(bag_id, 0);
            const unsupported = Elation.TraitUpdateCsReq{
                .trait_id = 2012,
                .effect_id = 20121,
                .payload = if (bag_index == 0)
                    .{ .composite = .{ .equipment_uid = bag.uid } }
                else
                    .{ .pinacony = .{ .role_uid = bag.uid } },
            };
            const unsupported_bytes = try unsupported.encode(a);
            defer a.free(unsupported_bytes);
            const at = SessionTest.messageCount(&kcp);
            try SessionTest.request(&session, 8762, unsupported_bytes);
            var rejected = try SessionTest.response(Elation.TraitUpdateScRsp, &kcp, at, 8485, a);
            defer rejected.deinit();
            try std.testing.expect(rejected.retcode != 0);
            try std.testing.expectEqual(count + bag_index + 1, state.active.?.equipment.items.len);
            try std.testing.expectEqual(bag.uid, state.active.?.equipment.items[state.active.?.equipment.items.len - 1].info.uid);
        }
        const retained_count = state.active.?.equipment.items.len;
        // Upgrade saves written by the withdrawn implementation without
        // restoring its invented stat bonuses into preparation or battle.
        state.active.?.elation_state.additional_properties = .{330} ** 6;
        const save = try @import("GridFightSave.zig").encode(a, state, &session.grid_fight_formations, config.*);
        defer a.free(save);
        try @import("GridFightSave.zig").decode(a, save, state, &session.grid_fight_formations, config.*);
        try std.testing.expectEqual(slot, state.active.?.elation_state.slots[0]);
        for (state.active.?.elation_state.additional_properties) |value| try std.testing.expectEqual(@as(u32, 0), value);
        var prepared = (try state.makeInfo(a, config.activity_module_id)).?;
        defer prepared.deinit();
        const prep_elation = for (prepared.components.items[9].get_payload(.traits).?.traits.items) |entry| {
            if (entry.trait_id == 2012) break entry.effects.items[0].get_payload(.elation).?;
        } else return error.MissingElationPreparationState;
        try std.testing.expectEqual(@as(usize, 0), prep_elation.properties.items.len);
        var replay = try scene.copy(a, battle);
        defer replay.deinit();
        Traits.deinitTraits(&replay.grid_fight_data.?.traits);
        replay.grid_fight_data.?.traits = std.ArrayList(protocol.client.grid_fight_battle.TeamTrait).init(a);
        var trait = protocol.client.grid_fight_battle.TeamTrait.init(a);
        trait.team_trait_id = 2012;
        trait.active_layer = 3;
        try replay.grid_fight_data.?.traits.append(trait);
        try @import("GridFightElation.zig").appendBattle(a, &config.battle_traits.?, state.active.?.elation_state, state.active.?.equipment.items, replay.grid_fight_data.?.traits.items);
        var owned = try scene.copy(a, replay);
        defer owned.deinit();
        const effective = owned.grid_fight_data.?.traits.items[0].effects.items[0].get_payload(.elation).?;
        try std.testing.expectEqual(@as(usize, 1), effective.equipment.items.len);
        try std.testing.expectEqual(@as(usize, 0), effective.properties.items.len);
        try std.testing.expectEqual(slot.equipment_uid, effective.equipment.items[0].uid);
        try std.testing.expectEqual(@as(i32, 0), effective.equipment.items[0].source_type);
        // Losing the activation tier keeps the recipe, but cannot leave Aha's
        // previously crafted equipment active in battle.
        const inactive = &replay.grid_fight_data.?.traits.items[0];
        for (inactive.effects.items) |effect| effect.deinit();
        inactive.effects.clearRetainingCapacity();
        inactive.active_layer = 0;
        try @import("GridFightElation.zig").appendBattle(a, &config.battle_traits.?, state.active.?.elation_state, state.active.?.equipment.items, replay.grid_fight_data.?.traits.items);
        try std.testing.expectEqual(@as(usize, 0), inactive.effects.items[0].get_payload(.elation).?.equipment.items.len);
        try std.testing.expectEqual(@as(usize, 1), inactive.effects.items[0].get_payload(.elation).?.slots.items.len);
        // A normal seventh trait contribution upgrades held Aha equipment;
        // new composites at that tier are Radiant too, with stable recipe UIDs.
        state.active.?.role_count = 0;
        state.active.?.role_max_num = 7;
        // Explicit distinct identities keep this seven-member setup independent
        // of pool ordering and later alternate/hidden role rows.
        for ([_]u32{ 8007, 1501, 1502, 1505, 1001, 1003, 1004 }, 0..) |role_id, i| {
            state.active.?.roles[i] = .{ .uid = @intCast(900 + i), .role_id = role_id, .star = 1, .pos_index = @intCast(1 + i) };
            state.active.?.role_count += 1;
        }
        for (0..2) |i| {
            _ = try state.addEquipment(35052012, 1);
            state.active.?.equipment.items[state.active.?.equipment.items.len - 1].role_uid = @intCast(904 + i);
        }
        const seventh = try state.addEquipment(35052012, 1);
        const dress = TestWire.EquipDressCsReq{ .role_uid = 906, .equipment_uid = seventh.uid, .dress_mode = @enumFromInt(1) };
        const dress_bytes = try dress.encode(a);
        defer a.free(dress_bytes);
        const dressed_at = SessionTest.messageCount(&kcp);
        try SessionTest.request(&session, 8655, dress_bytes);
        var dressed = try SessionTest.response(TestWire.EquipDressScRsp, &kcp, dressed_at, 8790, a);
        defer dressed.deinit();
        try std.testing.expectEqual(@as(u32, 0), dressed.retcode);
        var tier_delta = try SessionTest.response(TestWire.SyncUpdateResultScNotify, &kcp, dressed_at + 1, 8711, a);
        defer tier_delta.deinit();
        var saw_radiant = false;
        for (tier_delta.sources.items) |source| for (source.updates.items) |tier_update| {
            if (tier_update.get_payload(.items)) |items| for (items.equipment.items) |item| {
                if (item.uid != slot.equipment_uid) continue;
                try std.testing.expectEqual(@as(u32, 35040102), item.item_id);
                saw_radiant = true;
            };
        };
        try std.testing.expect(saw_radiant);
        try std.testing.expectEqual(slot, state.active.?.elation_state.slots[0]);
        const second_material = try state.addEquipment(350201, 0);
        const second_input = Elation.TraitUpdateCsReq{ .trait_id = 2012, .effect_id = 20121, .payload = .{ .composite = .{ .equipment_uid = second_material.uid } } };
        const second_bytes = try second_input.encode(a);
        defer a.free(second_bytes);
        const second_at = SessionTest.messageCount(&kcp);
        try SessionTest.request(&session, 8762, second_bytes);
        var second_delta = try SessionTest.response(TestWire.SyncUpdateResultScNotify, &kcp, second_at, 8711, a);
        defer second_delta.deinit();
        try std.testing.expectEqual(@as(u32, 35040101), second_delta.sources.items[0].updates.items[1].get_payload(.items).?.equipment.items[0].item_id);
        try std.testing.expectEqual(@as(u32, 35030101), state.active.?.elation_state.slots[1].recipe_item_id);
        const tier_save = try @import("GridFightSave.zig").encode(a, state, &session.grid_fight_formations, config.*);
        defer a.free(tier_save);
        try @import("GridFightSave.zig").decode(a, tier_save, state, &session.grid_fight_formations, config.*);
        const held = for (state.active.?.equipment.items) |item| {
            if (item.info.uid == slot.equipment_uid) break item.info;
        } else return error.MissingElationEquipment;
        try std.testing.expectEqual(@as(u32, 35040102), held.item_id);
        // Moving an Emblem carrier to bench removes the seventh contribution.
        var move = TestWire.UpdatePosCsReq.init(a);
        defer move.deinit();
        try move.positions.append(.{ .uid = 906, .pos_index = 14 });
        const move_bytes = try move.encode(a);
        defer a.free(move_bytes);
        const move_at = SessionTest.messageCount(&kcp);
        try SessionTest.request(&session, 8743, move_bytes);
        var moved = try SessionTest.response(TestWire.UpdatePosScRsp, &kcp, move_at, 8543, a);
        defer moved.deinit();
        try std.testing.expectEqual(@as(u32, 0), moved.retcode);
        for (state.active.?.equipment.items) |item| {
            if (item.info.uid == slot.equipment_uid) try std.testing.expectEqual(@as(u32, 35030102), item.info.item_id);
        }
        var stable = TestWire.SyncUpdateResultScNotify.init(a);
        defer stable.deinit();
        try std.testing.expect(!try @import("GridFightElation.zig").synchronizeEquipment(state, a, config.activity_module_id, &stable));
        try std.testing.expectEqual(@as(usize, 0), stable.sources.items.len);
        //211301 uses the native pending-template flow, preserving its candidates
        // through restart and returning only the player's contributed Basic.
        var acquired = TestWire.SyncUpdateResultScNotify.init(a);
        defer acquired.deinit();
        _ = try state.acquireOwnedAugment(a, config.*, 211301, true, &acquired);
        var boxes: usize = 0;
        for (acquired.sources.items) |source| for (source.updates.items) |acquired_update| {
            if (acquired_update.get_payload(.add_forge) != null) boxes += 1;
        };
        try std.testing.expectEqual(@as(usize, 1), boxes);
        var choice = (try state.makePendingAction(a)).?;
        defer choice.deinit();
        const offered = choice.get_payload(.elation_template_selection).?;
        try std.testing.expectEqualSlices(u32, &.{ 1, 68, 135, 202 }, offered.template_ids.items);
        try std.testing.expectEqual(@as(u32, 400), state.active.?.elation_state.extra_damage_ratio);
        const choosing_save = try @import("GridFightSave.zig").encode(a, state, &session.grid_fight_formations, config.*);
        defer a.free(choosing_save);
        try @import("GridFightSave.zig").decode(a, choosing_save, state, &session.grid_fight_formations, config.*);
        var resumed_choice = (try state.makePendingAction(a)).?;
        defer resumed_choice.deinit();
        try std.testing.expectEqualSlices(u32, offered.template_ids.items, resumed_choice.get_payload(.elation_template_selection).?.template_ids.items);
        const select = TestWire.HandlePendingActionCsReq{ .action_id = choice.action_id, .payload = .{ .select_elation_template = .{ .trait_id = 2012, .effect_id = 20121, .template_id = 68 } } };
        const selection_bytes = try select.encode(a);
        defer a.free(selection_bytes);
        const select_at = SessionTest.messageCount(&kcp);
        try SessionTest.request(&session, 8477, selection_bytes);
        var selection_reply = try SessionTest.response(TestWire.HandlePendingActionScRsp, &kcp, select_at, 8757, a);
        defer selection_reply.deinit();
        try std.testing.expectEqual(@as(u32, 0), selection_reply.retcode);
        var replaced = try SessionTest.response(TestWire.SyncUpdateResultScNotify, &kcp, select_at + 1, 8711, a);
        defer replaced.deinit();
        try std.testing.expectEqual(@as(u32, 68), state.active.?.elation_state.template_id);
        try std.testing.expectEqual(retained_count + 4, state.active.?.equipment.items.len);
        try std.testing.expectEqual(@as(u32, 0), state.active.?.elation_state.slots[0].recipe_item_id);
        try std.testing.expectEqual(slot.equipment_uid, replaced.sources.items[0].updates.items[0].get_payload(.remove_items).?.equipment.items[0].uid);
        const returned = replaced.sources.items[0].updates.items[1].get_payload(.items).?.equipment.items[0];
        try std.testing.expectEqual(@as(u32, 350202), returned.item_id);
        try std.testing.expectEqual(@as(u32, 0), returned.source_type);
        const reset_updates = replaced.sources.items[0].updates.items;
        const properties = reset_updates[reset_updates.len - 1].get_payload(.trait_effect).?.effect.?.get_payload(.elation).?.properties.items;
        try std.testing.expectEqual(@as(usize, 1), properties.len);
        try std.testing.expectEqual(@as(u32, 1051), properties[0].key);
        try std.testing.expectEqual(@as(u32, 400), properties[0].value);
        const repeated_at = SessionTest.messageCount(&kcp);
        try SessionTest.request(&session, 8477, selection_bytes);
        try std.testing.expectEqual(repeated_at + 1, SessionTest.messageCount(&kcp));
        try std.testing.expectEqual(retained_count + 4, state.active.?.equipment.items.len);
        var duplicate_acquire = TestWire.SyncUpdateResultScNotify.init(a);
        defer duplicate_acquire.deinit();
        try std.testing.expectEqual(@as(usize, 0), try state.acquireOwnedAugment(a, config.*, 211301, true, &duplicate_acquire));
        const selected_save = try @import("GridFightSave.zig").encode(a, state, &session.grid_fight_formations, config.*);
        defer a.free(selected_save);
        try @import("GridFightSave.zig").decode(a, selected_save, state, &session.grid_fight_formations, config.*);
        try std.testing.expect(!@import("GridFightElation.zig").hasPending(state.active.?.elation_state));
        try std.testing.expectEqual(@as(u32, 68), state.active.?.elation_state.template_id);
        for (state.active.?.elation_state.additional_properties) |value| try std.testing.expectEqual(@as(u32, 0), value);
    }
}

test "GridFight battle traits deduplicate roles separate Emblems and exclude bench" {
    const a = std.testing.allocator;
    var rules = try Traits.load(a, "../resources");
    defer rules.deinit();
    const roles = [_]Traits.Role{
        .{ .uid = 1, .role_id = 1004, .pos_index = 1 },
        .{ .uid = 2, .role_id = 1004, .pos_index = 2 },
        .{ .uid = 3, .role_id = 1001, .pos_index = 14 },
    };
    const items = [_]Traits.Item{.{ .uid = 2000, .item_id = 35051001, .role_uid = 1 }};
    var traits = try rules.build(a, &roles, &items, 0);
    defer Traits.deinitTraits(&traits);
    var ordinary_found = false;
    for (traits.items) |trait| {
        if (trait.team_trait_id == 2010) return error.BenchContributedTrait;
        if (trait.team_trait_id != 1001) continue;
        try std.testing.expectEqual(@as(usize, 2), trait.members.items.len);
        try std.testing.expectEqual(@as(i32, 1), trait.members.items[0].source_type);
        try std.testing.expectEqual(@as(i32, 2), trait.members.items[1].source_type);
        try std.testing.expectEqual(@as(u32, 2), trait.active_layer);
        try std.testing.expectEqual(@as(u32, 6), trait.layer_limit);
        ordinary_found = true;
    }
    try std.testing.expect(ordinary_found);
    for ([_]u32{ 12041, 12042, 1204 }) |jingyuan_id| {
        var mentor_roles = [_]Traits.Role{
            .{ .uid = 10, .role_id = 1212, .pos_index = 1 },
            .{ .uid = 11, .role_id = 1209, .pos_index = 5 },
            .{ .uid = 12, .role_id = jingyuan_id, .pos_index = 2 },
            .{ .uid = 13, .role_id = jingyuan_id, .pos_index = 3 },
        };
        var mentors = try rules.build(a, &mentor_roles, &.{}, 0);
        defer Traits.deinitTraits(&mentors);
        try rules.appendAugmentTraits(a, &mentors, &mentor_roles, &.{}, 0);
        for (mentors.items) |trait| try std.testing.expect(trait.team_trait_id != 1014);
        try rules.appendAugmentTraits(a, &mentors, &mentor_roles, &.{352701}, 0);
        const first = for (mentors.items) |*trait| {
            if (trait.team_trait_id == 1014) break trait;
        } else return error.MissingMentorTrait;
        try std.testing.expectEqual(@as(usize, 2), first.members.items.len);
        try std.testing.expectEqual(@as(u32, 2), first.active_layer);
        try std.testing.expectEqual(@as(u32, 3), first.layer_limit);
        try std.testing.expectEqual(jingyuan_id, first.members.items[1].role_id);
        try std.testing.expectEqual(@as(i32, 1), first.members.items[1].source_type);
        try rules.appendAugmentTraits(a, &mentors, &mentor_roles, &.{ 352701, 352702 }, 0);
        var mentor_rows: usize = 0;
        for (mentors.items) |trait| {
            if (trait.team_trait_id != 1014) continue;
            mentor_rows += 1;
            try std.testing.expectEqual(@as(usize, 3), trait.members.items.len);
            try std.testing.expectEqual(@as(u32, 3), trait.active_layer);
        }
        try std.testing.expectEqual(@as(usize, 1), mentor_rows);
        var disciples = try rules.build(a, &mentor_roles, &.{}, 0);
        defer Traits.deinitTraits(&disciples);
        try rules.appendAugmentTraits(a, &disciples, &mentor_roles, &.{352702}, 0);
        for (disciples.items) |trait| {
            if (trait.team_trait_id != 1014) continue;
            try std.testing.expectEqual(@as(usize, 2), trait.members.items.len);
            try std.testing.expectEqual(@as(u32, 2), trait.active_layer);
            try std.testing.expectEqual(@as(u32, 1209), trait.members.items[0].role_id);
            try std.testing.expectEqual(jingyuan_id, trait.members.items[1].role_id);
        }
        mentor_roles[1].pos_index = 14;
        var benched = try rules.build(a, &mentor_roles, &.{}, 0);
        defer Traits.deinitTraits(&benched);
        try rules.appendAugmentTraits(a, &benched, &mentor_roles, &.{352702}, 0);
        for (benched.items) |trait| {
            if (trait.team_trait_id != 1014) continue;
            try std.testing.expectEqual(@as(usize, 1), trait.members.items.len);
            try std.testing.expectEqual(@as(u32, 0), trait.active_layer);
            try std.testing.expectEqual(jingyuan_id, trait.members.items[0].role_id);
        }
    }
}

test "GridFight mixed front back entry preserves sparse slots equipment traits and native replay" {
    const a = std.testing.allocator;
    var cache: ConfigCache = undefined;
    cache.grid_fight_config = try Config.load(a, "../resources/GridFightSeasonModule.json", "../resources/GridFightDivisionInfo.json");
    defer cache.grid_fight_config.?.deinit();
    cache.game_config.avatar_config = std.ArrayList(@import("data/game_config.zig").Avatar).init(a);
    defer cache.game_config.avatar_config.deinit();
    var player = @import("data/game_config.zig").Avatar.initDefault(a, 1106, &.{});
    player.rank = 4;
    try cache.game_config.avatar_config.append(player);
    cache.trial_config = try @import("TrialState.zig").load(a, "../resources/TrialAvatarConfig.json");
    defer cache.trial_config.?.deinit();
    const config = &cache.grid_fight_config.?;
    config.bootstrap.?.test_mode.enabled = false;
    config.bootstrap.?.orb.all_colors = false;
    config.bootstrap.?.player.level = 3;
    config.bootstrap.?.player.role_max_num = config.progression.?.level(3).?.role_max_num;
    var context: u8 = 0;
    var kcp = try Kcp.init(a, 1, 2, &context, unexpectedOutput);
    defer kcp.deinit();
    var session = Session.init(std.net.Address.initIp4(.{ 127, 0, 0, 1 }, 0), &kcp, a, a, &cache);
    defer session.deinit();
    const state = &session.grid_fight_state;
    // Division5 base difficulty23; Gold+Prismatic acquisitions add6 in total.
    config.bootstrap.?.normal.star = 3;
    for (config.battle_config.?.routes.value) |route| {
        if (route.ID != config.bootstrap.?.normal.route_id or route.ChapterID != 1) continue;
        const node = try config.battle_config.?.stage(route.ID, route.ChapterID, route.SectionID);
        if (!std.mem.eql(u8, node.node_type, "CampMonster")) continue;
        config.bootstrap.?.normal.section_id = route.SectionID;
        break;
    } else return error.MissingOrdinaryCombatTestNode;
    // Force a talent hit on the ordinary combat node.
    const talents = &config.catalog.?.season_talents;
    if (std.mem.indexOfScalar(u32, talents.items, 4011)) |at| _ = talents.orderedRemove(at);
    try state.start(a, config.*, .{ .season_id = config.season_id, .division_id = 10501 });
    state.active.?.selected_portal_id = 109;
    var trotter_rng = std.Random.DefaultPrng.init(4011);
    state.active.?.monster_waves = try config.monster_waves.?.generate(trotter_rng.random(), .{
        .season_id = config.season_id,
        .camp_id = state.active.?.initial.node.camp().camp_id,
        .node_type = .camp_monster,
        .talent_trotter_chance = 1,
    });
    try std.testing.expect(state.active.?.monster_waves.?.talent_trotter);
    const owned = [_]u32{ 253501, 302401, 151001, 151101, 260601 };
    try state.active.?.augments.appendSlice(&owned);
    for (owned) |id| try state.recordAugmentDifficulty(config.*, id);
    state.active.?.keep_win_count = 4;
    try state.active.?.unlocked_experts.appendSlice(&.{ 1106, 1223 });
    const front = try state.addRole(1004, 2);
    const pela = try state.addRole(1106, 1);
    const moze = try state.addRole(1223, 1);
    const archer = try state.addRole(1015, 1);
    const bench = try state.addRole(1001, 1);
    var positions = TestWire.UpdatePosCsReq.init(a);
    defer positions.deinit();
    try positions.positions.appendSlice(&.{
        .{ .uid = front.role.uid, .pos_index = 4 },
        .{ .uid = pela.role.uid, .pos_index = 5 },
        .{ .uid = moze.role.uid, .pos_index = 8 },
        .{ .uid = archer.role.uid, .pos_index = 1 },
    });
    try state.updatePositions(positions);
    const basic = try state.addEquipment(350201, 1);
    _ = try state.dressEquipment(.{ .equipment_uid = basic.uid, .role_uid = pela.role.uid });
    state.active.?.preparation_ready = true;
    try SessionTest.request(&session, 8722, &.{});
    var entered = try SessionTest.response(TestWire.EnterBattleStageScRsp, &kcp, SessionTest.messageCount(&kcp) - 1, 8719, a);
    defer entered.deinit();
    try std.testing.expectEqual(@as(u32, 0), entered.retcode);
    const battle = entered.battle_info orelse return error.MissingMixedBattle;
    const grid = battle.grid_fight_data orelse return error.MissingMixedGridData;
    try std.testing.expectEqual(@as(u32, 6), state.active.?.augment_enemy_difficulty);
    //23base +6quality +4streak -3general -5devolution;151101 excludes ordinary.
    try std.testing.expectEqual(@as(u32, 25), grid.enemy_difficulty_level);
    const active_node = state.active.?.initial.node;
    const authored_stage = try config.battle_config.?.stage(active_node.route_id, active_node.chapter_id, active_node.section_id);
    try std.testing.expect(authored_stage.penalty_rule_id != 0);
    try std.testing.expectEqual(authored_stage.penalty_rule_id, grid.penalty_rule_id);
    // Independent tag9 fixture for the live chapter3 rule90031.
    var progress_fixture = try protocol.client.grid_fight_battle.GridFightInfo.decode(&.{ 0x48, 0xaf, 0xbf, 0x05 }, a);
    defer progress_fixture.deinit();
    try std.testing.expectEqual(@as(u32, 90031), progress_fixture.penalty_rule_id);
    try std.testing.expectEqual(@as(u32, 1), grid.context.?.chapter_id);
    const actual_monster = battle.monster_wave_list.items[0].monster_list.items[0];
    try std.testing.expectEqual(state.active.?.monsterWaves().waves[0].monsters[0].star, actual_monster.extra_info.?.value.?.grid_fight.star);
    try std.testing.expectEqual(@as(usize, 0), actual_monster.extra_info.?.value.?.grid_fight.drops.items.len);
    var preview = try state.makeNode(a);
    defer preview.deinit();
    const preview_wave = preview.get_payload(.battle_node).?.monster_choices.items[0].waves.items[0];
    const actual_wave = battle.monster_wave_list.items[0];
    try std.testing.expectEqual(@as(u32, 3), actual_wave.monster_param.?.formation_wave_id);
    var wave_fixture = try scene.SceneMonsterWaveParam.decode(&.{ 0x08, 0x50, 0x58, 0x03 }, a);
    defer wave_fixture.deinit();
    try std.testing.expectEqual(@as(u32, 80), wave_fixture.level);
    try std.testing.expectEqual(@as(u32, 3), wave_fixture.formation_wave_id);
    try std.testing.expectEqual(@as(usize, 6), preview_wave.monsters.items.len);
    try std.testing.expectEqual(preview_wave.monsters.items.len, actual_wave.monster_list.items.len);
    const camp = try config.monster_waves.?.camp(state.active.?.initial.node.camp().camp_id);
    for (preview_wave.monsters.items, actual_wave.monster_list.items) |shown, entered_monster| {
        try std.testing.expectEqual(shown.monster_id, entered_monster.monster_id);
        try std.testing.expect(shown.star >= 1 and shown.star <= 4);
        try std.testing.expectEqual(shown.star, entered_monster.extra_info.?.value.?.grid_fight.star);
        if (shown.monster_id != 800205075)
            try std.testing.expect(std.mem.indexOfScalar(u32, camp.MonsterList, shown.monster_id) != null);
    }
    // A real save/decode must preserve the chosen list and cached entry rather
    // than sampling another combination on reconnect.
    var formations = @import("GridFightFormation.zig"){};
    defer formations.deinit();
    var overview = (try state.makeInfo(a, config.activity_module_id)).?;
    defer overview.deinit();
    const shown_bosses = overview.components.items[1].get_payload(.stage).?.boss_info.?.monsters.items;
    try std.testing.expectEqual(@as(usize, 3), shown_bosses.len);
    for (shown_bosses, state.active.?.boss_waves.?) |shown, plan| {
        const planned = plan.waves[0].monsters[0];
        try std.testing.expectEqual(planned.monster_id, shown.monster_id);
        try std.testing.expectEqual(planned.star, shown.star);
        try std.testing.expectEqual(plan.camp_id, shown.camp_id);
    }
    const saved_node = try @import("GridFightSave.zig").encode(a, state, &formations, config.*);
    defer a.free(saved_node);
    try @import("GridFightSave.zig").decode(a, saved_node, state, &formations, config.*);
    var restored_overview = (try state.makeInfo(a, config.activity_module_id)).?;
    defer restored_overview.deinit();
    const before_bosses = try overview.components.items[1].get_payload(.stage).?.boss_info.?.encode(a);
    defer a.free(before_bosses);
    const after_bosses = try restored_overview.components.items[1].get_payload(.stage).?.boss_info.?.encode(a);
    defer a.free(after_bosses);
    try std.testing.expectEqualSlices(u8, before_bosses, after_bosses);
    var restored_preview = try state.makeNode(a);
    defer restored_preview.deinit();
    const preview_bytes = try preview.encode(a);
    defer a.free(preview_bytes);
    const restored_bytes = try restored_preview.encode(a);
    defer a.free(restored_bytes);
    try std.testing.expectEqualSlices(u8, preview_bytes, restored_bytes);
    // Front belongs only to Scene's LightTeam list. Backends have their own
    // profile list; its local slots0and3 must not compact away the holes.
    try std.testing.expectEqual(@as(usize, 2), battle.battle_avatar_list.items.len);
    var archer_technique: ?usize = null;
    var welt_technique: ?usize = null;
    for (battle.buff_list.items, 0..) |buff, at| {
        if (buff.id == 101501) {
            archer_technique = at;
            try std.testing.expectEqual(@as(u32, 0), buff.owner_index);
        }
        if (buff.id == 100401) {
            welt_technique = at;
            try std.testing.expectEqual(@as(u32, 3), buff.owner_index);
        }
        try std.testing.expect(buff.id != 110601 and buff.id != 122301);
    }
    try std.testing.expect(archer_technique != null and welt_technique != null);
    try std.testing.expect(archer_technique.? < welt_technique.?);
    const front_profile = try config.battle_config.?.profile(&cache.trial_config.?, 1004);
    try std.testing.expectEqual(front_profile.special_avatar_id, battle.battle_avatar_list.items[0].id);
    try std.testing.expectEqual(@as(u32, 3), battle.battle_avatar_list.items[0].index);
    const archer_profile = try config.battle_config.?.profile(&cache.trial_config.?, 1015);
    const archer_avatar = for (battle.battle_avatar_list.items) |avatar| {
        if (avatar.id == archer_profile.special_avatar_id) break avatar;
    } else return error.MissingFateArcherBattleProfile;
    try std.testing.expectEqual(@as(u32, 0), archer_avatar.index);
    try std.testing.expectEqual(@as(u32, 80), archer_avatar.level);
    try std.testing.expectEqual(archer_profile.skilltree.len, archer_avatar.skilltree_list.items.len);
    try std.testing.expectEqual(@as(usize, 2), grid.lineup.items.len);
    for ([_]u32{ 1106, 1223 }, [_]u32{ 0, 3 }) |id, index| {
        const profile = try config.battle_config.?.profile(&cache.trial_config.?, id);
        const avatar = for (grid.lineup.items) |candidate| {
            if (candidate.id == profile.special_avatar_id) break candidate;
        } else return error.MissingBackendProfile;
        try std.testing.expectEqual(index, avatar.index);
        try std.testing.expectEqual(profile.level, avatar.level);
        try std.testing.expectEqual(@as(u32, if (id == 1106) 4 else 0), avatar.rank);
        try std.testing.expectEqual(profile.skilltree.len, avatar.skilltree_list.items.len);
    }
    try std.testing.expectEqual(@as(usize, 4), grid.roles.items.len);
    for ([_]u32{ front.role.uid, pela.role.uid, moze.role.uid, archer.role.uid }, [_]u32{ 4, 5, 8, 1 }) |uid, index| {
        const role = for (grid.roles.items) |candidate| {
            if (candidate.uid == uid) break candidate;
        } else return error.MissingMixedRole;
        try std.testing.expectEqual(index, role.pos_index);
        if (uid == pela.role.uid) {
            try std.testing.expectEqual(@as(usize, 1), role.equipment.items.len);
            try std.testing.expectEqual(basic.uid, role.equipment.items[0].uid);
            try std.testing.expectEqual(@as(u32, 350201), role.equipment.items[0].item_id);
        }
    }
    for (grid.roles.items) |role| try std.testing.expect(role.uid != bench.role.uid);
    var saw_pela = false;
    var saw_moze = false;
    for (grid.traits.items) |trait| for (trait.members.items) |member| {
        saw_pela = saw_pela or member.role_id == 1106;
        saw_moze = saw_moze or member.role_id == 1223;
    };
    try std.testing.expect(saw_pela and saw_moze);
    try std.testing.expectEqual(@as(u32, 3), @import("GridFightPopulationEffects.zig").deployedCount(state.active.?, state.active.?.roles[0..state.active.?.role_count]));
    try std.testing.expect(state.battle != null);
    var copied = try scene.copy(a, battle);
    defer copied.deinit();
    try expectReplay(a, state.battle.?.payload, copied);

    // Independent4.5.51 tags: Monster3 -> oneof475 -> star8=3,
    // unbound uint11=17, drops15 with its scalar oneof101 preserved.
    // A nonempty drop list also checks Scene.copy owns the nested storage.
    const star_fixture = [_]u8{
        0x1a, 0x15, 0xda, 0x1d, 0x12, 0x40, 0x03, 0x58, 0x11,
        0x7a, 0x0c, 0x08, 0x01, 0x10, 0xcd, 0x01, 0x18, 0x02,
        0x2a, 0x03, 0xa8, 0x06, 0x03,
    };
    var fixture_battle = scene.SceneBattleInfo.init(a);
    defer fixture_battle.deinit();
    try fixture_battle.monster_wave_list.append(scene.SceneMonsterWave.init(a));
    {
        var decoded = try scene.SceneMonster.decode(&star_fixture, a);
        errdefer decoded.deinit();
        try fixture_battle.monster_wave_list.items[0].monster_list.append(decoded);
    }
    var fixture_copy = try scene.copy(a, fixture_battle);
    defer fixture_copy.deinit();
    const copied_monster = fixture_copy.monster_wave_list.items[0].monster_list.items[0];
    const copied_grid = copied_monster.extra_info.?.value.?.grid_fight;
    try std.testing.expectEqual(@as(u32, 3), copied_grid.star);
    try std.testing.expectEqual(@as(u32, 17), copied_grid.LPPKENBDKMI);
    try std.testing.expectEqual(@as(usize, 1), copied_grid.drops.items.len);
    try std.testing.expectEqual(@as(u32, 205), copied_grid.drops.items[0].HJFJAACGNJF);
    const star_encoded = try copied_monster.encode(a);
    defer a.free(star_encoded);
    try std.testing.expectEqualSlices(u8, &star_fixture, star_encoded);
    const next_id = state.next_battle_id;
    const replay_at = SessionTest.messageCount(&kcp);
    try SessionTest.request(&session, 8722, &.{});
    var replay = try SessionTest.response(TestWire.EnterBattleStageScRsp, &kcp, replay_at, 8719, a);
    defer replay.deinit();
    try std.testing.expectEqual(@as(u32, 0), replay.retcode);
    try expectReplay(a, state.battle.?.payload, replay.battle_info.?);
    try std.testing.expectEqual(next_id, state.next_battle_id);

    // A future Foresight grant retains its real Prismatic ownership/rewards
    // without charging another4difficulty. The shared acquisition path runs.
    var notify = TestWire.SyncUpdateResultScNotify.init(a);
    defer notify.deinit();
    _ = try state.acquireOwnedAugment(a, config.*, 301002, true, &notify);
    try std.testing.expectEqual(@as(u32, 6), state.active.?.augment_enemy_difficulty);
    // Use a real chapter2 Boss to exercise the conditional -4 and the context
    // chapter passed to the client's DifficultyLv lookup.
    var boss_current = state.active.?;
    const inputs = &config.battle_config.?;
    for (inputs.routes.value) |route| {
        if (route.ID != boss_current.initial.node.route_id or route.ChapterID != 2) continue;
        const stage = try inputs.stage(route.ID, route.ChapterID, route.SectionID);
        if (!stage.is_boss) continue;
        boss_current.initial.node.chapter_id = route.ChapterID;
        boss_current.initial.node.section_id = route.SectionID;
        break;
    } else return error.MissingTestBoss;
    boss_current.monster_waves = boss_current.boss_waves.?[boss_current.initial.node.chapter_id - 1];
    var boss = try @import("GridFightBattle.zig").build(a, &boss_current, config, .{ .trials = &cache.trial_config.? }, next_id, 123);
    defer boss.deinit();
    try std.testing.expectEqual(@as(u32, 21), boss.grid_fight_data.?.enemy_difficulty_level);
    try std.testing.expectEqual(@as(u32, 2), boss.grid_fight_data.?.context.?.chapter_id);
    try std.testing.expectEqual(@as(usize, 1), boss.monster_wave_list.items.len);
    const boss_wave = boss.monster_wave_list.items[0];
    try std.testing.expectEqual(@as(usize, 1), boss_wave.monster_list.items.len);
    const boss_id = boss_wave.monster_list.items[0].monster_id;
    try std.testing.expectEqual(shown_bosses[1].monster_id, boss_id);
    try std.testing.expectEqual(shown_bosses[1].star, boss_wave.monster_list.items[0].extra_info.?.value.?.grid_fight.star);
    const tier = for (config.monster_waves.?.monsters.value) |row| {
        if (row.MonsterID == boss_id) break row.MonsterTier;
    } else return error.MissingTestBossTier;
    try std.testing.expectEqual(@as(u32, 5), tier);
    // Intrinsic FrontBackType affects bonuses, not legal deployment slots.
    var cross_side = state.active.?;
    for (cross_side.roles[0..cross_side.role_count]) |*role| {
        if (role.uid == front.role.uid) role.pos_index = 5;
        if (role.uid == pela.role.uid) role.pos_index = 4;
    }
    var cross_battle = try @import("GridFightBattle.zig").build(a, &cross_side, config, .{ .trials = &cache.trial_config.? }, next_id, 321);
    defer cross_battle.deinit();
    try std.testing.expectEqual(@as(usize, 2), cross_battle.battle_avatar_list.items.len);
    try std.testing.expectEqual(@as(usize, 2), cross_battle.grid_fight_data.?.lineup.items.len);

    // Herta Epoch reads all owned gold value, including undeployed copies.
    // Replace the stale uploaded value without adding bench entities or
    // mutating the saved client counters during projection.
    var herta_current = state.active.?;
    herta_current.talents.bonuses = .{}; // Isolate the retained Herta-only projection check.
    herta_current.augments = try state.active.?.augments.clone();
    defer herta_current.augments.deinit();
    try herta_current.augments.append(352601);
    const globals = @import("GridFightGlobalValues.zig");
    herta_current.global_values = try globals.clone(a, &.{
        .{ .key = "Augment352601_SavedValue01", .value = 999 },
        .{ .key = "Portal127_SavedValue01", .value = 37 },
    });
    defer globals.deinit(&herta_current.global_values);
    herta_current.roles[herta_current.role_count] = .{ .uid = 900, .role_id = 1013, .star = 1, .pos_index = 2 };
    herta_current.role_count += 1;
    herta_current.roles[herta_current.role_count] = .{ .uid = 901, .role_id = 1013, .star = 2, .pos_index = 15 };
    herta_current.role_count += 1;
    herta_current.roles[herta_current.role_count] = .{ .uid = 902, .role_id = 1401, .star = 1, .pos_index = 6 };
    herta_current.role_count += 1;
    var herta_battle = try @import("GridFightBattle.zig").build(a, &herta_current, config, .{ .trials = &cache.trial_config.? }, next_id, 321);
    defer herta_battle.deinit();
    const herta_grid = herta_battle.grid_fight_data.?;
    try std.testing.expectEqual(@as(usize, 6), herta_grid.roles.items.len);
    try std.testing.expectEqual(@as(usize, 2), herta_grid.ABHLIFEAGIG.items.len);
    try std.testing.expectEqual(@as(u32, 4), herta_grid.ABHLIFEAGIG.items[0].value);
    try std.testing.expectEqualStrings("Augment352601_SavedValue01", herta_grid.ABHLIFEAGIG.items[0].key.getSlice());
    try std.testing.expectEqual(@as(u32, 37), herta_grid.ABHLIFEAGIG.items[1].value);
    try std.testing.expectEqual(@as(u32, 999), herta_current.global_values.items[0].value);
    for (herta_grid.roles.items) |role| {
        try std.testing.expect(role.uid != 901);
        const epoch_gain: u32 = if (role.role_id == 1013 or role.role_id == 1401) 400 else 0;
        var front_gain: u32 = 0;
        var back_gain: u32 = 0;
        for (role.properties.items) |property| {
            if (property.key == 1027) front_gain += property.value;
            if (property.key == 1030) back_gain += property.value;
        }
        try std.testing.expectEqual(epoch_gain, front_gain);
        try std.testing.expectEqual(epoch_gain, back_gain);
    }
    const trotter = for (battle.monster_wave_list.items[0].monster_list.items) |monster| {
        if (monster.monster_id == 800205075) break monster;
    } else return error.MissingTalentTrotter;
    const prescribed = trotter.extra_info.?.value.?.grid_fight.drops.items;
    try std.testing.expectEqual(@as(usize, 1), prescribed.len);
    try std.testing.expectEqual(@as(u32, 1), prescribed[0].BOHLIADLMJN);
    var uploaded = pve.MGMJOPHJCNL.init(a);
    defer uploaded.deinit();
    var drop_update = TestWire.SyncUpdateResultScNotify.init(a);
    defer drop_update.deinit();
    const before_drop = state.active.?.orbs.items.len;
    try std.testing.expectEqual(@as(usize, 0), try @import("GridFightBattleResult.zig").applyMonsterDrops(a, state, config.*, uploaded, &drop_update));
    try uploaded.DEOPGHMGJFH.append(.{
        .EICKOKLIKLL = @enumFromInt(6),
        .HJFJAACGNJF = prescribed[0].HJFJAACGNJF,
        .BOHLIADLMJN = 1,
    });
    try std.testing.expectEqual(@as(usize, 1), try @import("GridFightBattleResult.zig").applyMonsterDrops(a, state, config.*, uploaded, &drop_update));
    try std.testing.expectEqual(before_drop + 1, state.active.?.orbs.items.len);
}

test "GridFight CoreRoleChoose initial and edit requests persist selection subtype and battle identity" {
    const a = std.testing.allocator;
    const Core = @import("GridFightCoreRole.zig");
    const Save = @import("GridFightSave.zig");
    var cache: ConfigCache = undefined;
    cache.grid_fight_config = try Config.load(a, "../resources/GridFightSeasonModule.json", "../resources/GridFightDivisionInfo.json");
    defer cache.grid_fight_config.?.deinit();
    cache.game_config.avatar_config = std.ArrayList(@import("data/game_config.zig").Avatar).init(a);
    cache.trial_config = try @import("TrialState.zig").load(a, "../resources/TrialAvatarConfig.json");
    defer cache.trial_config.?.deinit();
    const config = &cache.grid_fight_config.?;
    config.bootstrap.?.test_mode.enabled = false;
    config.bootstrap.?.orb.all_colors = false;
    var context: u8 = 0;
    var kcp = try Kcp.init(a, 1, 2, &context, unexpectedOutput);
    defer kcp.deinit();
    var session = Session.init(std.net.Address.initIp4(.{ 127, 0, 0, 1 }, 0), &kcp, a, a, &cache);
    defer session.deinit();
    const state = &session.grid_fight_state;
    try state.start(a, config.*, .{ .season_id = config.season_id, .division_id = config.division_id });
    state.active.?.selected_portal_id = 109;
    state.active.?.round_begin_handled = true;
    state.active.?.preparation_ready = true;
    state.active.?.forge_count = 0;
    state.active.?.equipment.clearRetainingCapacity();
    const roles = [_]@import("GridFightState.zig").Role{
        .{ .uid = 101, .role_id = 1301, .star = 1, .pos_index = 14 },
        .{ .uid = 102, .role_id = 1306, .star = 1, .pos_index = 15 },
        .{ .uid = 103, .role_id = 1004, .star = 1, .pos_index = 16 },
    };
    @memcpy(state.active.?.roles[0..roles.len], &roles);
    state.active.?.role_count = roles.len;
    state.active.?.next_role_uid = 200;
    // Actual movement routing must publish the initial pending action.
    var move = TestWire.UpdatePosCsReq.init(a);
    defer move.deinit();
    try move.positions.appendSlice(&.{ .{ .uid = 101, .pos_index = 1 }, .{ .uid = 102, .pos_index = 5 } });
    const moved_bytes = try move.encode(a);
    defer a.free(moved_bytes);
    const moved_index = SessionTest.messageCount(&kcp);
    try SessionTest.request(&session, 8743, moved_bytes);
    var moved = try SessionTest.response(TestWire.UpdatePosScRsp, &kcp, moved_index, 8543, a);
    defer moved.deinit();
    try std.testing.expectEqual(@as(u32, 0), moved.retcode);
    const action_id = state.active.?.core_role_state.action_id;
    try std.testing.expect(action_id != 0);
    var opened = try SessionTest.response(TestWire.SyncUpdateResultScNotify, &kcp, moved_index + 1, 8711, a);
    defer opened.deinit();
    var saw_pending = false;
    for (opened.sources.items) |source| for (source.updates.items) |update| {
        if (update.get_payload_ptr(.pending_action)) |action| if (action.get_payload_ptr(.core_role_selection)) |selection| {
            saw_pending = true;
            try std.testing.expectEqual(action_id, action.action_id);
            try std.testing.expectEqual(@as(u32, 1010), selection.trait_id);
            try std.testing.expectEqual(@as(u32, 10101), selection.effect_id);
        };
    };
    try std.testing.expect(saw_pending);
    const choosing_save = try Save.encode(a, state, &session.grid_fight_formations, config.*);
    defer a.free(choosing_save);
    try Save.decode(a, choosing_save, state, &session.grid_fight_formations, config.*);
    var pending = (try state.makePendingAction(a)).?;
    defer pending.deinit();
    try std.testing.expectEqual(action_id, pending.action_id);
    try std.testing.expect(pending.get_payload(.core_role_selection) != null);
    const selection = TestWire.HandlePendingActionCsReq{ .action_id = action_id, .payload = .{ .select_core_role = .{ .role_uid = 101 } } };
    const selection_bytes = try selection.encode(a);
    defer a.free(selection_bytes);
    const selected_index = SessionTest.messageCount(&kcp);
    try SessionTest.request(&session, 8477, selection_bytes);
    const ack = try SessionTest.response(TestWire.HandlePendingActionScRsp, &kcp, selected_index, 8757, a);
    try std.testing.expectEqual(@as(u32, 0), ack.retcode);
    try std.testing.expectEqual(@as(u32, 101), state.active.?.core_role_state.chosen_uid);
    try std.testing.expect(!Core.hasPending(state.active.?.core_role_state));
    const before_repeat = SessionTest.messageCount(&kcp);
    try SessionTest.request(&session, 8477, selection_bytes);
    try std.testing.expectEqual(before_repeat + 1, SessionTest.messageCount(&kcp));
    // Later editing uses8762/1827, with the same persisted chosen UID.
    const edit = protocol.client.grid_fight_elation.TraitUpdateCsReq{ .trait_id = 1010, .effect_id = 10101, .payload = .{ .pinacony = .{ .role_uid = 102 } } };
    const edit_bytes = try edit.encode(a);
    defer a.free(edit_bytes);
    const edit_index = SessionTest.messageCount(&kcp);
    try SessionTest.request(&session, 8762, edit_bytes);
    var delta = try SessionTest.response(TestWire.SyncUpdateResultScNotify, &kcp, edit_index, 8711, a);
    defer delta.deinit();
    try std.testing.expectEqual(@as(?u32, 102), delta.sources.items[0].updates.items[0].get_payload(.trait_effect).?.effect.?.get_payload(.core_role_uid));
    const edited_ack = try SessionTest.response(protocol.client.grid_fight_elation.TraitUpdateScRsp, &kcp, edit_index + 1, 8485, a);
    try std.testing.expectEqual(@as(u32, 0), edited_ack.retcode);
    const selected_save = try Save.encode(a, state, &session.grid_fight_formations, config.*);
    defer a.free(selected_save);
    try Save.decode(a, selected_save, state, &session.grid_fight_formations, config.*);
    try std.testing.expectEqual(@as(u32, 102), state.active.?.core_role_state.chosen_uid);
    var overview = (try state.makeInfo(a, config.activity_module_id)).?;
    defer overview.deinit();
    var saw_preparation = false;
    for (overview.components.items) |component| if (component.get_payload(.traits)) |traits| {
        for (traits.traits.items) |trait| {
            if (trait.trait_id != 1010) continue;
            saw_preparation = true;
            try std.testing.expectEqual(@as(?u32, 102), trait.effects.items[0].get_payload(.core_role_uid));
        }
    };
    try std.testing.expect(saw_preparation);
    const entry_index = SessionTest.messageCount(&kcp);
    try SessionTest.request(&session, 8722, &.{});
    var entered = try SessionTest.response(TestWire.EnterBattleStageScRsp, &kcp, entry_index, 8719, a);
    defer entered.deinit();
    try std.testing.expectEqual(@as(u32, 0), entered.retcode);
    const trait = for (entered.battle_info.?.grid_fight_data.?.traits.items) |value| {
        if (value.team_trait_id == 1010) break value;
    } else return error.MissingCoreRoleBattleTrait;
    try std.testing.expectEqual(@as(u32, 2502), trait.sub_trait_id);
    const chosen = for (trait.effects.items) |effect| {
        if (effect.get_payload(.core_role)) |value| break value;
    } else return error.MissingCoreRoleBattleEffect;
    try std.testing.expectEqual(@as(u32, 1306), chosen.role_id);
    try std.testing.expectEqual(@as(u32, 102), chosen.role_uid);
    state.clearBattle();
    state.active.?.preparation_ready = true;
    // Losing the selected member clears627 explicitly; reactivation asks again.
    var bench = TestWire.UpdatePosCsReq.init(a);
    defer bench.deinit();
    try bench.positions.append(.{ .uid = 102, .pos_index = 15 });
    const bench_bytes = try bench.encode(a);
    defer a.free(bench_bytes);
    const bench_index = SessionTest.messageCount(&kcp);
    try SessionTest.request(&session, 8743, bench_bytes);
    var benched = try SessionTest.response(TestWire.SyncUpdateResultScNotify, &kcp, bench_index + 1, 8711, a);
    defer benched.deinit();
    var cleared = false;
    for (benched.sources.items) |source| for (source.updates.items) |update| {
        if (update.get_payload_ptr(.trait_effect)) |effect| if (effect.trait_id == 1010) {
            cleared = effect.effect.?.get_payload(.core_role_uid) == 0;
        };
    };
    try std.testing.expect(cleared);
    try std.testing.expect(!Core.hasPending(state.active.?.core_role_state));
    try SessionTest.request(&session, 8743, moved_bytes);
    try std.testing.expect(Core.hasPending(state.active.?.core_role_state));
    try std.testing.expect(state.active.?.core_role_state.action_id != action_id);
    const item = [_]Traits.Item{.{ .uid = 2000, .item_id = 35051010, .role_uid = 101 }};
    try std.testing.expectEqual(@as(u32, 2501), config.battle_traits.?.coreRoleSubTrait(.{ .uid = 101, .role_id = 1301, .pos_index = 1 }, &item));
    try std.testing.expectEqual(@as(u32, 2506), config.battle_traits.?.coreRoleSubTrait(.{ .uid = 101, .role_id = 1004, .pos_index = 1 }, &item));

    // Subtype formulas use the production battle builder and must combine with
    // other sources rather than replacing an existing property-map key.
    const Check = struct {
        fn role(grid: protocol.client.grid_fight_battle.GridFightInfo, uid: u32) !protocol.client.grid_fight_battle.RoleData {
            for (grid.roles.items) |value| if (value.uid == uid) return value;
            return error.MissingCoreRoleFixture;
        }
        fn property(value: protocol.client.grid_fight_battle.RoleData, key: u32) u32 {
            for (value.properties.items) |entry| if (entry.key == key) return entry.value;
            return 0;
        }
    };
    const Battle = @import("GridFightBattle.zig");
    state.active.?.equipment.clearRetainingCapacity();
    state.active.?.role_max_num = 6;
    state.active.?.augments.clearRetainingCapacity();
    try state.active.?.augments.append(352601);
    const sunday_roles = [_]@import("GridFightState.zig").Role{
        .{ .uid = 201, .role_id = 1313, .star = 1, .pos_index = 5 },
        .{ .uid = 202, .role_id = 1301, .star = 1, .pos_index = 2 },
        .{ .uid = 203, .role_id = 1013, .star = 1, .pos_index = 1 },
        .{ .uid = 204, .role_id = 1306, .star = 1, .pos_index = 14 },
    };
    @memcpy(state.active.?.roles[0..sunday_roles.len], &sunday_roles);
    state.active.?.role_count = sunday_roles.len;
    state.active.?.core_role_state = .{ .chosen_uid = 201 };
    {
        var battle = try Battle.build(a, &state.active.?, config, .{ .trials = &cache.trial_config.? }, 301, 123);
        defer battle.deinit();
        const grid = battle.grid_fight_data.?;
        const herta = try Check.role(grid, 203);
        const herta_base: u32 = @intFromFloat(@round(@as(f64, @floatFromInt(try config.shop.?.sellPrice(1013, 1))) * config.battle_config.?.herta_epoch_power_ratio * 1000));
        try std.testing.expectEqual(herta_base + 240, Check.property(herta, 1027));
        try std.testing.expectEqual(herta_base, Check.property(herta, 1030));
        const sunday = try Check.role(grid, 201);
        try std.testing.expectEqual(@as(u32, 240), Check.property(sunday, 1030));
        try std.testing.expectEqual(@as(u32, 0), Check.property(sunday, 1027));
        try std.testing.expectEqual(@as(u32, 0), Check.property(try Check.role(grid, 202), 1027));
    }
    state.active.?.augments.clearRetainingCapacity();
    var five_cost: [3]u32 = undefined;
    var found_fives: usize = 0;
    for (config.battle_traits.?.roles.value) |row| {
        if (row.Rarity != 5 or std.mem.indexOfScalar(u32, row.TraitList, 1010) != null) continue;
        const entry = state.active.?.role_rules.get(row.ID) orelse continue;
        if (!entry.ordinary_pool or entry.expert) continue;
        _ = config.battle_config.?.profile(&cache.trial_config.?, row.ID) catch continue;
        five_cost[found_fives] = row.ID;
        found_fives += 1;
        if (found_fives == five_cost.len) break;
    }
    try std.testing.expectEqual(five_cost.len, found_fives);
    const swan_roles = [_]@import("GridFightState.zig").Role{
        .{ .uid = 301, .role_id = 1307, .star = 1, .pos_index = 1 },
        .{ .uid = 302, .role_id = 1301, .star = 1, .pos_index = 5 },
        .{ .uid = 303, .role_id = five_cost[0], .star = 1, .pos_index = 2 },
        .{ .uid = 304, .role_id = five_cost[1], .star = 1, .pos_index = 6 },
        .{ .uid = 305, .role_id = five_cost[2], .star = 1, .pos_index = 14 },
    };
    @memcpy(state.active.?.roles[0..swan_roles.len], &swan_roles);
    state.active.?.role_count = swan_roles.len;
    state.active.?.core_role_state = .{ .chosen_uid = 301 };
    {
        var battle = try Battle.build(a, &state.active.?, config, .{ .trials = &cache.trial_config.? }, 302, 123);
        defer battle.deinit();
        const grid = battle.grid_fight_data.?;
        try std.testing.expectEqual(@as(usize, 4), grid.roles.items.len);
        // Black Swan itself is also a5-cost role: three deployed, one benched.
        for (grid.roles.items) |role| try std.testing.expectEqual(@as(u32, 150), Check.property(role, 1014));
    }
    const emblem_roles = [_]@import("GridFightState.zig").Role{
        .{ .uid = 401, .role_id = 1004, .star = 1, .pos_index = 1 },
        .{ .uid = 402, .role_id = 1301, .star = 1, .pos_index = 5 },
        .{ .uid = 403, .role_id = 1013, .star = 1, .pos_index = 2 },
        .{ .uid = 404, .role_id = 1001, .star = 1, .pos_index = 14 },
    };
    @memcpy(state.active.?.roles[0..emblem_roles.len], &emblem_roles);
    state.active.?.role_count = emblem_roles.len;
    state.active.?.core_role_state = .{ .chosen_uid = 401 };
    for ([_]struct { id: u32, owner: u32 }{
        .{ .id = 35051010, .owner = 401 },
        .{ .id = 35051001, .owner = 403 },
        .{ .id = 35051010, .owner = 404 },
        .{ .id = 35051010, .owner = 0 },
    }) |gear| {
        _ = try state.addEquipment(gear.id, 0);
        state.active.?.equipment.items[state.active.?.equipment.items.len - 1].role_uid = gear.owner;
    }
    {
        var battle = try Battle.build(a, &state.active.?, config, .{ .trials = &cache.trial_config.? }, 303, 123);
        defer battle.deinit();
        const grid = battle.grid_fight_data.?;
        try std.testing.expectEqual(@as(usize, 3), grid.roles.items.len);
        for (grid.roles.items) |role| {
            try std.testing.expectEqual(@as(u32, 160), Check.property(role, 1027));
            try std.testing.expectEqual(@as(u32, 160), Check.property(role, 1030));
            try std.testing.expectEqual(@as(u32, 0), Check.property(role, 1014));
        }
    }

    // Independent CDEAABODKCP map8 sample: property1027 -> uint160.
    var fixture = try TestWire.RoleInfo.decode(&.{ 0x42, 0x06, 0x08, 0x83, 0x08, 0x10, 0xa0, 0x01 }, a);
    defer fixture.deinit();
    try std.testing.expectEqual(@as(u32, 1027), fixture.properties.items[0].key);
    try std.testing.expectEqual(@as(u32, 160), fixture.properties.items[0].value);
    const display_save = try Save.encode(a, state, &session.grid_fight_formations, config.*);
    defer a.free(display_save);
    try Save.decode(a, display_save, state, &session.grid_fight_formations, config.*);
    try std.testing.expectEqual(@as(usize, 0), state.preparation_properties.count);
    {
        var snapshot = (try state.makeInfo(a, config.activity_module_id)).?;
        defer snapshot.deinit();
        const bytes = try snapshot.encode(a);
        defer a.free(bytes);
        var decoded = try TestWire.SessionInfo.decode(bytes, a);
        defer decoded.deinit();
        var checked: usize = 0;
        for (decoded.components.items) |component| if (component.get_payload(.team)) |team| {
            for (team.roles.items) |role| {
                if (role.pos_index >= 14) {
                    try std.testing.expectEqual(@as(usize, 0), role.properties.items.len);
                } else {
                    checked += 1;
                    try std.testing.expectEqual(@as(usize, 2), role.properties.items.len);
                    for (role.properties.items) |value| try std.testing.expectEqual(@as(u32, 160), value.value);
                }
            }
        };
        try std.testing.expectEqual(@as(usize, 3), checked);
    }
    var warm = TestWire.SyncUpdateResultScNotify.init(a);
    defer warm.deinit();
    try std.testing.expect(try @import("GridFightProperties.zig").synchronize(state, a, config.activity_module_id, &warm));
    var unchanged = TestWire.SyncUpdateResultScNotify.init(a);
    defer unchanged.deinit();
    try std.testing.expect(!try @import("GridFightProperties.zig").synchronize(state, a, config.activity_module_id, &unchanged));
    try std.testing.expectEqual(@as(usize, 0), unchanged.sources.items.len);
    // Choosing a static subtype clears scripted-property maps on every role.
    const change = protocol.client.grid_fight_elation.TraitUpdateCsReq{ .trait_id = 1010, .effect_id = 10101, .payload = .{ .pinacony = .{ .role_uid = 402 } } };
    const change_bytes = try change.encode(a);
    defer a.free(change_bytes);
    const change_index = SessionTest.messageCount(&kcp);
    try SessionTest.request(&session, 8762, change_bytes);
    var changed = try SessionTest.response(TestWire.SyncUpdateResultScNotify, &kcp, change_index, 8711, a);
    defer changed.deinit();
    var cleared_roles: usize = 0;
    for (changed.sources.items) |source| for (source.updates.items) |update| {
        if (update.get_payload_ptr(.update_role)) |role| {
            cleared_roles += 1;
            try std.testing.expectEqual(@as(usize, 0), role.properties.items.len);
        }
    };
    try std.testing.expectEqual(@as(usize, 3), cleared_roles);
    const restore_choice = protocol.client.grid_fight_elation.TraitUpdateCsReq{ .trait_id = 1010, .effect_id = 10101, .payload = .{ .pinacony = .{ .role_uid = 401 } } };
    const restore_bytes = try restore_choice.encode(a);
    defer a.free(restore_bytes);
    try SessionTest.request(&session, 8762, restore_bytes);
    // Removing a worn Emblem from deployment changes all remaining recipients.
    // The moved role is already in1718: synchronize must not add it twice.
    var move_emblem = TestWire.UpdatePosCsReq.init(a);
    defer move_emblem.deinit();
    try move_emblem.positions.append(.{ .uid = 403, .pos_index = 15 });
    const move_emblem_bytes = try move_emblem.encode(a);
    defer a.free(move_emblem_bytes);
    const move_emblem_index = SessionTest.messageCount(&kcp);
    try SessionTest.request(&session, 8743, move_emblem_bytes);
    var moved_emblem = try SessionTest.response(TestWire.SyncUpdateResultScNotify, &kcp, move_emblem_index + 1, 8711, a);
    defer moved_emblem.deinit();
    var updated_uids = std.ArrayList(u32).init(a);
    defer updated_uids.deinit();
    for (moved_emblem.sources.items) |source| for (source.updates.items) |update| {
        if (update.get_payload(.update_role)) |role| {
            try std.testing.expect(std.mem.indexOfScalar(u32, updated_uids.items, role.uid) == null);
            try updated_uids.append(role.uid);
            if (role.uid == 403) {
                try std.testing.expectEqual(@as(usize, 0), role.properties.items.len);
            } else {
                try std.testing.expectEqual(@as(usize, 2), role.properties.items.len);
                for (role.properties.items) |value| try std.testing.expectEqual(@as(u32, 80), value.value);
            }
        }
    };
    try std.testing.expectEqual(@as(usize, 3), updated_uids.items.len);
}

test "GridFight Hunter equipment selection follows Session dressing movement tier changes save and battle" {
    const a = std.testing.allocator;
    const State = @import("GridFightState.zig");
    const Hunter = @import("GridFightHunter.zig");
    const Save = @import("GridFightSave.zig");
    var cache: ConfigCache = undefined;
    cache.grid_fight_config = try Config.load(a, "../resources/GridFightSeasonModule.json", "../resources/GridFightDivisionInfo.json");
    defer cache.grid_fight_config.?.deinit();
    cache.game_config.avatar_config = std.ArrayList(@import("data/game_config.zig").Avatar).init(a);
    cache.trial_config = try @import("TrialState.zig").load(a, "../resources/TrialAvatarConfig.json");
    defer cache.trial_config.?.deinit();
    const config = &cache.grid_fight_config.?;
    config.bootstrap.?.test_mode.enabled = false;
    config.bootstrap.?.orb.all_colors = false;
    var context: u8 = 0;
    var kcp = try Kcp.init(a, 1, 2, &context, unexpectedOutput);
    defer kcp.deinit();
    var session = Session.init(std.net.Address.initIp4(.{ 127, 0, 0, 1 }, 0), &kcp, a, a, &cache);
    defer session.deinit();
    const state = &session.grid_fight_state;
    try state.start(a, config.*, .{ .season_id = config.season_id, .division_id = config.division_id });
    state.active.?.selected_portal_id = 109;
    state.active.?.round_begin_handled = true;
    state.active.?.preparation_ready = true;
    state.active.?.role_max_num = 6;
    state.active.?.forge_count = 0;
    state.active.?.equipment.clearRetainingCapacity();
    const roles = [_]State.Role{
        .{ .uid = 501, .role_id = 1005, .star = 1, .pos_index = 1 },
        .{ .uid = 502, .role_id = 1006, .star = 1, .pos_index = 5 },
        .{ .uid = 503, .role_id = 1205, .star = 1, .pos_index = 2 },
        .{ .uid = 504, .role_id = 1310, .star = 1, .pos_index = 14 },
    };
    @memcpy(state.active.?.roles[0..roles.len], &roles);
    state.active.?.role_count = roles.len;
    state.active.?.next_role_uid = 600;
    // Full crafted equipment avoids Basic auto-craft changing the worn count.
    const first = try state.addEquipment(35030101, 0);
    const second = try state.addEquipment(35030102, 0);
    const third = try state.addEquipment(35030103, 0);
    const Steps = struct {
        fn dress(s: *Session, allocator: std.mem.Allocator, equipment_uid: u32, role_uid: u32) !void {
            const input = TestWire.EquipDressCsReq{ .equipment_uid = equipment_uid, .role_uid = role_uid };
            const bytes = try input.encode(allocator);
            defer allocator.free(bytes);
            const at = SessionTest.messageCount(s.kcp);
            try SessionTest.request(s, 8655, bytes);
            const reply_id = try protocol.client.commands.toWire(.CmdGridFightEquipDressScRsp);
            const reply = try SessionTest.response(TestWire.EquipDressScRsp, s.kcp, at, reply_id, allocator);
            try std.testing.expectEqual(@as(u32, 0), reply.retcode);
        }
        fn move(s: *Session, allocator: std.mem.Allocator, uid: u32, position: u32) !void {
            var input = TestWire.UpdatePosCsReq.init(allocator);
            defer input.deinit();
            try input.positions.append(.{ .uid = uid, .pos_index = position });
            const bytes = try input.encode(allocator);
            defer allocator.free(bytes);
            const at = SessionTest.messageCount(s.kcp);
            try SessionTest.request(s, 8743, bytes);
            var reply = try SessionTest.response(TestWire.UpdatePosScRsp, s.kcp, at, 8543, allocator);
            defer reply.deinit();
            try std.testing.expectEqual(@as(u32, 0), reply.retcode);
        }
        fn cores(s: *State, expected: []const u32) !void {
            const actual = s.active.?.hunter_state;
            try std.testing.expectEqualSlices(u32, expected, actual.core_uids[0..actual.count]);
        }
    };
    try Steps.dress(&session, a, first.uid, 501);
    try Steps.cores(state, &.{501});
    try Steps.dress(&session, a, second.uid, 502);
    try Steps.cores(state, &.{501}); // Same count retains the existing core.
    const switch_index = SessionTest.messageCount(&kcp);
    try Steps.dress(&session, a, third.uid, 502);
    try Steps.cores(state, &.{502});
    var changed = try SessionTest.response(TestWire.SyncUpdateResultScNotify, &kcp, switch_index + 1, 8711, a);
    defer changed.deinit();
    var saw_selection = false;
    for (changed.sources.items) |source| for (source.updates.items) |delta| {
        if (delta.get_payload_ptr(.trait_effect)) |effect| if (effect.trait_id == 1002) {
            saw_selection = true;
            try std.testing.expectEqualSlices(u32, &.{502}, effect.effect.?.get_payload(.hunter).?.core_role_uids.items);
        };
    };
    try std.testing.expect(saw_selection);
    const saved = try Save.encode(a, state, &session.grid_fight_formations, config.*);
    defer a.free(saved);
    try Save.decode(a, saved, state, &session.grid_fight_formations, config.*);
    try Steps.cores(state, &.{502});
    var overview = (try state.makeInfo(a, config.activity_module_id)).?;
    defer overview.deinit();
    var saw_restored = false;
    for (overview.components.items) |component| if (component.get_payload(.traits)) |traits| {
        for (traits.traits.items) |trait| {
            if (trait.trait_id != 1002) continue;
            saw_restored = true;
            try std.testing.expectEqualSlices(u32, &.{502}, trait.effects.items[0].get_payload(.hunter).?.core_role_uids.items);
        }
    };
    try std.testing.expect(saw_restored);
    try Steps.move(&session, a, 504, 3);
    try Steps.cores(state, &.{ 502, 501 }); // Authored four-trait count is2.
    const entry_index = SessionTest.messageCount(&kcp);
    try SessionTest.request(&session, 8722, &.{});
    var entered = try SessionTest.response(TestWire.EnterBattleStageScRsp, &kcp, entry_index, 8719, a);
    defer entered.deinit();
    try std.testing.expectEqual(@as(u32, 0), entered.retcode);
    const hunter_trait = for (entered.battle_info.?.grid_fight_data.?.traits.items) |trait| {
        if (trait.team_trait_id == 1002) break trait;
    } else return error.MissingHunterTrait;
    const selected = for (hunter_trait.effects.items) |effect| {
        if (effect.get_payload(.hunter)) |value| break value;
    } else return error.MissingHunterEffect;
    try std.testing.expectEqualSlices(u32, &.{ 1006, 1005 }, selected.core_role_ids.items);
    state.clearBattle();
    state.active.?.preparation_ready = true;
    try Steps.move(&session, a, 502, 15);
    try Steps.cores(state, &.{501});
    try Steps.move(&session, a, 504, 14);
    try Steps.cores(state, &.{501});
    const clear_index = SessionTest.messageCount(&kcp);
    try Steps.move(&session, a, 501, 16);
    try Steps.cores(state, &.{});
    var cleared = try SessionTest.response(TestWire.SyncUpdateResultScNotify, &kcp, clear_index + 1, 8711, a);
    defer cleared.deinit();
    var saw_clear = false;
    for (cleared.sources.items) |source| for (source.updates.items) |delta| {
        if (delta.get_payload_ptr(.trait_effect)) |effect| if (effect.trait_id == 1002) {
            saw_clear = true;
            try std.testing.expectEqual(@as(usize, 0), effect.effect.?.get_payload(.hunter).?.core_role_uids.items.len);
        };
    };
    try std.testing.expect(saw_clear);
    var unchanged = TestWire.SyncUpdateResultScNotify.init(a);
    defer unchanged.deinit();
    try std.testing.expect(!try Hunter.synchronize(state, a, config.activity_module_id, &unchanged));
    try std.testing.expectEqual(@as(usize, 0), unchanged.sources.items.len);
}

test "GridFight Partner selection restores UID state inherits class and copies eligible equipment in battle" {
    const a = std.testing.allocator;
    const State = @import("GridFightState.zig");
    const Partner = @import("GridFightPartner.zig");
    const Save = @import("GridFightSave.zig");
    const Operation = protocol.client.grid_fight_elation;
    var cache: ConfigCache = undefined;
    cache.grid_fight_config = try Config.load(a, "../resources/GridFightSeasonModule.json", "../resources/GridFightDivisionInfo.json");
    defer cache.grid_fight_config.?.deinit();
    cache.game_config.avatar_config = std.ArrayList(@import("data/game_config.zig").Avatar).init(a);
    cache.trial_config = try @import("TrialState.zig").load(a, "../resources/TrialAvatarConfig.json");
    defer cache.trial_config.?.deinit();
    const config = &cache.grid_fight_config.?;
    config.bootstrap.?.test_mode.enabled = false;
    config.bootstrap.?.orb.all_colors = false;
    var context: u8 = 0;
    var kcp = try Kcp.init(a, 1, 2, &context, unexpectedOutput);
    defer kcp.deinit();
    var session = Session.init(std.net.Address.initIp4(.{ 127, 0, 0, 1 }, 0), &kcp, a, a, &cache);
    defer session.deinit();
    const state = &session.grid_fight_state;
    try state.start(a, config.*, .{ .season_id = config.season_id, .division_id = config.division_id });
    state.active.?.selected_portal_id = 109;
    state.active.?.round_begin_handled = true;
    state.active.?.preparation_ready = true;
    state.active.?.forge_count = 0;
    state.active.?.role_max_num = 6;
    state.active.?.equipment.clearRetainingCapacity();
    const roles = [_]State.Role{
        .{ .uid = 901, .role_id = 1510, .star = 1, .pos_index = 14 },
        .{ .uid = 902, .role_id = 1213, .star = 1, .pos_index = 15 },
        .{ .uid = 903, .role_id = 1313, .star = 1, .pos_index = 16 },
    };
    @memcpy(state.active.?.roles[0..roles.len], &roles);
    state.active.?.role_count = roles.len;
    state.active.?.next_role_uid = 1000;
    // Emblem occurs first in the client's worn list, but must not be copied.
    for ([_]u32{ 35051001, 350201, 35030101 }) |id| {
        _ = try state.addEquipment(id, 0);
        state.active.?.equipment.items[state.active.?.equipment.items.len - 1].role_uid = 903;
    }
    var move = TestWire.UpdatePosCsReq.init(a);
    defer move.deinit();
    try move.positions.appendSlice(&.{ .{ .uid = 901, .pos_index = 1 }, .{ .uid = 902, .pos_index = 5 }, .{ .uid = 903, .pos_index = 6 } });
    const moved_bytes = try move.encode(a);
    defer a.free(moved_bytes);
    const moved_index = SessionTest.messageCount(&kcp);
    try SessionTest.request(&session, 8743, moved_bytes);
    var moved = try SessionTest.response(TestWire.UpdatePosScRsp, &kcp, moved_index, 8543, a);
    defer moved.deinit();
    try std.testing.expectEqual(@as(u32, 0), moved.retcode);
    const action_id = state.active.?.partner_state.action_id;
    try std.testing.expect(action_id != 0);
    var opened = try SessionTest.response(TestWire.SyncUpdateResultScNotify, &kcp, moved_index + 1, 8711, a);
    defer opened.deinit();
    var saw_pending = false;
    for (opened.sources.items) |source| for (source.updates.items) |update| {
        if (update.get_payload_ptr(.pending_action)) |action| if (action.get_payload_ptr(.partner_selection)) |selection| {
            saw_pending = true;
            try std.testing.expectEqual(action_id, action.action_id);
            try std.testing.expectEqual(@as(u32, 3007), selection.trait_id);
            try std.testing.expectEqual(@as(u32, 30071), selection.effect_id);
            try std.testing.expectEqualSlices(u32, &.{ 902, 903 }, selection.role_uids.items);
        };
    };
    try std.testing.expect(saw_pending);
    const selection = TestWire.HandlePendingActionCsReq{ .action_id = action_id, .payload = .{ .select_partner = .{ .role_id = 1213 } } };
    const selection_bytes = try selection.encode(a);
    defer a.free(selection_bytes);
    const select_index = SessionTest.messageCount(&kcp);
    try SessionTest.request(&session, 8477, selection_bytes);
    const selected_ack = try SessionTest.response(TestWire.HandlePendingActionScRsp, &kcp, select_index, 8757, a);
    try std.testing.expectEqual(@as(u32, 0), selected_ack.retcode);
    try std.testing.expectEqual(@as(u32, 902), state.active.?.partner_state.chosen_uid);
    const repeated_index = SessionTest.messageCount(&kcp);
    try SessionTest.request(&session, 8477, selection_bytes);
    try std.testing.expectEqual(repeated_index + 1, SessionTest.messageCount(&kcp));
    const edit = Operation.TraitUpdateCsReq{ .trait_id = 3007, .effect_id = 30071, .payload = .{ .partner = .{ .role_id = 1313 } } };
    const edit_bytes = try edit.encode(a);
    defer a.free(edit_bytes);
    const edit_index = SessionTest.messageCount(&kcp);
    try SessionTest.request(&session, 8762, edit_bytes);
    var delta = try SessionTest.response(TestWire.SyncUpdateResultScNotify, &kcp, edit_index, 8711, a);
    defer delta.deinit();
    try std.testing.expectEqual(@as(u32, 903), delta.sources.items[0].updates.items[0].get_payload(.trait_effect).?.effect.?.get_payload(.partner).?.role_uid);
    const edit_ack = try SessionTest.response(Operation.TraitUpdateScRsp, &kcp, edit_index + 1, 8485, a);
    try std.testing.expectEqual(@as(u32, 0), edit_ack.retcode);
    const saved = try Save.encode(a, state, &session.grid_fight_formations, config.*);
    defer a.free(saved);
    try Save.decode(a, saved, state, &session.grid_fight_formations, config.*);
    try std.testing.expectEqual(@as(u32, 903), state.active.?.partner_state.chosen_uid);
    var info = (try state.makeInfo(a, config.activity_module_id)).?;
    defer info.deinit();
    var saw_state = false;
    for (info.components.items) |component| if (component.get_payload_ptr(.traits)) |traits| {
        for (traits.traits.items) |trait| if (trait.trait_id == 3007) {
            saw_state = true;
            try std.testing.expectEqual(@as(u32, 903), trait.effects.items[0].get_payload(.partner).?.role_uid);
        };
    };
    try std.testing.expect(saw_state);
    const entry_index = SessionTest.messageCount(&kcp);
    try SessionTest.request(&session, 8722, &.{});
    var entered = try SessionTest.response(TestWire.EnterBattleStageScRsp, &kcp, entry_index, 8719, a);
    defer entered.deinit();
    try std.testing.expectEqual(@as(u32, 0), entered.retcode);
    const grid = entered.battle_info.?.grid_fight_data.?;
    const partner_trait = for (grid.traits.items) |value| {
        if (value.team_trait_id == 3007) break value;
    } else return error.MissingPartnerBattleTrait;
    try std.testing.expectEqual(@as(u32, 2602), partner_trait.sub_trait_id);
    try std.testing.expectEqual(@as(u32, 1313), partner_trait.effects.items[0].get_payload(.partner).?.role_id);
    var saw_inherited = false;
    for (grid.traits.items) |trait| for (trait.members.items) |member| {
        if (member.role_id != 1510) continue;
        if (trait.team_trait_id == 2004) saw_inherited = true;
        // Origins and the previous partner's class must not leak across edits.
        try std.testing.expect(trait.team_trait_id != 1010 and trait.team_trait_id != 1007 and trait.team_trait_id != 2011);
    };
    try std.testing.expect(saw_inherited);
    const owner = for (grid.roles.items) |value| {
        if (value.role_id == 1510) break value;
    } else return error.MissingPartnerOwner;
    try std.testing.expectEqual(@as(usize, 1), owner.equipment.items.len);
    try std.testing.expectEqual(@as(u32, 350201), owner.equipment.items[0].item_id);
    try std.testing.expectEqual(@as(u32, 2), owner.equipment.items[0].source_type);
    try std.testing.expectEqual(@as(u32, 0), owner.equipment.items[0].uid);
    try std.testing.expectEqual(@as(usize, 3), state.active.?.equipment.items.len);
    state.clearBattle();
    state.active.?.preparation_ready = true;
    // Ordinary move routing clears the selected UID and requests a new partner.
    var bench = TestWire.UpdatePosCsReq.init(a);
    defer bench.deinit();
    try bench.positions.append(.{ .uid = 903, .pos_index = 16 });
    const bench_bytes = try bench.encode(a);
    defer a.free(bench_bytes);
    const bench_index = SessionTest.messageCount(&kcp);
    try SessionTest.request(&session, 8743, bench_bytes);
    var benched = try SessionTest.response(TestWire.SyncUpdateResultScNotify, &kcp, bench_index + 1, 8711, a);
    defer benched.deinit();
    var cleared = false;
    for (benched.sources.items) |source| for (source.updates.items) |update| {
        if (update.get_payload_ptr(.trait_effect)) |effect| if (effect.trait_id == 3007) {
            cleared = effect.effect.?.get_payload(.partner).?.role_uid == 0;
        };
    };
    try std.testing.expect(cleared);
    try std.testing.expect(Partner.hasPending(state.active.?.partner_state));
}

test "GridFight conditional role options synchronize identity merges stock save and battle" {
    const a = std.testing.allocator;
    const State = @import("GridFightState.zig");
    const Save = @import("GridFightSave.zig");
    var cache: ConfigCache = undefined;
    cache.grid_fight_config = try Config.load(a, "../resources/GridFightSeasonModule.json", "../resources/GridFightDivisionInfo.json");
    defer cache.grid_fight_config.?.deinit();
    cache.game_config.avatar_config = std.ArrayList(@import("data/game_config.zig").Avatar).init(a);
    cache.trial_config = try @import("TrialState.zig").load(a, "../resources/TrialAvatarConfig.json");
    defer cache.trial_config.?.deinit();
    const config = &cache.grid_fight_config.?;
    config.bootstrap.?.test_mode.enabled = false;
    config.bootstrap.?.orb.all_colors = false;
    var context: u8 = 0;
    var kcp = try Kcp.init(a, 1, 2, &context, unexpectedOutput);
    defer kcp.deinit();
    var session = Session.init(std.net.Address.initIp4(.{ 127, 0, 0, 1 }, 0), &kcp, a, a, &cache);
    defer session.deinit();
    const state = &session.grid_fight_state;
    try state.start(a, config.*, .{ .season_id = config.season_id, .division_id = config.division_id });
    state.active.?.selected_portal_id = 109;
    state.active.?.round_begin_handled = true;
    state.active.?.preparation_ready = true;
    state.active.?.forge_count = 0;
    state.active.?.role_max_num = 8;
    state.active.?.equipment.clearRetainingCapacity();
    // Other deployed roles contribute raw2006=3 vs1005=1. Bronya
    // cannot bias the choice with her current form. Old mixed copies must merge.
    const roles = [_]State.Role{
        .{ .uid = 101, .role_id = 11011, .star = 2, .pos_index = 14 },
        .{ .uid = 102, .role_id = 11012, .star = 2, .pos_index = 15 },
        .{ .uid = 103, .role_id = 11011, .star = 2, .pos_index = 16 },
        .{ .uid = 201, .role_id = 8007, .star = 1, .pos_index = 17 },
        .{ .uid = 202, .role_id = 8007, .star = 1, .pos_index = 18 },
        .{ .uid = 301, .role_id = 1205, .star = 1, .pos_index = 5 },
        .{ .uid = 302, .role_id = 1212, .star = 1, .pos_index = 6 },
        .{ .uid = 303, .role_id = 1404, .star = 1, .pos_index = 7 },
        .{ .uid = 304, .role_id = 1102, .star = 1, .pos_index = 8 },
    };
    @memcpy(state.active.?.roles[0..roles.len], &roles);
    state.active.?.role_count = roles.len;
    state.active.?.next_role_uid = 1000;
    try state.active.?.augments.append(104001);
    const initial_gold = state.active.?.gold;
    _ = try state.addEquipment(35030101, 0);
    state.active.?.equipment.items[0].role_uid = 101;
    const equipment_uid = state.active.?.equipment.items[0].info.uid;
    state.active.?.shop_offers[0] = .{ .role_id = 11011, .star = 1, .price = 5 };
    var move = TestWire.UpdatePosCsReq.init(a);
    defer move.deinit();
    try move.positions.appendSlice(&.{ .{ .uid = 101, .pos_index = 1 }, .{ .uid = 201, .pos_index = 9 } });
    const moved_bytes = try move.encode(a);
    defer a.free(moved_bytes);
    const moved_index = SessionTest.messageCount(&kcp);
    try SessionTest.request(&session, 8743, moved_bytes);
    var moved = try SessionTest.response(TestWire.UpdatePosScRsp, &kcp, moved_index, 8543, a);
    defer moved.deinit();
    try std.testing.expectEqual(@as(u32, 0), moved.retcode);
    var delta = try SessionTest.response(TestWire.SyncUpdateResultScNotify, &kcp, moved_index + 1, 8711, a);
    defer delta.deinit();
    var saw_options = false;
    var moved_role_updates: usize = 0;
    for (delta.sources.items) |source| for (source.updates.items) |update| {
        if (update.get_payload_ptr(.update_role)) |role| if (role.uid == 101) {
            moved_role_updates += 1;
            if (moved_role_updates == 1) {
                try std.testing.expectEqual(@as(u32, 11011), role.role_id);
                try std.testing.expectEqual(@as(u32, 2), role.star);
            } else {
                try std.testing.expect(saw_options);
                try std.testing.expectEqual(@as(u32, 11012), role.role_id);
                try std.testing.expectEqual(@as(u32, 3), role.star);
            }
            try std.testing.expectEqualSlices(u32, &.{equipment_uid}, role.equipment_uids.items);
        };
        if (update.get_payload_ptr(.role_options)) |options| {
            saw_options = true;
            try std.testing.expectEqual(@as(usize, 2), options.options.items.len);
            try std.testing.expectEqual(@as(u32, 11012), options.options.items[0].selected_role_id);
            try std.testing.expectEqualSlices(u32, &.{ 11011, 11012 }, options.options.items[0].role_ids.items);
            try std.testing.expectEqual(@as(u32, 8009), options.options.items[1].selected_role_id);
        }
    };
    try std.testing.expect(saw_options);
    var counterpart_updates: u8 = 0;
    for (delta.sources.items) |source| for (source.updates.items) |update| {
        const modifier = update.get_payload(.modifier) orelse continue;
        const unlock = modifier.get_payload(.unlock_trait_member) orelse continue;
        if (unlock.trait_id == 1005) {
            try std.testing.expectEqualSlices(u32, &.{11012}, unlock.role_ids.items);
            counterpart_updates |= 1;
        } else if (unlock.trait_id == 2006) {
            try std.testing.expectEqualSlices(u32, &.{11011}, unlock.role_ids.items);
            counterpart_updates |= 2;
        }
    };
    try std.testing.expectEqual(@as(u8, 3), counterpart_updates);
    try std.testing.expectEqual(@as(usize, 2), moved_role_updates);
    // Identity reconciliation produces a real three-star merge. Its existing
    // 104001 reward must be paid before another user action, and only once.
    try std.testing.expectEqual(initial_gold + 5, state.active.?.gold);
    try std.testing.expectEqual(@as(u32, 0), state.active.?.economy_effects.three_star_merges);
    var saw_merge_reward = false;
    for (delta.sources.items) |source| {
        if (source.source_kind == 10 and std.mem.indexOfScalar(u32, source.source_args.items, 104001) != null) saw_merge_reward = true;
    }
    try std.testing.expect(saw_merge_reward);
    try std.testing.expectEqual(@as(usize, 7), state.active.?.role_count);
    try std.testing.expectEqual(@as(u32, 11012), state.active.?.shop_offers[0].role_id);
    const stock = @import("GridFightShopStock.zig").fromCurrent(&state.active.?);
    try std.testing.expectEqual(@as(u32, 0), stock.remaining(11011));
    try std.testing.expectEqual(@as(u32, 0), stock.remaining(11012));
    var reward_roles = try config.rewards.?.stageRolesWithOptions(a, &config.shop.?, null, state.active.?.role_options);
    defer reward_roles.deinit();
    var saw_reward_form = false;
    for (reward_roles.items) |role| {
        try std.testing.expect(role.role_id != 11011 and role.role_id != 8007);
        if (role.role_id != 11012) continue;
        saw_reward_form = true;
        try std.testing.expect(std.mem.indexOfScalar(u32, role.traits, 2006) != null);
        try std.testing.expect(std.mem.indexOfScalar(u32, role.traits, 1005) == null);
    }
    try std.testing.expect(saw_reward_form);
    const saved = try Save.encode(a, state, &session.grid_fight_formations, config.*);
    defer a.free(saved);
    try Save.decode(a, saved, state, &session.grid_fight_formations, config.*);
    try std.testing.expectEqual(@as(u32, 11012), @import("GridFightRoleStages.zig").resolve(&state.active.?, 11011));
    try std.testing.expectEqual(@as(u32, 8009), @import("GridFightRoleStages.zig").resolve(&state.active.?, 8007));
    var info = (try state.makeInfo(a, config.activity_module_id)).?;
    defer info.deinit();
    var saw_snapshot = false;
    for (info.components.items) |component| if (component.get_payload_ptr(.traits)) |traits| {
        saw_snapshot = true;
        try std.testing.expectEqual(@as(u32, 11012), traits.role_options.items[0].selected_role_id);
        try std.testing.expectEqual(@as(u32, 8009), traits.role_options.items[1].selected_role_id);
    };
    try std.testing.expect(saw_snapshot);
    var restored_counterparts: u8 = 0;
    for (info.modifiers.?.modifiers.items) |modifier| {
        const unlock = modifier.get_payload(.unlock_trait_member) orelse continue;
        if (unlock.trait_id == 1005) {
            try std.testing.expectEqualSlices(u32, &.{11012}, unlock.role_ids.items);
            restored_counterparts |= 1;
        } else if (unlock.trait_id == 2006) {
            try std.testing.expectEqualSlices(u32, &.{11011}, unlock.role_ids.items);
            restored_counterparts |= 2;
        }
    }
    try std.testing.expectEqual(@as(u8, 3), restored_counterparts);
    const entry_index = SessionTest.messageCount(&kcp);
    try SessionTest.request(&session, 8722, &.{});
    var entered = try SessionTest.response(TestWire.EnterBattleStageScRsp, &kcp, entry_index, 8719, a);
    defer entered.deinit();
    try std.testing.expectEqual(@as(u32, 0), entered.retcode);
    var saw_bronya = false;
    var saw_trailblazer = false;
    for (entered.battle_info.?.grid_fight_data.?.roles.items) |role| {
        if (role.uid == 101) {
            saw_bronya = true;
            try std.testing.expectEqual(@as(u32, 11012), role.role_id);
        }
        if (role.uid == 201) {
            saw_trailblazer = true;
            try std.testing.expectEqual(@as(u32, 8009), role.role_id);
        }
    }
    try std.testing.expect(saw_bronya and saw_trailblazer);
    var battle_counterparts: u8 = 0;
    for (entered.battle_info.?.grid_fight_data.?.traits.items) |trait| {
        for (trait.members.items) |member| {
            if (member.role_id != 11012) continue;
            if (trait.team_trait_id == 1005) battle_counterparts |= 1;
            if (trait.team_trait_id == 2006) battle_counterparts |= 2;
        }
    }
    try std.testing.expectEqual(@as(u8, 3), battle_counterparts);
    state.clearBattle();
    state.active.?.preparation_ready = true;
    // Remove2006 helpers: other members contribute2006=0 vs1005=1, so choose base.
    // Move the deployed Trailblazer to Front, and normalize its bench copy too.
    var revert = TestWire.UpdatePosCsReq.init(a);
    defer revert.deinit();
    try revert.positions.appendSlice(&.{ .{ .uid = 301, .pos_index = 19 }, .{ .uid = 302, .pos_index = 20 }, .{ .uid = 303, .pos_index = 21 }, .{ .uid = 201, .pos_index = 2 } });
    const revert_bytes = try revert.encode(a);
    defer a.free(revert_bytes);
    try SessionTest.request(&session, 8743, revert_bytes);
    try std.testing.expectEqual(@as(u32, 11011), state.active.?.role_options.resolve(11012));
    try std.testing.expectEqual(@as(u32, 8007), state.active.?.role_options.resolve(8009));
    for (state.active.?.roles[0..state.active.?.role_count]) |role| {
        if (role.uid == 101) {
            try std.testing.expectEqual(@as(u32, 11011), role.role_id);
            try std.testing.expectEqual(@as(u32, 3), role.star);
        }
        if (role.uid == 201 or role.uid == 202) try std.testing.expectEqual(@as(u32, 8007), role.role_id);
    }
    var unchanged = TestWire.SyncUpdateResultScNotify.init(a);
    defer unchanged.deinit();
    try std.testing.expect(!try @import("GridFightRoleSwitch.zig").synchronize(state, a, config.*, &unchanged));
    try std.testing.expectEqual(@as(usize, 0), unchanged.sources.items.len);
    try std.testing.expectEqual(initial_gold + 5, state.active.?.gold);
    // Bronya stays deployed: only newly deployed related helpers change.
    // Each position request must recompute immediately, before any battle entry.
    const helpers = [_]u32{ 301, 302, 303 };
    for (helpers, 0..) |uid, i| {
        var helper_move = TestWire.UpdatePosCsReq.init(a);
        defer helper_move.deinit();
        try helper_move.positions.append(.{ .uid = uid, .pos_index = @intCast(5 + i) });
        const helper_bytes = try helper_move.encode(a);
        defer a.free(helper_bytes);
        const helper_index = SessionTest.messageCount(&kcp);
        try SessionTest.request(&session, 8743, helper_bytes);
        var helper_delta = try SessionTest.response(TestWire.SyncUpdateResultScNotify, &kcp, helper_index + 1, 8711, a);
        defer helper_delta.deinit();
        try std.testing.expect(!state.hasLiveBattle());
        try std.testing.expectEqual(@as(u32, 11012), state.active.?.role_options.resolve(11011));
        if (i == 0) {
            var saw_immediate_switch = false;
            for (helper_delta.sources.items) |src| for (src.updates.items) |update| if (update.get_payload_ptr(.update_role)) |role| if (role.uid == 101) {
                saw_immediate_switch = true;
                try std.testing.expectEqual(@as(u32, 11012), role.role_id);
            };
            try std.testing.expect(saw_immediate_switch);
        }
    }
    // A one-to-one tie follows the last related entrant, not current-form
    // self-membership or a fixed BaseRoleID. Re-entry changes that preference.
    var tie_move = TestWire.UpdatePosCsReq.init(a);
    defer tie_move.deinit();
    try tie_move.positions.appendSlice(&.{ .{ .uid = 302, .pos_index = 20 }, .{ .uid = 303, .pos_index = 21 } });
    const tie_bytes = try tie_move.encode(a);
    defer a.free(tie_bytes);
    try SessionTest.request(&session, 8743, tie_bytes);
    try std.testing.expectEqual(@as(u32, 11012), state.active.?.role_options.resolve(11011));
    var bel_bench = TestWire.UpdatePosCsReq.init(a);
    defer bel_bench.deinit();
    try bel_bench.positions.append(.{ .uid = 304, .pos_index = 22 });
    const bel_bench_bytes = try bel_bench.encode(a);
    defer a.free(bel_bench_bytes);
    try SessionTest.request(&session, 8743, bel_bench_bytes);
    var bel_enter = TestWire.UpdatePosCsReq.init(a);
    defer bel_enter.deinit();
    try bel_enter.positions.append(.{ .uid = 304, .pos_index = 8 });
    const bel_enter_bytes = try bel_enter.encode(a);
    defer a.free(bel_enter_bytes);
    try SessionTest.request(&session, 8743, bel_enter_bytes);
    try std.testing.expectEqual(@as(u32, 11011), state.active.?.role_options.resolve(11012));
    const tied_save = try Save.encode(a, state, &session.grid_fight_formations, config.*);
    defer a.free(tied_save);
    try Save.decode(a, tied_save, state, &session.grid_fight_formations, config.*);
    try std.testing.expectEqual(@as(u32, 11011), state.active.?.role_options.resolve(11012));
    var on_board_move = TestWire.UpdatePosCsReq.init(a);
    defer on_board_move.deinit();
    try on_board_move.positions.append(.{ .uid = 301, .pos_index = 6 });
    const on_board_bytes = try on_board_move.encode(a);
    defer a.free(on_board_bytes);
    try SessionTest.request(&session, 8743, on_board_bytes);
    try std.testing.expectEqual(@as(u32, 11011), state.active.?.role_options.resolve(11012));
    var blood_move = TestWire.UpdatePosCsReq.init(a);
    defer blood_move.deinit();
    try blood_move.positions.append(.{ .uid = 304, .pos_index = 22 });
    const blood_bytes = try blood_move.encode(a);
    defer a.free(blood_bytes);
    try SessionTest.request(&session, 8743, blood_bytes);
    try std.testing.expectEqual(@as(u32, 11012), state.active.?.role_options.resolve(11011));
    var stable = TestWire.SyncUpdateResultScNotify.init(a);
    defer stable.deinit();
    try std.testing.expect(!try @import("GridFightRoleSwitch.zig").synchronize(state, a, config.*, &stable));
    try std.testing.expectEqual(@as(usize, 0), stable.sources.items.len);
    // Enter Belobog last to select its form, then withdraw every other deployed
    // role. A lone Bronya must become a real blood member, not retain Belobog.
    try SessionTest.request(&session, 8743, bel_enter_bytes);
    try std.testing.expectEqual(@as(u32, 11011), state.active.?.role_options.resolve(11012));
    var solo = TestWire.UpdatePosCsReq.init(a);
    defer solo.deinit();
    try solo.positions.appendSlice(&.{ .{ .uid = 201, .pos_index = 17 }, .{ .uid = 301, .pos_index = 19 }, .{ .uid = 304, .pos_index = 22 } });
    const solo_bytes = try solo.encode(a);
    defer a.free(solo_bytes);
    try SessionTest.request(&session, 8743, solo_bytes);
    try std.testing.expectEqual(@as(u32, 11012), state.active.?.role_options.resolve(11011));
    const solo_role = for (state.active.?.roles[0..state.active.?.role_count]) |role| {
        if (role.uid == 101) break role;
    } else return error.MissingBronya;
    var solo_traits = try state.active.?.battle_trait_rules.build(a, &.{.{ .uid = solo_role.uid, .role_id = solo_role.role_id, .pos_index = solo_role.pos_index }}, &.{}, config.activity_module_id);
    defer @import("GridFightBattleTraits.zig").deinitTraits(&solo_traits);
    var solo_counts: u8 = 0;
    for (solo_traits.items) |trait| {
        if (trait.team_trait_id != 1005 and trait.team_trait_id != 2006) continue;
        try std.testing.expectEqual(@as(usize, 1), trait.members.items.len);
        try std.testing.expectEqual(@as(u32, 11012), trait.members.items[0].role_id);
        solo_counts |= if (trait.team_trait_id == 1005) @as(u8, 1) else 2;
    }
    try std.testing.expectEqual(@as(u8, 3), solo_counts);
    // Both identities supply exactly one opposite-faction contribution, and a
    // bench copy supplies neither. The shared table prevents asymmetric fixes.
    for ([_]u32{ 11011, 11012 }) |identity| {
        var traits_for_form = try state.active.?.battle_trait_rules.build(a, &.{ .{ .uid = 1, .role_id = identity, .pos_index = 1 }, .{ .uid = 2, .role_id = identity, .pos_index = 14 } }, &.{}, config.activity_module_id);
        defer @import("GridFightBattleTraits.zig").deinitTraits(&traits_for_form);
        var factions: u8 = 0;
        for (traits_for_form.items) |trait| {
            if (trait.team_trait_id != 1005 and trait.team_trait_id != 2006) continue;
            try std.testing.expectEqual(@as(usize, 1), trait.members.items.len);
            try std.testing.expectEqual(identity, trait.members.items[0].role_id);
            factions |= if (trait.team_trait_id == 1005) @as(u8, 1) else 2;
        }
        try std.testing.expectEqual(@as(u8, 3), factions);
    }
}

test "GridFight FatePray selection restores task objects completes and pays once" {
    const a = std.testing.allocator;
    const State = @import("GridFightState.zig");
    const Pray = @import("GridFightFatePray.zig");
    const Save = @import("GridFightSave.zig");
    var cache: ConfigCache = undefined;
    cache.grid_fight_config = try Config.load(a, "../resources/GridFightSeasonModule.json", "../resources/GridFightDivisionInfo.json");
    defer cache.grid_fight_config.?.deinit();
    const config = &cache.grid_fight_config.?;
    config.bootstrap.?.test_mode.enabled = false;
    config.bootstrap.?.orb.all_colors = false;
    var context: u8 = 0;
    var kcp = try Kcp.init(a, 1, 2, &context, unexpectedOutput);
    defer kcp.deinit();
    var session = Session.init(std.net.Address.initIp4(.{ 127, 0, 0, 1 }, 0), &kcp, a, a, &cache);
    defer session.deinit();
    const state = &session.grid_fight_state;
    try state.start(a, config.*, .{ .season_id = config.season_id, .division_id = config.division_id });
    state.active.?.selected_portal_id = 1202;
    state.active.?.round_begin_handled = true;
    state.active.?.preparation_ready = true;
    state.active.?.forge_count = 0;
    state.active.?.role_max_num = 6;
    state.active.?.equipment.clearRetainingCapacity();
    const roles = [_]State.Role{
        .{ .uid = 801, .role_id = 1508, .star = 1, .pos_index = 14 },
        .{ .uid = 802, .role_id = 1509, .star = 1, .pos_index = 15 },
    };
    @memcpy(state.active.?.roles[0..roles.len], &roles);
    state.active.?.role_count = roles.len;
    state.active.?.next_role_uid = 1000;
    var move = TestWire.UpdatePosCsReq.init(a);
    defer move.deinit();
    try move.positions.appendSlice(&.{ .{ .uid = 801, .pos_index = 1 }, .{ .uid = 802, .pos_index = 5 } });
    const moved_bytes = try move.encode(a);
    defer a.free(moved_bytes);
    const moved_index = SessionTest.messageCount(&kcp);
    // This case follows one particular authored task. Restrict this offer's
    // input rather than assuming the random three-option pool always draws it.
    const pray_quests = state.active.?.battle_trait_rules.pray_quests.value;
    const trial_index = for (pray_quests, 0..) |q, index| {
        if (q.ID == 7320002) break index;
    } else return error.MissingPrayTestTask;
    state.active.?.battle_trait_rules.pray_quests.value = pray_quests[trial_index .. trial_index + 1];
    try SessionTest.request(&session, 8743, moved_bytes);
    state.active.?.battle_trait_rules.pray_quests.value = pray_quests;
    var moved = try SessionTest.response(TestWire.UpdatePosScRsp, &kcp, moved_index, 8543, a);
    defer moved.deinit();
    try std.testing.expectEqual(@as(u32, 0), moved.retcode);
    const action_id = state.active.?.fate_pray_state.action_id;
    try std.testing.expect(action_id != 0);
    var offered = try SessionTest.response(TestWire.SyncUpdateResultScNotify, &kcp, moved_index + 1, 8711, a);
    defer offered.deinit();
    var saw_option = false;
    for (offered.sources.items) |source| for (source.updates.items) |update| {
        if (update.get_payload(.pending_action)) |action| if (action.get_payload(.fate_pray_selection)) |selection| {
            for (selection.options.items) |option| if (option.quest_id == 7320002) {
                saw_option = true;
                try std.testing.expect(option.acceptable);
                try std.testing.expectEqual(@as(u32, 352601), option.reward.?.drops.items[0].drop_id);
            };
        };
    };
    try std.testing.expect(saw_option);
    const select = TestWire.HandlePendingActionCsReq{ .action_id = action_id, .payload = .{ .select_fate_pray = .{ .quest_id = 7320002 } } };
    const selected_bytes = try select.encode(a);
    defer a.free(selected_bytes);
    const select_index = SessionTest.messageCount(&kcp);
    try SessionTest.request(&session, 8477, selected_bytes);
    const ack = try SessionTest.response(TestWire.HandlePendingActionScRsp, &kcp, select_index, 8757, a);
    try std.testing.expectEqual(@as(u32, 0), ack.retcode);
    var accepted = try SessionTest.response(TestWire.SyncUpdateResultScNotify, &kcp, select_index + 1, 8711, a);
    defer accepted.deinit();
    var created = false;
    var selected = false;
    for (accepted.sources.items) |source| for (source.updates.items) |update| {
        if (update.get_payload(.pray_quest)) |q| if (q.change) |change| if (change == .add) {
            const task = change.add;
            created = true;
            try std.testing.expectEqual(@as(u32, 7320002), task.quest_id);
            try std.testing.expectEqual(@as(i32, 1), @intFromEnum(task.status));
            try std.testing.expectEqual(@as(u32, 0), task.progress);
        };
        if (update.get_payload(.trait_effect)) |effect| if (effect.effect.?.get_payload(.fate_pray)) |list| {
            try std.testing.expect(created); // Task manager lookup must succeed immediately.
            selected = true;
            try std.testing.expectEqualSlices(u32, &.{7320002}, list.quest_ids.items);
        };
    };
    try std.testing.expect(created and selected);
    const saved = try Save.encode(a, state, &session.grid_fight_formations, config.*);
    defer a.free(saved);
    try Save.decode(a, saved, state, &session.grid_fight_formations, config.*);
    var info = (try state.makeInfo(a, config.activity_module_id)).?;
    defer info.deinit();
    var saw_task = false;
    for (info.components.items) |component| if (component.get_payload(.pray_quest)) |manager| {
        try std.testing.expectEqual(@as(usize, 1), manager.quests.items.len);
        saw_task = true;
        try std.testing.expectEqual(@as(u32, 7320002), manager.quests.items[0].quest_id);
    };
    try std.testing.expect(saw_task);
    // Production grant path supplies a3-star copy; real move routing completes the authored condition.
    const granted = try state.addRole(1508, 3);
    const before_items = state.active.?.equipment.items.len;
    var promote = TestWire.UpdatePosCsReq.init(a);
    defer promote.deinit();
    try promote.positions.appendSlice(&.{ .{ .uid = 801, .pos_index = 14 }, .{ .uid = granted.role.uid, .pos_index = 1 } });
    const promoted_bytes = try promote.encode(a);
    defer a.free(promoted_bytes);
    const promoted_index = SessionTest.messageCount(&kcp);
    try SessionTest.request(&session, 8743, promoted_bytes);
    var completed = try SessionTest.response(TestWire.SyncUpdateResultScNotify, &kcp, promoted_index + 1, 8711, a);
    defer completed.deinit();
    var saw_complete = false;
    for (completed.sources.items) |source| for (source.updates.items) |update| {
        if (update.get_payload(.pray_quest)) |q| if (q.change) |change| if (change == .update) {
            const task = change.update;
            saw_complete = true;
            try std.testing.expectEqual(@as(i32, 3), @intFromEnum(task.status));
            try std.testing.expectEqual(@as(u32, 1), task.progress);
        };
    };
    try std.testing.expect(saw_complete);
    try std.testing.expectEqual(before_items + 1, state.active.?.equipment.items.len);
    try std.testing.expectEqual(@as(u32, 352601), state.active.?.equipment.items[state.active.?.equipment.items.len - 1].info.item_id);
    try SessionTest.request(&session, 8477, selected_bytes); // Retransmit must not pay again.
    const done = try Save.encode(a, state, &session.grid_fight_formations, config.*);
    defer a.free(done);
    try Save.decode(a, done, state, &session.grid_fight_formations, config.*);
    var unchanged = TestWire.SyncUpdateResultScNotify.init(a);
    defer unchanged.deinit();
    try std.testing.expect(!try Pray.synchronize(state, a, config.*, &unchanged));
    try std.testing.expectEqual(before_items + 1, state.active.?.equipment.items.len);
    // The second trial uses its authored60-coin condition. Full benches
    // preserve the contract's Archer in an Orb, including across reconnect.
    try std.testing.expect(!state.active.?.fate_pray_state.contract_rewarded);
    const second = state.active.?.fate_pray_state.count;
    state.active.?.fate_pray_state.entries[second] = .{ .quest_id = 7320030, .status = 1 };
    state.active.?.fate_pray_state.count += 1;
    state.active.?.gold = 60;
    for (14..23) |pos| {
        const occupied = for (state.active.?.roles[0..state.active.?.role_count]) |role| {
            if (role.pos_index == pos) break true;
        } else false;
        if (occupied) continue;
        const i = state.active.?.role_count;
        state.active.?.roles[i] = .{ .uid = @intCast(2000 + pos), .role_id = 1001, .star = 1, .pos_index = @intCast(pos) };
        state.active.?.role_count += 1;
    }
    const before_orbs = state.active.?.orbs.items.len;
    try std.testing.expect(try Pray.synchronize(state, a, config.*, &unchanged));
    try std.testing.expect(state.active.?.fate_pray_state.contract_rewarded);
    try std.testing.expectEqual(@as(u32, 3), state.active.?.fate_pray_state.entries[second].status);
    try std.testing.expectEqual(before_orbs + 1, state.active.?.orbs.items.len);
    try std.testing.expectEqual(@as(u32, 1015), state.active.?.orbs.items[before_orbs].reward.role_id);
    const contract_save = try Save.encode(a, state, &session.grid_fight_formations, config.*);
    defer a.free(contract_save);
    try Save.decode(a, contract_save, state, &session.grid_fight_formations, config.*);
    try std.testing.expect(!try Pray.synchronize(state, a, config.*, &unchanged));
    try std.testing.expectEqual(before_orbs + 1, state.active.?.orbs.items.len);
    // The10132 module has no HolyGrailPray effect; it must not open this selection.
    var other = config.*;
    other.activity_module_id = 7110501;
    state.active.?.fate_pray_state = .{};
    _ = try Pray.synchronize(state, a, other, &unchanged);
    try std.testing.expect(!Pray.hasPending(state.active.?.fate_pray_state));
    var other_info = (try state.makeInfo(a, other.activity_module_id)).?;
    defer other_info.deinit();
    for (other_info.components.items) |component| if (component.get_payload(.traits)) |traits| for (traits.traits.items) |trait| for (trait.effects.items) |effect| {
        try std.testing.expect(effect.get_payload(.fate_pray) == null);
    };
    // Acquiring the orange weapon must update the visible context immediately,
    // without requiring a reconnect or another full GetData query.
    var equipment_gain = TestWire.UpdateSource.init(a);
    defer equipment_gain.deinit();
    try state.applyGrant(a, config.*, .{ .item_id = 352802 }, &equipment_gain);
    const gain_bytes = try equipment_gain.encode(a);
    defer a.free(gain_bytes);
    var published = try TestWire.UpdateSource.decode(gain_bytes, a);
    defer published.deinit();
    var visible_stars: ?u32 = null;
    for (published.updates.items) |update| if (update.get_payload(.global_values)) |values| {
        for (values.values.items) |entry| {
            if (std.mem.eql(u8, entry.key.getSlice(), "GP_Avatar_Gilgamesh_01")) visible_stars = entry.value;
        }
    };
    try std.testing.expectEqual(@as(?u32, 200), visible_stars);
    try std.testing.expectEqual(@as(u32, 200), @import("GridFightGlobalValues.zig").getValue(state.active.?.global_values.items, "GP_Avatar_Gilgamesh_01"));
}

test "GridFight SilverWolf enhancement keeps implant choice optional and persists promotion" {
    const a = std.testing.allocator;
    const State = @import("GridFightState.zig");
    const Enhance = @import("GridFightEnhance.zig");
    const Save = @import("GridFightSave.zig");
    const Pick = struct {
        fn send(session: *Session, kcp: *Kcp, action_id: u32, id: u32) !void {
            const body = try (TestWire.HandlePendingActionCsReq{ .action_id = action_id, .payload = .{ .select_enhance = .{ .enhance_id = id } } }).encode(session.allocator);
            defer session.allocator.free(body);
            const index = SessionTest.messageCount(kcp);
            try SessionTest.request(session, 8477, body);
            const ack = try SessionTest.response(TestWire.HandlePendingActionScRsp, kcp, index, 8757, session.allocator);
            try std.testing.expectEqual(@as(u32, 0), ack.retcode);
        }
    };
    var cache: ConfigCache = undefined;
    cache.grid_fight_config = try Config.load(a, "../resources/GridFightSeasonModule.json", "../resources/GridFightDivisionInfo.json");
    defer cache.grid_fight_config.?.deinit();
    const config = &cache.grid_fight_config.?;
    config.bootstrap.?.test_mode.enabled = false;
    config.bootstrap.?.orb.all_colors = false;
    var context: u8 = 0;
    var kcp = try Kcp.init(a, 1, 2, &context, unexpectedOutput);
    defer kcp.deinit();
    var session = Session.init(std.net.Address.initIp4(.{ 127, 0, 0, 1 }, 0), &kcp, a, a, &cache);
    defer session.deinit();
    const state = &session.grid_fight_state;
    try state.start(a, config.*, .{ .season_id = config.season_id, .division_id = config.division_id });
    state.active.?.selected_portal_id = 109;
    state.active.?.preparation_ready = true;
    state.active.?.round_begin_handled = true;
    state.active.?.role_max_num = 6;
    state.active.?.forge_count = 0;
    state.active.?.equipment.clearRetainingCapacity();
    const roles = [_]State.Role{
        .{ .uid = 801, .role_id = 15061, .star = 2, .pos_index = 14 },
        .{ .uid = 802, .role_id = 15061, .star = 1, .pos_index = 15 },
    };
    @memcpy(state.active.?.roles[0..roles.len], &roles);
    state.active.?.role_count = roles.len;
    state.active.?.next_role_uid = 1000;
    var move = TestWire.UpdatePosCsReq.init(a);
    defer move.deinit();
    try move.positions.append(.{ .uid = 801, .pos_index = 1 });
    const bytes = try move.encode(a);
    defer a.free(bytes);
    const move_index = SessionTest.messageCount(&kcp);
    try SessionTest.request(&session, 8743, bytes);
    var moved = try SessionTest.response(TestWire.SyncUpdateResultScNotify, &kcp, move_index + 1, 8711, a);
    defer moved.deinit();
    var saw_action = false;
    for (moved.sources.items) |source| for (source.updates.items) |update| if (update.get_payload_ptr(.pending_action)) |action| if (action.get_payload_ptr(.enhance_selection)) |choice| {
        saw_action = true;
        try std.testing.expectEqual(@as(u32, 3006), choice.trait_id);
        try std.testing.expectEqual(@as(u32, 30061), choice.effect_id);
        try std.testing.expectEqual(@as(usize, 2), choice.option_ids.items.len);
        try std.testing.expectEqual(@as(u32, 8), choice.option_ids.items[0]);
    };
    try std.testing.expect(saw_action);
    try std.testing.expectEqual(@as(u32, 15061), state.active.?.roles[0].role_id);
    const frozen = state.active.?.enhance_state;
    const saved = try Save.encode(a, state, &session.grid_fight_formations, config.*);
    defer a.free(saved);
    try Save.decode(a, saved, state, &session.grid_fight_formations, config.*);
    try std.testing.expectEqualSlices(u32, &frozen.options, &state.active.?.enhance_state.options);
    const item_choice = frozen.options[1];
    var item_id: u32 = 0;
    for (state.active.?.battle_trait_rules.enhancements.value) |row| if (row.ID == item_choice) {
        item_id = @intFromFloat(row.EffectParamList[0].Value);
    };
    const before_items = state.active.?.equipment.items.len;
    try Pick.send(&session, &kcp, frozen.action_id, item_choice);
    try std.testing.expectEqual(@as(u32, 15061), state.active.?.roles[0].role_id);
    try std.testing.expectEqual(@as(u32, 2), state.active.?.roles[0].star);
    try std.testing.expectEqual(before_items + 1, state.active.?.equipment.items.len);
    try std.testing.expectEqual(item_id, state.active.?.equipment.items[before_items].info.item_id);
    try Pick.send(&session, &kcp, frozen.action_id, item_choice);
    try std.testing.expectEqual(before_items + 1, state.active.?.equipment.items.len);
    try std.testing.expect(!Enhance.hasPending(state.active.?.enhance_state));
    // A new2-star copy gets its own optional choice; the first one stays valid.
    const incoming = try state.addRole(15061, 2);
    const worn = try state.addEquipment(352302, 1);
    _ = try state.dressEquipment(.{ .role_uid = incoming.role.uid, .equipment_uid = worn.uid });
    for (&state.active.?.shop_offers) |*offer| offer.* = .{ .role_id = 15061, .price = 3 };
    state.active.?.shop_sold = 2;
    var swap = TestWire.UpdatePosCsReq.init(a);
    defer swap.deinit();
    try swap.positions.appendSlice(&.{ .{ .uid = 801, .pos_index = 14 }, .{ .uid = incoming.role.uid, .pos_index = 1 } });
    const swapped = try swap.encode(a);
    defer a.free(swapped);
    try SessionTest.request(&session, 8743, swapped);
    const promote_action = state.active.?.enhance_state.action_id;
    try std.testing.expect(promote_action != 0);
    const gold_before = state.active.?.gold;
    try Pick.send(&session, &kcp, promote_action, 8);
    const current = &state.active.?;
    try std.testing.expectEqual(@as(usize, 1), current.role_count);
    try std.testing.expectEqual(incoming.role.uid, current.roles[0].uid);
    try std.testing.expectEqual(@as(u32, 15062), current.roles[0].role_id);
    try std.testing.expectEqual(@as(u32, 1), current.roles[0].star);
    try std.testing.expectEqual(gold_before + 12, current.gold); // old2-star3copies + old1-star.
    try std.testing.expectEqual(@as(u32, 2), current.shop_sold);
    for (current.shop_offers, 0..) |offer, slot| {
        // A sold cell preserves its purchase history; only remaining goods switch.
        try std.testing.expectEqual(@as(u32, if (slot == 1) 15061 else 15062), offer.role_id);
        try std.testing.expectEqual(@as(u32, if (slot == 1) 3 else 4), offer.price);
    }
    for (current.equipment.items) |item| if (item.info.uid == worn.uid) try std.testing.expectEqual(incoming.role.uid, item.role_uid);
    for (config.shop.?.roles.items) |role| if (role.role_id == 15061) {
        const selected = config.shop.?.resolveRoleOptions(role, null, current.role_options).?;
        try std.testing.expectEqual(@as(u32, 15062), selected.role_id);
        try std.testing.expectEqual(@as(u32, 4), selected.rarity);
    };
    const promoted_save = try Save.encode(a, state, &session.grid_fight_formations, config.*);
    defer a.free(promoted_save);
    try Save.decode(a, promoted_save, state, &session.grid_fight_formations, config.*);
    try Pick.send(&session, &kcp, promote_action, 8);
    try std.testing.expectEqual(gold_before + 12, state.active.?.gold);
    try std.testing.expectEqual(@as(u32, 15062), state.active.?.role_options.resolve(15061));
    // Cassette text says +1 even if the wearer already belongs to that trait.
    // A second Hack replaces the worn one and preserves both inventory UIDs.
    const cassette = try state.addEquipment(352402, 1);
    const dress_index = SessionTest.messageCount(&kcp);
    const dress_bytes = try (TestWire.EquipDressCsReq{ .role_uid = incoming.role.uid, .equipment_uid = cassette.uid }).encode(a);
    defer a.free(dress_bytes);
    try SessionTest.request(&session, 8655, dress_bytes);
    const dressed = try SessionTest.response(TestWire.EquipDressScRsp, &kcp, dress_index, 8790, a);
    try std.testing.expectEqual(@as(u32, 0), dressed.retcode);
    var replaced = try SessionTest.response(TestWire.SyncUpdateResultScNotify, &kcp, dress_index + 1, 8711, a);
    defer replaced.deinit();
    var saw_replacement = false;
    for (replaced.sources.items) |src| for (src.updates.items) |update| if (update.get_payload_ptr(.update_role)) |role| if (role.uid == incoming.role.uid) {
        saw_replacement = true;
        try std.testing.expect(std.mem.indexOfScalar(u32, role.equipment_uids.items, cassette.uid) != null);
        try std.testing.expect(std.mem.indexOfScalar(u32, role.equipment_uids.items, worn.uid) == null);
    };
    try std.testing.expect(saw_replacement);
    for (state.active.?.equipment.items) |item| if (item.info.uid == worn.uid) try std.testing.expectEqual(@as(u32, 0), item.role_uid);
    var items = std.ArrayList(Traits.Item).init(a);
    defer items.deinit();
    for (state.active.?.equipment.items) |item| try items.append(.{ .uid = item.info.uid, .item_id = item.info.item_id, .role_uid = item.role_uid });
    var traits = try state.active.?.battle_trait_rules.build(a, &.{.{ .uid = incoming.role.uid, .role_id = 15062, .pos_index = 1 }}, items.items, config.activity_module_id);
    defer Traits.deinitTraits(&traits);
    const count = for (traits.items) |trait| {
        if (trait.team_trait_id == 2012) break trait.members.items.len;
    } else 0;
    try std.testing.expectEqual(@as(usize, 2), count);
    // Normal merging to2 stars at the new cost opens the next optional group.
    _ = try state.addRole(15062, 1);
    _ = try state.addRole(15062, 1);
    var next_move = TestWire.UpdatePosCsReq.init(a);
    defer next_move.deinit();
    try next_move.positions.append(.{ .uid = state.active.?.roles[0].uid, .pos_index = 1 });
    const next_bytes = try next_move.encode(a);
    defer a.free(next_bytes);
    try SessionTest.request(&session, 8743, next_bytes);
    const second = state.active.?.enhance_state;
    try std.testing.expect(second.action_id != 0);
    try std.testing.expectEqual(@as(u32, 13), second.options[0]);
    try Pick.send(&session, &kcp, second.action_id, 13);
    try std.testing.expectEqual(@as(u32, 15063), state.active.?.role_options.resolve(15061));
    try std.testing.expectEqual(@as(u32, 1), state.active.?.roles[0].star);
    // Cost promotion alone must not enable the3-star5-cost takeover.
    const Hp = protocol.client.grid_fight_enhance;
    const denied_index = SessionTest.messageCount(&kcp);
    try SessionTest.request(&session, 8606, &.{ 0x40, 25 }); // independent ratio#8 encoding.
    const denied = try SessionTest.response(Hp.SetMonsterHpRatioScRsp, &kcp, denied_index, 8445, a);
    try std.testing.expect(denied.retcode != 0);
    state.active.?.roles[0].star = 3;
    try SessionTest.request(&session, 8743, next_bytes);
    const ultimate = state.active.?.enhance_state;
    try std.testing.expect(ultimate.final_upgrade and ultimate.option_count == 1);
    try std.testing.expectEqual(@as(u32, 25), ultimate.options[0]);
    const ultimate_index = SessionTest.messageCount(&kcp);
    try Pick.send(&session, &kcp, ultimate.action_id, 25);
    var acquired = try SessionTest.response(TestWire.SyncUpdateResultScNotify, &kcp, ultimate_index + 1, 8711, a);
    defer acquired.deinit();
    for (acquired.sources.items) |src| for (src.updates.items) |update| if (update.get_payload(.modifier)) |modifier| {
        try std.testing.expect(modifier.get_payload(.monster_hp) == null);
    };
    try std.testing.expect(!state.active.?.enhance_state.ultra_unlocked);
    const glove = for (state.active.?.equipment.items) |item| {
        if (item.info.item_id == 352507) break item.info;
    } else return error.MissingGridFightTestGlove;
    // An old save may contain the erroneous acquisition-only flag. A glove
    // never actually worn must not restore a control panel or battle buff.
    state.active.?.enhance_state.ultra_unlocked = true;
    const unworn_save = try Save.encode(a, state, &session.grid_fight_formations, config.*);
    defer a.free(unworn_save);
    try Save.decode(a, unworn_save, state, &session.grid_fight_formations, config.*);
    try std.testing.expect(!state.active.?.enhance_state.ultra_unlocked);
    const unworn_index = SessionTest.messageCount(&kcp);
    try SessionTest.request(&session, 8606, &.{ 0x40, 25 });
    const unworn_ack = try SessionTest.response(Hp.SetMonsterHpRatioScRsp, &kcp, unworn_index, 8445, a);
    try std.testing.expect(unworn_ack.retcode != 0);
    var trials = try @import("TrialState.zig").load(a, "../resources/TrialAvatarConfig.json");
    defer trials.deinit();
    var unworn_battle = try @import("GridFightBattle.zig").build(a, &state.active.?, config, .{ .trials = &trials }, 706, 99);
    defer unworn_battle.deinit();
    for (unworn_battle.buff_list.items) |buff| try std.testing.expect(buff.id != 352507999);
    const wear_bytes = try (TestWire.EquipDressCsReq{ .role_uid = incoming.role.uid, .equipment_uid = glove.uid }).encode(a);
    defer a.free(wear_bytes);
    const wear_index = SessionTest.messageCount(&kcp);
    try SessionTest.request(&session, 8655, wear_bytes);
    const wear_ack = try SessionTest.response(TestWire.EquipDressScRsp, &kcp, wear_index, 8790, a);
    try std.testing.expectEqual(@as(u32, 0), wear_ack.retcode);
    var unlocked = try SessionTest.response(TestWire.SyncUpdateResultScNotify, &kcp, wear_index + 1, 8711, a);
    defer unlocked.deinit();
    var found_control = false;
    for (unlocked.sources.items) |src| for (src.updates.items) |update| if (update.get_payload_ptr(.modifier)) |modifier| if (modifier.get_payload_ptr(.monster_hp)) |hp| {
        found_control = true;
        try std.testing.expectEqual(@as(u32, 25), hp.enhance_id);
        try std.testing.expectEqual(@as(u32, 100), hp.current);
    };
    try std.testing.expect(found_control);
    const ratio_index = SessionTest.messageCount(&kcp);
    try SessionTest.request(&session, 8606, &.{ 0x40, 25 });
    const ack = try SessionTest.response(Hp.SetMonsterHpRatioScRsp, &kcp, ratio_index, 8445, a);
    try std.testing.expectEqual(@as(u32, 0), ack.retcode);
    var adjusted = try SessionTest.response(TestWire.SyncUpdateResultScNotify, &kcp, ratio_index + 1, 8711, a);
    defer adjusted.deinit();
    try std.testing.expectEqual(@as(u32, 25), adjusted.sources.items[0].updates.items[0].get_payload(.modifier).?.get_payload(.monster_hp).?.current);
    // All three native8606 UseGm operations are distinct from ratio changes.
    state.active.?.hp = 7;
    const gm_gold = state.active.?.gold;
    const gm_orbs = state.active.?.orbs.items.len;
    for ([_]u8{ 1, 2, 3 }) |option| {
        const gm_index = SessionTest.messageCount(&kcp);
        try SessionTest.request(&session, 8606, &.{ 0x70, option });
        const gm_ack = try SessionTest.response(Hp.SetMonsterHpRatioScRsp, &kcp, gm_index, 8445, a);
        try std.testing.expectEqual(@as(u32, 0), gm_ack.retcode);
        // Check each action individually: combined totals hid the swapped buttons.
        if (option == 1) {
            try std.testing.expectEqual(gm_gold + 50, state.active.?.gold);
            try std.testing.expectEqual(@as(u32, 7), state.active.?.hp);
        } else if (option == 2) {
            try std.testing.expectEqual(state.active.?.initial.player.max_hp, state.active.?.hp);
            try std.testing.expectEqual(gm_gold + 50, state.active.?.gold);
        }
    }
    try std.testing.expectEqual(state.active.?.initial.player.max_hp, state.active.?.hp);
    try std.testing.expectEqual(gm_gold + 50, state.active.?.gold);
    try std.testing.expectEqual(gm_orbs + 1, state.active.?.orbs.items.len);
    try std.testing.expectEqual(@as(u32, 121008), state.active.?.orbs.items[gm_orbs].reward.orb_id);
    // Replacing and redressing an already activated glove retains consumed uses.
    try SessionTest.request(&session, 8655, dress_bytes); // restore the previous cassette.
    try SessionTest.request(&session, 8655, wear_bytes);
    try std.testing.expectEqualSlices(u32, &.{ 2, 2, 2 }, &state.active.?.enhance_state.gm_left_counts);
    const ultra_save = try Save.encode(a, state, &session.grid_fight_formations, config.*);
    defer a.free(ultra_save);
    try Save.decode(a, ultra_save, state, &session.grid_fight_formations, config.*);
    var resumed = (try state.makeInfo(a, config.activity_module_id)).?;
    defer resumed.deinit();
    var resumed_control = false;
    for (resumed.modifiers.?.modifiers.items) |modifier| if (modifier.get_payload_ptr(.monster_hp)) |hp| {
        resumed_control = true;
        try std.testing.expectEqual(@as(u32, 25), hp.current);
        try std.testing.expectEqualSlices(u32, &.{ 2, 2, 2 }, hp.option_left_counts.items);
    };
    try std.testing.expect(resumed_control);
    var ultra_battle = try @import("GridFightBattle.zig").build(a, &state.active.?, config, .{ .trials = &trials }, 707, 100);
    defer ultra_battle.deinit();
    var copied_battle = try scene.copy(a, ultra_battle);
    defer copied_battle.deinit();
    const battle_bytes = try copied_battle.encode(a);
    defer a.free(battle_bytes);
    var decoded_battle = try scene.SceneBattleInfo.decode(battle_bytes, a);
    defer decoded_battle.deinit();
    try std.testing.expectEqual(@as(u32, 25), decoded_battle.grid_fight_data.?.monster_hp_ratio);
    var ultra_buffs: usize = 0;
    for (decoded_battle.buff_list.items) |buff| if (buff.id == 352507999) {
        ultra_buffs += 1;
        try std.testing.expectEqual(@as(u32, 0xffffffff), buff.owner_index);
        try std.testing.expectEqual(@as(u32, 0xffffffff), buff.wave_flag);
    };
    try std.testing.expectEqual(@as(usize, 1), ultra_buffs);
    const max_index = SessionTest.messageCount(&kcp);
    try SessionTest.request(&session, 8606, &.{ 0x40, 0xe8, 0x07 }); //1000percent, not100.
    const max_ack = try SessionTest.response(Hp.SetMonsterHpRatioScRsp, &kcp, max_index, 8445, a);
    try std.testing.expectEqual(@as(u32, 0), max_ack.retcode);
    try std.testing.expectEqual(@as(u32, 1000), state.active.?.enhance_state.monster_hp_ratio);
}

test "GridFight Copier counts frozen participants persists progress and does not repay result replay" {
    const a = std.testing.allocator;
    const State = @import("GridFightState.zig");
    const Save = @import("GridFightSave.zig");
    const Stock = @import("GridFightShopStock.zig");
    const Inspect = struct {
        fn progress(state: *const State, uid: u32) u32 {
            for (state.active.?.equipment.items) |item| if (item.info.uid == uid) return item.copier_progress;
            unreachable;
        }
        fn copies(state: *const State, id: u32) u32 {
            var count: u32 = 0;
            for (state.active.?.roles[0..state.active.?.role_count]) |role| if (role.role_id == id) {
                count += Stock.copies(role.star);
            };
            for (state.active.?.orbs.items) |orb| if (orb.reward.role_id == id) {
                count += Stock.copies(orb.reward.role_star);
            };
            return count;
        }
    };
    var cache: ConfigCache = undefined;
    cache.grid_fight_config = try Config.load(a, "../resources/GridFightSeasonModule.json", "../resources/GridFightDivisionInfo.json");
    defer cache.grid_fight_config.?.deinit();
    cache.trial_config = try @import("TrialState.zig").load(a, "../resources/TrialAvatarConfig.json");
    defer cache.trial_config.?.deinit();
    const config = &cache.grid_fight_config.?;
    config.bootstrap.?.test_mode.enabled = false;
    config.bootstrap.?.normal.section_id = 1;
    config.bootstrap.?.orb.all_colors = false;
    var context: u8 = 0;
    var kcp = try Kcp.init(a, 1, 2, &context, unexpectedOutput);
    defer kcp.deinit();
    var session = Session.init(std.net.Address.initIp4(.{ 127, 0, 0, 1 }, 0), &kcp, a, a, &cache);
    defer session.deinit();
    const state = &session.grid_fight_state;
    try state.start(a, config.*, .{ .season_id = config.season_id, .division_id = config.division_id });
    state.active.?.selected_portal_id = 109;
    state.active.?.preparation_ready = true;
    state.active.?.round_begin_handled = true;
    state.active.?.equipment.clearRetainingCapacity();
    state.active.?.role_max_num = 6;
    state.active.?.forge_count = 0;
    const roles = [_]State.Role{
        .{ .uid = 100, .role_id = 15061, .star = 1, .pos_index = 1 },
        .{ .uid = 101, .role_id = 1006, .star = 1, .pos_index = 5 },
        .{ .uid = 102, .role_id = 1006, .star = 1, .pos_index = 14 },
    };
    @memcpy(state.active.?.roles[0..roles.len], &roles);
    state.active.?.role_count = roles.len;
    state.active.?.next_role_uid = 1000;
    const ordinary = try state.addEquipment(352301, 1);
    const max = try state.addEquipment(352501, 1);
    const pro = try state.addEquipment(352401, 1);
    const bag = try state.addEquipment(352301, 1);
    _ = try state.dressEquipment(.{ .role_uid = 100, .equipment_uid = ordinary.uid });
    _ = try state.dressEquipment(.{ .role_uid = 101, .equipment_uid = max.uid });
    _ = try state.dressEquipment(.{ .role_uid = 102, .equipment_uid = pro.uid });
    const original_sw_copies = Inspect.copies(state, 15061);
    const original_expert_copies = Inspect.copies(state, 1006);
    for (0..3) |round| {
        // Freeze production battle data. Route advancement after the previous
        // result is real, while unrelated preparation dialogs need no clicking.
        var battle = try @import("GridFightBattle.zig").build(a, &state.active.?, config, .{ .trials = &cache.trial_config.? }, @intCast(700 + round), 91);
        defer battle.deinit();
        const owned = try battle.encode(a);
        state.commitBattle(a, owned, battle.battle_id, battle.stage_id);
        var result = pve.PVEBattleResultCsReq.init(a);
        defer result.deinit();
        result.battle_id = battle.battle_id;
        result.stage_id = battle.stage_id;
        result.end_status = @enumFromInt(1);
        result.stt = pve.BattleStatistics.init(a);
        result.stt.?.BBJPDFKAJEB = pve.MGMJOPHJCNL.init(a);
        result.stt.?.BBJPDFKAJEB.?.JIDPMKCLNJJ = 100;
        const body = try result.encode(a);
        defer a.free(body);
        const index = SessionTest.messageCount(&kcp);
        try SessionTest.request(&session, 134, body);
        var receipt = try SessionTest.response(protocol.client.grid_fight_battle.EndBattleStageNotify, &kcp, index, 8429, a);
        defer receipt.deinit();
        try std.testing.expect(state.battle.?.result != null);
        try std.testing.expectEqual(@as(u32, @intCast((round + 1) % 3)), Inspect.progress(state, ordinary.uid));
        try std.testing.expectEqual(@as(u32, @intCast((round + 1) % 2)), Inspect.progress(state, max.uid));
        try std.testing.expectEqual(@as(u32, 0), Inspect.progress(state, pro.uid));
        try std.testing.expectEqual(@as(u32, 0), Inspect.progress(state, bag.uid));
        const sw_copies = Inspect.copies(state, 15061);
        const expert_copies = Inspect.copies(state, 1006);
        if (round == 0) {
            const bytes = try Save.encode(a, state, &session.grid_fight_formations, config.*);
            defer a.free(bytes);
            try Save.decode(a, bytes, state, &session.grid_fight_formations, config.*);
            try std.testing.expectEqual(@as(u32, 1), Inspect.progress(state, ordinary.uid));
            try std.testing.expectEqual(@as(u32, 1), Inspect.progress(state, max.uid));
        }
        // Retry the actual result, including a reconnect after the first one.
        try SessionTest.request(&session, 134, body);
        try std.testing.expectEqual(sw_copies, Inspect.copies(state, 15061));
        try std.testing.expectEqual(expert_copies, Inspect.copies(state, 1006));
        try std.testing.expectEqual(@as(u32, @intCast((round + 1) % 3)), Inspect.progress(state, ordinary.uid));
    }
    // Extra acquisition procs are allowed; every awarded copy must really exist.
    try std.testing.expect(Inspect.copies(state, 1006) > original_expert_copies);
    try std.testing.expect(Inspect.copies(state, 15061) > original_sw_copies);
    try std.testing.expect(!@import("GridFightCopier.zig").hasPending(&state.active.?));
}

test "GridFight Cracking Chip first wear persists scope and binds the authored battle debuff" {
    const a = std.testing.allocator;
    const State = @import("GridFightState.zig");
    const Weak = @import("GridFightWeakening.zig");
    const Save = @import("GridFightSave.zig");
    const Life = @import("GridFightLifecycle.zig");
    const Inspect = struct {
        fn place(state: *State, cfg: *const Config, r: Life.Route) !void {
            state.active.?.initial.node.chapter_id = r.ChapterID;
            state.active.?.initial.node.section_id = r.SectionID;
            state.active.?.initial.node.stage_id = (try cfg.lifecycle.?.node(r)).StageID;
        }
        fn buff(state: *State, cfg: *const Config, trial: *@import("TrialState.zig"), expected: bool) !void {
            var battle = try @import("GridFightBattle.zig").build(std.testing.allocator, &state.active.?, cfg, .{ .trials = trial }, 990, 17);
            defer battle.deinit();
            const bytes = try battle.encode(std.testing.allocator);
            defer std.testing.allocator.free(bytes);
            var decoded = try scene.SceneBattleInfo.decode(bytes, std.testing.allocator);
            defer decoded.deinit();
            var found = false;
            for (decoded.buff_list.items) |b| if (b.id == 3570352303) {
                found = true;
                try std.testing.expectEqual(@as(u32, 1), b.level);
                try std.testing.expectEqual(@as(u32, 0xffffffff), b.owner_index);
                try std.testing.expectEqual(@as(u32, 0xffffffff), b.wave_flag);
            };
            try std.testing.expectEqual(expected, found);
        }
        fn dress(session: *Session, kcp: *Kcp, uid: u32, owner: u32) !void {
            const bytes = try (TestWire.EquipDressCsReq{ .equipment_uid = uid, .role_uid = owner }).encode(session.allocator);
            defer session.allocator.free(bytes);
            const at = SessionTest.messageCount(kcp);
            try SessionTest.request(session, 8655, bytes);
            const reply = try SessionTest.response(TestWire.EquipDressScRsp, kcp, at, 8790, session.allocator);
            try std.testing.expectEqual(@as(u32, 0), reply.retcode);
        }
    };
    var cache: ConfigCache = undefined;
    cache.grid_fight_config = try Config.load(a, "../resources/GridFightSeasonModule.json", "../resources/GridFightDivisionInfo.json");
    defer cache.grid_fight_config.?.deinit();
    cache.trial_config = try @import("TrialState.zig").load(a, "../resources/TrialAvatarConfig.json");
    defer cache.trial_config.?.deinit();
    const cfg = &cache.grid_fight_config.?;
    cfg.bootstrap.?.test_mode.enabled = false;
    cfg.bootstrap.?.orb.all_colors = false;
    var context: u8 = 0;
    var kcp = try Kcp.init(a, 1, 2, &context, unexpectedOutput);
    defer kcp.deinit();
    var session = Session.init(std.net.Address.initIp4(.{ 127, 0, 0, 1 }, 0), &kcp, a, a, &cache);
    defer session.deinit();
    const state = &session.grid_fight_state;
    try state.start(a, cfg.*, .{ .season_id = cfg.season_id, .division_id = cfg.division_id });
    state.active.?.selected_portal_id = 109;
    state.active.?.role_max_num = 6;
    state.active.?.forge_count = 0;
    state.active.?.equipment.clearRetainingCapacity();
    state.active.?.roles[0] = .{ .uid = 700, .role_id = 1006, .star = 1, .pos_index = 1 };
    state.active.?.roles[1] = .{ .uid = 701, .role_id = 15061, .star = 1, .pos_index = 14 };
    state.active.?.role_count = 2;
    // Start on the last eligible node before a real Boss, so the range crosses
    // a Boss, a chapter boundary and any intervening Supply without spending them.
    const route = state.active.?.initial.node.route_id;
    var cursor = cfg.lifecycle.?.next(route, 0, 0).?;
    var origin = cursor;
    while (true) {
        const row = try cfg.lifecycle.?.node(cursor);
        if (std.mem.eql(u8, row.NodeType, "Boss")) break;
        if (Weak.eligible(row.NodeType)) origin = cursor;
        cursor = cfg.lifecycle.?.next(route, cursor.ChapterID, cursor.SectionID) orelse return error.MissingChipBoss;
    }
    try Inspect.place(state, cfg, origin);
    const chip = try state.addEquipment(352303, 1);
    var empty = TestWire.SyncUpdateResultScNotify.init(a);
    defer empty.deinit();
    try std.testing.expect(!try Weak.synchronize(state, a, cfg.*, &empty));
    try Inspect.buff(state, cfg, &cache.trial_config.?, false); // Obtaining it is not wearing it.
    const at = SessionTest.messageCount(&kcp);
    try Inspect.dress(&session, &kcp, chip.uid, 700);
    try std.testing.expectEqual(@as(u32, 5), state.active.?.weakening_state.remaining);
    var update = try SessionTest.response(TestWire.SyncUpdateResultScNotify, &kcp, at + 1, 8711, a);
    defer update.deinit();
    var saw_window = false;
    for (update.sources.items) |source| for (source.updates.items) |entry| if (entry.get_payload_ptr(.modifier)) |m| if (m.get_payload_ptr(.easy_nodes)) |window| {
        saw_window = true;
        try std.testing.expectEqual(@as(u32, 5), window.remaining_nodes);
    };
    try std.testing.expect(saw_window);
    const saved = try Save.encode(a, state, &session.grid_fight_formations, cfg.*);
    defer a.free(saved);
    try Save.decode(a, saved, state, &session.grid_fight_formations, cfg.*);
    var info = (try state.makeInfo(a, cfg.activity_module_id)).?;
    defer info.deinit();
    var restored = false;
    for (info.modifiers.?.modifiers.items) |m| if (m.get_payload_ptr(.easy_nodes)) |w| {
        restored = true;
        try std.testing.expectEqual(@as(u32, 5), w.remaining_nodes);
    };
    try std.testing.expect(restored);
    try Inspect.dress(&session, &kcp, chip.uid, 701); // Transfer to bench: no second first-wear bonus.
    try std.testing.expectEqual(@as(u32, 5), state.active.?.weakening_state.remaining);
    cursor = origin;
    var eligible_count: u32 = 0;
    var saw_boss = false;
    var saw_supply = false;
    while (true) {
        try Inspect.place(state, cfg, cursor);
        var changes = TestWire.SyncUpdateResultScNotify.init(a);
        defer changes.deinit();
        _ = try Weak.synchronize(state, a, cfg.*, &changes);
        const row = try cfg.lifecycle.?.node(cursor);
        const combat = Weak.eligible(row.NodeType);
        try std.testing.expectEqual(5 -| eligible_count, state.active.?.weakening_state.remaining);
        if (std.mem.eql(u8, row.NodeType, "Boss")) saw_boss = true;
        if (std.mem.eql(u8, row.NodeType, "Supply")) saw_supply = true;
        if (combat or std.mem.eql(u8, row.NodeType, "Boss")) try Inspect.buff(state, cfg, &cache.trial_config.?, combat and eligible_count < 5);
        if (combat) {
            eligible_count += 1;
            if (eligible_count == 6) break;
        }
        cursor = cfg.lifecycle.?.next(route, cursor.ChapterID, cursor.SectionID) orelse return error.MissingChipRoute;
    }
    try std.testing.expect(saw_boss and saw_supply);
    try std.testing.expectEqual(@as(u32, 0), state.active.?.weakening_state.remaining);
    try std.testing.expect(!try Weak.synchronize(state, a, cfg.*, &empty));
}
