const std = @import("std");
const protocol = @import("protocol");
const Session = @import("Session.zig");
const Packet = @import("Packet.zig");
const Kcp = @import("Kcp.zig");
const command_ids = @import("protocol").client.commands;
const guard = @import("RequestGuard.zig");
const C = @import("manager/config_mgr.zig");
const Logic = @import("utils/logic.zig");
const challenge = @import("services/challenge.zig");
const battle_service = @import("services/battle.zig");
const test_allocator = std.testing.allocator;
const ChallengeWire = protocol.client.challenge;
const b = protocol.client.business_battle;
pub fn fixture(allocator: std.mem.Allocator) !void {
    var avatars = std.ArrayList(C.GameConfig.Avatar).init(allocator);
    for ([_]u32{ 1508, 1509 }) |id| {
        const avatar = C.GameConfig.Avatar{
            .id = id,
            .hp = 10000,
            .sp = 10000,
            .level = 80,
            .promotion = 6,
            .rank = 0,
            .lightcone = .{ .id = 0, .rank = 0, .level = 0, .promotion = 0 },
            .relics = std.ArrayList(C.GameConfig.Relic).init(allocator),
            .use_technique = false,
        };
        try avatars.append(avatar);
    }
    C.global_game_config_cache.avatar_skill_config = .{ .avatar_skill_tree_config = std.ArrayList(C.AvatarConfig.AvatarSkillTree).init(allocator) };
    C.global_game_config_cache.avatar_config = .{ .avatar_config = std.ArrayList(C.AvatarConfig.Avatar).init(allocator) };
    C.global_game_config_cache.game_config = .{
        .avatar_config = avatars,
        .battle_config = .{
            .battle_id = 123,
            .stage_id = 777,
            .cycle_count = 20,
            .monster_level = 0,
            .monster_wave = std.ArrayList(std.ArrayList(u32)).init(allocator),
            .blessings = std.ArrayList(u32).init(allocator),
        },
    };
    var resources = std.ArrayList(C.ResConfig.ResConfig).init(allocator);
    var planes = std.ArrayList(C.MiscConfig.MazePlane).init(allocator);
    var entrances = std.ArrayList(C.MiscConfig.MapEntrance).init(allocator);
    for ([_]u32{ 20503, 20542 }, [_]u32{ 2050301, 2054201 }, [_]u32{ 20503001, 20542001 }, 0..) |plane, entry, floor, index| {
        var row = C.ResConfig.ResConfig{
            .planeID = plane,
            .entryID = entry,
            .teleports = std.ArrayList(C.ResConfig.Teleports).init(allocator),
            .props = std.ArrayList(C.ResConfig.Props).init(allocator),
            .monsters = std.ArrayList(C.ResConfig.Monsters).init(allocator),
        };
        try row.teleports.append(.{
            .anchorId = 1,
            .groupId = 1,
            .instId = 1,
            .teleportId = if (index == 0) 1029 else 2054201,
            .pos = .{ .x = if (index == 0) 10 else 90, .y = 80, .z = 70 },
            .rot = .{ .x = 0, .y = 11, .z = 0 },
        });
        try row.props.append(.{
            .groupId = 196,
            .instId = 12,
            .propId = 3001,
            .propState = 1,
            .pos = .{ .x = 111, .y = 222, .z = 333 },
            .rot = .{ .x = 0, .y = 0, .z = 0 },
        });
        try resources.append(row);
        try planes.append(.{ .challenge_plane_id = plane, .start_floor_id = floor, .world_id = 601, .floor_id_list = std.ArrayList(u32).init(allocator) });
        try entrances.append(.{
            .id = entry,
            .floor_id = floor,
            .plane_id = plane,
            .begin_main_mission_idlist = std.ArrayList(u32).init(allocator),
            .finish_main_mission_idlist = std.ArrayList(u32).init(allocator),
            .finish_sub_mission_idlist = std.ArrayList(u32).init(allocator),
        });
    }
    C.global_game_config_cache.res_config = .{ .scene_config = resources };
    C.global_game_config_cache.maze_config = .{ .maze_plane_config = planes };
    C.global_game_config_cache.map_entrance_config = .{ .map_entrance_config = entrances };
    C.global_game_config_cache.saved_values_config = .{ .floor_saved_values = std.ArrayList(C.ResConfig.SavedValues).init(allocator) };
}
fn output(_: *anyopaque, _: []const u8) void {}
fn sendBody(session: *Session, wire: u16, body: []const u8) !void {
    const frame = try Packet.encode(wire, &.{}, @constCast(body), test_allocator);
    defer test_allocator.free(frame);
    try session.onMessage(frame);
}
fn sessionFor(kcp: *Kcp) Session {
    return Session.init(std.net.Address.initIp4(.{ 127, 0, 0, 1 }, 0), kcp, test_allocator, test_allocator, &C.global_game_config_cache);
}
// Encoded independently using Google protobuf descriptors in the apply report.
const college_request = &.{ 0x40, 0x99, 0xf2, 0x01 };
const college_scalar_response = &.{ 0x28, 0x99, 0xf2, 0x01, 0x6a, 0x0d, 0x08, 0x02, 0x20, 0x63, 0x60, 0x89, 0x06, 0x68, 0x7b, 0x70, 0x14, 0x78, 0x06 };
test "ExistingBusinessProxy Peak exit reaches Session and returns converted scene before its response" {
    var arena = std.heap.ArenaAllocator.init(test_allocator);
    defer arena.deinit();
    try fixture(arena.allocator());
    defer C.global_game_config_cache = undefined;
    Logic.Challenge().SetChallenge();
    defer Logic.Challenge().resetChallengeState();
    var ctx: u8 = 0;
    var kcp = try Kcp.init(test_allocator, 1, 2, &ctx, output);
    defer kcp.deinit();
    var session = sessionFor(&kcp);
    defer session.deinit();
    var ordinary_request = protocol.client.replace_lineup.ReplaceLineupCsReq.init(test_allocator);
    defer ordinary_request.deinit();
    ordinary_request.index = 2;
    ordinary_request.leader_slot = 2;
    try ordinary_request.lineup_slot_list.append(.{ .id = 1509, .slot = 2, .avatar_type = @enumFromInt(3) });
    var ordinary = try @import("LineupState.zig").Entry.fromRequest(ordinary_request);
    try session.lineup_state.prepare(test_allocator);
    session.lineup_state.commit(ordinary);
    // Challenge selection must not replace the ordinary team restored on exit.
    ordinary.key.is_virtual = true;
    ordinary.slots[0].id = 1508;
    session.lineup_state.store(ordinary, true);

    try sendBody(&session, 8929, &.{});
    try std.testing.expectEqual(@as(usize, 3), kcp.snd_queue.items.len);
    for (kcp.snd_queue.items, [_]u16{ 183, 1427, 8932 }) |queued, wire| {
        var parsed = (try Packet.parse(queued.data, test_allocator)).?;
        defer parsed.packet.deinit();
        try std.testing.expectEqual(wire, parsed.packet.cmd_id);
        if (wire == 1427) {
            var notify = try protocol.client.scene.EnterSceneByServerScNotify.decode(parsed.packet.body, test_allocator);
            defer notify.deinit();
            try std.testing.expectEqual(@as(u32, 2050301), notify.scene.?.entry_id);
            try std.testing.expectEqual(@as(u32, 20503001), notify.scene.?.scene_identifier.?.floor_id);
            try std.testing.expectEqual(@as(u32, 601), notify.scene.?.world_id);
            try std.testing.expectEqual(@as(usize, 1), notify.lineup.?.avatar_list.items.len);
            try std.testing.expectEqual(@as(u32, 1509), notify.lineup.?.avatar_list.items[0].id);
            try std.testing.expectEqual(@as(u32, 2), notify.lineup.?.index);
            try std.testing.expectEqual(@as(u32, 2), notify.lineup.?.leader_slot);
            try std.testing.expectEqual(@as(u32, 101509), notify.scene.?.leader_entity_id);
        } else try std.testing.expectEqual(@as(usize, 0), parsed.packet.body.len);
    }
    try std.testing.expect(!Logic.Challenge().ChallengeMode());
    try std.testing.expect(!session.lineup_state.current().?.key.is_virtual);
    try std.testing.expectEqual(@as(u32, 1509), session.lineup_state.current().?.slots[0].id);
    // The default builder must use that saved selection too, not every configured avatar.
    C.global_game_config_cache.game_config.syncLineup(&session.lineup_state);
    var builder = @import("manager/scene_mgr.zig").SceneManager.init(arena.allocator());
    const fallback = try builder.createScene(20503, 20503001, 2050301, 1029);
    try std.testing.expectEqual(@as(u32, 101509), fallback.leader_entity_id);
    var actors: usize = 0;
    for (fallback.entity_group_list.items) |group| for (group.entity_list.items) |entity| {
        const kind = entity.entity orelse continue;
        if (kind != .actor) continue;
        actors += 1;
        try std.testing.expectEqual(@as(u32, 1509), kind.actor.base_avatar_id);
    };
    try std.testing.expectEqual(@as(usize, 1), actors);
    try std.testing.expectError(error.UnadaptedRequest, guard.resolve(8932));
    try std.testing.expectEqual(@as(u16, 8998), try command_ids.toWire(.CmdLeaveChallengeTierceCsReq));
}
test "ExistingBusinessProxy College request reaches original builder with converted populated battle" {
    var arena = std.heap.ArenaAllocator.init(test_allocator);
    defer arena.deinit();
    try fixture(arena.allocator());
    defer C.global_game_config_cache = undefined;

    var ctx: u8 = 0;
    var kcp = try Kcp.init(test_allocator, 1, 2, &ctx, output);
    defer kcp.deinit();
    var session = sessionFor(&kcp);
    try sendBody(&session, 5775, college_request);
    try std.testing.expectEqual(@as(usize, 1), kcp.snd_queue.items.len);
    var parsed = (try Packet.parse(kcp.snd_queue.items[0].data, test_allocator)).?;
    defer parsed.packet.deinit();
    try std.testing.expectEqual(@as(u16, 5760), parsed.packet.cmd_id);
    var rsp = try b.StartBattleCollegeScRsp.decode(parsed.packet.body, test_allocator);
    defer rsp.deinit();
    try std.testing.expectEqual(@as(u32, 31001), rsp.id);
    try std.testing.expectEqual(@as(u32, 777), rsp.battle_info.?.stage_id);
    try std.testing.expectEqual(@as(u32, 123), rsp.battle_info.?.battle_id);
    try std.testing.expect(rsp.battle_info.?.buff_list.items.len > 0);
    try std.testing.expectEqual(@as(usize, 2), rsp.battle_info.?.battle_avatar_list.items.len);
    try std.testing.expect(session.ordinary_battle.active);
    try std.testing.expectError(error.UnadaptedRequest, guard.resolve(5760));
}
test "ExistingBusinessProxy typed College projection owns source and matches independent bytes" {
    var owned: b.StartBattleCollegeScRsp = undefined;
    {
        var arena = std.heap.ArenaAllocator.init(test_allocator);
        defer arena.deinit();
        var source = protocol.SceneBattleInfo.init(arena.allocator());
        source.monster_wave_length = 2;
        source.logic_random_seed = 99;
        source.stage_id = 777;
        source.battle_id = 123;
        source.rounds_limit = 20;
        source.world_level = 6;
        owned = try b.collegeResponse(test_allocator, 31001, source);
        source.stage_id = 1;
    }
    defer owned.deinit();
    const bytes = try owned.encode(test_allocator);
    defer test_allocator.free(bytes);
    try std.testing.expectEqualSlices(u8, college_scalar_response, bytes);
    var source = protocol.SceneBattleInfo.init(test_allocator);
    defer source.deinit();
}
test "ExistingBusinessProxy Peak response uses native retcode tag and never legacy tag" {
    const value = ChallengeWire.LeaveChallengePeakScRsp{ .retcode = 13 };
    const bytes = try value.encode(test_allocator);
    defer test_allocator.free(bytes);
    try std.testing.expectEqualSlices(u8, &.{ 0x50, 0x0d }, bytes);
    var wrong = try ChallengeWire.LeaveChallengePeakScRsp.decode(&.{ 0x58, 0x0d }, test_allocator);
    defer wrong.deinit();
    try std.testing.expectEqual(@as(u32, 0), wrong.retcode);
}

