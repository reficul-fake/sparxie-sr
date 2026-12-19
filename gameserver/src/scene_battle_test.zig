const std = @import("std");
const protocol = @import("protocol");
const C = @import("manager/config_mgr.zig");
const Manager = @import("manager/battle_mgr.zig");
const Service = @import("services/battle.zig");
const Logic = @import("utils/logic.zig");
const Data = @import("data.zig");
const Session = @import("Session.zig");
const Packet = @import("Packet.zig");
const Kcp = @import("Kcp.zig");
const Runtime = @import("SceneBattleConfig.zig");
const test_allocator = std.testing.allocator;

// Synthetic geometry keeps entity numbering explicit; stage/event and buff keys
// below are independently checked against the shipped 4.5.51 tables.
pub fn configure(allocator: std.mem.Allocator, props: usize, monsters: usize, world: u32) !void {
    C.global_game_config_cache.scene_battle_config = try Runtime.load(allocator, "../resources/SceneBattleConfig.json");
    var row = &C.global_game_config_cache.res_config.scene_config.items[0];
    row.props.clearRetainingCapacity();
    row.monsters.clearRetainingCapacity();
    for (0..props) |i| try row.props.append(.{ .groupId = 1, .instId = @intCast(i), .propId = 3001, .propState = 1, .pos = .{ .x = 0, .y = 0, .z = 0 }, .rot = .{ .x = 0, .y = 0, .z = 0 } });
    for (0..monsters) |_| try row.monsters.append(.{ .groupId = 55, .instId = 200007, .eventId = 20211102, .monsterId = 8001040, .pos = .{ .x = -3190, .y = 9101, .z = 95680 }, .rot = .{ .x = 0, .y = 90000, .z = 0 } });
    const stage_id = try C.global_game_config_cache.scene_battle_config.?.stageFor(20211102, world);
    var wave = std.ArrayList(u32).init(allocator);
    try wave.appendSlice(&.{ 8001050, 8001040, 8001050, 8001040 });
    var waves = std.ArrayList(std.ArrayList(u32)).init(allocator);
    try waves.append(wave);
    var stages = std.ArrayList(C.StageConfig.Stage).init(allocator);
    try stages.append(.{ .stage_id = stage_id, .level = 76, .monster_list = waves });
    C.global_game_config_cache.stage_config = .{ .stage_config = stages };
}
fn output(_: *anyopaque, _: []const u8) void {}
fn dispatch(s: *Session, wire: u16, value: anytype) !void {
    const bytes = try value.encode(test_allocator);
    defer test_allocator.free(bytes);
    const frame = try Packet.encode(wire, &.{}, @constCast(bytes), test_allocator);
    defer test_allocator.free(frame);
    try s.onMessage(frame);
}
// Negative controls call the handler directly: Session intentionally logs
// propagated errors, which Zig's runner treats as test failures.
fn rejectedCast(s: *Session, req: anytype) !void {
    const bytes = try req.encode(test_allocator);
    defer test_allocator.free(bytes);
    const packet = Packet{ .cmd_id = 1460, .head = &.{}, .body = bytes, .allocator = test_allocator };
    try Service.onSceneCastSkill(s, &packet, test_allocator);
}
fn verify(battle: protocol.client.cur_battle.SceneBattleInfo) !void {
    try std.testing.expectEqual(@as(u32, 202111026), battle.stage_id);
    try std.testing.expectEqual(@as(u32, 6), battle.world_level);
    try std.testing.expectEqual(@as(usize, 1), battle.monster_wave_list.items.len);
    const wave = battle.monster_wave_list.items[0];
    try std.testing.expectEqual(@as(u32, 76), wave.monster_param.?.level);
    try std.testing.expectEqual(@as(usize, 4), wave.monster_list.items.len);
    for (wave.monster_list.items, [_]u32{ 8001050, 8001040, 8001050, 8001040 }) |monster, id| try std.testing.expectEqual(id, monster.monster_id);
    var trigger = false;
    for (battle.buff_list.items) |buff| {
        try std.testing.expect(buff.id != 0);
        if (buff.id == 1000116) {
            trigger = true;
            try std.testing.expectEqual(@as(u32, 0), buff.owner_index);
        }
    }
    try std.testing.expect(trigger);
    try C.global_game_config_cache.scene_battle_config.?.validateBattle(battle);
}

