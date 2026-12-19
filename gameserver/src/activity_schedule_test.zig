const std = @import("std");
const protocol = @import("protocol");
const Session = @import("Session.zig");
const Packet = @import("Packet.zig");
const Kcp = @import("Kcp.zig");
const C = @import("manager/config_mgr.zig");
const login_init = @import("services/login_init.zig");
const guard = @import("RequestGuard.zig");
const ActivityScheduleWire = protocol.client.activity_schedule;
const test_allocator = std.testing.allocator;

fn output(_: *anyopaque, _: []const u8) void {}
fn emptyConfig(allocator: std.mem.Allocator) C.GameConfigCache {
    // Only the schedule switch and Activity config are accessed by these fixtures.
    var cfg: C.GameConfigCache = undefined;
    cfg.game_config.activity_schedule_enabled = true;
    cfg.game_config.activity_schedule_id_range = null;
    cfg.game_config.activity_schedules = null;
    cfg.activity_config = .{ .activity_config = std.ArrayList(C.MiscConfig.Activity).init(allocator) };
    return cfg;
}
fn appendActivity(cfg: *C.GameConfigCache, allocator: std.mem.Allocator, activity: u32, panel: ?u32, modules: []const u32) !void {
    var list = std.ArrayList(u32).init(allocator);
    errdefer list.deinit();
    try list.appendSlice(modules);
    try cfg.activity_config.activity_config.append(.{ .activity_id = activity, .panel_id = panel, .activity_module_list = list, .resident_module_list = std.ArrayList(u32).init(allocator) });
}
fn dispatch(session: *Session, wire: u16, body: []const u8) !void {
    const frame = try Packet.encode(wire, &.{}, @constCast(body), test_allocator);
    defer test_allocator.free(frame);
    try session.onMessage(frame);
}
fn queued(kcp: *Kcp, index: usize, wire: u16) !Packet {
    var parsed = (try Packet.parse(kcp.snd_queue.items[index].data, test_allocator)).?;
    errdefer parsed.packet.deinit();
    try std.testing.expectEqual(wire, parsed.packet.cmd_id);
    return parsed.packet;
}
test "ExistingBusinessActivity real dispatch preserves configured IDs filters and heartbeat" {
    var cfg = emptyConfig(test_allocator);
    defer cfg.activity_config.deinit();
    try appendActivity(&cfg, test_allocator, 10012, 0, &.{1001201});
    try appendActivity(&cfg, test_allocator, 99999, 30002, &.{9999901});
    try appendActivity(&cfg, test_allocator, 10015, 10015, &.{});
    var context: u8 = 0;
    var kcp = try Kcp.init(test_allocator, 1, 2, &context, output);
    defer kcp.deinit();
    var session = Session.init(std.net.Address.initIp4(.{ 127, 0, 0, 1 }, 0), &kcp, test_allocator, test_allocator, &cfg);
    defer session.deinit();
    try std.testing.expectEqual(protocol.CmdID.CmdGetActivityScheduleConfigCsReq, try guard.resolve(2660));
    try std.testing.expectError(error.UnadaptedRequest, guard.resolve(2616));
    try std.testing.expect(!try login_init.handle(&session, .CmdGetActivityScheduleConfigCsReq));
    try dispatch(&session, 2660, &.{});
    var first = try queued(&kcp, 0, 2616);
    defer first.deinit();
    try std.testing.expectEqualSlices(u8, &.{ 0x62, 0x13, 0x08, 0x9c, 0x4e, 0x10, 0xff, 0xff, 0xff, 0xff, 0x0f, 0x18, 0xc0, 0xac, 0xcd, 0x99, 0x06, 0x58, 0xf1, 0x8d, 0x3d }, first.body);
    try appendActivity(&cfg, test_allocator, 10014, null, &.{ 1001402, 1001401 });
    try dispatch(&session, 2660, &.{});
    var later = try queued(&kcp, 1, 2616);
    defer later.deinit();
    const rsp = try ActivityScheduleWire.GetActivityScheduleConfigScRsp.decode(later.body, test_allocator);
    defer rsp.deinit();
    try std.testing.expectEqual(@as(usize, 3), rsp.schedule_data.items.len);
    const modules = [_]u32{ 1001201, 1001402, 1001401 };
    const activities = [_]u32{ 10012, 10014, 10014 };
    for (rsp.schedule_data.items, modules, activities) |row, module, activity| {
        try std.testing.expectEqual(module, row.module_id);
        try std.testing.expectEqual(activity, row.activity_id);
        try std.testing.expectEqual(@as(i64, 1664308800), row.begin_time);
        try std.testing.expectEqual(@as(i64, 4294967295), row.end_time);
    }
    try dispatch(&session, 44, &.{ 0x40, 0x7b });
    var heartbeat = try queued(&kcp, 2, 62);
    defer heartbeat.deinit();
    const hb = try protocol.client.PlayerHeartBeatScRsp.decode(heartbeat.body, test_allocator);
    defer hb.deinit();
    try std.testing.expectEqual(@as(u64, 123), hb.client_time_ms);
    try std.testing.expectEqual(@as(usize, 3), kcp.snd_queue.items.len);
    var empty = emptyConfig(test_allocator);
    defer empty.activity_config.deinit();
    session.game_config_cache = &empty;
    try dispatch(&session, 2660, &.{});
    var cleared = try queued(&kcp, 3, 2616);
    defer cleared.deinit();
    try std.testing.expectEqual(@as(usize, 0), cleared.body.len);
}