test "ExistingBusinessPeakSettings restart reaches original success reply without changing challenge state" {
    var ctx: u8 = 0;
    var kcp = try Kcp.init(test_allocator, 1, 2, &ctx, output);
    defer kcp.deinit();
    var session = sessionFor(&kcp);
    Logic.Challenge().SetChallenge();
    defer Logic.Challenge().resetChallengeState();
    try sendBody(&session, 8947, &.{});
    try std.testing.expectEqual(@as(usize, 1), kcp.snd_queue.items.len);
    var parsed = (try Packet.parse(kcp.snd_queue.items[0].data, test_allocator)).?;
    defer parsed.packet.deinit();
    try std.testing.expectEqual(@as(u16, 8925), parsed.packet.cmd_id);
    try std.testing.expectEqual(@as(usize, 0), parsed.packet.body.len);
    try std.testing.expect(Logic.Challenge().ChallengeMode());
    try std.testing.expectError(error.UnadaptedRequest, guard.resolve(8925));
    const bytes = try (ChallengeWire.ReStartChallengePeakScRsp{ .retcode = 13 }).encode(test_allocator);
    defer test_allocator.free(bytes);
    try std.testing.expectEqualSlices(u8, &.{ 0x30, 0x0d }, bytes);
}
test "ExistingBusinessPeakSettings HardMode true and false echo verified tags and update original state" {
    var ctx: u8 = 0;
    var kcp = try Kcp.init(test_allocator, 1, 2, &ctx, output);
    defer kcp.deinit();
    var session = sessionFor(&kcp);
    Logic.Challenge().SetPeakBoss(true);
    defer Logic.Challenge().SetPeakBoss(false);
    Logic.Challenge().SetChallengePeakHard(false);
    defer Logic.Challenge().SetChallengePeakHard(true);
    const cases = [_]struct { input: []const u8, expected: []const u8, hard: bool }{
        .{ .input = &.{ 0x20, 0x01, 0x68, 0x99, 0xf2, 0x01 }, .expected = &.{ 0x20, 0x99, 0xf2, 0x01, 0x78, 0x01 }, .hard = true },
        .{ .input = &.{ 0x68, 0x99, 0xf2, 0x01 }, .expected = &.{ 0x20, 0x99, 0xf2, 0x01 }, .hard = false },
    };
    for (cases, 0..) |f, index| {
        try sendBody(&session, 8940, f.input);
        var parsed = (try Packet.parse(kcp.snd_queue.items[index].data, test_allocator)).?;
        defer parsed.packet.deinit();
        try std.testing.expectEqual(@as(u16, 8908), parsed.packet.cmd_id);
        try std.testing.expectEqualSlices(u8, f.expected, parsed.packet.body);
        try std.testing.expectEqual(f.hard, Logic.Challenge().ChallengePeakHard());
    }
    try std.testing.expectError(error.UnadaptedRequest, guard.resolve(8908));
}
const farm = protocol.client.farm_element;
const scene_service = @import("services/scene.zig");
const farm_active_request = &.{ 0x10, 0xd2, 0x09, 0x68, 0x62, 0x70, 0x06 };
const farm_active_response = &.{ 0x10, 0x06, 0x68, 0xd2, 0x09 };
const farm_quick_request = &.{ 0x10, 0x99, 0xf2, 0x01, 0x58, 0x06, 0x70, 0x62 };
const farm_quick_response = &.{ 0x1a, 0x0d, 0x08, 0x02, 0x20, 0x63, 0x60, 0x89, 0x06, 0x68, 0x7b, 0x70, 0x14, 0x78, 0x06, 0x30, 0x06, 0x60, 0x99, 0xf2, 0x01 };