test "SceneBattle target stage and LD attacker survive routed cast and current query" {
    const old_cache = C.global_game_config_cache;
    const old_all = Data.AllAvatars;

    const old_fun = Logic.FunMode().FunMode();
    defer {
        C.global_game_config_cache = old_cache;
        Data.AllAvatars = old_all;

        Logic.FunMode().SetFunMode(old_fun);
        Logic.Challenge().resetChallengeState();
    }
    var arena = std.heap.ArenaAllocator.init(test_allocator);
    defer arena.deinit();
    try @import("business_proxy_test.zig").fixture(arena.allocator());
    try configure(arena.allocator(), 393, 15, 6);
    C.global_game_config_cache.res_config.scene_config.items[0].planeID = 20211;
    C.global_game_config_cache.res_config.scene_config.items[0].entryID = 2021101;
    Data.AllAvatars = &.{};
    Logic.FunMode().SetFunMode(false);
    Logic.Challenge().resetChallengeState();

    var ctx: u8 = 0;
    var kcp = try Kcp.init(test_allocator, 1, 2, &ctx, output);
    defer kcp.deinit();
    var s = Session.init(std.net.Address.initIp4(.{ 127, 0, 0, 1 }, 0), &kcp, test_allocator, test_allocator, &C.global_game_config_cache);
    defer s.deinit();
    s.world_level = 6;
    s.scene_state.plane_id = 20211;
    s.scene_state.entry_id = 2021101;
    var lineup = protocol.client.replace_lineup.ReplaceLineupCsReq.init(test_allocator);
    defer lineup.deinit();
    // Attack with slot 0 while slot 3 is leader: attacker must control the buff.
    lineup.leader_slot = 3;
    try lineup.lineup_slot_list.append(.{ .id = 1508, .slot = 0, .avatar_type = @enumFromInt(3) });
    try lineup.lineup_slot_list.append(.{ .id = 1509, .slot = 3, .avatar_type = @enumFromInt(3) });
    try s.lineup_state.prepare(test_allocator);
    s.lineup_state.commit(try @import("LineupState.zig").Entry.fromRequest(lineup));
    var req = protocol.client.scene_cast_skill.SceneCastSkillCsReq.init(test_allocator);
    defer req.deinit();
    req.attacked_by_entity_id = 101508;
    req.cast_entity_id = 101508;
    req.skill_index = 1;
    try req.MOCFIAEMBFL.append(408);
    try dispatch(&s, 1460, req);
    var cast = (try Packet.parse(kcp.snd_queue.items[0].data, test_allocator)).?;
    defer cast.packet.deinit();
    try std.testing.expectEqual(@as(u16, 1416), cast.packet.cmd_id);
    const response = try cast.packet.getProto(protocol.client.scene_cast_skill.SceneCastSkillScRsp, test_allocator);
    defer response.deinit();
    try verify(response.battle_info.?);
    try std.testing.expectEqual(@as(?u32, 202111026), s.ordinary_battle.stage_id);
    try dispatch(&s, 160, protocol.GetCurBattleInfoCsReq{});
    var query = (try Packet.parse(kcp.snd_queue.items[1].data, test_allocator)).?;
    defer query.packet.deinit();
    try std.testing.expectEqual(@as(u16, 116), query.packet.cmd_id);
    const current = try query.packet.getProto(protocol.client.cur_battle.GetCurBattleInfoScRsp, test_allocator);
    defer current.deinit();
    try verify(current.battle_info.?);
    // Another connection has no ordinary battle context while this one is active.
    var idle_kcp = try Kcp.init(test_allocator, 3, 4, &ctx, output);
    defer idle_kcp.deinit();
    var idle = Session.init(s.address, &idle_kcp, test_allocator, test_allocator, &C.global_game_config_cache);
    defer idle.deinit();
    try dispatch(&idle, 160, protocol.GetCurBattleInfoCsReq{});
    var idle_packet = (try Packet.parse(idle_kcp.snd_queue.items[0].data, test_allocator)).?;
    defer idle_packet.packet.deinit();
    const idle_info = try idle_packet.packet.getProto(protocol.client.cur_battle.GetCurBattleInfoScRsp, test_allocator);
    defer idle_info.deinit();
    try std.testing.expectEqual(@as(u32, 0), idle_info.battle_info.?.stage_id);
    try std.testing.expectEqual(@as(usize, 0), idle_info.battle_info.?.battle_avatar_list.items.len);
    try std.testing.expect(!idle.ordinary_battle.active);
    try std.testing.expect(s.ordinary_battle.active);
    // Challenge owns a different party from the ordinary config. Constructing
    // either battle must not overwrite the other mode's source of avatars.
    Logic.Challenge().SetChallengeInfo(0, 0, 0, 202111026, 0, 0, 0, 0);
    try Logic.Challenge().AddAvatar(&.{1509});
    var challenge_manager = Manager.ChallegeStageManager.init(test_allocator, &C.global_game_config_cache);
    const challenge = try challenge_manager.createChallegeStage();
    defer challenge.deinit();
    try std.testing.expectEqual(@as(usize, 1), challenge.battle_avatar_list.items.len);
    try std.testing.expectEqual(@as(u32, 1509), challenge.battle_avatar_list.items[0].id);
    var ordinary_manager = Manager.BattleManager.init(test_allocator);
    const ordinary = try ordinary_manager.createBattle();
    defer ordinary.deinit();
    try std.testing.expectEqual(@as(usize, 2), ordinary.battle_avatar_list.items.len);
    try std.testing.expectEqual(@as(u32, 1508), ordinary.battle_avatar_list.items[0].id);
    try std.testing.expectEqual(@as(u32, 1509), ordinary.battle_avatar_list.items[1].id);
    Logic.Challenge().resetChallengeState();

    // Owned characters and alternate paths need no pre-existing worn-loadout row.
    Data.AllAvatars = &.{ 1303, 8001 };
    const defaults = &C.global_game_config_cache.game_config;
    var other_path = defaults.avatar_config.items[0];
    other_path.id = 8006;
    other_path.level = 65;
    other_path.promotion = 5;
    other_path.use_technique = false;
    other_path.lightcone = .{ .id = 0, .rank = 0, .level = 0, .promotion = 0 };
    other_path.relics = std.ArrayList(C.GameConfig.Relic).init(arena.allocator());
    try defaults.avatar_config.append(other_path);
    defaults.avatar_profile = try @import("AvatarProfile.zig").init(arena.allocator(), .{ .main_character = 8004 });
    lineup.lineup_slot_list.items[0].id = 1303;
    lineup.lineup_slot_list.items[1].id = 8006;
    s.lineup_state.commit(try @import("LineupState.zig").Entry.fromRequest(lineup));
    req.attacked_by_entity_id = 101303;
    req.cast_entity_id = 101303;
    const transport = @import("SessionTestSupport.zig");
    const start = transport.messageCount(&kcp);
    try dispatch(&s, 1460, req);
    const default_cast = try transport.response(protocol.client.scene_cast_skill.SceneCastSkillScRsp, &kcp, start, 1416, test_allocator);
    defer default_cast.deinit();
    try dispatch(&s, 160, protocol.GetCurBattleInfoCsReq{});
    const default_current = try transport.response(protocol.client.cur_battle.GetCurBattleInfoScRsp, &kcp, start + 1, 116, test_allocator);
    defer default_current.deinit();
    for ([_]protocol.client.cur_battle.SceneBattleInfo{ default_cast.battle_info.?, default_current.battle_info.? }) |info| {
        try std.testing.expectEqual(@as(usize, 2), info.battle_avatar_list.items.len);
        for (info.battle_avatar_list.items, [_]u32{ 1303, 8004 }, [_]u32{ 80, 65 }) |avatar, id, level| {
            try std.testing.expectEqual(id, avatar.id);
            try std.testing.expectEqual(level, avatar.level);
            try std.testing.expectEqual(@as(u32, 6), avatar.rank);
            try std.testing.expectEqual(@as(usize, 0), avatar.equipment_list.items.len);
            try std.testing.expectEqual(@as(usize, 0), avatar.relic_list.items.len);
        }
    }
    // Challenge's published party and legacy battle use the same owned defaults.
    Logic.Challenge().SetChallengeInfo(0, 0, 0, 202111026, 0, 0, 0, 0);
    try Logic.Challenge().AddAvatar(&.{ 1303, 8006 });
    const default_challenge = try challenge_manager.createChallegeStage();
    defer default_challenge.deinit();
    try std.testing.expectEqual(@as(usize, 2), default_challenge.battle_avatar_list.items.len);
    try std.testing.expectEqual(@as(u32, 8004), default_challenge.battle_avatar_list.items[1].id);
    var challenge_lineup_manager = @import("manager/lineup_mgr.zig").ChallengeLineupManager.init(test_allocator);
    const default_challenge_lineup = try challenge_lineup_manager.createPeakLineup(Logic.Challenge().GetAvatarIDs());
    defer default_challenge_lineup.deinit();
    try std.testing.expectEqual(@as(u32, 8004), default_challenge_lineup.avatar_list.items[1].id);
    Logic.Challenge().resetChallengeState();
    lineup.lineup_slot_list.items[0].id = 1508;
    lineup.lineup_slot_list.items[1].id = 1509;
    s.lineup_state.commit(try @import("LineupState.zig").Entry.fromRequest(lineup));
    req.attacked_by_entity_id = 101508;
    req.cast_entity_id = 101508;
    Data.AllAvatars = &.{};
    const before_rejections = transport.messageCount(&kcp);
    // Invalid target and missing event/world must not publish or replace state.
    req.MOCFIAEMBFL.items[0] = 999;
    try std.testing.expectError(error.UnknownSceneMonsterEntity, rejectedCast(&s, req));
    req.MOCFIAEMBFL.items[0] = 408;
    s.world_level = 99;
    try std.testing.expectError(error.UnknownSceneBattleEvent, rejectedCast(&s, req));
    s.world_level = 6;
    _ = C.global_game_config_cache.scene_battle_config.?.buffs.remove(Runtime.key(1000116, 1));
    try std.testing.expectError(error.UnknownSceneBattleBuff, rejectedCast(&s, req));
    try std.testing.expectEqual(before_rejections, transport.messageCount(&kcp));
    try std.testing.expectEqual(@as(?u32, 202111026), s.ordinary_battle.stage_id);
}