test "ExistingBusinessActivity signed wide fields and failed sends preserve the contract" {
    const Fixture = struct { begin: i64, end: i64, body: []const u8 };
    const fixtures = [_]Fixture{
        .{ .begin = 1664308800, .end = 4294967295, .body = &.{ 0x62, 0x13, 0x08, 0x9c, 0x4e, 0x10, 0xff, 0xff, 0xff, 0xff, 0x0f, 0x18, 0xc0, 0xac, 0xcd, 0x99, 0x06, 0x58, 0xf1, 0x8d, 0x3d } },
        .{ .begin = 0, .end = 0, .body = &.{ 0x62, 0x07, 0x08, 0x9c, 0x4e, 0x58, 0xf1, 0x8d, 0x3d } },
        .{ .begin = -1, .end = -1, .body = &.{ 0x62, 0x1d, 0x08, 0x9c, 0x4e, 0x10, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0x01, 0x18, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0x01, 0x58, 0xf1, 0x8d, 0x3d } },
        .{ .begin = 4294967297, .end = 4294967298, .body = &.{ 0x62, 0x13, 0x08, 0x9c, 0x4e, 0x10, 0x82, 0x80, 0x80, 0x80, 0x10, 0x18, 0x81, 0x80, 0x80, 0x80, 0x10, 0x58, 0xf1, 0x8d, 0x3d } },
    };
    for (fixtures) |fixture| {
        const rsp = try ActivityScheduleWire.GetActivityScheduleConfigScRsp.decode(fixture.body, test_allocator);
        defer rsp.deinit();
        try std.testing.expectEqual(@as(usize, 1), rsp.schedule_data.items.len);
        const row = rsp.schedule_data.items[0];
        try std.testing.expectEqual(@as(u32, 10012), row.activity_id);
        try std.testing.expectEqual(@as(u32, 1001201), row.module_id);
        try std.testing.expectEqual(fixture.begin, row.begin_time);
        try std.testing.expectEqual(fixture.end, row.end_time);
        const wire = try rsp.encode(test_allocator);
        defer test_allocator.free(wire);
        try std.testing.expectEqualSlices(u8, fixture.body, wire);
    }
}