test "ExistingBusinessFarm activation dispatch echoes current scalar fields with native tags" {
    var ctx: u8 = 0;
    var kcp = try Kcp.init(test_allocator, 1, 2, &ctx, output);
    defer kcp.deinit();
    var session = sessionFor(&kcp);
    try sendBody(&session, 1470, farm_active_request);
    try sendBody(&session, 1470, &.{});
    for (kcp.snd_queue.items, 0..) |item, index| {
        var packet = (try Packet.parse(item.data, test_allocator)).?;
        defer packet.packet.deinit();
        try std.testing.expectEqual(@as(u16, 1426), packet.packet.cmd_id);
        try std.testing.expectEqualSlices(u8, if (index == 0) farm_active_response else &.{}, packet.packet.body);
    }
    try std.testing.expectEqual(@as(usize, 2), kcp.snd_queue.items.len);
    try std.testing.expectError(error.UnadaptedRequest, guard.resolve(1426));
}
test "ExistingBusinessFarm quick start uses configured battle and returns populated converted avatars" {
    var arena = std.heap.ArenaAllocator.init(test_allocator);
    defer arena.deinit();
    try fixture(arena.allocator());
    defer C.global_game_config_cache = undefined;

    var ctx: u8 = 0;
    var kcp = try Kcp.init(test_allocator, 1, 2, &ctx, output);
    defer kcp.deinit();
    var session = sessionFor(&kcp);
    try sendBody(&session, 1358, farm_quick_request);
    try std.testing.expectEqual(@as(usize, 1), kcp.snd_queue.items.len);
    var packet = (try Packet.parse(kcp.snd_queue.items[0].data, test_allocator)).?;
    defer packet.packet.deinit();
    try std.testing.expectEqual(@as(u16, 1356), packet.packet.cmd_id);
    var rsp = try farm.StartQuickFarmElementRsp.decode(packet.packet.body, test_allocator);
    defer rsp.deinit();
    try std.testing.expectEqual(@as(u32, 31001), rsp.CLHJJFPJKJN);
    try std.testing.expectEqual(@as(u32, 6), rsp.PLKGEBACJMA);
    try std.testing.expectEqual(@as(u32, 777), rsp.battle_info.?.stage_id);
    try std.testing.expectEqual(@as(u32, 123), rsp.battle_info.?.battle_id);
    try std.testing.expectEqual(@as(usize, 2), rsp.battle_info.?.battle_avatar_list.items.len);
    try std.testing.expect(rsp.battle_info.?.buff_list.items.len > 0);
    try std.testing.expect(session.ordinary_battle.active);
    try std.testing.expectError(error.UnadaptedRequest, guard.resolve(1356));
}
test "ExistingBusinessFarm projection owns battle data and matches independent protobuf bytes" {
    var owned: farm.StartQuickFarmElementRsp = undefined;
    {
        var arena = std.heap.ArenaAllocator.init(test_allocator);
        defer arena.deinit();
        var source = protocol.SceneBattleInfo.init(arena.allocator());
        source.monster_wave_length = 2;
        source.logic_random_seed = 99;
        source.stage_id = 777;
        source.battle_id = 123;
        source.rounds_limit = 20;
        source.world_level = 6;
        owned = try farm.quickResponse(test_allocator, .{ .CLHJJFPJKJN = 31001, .PLKGEBACJMA = 6 }, source);
        source.stage_id = 1;
    }
    defer owned.deinit();
    const encoded = try owned.encode(test_allocator);
    defer test_allocator.free(encoded);
    try std.testing.expectEqualSlices(u8, farm_quick_response, encoded);
    var source = protocol.SceneBattleInfo.init(test_allocator);
    defer source.deinit();
}
const cocoon_request = &.{ 0x08, 0x06, 0x18, 0x03, 0x30, 0x04, 0x38, 0x99, 0xf2, 0x01, 0x5a, 0x04, 0x60, 0x01, 0x70, 0x04 };
const cocoon_scalar_response = &.{ 0x18, 0x03, 0x20, 0x99, 0xf2, 0x01, 0x5a, 0x0d, 0x08, 0x02, 0x20, 0x63, 0x60, 0x89, 0x06, 0x68, 0x7b, 0x70, 0x14, 0x78, 0x06 };