// Exercise the actual default party and all configured technique buffs, not
// only the typed lineup fixture. This was the initial login/scene path.
test "SceneBattle actual default party has only valid buffs and compact indices" {
    const old_cache = C.global_game_config_cache;
    const old_all = Data.AllAvatars;
    const old_fun = Logic.FunMode().FunMode();
    defer {
        C.global_game_config_cache = old_cache;
        Data.AllAvatars = old_all;
        Logic.FunMode().SetFunMode(old_fun);
    }
    var arena = std.heap.ArenaAllocator.init(test_allocator);
    defer arena.deinit();
    const alloc = arena.allocator();
    try @import("business_proxy_test.zig").fixture(alloc);
    try configure(alloc, 0, 1, 6);
    C.global_game_config_cache.game_config = try C.loadConfig(C.GameConfig.GameConfig, C.GameConfig.parseConfig, alloc, "../config.json");
    C.global_game_config_cache.avatar_config = try C.loadConfig(C.AvatarConfig.AvatarConfig, C.AvatarConfig.parseAvatarConfig, alloc, "../resources/AvatarConfig.json");
    C.global_game_config_cache.avatar_skill_config = try C.loadConfig(C.AvatarConfig.AvatarSkillTreeConfig, C.AvatarConfig.parseAvatarSkillTreeConfig, alloc, "../resources/AvatarSkillTreeConfig.json");
    Data.AllAvatars = &.{ 1407, 1506 };
    Logic.FunMode().SetFunMode(false);
    var manager = Manager.BattleManager.init(test_allocator);
    manager.stage = &C.global_game_config_cache.stage_config.stage_config.items[0];
    manager.runtime = &C.global_game_config_cache.scene_battle_config.?;
    manager.attacker_entity_id = 101508;
    manager.world_level = 6;
    const battle = try manager.createBattle();
    defer battle.deinit();
    try verify(battle);
    try std.testing.expectEqual(@as(usize, 4), battle.battle_avatar_list.items.len);
    for (battle.battle_avatar_list.items, 0..) |avatar, index| try std.testing.expectEqual(@as(u32, @intCast(index)), avatar.index);
    for ([_]u32{ 150801, 150901, 151001, 800501, 140703, 150602, 1000116 }) |id| {
        var found = false;
        for (battle.buff_list.items) |buff| if (buff.id == id) {
            found = true;
        };
        try std.testing.expect(found);
    }
}

