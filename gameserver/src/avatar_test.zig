const std = @import("std");
const protocol = @import("protocol");
const TestWire = protocol.client;
const command_ids = @import("protocol").client.commands;
const Packet = @import("Packet.zig");
const REQUEST = &[_]u8{ 0x40, 0x1, 0x62, 0x9, 0xc1, 0x3e, 0x80, 0x1, 0xff, 0xff, 0xff, 0xff, 0xf };
const RESPONSE = &[_]u8{ 0x12, 0x17, 0x10, 0xc8, 0x3e, 0x20, 0x50, 0x62, 0x8, 0x1, 0x2, 0x5, 0xff, 0xff, 0xff, 0xff, 0xf, 0x68, 0x6, 0x70, 0xac, 0x2, 0x78, 0xc1, 0x3e, 0x12, 0x16, 0x10, 0xff, 0xff, 0xff, 0xff, 0xf, 0x20, 0x1, 0x68, 0x1, 0x70, 0xff, 0xff, 0xff, 0xff, 0xf, 0x78, 0xff, 0xff, 0xff, 0xff, 0xf, 0x3a, 0x2e, 0x8, 0x1, 0x10, 0x46, 0x18, 0xc8, 0x3e, 0x4a, 0x5, 0x40, 0xe9, 0x7, 0x58, 0x6, 0x4a, 0x9, 0x40, 0xff, 0xff, 0xff, 0xff, 0xf, 0x58, 0x80, 0x1, 0x50, 0x6, 0x62, 0x4, 0x28, 0x5, 0x78, 0x47, 0x62, 0x8, 0x28, 0x6, 0x78, 0xff, 0xff, 0xff, 0xff, 0xf, 0x70, 0xf9, 0x55, 0x3a, 0xc, 0x18, 0xff, 0xff, 0xff, 0xff, 0xf, 0x50, 0xff, 0xff, 0xff, 0xff, 0xf, 0x52, 0x9, 0xf9, 0x55, 0x80, 0x1, 0xff, 0xff, 0xff, 0xff, 0xf };
const RETCODE = &[_]u8{ 0x48, 0xe9, 0x7 };

fn sourceFixture(a: std.mem.Allocator) !protocol.GetAvatarDataScRsp {
    var result = protocol.GetAvatarDataScRsp.init(a);
    errdefer result.deinit();
    var first = protocol.Avatar.init(a);
    first.cur_multi_path_avatar_type = 8008;
    first.level = 80;
    first.promotion = 6;
    first.exp = 300;
    first.base_avatar_id = 8001;
    try first.has_taken_promotion_reward_list.appendSlice(&.{ 1, 2, 5, 0xffffffff });
    try result.avatar_list.append(first);
    var second = protocol.Avatar.init(a);
    second.cur_multi_path_avatar_type = 0xffffffff;
    second.level = 1;
    second.promotion = 1;
    second.exp = 0xffffffff;
    second.base_avatar_id = 0xffffffff;
    try result.avatar_list.append(second);
    var path = protocol.AvatarPathData.init(a);
    path.unk_enhanced_id = 1;
    path.path_equipment_id = 70;
    path.avatar_id = 8008;
    path.rank = 6;
    path.dressed_skin_id = 11001;
    try path.avatar_path_skill_tree.appendSlice(&.{
        .{ .point_id = 1001, .level = 6 },
        .{ .point_id = 0xffffffff, .level = 128 },
    });
    try path.equip_relic_list.appendSlice(&.{
        .{ .type = 5, .relic_unique_id = 71 },
        .{ .type = 6, .relic_unique_id = 0xffffffff },
    });
    try result.avatar_path_data_info_list.append(path);
    var last = protocol.AvatarPathData.init(a);
    last.avatar_id = 0xffffffff;
    last.rank = 0xffffffff;
    try result.avatar_path_data_info_list.append(last);
    try result.skin_list.appendSlice(&.{ 11001, 128, 0xffffffff });
    return result;
}

test "avatar request frame decodes recovered bool and independent packed ID list" {
    const a = std.testing.allocator;
    const framed = try Packet.encode(334, &.{}, @constCast(@as([]const u8, REQUEST)), a);
    defer a.free(framed);
    var parsed = (try Packet.parse(framed, a)).?;
    defer parsed.packet.deinit();
    try std.testing.expectEqual(framed.len, parsed.consumed);
    try std.testing.expectEqual(@as(?protocol.CmdID, .CmdGetAvatarDataCsReq), command_ids.fromWire(parsed.packet.cmd_id));
    var req = try parsed.packet.getProto(TestWire.GetAvatarDataCsReq, a);
    defer req.deinit();
    try std.testing.expect(req.LJJNFNNJDIE);
    try std.testing.expectEqualSlices(u32, &.{ 8001, 128, 0xffffffff }, req.JFDCOLNGGJC.items);
    const bytes = try req.encode(a);
    defer a.free(bytes);
    try std.testing.expectEqualSlices(u8, REQUEST, bytes);
}

test "avatar root and nested paths match independent descriptor bytes" {
    const a = std.testing.allocator;
    var arena = std.heap.ArenaAllocator.init(a);
    defer arena.deinit();
    const source = try sourceFixture(arena.allocator());
    var rsp = try source.dupe(a);
    defer rsp.deinit();
    const bytes = try rsp.encode(a);
    defer a.free(bytes);
    try std.testing.expectEqualSlices(u8, RESPONSE, bytes);
    var decoded = try TestWire.GetAvatarDataScRsp.decode(RESPONSE, a);
    defer decoded.deinit();
    try std.testing.expectEqual(@as(u32, 8001), decoded.avatar_list.items[0].base_avatar_id);
    try std.testing.expectEqual(@as(u32, 8008), decoded.avatar_list.items[0].cur_multi_path_avatar_type);
    const path = decoded.avatar_path_data_info_list.items[0];
    try std.testing.expectEqual(@as(u32, 8008), path.avatar_id);
    try std.testing.expectEqual(@as(u32, 70), path.path_equipment_id);
    try std.testing.expectEqual(@as(u32, 71), path.equip_relic_list.items[0].relic_unique_id);
    try std.testing.expectEqual(@as(u32, 5), path.equip_relic_list.items[0].type);
    try std.testing.expectEqual(@as(u32, 11001), path.dressed_skin_id);
    try std.testing.expectEqual(@as(u32, 1001), path.avatar_path_skill_tree.items[0].point_id);
}

