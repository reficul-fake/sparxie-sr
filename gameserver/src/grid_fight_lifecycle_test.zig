const SessionTest = @import("SessionTestSupport.zig");
const std = @import("std");
const protocol = @import("protocol");
const TestWire = protocol.client.grid_fight;
const State = @import("GridFightState.zig");
const Config = @import("GridFightConfig.zig");
const Formation = @import("GridFightFormation.zig");
const Save = @import("GridFightSave.zig");
const Session = @import("Session.zig");
const Cache = @import("manager/config_mgr.zig").GameConfigCache;
const Kcp = @import("Kcp.zig");
const Packet = @import("Packet.zig");
fn output(_: *anyopaque, _: []const u8) void {
    @panic("unexpected flush");
}
fn load(a: std.mem.Allocator) !Config {
    var cfg = try Config.load(a, "../resources/GridFightSeasonModule.json", "../resources/GridFightDivisionInfo.json");
    cfg.bootstrap.?.test_mode.enabled = false;
    cfg.bootstrap.?.orb.all_colors = false;
    return cfg;
}

test "GridFight reward events lifecycle advances authored nodes and settles once" {
    const a = std.testing.allocator;
    var cfg = try load(a);
    defer cfg.deinit();
    var state = State{};
    defer state.deinit();
    try state.start(a, cfg, .{ .season_id = cfg.season_id, .division_id = cfg.division_id });
    state.active.?.selected_portal_id = 101;
    state.active.?.preparation_ready = true;
    const kept = state.active.?.shop_offers[1];
    state.active.?.shop_locked = true;
    state.active.?.shop_sold = 1;
    try std.testing.expect(try state.advanceNode(a, cfg));
    try std.testing.expectEqualDeep(kept, state.active.?.shop_offers[1]);
    try std.testing.expectEqual(@as(u8, 0), state.active.?.shop_sold);
    try std.testing.expect(!state.active.?.shop_locked);
    try std.testing.expectEqual(@as(u32, 2), state.active.?.initial.node.section_id);
    var first = (try state.makePendingAction(a)).?;
    defer first.deinit();
    try std.testing.expectEqual(@as(u32, 7), first.action_id);
    try std.testing.expectError(error.InvalidGridFightChoice, state.handleStage(.{ .action_id = 3, .payload = .{ .round_begin = .{} } }));
    try state.handleStage(.{ .action_id = 7, .payload = .{ .round_begin = .{} } });
    try state.handleStage(.{ .action_id = 8, .payload = .{ .return_preparation = .{} } });
    try state.active.?.augments.append(100101);
    try std.testing.expect(try state.advanceNode(a, cfg));
    var augment = (try state.makePendingAction(a)).?;
    defer augment.deinit();
    try std.testing.expect(augment.get_payload(.augment_selection) != null);
    for (augment.get_payload(.augment_selection).?.candidates.items) |candidate| try std.testing.expect(candidate.augment_id != 100101);
    state.active.?.initial.node.section_id = 4;
    try std.testing.expect(try state.advanceNode(a, cfg));
    try std.testing.expectEqual(@as(u32, 5), state.active.?.initial.node.section_id); // Supply is a real Draft node.
    try std.testing.expect(state.active.?.supply.active);
    state.active.?.initial.node.section_id = 9;
    try std.testing.expect(try state.advanceNode(a, cfg));
    try std.testing.expectEqual(@as(u32, 2), state.active.?.initial.node.chapter_id);
    try std.testing.expectEqual(@as(u32, 1), state.active.?.initial.node.section_id);
    state.active.?.initial.node.chapter_id = 3;
    state.active.?.initial.node.section_id = 7;
    state.active.?.completed_chapter_id = 3;
    state.active.?.completed_section_id = 7;
    try std.testing.expect(!(try state.advanceNode(a, cfg)));
    var settlement = (try state.settleGame(a, cfg, 3)).?;
    defer settlement.deinit();
    try std.testing.expect(@intFromEnum(settlement.record.?.reason) == 3);
    try std.testing.expect(settlement.earned_exp_base > 0 and settlement.weekly_score > 0);
    const earned = state.season_exp;
    try std.testing.expect((try state.settleGame(a, cfg, 3)) == null);
    try std.testing.expectEqual(earned, state.season_exp);
    try std.testing.expect(state.leaveGame());
    try state.start(a, cfg, .{ .season_id = cfg.season_id, .division_id = cfg.division_id, .is_over_charge_mode = true });
    try std.testing.expectEqual(earned, state.season_exp);
    state.active.?.initial.node.chapter_id = 1;
    state.active.?.initial.node.section_id = 6;
    try std.testing.expect(try state.advanceNode(a, cfg));
    try std.testing.expectEqual(@as(u32, 2), state.active.?.initial.node.chapter_id);

    // Advantage-layout rewards use the same saved run, not a second grant path.
    const Talents = @import("GridFightTalentEffects.zig");
    var talent_updates = TestWire.SyncUpdateResultScNotify.init(a);
    defer talent_updates.deinit();
    const before_exp = state.active.?.exp;
    const before_gold = state.active.?.gold;
    try std.testing.expectEqual(@as(usize, 1), try Talents.onNodeStart(&state, a, cfg, &talent_updates));
    try std.testing.expectEqual(before_exp + 2, state.active.?.exp);
    try std.testing.expectEqual(before_gold + 2, state.active.?.gold);
    try std.testing.expectEqual(@as(usize, 0), try Talents.onNodeStart(&state, a, cfg, &talent_updates));
    var furnace: bool = false;
    var wrench: bool = false;
    for (state.active.?.consumables.items) |item| {
        furnace = furnace or item.item_id == 350103;
        wrench = wrench or item.item_id == 350101;
    }
    try std.testing.expect(furnace and wrench);
    var opening = TestWire.UpdateSource.init(a);
    defer opening.deinit();
    const before_equipment = state.active.?.equipment.items.len;
    try Talents.onOpening(&state, a, cfg, &opening);
    try std.testing.expectEqual(before_equipment + 1, state.active.?.equipment.items.len);
    try Talents.onOpening(&state, a, cfg, &opening);
    try std.testing.expectEqual(before_equipment + 1, state.active.?.equipment.items.len);
    state.active.?.hp = 23;
    const loss = Talents.healthLoss(&state.active.?, state.active.?.hp, 30);
    state.active.?.hp -= loss;
    state.recordHealthLoss(loss);
    try std.testing.expectEqual(@as(u32, 1), state.active.?.hp);
    const before_compensation = state.active.?.gold;
    try Talents.flushHealthRewards(&state, a, cfg, &talent_updates);
    try std.testing.expectEqual(before_compensation + 2, state.active.?.gold);
    var formations = Formation{};
    defer formations.deinit();
    const saved_talents = try Save.encode(a, &state, &formations, cfg);
    defer a.free(saved_talents);
    try Save.decode(a, saved_talents, &state, &formations, cfg);
    try Talents.flushHealthRewards(&state, a, cfg, &talent_updates);
    try std.testing.expectEqual(before_compensation + 2, state.active.?.gold);
    try std.testing.expectEqual(@as(u32, 1), Talents.healthLoss(&state.active.?, 1, 1));
}
test "GridFight reward events lifecycle consumable handler upgrades copies strips rerolls and recommends" {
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
    // Native ToRollParam packs RoleUID then EquipmentUID; descriptor tags4/8.
    const fixture = try TestWire.ConsumableRollTarget.decode(&.{ 0x20, 7, 0x40, 9 }, a);
    defer fixture.deinit();
    try std.testing.expectEqual(@as(u32, 7), fixture.role_uid);
    try std.testing.expectEqual(@as(u32, 9), fixture.equipment_uid);
    const state = &session.grid_fight_state;
    try state.start(a, cfg, .{ .season_id = cfg.season_id, .division_id = cfg.division_id });
    const member = try state.addRole(1004, 1);
    const item = try state.addEquipment(35030101, 1);
    _ = try state.dressEquipment(.{ .role_uid = member.role.uid, .equipment_uid = item.uid });
    var awarded = TestWire.UpdateSource.init(a);
    defer awarded.deinit();
    try state.applyBonus(a, cfg, 350104, &awarded);
    const upgrade = state.active.?.consumables.items[0];
    var req = TestWire.UseConsumableCsReq{ .item_id = upgrade.item_id, .group_id = upgrade.group_id, .target = .{ .payload = .{ .upgrade = .{ .equipment_uid = item.uid } } } };
    const body = try req.encode(a);
    defer a.free(body);
    try SessionTest.request(&session, 8672, body);
    var reply = (try Packet.parse(kcp.snd_queue.items[0].data, a)).?;
    defer reply.packet.deinit();
    try std.testing.expectEqual(@as(u16, 8569), reply.packet.cmd_id);
    const upgraded = state.active.?.equipment.items[state.active.?.equipment.items.len - 1];
    try std.testing.expectEqual(@as(u32, 35040101), upgraded.info.item_id);
    try std.testing.expectEqual(member.role.uid, upgraded.role_uid);
    try std.testing.expectEqual(@as(usize, 0), state.active.?.consumables.items.len);
    const size = state.active.?.equipment.items.len;
    try SessionTest.request(&session, 8672, body);
    try std.testing.expectEqual(size, state.active.?.equipment.items.len); // Replayed consumed request fails, no extra gear.
    var source = TestWire.UpdateSource.init(a);
    defer source.deinit();
    const copy = try state.addConsumable(cfg, 350106);
    try cfg.consumables.?.apply(state, a, cfg, .{ .item_id = copy.item_id, .group_id = copy.group_id, .target = .{ .payload = .{ .copy = .{ .role_uid = member.role.uid } } } }, &source);
    try std.testing.expectEqual(@as(usize, 2), state.active.?.role_count);
    const strip = try state.addConsumable(cfg, 350102); // Reusable tool is not consumed.
    // Captured client8672: item350102/group1/oneof1588/RoleUID115.
    // This independent wire fixture catches swapping remove and copy even
    // when encode/decode using the same wrong projection would agree.
    var native_strip = try TestWire.UseConsumableCsReq.decode(&.{ 0x20, 0x96, 0xAF, 0x15, 0x60, 0x01, 0x2A, 0x05, 0xA2, 0x63, 0x02, 0x40, 0x73 }, a);
    defer native_strip.deinit();
    try std.testing.expectEqual(@as(u32, 115), native_strip.target.?.get_payload(.remove).?.role_uid);
    try std.testing.expect(native_strip.target.?.get_payload(.copy) == null);
    const native_copy = try TestWire.ConsumableTarget.decode(&.{ 0xE2, 0x62, 0x02, 0x70, 0x73 }, a);
    defer native_copy.deinit();
    try std.testing.expectEqual(@as(u32, 115), native_copy.get_payload(.copy).?.role_uid);
    native_strip.group_id = strip.group_id;
    native_strip.target.?.get_payload_ptr(.remove).?.role_uid = member.role.uid;
    const strip_body = try native_strip.encode(a);
    defer a.free(strip_body);
    try SessionTest.request(&session, 8672, strip_body);
    try std.testing.expectEqual(@as(u32, 0), state.active.?.equipment.items[state.active.?.equipment.items.len - 1].role_uid);
    try std.testing.expectEqual(@as(u32, 1), state.active.?.consumables.items[0].count);
    const roll = try state.addConsumable(cfg, 350103);
    try cfg.consumables.?.apply(state, a, cfg, .{ .item_id = roll.item_id, .group_id = roll.group_id, .target = .{ .payload = .{ .roll = .{ .equipment_uid = upgraded.info.uid } } } }, &source);
    try std.testing.expect(state.active.?.equipment.items[state.active.?.equipment.items.len - 1].info.item_id != upgraded.info.item_id);
    // A permanent wrench changes future wrench rewards into one coin.
    const gold_before_wrench = state.active.?.gold;
    try state.applyGrant(a, cfg, .{ .item_id = 350101 }, &source);
    try std.testing.expectEqual(gold_before_wrench + 1, state.active.?.gold);
    for (state.active.?.consumables.items) |owned| try std.testing.expect(owned.item_id != 350101);

    // Dragging a reroller onto the role transforms the complete equipment set,
    // leaves its results in inventory and consumes only this one reroller.
    const first_uid = state.active.?.equipment.items[state.active.?.equipment.items.len - 1].info.uid;
    _ = try state.dressEquipment(.{ .role_uid = member.role.uid, .equipment_uid = first_uid });
    const second_item = try state.addEquipment(350201, 1);
    const third_item = try state.addEquipment(350202, 1);
    _ = try state.dressEquipment(.{ .role_uid = member.role.uid, .equipment_uid = second_item.uid });
    _ = try state.dressEquipment(.{ .role_uid = member.role.uid, .equipment_uid = third_item.uid });
    const bulk_roll = try state.addConsumable(cfg, 350103);
    const old_uids = [_]u32{ first_uid, second_item.uid, third_item.uid };
    const before_roll = state.active.?.equipment.items.len;
    try cfg.consumables.?.apply(state, a, cfg, .{ .item_id = bulk_roll.item_id, .group_id = bulk_roll.group_id, .target = .{ .payload = .{ .roll = .{ .role_uid = member.role.uid } } } }, &source);
    try std.testing.expectEqual(before_roll, state.active.?.equipment.items.len);
    for (state.active.?.equipment.items) |owned| {
        try std.testing.expect(std.mem.indexOfScalar(u32, &old_uids, owned.info.uid) == null);
        try std.testing.expect(owned.role_uid != member.role.uid);
    }
    for (state.active.?.consumables.items) |owned| try std.testing.expect(owned.item_id != 350103);

    // The recommendation selector must work with every bench cell occupied.
    while (true) {
        _ = state.freeBenchPosition() catch |err| switch (err) {
            error.GridFightBenchFull => break,
            else => return err,
        };
        try state.grantForge(a, cfg, 99999, &source);
    }
    const forge_count = state.active.?.forge_count;
    const forge_uid = state.active.?.next_forge_uid;
    const recommend = try state.addConsumable(cfg, 350107);
    const before = state.active.?.equipment.items.len;
    try cfg.consumables.?.apply(state, a, cfg, .{ .item_id = recommend.item_id, .group_id = recommend.group_id, .target = .{ .payload = .{ .recommend = .{ .role_uid = member.role.uid } } } }, &source);
    try std.testing.expectEqual(before, state.active.?.equipment.items.len);
    try std.testing.expectEqual(forge_count, state.active.?.forge_count);
    try std.testing.expectEqual(forge_uid, state.active.?.next_forge_uid);
    const choice = state.active.?.recommended_equipment_state;
    try std.testing.expect(choice.action_id != 0);
    var pending = (try state.makePendingAction(a)).?;
    defer pending.deinit();
    try std.testing.expectEqualSlices(u32, &choice.equipment_ids, pending.get_payload(.recommended_equipment_selection).?.equipment_ids.items);
    var formations = Formation{};
    defer formations.deinit();
    const saved_choice = try Save.encode(a, state, &formations, cfg);
    defer a.free(saved_choice);
    try Save.decode(a, saved_choice, state, &formations, cfg);
    try std.testing.expectEqual(choice.action_id, state.active.?.recommended_equipment_state.action_id);
    try std.testing.expectEqualSlices(u32, &choice.equipment_ids, &state.active.?.recommended_equipment_state.equipment_ids);
    // Selecting the native action grants one terminal reward, not another token.
    try state.active.?.augments.append(231601);
    var selected_updates = TestWire.SyncUpdateResultScNotify.init(a);
    defer selected_updates.deinit();
    const selection = TestWire.HandlePendingActionCsReq{ .action_id = choice.action_id, .payload = .{ .select_recommended_equipment = .{ .choice = 0 } } };
    const selected = try @import("GridFightActions.zig").apply(state, a, cfg, selection, &selected_updates);
    try std.testing.expect(selected.publish_update);
    try std.testing.expectEqual(@as(u32, 0), state.active.?.recommended_equipment_state.action_id);
    try std.testing.expectEqual(before + 1, state.active.?.equipment.items.len);
    try std.testing.expectEqual(choice.equipment_ids[0], state.active.?.equipment.items[state.active.?.equipment.items.len - 1].info.item_id);
    try std.testing.expectEqual(forge_count, state.active.?.forge_count);
    for (state.active.?.consumables.items) |owned| try std.testing.expect(owned.item_id != 350107);
    const replay = try @import("GridFightActions.zig").apply(state, a, cfg, selection, &selected_updates);
    try std.testing.expect(!replay.publish_update);
    try std.testing.expectEqual(before + 1, state.active.?.equipment.items.len);
}

