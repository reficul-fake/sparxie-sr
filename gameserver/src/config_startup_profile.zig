// Opt-in native startup profile; deliberately excluded from the default test root.
const std = @import("std");
const C = @import("manager/config_mgr.zig");
const Record = struct {
    file: []const u8,
    destination: []const u8,
    bytes: usize,
    rows: usize,
    checksum: u64,
    read_ms: u64,
    json_ms: u64,
    projection_ms: u64,
    cleanup_ms: u64,
    total_ms: u64,
};
fn fingerprint(comptime T: type, value: T) struct { usize, u64 } {
    var hash = std.hash.Wyhash.init(0);
    var count: usize = 0;
    if (T == C.ResConfig.SceneConfig) {
        count = value.scene_config.items.len;
        for (value.scene_config.items) |row| {
            std.hash.autoHash(&hash, row.planeID);
            std.hash.autoHash(&hash, row.entryID);
            for (row.props.items) |v| std.hash.autoHash(&hash, v);
            for (row.monsters.items) |v| std.hash.autoHash(&hash, v);
            for (row.teleports.items) |v| std.hash.autoHash(&hash, v);
        }
    } else if (T == C.StageConfig.StageConfig) {
        count = value.stage_config.items.len;
        for (value.stage_config.items) |row| {
            std.hash.autoHash(&hash, row.stage_id);
            std.hash.autoHash(&hash, row.level);
            for (row.monster_list.items) |wave| {
                std.hash.autoHash(&hash, wave.items.len);
                for (wave.items) |id| std.hash.autoHash(&hash, id);
            }
        }
    } else {
        count = value.avatar_skill_tree_config.items.len;
        for (value.avatar_skill_tree_config.items) |row| std.hash.autoHash(&hash, row);
    }
    return .{ count, hash.final() };
}
fn sample(comptime T: type, comptime parse: anytype, file: []const u8, arena_destination: bool) !Record {
    var gpa = std.heap.GeneralPurposeAllocator(.{}){};
    defer _ = gpa.deinit();
    const scratch = gpa.allocator();
    var arena = std.heap.ArenaAllocator.init(scratch);
    defer arena.deinit();
    const destination = if (arena_destination) arena.allocator() else scratch;
    var timer = try std.time.Timer.start();
    const bytes = try std.fs.cwd().readFileAlloc(scratch, file, std.math.maxInt(usize));
    defer scratch.free(bytes);
    const read_ns = timer.lap();
    var tree = try std.json.parseFromSlice(std.json.Value, scratch, bytes, .{});
    errdefer tree.deinit();
    const json_ns = timer.lap();
    var value = try parse(tree.value, destination);
    defer value.deinit();
    const projection_ns = timer.lap();
    tree.deinit();
    const cleanup_ns = timer.lap();
    const shape = fingerprint(T, value);
    return .{
        .file = file,
        .destination = if (arena_destination) "arena" else "GPA",
        .bytes = bytes.len,
        .rows = shape[0],
        .checksum = shape[1],
        .read_ms = read_ns / std.time.ns_per_ms,
        .json_ms = json_ns / std.time.ns_per_ms,
        .projection_ms = projection_ns / std.time.ns_per_ms,
        .cleanup_ms = cleanup_ns / std.time.ns_per_ms,
        .total_ms = (read_ns + json_ns + projection_ns + cleanup_ns) / std.time.ns_per_ms,
    };
}
fn save(records: []const Record) !void {
    const file = try std.fs.cwd().createFile("../.gpt/cache/config_startup_probe.json", .{ .truncate = true });
    defer file.close();
    try std.json.stringify(.{ .format = "ConfigStartupProfile/v1", .samples = records }, .{ .whitespace = .indent_2 }, file.writer());
}
fn pair(comptime T: type, comptime parse: anytype, path: []const u8, records: *std.ArrayList(Record)) !void {
    const baseline = try sample(T, parse, path, false);
    try records.append(baseline);
    try save(records.items);
    const arena = try sample(T, parse, path, true);
    try records.append(arena);
    try save(records.items);
    try std.testing.expect(baseline.rows > 0);
    try std.testing.expectEqual(baseline.rows, arena.rows);
    try std.testing.expectEqual(baseline.checksum, arena.checksum);
}
test "ConfigStartup profile actual JSON loading with equivalent cache contents" {
    var records = std.ArrayList(Record).init(std.testing.allocator);
    defer records.deinit();
    try pair(C.StageConfig.StageConfig, C.StageConfig.parseStageConfig, "../resources/StageConfig.json", &records);
    try pair(C.ResConfig.SceneConfig, C.ResConfig.parseAnchor, "../resources/res.json", &records);
    try pair(C.AvatarConfig.AvatarSkillTreeConfig, C.AvatarConfig.parseAvatarSkillTreeConfig, "../resources/AvatarSkillTreeConfig.json", &records);
}

