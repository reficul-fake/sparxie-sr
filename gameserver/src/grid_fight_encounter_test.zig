const SessionTest = @import("SessionTestSupport.zig");
const std = @import("std");
const protocol = @import("protocol");
const TestWire = protocol.client.grid_fight;
const Config = @import("GridFightConfig.zig");
const Session = @import("Session.zig");
const Cache = @import("manager/config_mgr.zig").GameConfigCache;
const Kcp = @import("Kcp.zig");
const Packet = @import("Packet.zig");
const Save = @import("GridFightSave.zig");
const Formation = @import("GridFightFormation.zig");

fn output(_: *anyopaque, _: []const u8) void {
    @panic("unexpected KCP flush");
}

fn request(session: *Session, a: std.mem.Allocator, cmd: u16, value: anytype) !void {
    const body = try value.encode(a);
    defer a.free(body);
    const bytes = try Packet.encode(cmd, &.{}, body, a);
    defer a.free(bytes);
    try session.onMessage(bytes);
}
fn response(comptime T: type, kcp: *const Kcp, first: usize, cmd: u16, a: std.mem.Allocator) !T {
    var bytes = std.ArrayList(u8).init(a);
    defer bytes.deinit();
    var number: usize = 0;
    for (kcp.snd_queue.items) |part| {
        if (number >= first) try bytes.appendSlice(part.data);
        if (part.frg != 0) continue;
        if (number >= first) {
            var packet = (try Packet.parse(bytes.items, a)).?;
            defer packet.packet.deinit();
            if (packet.packet.cmd_id == cmd) return packet.packet.getProto(T, a);
            bytes.clearRetainingCapacity();
        }
        number += 1;
    }
    return error.MissingEncounterResponse;
}