test "GridFight reward events lifecycle save restores owned rewards battle bytes candidates wallet and formations" {
    const a = std.testing.allocator;
    var cfg = try load(a);
    defer cfg.deinit();
    var state = State{};
    defer state.deinit();
    var formations = Formation{};
    defer formations.deinit();
    try state.start(a, cfg, .{ .season_id = cfg.season_id, .division_id = cfg.division_id });
    _ = try state.addConsumable(cfg, 350103);
    _ = try state.spawnOrb(cfg, 123002); // Owned nested reward grant list.
    state.season_exp = 1234;
    state.weekly_score = 7200;
    const binary = [_]u8{ 0, 255, 128, 34, 92, 10 };
    _ = try formations.save(a, .{ .slot = 1, .title = "测试", .data = &binary });
    try formations.setApplied(1, 1);
    state.commitBattle(a, try a.dupe(u8, &binary), 71, 70000001);
    const bytes = try Save.encode(a, &state, &formations, cfg);
    defer a.free(bytes);
    var restored = State{};
    defer restored.deinit();
    var presets = Formation{};
    defer presets.deinit();
    try Save.decode(a, bytes, &restored, &presets, cfg);
    try restored.resumeGame(state.active.?.session_uid);
    try std.testing.expectEqual(@as(u32, 1234), restored.season_exp);
    try std.testing.expectEqual(@as(u32, 7200), restored.weekly_score);
    try std.testing.expectEqualSlices(u8, &binary, restored.battle.?.payload);
    try std.testing.expectEqualSlices(u8, &binary, (try presets.get(1)).?.data);
    try std.testing.expectEqualStrings("测试", (try presets.get(1)).?.title);
    try std.testing.expectEqual(@as(u32, 1), presets.applied_slot);
    try std.testing.expectEqualDeep(state.portal_rounds.?.items, restored.portal_rounds.?.items);
    try std.testing.expectEqualDeep(state.active.?.consumables.items, restored.active.?.consumables.items);
    const index = state.active.?.orbs.items.len - 1;
    try std.testing.expectEqualDeep(state.active.?.orbs.items[index].reward.first(), restored.active.?.orbs.items[index].reward.first());
    try std.testing.expectEqualDeep(state.active.?.orbs.items[index].reward.extra.?.items, restored.active.?.orbs.items[index].reward.extra.?.items);
    restored.active.?.orbs.items[index].reward.extra.?.items[0].gold += 1;
    try std.testing.expect(state.active.?.orbs.items[index].reward.extra.?.items[0].gold != restored.active.?.orbs.items[index].reward.extra.?.items[0].gold);
}