test "ConfigStartup typed resource equivalence and live config reload" {
    var previous_cwd = try std.fs.cwd().openDir(".", .{});
    defer previous_cwd.close();
    defer previous_cwd.setAsCwd() catch unreachable;
    var root = try std.fs.cwd().openDir("..", .{});
    defer root.close();
    try root.setAsCwd();

    const a = std.testing.allocator;
    const baseline_bytes = try root.readFileAlloc(a, ".gpt/cache/config_startup_probe.json", 1024 * 1024);
    defer a.free(baseline_bytes);
    const baseline = try std.json.parseFromSlice(struct { samples: []const Record }, a, baseline_bytes, .{ .ignore_unknown_fields = true });
    defer baseline.deinit();

    // Use the production allocator and load the real cache exactly once.
    var gpa = std.heap.GeneralPurposeAllocator(.{}){};
    defer std.testing.expect(gpa.deinit() == .ok) catch unreachable;
    C.global_main_allocator = gpa.allocator();
    var timer = try std.time.Timer.start();
    C.global_game_config_cache = try C.GameConfigCache.init(gpa.allocator());
    defer C.global_game_config_cache.deinit();
    const startup_ms = timer.read() / std.time.ns_per_ms;
    const cache = &C.global_game_config_cache;
    var checked: usize = 0;
    for (baseline.value.samples) |record| {
        if (!std.mem.eql(u8, record.destination, "GPA")) continue;
        const shape = if (std.mem.endsWith(u8, record.file, "/StageConfig.json"))
            fingerprint(C.StageConfig.StageConfig, cache.stage_config)
        else if (std.mem.endsWith(u8, record.file, "/res.json"))
            fingerprint(C.ResConfig.SceneConfig, cache.res_config)
        else if (std.mem.endsWith(u8, record.file, "/AvatarSkillTreeConfig.json"))
            fingerprint(C.AvatarConfig.AvatarSkillTreeConfig, cache.avatar_skill_config)
        else
            return error.UnexpectedBaselineResource;
        const file = try root.openFile(record.file[3..], .{});
        defer file.close();
        try std.testing.expectEqual(record.bytes, try file.getEndPos());
        try std.testing.expectEqual(record.rows, shape[0]);
        try std.testing.expectEqual(record.checksum, shape[1]);
        checked += 1;
    }
    try std.testing.expectEqual(@as(usize, 3), checked);

    // A config-only directory proves reconnect does not reload resources.
    const original_config = try root.readFileAlloc(a, "config.json", 1024 * 1024);
    defer a.free(original_config);
    const config = try std.json.parseFromSlice(std.json.Value, a, original_config, .{});
    defer config.deinit();
    const config_arena = config.arena.allocator();
    var range = std.json.ObjectMap.init(config_arena);
    try range.put("min", .{ .integer = 50000 });
    try range.put("max", .{ .integer = 50033 });
    var document = config.value;
    try document.object.put("activity_schedule_id_range", .{ .object = range });
    const valid_config = try std.json.stringifyAlloc(a, document, .{});
    defer a.free(valid_config);
    var temp = std.testing.tmpDir(.{});
    defer temp.cleanup();
    try temp.dir.writeFile(.{ .sub_path = "config.json", .data = valid_config });
    const scene_ptr = cache.res_config.scene_config.items.ptr;
    const stage_ptr = cache.stage_config.stage_config.items.ptr;
    try temp.dir.setAsCwd();
    const reload_ms = reload: {
        defer root.setAsCwd() catch unreachable;
        timer.reset();
        try C.UpdateGameConfig();
        const elapsed = timer.read() / std.time.ns_per_ms;
        try std.testing.expectEqual(@as(u32, 50000), cache.game_config.activity_schedule_id_range.?.min);
        try std.testing.expectEqual(@as(u32, 50033), cache.game_config.activity_schedule_id_range.?.max);
        try std.testing.expect(scene_ptr == cache.res_config.scene_config.items.ptr);
        try std.testing.expect(stage_ptr == cache.stage_config.stage_config.items.ptr);

        document.object.getPtr("activity_schedule_id_range").?.object.getPtr("max").?.integer = 49999;
        const invalid_config = try std.json.stringifyAlloc(a, document, .{});
        defer a.free(invalid_config);
        try temp.dir.writeFile(.{ .sub_path = "config.json", .data = invalid_config });
        try std.testing.expectError(error.InvalidActivityScheduleIdRange, C.UpdateGameConfig());
        try std.testing.expectEqual(@as(u32, 50033), cache.game_config.activity_schedule_id_range.?.max);
        break :reload elapsed;
    };
    const report = try root.createFile(".gpt/cache/config_startup_probe.json", .{ .truncate = true });
    defer report.close();
    try std.json.stringify(.{
        .format = "ConfigStartupProfile/v1",
        .samples = baseline.value.samples,
        .typed_startup_ms = startup_ms,
        .config_reload_ms = reload_ms,
        .typed_resources_verified = checked,
        .resources_unchanged_on_reload = true,
        .invalid_config_rejected_without_replacing_previous = true,
    }, .{ .whitespace = .indent_2 }, report.writer());
    std.debug.print("ConfigStartup: full cache {d} ms; config reload {d} ms; 3 resource fingerprints unchanged\n", .{ startup_ms, reload_ms });
}
