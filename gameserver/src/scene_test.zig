const std = @import("std");
const protocol = @import("protocol");
const TestWire = protocol.client;
const scene = TestWire.scene;
const command_ids = @import("protocol").client.commands;

const query_fixture = &.{ 0x52, 0xa0, 0x01, 0x18, 0xf5, 0x03, 0x22, 0x03, 0x01, 0x90, 0x4e, 0x32, 0x0f, 0x52, 0x0b, 0x67, 0x72, 0x6f, 0x75, 0x70, 0x5f, 0x70, 0x72, 0x6f, 0x62, 0x65, 0x70, 0x7b, 0x40, 0xfd, 0x91, 0x7d, 0x48, 0x8b, 0x95, 0x06, 0x70, 0x01, 0xa2, 0x01, 0x12, 0x0a, 0x05, 0x70, 0x72, 0x6f, 0x62, 0x65, 0x10, 0xf9, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0x01, 0xe2, 0x15, 0x05, 0x38, 0xd9, 0xb3, 0xe3, 0x09, 0xda, 0x5c, 0x02, 0x07, 0x09, 0x8a, 0x65, 0x28, 0x18, 0x7b, 0x42, 0x0e, 0x12, 0x05, 0x10, 0x8f, 0x4e, 0x28, 0x0b, 0x30, 0x09, 0x58, 0x7b, 0x70, 0xe9, 0x07, 0x42, 0x14, 0x30, 0x0a, 0x4a, 0x0b, 0x40, 0xe7, 0x07, 0x58, 0xd2, 0xee, 0x7a, 0x70, 0x06, 0x78, 0x01, 0x58, 0x7b, 0x70, 0xea, 0x07, 0x8a, 0x65, 0x2d, 0x42, 0x2b, 0x30, 0x01, 0x62, 0x07, 0x18, 0xeb, 0x07, 0x20, 0x03, 0x30, 0x07, 0x70, 0x8b, 0x95, 0x06, 0x7a, 0x1a, 0x0a, 0x0c, 0x08, 0x9f, 0xfe, 0x0a, 0x10, 0xc0, 0xfc, 0x15, 0x18, 0x90, 0xbf, 0x05, 0x12, 0x0a, 0x08, 0xa3, 0x13, 0x10, 0xdc, 0x58, 0x18, 0xe7, 0x8c, 0x01 };
const notify_fixture = &.{ 0x4a, 0xa0, 0x01, 0x18, 0xf5, 0x03, 0x22, 0x03, 0x01, 0x90, 0x4e, 0x32, 0x0f, 0x52, 0x0b, 0x67, 0x72, 0x6f, 0x75, 0x70, 0x5f, 0x70, 0x72, 0x6f, 0x62, 0x65, 0x70, 0x7b, 0x40, 0xfd, 0x91, 0x7d, 0x48, 0x8b, 0x95, 0x06, 0x70, 0x01, 0xa2, 0x01, 0x12, 0x0a, 0x05, 0x70, 0x72, 0x6f, 0x62, 0x65, 0x10, 0xf9, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0x01, 0xe2, 0x15, 0x05, 0x38, 0xd9, 0xb3, 0xe3, 0x09, 0xda, 0x5c, 0x02, 0x07, 0x09, 0x8a, 0x65, 0x28, 0x18, 0x7b, 0x42, 0x0e, 0x12, 0x05, 0x10, 0x8f, 0x4e, 0x28, 0x0b, 0x30, 0x09, 0x58, 0x7b, 0x70, 0xe9, 0x07, 0x42, 0x14, 0x30, 0x0a, 0x4a, 0x0b, 0x40, 0xe7, 0x07, 0x58, 0xd2, 0xee, 0x7a, 0x70, 0x06, 0x78, 0x01, 0x58, 0x7b, 0x70, 0xea, 0x07, 0x8a, 0x65, 0x2d, 0x42, 0x2b, 0x30, 0x01, 0x62, 0x07, 0x18, 0xeb, 0x07, 0x20, 0x03, 0x30, 0x07, 0x70, 0x8b, 0x95, 0x06, 0x7a, 0x1a, 0x0a, 0x0c, 0x08, 0x9f, 0xfe, 0x0a, 0x10, 0xc0, 0xfc, 0x15, 0x18, 0x90, 0xbf, 0x05, 0x12, 0x0a, 0x08, 0xa3, 0x13, 0x10, 0xdc, 0x58, 0x18, 0xe7, 0x8c, 0x01 };
const actor_fixture = &.{ 0x62, 0x07, 0x18, 0xeb, 0x07, 0x20, 0x03, 0x30, 0x07 };
const prop_fixture = &.{ 0x12, 0x05, 0x10, 0x8f, 0x4e, 0x28, 0x0b };
const monster_fixture = &.{ 0x4a, 0x0b, 0x40, 0xe7, 0x07, 0x58, 0xd2, 0xee, 0x7a, 0x70, 0x06, 0x78, 0x01 };