test "ExistingBusinessActivity configured suppression acknowledges and can restore schedules" {
    var parsed = try std.json.parseFromSlice(std.json.Value, test_allocator,
        \\{"scene_spawn":{"plane_id":20211,"floor_id":20211001,"entry_id":2021101,"teleport_id":2021101,"pos":{"x":0,"y":0,"z":0},"rot":{"x":0,"y":0,"z":0}},"activity_schedule_enabled":false,"battle_config":{"battle_id":1,"stage_id":1,"cycle_count":1,"monster_wave":[],"monster_level":1,"blessings":[]},"avatar_config":[]}
    , .{});
    defer parsed.deinit();
    var cfg = emptyConfig(test_allocator);
    defer cfg.activity_config.deinit();
    cfg.game_config = try C.GameConfig.parseConfig(parsed.value, test_allocator);
    defer cfg.game_config.deinit();
    try appendActivity(&cfg, test_allocator, 10012, 0, &.{1001201});
    var context: u8 = 0;
    var kcp = try Kcp.init(test_allocator, 1, 2, &context, output);
    defer kcp.deinit();
    var session = Session.init(std.net.Address.initIp4(.{ 127, 0, 0, 1 }, 0), &kcp, test_allocator, test_allocator, &cfg);
    defer session.deinit();
    try dispatch(&session, 2660, &.{});
    var disabled = try queued(&kcp, 0, 2616);
    defer disabled.deinit();
    try std.testing.expectEqual(@as(usize, 0), disabled.body.len);
    cfg.game_config.activity_schedule_enabled = true;
    try dispatch(&session, 2660, &.{});
    var enabled = try queued(&kcp, 1, 2616);
    defer enabled.deinit();
    const reply = try ActivityScheduleWire.GetActivityScheduleConfigScRsp.decode(enabled.body, test_allocator);
    defer reply.deinit();
    try std.testing.expectEqual(@as(usize, 1), reply.schedule_data.items.len);
    try std.testing.expectEqual(@as(u32, 1001201), reply.schedule_data.items[0].module_id);
    try parsed.value.object.put("activity_schedule_enabled", .{ .string = "false" });
    try std.testing.expectError(error.InvalidActivityScheduleEnabled, C.GameConfig.parseConfig(parsed.value, test_allocator));
}

test "ActivityScheduleRange real dispatch keeps complete activities and validates selection" {
    var parsed = try std.json.parseFromSlice(std.json.Value, test_allocator,
        \\{"scene_spawn":{"plane_id":20211,"floor_id":20211001,"entry_id":2021101,"teleport_id":2021101,"pos":{"x":0,"y":0,"z":0},"rot":{"x":0,"y":0,"z":0}},"activity_schedule_id_range":{"min":20,"max":20},"battle_config":{"battle_id":1,"stage_id":1,"cycle_count":1,"monster_wave":[],"monster_level":1,"blessings":[]},"avatar_config":[]}
    , .{});
    defer parsed.deinit();
    var cfg = emptyConfig(test_allocator);
    defer cfg.activity_config.deinit();
    cfg.game_config = try C.GameConfig.parseConfig(parsed.value, test_allocator);
    defer cfg.game_config.deinit();
    try appendActivity(&cfg, test_allocator, 10, null, &.{1001});
    try appendActivity(&cfg, test_allocator, 20, null, &.{ 2001, 2002 });
    try appendActivity(&cfg, test_allocator, 30, null, &.{3001});
    try appendActivity(&cfg, test_allocator, 20, 30002, &.{9999});
    var context: u8 = 0;
    var kcp = try Kcp.init(test_allocator, 1, 2, &context, output);
    defer kcp.deinit();
    var session = Session.init(std.net.Address.initIp4(.{ 127, 0, 0, 1 }, 0), &kcp, test_allocator, test_allocator, &cfg);
    defer session.deinit();
    try dispatch(&session, 2660, &.{});
    var selected = try queued(&kcp, 0, 2616);
    defer selected.deinit();
    const rsp = try ActivityScheduleWire.GetActivityScheduleConfigScRsp.decode(selected.body, test_allocator);
    defer rsp.deinit();
    try std.testing.expectEqual(@as(usize, 2), rsp.schedule_data.items.len);
    try std.testing.expectEqual(@as(u32, 2001), rsp.schedule_data.items[0].module_id);
    try std.testing.expectEqual(@as(u32, 2002), rsp.schedule_data.items[1].module_id);
    cfg.game_config.activity_schedule_enabled = false;
    try dispatch(&session, 2660, &.{});
    var suppressed = try queued(&kcp, 1, 2616);
    defer suppressed.deinit();
    try std.testing.expectEqual(@as(usize, 0), suppressed.body.len);
    cfg.game_config.activity_schedule_enabled = true;
    cfg.game_config.activity_schedule_id_range = null;
    try dispatch(&session, 2660, &.{});
    var restored = try queued(&kcp, 2, 2616);
    defer restored.deinit();
    const full = try ActivityScheduleWire.GetActivityScheduleConfigScRsp.decode(restored.body, test_allocator);
    defer full.deinit();
    try std.testing.expectEqual(@as(usize, 4), full.schedule_data.items.len);

    // Reject malformed selectors before any owned config allocations.
    for ([_][]const u8{ "true", "[]", "{}", "{\"min\":1}", "{\"min\":-1,\"max\":20}", "{\"min\":30,\"max\":20}", "{\"min\":1,\"max\":4294967296}", "{\"min\":1.5,\"max\":20}" }) |sample| {
        var selector = try std.json.parseFromSlice(std.json.Value, test_allocator, sample, .{});
        defer selector.deinit();
        try parsed.value.object.put("activity_schedule_id_range", selector.value);
        try std.testing.expectError(error.InvalidActivityScheduleIdRange, C.GameConfig.parseConfig(parsed.value, test_allocator));
    }
    try parsed.value.object.put("activity_schedule_id_range", .null);
    var unfiltered = try C.GameConfig.parseConfig(parsed.value, test_allocator);
    defer unfiltered.deinit();
    try std.testing.expect(unfiltered.activity_schedule_id_range == null);
    _ = parsed.value.object.swapRemove("activity_schedule_id_range");
    var omitted = try C.GameConfig.parseConfig(parsed.value, test_allocator);
    defer omitted.deinit();
    try std.testing.expect(omitted.activity_schedule_id_range == null);
}