test "avatar generated snapshot owns every nested list after source mutation and arena release" {
    const a = std.testing.allocator;
    var rsp: TestWire.GetAvatarDataScRsp = undefined;
    {
        var arena = std.heap.ArenaAllocator.init(a);
        defer arena.deinit();
        var source = try sourceFixture(arena.allocator());
        rsp = try source.dupe(a);
        source.skin_list.items[0] = 9;
        source.avatar_list.items[0].has_taken_promotion_reward_list.items[0] = 9;
        source.avatar_path_data_info_list.items[0].avatar_path_skill_tree.items[0].level = 9;
        source.avatar_path_data_info_list.items[0].equip_relic_list.items[0].relic_unique_id = 9;
    }
    defer rsp.deinit();
    const bytes = try rsp.encode(a);
    defer a.free(bytes);
    try std.testing.expectEqualSlices(u8, RESPONSE, bytes);
}

test "avatar retcode tag9 and complete generated growth fields roundtrip" {
    const a = std.testing.allocator;
    var source = protocol.GetAvatarDataScRsp.init(a);
    defer source.deinit();
    for ([_]u32{ 1, 1001, 0xffffffff }) |code| {
        source.retcode = code;
        var rsp = try source.dupe(a);
        defer rsp.deinit();
        try std.testing.expectEqual(code, rsp.retcode);
        const bytes = try rsp.encode(a);
        defer a.free(bytes);
        if (code == 1001) try std.testing.expectEqualSlices(u8, RETCODE, bytes);
        var decoded = try TestWire.GetAvatarDataScRsp.decode(bytes, a);
        defer decoded.deinit();
        try std.testing.expectEqual(code, decoded.retcode);
    }
    var independent = try TestWire.GetAvatarDataScRsp.decode(RETCODE ++ &[_]u8{ 0x18, 7, 0x70, 1 }, a);
    defer independent.deinit();
    try std.testing.expectEqual(@as(u32, 1001), independent.retcode);
    const bytes = try independent.encode(a);
    defer a.free(bytes);
    try std.testing.expectEqualSlices(u8, &[_]u8{ 0x18, 7 } ++ RETCODE ++ &[_]u8{ 0x70, 1 }, bytes);
}

test "avatar registered snapshot uses wire325 with independent bytes and remains outgoing only" {
    const a = std.testing.allocator;
    var arena = std.heap.ArenaAllocator.init(a);
    defer arena.deinit();
    const source = try sourceFixture(arena.allocator());
    var rsp = try source.dupe(a);
    defer rsp.deinit();
    const body = try rsp.encode(a);
    defer a.free(body);
    const framed = try Packet.encode(try command_ids.toWire(.CmdGetAvatarDataScRsp), &.{}, body, a);
    defer a.free(framed);
    try std.testing.expectEqualSlices(u8, &.{ 0x9d, 0x74, 0xc7, 0x14, 0x01, 0x45, 0x00, 0x00 }, framed[0..8]);
    var parsed = (try Packet.parse(framed, a)).?;
    defer parsed.packet.deinit();
    try std.testing.expectEqual(@as(u16, 325), parsed.packet.cmd_id);
    try std.testing.expectEqualSlices(u8, RESPONSE, parsed.packet.body);
    try std.testing.expectEqual(@as(?protocol.CmdID, null), command_ids.fromWire(325));
    try std.testing.expectEqual(@as(?protocol.CmdID, .CmdGetAvatarDataCsReq), command_ids.fromWire(334));
}

const Session = @import("Session.zig");

const Kcp = @import("Kcp.zig");
const C = @import("manager/config_mgr.zig");
const AvatarManager = @import("manager/avatar_mgr.zig");
const Uid = @import("utils/uid.zig");
const Data = @import("data.zig");
const Sync = @import("commands/sync.zig");
const test_allocator = std.testing.allocator;

// Run from gameserver/ to use the actual config, handlers and queued packet bodies.
const Fixture = struct {
    old_avatars: []const u32,
    old_uid: u32,

    fn init() !Fixture {
        const self = Fixture{ .old_avatars = Data.AllAvatars, .old_uid = Uid.getCurrentUid() };
        Data.AllAvatars = &.{};
        C.global_main_allocator = test_allocator;
        C.global_game_config_cache = undefined;
        C.global_game_config_cache.game_config = try C.loadConfig(C.GameConfig.GameConfig, C.GameConfig.parseConfig, test_allocator, "../config.json");
        errdefer C.global_game_config_cache.game_config.deinit();
        C.global_game_config_cache.avatar_skill_config.avatar_skill_tree_config = std.ArrayList(C.AvatarConfig.AvatarSkillTree).init(test_allocator);
        C.global_game_config_cache.map_entrance_config = try C.loadConfig(C.MiscConfig.MapEntranceConfig, C.MiscConfig.parseMapEntranceConfig, test_allocator, "../resources/MapEntrance.json");
        errdefer C.global_game_config_cache.map_entrance_config.deinit();
        C.global_game_config_cache.res_config = try C.loadConfig(C.ResConfig.SceneConfig, C.ResConfig.parseAnchor, test_allocator, "../resources/res.json");
        return self;
    }

    fn deinit(self: Fixture) void {
        C.global_game_config_cache.game_config.deinit();
        C.global_game_config_cache.avatar_skill_config.deinit();
        C.global_game_config_cache.map_entrance_config.deinit();
        C.global_game_config_cache.res_config.deinit();
        C.global_game_config_cache = undefined;
        Data.AllAvatars = self.old_avatars;
        Uid.setCurrentUid(self.old_uid);
    }
};