test "ExistingBusinessQuickCocoon actual Session returns configured populated battle and current echoes" {
    var arena = std.heap.ArenaAllocator.init(test_allocator);
    defer arena.deinit();
    try fixture(arena.allocator());
    defer C.global_game_config_cache = undefined;

    var ctx: u8 = 0;
    var kcp = try Kcp.init(test_allocator, 1, 2, &ctx, output);
    defer kcp.deinit();
    var session = sessionFor(&kcp);
    try sendBody(&session, 1360, cocoon_request);
    try std.testing.expectEqual(@as(usize, 1), kcp.snd_queue.items.len);
    var parsed = (try Packet.parse(kcp.snd_queue.items[0].data, test_allocator)).?;
    defer parsed.packet.deinit();
    try std.testing.expectEqual(@as(u16, 1316), parsed.packet.cmd_id);
    var rsp = try b.StartQuickCocoonStageRsp.decode(parsed.packet.body, test_allocator);
    defer rsp.deinit();
    try std.testing.expectEqual(@as(u32, 31001), rsp.ADEPENCCEMI);
    try std.testing.expectEqual(@as(u32, 3), rsp.NLJHLLLBKLM);
    try std.testing.expectEqual(@as(u32, 777), rsp.battle_info.?.stage_id);
    try std.testing.expectEqual(@as(usize, 2), rsp.battle_info.?.battle_avatar_list.items.len);
    try std.testing.expect(rsp.battle_info.?.buff_list.items.len > 0);
    try std.testing.expect(session.ordinary_battle.active);
    try std.testing.expectError(error.UnadaptedRequest, guard.resolve(1316));
}
test "ExistingBusinessQuickCocoon independent child fixtures and owned battle projection" {
    var req = try b.StartQuickCocoonStageReq.decode(cocoon_request, test_allocator);
    defer req.deinit();
    try std.testing.expectEqual(@as(u32, 1), req.MLLJAHABPMH.?.GBCGLGDDBBG);
    try std.testing.expectEqual(@as(u32, 4), req.MLLJAHABPMH.?.BGEDJGLMLEL);
    var owned: b.StartQuickCocoonStageRsp = undefined;
    {
        var arena = std.heap.ArenaAllocator.init(test_allocator);
        defer arena.deinit();
        var source = protocol.SceneBattleInfo.init(arena.allocator());
        source.monster_wave_length = 2;
        source.logic_random_seed = 99;
        source.stage_id = 777;
        source.battle_id = 123;
        source.rounds_limit = 20;
        source.world_level = 6;
        owned = try b.quickCocoonResponse(test_allocator, req, source);
        source.stage_id = 1;
    }
    defer owned.deinit();
    const bytes = try owned.encode(test_allocator);
    defer test_allocator.free(bytes);
    try std.testing.expectEqualSlices(u8, cocoon_scalar_response, bytes);
    var source = protocol.SceneBattleInfo.init(test_allocator);
    defer source.deinit();
}
const ordinary_cocoon_request = &.{ 0x18, 0x06, 0x20, 0x07, 0x38, 0x99, 0xf2, 0x01, 0x40, 0xa4, 0x03, 0x50, 0x03, 0x7a, 0x04, 0x60, 0x01, 0x70, 0x04 };

