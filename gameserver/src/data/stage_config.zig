const std = @import("std");
const Allocator = std.mem.Allocator;
const ArrayList = std.ArrayList;

pub const Stage = struct {
    level: u32,
    stage_id: u32,
    monster_list: ArrayList(ArrayList(u32)),
};

pub const StageConfig = struct {
    stage_config: ArrayList(Stage),

    pub fn deinit(self: *StageConfig) void {
        for (self.stage_config.items) |*stage| {
            for (stage.monster_list.items) |*wave| {
                wave.deinit();
            }
            stage.monster_list.deinit();
        }
        self.stage_config.deinit();
    }
};

const StageDocument = struct {
    stage_config: []const struct {
        Level: u32,
        StageID: u32,
        MonsterList: []const []const u32,
    },
};

pub fn load(allocator: Allocator, path: []const u8) !StageConfig {
    const document = try @import("json_resource.zig").load(StageDocument, allocator, path);
    defer document.deinit();
    var result = StageConfig{ .stage_config = ArrayList(Stage).init(allocator) };
    errdefer result.deinit();
    try result.stage_config.ensureTotalCapacity(document.value.stage_config.len);
    for (document.value.stage_config) |row| {
        var waves = ArrayList(ArrayList(u32)).init(allocator);
        errdefer {
            for (waves.items) |*wave| wave.deinit();
            waves.deinit();
        }
        try waves.ensureTotalCapacity(row.MonsterList.len);
        for (row.MonsterList) |wave| {
            waves.appendAssumeCapacity(ArrayList(u32).fromOwnedSlice(allocator, try allocator.dupe(u32, wave)));
        }
        result.stage_config.appendAssumeCapacity(.{
            .level = row.Level,
            .stage_id = row.StageID,
            .monster_list = waves,
        });
    }
    return result;
}

pub fn parseStageConfig(root: std.json.Value, allocator: Allocator) anyerror!StageConfig {
    var stage_config = ArrayList(Stage).init(allocator);
    for (root.object.get("stage_config").?.array.items) |stage_json| {
        var stage = Stage{
            .level = @intCast(stage_json.object.get("Level").?.integer),
            .stage_id = @intCast(stage_json.object.get("StageID").?.integer),
            .monster_list = ArrayList(ArrayList(u32)).init(allocator),
        };

        for (stage_json.object.get("MonsterList").?.array.items) |wave| {
            var wave_list = ArrayList(u32).init(allocator);
            for (wave.array.items) |monster| {
                try wave_list.append(@intCast(monster.integer));
            }
            try stage.monster_list.append(wave_list);
        }

        try stage_config.append(stage);
    }

    return StageConfig{
        .stage_config = stage_config,
    };
}