const State = @import("SceneMonsterState.zig");

fn sceneCleanupDispatch(s: *Session, command: protocol.CmdID, value: anytype) !void {
    const bytes = try value.encode(test_allocator);
    defer test_allocator.free(bytes);
    const frame = try Packet.encode(try @import("protocol").client.commands.toWire(command), &.{}, bytes, test_allocator);
    defer test_allocator.free(frame);
    try s.onMessage(frame);
}
fn pop(kcp: *Kcp, cursor: *usize) !Packet {
    var bytes = std.ArrayList(u8).init(test_allocator);
    defer bytes.deinit();
    while (cursor.* < kcp.snd_queue.items.len) {
        const segment = kcp.snd_queue.items[cursor.*];
        cursor.* += 1;
        try bytes.appendSlice(segment.data);
        if (segment.frg == 0) break;
    }
    const frame = (try Packet.parse(bytes.items, test_allocator)) orelse return error.MissingTestPacket;
    return frame.packet;
}
fn castSkill(s: *Session, target: u32) !void {
    var req = protocol.client.scene_cast_skill.SceneCastSkillCsReq.init(test_allocator);
    defer req.deinit();
    req.cast_entity_id = 101508;
    req.attacked_by_entity_id = 101508;
    req.skill_index = 1;
    try req.MOCFIAEMBFL.append(target);
    try sceneCleanupDispatch(s, .CmdSceneCastSkillCsReq, req);
}
fn result(s: *Session, status: i32) !void {
    var req = protocol.client.pve_battle_result.PVEBattleResultCsReq.init(test_allocator);
    defer req.deinit();
    req.battle_id = s.scene_monsters.pending.?.battle_id;
    req.stage_id = s.scene_monsters.pending.?.stage_id;
    req.end_status = @enumFromInt(status);
    try sceneCleanupDispatch(s, .CmdPVEBattleResultCsReq, req);
}
test "SceneCleanup wire agrees with independent Google protobuf reference" {
    const targets = [_]State.Target{.{ .plane_id = 20211, .floor_id = 20211001, .entry_id = 2021101, .group_id = 55, .entity_id = 408 }};
    var notify = try protocol.client.scene_cleanup.removal(test_allocator, &targets);
    defer notify.deinit();
    const bytes = try notify.encode(test_allocator);
    defer test_allocator.free(bytes);
    // scene_cleanup_wire_preflight.json: dimension0, floor20211001, group55, entity408.
    try std.testing.expectEqualSlices(u8, &.{ 0x3a, 0x09, 0x18, 0x03, 0x32, 0x03, 0x70, 0x98, 0x03, 0x50, 0x37, 0x60, 0xb9, 0xca, 0xd1, 0x09 }, bytes);
}
test "SceneCleanup routed victory removes only participants and scene queries keep them absent" {
    const old_cache = C.global_game_config_cache;
    const old_all = Data.AllAvatars;

    const old_fun = Logic.FunMode().FunMode();
    defer {
        C.global_game_config_cache = old_cache;
        Data.AllAvatars = old_all;

        Logic.FunMode().SetFunMode(old_fun);
        Logic.Challenge().resetChallengeState();
    }
    var arena = std.heap.ArenaAllocator.init(test_allocator);
    defer arena.deinit();
    try @import("business_proxy_test.zig").fixture(arena.allocator());
    try configure(arena.allocator(), 1, 2, 6);
    C.global_game_config_cache.res_config.scene_config.items[0].props.items[0].instId = 1;
    Data.AllAvatars = &.{};
    Logic.FunMode().SetFunMode(false);
    Logic.Challenge().resetChallengeState();

    var ctx: u8 = 0;
    var kcp = try Kcp.init(test_allocator, 1, 2, &ctx, output);
    defer kcp.deinit();
    var s = Session.init(std.net.Address.initIp4(.{ 127, 0, 0, 1 }, 0), &kcp, test_allocator, test_allocator, &C.global_game_config_cache);
    defer s.deinit();
    s.world_level = 6;
    var cursor: usize = 0;
    try castSkill(&s, 3);
    var cast_packet = try pop(&kcp, &cursor);
    defer cast_packet.deinit();
    try std.testing.expectEqual(@as(u16, 1416), cast_packet.cmd_id);
    const pending = s.scene_monsters.pending.?;
    try std.testing.expectEqual(@as(usize, 1), pending.targets.items.len);
    try std.testing.expectEqual(@as(u32, 3), pending.targets.items[0].entity_id);
    try result(&s, 1);
    var reply = try pop(&kcp, &cursor);
    defer reply.deinit();
    try std.testing.expectEqual(@as(u16, 125), reply.cmd_id);
    var delta = try pop(&kcp, &cursor);
    defer delta.deinit();
    try std.testing.expectEqual(@as(u16, 1433), delta.cmd_id);
    const notify = try delta.getProto(protocol.client.scene_cleanup.SceneGroupRefreshScNotify, test_allocator);
    defer notify.deinit();
    try std.testing.expectEqual(@as(u32, 20503001), notify.floor_id);
    try std.testing.expectEqual(@as(u32, 0), notify.dimension_id);
    try std.testing.expectEqual(@as(u32, 55), notify.group_refresh_list.items[0].group_id);
    try std.testing.expectEqual(@as(u32, 3), notify.group_refresh_list.items[0].refresh_entity.items[0].get_payload(.delete_entity_id));
    try std.testing.expect(s.scene_monsters.pending == null);
    try std.testing.expect(s.scene_monsters.isDefeated(s.scene_state, 3));
    try std.testing.expect(!s.scene_monsters.isDefeated(s.scene_state, 2));
    try sceneCleanupDispatch(&s, .CmdGetCurSceneInfoCsReq, protocol.GetCurSceneInfoCsReq{});
    var query = try pop(&kcp, &cursor);
    defer query.deinit();
    const scene = try query.getProto(protocol.client.scene.GetCurSceneInfoScRsp, test_allocator);
    defer scene.deinit();
    var monster_alive = false;
    var prop_alive = false;
    var actor_alive = false;
    for (scene.scene.?.entity_group_list.items) |group| {
        for (group.entity_list.items) |entity| {
            const kind = entity.entity orelse continue;
            if (kind == .npc_monster) {
                try std.testing.expect(entity.entity_id != 3);
                if (entity.entity_id == 2) monster_alive = true;
            } else if (kind == .prop) prop_alive = true else if (kind == .actor) actor_alive = true;
        }
    }
    try std.testing.expect(monster_alive and prop_alive and actor_alive);
    try std.testing.expectEqual(kcp.snd_queue.items.len, cursor);
    // Another session using the same resource cache has an independent defeated set.
    var other = Session.init(s.address, &kcp, test_allocator, test_allocator, &C.global_game_config_cache);
    defer other.deinit();
    try std.testing.expect(!other.scene_monsters.isDefeated(s.scene_state, 3));
    // Re-entering the same map must not restore the defeated monster.
    try sceneCleanupDispatch(&s, .CmdEnterSceneCsReq, protocol.client.EnterSceneCsReq{
        .entry_id = s.scene_state.entry_id,
        .teleport_id = s.scene_state.teleport_id,
        .scene_identifier = s.scene_state.scene_identifier,
    });
    var enter_reply = try pop(&kcp, &cursor);
    defer enter_reply.deinit();
    var enter_notify = try pop(&kcp, &cursor);
    defer enter_notify.deinit();
    const entered = try enter_notify.getProto(protocol.client.scene.EnterSceneByServerScNotify, test_allocator);
    defer entered.deinit();
    for (entered.scene.?.entity_group_list.items) |group| {
        for (group.entity_list.items) |entity| {
            if (entity.entity != null and entity.entity.? == .npc_monster) try std.testing.expect(entity.entity_id != 3);
        }
    }
    // A mismatched result cannot consume a new pending battle or remove its target.
    try castSkill(&s, 2);
    var second_cast = try pop(&kcp, &cursor);
    defer second_cast.deinit();
    var stale = protocol.client.pve_battle_result.PVEBattleResultCsReq.init(test_allocator);
    defer stale.deinit();
    try std.testing.expect(s.scene_monsters.pending.?.battle_id != pending.battle_id);
    stale.battle_id = pending.battle_id;
    stale.stage_id = s.scene_monsters.pending.?.stage_id;
    stale.end_status = @enumFromInt(1);
    const bytes = try stale.encode(test_allocator);
    defer test_allocator.free(bytes);
    const packet = Packet{ .cmd_id = 134, .head = &.{}, .body = bytes, .allocator = test_allocator };
    try std.testing.expectError(error.StaleSceneBattleResult, Service.onPVEBattleResult(&s, &packet, test_allocator));
    try std.testing.expect(s.scene_monsters.pending != null);
    try std.testing.expectEqual(kcp.snd_queue.items.len, cursor);
    // Loss and quit acknowledge the battle but emit no deletion notification.
    try result(&s, 2);
    var loss = try pop(&kcp, &cursor);
    defer loss.deinit();
    try std.testing.expect(!s.scene_monsters.isDefeated(s.scene_state, 2));
    try std.testing.expectEqual(kcp.snd_queue.items.len, cursor);
    try castSkill(&s, 2);
    var third_cast = try pop(&kcp, &cursor);
    defer third_cast.deinit();
    try result(&s, 3);
    var quit = try pop(&kcp, &cursor);
    defer quit.deinit();
    try std.testing.expect(!s.scene_monsters.isDefeated(s.scene_state, 2));
    try std.testing.expectEqual(kcp.snd_queue.items.len, cursor);
}