fn output(_: *anyopaque, _: []const u8) void {}
fn sessionFor(kcp: *Kcp) Session {
    return Session.init(std.net.Address.initIp4(.{ 127, 0, 0, 1 }, 0), kcp, test_allocator, test_allocator, &C.global_game_config_cache);
}
fn query(session: *Session, command: u16) !void {
    const frame = try Packet.encode(command, &.{}, @constCast(@as([]const u8, &.{})), test_allocator);
    defer test_allocator.free(frame);
    try session.onMessage(frame);
}
fn queued(kcp: *Kcp, first_segment: usize) ![]u8 {
    var result = std.ArrayList(u8).init(test_allocator);
    errdefer result.deinit();
    for (kcp.snd_queue.items[first_segment..]) |segment| try result.appendSlice(segment.data);
    return result.toOwnedSlice();
}

const Item = struct { tid: u32, owner: u32, slot: u32 };
const Inventory = struct {
    items: std.AutoHashMap(u32, Item),

    fn init() Inventory {
        return .{ .items = std.AutoHashMap(u32, Item).init(test_allocator) };
    }
    fn capture(self: *Inventory, bag: TestWire.GetBagScRsp) !void {
        for (bag.equipment_list.items) |e| try self.add(e.unique_id, .{ .tid = e.tid, .owner = e.dress_avatar_id, .slot = 0 });
        // Configured BASIC relic IDs were independently checked against the
        // same-version Excel table; their last digit is HEAD1..OBJECT6.
        for (bag.relic_list.items) |r| try self.add(r.unique_id, .{ .tid = r.tid, .owner = r.dress_avatar_id, .slot = r.tid % 10 });
    }
    fn add(self: *Inventory, uid: u32, value: Item) !void {
        try std.testing.expect(uid != 0);
        const entry = try self.items.getOrPut(uid);
        try std.testing.expect(!entry.found_existing);
        entry.value_ptr.* = value;
    }
    fn checkItems(self: Inventory, equipment: anytype, relics: anytype, equipped: bool) !void {
        const configs = C.global_game_config_cache.game_config.avatar_config.items;
        try std.testing.expectEqual(configs.len, equipment.len);
        var relic_count: usize = 0;
        for (configs) |config| relic_count += config.relics.items.len;
        try std.testing.expectEqual(relic_count, relics.len);
        var seen = std.AutoHashMap(u32, void).init(test_allocator);
        defer seen.deinit();
        for (equipment) |e| {
            const item = self.items.get(e.unique_id) orelse return error.UnknownEquipmentUid;
            try std.testing.expectEqual(@as(u32, 0), item.slot);
            try std.testing.expectEqual(item.tid, e.tid);
            try std.testing.expectEqual(if (equipped) item.owner else 0, e.dress_avatar_id);
            try std.testing.expect(!(try seen.getOrPut(e.unique_id)).found_existing);
        }
        for (relics) |r| {
            const item = self.items.get(r.unique_id) orelse return error.UnknownRelicUid;
            try std.testing.expect(item.slot >= 1 and item.slot <= 6);
            try std.testing.expectEqual(item.tid, r.tid);
            try std.testing.expectEqual(if (equipped) item.owner else 0, r.dress_avatar_id);
            try std.testing.expect(!(try seen.getOrPut(r.unique_id)).found_existing);
        }
    }
    fn checkPaths(self: Inventory, paths: anytype) !void {
        const configs = C.global_game_config_cache.game_config.avatar_config.items;
        try std.testing.expectEqual(configs.len, paths.len);
        for (paths) |path| {
            const equipment = self.items.get(path.path_equipment_id) orelse return error.DanglingLightconeUid;
            try std.testing.expectEqual(path.avatar_id, equipment.owner);
            try std.testing.expectEqual(@as(u32, 0), equipment.slot);
            var config: ?C.GameConfig.Avatar = null;
            for (configs) |candidate| {
                if (candidate.id == path.avatar_id) config = candidate;
            }
            const source = config orelse return error.UnconfiguredAvatar;
            try std.testing.expectEqual(source.lightcone.id, equipment.tid);
            try std.testing.expectEqual(source.relics.items.len, path.equip_relic_list.items.len);
            var slots = [_]bool{false} ** 7;
            for (path.equip_relic_list.items) |ref| {
                const relic = self.items.get(ref.relic_unique_id) orelse return error.DanglingRelicUid;
                try std.testing.expectEqual(path.avatar_id, relic.owner);
                try std.testing.expectEqual(relic.slot, ref.type);
                try std.testing.expect(ref.type >= 1 and ref.type <= 6);
                try std.testing.expect(!slots[ref.type]);
                slots[ref.type] = true;
                var present = false;
                for (source.relics.items) |r| {
                    if (r.id == relic.tid) present = true;
                }
                try std.testing.expect(present);
            }
        }
    }
};
const Message = enum { bag, avatar, items_unequipped, items_equipped, avatar_sync, chat, lineup };
fn checkStream(inventory: Inventory, bytes: []const u8, messages: []const Message) !void {
    var rest = bytes;
    for (messages) |message| {
        var frame = (try Packet.parse(rest, test_allocator)) orelse return error.MissingFrame;
        defer frame.packet.deinit();
        rest = rest[frame.consumed..];
        switch (message) {
            .chat => try std.testing.expectEqual(try command_ids.toWire(.CmdRevcMsgScNotify), frame.packet.cmd_id),
            .lineup => {
                try std.testing.expectEqual(try command_ids.toWire(.CmdSyncLineupNotify), frame.packet.cmd_id);
                const notify = try protocol.client.SyncLineupNotify.decode(frame.packet.body, test_allocator);
                defer notify.deinit();
                try std.testing.expectEqual(@as(u32, 1), notify.lineup.?.index);
                try std.testing.expectEqual(@as(u32, 2), notify.lineup.?.leader_slot);
                try std.testing.expectEqual(@as(usize, 1), notify.lineup.?.avatar_list.items.len);
                try std.testing.expectEqual(@as(u32, 2), notify.lineup.?.avatar_list.items[0].slot);
            },
            .bag => {
                try std.testing.expectEqual(@as(u16, 525), frame.packet.cmd_id);
                var bag = try TestWire.GetBagScRsp.decode(frame.packet.body, test_allocator);
                defer bag.deinit();
                try inventory.checkItems(bag.equipment_list.items, bag.relic_list.items, true);
            },
            .avatar => {
                try std.testing.expectEqual(@as(u16, 325), frame.packet.cmd_id);
                var avatars = try TestWire.GetAvatarDataScRsp.decode(frame.packet.body, test_allocator);
                defer avatars.deinit();
                try inventory.checkPaths(avatars.avatar_path_data_info_list.items);
            },
            .items_unequipped, .items_equipped, .avatar_sync => {
                try std.testing.expectEqual(@as(u16, 634), frame.packet.cmd_id);
                var notify = try TestWire.PlayerSyncScNotify.decode(frame.packet.body, test_allocator);
                defer notify.deinit();
                if (message == .avatar_sync) {
                    const avatars = notify.avatar_sync orelse return error.MissingAvatarSync;
                    try inventory.checkPaths(avatars.avatar_path_data_info_list.items);
                } else try inventory.checkItems(notify.equipment_list.items, notify.relic_list.items, message == .items_equipped);
            },
        }
    }
    try std.testing.expectEqual(@as(usize, 0), rest.len);
}
fn captureBag(inventory: *Inventory, kcp: *Kcp) !void {
    const bytes = try queued(kcp, 0);
    defer test_allocator.free(bytes);
    var frame = (try Packet.parse(bytes, test_allocator)) orelse return error.MissingBag;
    defer frame.packet.deinit();
    try std.testing.expectEqual(@as(u16, 525), frame.packet.cmd_id);
    try std.testing.expectEqual(bytes.len, frame.consumed);
    var bag = try TestWire.GetBagScRsp.decode(frame.packet.body, test_allocator);
    defer bag.deinit();
    try inventory.capture(bag);
    try inventory.checkItems(bag.equipment_list.items, bag.relic_list.items, true);
}