test "ActivityScheduleSelection dispatch supports resident modules alias panels explicit phases and dates" {
    const schedules = @import("ActivitySchedule.zig");
    var resource = try std.json.parseFromSlice(std.json.Value, test_allocator,
        \\{"activity_config":[{"ActivityID":10015,"ActivityPanelID":10015,"ActivityModuleIDList":[],"ResidentModuleList":[1001501]},{"ActivityID":10066,"ActivityPanelID":10062,"ActivityModuleIDList":[],"ResidentModuleList":[1006201]},{"ActivityID":30002,"ActivityPanelID":30002,"ActivityModuleIDList":[3000201],"ResidentModuleList":[]},{"ActivityID":40000,"ActivityPanelID":40000,"ActivityModuleIDList":[900001],"ResidentModuleList":[900002]}]}
    , .{});
    defer resource.deinit();
    var cfg = emptyConfig(test_allocator);
    cfg.activity_config = try C.MiscConfig.parseActivityConfig(resource.value, test_allocator);
    defer cfg.activity_config.deinit();
    cfg.game_config.activity_schedule_id_range = .{ .min = 10015, .max = 10066 };
    var context: u8 = 0;
    var kcp = try Kcp.init(test_allocator, 1, 2, &context, output);
    defer kcp.deinit();
    var session = Session.init(std.net.Address.initIp4(.{ 127, 0, 0, 1 }, 0), &kcp, test_allocator, test_allocator, &cfg);
    defer session.deinit();
    try dispatch(&session, 2660, &.{});
    var automatic = try queued(&kcp, 0, 2616);
    defer automatic.deinit();
    var resident_reply = try ActivityScheduleWire.GetActivityScheduleConfigScRsp.decode(automatic.body, test_allocator);
    defer resident_reply.deinit();
    try std.testing.expectEqual(@as(usize, 2), resident_reply.schedule_data.items.len);
    try std.testing.expectEqual(@as(u32, 1001501), resident_reply.schedule_data.items[0].module_id);
    try std.testing.expectEqual(@as(u32, 10066), resident_reply.schedule_data.items[1].activity_id);
    try std.testing.expectEqual(@as(u32, 1006201), resident_reply.schedule_data.items[1].module_id);

    var config = try std.json.parseFromSlice(std.json.Value, test_allocator,
        \\{"scene_spawn":{"plane_id":20503,"floor_id":20503001,"entry_id":2050301,"teleport_id":1029},"battle_config":{"battle_id":1,"stage_id":1,"cycle_count":1,"monster_wave":[],"monster_level":1,"blessings":[]},"avatar_config":[],"activity_schedules":[{"activity_id":10066,"phase":"resident","begin_time":10,"end_time":20},{"activity_id":30002,"phase":"time_limit","begin_time":30,"end_time":40},{"activity_id":40000,"phase":"resident","begin_time":50,"end_time":60}]}
    , .{});
    defer config.deinit();
    cfg.game_config = try C.GameConfig.parseConfig(config.value, test_allocator);
    defer cfg.game_config.deinit();
    try schedules.validate(&cfg.activity_config, cfg.game_config.activity_schedules);
    try dispatch(&session, 2660, &.{});
    var selected = try queued(&kcp, 1, 2616);
    defer selected.deinit();
    var reply = try ActivityScheduleWire.GetActivityScheduleConfigScRsp.decode(selected.body, test_allocator);
    defer reply.deinit();
    const expected_ids = [_]u32{ 10066, 30002, 40000 };
    const expected_modules = [_]u32{ 1006201, 3000201, 900002 };
    const begin = [_]i64{ 10, 30, 50 };
    const end = [_]i64{ 20, 40, 60 };
    try std.testing.expectEqual(expected_ids.len, reply.schedule_data.items.len);
    for (reply.schedule_data.items, expected_ids, expected_modules, begin, end) |row, id, module, start, finish| {
        try std.testing.expectEqual(id, row.activity_id);
        try std.testing.expectEqual(module, row.module_id);
        try std.testing.expectEqual(start, row.begin_time);
        try std.testing.expectEqual(finish, row.end_time);
    }
    // An explicit empty list is distinct from omitted/null automatic selection.
    const owned = cfg.game_config.activity_schedules.?;
    cfg.game_config.activity_schedules = &.{};
    defer cfg.game_config.activity_schedules = owned;
    try dispatch(&session, 2660, &.{});
    var empty = try queued(&kcp, 2, 2616);
    defer empty.deinit();
    try std.testing.expectEqual(@as(usize, 0), empty.body.len);
}