fn lastReply(comptime T: type, kcp: *Kcp, id: u16, a: std.mem.Allocator) !T {
    const part = kcp.snd_queue.items[kcp.snd_queue.items.len - 1];
    try std.testing.expectEqual(@as(u8, 0), part.frg);
    var parsed = (try Packet.parse(part.data, a)).?;
    defer parsed.packet.deinit();
    try std.testing.expectEqual(id, parsed.packet.cmd_id);
    return parsed.packet.getProto(T, a);
}

fn act(s: *Session, a: std.mem.Allocator, value: TestWire.HandlePendingActionCsReq) !void {
    const body = try value.encode(a);
    defer a.free(body);
    try SessionTest.request(s, 8477, body);
}

test "GridFight Supply Draft enters refreshes persists grants and advances once through Session" {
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
    state.active.?.initial.node.section_id = 4;
    state.active.?.fixed_role_effects.investments[0] = .{ .role_id = 1004, .acquired_action_base = 0 };
    try std.testing.expect(try state.advanceNode(a, cfg));
    try std.testing.expectEqual(@as(u32, 5), state.active.?.initial.node.section_id);
    try std.testing.expect(state.active.?.supply.active);
    try std.testing.expectEqual(@as(usize, 0), state.active.?.monsterWaves().wave_count);
    try std.testing.expectEqual(@as(usize, 5), state.active.?.supply.count);
    try act(&session, a, .{ .action_id = state.active.?.action_base + 3, .payload = .{ .round_begin = .{} } });
    // Supply entry pays the normal node copy; the extra2 wait for selection.
    try std.testing.expectEqual(@as(usize, 1), state.active.?.role_count);
    try std.testing.expectEqual(@as(u32, 1), state.active.?.roles[0].star);
    try std.testing.expectEqual(@as(u32, 0), state.active.?.fixed_role_effects.investments[0].pending_supply_bonus);
    const supply_id = state.active.?.action_base + 4;
    {
        var updated = try lastReply(TestWire.SyncUpdateResultScNotify, &kcp, 8711, a);
        defer updated.deinit();
        const control = updated.sources.items[updated.sources.items.len - 1];
        const pending = control.updates.items[control.updates.items.len - 1].get_payload(.pending_action).?;
        try std.testing.expectEqual(supply_id, pending.action_id);
        try std.testing.expectEqual(@as(usize, 5), pending.get_payload(.supply_selection).?.candidates.items.len);
        try std.testing.expectEqual(@as(u32, 1), pending.get_payload(.supply_selection).?.select_count);
        for (pending.get_payload(.supply_selection).?.candidates.items) |candidate| {
            try std.testing.expect(state.active.?.role_rules.get(candidate.role_id).?.rarity <= 3);
        }
    }
    try act(&session, a, .{ .action_id = supply_id, .payload = .{ .reroll_supply = .{} } });
    try std.testing.expectEqual(@as(u32, 1), state.active.?.supply.refresh_count);
    const frozen = state.active.?.supply;
    for (frozen.candidates[0..frozen.count]) |candidate| {
        try std.testing.expect(state.active.?.role_rules.get(candidate.role_id).?.rarity <= 3);
    }
    const saved = try Save.encode(a, state, &session.grid_fight_formations, cfg);
    defer a.free(saved);
    try Save.decode(a, saved, state, &session.grid_fight_formations, cfg);
    try std.testing.expectEqualDeep(frozen, state.active.?.supply);
    try act(&session, a, .{ .action_id = supply_id, .payload = .{ .reroll_supply = .{} } });
    {
        var rejected = try lastReply(TestWire.HandlePendingActionScRsp, &kcp, 8757, a);
        defer rejected.deinit();
        try std.testing.expectEqual(@as(u32, @intFromEnum(protocol.Retcode.RET_GRID_FIGHT_NO_REROLL_CNT)), rejected.retcode);
        try std.testing.expectEqualDeep(frozen, state.active.?.supply);
    }
    const selected = state.active.?.supply.candidates[0];
    // A full bench delays only the role. The equipment is usable immediately.
    const filler: u32 = if (selected.role_id == 1009) 1005 else 1009;
    state.active.?.role_count = 9;
    state.active.?.next_role_uid = 300;
    for (state.active.?.roles[0..9], 0..) |*role, i| role.* = .{ .uid = @intCast(200 + i), .role_id = filler, .star = 1, .pos_index = @intCast(14 + i) };
    const before_orbs = state.active.?.orbs.items.len;
    const before_supply_items = state.active.?.equipment.items.len;
    var selection = TestWire.SelectSupply.init(a);
    defer selection.deinit();
    try selection.indices.append(1);
    try act(&session, a, .{ .action_id = supply_id, .payload = .{ .select_supply = selection } });
    try std.testing.expectEqual(@as(u32, 6), state.active.?.initial.node.section_id);
    try std.testing.expect(!state.active.?.supply.active);
    try std.testing.expectEqual(before_orbs + 3, state.active.?.orbs.items.len);
    const reward = state.active.?.orbs.items[before_orbs].reward;
    try std.testing.expectEqual(selected.role_id, reward.role_id);
    try std.testing.expectEqual(@as(u32, 0), reward.role_equipment[0]);
    const loose = state.active.?.equipment.items[before_supply_items];
    try std.testing.expectEqual(selected.equipment_ids[0], loose.info.item_id);
    try std.testing.expectEqual(@as(u32, 0), loose.role_uid);
    {
        var updated = try lastReply(TestWire.SyncUpdateResultScNotify, &kcp, 8711, a);
        defer updated.deinit();
        try std.testing.expectEqual(@as(u32, 17), updated.sources.items[0].source_kind);
        try std.testing.expectEqualSlices(u32, &.{1}, updated.sources.items[0].source_args.items);
        const control = updated.sources.items[updated.sources.items.len - 1];
        try std.testing.expectEqual(@as(u32, 6), control.updates.items[1].get_payload(.node).?.section_id);
    }
    try act(&session, a, .{ .action_id = supply_id, .payload = .{ .select_supply = selection } });
    {
        var repeated = try lastReply(TestWire.HandlePendingActionScRsp, &kcp, 8757, a);
        defer repeated.deinit();
        try std.testing.expectEqual(@as(u32, 0), repeated.retcode);
        try std.testing.expectEqual(before_orbs + 3, state.active.?.orbs.items.len);
        try std.testing.expectEqual(@as(u32, 6), state.active.?.initial.node.section_id);
    }
    // The fifth candidate uses the same ordinary grant and equipment path.
    state.active.?.role_count = 0;
    state.active.?.initial.node.section_id = 4;
    try std.testing.expect(try state.advanceNode(a, cfg));
    try act(&session, a, .{ .action_id = state.active.?.action_base + 3, .payload = .{ .round_begin = .{} } });
    const second_id = state.active.?.action_base + 4;
    const second = state.active.?.supply.candidates[4];
    const before_items = state.active.?.equipment.items.len;
    selection.indices.items[0] = 5;
    try act(&session, a, .{ .action_id = second_id, .payload = .{ .select_supply = selection } });
    try std.testing.expectEqual(before_items + 1, state.active.?.equipment.items.len);
    const item = state.active.?.equipment.items[state.active.?.equipment.items.len - 1];
    try std.testing.expectEqual(second.equipment_ids[0], item.info.item_id);
    try std.testing.expectEqual(@as(u32, 9), item.info.source_type);
    try std.testing.expectEqual(@as(u32, 0), item.role_uid);
    try std.testing.expectEqual(@as(u32, 6), state.active.?.initial.node.section_id);
    // Two carried items, permanent -2 options, finite all-leftovers and one
    // salvaged leftover compose without duplicating the one-time final gold.
    state.active.?.selected_portal_id = 108;
    try state.active.?.augments.appendSlice(&.{ 131001, 100701, 100601 });
    state.active.?.role_count = 0;
    state.active.?.initial.node.chapter_id = 3;
    state.active.?.initial.node.section_id = 2;
    try std.testing.expect(try state.advanceNode(a, cfg));
    try std.testing.expectEqual(@as(usize, 3), state.active.?.supply.count);
    for (state.active.?.supply.candidates[0..3]) |candidate| {
        try std.testing.expect(candidate.equipment_ids[0] != 0 and candidate.equipment_ids[1] != 0);
    }
    const gold_before = state.active.?.gold;
    try act(&session, a, .{ .action_id = state.active.?.action_base + 3, .payload = .{ .round_begin = .{} } });
    try std.testing.expectEqual(gold_before + 30, state.active.?.gold);
    const extra_items = state.active.?.equipment.items.len;
    selection.indices.items[0] = 1;
    try act(&session, a, .{ .action_id = state.active.?.action_base + 4, .payload = .{ .select_supply = selection } });
    try std.testing.expectEqual(extra_items + 8, state.active.?.equipment.items.len);
    try std.testing.expectEqual(@as(u32, 1), state.active.?.supply.all_used[0]);
    const effects_save = try Save.encode(a, state, &session.grid_fight_formations, cfg);
    defer a.free(effects_save);
    try Save.decode(a, effects_save, state, &session.grid_fight_formations, cfg);
    state.active.?.role_count = 0;
    state.active.?.initial.node.section_id = 2;
    try std.testing.expect(try state.advanceNode(a, cfg));
    try std.testing.expectEqual(@as(usize, 3), state.active.?.supply.count);
    const gold_again = state.active.?.gold;
    try act(&session, a, .{ .action_id = state.active.?.action_base + 3, .payload = .{ .round_begin = .{} } });
    try std.testing.expectEqual(gold_again, state.active.?.gold);
    const expired_items = state.active.?.equipment.items.len;
    try act(&session, a, .{ .action_id = state.active.?.action_base + 4, .payload = .{ .select_supply = selection } });
    try std.testing.expectEqual(expired_items + 4, state.active.?.equipment.items.len);
    try std.testing.expectEqual(@as(u32, 1), state.active.?.supply.all_used[0]);

    // Portal107 inserts a Draft before the Boss, then returns to that exact
    // Boss rather than marking it completed or advancing past the battle.
    state.active.?.selected_portal_id = 107;
    state.active.?.augments.clearRetainingCapacity();
    try state.active.?.augments.append(100601);
    state.active.?.supply.final_gold_paid = false;
    state.active.?.role_count = 0;
    state.active.?.initial.node.section_id = 6;
    try std.testing.expect(try state.advanceNode(a, cfg));
    try std.testing.expectEqual(@as(u32, 7), state.active.?.initial.node.section_id);
    try std.testing.expect(state.active.?.supply.active and state.active.?.supply.before_boss);
    const boss_base = state.active.?.action_base;
    const before_boss_gold = state.active.?.gold;
    try act(&session, a, .{ .action_id = boss_base + 3, .payload = .{ .round_begin = .{} } });
    try std.testing.expectEqual(before_boss_gold + 30, state.active.?.gold);
    try act(&session, a, .{ .action_id = boss_base + 4, .payload = .{ .select_supply = selection } });
    try std.testing.expectEqual(@as(u32, 7), state.active.?.initial.node.section_id);
    try std.testing.expectEqual(boss_base, state.active.?.action_base);
    var boss_pending = (try state.makePendingAction(a)).?;
    defer boss_pending.deinit();
    try std.testing.expect(boss_pending.get_payload(.return_preparation) != null);
    try std.testing.expectEqual(boss_base + 5, boss_pending.action_id);
    try act(&session, a, .{ .action_id = boss_base + 5, .payload = .{ .return_preparation = .{} } });
    try std.testing.expect(state.active.?.preparation_ready);
    try std.testing.expectEqual(@as(u32, 7), state.active.?.initial.node.section_id);
}