test "ConfiguredEquipment bag avatar sync and another session keep identical references" {
    const fixture = try Fixture.init();
    defer fixture.deinit();
    // Startup includes configured characters in the default roster as well.
    const normal = for (C.global_game_config_cache.game_config.avatar_config.items) |cfg| {
        if (cfg.id < 8001 and cfg.id != 1224) break cfg.id;
    } else return error.MissingConfiguredOrdinaryAvatar;
    const defaults = [_]u32{normal};
    Data.AllAvatars = &defaults;
    var ctx: u8 = 0;
    var kcp = try Kcp.init(test_allocator, 1, 2, &ctx, output);
    defer kcp.deinit();
    var session = sessionFor(&kcp);
    defer session.deinit();
    var inventory = Inventory.init();
    defer inventory.items.deinit();
    try query(&session, 534);
    try captureBag(&inventory, &kcp);
    Uid.setCurrentUid(777); // Unrelated legacy allocations must have no effect.
    try query(&session, 334);
    try query(&session, 534);
    // A file edit followed by the real command must also publish the selected team.
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    const source = try std.fs.cwd().readFileAlloc(test_allocator, "../config.json", std.math.maxInt(usize));
    defer test_allocator.free(source);
    try tmp.dir.writeFile(.{ .sub_path = "config.json", .data = source });
    const path = try tmp.dir.realpathAlloc(test_allocator, "config.json");
    defer test_allocator.free(path);
    var presets: @import("LineupState.zig") = .{};
    defer presets.deinit(test_allocator);
    var selected = @import("LineupState.zig").Entry{
        .key = @import("LineupState.zig").regularKey(1),
        .plane_id = 0,
        .leader_slot = 2,
        .NJIFBBAINEG = false,
        .GNBDLCDAMMB = false,
        .has_assist = false,
    };
    selected.slots[0] = .{ .id = normal, .slot = 2, .avatar_type = @enumFromInt(3) };
    selected.count = 1;
    try presets.prepare(test_allocator);
    presets.store(selected, true);
    try presets.save(test_allocator, std.fs.cwd(), path);
    session.player_config_path = path;
    try @import("command.zig").handleCommand(&session, "/sync", test_allocator);
    try std.testing.expectEqual(normal, session.lineup_state.current().?.find(2).?.id);
    var second_session = sessionFor(&kcp);
    defer second_session.deinit();
    try query(&second_session, 334);
    try query(&second_session, 534);
    const bytes = try queued(&kcp, 0);
    defer test_allocator.free(bytes);
    try checkStream(inventory, bytes, &.{ .bag, .avatar, .bag, .chat, .items_unequipped, .items_equipped, .avatar_sync, .lineup, .avatar, .bag });
    try std.testing.expectEqual(@as(u32, 777), Uid.getCurrentUid());

    // Removing optional presets must reset the old runtime team too.
    var original = try std.json.parseFromSlice(std.json.Value, test_allocator, source, .{});
    defer original.deinit();
    _ = original.value.object.swapRemove("lineups");
    const reset = try std.json.stringifyAlloc(test_allocator, original.value, .{});
    defer test_allocator.free(reset);
    try tmp.dir.writeFile(.{ .sub_path = "config.json", .data = reset });
    try @import("command.zig").handleCommand(&session, "/sync", test_allocator);
    try std.testing.expect(session.lineup_state.current() == null);
    try std.testing.expect(C.global_game_config_cache.game_config.active_lineup == null);
    const transport = @import("SessionTestSupport.zig");
    const reloaded = try transport.response(protocol.client.SyncLineupNotify, &kcp, transport.messageCount(&kcp) - 1, try command_ids.toWire(.CmdSyncLineupNotify), test_allocator);
    defer reloaded.deinit();
    try std.testing.expectEqual(@as(u32, 0), reloaded.lineup.?.index);
    try std.testing.expectEqual(@as(u32, 0), reloaded.lineup.?.leader_slot);
    try std.testing.expect(reloaded.lineup.?.avatar_list.items.len > 1);
    try std.testing.expectEqual(@as(u32, 0), session.scene_state.leader_slot);
}