// The legacy builder's flat list aliases grouped entities; the caller supplies an arena.
fn makeScene(a: std.mem.Allocator) !protocol.SceneInfo {
    var source = protocol.SceneInfo.init(a);
    source.world_id = 501;
    source.entry_id = 2050301;
    source.client_pos_version = 1;
    source.leader_entity_id = 101003;
    source.scene_identifier = .{ .floor_id = 20503001 };
    try source.lighten_section_list.appendSlice(&.{ 1, 10000 });
    try source.opened_chests_list.appendSlice(&.{ 7, 9 });
    try source.floor_saved_data.append(.{ .key = try protocol.ManagedString.copy("probe", a), .value = -7 });
    try source.custom_data_list.append(.{ .group_id = 123, .save_data = try protocol.ManagedString.copy("group_probe", a) });
    var group = protocol.SceneEntityGroupInfo.init(a);
    group.group_id = 123;
    var prop = protocol.ScenePropInfo.init(a);
    prop.prop_state = 11;
    prop.prop_id = 9999;
    try group.entity_list.append(.{ .inst_id = 9, .group_id = 123, .entity_id = 1001, .entity = .{ .prop = prop } });
    var monster = protocol.SceneNpcMonsterInfo.init(a);
    monster.monster_id = 2013010;
    monster.event_id = 999;
    monster.world_level = 6;
    monster.has_custom_world_level = true;
    try group.entity_list.append(.{ .inst_id = 10, .group_id = 123, .entity_id = 1002, .entity = .{ .npc_monster = monster } });
    try source.entity_group_list.append(group);
    var players = protocol.SceneEntityGroupInfo.init(a);
    try players.entity_list.append(.{
        .inst_id = 1,
        .entity_id = 101003,
        .entity = .{ .actor = .{ .base_avatar_id = 1003, .avatar_type = @enumFromInt(3), .map_layer = 7 } },
        .motion = .{
            .pos = .{ .x = -1234, .y = 5678, .z = -9012 },
            .rot = .{ .x = -90000, .y = 180000, .z = 45000 },
        },
    });
    try source.entity_group_list.append(players);
    return source;
}

fn expectScene(value: scene.SceneInfo) !void {
    try std.testing.expectEqual(@as(u32, 501), value.world_id);
    try std.testing.expectEqual(@as(u32, 2050301), value.entry_id);
    try std.testing.expectEqual(@as(u32, 101003), value.leader_entity_id);
    try std.testing.expectEqual(@as(u32, 1), value.client_pos_version);
    try std.testing.expectEqual(@as(u32, 20503001), value.scene_identifier.?.floor_id);
    try std.testing.expectEqualSlices(u32, &.{ 1, 10000 }, value.lighten_section_list.items);
    try std.testing.expectEqualSlices(u32, &.{ 7, 9 }, value.opened_chests_list.items);
    try std.testing.expectEqualStrings("probe", value.floor_saved_data.items[0].key.getSlice());
    try std.testing.expectEqual(@as(i32, -7), value.floor_saved_data.items[0].value);
    try std.testing.expectEqualStrings("group_probe", value.custom_data_list.items[0].save_data.getSlice());
    const group = value.entity_group_list.items[0];
    try std.testing.expectEqual(@as(u32, 123), group.group_id);
    try std.testing.expectEqual(@as(u32, 11), group.entity_list.items[0].entity.?.prop.prop_state);
    try std.testing.expectEqual(@as(u32, 9999), group.entity_list.items[0].entity.?.prop.prop_id);
    const monster = group.entity_list.items[1].entity.?.npc_monster;
    try std.testing.expectEqual(@as(u32, 2013010), monster.monster_id);
    try std.testing.expectEqual(@as(u32, 999), monster.event_id);
    try std.testing.expectEqual(@as(u32, 6), monster.world_level);
    try std.testing.expect(monster.has_custom_world_level);
    const player = value.entity_group_list.items[1].entity_list.items[0];
    try std.testing.expectEqual(@as(u32, 101003), player.entity_id);
    try std.testing.expectEqual(@as(u32, 1003), player.entity.?.actor.base_avatar_id);
    try std.testing.expectEqual(@as(i32, 3), @intFromEnum(player.entity.?.actor.avatar_type));
    try std.testing.expectEqual(@as(u32, 7), player.entity.?.actor.map_layer);
    try std.testing.expectEqual(@as(i32, -1234), player.motion.?.pos.?.x);
    try std.testing.expectEqual(@as(i32, 5678), player.motion.?.pos.?.y);
    try std.testing.expectEqual(@as(i32, -9012), player.motion.?.pos.?.z);
    try std.testing.expectEqual(@as(i32, -90000), player.motion.?.rot.?.x);
    try std.testing.expectEqual(@as(i32, 180000), player.motion.?.rot.?.y);
    try std.testing.expectEqual(@as(i32, 45000), player.motion.?.rot.?.z);
}