const ordinary_cocoon_weekly_request = &.{ 0x18, 0x06, 0x20, 0x07, 0x38, 0x99, 0xf2, 0x01, 0x40, 0xa4, 0x03, 0x50, 0x01, 0x7a, 0x04, 0x60, 0x01, 0x70, 0x04 };

const ordinary_cocoon_scalar_response = &.{ 0x08, 0xa4, 0x03, 0x22, 0x0d, 0x08, 0x02, 0x20, 0x63, 0x60, 0x89, 0x06, 0x68, 0x7b, 0x70, 0x14, 0x78, 0x06, 0x40, 0x03, 0x68, 0x99, 0xf2, 0x01 };

test "ExistingBusinessOrdinaryCocoon actual Session returns populated configured battle and proven echoes" {
    var arena = std.heap.ArenaAllocator.init(test_allocator);
    defer arena.deinit();
    try fixture(arena.allocator());
    defer C.global_game_config_cache = undefined;

    for ([_][]const u8{ ordinary_cocoon_request, ordinary_cocoon_weekly_request }, [_]u32{ 3, 1 }) |body, wave| {
        var ctx: u8 = 0;
        var kcp = try Kcp.init(test_allocator, 1, 2, &ctx, output);
        defer kcp.deinit();
        var session = sessionFor(&kcp);
        try sendBody(&session, 1432, body);
        try std.testing.expectEqual(@as(usize, 1), kcp.snd_queue.items.len);
        var parsed = (try Packet.parse(kcp.snd_queue.items[0].data, test_allocator)).?;
        defer parsed.packet.deinit();
        try std.testing.expectEqual(@as(u16, 1484), parsed.packet.cmd_id);
        var rsp = try b.StartCocoonStageScRsp.decode(parsed.packet.body, test_allocator);
        defer rsp.deinit();
        try std.testing.expectEqual(@as(u32, 420), rsp.prop_entity_id);
        try std.testing.expectEqual(@as(u32, 31001), rsp.cocoon_id);
        try std.testing.expectEqual(wave, rsp.wave);
        try std.testing.expectEqual(@as(u32, 0), rsp.challenge_cnt);
        try std.testing.expectEqual(@as(u32, 777), rsp.battle_info.?.stage_id);
        try std.testing.expectEqual(@as(usize, 2), rsp.battle_info.?.battle_avatar_list.items.len);
        try std.testing.expect(rsp.battle_info.?.buff_list.items.len > 0);
        try std.testing.expect(session.ordinary_battle.active);
        try std.testing.expectError(error.UnadaptedRequest, guard.resolve(1484));
    }
}
test "ExistingBusinessOrdinaryCocoon independent fixtures and response owns its battle" {
    var req = try b.StartCocoonStageCsReq.decode(ordinary_cocoon_request, test_allocator);
    defer req.deinit();
    try std.testing.expectEqual(@as(u32, 7), req.NLJHLLLBKLM);
    try std.testing.expectEqual(@as(u32, 6), req.world_level);
    try std.testing.expectEqual(@as(u32, 1), req.MLLJAHABPMH.?.GBCGLGDDBBG);
    try std.testing.expectEqual(@as(u32, 4), req.MLLJAHABPMH.?.BGEDJGLMLEL);
    var owned: b.StartCocoonStageScRsp = undefined;
    {
        var arena = std.heap.ArenaAllocator.init(test_allocator);
        defer arena.deinit();
        var source = protocol.SceneBattleInfo.init(arena.allocator());
        source.monster_wave_length = 2;
        source.logic_random_seed = 99;
        source.stage_id = 777;
        source.battle_id = 123;
        source.rounds_limit = 20;
        source.world_level = 6;
        owned = try b.cocoonResponse(test_allocator, req, source);
        source.stage_id = 1;
    }
    defer owned.deinit();
    const bytes = try owned.encode(test_allocator);
    defer test_allocator.free(bytes);
    try std.testing.expectEqualSlices(u8, ordinary_cocoon_scalar_response, bytes);
    var source = protocol.SceneBattleInfo.init(test_allocator);
    defer source.deinit();
}
const peak_group_request = &.{ 0x4a, 0x0a, 0x1a, 0x06, 0xe4, 0x0b, 0xe5, 0x0b, 0xe4, 0x0b, 0x60, 0x65, 0x4a, 0x02, 0x60, 0x66, 0x4a, 0x06, 0x1a, 0x02, 0xe6, 0x0b, 0x60, 0x65, 0x68, 0x99, 0xf2, 0x01 };
const peak_group_notify = &.{ 0x3a, 0x20, 0x10, 0x03, 0x20, 0x99, 0xf2, 0x01, 0x32, 0x0a, 0x5a, 0x06, 0xe4, 0x0b, 0xe5, 0x0b, 0xe4, 0x0b, 0x68, 0x65, 0x32, 0x02, 0x68, 0x66, 0x32, 0x06, 0x5a, 0x02, 0xe6, 0x0b, 0x68, 0x65, 0x78, 0x09 };
test "ExistingBusinessPeakGroup Session queues populated notify before response and saves owned lineups" {
    Logic.Challenge().resetChallengeState();
    defer Logic.Challenge().resetChallengeState();
    var ctx: u8 = 0;
    var kcp = try Kcp.init(test_allocator, 1, 2, &ctx, output);
    defer kcp.deinit();
    var session = sessionFor(&kcp);
    try sendBody(&session, 8918, peak_group_request);
    try std.testing.expectEqual(@as(usize, 2), kcp.snd_queue.items.len);
    for (kcp.snd_queue.items, [_]u16{ 8911, 8938 }) |queued, wire| {
        var parsed = (try Packet.parse(queued.data, test_allocator)).?;
        defer parsed.packet.deinit();
        try std.testing.expectEqual(wire, parsed.packet.cmd_id);
        if (wire == 8911) {
            try std.testing.expectEqualSlices(u8, peak_group_notify, parsed.packet.body);
            var notify = try ChallengeWire.ChallengePeakGroupDataUpdateScNotify.decode(parsed.packet.body, test_allocator);
            defer notify.deinit();
            const group = notify.challenge_peak_group.?;
            try std.testing.expectEqual(@as(u32, 31001), group.peak_group_id);
            try std.testing.expectEqual(@as(u32, 3), group.max_passed_normal_levels);
            try std.testing.expectEqual(@as(u32, 9), group.max_finished_normal_targets);
            try std.testing.expectEqual(@as(usize, 3), group.peaks.items.len);
            try std.testing.expectEqualSlices(u32, &.{ 1508, 1509, 1508 }, group.peaks.items[0].peak_avatar_id_list.items);
            try std.testing.expectEqual(@as(usize, 0), group.peaks.items[1].peak_avatar_id_list.items.len);
        } else try std.testing.expectEqual(@as(usize, 0), parsed.packet.body.len);
        try std.testing.expectError(error.UnadaptedRequest, guard.resolve(wire));
    }
    // Duplicate Peak ID keeps the last saved lineup; request has been released.
    try Logic.Challenge().LoadPeakLineup(101);
    try std.testing.expectEqualSlices(u32, &.{1510}, Logic.Challenge().GetAvatarIDs().items);
    Logic.Challenge().resetChallengeState();
    try Logic.Challenge().LoadPeakLineup(102);
    try std.testing.expectEqual(@as(usize, 0), Logic.Challenge().GetAvatarIDs().items.len);
}