test "ConfiguredEquipment partial and reordered loadouts have no phantom slots or UID drift" {
    const fixture = try Fixture.init();
    defer fixture.deinit();
    var ctx: u8 = 0;
    var kcp = try Kcp.init(test_allocator, 1, 2, &ctx, output);
    defer kcp.deinit();
    var session = sessionFor(&kcp);
    defer session.deinit();
    var inventory = Inventory.init();
    defer inventory.items.deinit();
    try query(&session, 534);
    try captureBag(&inventory, &kcp);
    const first_segment = kcp.snd_queue.items.len;
    const configs = C.global_game_config_cache.game_config.avatar_config.items;
    std.mem.reverse(C.GameConfig.Avatar, configs);
    const relics = &configs[0].relics;
    const first = relics.items[0];
    const last = relics.items[5];
    relics.clearRetainingCapacity();
    try relics.appendSlice(&.{ last, first });
    session.inventory.deinit(test_allocator); // Simulate loading the changed config before querying its new worn view.
    try query(&session, 334);
    try query(&session, 534);
    try AvatarManager.syncAvatarData(&session, test_allocator);
    try Sync.syncItems(&session, test_allocator, true);
    const bytes = try queued(&kcp, first_segment);
    defer test_allocator.free(bytes);
    try checkStream(inventory, bytes, &.{ .avatar, .bag, .avatar_sync, .items_equipped });
}

test "ConfiguredEquipment rejects invalid and duplicate slots and keeps CUSTOM table types" {
    try std.testing.expectError(error.InvalidConfiguredAvatarId, Uid.configuredEquipmentUid(0));
    try std.testing.expectError(error.InvalidConfiguredAvatarId, Uid.configuredEquipmentUid(std.math.maxInt(u32)));
    try std.testing.expectError(error.InvalidConfiguredRelicType, Uid.configuredRelicType(61010));
    inline for (.{ .{ 55001, 3 }, .{ 55002, 4 }, .{ 55003, 3 }, .{ 55004, 3 }, .{ 55005, 4 }, .{ 55006, 3 } }) |row|
        try std.testing.expectEqual(@as(u32, row[1]), try Uid.configuredRelicType(row[0]));
    const fixture = try Fixture.init();
    defer fixture.deinit();
    var duplicate = C.global_game_config_cache.game_config.avatar_config.items[0];
    duplicate.relics = std.ArrayList(C.GameConfig.Relic).init(test_allocator);
    defer duplicate.relics.deinit();
    const relic = C.global_game_config_cache.game_config.avatar_config.items[0].relics.items[0];
    try duplicate.relics.appendSlice(&.{ relic, relic });
    try std.testing.expectError(error.DuplicateConfiguredRelicType, AvatarManager.createAvatarPathData(test_allocator, duplicate));
}

const avatar = @import("services/avatar.zig");
const AvatarSkinWire = protocol.client.avatar_skin;

// Google protobuf fixtures from the formal raw field graph, not Zig encoders.
const dress_request: []const u8 = &.{ 0x18, 0xbd, 0xfe, 0x44, 0x58, 0x97, 0x0a };
const take_off_request: []const u8 = &.{ 0x08, 0x97, 0x0a };
const dress_notify: []const u8 = &.{ 0x5a, 0x1e, 0x22, 0x11, 0x10, 0x97, 0x0a, 0x20, 0x50, 0x62, 0x05, 0x01, 0x02, 0x03, 0x04, 0x05, 0x68, 0x06, 0x78, 0x97, 0x0a, 0x32, 0x09, 0x18, 0x97, 0x0a, 0x50, 0x06, 0x70, 0xbd, 0xfe, 0x44 };
const take_off_notify: []const u8 = &.{ 0x5a, 0x1a, 0x22, 0x11, 0x10, 0x97, 0x0a, 0x20, 0x50, 0x62, 0x05, 0x01, 0x02, 0x03, 0x04, 0x05, 0x68, 0x06, 0x78, 0x97, 0x0a, 0x32, 0x05, 0x18, 0x97, 0x0a, 0x50, 0x06 };
const dress_nonzero_response: []const u8 = &.{ 0x70, 0x07 };
const take_off_nonzero_response: []const u8 = &.{ 0x68, 0x07 };