test "ActivityScheduleSelection rejects invalid policies and overlapping shared-module candidates" {
    const schedules = @import("ActivitySchedule.zig");
    for ([_][]const u8{
        "true",                                          "{}",                                                    "[{\"activity_id\":0}]",                     "[{\"activity_id\":1,\"phase\":\"missing\"}]",
        "[{\"activity_id\":1,\"begin_time\":-1}]",       "[{\"activity_id\":1,\"begin_time\":2,\"end_time\":1}]", "[{\"activity_id\":1},{\"activity_id\":1}]", "[{\"activity_id\":1,\"begin_time\":1.5}]",
        "[{\"activity_id\":1,\"end_time\":4294967296}]",
    }) |sample| {
        var value = try std.json.parseFromSlice(std.json.Value, test_allocator, sample, .{});
        defer value.deinit();
        if (schedules.parse(value.value, test_allocator)) |parsed| {
            if (parsed) |rows| test_allocator.free(rows);
            return error.InvalidActivitySelectionAccepted;
        } else |_| {}
    }
    var cfg = emptyConfig(test_allocator);
    defer cfg.activity_config.deinit();
    try appendActivity(&cfg, test_allocator, 1, null, &.{99});
    try appendActivity(&cfg, test_allocator, 2, null, &.{99});
    try std.testing.expectError(error.UnknownActivitySchedule, schedules.validate(&cfg.activity_config, &.{.{ .activity_id = 3 }}));
    try std.testing.expectError(error.UnavailableActivitySchedulePhase, schedules.validate(&cfg.activity_config, &.{.{ .activity_id = 1, .phase = .resident }}));
    var selected = [_]schedules.Selection{
        .{ .activity_id = 1, .begin_time = 10, .end_time = 20 },
        .{ .activity_id = 2, .begin_time = 15, .end_time = 30 },
    };
    try std.testing.expectError(error.ConflictingActivitySchedules, schedules.validate(&cfg.activity_config, &selected));
    selected[1].begin_time = 20;
    try schedules.validate(&cfg.activity_config, &selected);
}
