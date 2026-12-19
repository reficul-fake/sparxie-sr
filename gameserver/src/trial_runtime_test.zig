const std = @import("std");
const protocol = @import("protocol");
const Session = @import("Session.zig");
const Packet = @import("Packet.zig");
const Kcp = @import("Kcp.zig");
const Entry = @import("LineupState.zig").Entry;
const Trial = @import("TrialState.zig");
const Assist = @import("AssistState.zig");
const C = @import("manager/config_mgr.zig");
const Manager = @import("manager/battle_mgr.zig");
const lineup_service = @import("services/lineup.zig");
const battle_service = @import("services/battle.zig");
const Logic = @import("utils/logic.zig");
const Data = @import("data.zig");
const command_ids = @import("protocol").client.commands;
const SettingProtocol = protocol.client;
const test_allocator = std.testing.allocator;

const Saved = struct {
    cache: C.GameConfigCache,
    all: []const u32,
    fun: bool,
    fn capture() Saved {
        return .{ .cache = C.global_game_config_cache, .all = Data.AllAvatars, .fun = Logic.FunMode().FunMode() };
    }
    fn restore(self: Saved) void {
        C.global_game_config_cache = self.cache;

        Data.AllAvatars = self.all;
        Logic.FunMode().SetFunMode(self.fun);
        Logic.Challenge().resetChallengeState();
    }
};
fn output(_: *anyopaque, _: []const u8) void {}
fn parsed(allocator: std.mem.Allocator, path: []const u8) !std.json.Parsed(std.json.Value) {
    const data = try std.fs.cwd().readFileAlloc(allocator, path, 16 * 1024 * 1024);
    defer allocator.free(data);
    return std.json.parseFromSlice(std.json.Value, allocator, data, .{});
}
fn fixture(allocator: std.mem.Allocator) !void {
    const conf = try parsed(allocator, "../config.json");
    defer conf.deinit();
    const avatars = try parsed(allocator, "../resources/AvatarConfig.json");
    defer avatars.deinit();
    const skills = try parsed(allocator, "../resources/AvatarSkillTreeConfig.json");
    defer skills.deinit();
    C.global_game_config_cache.game_config = try C.GameConfig.parseConfig(conf.value, allocator);
    C.global_game_config_cache.avatar_config = try C.AvatarConfig.parseAvatarConfig(avatars.value, allocator);
    C.global_game_config_cache.avatar_skill_config = try C.AvatarConfig.parseAvatarSkillTreeConfig(skills.value, allocator);
    C.global_game_config_cache.trial_config = try Trial.load(allocator, "../resources/TrialAvatarConfig.json");
    var leader_technique_avatar = try Assist.configured(&C.global_game_config_cache, 1217);
    leader_technique_avatar.id = 1414;
    leader_technique_avatar.use_technique = true;
    try C.global_game_config_cache.game_config.avatar_config.append(leader_technique_avatar);
    // Geometry is synthetic; actor construction uses the actual scene manager.
    var row = C.ResConfig.ResConfig{
        .planeID = 20503,
        .entryID = 2050301,
        .teleports = std.ArrayList(C.ResConfig.Teleports).init(allocator),
        .props = std.ArrayList(C.ResConfig.Props).init(allocator),
        .monsters = std.ArrayList(C.ResConfig.Monsters).init(allocator),
    };
    try row.teleports.append(.{
        .anchorId = 1,
        .groupId = 1,
        .instId = 1,
        .teleportId = 1029,
        .pos = .{ .x = 10, .y = 80, .z = 70 },
        .rot = .{ .x = 0, .y = 11, .z = 0 },
    });
    var rows = std.ArrayList(C.ResConfig.ResConfig).init(allocator);
    try rows.append(row);
    C.global_game_config_cache.res_config = .{ .scene_config = rows };
    try @import("scene_battle_test.zig").configure(allocator, 0, 1, 1);
    var planes = std.ArrayList(C.MiscConfig.MazePlane).init(allocator);
    try planes.append(.{ .challenge_plane_id = 20503, .start_floor_id = 20503001, .world_id = 601, .floor_id_list = std.ArrayList(u32).init(allocator) });
    C.global_game_config_cache.maze_config = .{ .maze_plane_config = planes };
    C.global_game_config_cache.saved_values_config = .{ .floor_saved_values = std.ArrayList(C.ResConfig.SavedValues).init(allocator) };
    Data.AllAvatars = &.{ 1407, 1506 };
    Logic.FunMode().SetFunMode(false);
    Logic.Challenge().resetChallengeState();
}
fn sessionFor(kcp: *Kcp, allocator: std.mem.Allocator) Session {
    var value = Session.init(std.net.Address.initIp4(.{ 127, 0, 0, 1 }, 0), kcp, allocator, allocator, &C.global_game_config_cache);
    value.world_level = 1;
    return value;
}
fn dispatch(s: *Session, cmd: protocol.CmdID, value: anytype) !void {
    const body = try value.encode(test_allocator);
    defer test_allocator.free(body);
    const frame = try Packet.encode(try command_ids.toWire(cmd), &.{}, @constCast(body), test_allocator);
    defer test_allocator.free(frame);
    try s.onMessage(frame);
}
fn queued(s: *Session, index: usize, cmd: protocol.CmdID) !Packet {
    var result = (try Packet.parse(s.kcp.snd_queue.items[index].data, test_allocator)).?;
    errdefer result.packet.deinit();
    try std.testing.expectEqual(try command_ids.toWire(cmd), result.packet.cmd_id);
    return result.packet;
}
fn request(kind: i32, owned: ?u32) !SettingProtocol.replace_lineup.ReplaceLineupCsReq {
    var result = SettingProtocol.replace_lineup.ReplaceLineupCsReq.init(test_allocator);
    errdefer result.deinit();
    result.leader_slot = 3;
    if (owned) |id| try result.lineup_slot_list.append(.{ .id = id, .slot = 1, .avatar_type = @enumFromInt(3) });
    try result.lineup_slot_list.append(.{ .id = 1021213, .slot = 3, .avatar_type = @enumFromInt(kind) });
    return result;
}
fn expectTrial(battle: SettingProtocol.cur_battle.SceneBattleInfo, count: usize, index: usize, kind: i32) !void {
    try std.testing.expectEqual(count, battle.battle_avatar_list.items.len);
    try std.testing.expectEqual(@as(u32, 1), battle.world_level);
    for (battle.buff_list.items) |buff| {
        if (buff.owner_index != 0xffffffff) try std.testing.expect(buff.owner_index < count);
    }
    const trial = battle.battle_avatar_list.items[index];
    try std.testing.expectEqual(@as(u32, 1021213), trial.id);
    try std.testing.expectEqual(kind, @intFromEnum(trial.avatar_type));
    try std.testing.expectEqual(@as(u32, 1), trial.world_level);
    try std.testing.expectEqual(@as(u32, 40), trial.level);
    try std.testing.expectEqual(@as(u32, @intCast(index)), trial.index);
    try std.testing.expectEqual(@as(usize, 8), trial.skilltree_list.items.len);
    try std.testing.expectEqual(@as(u32, 21019), trial.equipment_list.items[0].id);
    const custom = trial.ALNJENINBPN.?;
    try std.testing.expect(custom.enabled);
    try std.testing.expectEqualSlices(u32, &.{411202}, custom.config_keys.items);
    try std.testing.expectEqual(@as(usize, 21), custom.properties.items.len);
    var critical: ?u64 = null;
    for (custom.properties.items) |property| if (property.key == 50) {
        critical = property.value;
    };
    try std.testing.expectEqual(@as(?u64, 1355093132), critical);
}