fn configureAvatarFixture() !void {
    Data.AllAvatars = &.{1303};
    var profile = try @import("AvatarProfile.zig").init(test_allocator, .{ .enhanced = &.{1001} });
    errdefer profile.deinit();
    try profile.setSkin(1303, 0);
    C.global_game_config_cache.game_config = .{
        .avatar_profile = profile,
        .avatar_config = std.ArrayList(C.GameConfig.Avatar).init(test_allocator),
        .battle_config = .{ .battle_id = 0, .stage_id = 0, .cycle_count = 0, .monster_level = 0, .monster_wave = std.ArrayList(std.ArrayList(u32)).init(test_allocator), .blessings = std.ArrayList(u32).init(test_allocator) },
    };
    C.global_game_config_cache.avatar_skill_config.avatar_skill_tree_config = std.ArrayList(C.AvatarConfig.AvatarSkillTree).init(test_allocator);
}
fn expectMessages(kcp: *Kcp, reply_wire: u16, notify_bytes: []const u8, skin: u32) !void {
    try std.testing.expectEqual(@as(usize, 2), kcp.snd_queue.items.len);
    for (kcp.snd_queue.items, [_]u16{ 634, reply_wire }, [_][]const u8{ notify_bytes, &.{} }) |segment, wire, body| {
        var parsed = (try Packet.parse(segment.data, test_allocator)).?;
        defer parsed.packet.deinit();
        try std.testing.expectEqual(wire, parsed.packet.cmd_id);
        try std.testing.expectEqualSlices(u8, body, parsed.packet.body);
        if (wire == 634) {
            var sync = try protocol.client.PlayerSyncScNotify.decode(parsed.packet.body, test_allocator);
            defer sync.deinit();
            const paths = sync.avatar_sync.?.avatar_path_data_info_list.items;
            try std.testing.expectEqual(@as(usize, 1), paths.len);
            try std.testing.expectEqual(@as(u32, 1303), paths[0].avatar_id);
            try std.testing.expectEqual(skin, paths[0].dressed_skin_id);
        }
    }
}
test "ExistingBusinessAvatarSkin dress and take-off dispatch retain state and sync before reply" {
    const old_avatars = Data.AllAvatars;
    const old_uid = Uid.getCurrentUid();
    defer {
        Data.AllAvatars = old_avatars;
        Uid.setCurrentUid(old_uid);
        C.global_game_config_cache = undefined;
    }
    try configureAvatarFixture();
    defer C.global_game_config_cache.game_config.deinit();
    defer C.global_game_config_cache.avatar_skill_config.deinit();
    const other_skin = C.global_game_config_cache.game_config.avatarProfile().skinFor(1001);
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    try tmp.dir.writeFile(.{ .sub_path = "config.json", .data = "{\"marker\":7}" });
    const profile_path = try tmp.dir.realpathAlloc(test_allocator, "config.json");
    defer test_allocator.free(profile_path);
    var ctx: u8 = 0;
    const Sample = struct { wire: u16, reply: u16, body: []const u8, notify: []const u8, skin: u32 };
    const samples = [_]Sample{
        .{ .wire = 378, .reply = 304, .body = dress_request, .notify = dress_notify, .skin = 1130301 },
        .{ .wire = 319, .reply = 385, .body = take_off_request, .notify = take_off_notify, .skin = 0 },
    };
    for (samples) |sample| {
        var kcp = try Kcp.init(test_allocator, 1, 2, &ctx, output);
        defer kcp.deinit();
        var session = sessionFor(&kcp);
        defer session.deinit();
        session.player_config_path = profile_path;
        const frame = try Packet.encode(sample.wire, &.{}, @constCast(sample.body), test_allocator);
        defer test_allocator.free(frame);
        try session.onMessage(frame);
        try std.testing.expectEqual(sample.skin, C.global_game_config_cache.game_config.avatarProfile().skinFor(1303));
        try std.testing.expectEqual(other_skin, C.global_game_config_cache.game_config.avatarProfile().skinFor(1001));
        try expectMessages(&kcp, sample.reply, sample.notify, sample.skin);
    }
    // Drop the cached selection, then restore the saved take-off in a new connection.
    C.global_game_config_cache.game_config.avatar_profile.?.deinit();
    C.global_game_config_cache.game_config.avatar_profile = null;
    var restored_kcp = try Kcp.init(test_allocator, 3, 4, &ctx, output);
    defer restored_kcp.deinit();
    var restored = sessionFor(&restored_kcp);
    defer restored.deinit();
    try restored.restorePlayerConfig(profile_path);
    try std.testing.expectEqual(@as(u32, 0), C.global_game_config_cache.game_config.avatarProfile().skinFor(1303));
    const path_body = try (protocol.client.SetAvatarPathCsReq{ .avatar_id = @enumFromInt(8008) }).encode(test_allocator);
    defer test_allocator.free(path_body);
    const path_frame = try Packet.encode(396, &.{}, path_body, test_allocator);
    defer test_allocator.free(path_frame);
    try restored.onMessage(path_frame);
    try std.testing.expectEqual(@as(u32, 8008), @import("manager/lineup_mgr.zig").resolveAvatarId(8010));
    const saved_bytes = try tmp.dir.readFileAlloc(test_allocator, "config.json", 100000);
    defer test_allocator.free(saved_bytes);
    const saved = try std.json.parseFromSlice(std.json.Value, test_allocator, saved_bytes, .{});
    defer saved.deinit();
    try std.testing.expectEqual(@as(i64, 7), saved.value.object.get("marker").?.integer);
    try std.testing.expectEqual(@as(i64, 8008), saved.value.object.get("avatar_profile").?.object.get("main_character").?.integer);
    const dr = try (AvatarSkinWire.DressAvatarSkinScRsp{ .retcode = 7 }).encode(test_allocator);
    defer test_allocator.free(dr);
    try std.testing.expectEqualSlices(u8, dress_nonzero_response, dr);
    const tr = try (AvatarSkinWire.TakeOffAvatarSkinScRsp{ .retcode = 7 }).encode(test_allocator);
    defer test_allocator.free(tr);
    try std.testing.expectEqualSlices(u8, take_off_nonzero_response, tr);
}

const avatarEnhancedQ = protocol.client.avatar_enhanced;

// Independent Google protobuf fixtures from the formal raw field graph.
const enable_request: []const u8 = &.{ 0x28, 0x97, 0x0a, 0x68, 0x01 };
const nonzero_request: []const u8 = &.{ 0x28, 0x97, 0x0a, 0x68, 0x07 };
const disable_request: []const u8 = &.{ 0x28, 0x97, 0x0a };
const enabled_notify: []const u8 = &.{ 0x5a, 0x1c, 0x22, 0x11, 0x10, 0x97, 0x0a, 0x20, 0x50, 0x62, 0x05, 0x01, 0x02, 0x03, 0x04, 0x05, 0x68, 0x06, 0x78, 0x97, 0x0a, 0x32, 0x07, 0x08, 0x01, 0x18, 0x97, 0x0a, 0x50, 0x06 };
const disabled_notify: []const u8 = &.{ 0x5a, 0x1a, 0x22, 0x11, 0x10, 0x97, 0x0a, 0x20, 0x50, 0x62, 0x05, 0x01, 0x02, 0x03, 0x04, 0x05, 0x68, 0x06, 0x78, 0x97, 0x0a, 0x32, 0x05, 0x18, 0x97, 0x0a, 0x50, 0x06 };
const nonzero_response: []const u8 = &.{ 0x58, 0x07 };