const guard = @import("RequestGuard.zig");
const TestWire = protocol.client.scene_cast_skill;

// Independent full formal Google descriptor, not Zig round-trip fixtures.
const full_request = &[_]u8{ 0x10, 0x65, 0x20, 0x01, 0x2a, 0x08, 0x0a, 0x02, 0x10, 0x27, 0x12, 0x02, 0x08, 0x14, 0x32, 0x04, 0xd1, 0x0f, 0xd2, 0x0f, 0x3a, 0x06, 0x3a, 0x04, 0xa1, 0x1f, 0xa2, 0x1f, 0x40, 0x08, 0x4a, 0x02, 0xb9, 0x17, 0x52, 0x0d, 0x0a, 0x06, 0x64, 0x61, 0x6d, 0x61, 0x67, 0x65, 0x2d, 0x00, 0x00, 0x20, 0x40, 0x5a, 0x02, 0x01, 0x02, 0x68, 0xca, 0x01, 0x7a, 0x0c, 0x41, 0x62, 0x69, 0x6c, 0x69, 0x74, 0x79, 0x5f, 0x54, 0x65, 0x73, 0x74 };
const monster_response = &[_]u8{ 0x40, 0xca, 0x01, 0x6a, 0x05, 0x28, 0xd1, 0x0f, 0x58, 0x01, 0x6a, 0x05, 0x28, 0xd2, 0x0f, 0x58, 0x03 };

