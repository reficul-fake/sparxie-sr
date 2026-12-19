const std = @import("std");
const protocol = @import("protocol");
const CurBattleWire = protocol.client.cur_battle;
const Response = CurBattleWire.GetCurBattleInfoScRsp;

// Independent bytes from the pinned formal Google descriptor.
const ORDINARY = &[_]u8{ 0x6a, 0x85, 0x01, 0x08, 0x01, 0x20, 0xdb, 0x07, 0x2a, 0x4a, 0x08, 0x01, 0x10, 0x87, 0x0b, 0x18, 0x50, 0x20, 0x02, 0x32, 0x04, 0x08, 0x65, 0x10, 0x06, 0x32, 0x04, 0x08, 0x66, 0x10, 0x0a, 0x32, 0x04, 0x08, 0x65, 0x10, 0x06, 0x3a, 0x0a, 0x08, 0x89, 0xa4, 0x01, 0x10, 0x50, 0x18, 0x06, 0x20, 0x01, 0x40, 0x90, 0x4e, 0x50, 0x06, 0x5a, 0x10, 0x08, 0xdf, 0xdd, 0x03, 0x10, 0x0f, 0x18, 0x01, 0x22, 0x06, 0x08, 0x02, 0x10, 0x03, 0x18, 0x01, 0x82, 0x01, 0x06, 0x08, 0xe4, 0x32, 0x10, 0x90, 0x4e, 0x98, 0x01, 0x01, 0x32, 0x18, 0x08, 0x64, 0x10, 0x02, 0x18, 0x01, 0x20, 0x03, 0x2a, 0x03, 0x00, 0x02, 0x00, 0x32, 0x09, 0x0a, 0x02, 0x73, 0x70, 0x15, 0x00, 0x00, 0x20, 0x40, 0x52, 0x0f, 0x12, 0x02, 0x08, 0x4b, 0x32, 0x09, 0x20, 0xd7, 0x23, 0x28, 0xd2, 0xee, 0x7a, 0x70, 0x7b, 0x60, 0x65, 0x68, 0xa8, 0x03, 0x70, 0x1e, 0x78, 0x06 };
const CHALLENGE = &[_]u8{ 0x6a, 0xa1, 0x01, 0x08, 0x01, 0x20, 0xdb, 0x07, 0x2a, 0x4a, 0x08, 0x01, 0x10, 0x87, 0x0b, 0x18, 0x50, 0x20, 0x02, 0x32, 0x04, 0x08, 0x65, 0x10, 0x06, 0x32, 0x04, 0x08, 0x66, 0x10, 0x0a, 0x32, 0x04, 0x08, 0x65, 0x10, 0x06, 0x3a, 0x0a, 0x08, 0x89, 0xa4, 0x01, 0x10, 0x50, 0x18, 0x06, 0x20, 0x01, 0x40, 0x90, 0x4e, 0x50, 0x06, 0x5a, 0x10, 0x08, 0xdf, 0xdd, 0x03, 0x10, 0x0f, 0x18, 0x01, 0x22, 0x06, 0x08, 0x02, 0x10, 0x03, 0x18, 0x01, 0x82, 0x01, 0x06, 0x08, 0xe4, 0x32, 0x10, 0x90, 0x4e, 0x98, 0x01, 0x01, 0x32, 0x18, 0x08, 0x64, 0x10, 0x02, 0x18, 0x01, 0x20, 0x03, 0x2a, 0x03, 0x00, 0x02, 0x00, 0x32, 0x09, 0x0a, 0x02, 0x73, 0x70, 0x15, 0x00, 0x00, 0x20, 0x40, 0x52, 0x0f, 0x12, 0x02, 0x08, 0x4b, 0x32, 0x09, 0x20, 0xd7, 0x23, 0x28, 0xd2, 0xee, 0x7a, 0x70, 0x7b, 0x60, 0x65, 0x68, 0xa8, 0x03, 0x70, 0x1e, 0x78, 0x06, 0xa2, 0x7d, 0x09, 0x08, 0x05, 0x12, 0x05, 0x0a, 0x03, 0x08, 0xd1, 0x0f, 0xa2, 0x7d, 0x0d, 0x08, 0x01, 0x12, 0x09, 0x0a, 0x07, 0x08, 0x92, 0x4e, 0x10, 0xc0, 0xb8, 0x02 };
const PRESENT_NESTED = &[_]u8{ 0x6a, 0x0b, 0x2a, 0x03, 0x82, 0x01, 0x00, 0x52, 0x04, 0x12, 0x00, 0x32, 0x00 };

fn expectEncoding(a: std.mem.Allocator, value: anytype, expected: []const u8) !void {
    const bytes = try value.encode(a);
    defer a.free(bytes);
    try std.testing.expectEqualSlices(u8, expected, bytes);
}