test "ExistingBusinessAvatarEnhanced dispatch enables once, disables, and syncs before reply" {
    const old_avatars = Data.AllAvatars;
    const old_uid = Uid.getCurrentUid();
    defer {
        Data.AllAvatars = old_avatars;
        Uid.setCurrentUid(old_uid);
        C.global_game_config_cache = undefined;
    }
    try configureAvatarFixture();
    defer C.global_game_config_cache.game_config.deinit();
    defer C.global_game_config_cache.avatar_skill_config.deinit();
    const Sample = struct { body: []const u8, notify: []const u8, enhanced: u32 };
    const samples = [_]Sample{
        .{ .body = enable_request, .notify = enabled_notify, .enhanced = 1 },
        .{ .body = nonzero_request, .notify = enabled_notify, .enhanced = 1 },
        .{ .body = disable_request, .notify = disabled_notify, .enhanced = 0 },
    };
    var ctx: u8 = 0;
    for (samples) |sample| {
        var kcp = try Kcp.init(test_allocator, 1, 2, &ctx, output);
        defer kcp.deinit();
        var session = sessionFor(&kcp);
        defer session.deinit();
        const frame = try Packet.encode(384, &.{}, @constCast(sample.body), test_allocator);
        defer test_allocator.free(frame);
        try session.onMessage(frame);
        try std.testing.expectEqual(@as(u32, 1001), C.global_game_config_cache.game_config.avatarProfile().enhanced[0]);
        var matches: usize = 0;
        for (C.global_game_config_cache.game_config.avatarProfile().enhanced) |id| {
            if (id == 1303) matches += 1;
        }
        try std.testing.expectEqual(@as(usize, sample.enhanced), matches);
        try std.testing.expectEqual(@as(usize, 2), kcp.snd_queue.items.len);
        for (kcp.snd_queue.items, [_]u16{ 634, 340 }, [_][]const u8{ sample.notify, &.{} }) |segment, wire, body| {
            var parsed = (try Packet.parse(segment.data, test_allocator)).?;
            defer parsed.packet.deinit();
            try std.testing.expectEqual(wire, parsed.packet.cmd_id);
            try std.testing.expectEqualSlices(u8, body, parsed.packet.body);
            if (wire == 634) {
                var sync = try protocol.client.PlayerSyncScNotify.decode(parsed.packet.body, test_allocator);
                defer sync.deinit();
                const paths = sync.avatar_sync.?.avatar_path_data_info_list.items;
                try std.testing.expectEqual(@as(usize, 1), paths.len);
                try std.testing.expectEqual(@as(u32, 1303), paths[0].avatar_id);
                try std.testing.expectEqual(sample.enhanced, paths[0].unk_enhanced_id);
            }
        }
    }
    const encoded = try (avatarEnhancedQ.SetAvatarEnhancedIdScRsp{ .retcode = 7 }).encode(test_allocator);
    defer test_allocator.free(encoded);
    try std.testing.expectEqualSlices(u8, nonzero_response, encoded);
}