test "scene query and notification decode independent same-version descriptors" {
    const a = std.testing.allocator;
    var query = try TestWire.GetCurSceneInfoScRsp.decode(query_fixture, a);
    defer query.deinit();
    try expectScene(query.scene.?);
    var notify = try TestWire.EnterSceneByServerScNotify.decode(notify_fixture, a);
    defer notify.deinit();
    try expectScene(notify.scene.?);
    try std.testing.expectEqual(@as(u16, 1456), try command_ids.toWire(.CmdGetCurSceneInfoScRsp));
    try std.testing.expectEqual(@as(u16, 1427), try command_ids.toWire(.CmdEnterSceneByServerScNotify));
}

test "scene oneof tags and explicit world-level gate match independent descriptors" {
    const a = std.testing.allocator;
    inline for (.{ actor_fixture, prop_fixture, monster_fixture }) |fixture| {
        var entity = try scene.SceneEntityInfo.decode(fixture, a);
        defer entity.deinit();
        const encoded = try entity.encode(a);
        defer a.free(encoded);
        try std.testing.expectEqualSlices(u8, fixture, encoded);
    }
    const combined = actor_fixture.* ++ monster_fixture.*;
    var last = try scene.SceneEntityInfo.decode(&combined, a);
    defer last.deinit();
    try std.testing.expect(last.entity.? == .npc_monster);
    try std.testing.expect(last.entity.?.npc_monster.has_custom_world_level);
}

test "shared scene adapter preserves grouped entities and owns nested storage" {
    const a = std.testing.allocator;
    var owned: scene.SceneInfo = undefined;
    {
        var arena = std.heap.ArenaAllocator.init(a);
        defer arena.deinit();
        var source = try makeScene(arena.allocator());
        owned = try source.dupe(a);
        try std.testing.expect(@intFromPtr(owned.entity_group_list.items.ptr) != @intFromPtr(source.entity_group_list.items.ptr));
        try std.testing.expect(@intFromPtr(owned.entity_group_list.items[0].entity_list.items.ptr) != @intFromPtr(source.entity_group_list.items[0].entity_list.items.ptr));
        try std.testing.expect(@intFromPtr(owned.floor_saved_data.items[0].key.getSlice().ptr) != @intFromPtr(source.floor_saved_data.items[0].key.getSlice().ptr));
        try std.testing.expect(@intFromPtr(owned.custom_data_list.items[0].save_data.getSlice().ptr) != @intFromPtr(source.custom_data_list.items[0].save_data.getSlice().ptr));
        source.entity_group_list.items[0].entity_list.items[1].entity.?.npc_monster.world_level = 99;
        source.lighten_section_list.items[0] = 77;
    }
    defer owned.deinit();
    try expectScene(owned);
    const encoded = try owned.encode(a);
    defer a.free(encoded);
    var decoded = try scene.SceneInfo.decode(encoded, a);
    defer decoded.deinit();
    try expectScene(decoded);
}

test "scene query and notification builders reuse independent owned lineup" {
    const a = std.testing.allocator;
    var arena = std.heap.ArenaAllocator.init(a);
    defer arena.deinit();
    const source = try makeScene(arena.allocator());
    var old_lineup = protocol.LineupInfo.init(arena.allocator());
    old_lineup.name = try protocol.ManagedString.copy("scene_lineup", arena.allocator());
    old_lineup.mp = 8;
    old_lineup.max_mp = 9;
    try old_lineup.avatar_list.append(.{ .id = 1003, .avatar_type = @enumFromInt(3), .hp = 10000 });
    var query = try scene.query(a, source);
    defer query.deinit();
    var notify = try scene.notify(a, source, old_lineup);
    defer notify.deinit();
    try expectScene(query.scene.?);
    try expectScene(notify.scene.?);
    old_lineup.avatar_list.items[0].id = 9999;
    try std.testing.expectEqualStrings("scene_lineup", notify.lineup.?.name.getSlice());
    try std.testing.expectEqual(@as(u32, 1003), notify.lineup.?.avatar_list.items[0].id);
    const encoded = try notify.encode(a);
    defer a.free(encoded);
    var decoded = try TestWire.EnterSceneByServerScNotify.decode(encoded, a);
    defer decoded.deinit();
    try expectScene(decoded.scene.?);
    try std.testing.expectEqual(@as(u32, 8), decoded.lineup.?.mp);
}