fn makeSource(a: std.mem.Allocator, challenge: bool) !protocol.SceneBattleInfo {
    var b = protocol.SceneBattleInfo.init(a);
    b.battle_id = 424;
    b.stage_id = 101;
    b.logic_random_seed = 987;
    b.world_level = 6;
    b.rounds_limit = 30;
    b.monster_wave_length = 1;
    var avatar = protocol.BattleAvatar.init(a);
    avatar.avatar_type = @enumFromInt(1);
    avatar.id = 1415;
    avatar.level = 80;
    avatar.rank = 2;
    avatar.hp = 10000;
    avatar.promotion = 6;
    avatar.enhanced_id = 1;
    avatar.sp_bar = .{ .cur_sp = 6500, .max_sp = 10000 };
    try avatar.skilltree_list.appendSlice(&.{
        .{ .point_id = 101, .level = 6 },
        .{ .point_id = 102, .level = 10 },
        .{ .point_id = 101, .level = 6 },
    });
    try avatar.equipment_list.append(.{ .id = 21001, .level = 80, .promotion = 6, .rank = 1 });
    var relic = protocol.BattleRelic.init(a);
    relic.id = 61151;
    relic.level = 15;
    relic.main_affix_id = 1;
    try relic.sub_affix_list.append(.{ .affix_id = 2, .cnt = 3, .step = 1 });
    try avatar.relic_list.append(relic);
    try b.battle_avatar_list.append(avatar);
    var wave = protocol.SceneMonsterWave.init(a);
    wave.monster_param = .{ .level = 75 };
    try wave.monster_list.append(.{ .monster_id = 2013010, .cur_hp = 123, .max_hp = 4567 });
    try b.monster_wave_list.append(wave);
    var buff = protocol.BattleBuff.init(a);
    buff.id = 100;
    buff.level = 2;
    buff.owner_index = 1;
    buff.wave_flag = 3;
    try buff.target_index_list.appendSlice(&.{ 0, 2, 0 });
    try buff.dynamic_values.append(.{ .key = try protocol.ManagedString.copy("sp", a), .value = 2.5 });
    try b.buff_list.append(buff);
    if (challenge) {
        // Match this descriptor fixture's map serialization order only.
        for ([_]u32{ 5, 1 }) |key| {
            var group = protocol.BattleTargetList.init(a);
            try group.battle_target_list.append(.{
                .id = if (key == 1) @as(u32, 10002) else 2001,
                .progress = if (key == 1) @as(u32, 40000) else 0,
            });
            try b.battle_target_info.append(.{ .key = key, .value = group });
        }
    }
    return b;
}

fn makeOwned(a: std.mem.Allocator, challenge: bool) !Response {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    return CurBattleWire.response(a, try makeSource(arena.allocator(), challenge));
}

test "CurrentBattle whole ordinary and challenge responses match independent descriptor bytes after source release" {
    const a = std.testing.allocator;
    inline for (.{ .{ false, ORDINARY }, .{ true, CHALLENGE } }) |sample| {
        var rsp = try makeOwned(a, sample[0]);
        defer rsp.deinit();
        try expectEncoding(a, rsp, sample[1]);
        var decoded = try Response.decode(sample[1], a);
        defer decoded.deinit();
        try expectEncoding(a, decoded, sample[1]);
        const b = decoded.battle_info.?;
        try std.testing.expectEqual(@as(u32, 80), b.battle_avatar_list.items[0].level);
        try std.testing.expectEqual(@as(u32, 2), b.battle_avatar_list.items[0].rank);
        const monster = b.monster_wave_list.items[0].monster_list.items[0];
        try std.testing.expectEqual(@as(u32, 123), monster.cur_hp);
        try std.testing.expectEqual(@as(u32, 4567), monster.max_hp);
    }
}

test "CurrentBattle inactive response supplies empty battle without inventing stage avatars or waves" {
    const a = std.testing.allocator;
    var absent = try CurBattleWire.response(a, null);
    defer absent.deinit();
    try expectEncoding(a, absent, &.{ 0x6a, 0x00 });
    try std.testing.expectEqual(@as(u32, 0), absent.retcode);
    const inactive = absent.battle_info.?;
    try std.testing.expectEqual(@as(u32, 0), inactive.stage_id);
    try std.testing.expectEqual(@as(u32, 0), inactive.battle_id);
    try std.testing.expectEqual(@as(usize, 0), inactive.battle_avatar_list.items.len);
    try std.testing.expectEqual(@as(usize, 0), inactive.monster_wave_list.items.len);
    var decoded_inactive = try Response.decode(&.{ 0x6a, 0x00 }, a);
    defer decoded_inactive.deinit();
    try std.testing.expect(decoded_inactive.battle_info != null);
    var arena = std.heap.ArenaAllocator.init(a);
    defer arena.deinit();
    const sa = arena.allocator();
    var source = protocol.SceneBattleInfo.init(sa);
    var present = try CurBattleWire.response(a, source);
    defer present.deinit();
    try expectEncoding(a, present, &.{ 0x6a, 0x00 });
    var wave = protocol.SceneMonsterWave.init(sa);
    wave.monster_param = .{};
    try wave.monster_list.append(.{});
    try source.monster_wave_list.append(wave);
    var avatar = protocol.BattleAvatar.init(sa);
    avatar.sp_bar = .{};
    try source.battle_avatar_list.append(avatar);
    var rsp = try CurBattleWire.response(a, source);
    defer rsp.deinit();
    try expectEncoding(a, rsp, PRESENT_NESTED);
}