test "GridFight encounter choices refresh confirm edit save and enter through actual wire" {
    const a = std.testing.allocator;
    var cache: Cache = undefined;
    cache.grid_fight_config = try Config.load(a, "../resources/GridFightSeasonModule.json", "../resources/GridFightDivisionInfo.json");
    defer cache.grid_fight_config.?.deinit();
    cache.game_config.avatar_config = std.ArrayList(@import("data/game_config.zig").Avatar).init(a);
    cache.trial_config = try @import("TrialState.zig").load(a, "../resources/TrialAvatarConfig.json");
    defer cache.trial_config.?.deinit();
    const cfg = &cache.grid_fight_config.?;
    cfg.bootstrap.?.test_mode.enabled = false;
    cfg.bootstrap.?.orb.all_colors = false;
    cfg.rewards.?.initial_pools.clearRetainingCapacity();
    // Use an actual EliteBranch node; ordinary route1000 has none.
    const route = for (cfg.lifecycle.?.routes.value) |row| {
        if (row.ID != 1200 or row.ChapterID != 1) continue;
        if (std.mem.eql(u8, (try cfg.lifecycle.?.node(row)).NodeType, "EliteBranch")) break row;
    } else return error.MissingEncounterTestNode;
    cfg.bootstrap.?.normal.route_id = route.ID;
    cfg.bootstrap.?.normal.chapter_id = route.ChapterID;
    cfg.bootstrap.?.normal.section_id = route.SectionID;
    cfg.bootstrap.?.normal.stage_id = (try cfg.lifecycle.?.node(route)).StageID;
    var context: u8 = 0;
    var kcp = try Kcp.init(a, 1, 2, &context, output);
    defer kcp.deinit();
    var session = Session.init(std.net.Address.initIp4(.{ 127, 0, 0, 1 }, 0), &kcp, a, a, &cache);
    defer session.deinit();
    const state = &session.grid_fight_state;
    try state.start(a, cfg.*, .{ .season_id = cfg.season_id, .division_id = 10501 });
    state.active.?.selected_portal_id = 109;
    state.active.?.round_begin_handled = true;
    state.active.?.forge_choices.clearRetainingCapacity();
    var acquired = TestWire.SyncUpdateResultScNotify.init(a);
    defer acquired.deinit();
    const opening_hp = state.active.?.hp;
    const opening_max_hp = state.active.?.initial.player.max_hp;
    const opening_gold = state.active.?.gold;
    _ = try state.acquireOwnedAugment(a, cfg.*, 103802, false, &acquired);
    try std.testing.expectEqual(opening_hp + 10, state.active.?.hp);
    try std.testing.expectEqual(opening_max_hp + 10, state.active.?.initial.player.max_hp);
    try std.testing.expectEqual(opening_gold + 6, state.active.?.gold);
    const diode = state.active.?.encounter.choices;
    try std.testing.expect(diode[0].quality != diode[1].quality);
    for (diode) |choice| try std.testing.expect(choice.quality == 1 or choice.quality == 4);
    _ = try state.acquireOwnedAugment(a, cfg.*, 103901, false, &acquired);
    const frozen = state.active.?.encounter;
    const forge_count = state.active.?.forge_count;
    _ = try state.acquireOwnedAugment(a, cfg.*, 302001, false, &acquired);
    try std.testing.expectEqual(forge_count + 2, state.active.?.forge_count);
    for (state.active.?.forges[forge_count..][0..2]) |box| try std.testing.expectEqual(@as(u32, 99999), box.forge_id);
    try std.testing.expect(std.meta.eql(frozen, state.active.?.encounter));
    const acquired_preview = acquired.sources.items[acquired.sources.items.len - 1].updates.items[0].get_payload(.node).?.node.?.get_payload(.battle_node).?;
    for (acquired_preview.monster_choices.items) |choice| {
        for (choice.bonus_drops.?.drops.items) |drop| try std.testing.expectEqual(@as(u32, 2), drop.count);
    }
    const action = (try state.makePendingAction(a)).?;
    defer action.deinit();
    try std.testing.expect(action.get_payload(.encounter_selection) != null);
    try std.testing.expectEqual(@as(u32, 3), action.get_payload(.encounter_selection).?.max_refresh_times);
    for (0..3) |iteration| {
        const at = SessionTest.messageCount(&kcp);
        try request(&session, a, 8477, TestWire.HandlePendingActionCsReq{ .action_id = action.action_id, .payload = .{ .reroll_encounter = .{} } });
        var ack = try response(TestWire.HandlePendingActionScRsp, &kcp, at, 8757, a);
        defer ack.deinit();
        try std.testing.expectEqual(@as(u32, 0), ack.retcode);
        try std.testing.expectEqual(@as(u32, @intCast(iteration + 1)), state.active.?.encounter.refresh_times);
        const choices = state.active.?.encounter.choices;
        try std.testing.expect(choices[0].quality != choices[1].quality);
        for (choices) |choice| try std.testing.expect(choice.quality == 1 or choice.quality == 4);
        var updates = try response(TestWire.SyncUpdateResultScNotify, &kcp, at, 8711, a);
        defer updates.deinit();
        var saw_node = false;
        var saw_pending = false;
        for (updates.sources.items) |source| for (source.updates.items) |update| {
            try std.testing.expect(update.get_payload(.finished_action_id) == 0);
            if (update.get_payload_ptr(.node)) |node| {
                const previews = node.node.?.get_payload(.battle_node).?.monster_choices.items;
                try std.testing.expectEqual(@as(usize, 2), previews.len);
                for (previews, choices) |preview, choice| {
                    const drops = preview.bonus_drops.?.drops.items;
                    try std.testing.expectEqual(@as(usize, if (choice.quality == 1) 1 else 2), drops.len);
                    for (drops, choice.rewards.drops()) |drop, reward| {
                        try std.testing.expectEqual(TestWire.BonusDrop{ .drop_type = @enumFromInt(5), .drop_id = reward.item_id, .count = 2 }, drop);
                    }
                    if (choice.quality == 1) {
                        try std.testing.expect(drops[0].drop_id == 99999 or (drops[0].drop_id >= 350201 and drops[0].drop_id <= 350208));
                    } else {
                        try std.testing.expect(drops[0].drop_id == 99999 or drops[0].drop_id == 99998);
                        try std.testing.expect(drops[1].drop_id >= 350201 and drops[1].drop_id <= 350208);
                    }
                }
                saw_node = true;
            }
            if (update.get_payload(.pending_action)) |pending| {
                try std.testing.expectEqual(action.action_id, pending.action_id);
                try std.testing.expectEqual(@as(u32, @intCast(iteration + 1)), pending.get_payload(.encounter_selection).?.refresh_times);
                saw_pending = true;
            }
        };
        try std.testing.expect(saw_node and saw_pending);
    }
    const exhausted_at = SessionTest.messageCount(&kcp);
    try request(&session, a, 8477, TestWire.HandlePendingActionCsReq{ .action_id = action.action_id, .payload = .{ .reroll_encounter = .{} } });
    var exhausted = try response(TestWire.HandlePendingActionScRsp, &kcp, exhausted_at, 8757, a);
    defer exhausted.deinit();
    try std.testing.expect(exhausted.retcode != 0);
    try std.testing.expectEqual(@as(u32, 3), state.active.?.encounter.refresh_times);

    const select_at = SessionTest.messageCount(&kcp);
    try request(&session, a, 8477, TestWire.HandlePendingActionCsReq{ .action_id = action.action_id, .payload = .{ .select_encounter = .{ .position = 2 } } });
    var selected = try response(TestWire.HandlePendingActionScRsp, &kcp, select_at, 8757, a);
    defer selected.deinit();
    try std.testing.expectEqual(@as(u32, 0), selected.retcode);
    try std.testing.expectEqual(@as(u32, 2), state.active.?.encounter.selected_pos);
    try std.testing.expect(std.meta.eql(state.active.?.monster_waves.?, state.active.?.encounter.choices[1].monsters));
    var notify = try response(TestWire.SyncUpdateResultScNotify, &kcp, select_at, 8711, a);
    defer notify.deinit();
    var saw_position = false;
    for (notify.sources.items) |source| for (source.updates.items) |update| {
        if (update.get_payload(.encounter_selection)) |position| {
            try std.testing.expectEqual(@as(u32, 2), position.position);
            saw_position = true;
        }
    };
    try std.testing.expect(saw_position);
    const again_at = SessionTest.messageCount(&kcp);
    try request(&session, a, 8477, TestWire.HandlePendingActionCsReq{ .action_id = action.action_id, .payload = .{ .select_encounter = .{ .position = 2 } } });
    try std.testing.expectEqual(again_at + 1, SessionTest.messageCount(&kcp));

    var formations = Formation{};
    defer formations.deinit();
    const before = state.active.?.encounter;
    const saved = try Save.encode(a, state, &formations, cfg.*);
    defer a.free(saved);
    try Save.decode(a, saved, state, &formations, cfg.*);
    try std.testing.expect(std.meta.eql(before, state.active.?.encounter));

    // Initial selection uses8477; a later left/right edit is8486->8679.
    const edit_at = SessionTest.messageCount(&kcp);
    try request(&session, a, 8486, TestWire.UpdateEliteBranchSelectCsReq{ .position = 1 });
    var edit_ack = try response(TestWire.UpdateEliteBranchSelectScRsp, &kcp, edit_at, 8679, a);
    defer edit_ack.deinit();
    try std.testing.expectEqual(@as(u32, 0), edit_ack.retcode);
    try std.testing.expectEqual(@as(u32, 1), state.active.?.encounter.selected_pos);
    try std.testing.expect(std.meta.eql(state.active.?.monster_waves.?, state.active.?.encounter.choices[0].monsters));
    const prepare_id = state.active.?.action_base + 4;
    try request(&session, a, 8477, TestWire.HandlePendingActionCsReq{ .action_id = prepare_id, .payload = .{ .return_preparation = .{} } });
    state.active.?.role_count = 1;
    state.active.?.roles[0] = .{ .uid = 100, .role_id = 1004, .star = 1, .pos_index = 1 };
    const enter_at = SessionTest.messageCount(&kcp);
    try request(&session, a, 8722, TestWire.EmptyData{});
    var entered = try response(TestWire.EnterBattleStageScRsp, &kcp, enter_at, 8719, a);
    defer entered.deinit();
    try std.testing.expectEqual(@as(u32, 0), entered.retcode);
    const battle = entered.battle_info.?;
    try std.testing.expectEqual(23 + state.active.?.augment_enemy_difficulty + state.active.?.encounter.difficulty_add, battle.grid_fight_data.?.enemy_difficulty_level);
    const expected = state.active.?.encounter.choices[0].monsters.waves[0];
    for (expected.monsters[0..expected.count], battle.monster_wave_list.items[0].monster_list.items) |chosen, actual| {
        try std.testing.expectEqual(chosen.monster_id, actual.monster_id);
        try std.testing.expectEqual(chosen.star, actual.extra_info.?.value.?.grid_fight.star);
    }

    const encounter_rewards = state.active.?.encounter.choices[0].rewards;
    const before_rewards = state.active.?.orbs.items.len;
    const pve = protocol.client.pve_battle_result;
    var result = pve.PVEBattleResultCsReq.init(a);
    defer result.deinit();
    result.battle_id = battle.battle_id;
    result.stage_id = battle.stage_id;
    result.end_status = @enumFromInt(1);
    result.stt = pve.BattleStatistics.init(a);
    result.stt.?.BBJPDFKAJEB = pve.MGMJOPHJCNL.init(a);
    result.stt.?.BBJPDFKAJEB.?.JIDPMKCLNJJ = 100;
    const settle_at = SessionTest.messageCount(&kcp);
    try request(&session, a, 134, result);
    var settled = try response(pve.PVEBattleResultScRsp, &kcp, settle_at, 125, a);
    defer settled.deinit();
    try std.testing.expectEqual(@as(u32, 0), settled.retcode);
    const rewards = state.active.?.orbs.items[before_rewards..];
    try std.testing.expectEqual(encounter_rewards.count * 2, rewards.len);
    for (encounter_rewards.drops(), 0..) |reward, i| {
        for (rewards[i * 2 ..][0..2]) |orb| {
            try std.testing.expectEqual(reward.item_id, orb.reward.item_id);
            try std.testing.expectEqual(reward.orb_id, orb.reward.orb_id);
        }
    }
    try request(&session, a, 134, result);
    try std.testing.expectEqual(before_rewards + encounter_rewards.count * 2, state.active.?.orbs.items.len);

    // Independent formal layout samples: input1696/index2, Pending1811/counts,
    // Update1608/index15, and later-edit index6.
    var input_fixture = try TestWire.HandlePendingActionCsReq.decode(&.{ 0x82, 0x6a, 0x02, 0x10, 0x02 }, a);
    defer input_fixture.deinit();
    try std.testing.expectEqual(@as(u32, 2), input_fixture.get_payload(.select_encounter).?.position);
    var pending_fixture = try TestWire.PendingAction.decode(&.{ 0x9a, 0x71, 0x04, 0x10, 0x01, 0x20, 0x03 }, a);
    defer pending_fixture.deinit();
    try std.testing.expectEqual(@as(u32, 1), pending_fixture.get_payload(.encounter_selection).?.refresh_times);
    try std.testing.expectEqual(@as(u32, 3), pending_fixture.get_payload(.encounter_selection).?.max_refresh_times);
    var update_fixture = try TestWire.Update.decode(&.{ 0xc2, 0x64, 0x02, 0x78, 0x02 }, a);
    defer update_fixture.deinit();
    try std.testing.expectEqual(@as(u32, 2), update_fixture.get_payload(.encounter_selection).?.position);
}