test "TrialRuntime routed mixed lineup scene leader and ordinary query preserve both identities" {
    const old = Saved.capture();
    defer old.restore();
    var arena = std.heap.ArenaAllocator.init(test_allocator);
    defer arena.deinit();
    try fixture(arena.allocator());
    var context: u8 = 0;
    var kcp = try Kcp.init(test_allocator, 1, 2, &context, output);
    defer kcp.deinit();
    var s = sessionFor(&kcp, test_allocator);
    defer s.deinit();
    var req = try request(1, 1414);
    defer req.deinit();
    try dispatch(&s, .CmdReplaceLineupCsReq, req);
    try std.testing.expectEqual(@as(usize, 2), kcp.snd_queue.items.len);
    try std.testing.expectEqual(@as(u32, 101213), s.scene_state.leader_entity_id);
    try std.testing.expectEqual(@as(u32, 1021213), s.lineup_state.current().?.find(3).?.id);
    try dispatch(&s, .CmdGetCurLineupDataCsReq, protocol.GetCurLineupDataCsReq{});
    var lp = try queued(&s, 2, .CmdGetCurLineupDataScRsp);
    defer lp.deinit();
    var lineup = try lp.getProto(SettingProtocol.GetCurLineupDataScRsp, test_allocator);
    defer lineup.deinit();
    try std.testing.expectEqual(@as(u32, 1021213), lineup.lineup.?.avatar_list.items[1].id);
    try dispatch(&s, .CmdGetCurSceneInfoCsReq, protocol.GetCurSceneInfoCsReq{});
    var sp = try queued(&s, 3, .CmdGetCurSceneInfoScRsp);
    defer sp.deinit();
    var scene = try sp.getProto(SettingProtocol.scene.GetCurSceneInfoScRsp, test_allocator);
    defer scene.deinit();
    try std.testing.expectEqual(@as(u32, 101213), scene.scene.?.leader_entity_id);
    var found = false;
    for (scene.scene.?.entity_group_list.items) |group| for (group.entity_list.items) |entity| {
        const kind = entity.entity orelse continue;
        if (kind == .actor and @intFromEnum(kind.actor.avatar_type) == 1) {
            found = true;
            try std.testing.expectEqual(@as(u32, 1213), kind.actor.base_avatar_id);
            try std.testing.expectEqual(@as(u32, 101213), entity.entity_id);
        }
    };
    try std.testing.expect(found and s.scene_state.active);
    try dispatch(&s, .CmdChangeLineupLeaderCsReq, SettingProtocol.ChangeLineupLeaderCsReq{ .slot = 1 });
    try std.testing.expectEqual(@as(u32, 101414), s.scene_state.leader_entity_id);
    try dispatch(&s, .CmdChangeLineupLeaderCsReq, SettingProtocol.ChangeLineupLeaderCsReq{ .slot = 3 });
    try std.testing.expectEqual(@as(u32, 101213), s.scene_state.leader_entity_id);
    var manager = Manager.BattleManager.init(test_allocator);
    manager.selection = try battle_service.selection(&s);
    var source = try manager.createBattle();
    defer source.deinit();
    try expectTrial(source, 2, 1, 1);
    var trigger_found = false;
    for (source.buff_list.items) |buff| if (buff.id == 1000117) {
        trigger_found = true;
        try std.testing.expectEqual(@as(u32, 1), buff.owner_index);
    };
    var leader_technique_found = false;
    for (source.buff_list.items) |buff| if (buff.id == 1000121) {
        leader_technique_found = true;
        try std.testing.expectEqual(@as(u32, 1), buff.owner_index);
    };
    try std.testing.expect(leader_technique_found);
    try std.testing.expect(trigger_found);
    s.ordinary_battle.active = true;
    try dispatch(&s, .CmdGetCurBattleInfoCsReq, protocol.GetCurBattleInfoCsReq{});
    var bp = try queued(&s, 6, .CmdGetCurBattleInfoScRsp);
    defer bp.deinit();
    var response = try bp.getProto(SettingProtocol.cur_battle.GetCurBattleInfoScRsp, test_allocator);
    defer response.deinit();
    try expectTrial(response.battle_info.?, 2, 1, 1);
}