fn sessionFor(kcp: *Kcp, allocator: std.mem.Allocator) Session {
    return Session.init(std.net.Address.initIp4(.{ 127, 0, 0, 1 }, 0), kcp, allocator, allocator, &C.global_game_config_cache);
}
test "ExistingBusinessSceneCastSkill complete current request and monster response match formal descriptor" {
    const req = try TestWire.SceneCastSkillCsReq.decode(full_request, test_allocator);
    defer req.deinit();
    try std.testing.expectEqual(@as(u32, 101), req.attacked_by_entity_id);
    try std.testing.expectEqual(@as(u32, 1), req.skill_index);
    try std.testing.expectEqual(@as(u32, 202), req.cast_entity_id);
    try std.testing.expectEqualSlices(u32, &.{ 2001, 2002 }, req.MOCFIAEMBFL.items);
    try std.testing.expectEqualSlices(u32, &.{3001}, req.FDPJPADFFEF.items);
    try std.testing.expectEqualSlices(u32, &.{ 4001, 4002 }, req.PCPNJJDJEJL.items[0].IHKEOJHJHCK.items);
    try std.testing.expectEqual(@as(u32, 8), req.DEKDALGNPAK);
    try std.testing.expectEqual(@as(f32, 2.5), req.CCKBKOANOKF.items[0].DFKHBNCHKBI);
    try std.testing.expectEqualStrings("damage", req.CCKBKOANOKF.items[0].PDKNJCIEBHA.getSlice());
    try std.testing.expectEqualStrings("Ability_Test", req.maze_ability_str.getSlice());
    try std.testing.expectEqual(@as(i32, 10), req.target_motion.?.pos.?.x);
    try std.testing.expectEqual(@as(i32, -20), req.target_motion.?.rot.?.y);
    try std.testing.expectEqual(@as(i32, 2), @intFromEnum(req.skill_extra_tags.items[1]));
    const encoded = try req.encode(test_allocator);
    defer test_allocator.free(encoded);
    try std.testing.expectEqualSlices(u8, full_request, encoded);
    const rsp = try TestWire.SceneCastSkillScRsp.decode(monster_response, test_allocator);
    defer rsp.deinit();
    try std.testing.expectEqual(@as(u32, 2001), rsp.monster_battle_info.items[0].target_monster_entity_id);
    try std.testing.expectEqual(@as(i32, 3), @intFromEnum(rsp.monster_battle_info.items[1].monster_battle_type));
    const response_bytes = try rsp.encode(test_allocator);
    defer test_allocator.free(response_bytes);
    try std.testing.expectEqualSlices(u8, monster_response, response_bytes);
}
fn prepareConfig(allocator: std.mem.Allocator) !void {
    try @import("business_proxy_test.zig").fixture(allocator);
    try configure(allocator, 2000, 2, Session.DefaultWorldLevel);
    Logic.Challenge().resetChallengeState();
}
fn run(body: []const u8, challenge: bool, expected_outcome: ?i32, expected_battle: bool) !void {
    var context: u8 = 0;
    var kcp = try Kcp.init(test_allocator, 1, 2, &context, output);
    defer kcp.deinit();
    var session = sessionFor(&kcp, test_allocator);
    defer session.deinit();
    Logic.Challenge().resetChallengeState();
    if (challenge) Logic.Challenge().SetChallenge();

    const frame = try Packet.encode(1460, &.{}, @constCast(body), test_allocator);
    defer test_allocator.free(frame);
    try session.onMessage(frame);
    try std.testing.expectEqual(@as(usize, 1), kcp.snd_queue.items.len);
    var parsed = (try Packet.parse(kcp.snd_queue.items[0].data, test_allocator)).?;
    defer parsed.packet.deinit();
    try std.testing.expectEqual(@as(u16, 1416), parsed.packet.cmd_id);
    const rsp = try TestWire.SceneCastSkillScRsp.decode(parsed.packet.body, test_allocator);
    defer rsp.deinit();
    try std.testing.expectEqual(@as(u32, 202), rsp.cast_entity_id);
    try std.testing.expectEqual(expected_battle, rsp.battle_info != null);
    try std.testing.expectEqual(expected_battle and !challenge, session.ordinary_battle.active);
    if (expected_outcome) |value| {
        try std.testing.expect(rsp.monster_battle_info.items.len != 0);
        try std.testing.expectEqual(value, @intFromEnum(rsp.monster_battle_info.items[0].monster_battle_type));
    } else try std.testing.expectEqual(@as(usize, 0), rsp.monster_battle_info.items.len);
    if (expected_battle and !challenge) {
        try std.testing.expectEqual(@as(u32, 202111026), rsp.battle_info.?.stage_id);
        try std.testing.expectEqual(@as(u32, 1508), rsp.battle_info.?.battle_avatar_list.items[0].id);
    }
}
test "ExistingBusinessSceneCastSkill dispatch preserves filters ignore skip ordinary and challenge policies" {
    var arena = std.heap.ArenaAllocator.init(test_allocator);
    defer arena.deinit();

    defer C.global_game_config_cache = undefined;
    defer Logic.Challenge().resetChallengeState();
    try prepareConfig(arena.allocator());
    try std.testing.expectEqual(protocol.CmdID.CmdSceneCastSkillCsReq, try guard.resolve(1460));
    try std.testing.expectError(error.UnadaptedRequest, guard.resolve(1416));
    try run(full_request, false, 1, true);
    try run(full_request, true, 1, true);
    // Google wire tags: attacker101509/101506, skill1, target999, cast202.
    try run(&.{ 0x10, 0x85, 0x99, 0x06, 0x20, 0x01, 0x32, 0x02, 0xe7, 0x07, 0x68, 0xca, 0x01 }, false, 4, false);
    try run(&.{ 0x10, 0x82, 0x99, 0x06, 0x20, 0x01, 0x32, 0x02, 0xe7, 0x07, 0x68, 0xca, 0x01 }, false, 3, false);
    try run(&.{ 0x10, 0x82, 0x99, 0x06, 0x20, 0x01, 0x32, 0x02, 0xd1, 0x0f, 0x68, 0xca, 0x01 }, false, null, false);
    try run(&.{ 0x68, 0xca, 0x01 }, false, null, false);
}