test "PlayerInventory ordinary equipment dispatch persists stable instances and unequipped gear" {
    const a = test_allocator;
    const fixture = try Fixture.init();
    defer fixture.deinit();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    const source = try std.fs.cwd().readFileAlloc(a, "../config.json", std.math.maxInt(usize));
    defer a.free(source);
    try tmp.dir.writeFile(.{ .sub_path = "config.json", .data = source });
    const dir = try tmp.dir.realpathAlloc(a, ".");
    defer a.free(dir);
    const path = try std.fs.path.join(a, &.{ dir, "config.json" });
    defer a.free(path);
    var ctx: u8 = 0;
    var kcp = try Kcp.init(a, 9, 4, &ctx, output);
    defer kcp.deinit();
    var session = sessionFor(&kcp);
    defer session.deinit();
    try session.restorePlayerConfig(path);
    const cfg = &C.global_game_config_cache.game_config;
    const owner_a = cfg.avatar_config.items[0].id;
    const owner_b = cfg.avatar_config.items[1].id;
    const uid_a = try Uid.configuredEquipmentUid(owner_a);
    const uid_b = try Uid.configuredEquipmentUid(owner_b);
    const relic_data = cfg.avatar_config.items[0].relics.items[0];
    const relic_uid = try Uid.configuredRelicUid(owner_a, relic_data.id);
    const relic_type = try Uid.configuredRelicType(relic_data.id);
    const cone_count = session.inventory.equipment.items.len;
    const relic_count = session.inventory.relics.items.len;
    const E = TestWire.avatar_equipment;
    const Send = struct {
        fn action(comptime R: type, s: *Session, k: *Kcp, id: u16, body: []const u8, response_id: u16) !R {
            const start = k.snd_queue.items.len;
            const frame = try Packet.encode(id, &.{}, @constCast(body), test_allocator);
            defer test_allocator.free(frame);
            try s.onMessage(frame);
            const stream = try queued(k, start);
            defer test_allocator.free(stream);
            var rest = stream;
            while (rest.len != 0) {
                var parsed = (try Packet.parse(rest, test_allocator)).?;
                defer parsed.packet.deinit();
                if (parsed.packet.cmd_id == response_id) return parsed.packet.getProto(R, test_allocator);
                try std.testing.expectEqual(@as(u16, 634), parsed.packet.cmd_id);
                rest = rest[parsed.consumed..];
            }
            return error.MissingEquipmentReply;
        }
    };
    // Independent raw native tags: avatar2, equipment UID4.
    var raw = std.ArrayList(u8).init(a);
    defer raw.deinit();
    try raw.append(0x10);
    try std.leb.writeUleb128(raw.writer(), owner_b);
    try raw.append(0x20);
    try std.leb.writeUleb128(raw.writer(), uid_a);
    var cone_reply = try Send.action(E.EquipLightconeScRsp, &session, &kcp, 383, raw.items, 315);
    defer cone_reply.deinit();
    try std.testing.expectEqual(@as(u32, 0), cone_reply.retcode);
    for (session.inventory.equipment.items) |item| {
        if (item.uid == uid_a) try std.testing.expectEqual(owner_b, item.owner);
        if (item.uid == uid_b) try std.testing.expectEqual(@as(u32, 0), item.owner);
    }
    var relic_request = E.EquipRelicsCsReq.init(a);
    defer relic_request.deinit();
    relic_request.avatar_id = owner_b;
    try relic_request.relics.append(.{ .unique_id = relic_uid, .type = relic_type });
    const relic_body = try relic_request.encode(a);
    defer a.free(relic_body);
    var relic_reply = try Send.action(E.EquipRelicsScRsp, &session, &kcp, 364, relic_body, 321);
    defer relic_reply.deinit();
    try std.testing.expectEqual(@as(u32, 0), relic_reply.retcode);
    try std.testing.expectEqual(owner_b, relic_reply.avatar_id);
    const current_cfg_b = for (cfg.avatar_config.items) |value| {
        if (value.id == owner_b) break value;
    } else return error.MissingAvatar;
    const path_data = try AvatarManager.createAvatarPathData(a, current_cfg_b);
    var dressed = path_data;
    defer dressed.deinit();
    try session.inventory.applyPath(a, owner_b, &dressed);
    try std.testing.expectEqual(uid_a, dressed.path_equipment_id);
    const moved = for (dressed.equip_relic_list.items) |item| {
        if (item.type == relic_type) break item.relic_unique_id;
    } else return error.MissingRelic;
    try std.testing.expectEqual(relic_uid, moved);

    const off_cone_body = try (E.TakeOffLightconeCsReq{ .avatar_id = owner_b }).encode(a);
    defer a.free(off_cone_body);
    var off_cone = try Send.action(E.TakeOffLightconeScRsp, &session, &kcp, 342, off_cone_body, 339);
    defer off_cone.deinit();
    var off_req = E.TakeOffRelicsCsReq.init(a);
    defer off_req.deinit();
    off_req.avatar_id = owner_b;
    try off_req.types.append(relic_type);
    const off_body = try off_req.encode(a);
    defer a.free(off_body);
    var off_relic = try Send.action(E.TakeOffRelicsScRsp, &session, &kcp, 312, off_body, 311);
    defer off_relic.deinit();
    try std.testing.expectEqual(@as(u32, 0), off_cone.retcode);
    try std.testing.expectEqual(@as(u32, 0), off_relic.retcode);
    // An owned base avatar can select and equip a path with no configured loadout.
    Data.AllAvatars = &.{8001};
    var selected = @import("LineupState.zig").Entry{
        .key = @import("LineupState.zig").regularKey(0),
        .plane_id = 0,
        .leader_slot = 0,
        .NJIFBBAINEG = false,
        .GNBDLCDAMMB = false,
        .has_assist = false,
    };
    selected.slots[0] = .{ .id = 8006, .slot = 0, .avatar_type = @enumFromInt(3) };
    selected.count = 1;
    try session.lineup_state.prepare(a);
    session.lineup_state.store(selected, true);
    const transport = @import("SessionTestSupport.zig");
    const path_start = transport.messageCount(&kcp);
    const choose_path = try (protocol.client.SetAvatarPathCsReq{ .avatar_id = @enumFromInt(8004) }).encode(a);
    defer a.free(choose_path);
    try transport.request(&session, 396, choose_path);
    const path_sync = try transport.response(protocol.client.PlayerSyncScNotify, &kcp, path_start + 1, 634, a);
    defer path_sync.deinit();
    for (path_sync.avatar_sync.?.avatar_path_data_info_list.items) |avatar_path| {
        if (avatar_path.avatar_id == 8004) break;
    } else return error.MissingSelectedPath;
    const party_sync = try transport.response(protocol.client.SyncLineupNotify, &kcp, path_start + 2, try command_ids.toWire(.CmdSyncLineupNotify), a);
    defer party_sync.deinit();
    try std.testing.expectEqual(@as(u32, 8004), party_sync.lineup.?.avatar_list.items[0].id);

    raw.clearRetainingCapacity();
    try raw.append(0x10);
    try std.leb.writeUleb128(raw.writer(), @as(u32, 8004));
    try raw.append(0x20);
    try std.leb.writeUleb128(raw.writer(), uid_a);
    const path_cone = try Send.action(E.EquipLightconeScRsp, &session, &kcp, 383, raw.items, 315);
    defer path_cone.deinit();
    try std.testing.expectEqual(@as(u32, 0), path_cone.retcode);
    relic_request.avatar_id = 8004;
    const path_relic_body = try relic_request.encode(a);
    defer a.free(path_relic_body);
    const path_relic = try Send.action(E.EquipRelicsScRsp, &session, &kcp, 364, path_relic_body, 321);
    defer path_relic.deinit();
    try std.testing.expectEqual(@as(u32, 0), path_relic.retcode);
    var second = sessionFor(&kcp);
    defer second.deinit();
    try second.restorePlayerConfig(path);
    for (second.inventory.equipment.items) |item| if (item.uid == uid_a) try std.testing.expectEqual(@as(u32, 8004), item.owner);
    for (second.inventory.relics.items) |item| if (item.uid == relic_uid) try std.testing.expectEqual(@as(u32, 8004), item.owner);
    const path_off_body = try (E.TakeOffLightconeCsReq{ .avatar_id = 8004 }).encode(a);
    defer a.free(path_off_body);
    const path_off = try Send.action(E.TakeOffLightconeScRsp, &second, &kcp, 342, path_off_body, 339);
    defer path_off.deinit();
    off_req.avatar_id = 8004;
    const path_off_relic_body = try off_req.encode(a);
    defer a.free(path_off_relic_body);
    const path_off_relic = try Send.action(E.TakeOffRelicsScRsp, &second, &kcp, 312, path_off_relic_body, 311);
    defer path_off_relic.deinit();
    try std.testing.expectEqual(cone_count, second.inventory.equipment.items.len);
    try std.testing.expectEqual(relic_count, second.inventory.relics.items.len);
    for (second.inventory.equipment.items) |item| if (item.uid == uid_a) try std.testing.expectEqual(@as(u32, 0), item.owner);
    for (second.inventory.relics.items) |item| if (item.uid == relic_uid) try std.testing.expectEqual(@as(u32, 0), item.owner);
    const saved = try tmp.dir.readFileAlloc(a, "config.json", std.math.maxInt(usize));
    defer a.free(saved);
    const doc = try std.json.parseFromSlice(std.json.Value, a, saved, .{});
    defer doc.deinit();
    try std.testing.expect(doc.value.object.contains("scene_spawn"));
    try std.testing.expect(doc.value.object.contains("battle_config"));
    try std.testing.expect(doc.value.object.contains("inventory"));
}