test "TrialRuntime all ordinary response roots retain type9 full custom map" {
    const old = Saved.capture();
    defer old.restore();
    var arena = std.heap.ArenaAllocator.init(test_allocator);
    defer arena.deinit();
    try fixture(arena.allocator());
    var context: u8 = 0;
    var kcp = try Kcp.init(test_allocator, 1, 2, &context, output);
    defer kcp.deinit();
    var s = sessionFor(&kcp, test_allocator);
    defer s.deinit();
    var req = try request(9, null);
    defer req.deinit();
    try dispatch(&s, .CmdReplaceLineupCsReq, req);
    const b = SettingProtocol.business_battle;
    const f = SettingProtocol.farm_element;
    inline for (.{
        .{ protocol.CmdID.CmdStartCocoonStageCsReq, protocol.CmdID.CmdStartCocoonStageScRsp, b.StartCocoonStageCsReq, b.StartCocoonStageScRsp },
        .{ protocol.CmdID.CmdQuickStartCocoonStageCsReq, protocol.CmdID.CmdQuickStartCocoonStageScRsp, b.StartQuickCocoonStageReq, b.StartQuickCocoonStageRsp },
        .{ protocol.CmdID.CmdQuickStartFarmElementCsReq, protocol.CmdID.CmdQuickStartFarmElementScRsp, f.StartQuickFarmElementReq, f.StartQuickFarmElementRsp },
        .{ protocol.CmdID.CmdStartBattleCollegeCsReq, protocol.CmdID.CmdStartBattleCollegeScRsp, b.StartBattleCollegeCsReq, b.StartBattleCollegeScRsp },
    }) |case| {
        const before = kcp.snd_queue.items.len;
        const value = case[2].init(test_allocator);
        defer value.deinit();
        try dispatch(&s, case[0], value);
        try std.testing.expectEqual(before + 1, kcp.snd_queue.items.len);
        var packet = try queued(&s, before, case[1]);
        defer packet.deinit();
        var response = try packet.getProto(case[3], test_allocator);
        defer response.deinit();
        try expectTrial(response.battle_info.?, 1, 0, 9);
    }
    var cast = SettingProtocol.scene_cast_skill.SceneCastSkillCsReq.init(test_allocator);
    defer cast.deinit();
    cast.attacked_by_entity_id = 101213;
    cast.cast_entity_id = 101213;
    cast.skill_index = 1;
    try cast.MOCFIAEMBFL.append(1);
    const before = kcp.snd_queue.items.len;
    try dispatch(&s, .CmdSceneCastSkillCsReq, cast);
    var cast_packet = try queued(&s, before, .CmdSceneCastSkillScRsp);
    defer cast_packet.deinit();
    var cast_response = try cast_packet.getProto(SettingProtocol.scene_cast_skill.SceneCastSkillScRsp, test_allocator);
    defer cast_response.deinit();
    try expectTrial(cast_response.battle_info.?, 1, 0, 9);
    try std.testing.expect(s.ordinary_battle.active);
    try dispatch(&s, .CmdGetCurBattleInfoCsReq, protocol.GetCurBattleInfoCsReq{});
    var current_packet = try queued(&s, before + 1, .CmdGetCurBattleInfoScRsp);
    defer current_packet.deinit();
    var current = try current_packet.getProto(SettingProtocol.cur_battle.GetCurBattleInfoScRsp, test_allocator);
    defer current.deinit();
    try expectTrial(current.battle_info.?, 1, 0, 9);
}

