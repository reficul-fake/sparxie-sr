const std = @import("std");
const protocol = @import("protocol");
const Session = @import("Session.zig");
const Packet = @import("Packet.zig");
const Kcp = @import("Kcp.zig");
const State = @import("AssistState.zig");
const C = @import("manager/config_mgr.zig");
const Manager = @import("manager/battle_mgr.zig");
const service = @import("services/assist.zig");
const lineup = @import("services/lineup.zig");
const command_ids = @import("protocol").client.commands;
const AssistWire = protocol.client.assist;
const test_allocator = std.testing.allocator;
// Fixture from independently compiled Google protobuf descriptor, retained research evidence.
const snapshot_bytes: []const u8 = &.{ 0x12, 0x26, 0x08, 0xd0, 0x0f, 0x12, 0x0f, 0x48, 0x69, 0x6d, 0x65, 0x6b, 0x6f, 0xe2, 0x80, 0xa2, 0x4e, 0x6f, 0x76, 0x61, 0x53, 0x52, 0x18, 0x46, 0x20, 0xcc, 0x9b, 0x0c, 0x38, 0x01, 0x48, 0x02, 0x60, 0xe8, 0xb6, 0x0d, 0x70, 0xc9, 0xb8, 0x0f, 0x7a, 0xa1, 0x03, 0x08, 0xe6, 0x0b, 0x12, 0x0a, 0x20, 0x94, 0xb4, 0x01, 0x30, 0x06, 0x48, 0x50, 0x58, 0x05, 0x2a, 0x06, 0x08, 0xf1, 0x94, 0x5c, 0x10, 0x06, 0x2a, 0x06, 0x08, 0xf2, 0x94, 0x5c, 0x10, 0x0a, 0x2a, 0x06, 0x08, 0xf3, 0x94, 0x5c, 0x10, 0x0a, 0x2a, 0x06, 0x08, 0xf4, 0x94, 0x5c, 0x10, 0x0a, 0x2a, 0x06, 0x08, 0xf7, 0x94, 0x5c, 0x10, 0x01, 0x2a, 0x06, 0x08, 0xd5, 0x95, 0x5c, 0x10, 0x01, 0x2a, 0x06, 0x08, 0xd6, 0x95, 0x5c, 0x10, 0x01, 0x2a, 0x06, 0x08, 0xd7, 0x95, 0x5c, 0x10, 0x01, 0x2a, 0x06, 0x08, 0xb9, 0x96, 0x5c, 0x10, 0x01, 0x2a, 0x06, 0x08, 0xba, 0x96, 0x5c, 0x10, 0x01, 0x2a, 0x06, 0x08, 0xbb, 0x96, 0x5c, 0x10, 0x01, 0x2a, 0x06, 0x08, 0xbc, 0x96, 0x5c, 0x10, 0x01, 0x2a, 0x06, 0x08, 0xbd, 0x96, 0x5c, 0x10, 0x01, 0x2a, 0x06, 0x08, 0xbe, 0x96, 0x5c, 0x10, 0x01, 0x2a, 0x06, 0x08, 0xbf, 0x96, 0x5c, 0x10, 0x01, 0x2a, 0x06, 0x08, 0xc0, 0x96, 0x5c, 0x10, 0x01, 0x2a, 0x06, 0x08, 0xc1, 0x96, 0x5c, 0x10, 0x01, 0x2a, 0x06, 0x08, 0xc2, 0x96, 0x5c, 0x10, 0x01, 0x4a, 0x28, 0x10, 0xff, 0xde, 0x03, 0x38, 0x0f, 0x48, 0x01, 0x52, 0x06, 0x08, 0x05, 0x10, 0x01, 0x18, 0x01, 0x52, 0x06, 0x08, 0x07, 0x10, 0x01, 0x18, 0x01, 0x52, 0x06, 0x08, 0x08, 0x10, 0x01, 0x18, 0x01, 0x52, 0x06, 0x08, 0x09, 0x10, 0x06, 0x18, 0x0b, 0x4a, 0x28, 0x10, 0x80, 0xdf, 0x03, 0x38, 0x0f, 0x48, 0x01, 0x52, 0x06, 0x08, 0x05, 0x10, 0x01, 0x18, 0x01, 0x52, 0x06, 0x08, 0x07, 0x10, 0x01, 0x18, 0x01, 0x52, 0x06, 0x08, 0x08, 0x10, 0x04, 0x18, 0x07, 0x52, 0x06, 0x08, 0x09, 0x10, 0x03, 0x18, 0x06, 0x4a, 0x28, 0x10, 0x81, 0xdf, 0x03, 0x38, 0x0f, 0x48, 0x05, 0x52, 0x06, 0x08, 0x05, 0x10, 0x01, 0x18, 0x01, 0x52, 0x06, 0x08, 0x07, 0x10, 0x01, 0x18, 0x01, 0x52, 0x06, 0x08, 0x08, 0x10, 0x06, 0x18, 0x0b, 0x52, 0x06, 0x08, 0x02, 0x10, 0x01, 0x18, 0x01, 0x4a, 0x28, 0x10, 0x82, 0xdf, 0x03, 0x38, 0x0f, 0x48, 0x02, 0x52, 0x06, 0x08, 0x02, 0x10, 0x01, 0x18, 0x01, 0x52, 0x06, 0x08, 0x07, 0x10, 0x01, 0x18, 0x01, 0x52, 0x06, 0x08, 0x08, 0x10, 0x01, 0x18, 0x01, 0x52, 0x06, 0x08, 0x09, 0x10, 0x06, 0x18, 0x0b, 0x4a, 0x28, 0x10, 0xab, 0xee, 0x03, 0x38, 0x0f, 0x48, 0x05, 0x52, 0x06, 0x08, 0x05, 0x10, 0x01, 0x18, 0x01, 0x52, 0x06, 0x08, 0x07, 0x10, 0x01, 0x18, 0x01, 0x52, 0x06, 0x08, 0x08, 0x10, 0x06, 0x18, 0x0b, 0x52, 0x06, 0x08, 0x09, 0x10, 0x01, 0x18, 0x01, 0x4a, 0x28, 0x10, 0xac, 0xee, 0x03, 0x38, 0x0f, 0x48, 0x04, 0x52, 0x06, 0x08, 0x02, 0x10, 0x01, 0x18, 0x01, 0x52, 0x06, 0x08, 0x07, 0x10, 0x01, 0x18, 0x01, 0x52, 0x06, 0x08, 0x08, 0x10, 0x06, 0x18, 0x0b, 0x52, 0x06, 0x08, 0x09, 0x10, 0x01, 0x18, 0x01, 0x50, 0x06, 0x68, 0x50, 0x70, 0x06 };
fn output(_: *anyopaque, _: []const u8) void {}
fn packet(body: []const u8) Packet {
    return .{ .cmd_id = 2903, .head = &.{}, .body = @constCast(body), .allocator = test_allocator };
}
fn session(kcp: *Kcp, allocator: std.mem.Allocator) Session {
    return Session.init(std.net.Address.initIp4(.{ 127, 0, 0, 1 }, 0), kcp, allocator, allocator, &C.global_game_config_cache);
}
fn dispatch(s: *Session, cmd: protocol.CmdID, body: []const u8) !void {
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
fn readConfig(allocator: std.mem.Allocator, path: []const u8) !std.json.Parsed(std.json.Value) {
    const bytes = try std.fs.cwd().readFileAlloc(allocator, path, 16 * 1024 * 1024);
    defer allocator.free(bytes);
    return std.json.parseFromSlice(std.json.Value, allocator, bytes, .{});
}
fn fixture(allocator: std.mem.Allocator) !void {
    const conf = try readConfig(allocator, "../config.json");
    defer conf.deinit();
    const rows = try readConfig(allocator, "../resources/AvatarConfig.json");
    defer rows.deinit();
    const skills = try readConfig(allocator, "../resources/AvatarSkillTreeConfig.json");
    defer skills.deinit();
    C.global_game_config_cache.game_config = try C.GameConfig.parseConfig(conf.value, allocator);
    C.global_game_config_cache.avatar_config = try C.AvatarConfig.parseAvatarConfig(rows.value, allocator);
    C.global_game_config_cache.avatar_skill_config = try C.AvatarConfig.parseAvatarSkillTreeConfig(skills.value, allocator);
}

test "AssistIntegration complete snapshot and borrowed battle projection" {
    const old = C.global_game_config_cache;
    defer C.global_game_config_cache = old;
    var arena = std.heap.ArenaAllocator.init(test_allocator);
    defer arena.deinit();
    try fixture(arena.allocator());
    var decoded = try AssistWire.AssistInfo.decode(snapshot_bytes, test_allocator);
    defer decoded.deinit();
    const encoded = try decoded.encode(test_allocator);
    defer test_allocator.free(encoded);
    try std.testing.expectEqualSlices(u8, snapshot_bytes, encoded);
    const produced = try State.makeSnapshot(test_allocator, &C.global_game_config_cache, 2000, 1510);
    defer produced.deinit();
    const bytes = try produced.encode(test_allocator);
    defer test_allocator.free(bytes);
    try std.testing.expectEqualSlices(u8, snapshot_bytes, bytes);
    // Same actual ID, different borrowed profile: producer must not consult owned stats.
    decoded.display_avatar.?.level = 70;
    decoded.display_avatar.?.rank = 1;
    decoded.display_avatar.?.equipment.?.level = 70;
    const converted = try State.toBattle(test_allocator, &decoded, 1);
    defer converted.deinit();
    try std.testing.expectEqual(@as(u32, 70), converted.level);
    try std.testing.expectEqual(@as(u32, 1), converted.rank);
    try std.testing.expectEqual(@as(u32, 70), converted.equipment_list.items[0].level);
    try std.testing.expectEqual(@as(u32, 2000), converted.assist_uid);
    try std.testing.expectEqual(@as(i32, 4), @intFromEnum(converted.avatar_type));
    try std.testing.expectEqualDeep(decoded.display_avatar.?.skilltree_list.items, converted.skilltree_list.items);
    try std.testing.expectEqualDeep(decoded.display_avatar.?.relic_list.items[0].sub_affix_list.items, converted.relic_list.items[0].sub_affix_list.items);
}

test "AssistIntegration routed lists selection typed battle query and clear maintain ownership and order" {
    const old = C.global_game_config_cache;
    defer C.global_game_config_cache = old;

    var arena = std.heap.ArenaAllocator.init(test_allocator);
    defer arena.deinit();
    try fixture(arena.allocator());
    var ctx: u8 = 0;
    var kcp = try Kcp.init(test_allocator, 1, 2, &ctx, output);
    defer kcp.deinit();
    var s = session(&kcp, test_allocator);
    defer s.deinit();
    try dispatch(&s, .CmdGetAssistListCsReq, &.{});
    var list_packet = try queued(&s, 0, .CmdGetAssistListScRsp);
    defer list_packet.deinit();
    var list = try list_packet.getProto(AssistWire.GetAssistListScRsp, test_allocator);
    defer list.deinit();
    try std.testing.expectEqual(@as(u32, 2000), list.assist_list.items[0].player_info.?.uid);
    try dispatch(&s, .CmdGetFriendAssistListCsReq, &.{ 0x78, 1 });
    var page_packet = try queued(&s, 1, .CmdGetFriendAssistListScRsp);
    defer page_packet.deinit();
    var page = try page_packet.getProto(AssistWire.GetFriendAssistListScRsp, test_allocator);
    defer page.deinit();
    try std.testing.expectEqual(@as(u32, 1), page.page_index);
    try std.testing.expectEqual(@as(usize, 0), page.assist_list.items.len);
    try dispatch(&s, .CmdSetAssistCsReq, &.{ 0x28, 0xd0, 0x0f, 0x68, 0xe6, 0x0b });
    var selected_notify = try queued(&s, 2, .CmdCurAssistChangedNotify);
    defer selected_notify.deinit();
    var ack = try queued(&s, 3, .CmdSetAssistScRsp);
    defer ack.deinit();
    const stored = s.assist_state.current().?;
    // Changing a stored snapshot proves ordinary battle and query share that source.
    s.assist_state.selected.?.display_avatar.?.level = 70;
    s.assist_state.selected.?.display_avatar.?.rank = 1;
    try dispatch(&s, .CmdGetCurAssistCsReq, &.{});
    var cur_packet = try queued(&s, 4, .CmdGetCurAssistScRsp);
    defer cur_packet.deinit();
    var cur = try cur_packet.getProto(AssistWire.GetCurAssistScRsp, test_allocator);
    defer cur.deinit();
    try std.testing.expectEqual(@as(u32, 70), cur.assist.?.display_avatar.?.level);
    var req = protocol.client.replace_lineup.ReplaceLineupCsReq.init(test_allocator);
    defer req.deinit();
    req.leader_slot = 3;
    try req.lineup_slot_list.append(.{ .id = 1217, .slot = 1, .avatar_type = @enumFromInt(3) });
    try req.lineup_slot_list.append(.{ .id = 1510, .slot = 3, .avatar_type = @enumFromInt(4), .assist_uid = 2000 });
    const body = try req.encode(test_allocator);
    defer test_allocator.free(body);
    try dispatch(&s, .CmdReplaceLineupCsReq, body);
    // A live config reload refreshes owned presets without dropping the borrow.
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    try tmp.dir.writeFile(.{ .sub_path = "config.json", .data = "{\"marker\":7}" });
    try s.lineup_state.save(test_allocator, tmp.dir, "config.json");
    const reload_path = try tmp.dir.realpathAlloc(test_allocator, "config.json");
    defer test_allocator.free(reload_path);
    try s.reloadPlayerConfig(reload_path);
    try std.testing.expectEqual(@as(u32, 3), s.lineup_state.current().?.leader_slot);
    try std.testing.expectEqual(@as(u32, 2000), s.lineup_state.current().?.find(3).?.assist_uid);
    try std.testing.expectEqual(@as(u32, 3), s.scene_state.leader_slot);
    const owned = C.global_game_config_cache.game_config.active_lineup.?;
    try std.testing.expectEqual(@as(usize, 1), owned.count);
    try std.testing.expect(owned.find(3) == null and !owned.has_assist);
    var manager = Manager.BattleManager.init(test_allocator);
    manager.selection = .{ .entry = s.lineup_state.current().?, .assist = &s.assist_state };
    var battle = try manager.createBattle();
    defer Manager.deinitSceneBattleInfo(&battle);
    try std.testing.expectEqual(@as(usize, 2), battle.battle_avatar_list.items.len);
    try std.testing.expectEqual(@as(u32, 70), battle.battle_avatar_list.items[1].level);
    try std.testing.expectEqual(@as(u32, 2000), battle.battle_avatar_list.items[1].assist_uid);
    try std.testing.expectEqual(@as(u32, 1), battle.battle_avatar_list.items[1].index);
    // Trigger attack is owned by compact battle index1 rather than sparse scene slot3.
    for (battle.buff_list.items) |buff| if (buff.id >= 1000111 and buff.id <= 1000117)
        try std.testing.expectEqual(@as(u32, 1), buff.owner_index);
    s.ordinary_battle.active = true;
    try dispatch(&s, .CmdGetCurBattleInfoCsReq, &.{});
    var battle_packet = try queued(&s, 7, .CmdGetCurBattleInfoScRsp);
    defer battle_packet.deinit();
    var current_battle = try battle_packet.getProto(protocol.client.GetCurBattleInfoScRsp, test_allocator);
    defer current_battle.deinit();
    try std.testing.expectEqual(@as(u32, stored.player_info.?.uid), current_battle.battle_info.?.battle_avatar_list.items[1].assist_uid);
    try dispatch(&s, .CmdSetAssistCsReq, &.{});
    var cleared_lineup = try queued(&s, 8, .CmdSyncLineupNotify);
    defer cleared_lineup.deinit();
    var clear_notify = try queued(&s, 9, .CmdCurAssistChangedNotify);
    defer clear_notify.deinit();
    var clear = try clear_notify.getProto(AssistWire.CurAssistChangedNotify, test_allocator);
    defer clear.deinit();
    try std.testing.expect(clear.assist == null and s.assist_state.current() == null);
    try std.testing.expectEqual(@as(usize, 1), s.lineup_state.current().?.count);
    try std.testing.expectEqual(@as(u32, 1), s.scene_state.leader_slot);
    try std.testing.expectEqual(@as(u32, 1217), s.lineup_state.current().?.slots[0].id);
    var peer_ctx: u8 = 0;
    var peer_kcp = try Kcp.init(test_allocator, 3, 4, &peer_ctx, output);
    defer peer_kcp.deinit();
    var peer = session(&peer_kcp, test_allocator);
    defer peer.deinit();
    try std.testing.expect(peer.assist_state.current() == null);
}

test "AssistIntegration invalid owner roster and unsynchronized lineup preserve previous state" {
    const old = C.global_game_config_cache;
    defer C.global_game_config_cache = old;
    var arena = std.heap.ArenaAllocator.init(test_allocator);
    defer arena.deinit();
    try fixture(arena.allocator());
    var ctx: u8 = 0;
    var kcp = try Kcp.init(test_allocator, 1, 2, &ctx, output);
    defer kcp.deinit();
    var s = session(&kcp, test_allocator);
    defer s.deinit();
    try dispatch(&s, .CmdSetAssistCsReq, &.{ 0x28, 0xd0, 0x0f, 0x68, 0xe6, 0x0b });
    const previous = s.assist_state.current().?.player_info.?.uid;
    const queued_before = kcp.snd_queue.items.len;
    const wrong_owner = packet(&.{ 0x28, 0xd1, 0x0f, 0x68, 0xe6, 0x0b });
    try std.testing.expectError(error.UnadaptedRequest, service.onSetAssist(&s, &wrong_owner, test_allocator));
    const missing_avatar = packet(&.{ 0x28, 0xd0, 0x0f, 0x68, 0xe1, 0x0b });
    try std.testing.expectError(error.UnadaptedRequest, service.onSetAssist(&s, &missing_avatar, test_allocator));
    try std.testing.expectEqual(previous, s.assist_state.current().?.player_info.?.uid);
    try std.testing.expectEqual(queued_before, kcp.snd_queue.items.len);
    var req = protocol.client.replace_lineup.ReplaceLineupCsReq.init(test_allocator);
    defer req.deinit();
    try req.lineup_slot_list.append(.{ .id = 1510, .slot = 0, .avatar_type = @enumFromInt(4), .assist_uid = 2001 });
    const body = try req.encode(test_allocator);
    defer test_allocator.free(body);
    const replace_packet = packet(body);
    try std.testing.expectError(error.UnadaptedRequest, lineup.onReplaceLineup(&s, &replace_packet, test_allocator));
    try std.testing.expect(s.lineup_state.current() == null);
    try std.testing.expectEqual(queued_before, kcp.snd_queue.items.len);
}