test "GridFight shared projection Portal117 generates third-chapter encounters and retains rewards and Boss" {
    const a = std.testing.allocator;
    var cfg = try load(a);
    defer cfg.deinit();
    cfg.bootstrap.?.normal.chapter_id = 3;
    cfg.bootstrap.?.normal.section_id = 1;
    var state = State{};
    defer state.deinit();
    var notify = TestWire.SyncUpdateResultScNotify.init(a);
    defer notify.deinit();
    try state.start(a, cfg, .{ .season_id = cfg.season_id, .division_id = cfg.division_id });
    state.active.?.portal_choices[0] = 117;
    _ = try @import("GridFightActions.zig").apply(&state, a, cfg, .{ .action_id = 1, .payload = .{ .select_portal = .{ .portal_id = 117 } } }, &notify);
    var converted: usize = 0;
    var rewards: usize = 0;
    var bosses: usize = 0;
    while (true) {
        const current = &state.active.?;
        const n = current.initial.node;
        const raw = try cfg.battle_config.?.stage(n.route_id, n.chapter_id, n.section_id);
        const projected = try @import("GridFightEntertainment.zig").stage(current, &cfg.battle_config.?);
        try std.testing.expectEqual(raw.stage_id, projected.stage_id);
        if (std.mem.eql(u8, raw.node_type, "CampMonster")) {
            converted += 1;
            try std.testing.expect(projected.is_encounter and current.encounter.active);
            for (current.encounter.choices) |choice| {
                try std.testing.expect(choice.option_id != 0 and choice.monsters.wave_count != 0);
            }
            // The UI choices and monster plan come from the same replacement.
            var node = try state.makeNode(a);
            defer node.deinit();
            try std.testing.expectEqual(@as(usize, 2), node.get_payload(.battle_node).?.monster_choices.items.len);
        } else if (raw.is_boss) {
            bosses += 1;
            try std.testing.expect(projected.is_boss and !current.encounter.active);
        } else if (std.mem.eql(u8, raw.node_type, "Monster")) {
            rewards += 1;
            try std.testing.expectEqualStrings("Monster", projected.node_type);
            try std.testing.expect(!current.encounter.active);
        }
        if (!(try state.advanceNode(a, cfg))) break;
    }
    try std.testing.expect(converted != 0 and rewards != 0 and bosses == 1);
}