test "TrialRuntime duplicate actor and missing trial reject selection" {
    const old = Saved.capture();
    defer old.restore();
    var arena = std.heap.ArenaAllocator.init(test_allocator);
    defer arena.deinit();
    try fixture(arena.allocator());
    var req = try request(1, null);
    defer req.deinit();
    var entry = try Entry.fromRequest(req);
    const trials = &C.global_game_config_cache.trial_config.?;
    try entry.bindTrials(trials, 1);
    var context: u8 = 0;
    var kcp = try Kcp.init(test_allocator, 1, 2, &context, output);
    defer kcp.deinit();
    var s = sessionFor(&kcp, test_allocator);
    defer s.deinit();
    var bad = try request(1, 1213);
    defer bad.deinit();
    const bytes = try bad.encode(test_allocator);
    defer test_allocator.free(bytes);
    var packet = Packet{ .cmd_id = 704, .head = &.{}, .body = bytes, .allocator = test_allocator };
    try std.testing.expectError(error.InvalidLineupAvatar, lineup_service.onReplaceLineup(&s, &packet, test_allocator));
    bad.lineup_slot_list.items[1].id = 0xffffff;
    const missing = try bad.encode(test_allocator);
    defer test_allocator.free(missing);
    packet.body = missing;
    try std.testing.expectError(error.UnadaptedRequest, lineup_service.onReplaceLineup(&s, &packet, test_allocator));
    try std.testing.expectEqual(@as(usize, 0), kcp.snd_queue.items.len);
    try std.testing.expect(s.lineup_state.current() == null);
}