// Independent protobuf fixture from the same-version native tag8/uint32 layout.
test "DeactivateFarmElement decodes native entity and accepts requests without the unmapped legacy reply" {
    const body: []const u8 = &.{ 0x40, 0x81, 0x80, 0x80, 0x80, 0x0f };
    var req = try farm.DeactivateFarmElementCsReq.decode(body, test_allocator);
    defer req.deinit();
    try std.testing.expectEqual(@as(u32, 0xf0000001), req.AMOPIFLCGOO);

    var ctx: u8 = 0;
    var kcp = try Kcp.init(test_allocator, 1, 2, &ctx, output);
    defer kcp.deinit();
    var session = sessionFor(&kcp);
    try sendBody(&session, 1496, body);
    try sendBody(&session, 1496, &.{});
    try std.testing.expectEqual(@as(usize, 0), kcp.snd_queue.items.len);

    const bad = Packet{ .allocator = test_allocator, .cmd_id = 1496, .head = @constCast(@as([]const u8, &.{})), .body = @constCast(@as([]const u8, &.{ 0x40, 0x80 })) };
    if (scene_service.onDeactivateFarmElement(&session, &bad, test_allocator)) |_| return error.MalformedDeactivateFarmAccepted else |_| {}
    try std.testing.expectEqual(@as(usize, 0), kcp.snd_queue.items.len);
}