test "GridFight shared projection diversification caps real tiers before Portal142 rewards" {
    const a = std.testing.allocator;
    var cfg = try load(a);
    defer cfg.deinit();
    var state = State{};
    defer state.deinit();
    try state.start(a, cfg, .{ .season_id = cfg.season_id, .division_id = cfg.division_id });
    state.active.?.selected_portal_id = 142;
    var notify = TestWire.SyncUpdateResultScNotify.init(a);
    defer notify.deinit();
    _ = try state.acquireOwnedAugment(a, cfg, 330801, false, &notify);
    for ([_]u32{ 1003, 1222, 1225, 1301, 1303, 1310 }, 0..) |id, index| {
        _ = try state.addRole(id, 1);
        state.active.?.roles[index].pos_index = @intCast(index + 1);
    }
    // Six real Break members would normally reach the six-population reward.
    _ = try @import("GridFightTraitEffects.zig").flushBreakRewards(&state, a, cfg, &notify);
    try std.testing.expectEqual(@as(u4, 3), state.active.?.portal_effects.break_tiers_rewarded);
    try std.testing.expectEqual(@as(usize, 0), try @import("GridFightTraitEffects.zig").flushBreakRewards(&state, a, cfg, &notify));
    var snapshot = try @import("GridFightPreparationModifiers.zig").snapshot(a, &state.active.?);
    defer snapshot.deinit();
    var found = false;
    for (snapshot.modifiers.items) |modifier| {
        if (modifier.get_payload(.limit_trait_layer)) |limit| {
            try std.testing.expectEqual(@as(u32, 0), limit.trait_id);
            try std.testing.expectEqual(@as(u32, 4), limit.population_limit);
            found = true;
        }
    }
    try std.testing.expect(found);
}
