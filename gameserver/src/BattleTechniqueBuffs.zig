//! Shared ordinary/GridFight technique buff rules and wire construction.
//! Callers own eligibility, placement order and the selected leader slot.
//! GridFight directly appends every front technique battle effect in slots1..4
//! order. It does not cast scene domains or filter techniques by domain group.
const std = @import("std");
const protocol = @import("protocol");
const Data = @import("data.zig");
const ArrayList = std.ArrayList;
const Allocator = std.mem.Allocator;

const BuffRule = struct {
    avatar_id: u32,
    buffs: []const struct {
        id: u32,
        owner_is_avatar: bool = true,
        dynamic_values: []const protocol.BattleBuff.DynamicValuesEntry = &.{},
    },
};

const technique_buffs = [_]BuffRule{
    .{
        .avatar_id = 1208,
        .buffs = &.{
            .{ .id = 120801, .dynamic_values = &.{
                .{ .key = .{ .Const = "SkillIndex" }, .value = 0 },
            } },
            .{ .id = 120802, .dynamic_values = &.{
                .{ .key = .{ .Const = "SkillIndex" }, .value = 0 },
            } },
        },
    },
    .{
        .avatar_id = 1224,
        .buffs = &.{
            .{ .id = 122402, .dynamic_values = &.{
                .{ .key = .{ .Const = "SkillIndex" }, .value = 0 },
            } },
            .{ .id = 122403, .dynamic_values = &.{
                .{ .key = .{ .Const = "SkillIndex" }, .value = 0 },
            } },
            .{ .id = 122401, .dynamic_values = &.{
                .{ .key = .{ .Const = "#ADF_1" }, .value = 3 },
                .{ .key = .{ .Const = "#ADF_2" }, .value = 3 },
            } },
        },
    },
    .{
        .avatar_id = 1304,
        .buffs = &.{.{ .id = 130403, .dynamic_values = &.{
            .{ .key = .{ .Const = "SkillIndex" }, .value = 3 },
        } }},
    },
    .{
        .avatar_id = 1306,
        .buffs = &.{
            .{ .id = 130601, .dynamic_values = &.{
                .{ .key = .{ .Const = "SkillIndex" }, .value = 0 },
            } },
            .{ .id = 130602, .dynamic_values = &.{
                .{ .key = .{ .Const = "SkillIndex" }, .value = 0 },
            } },
        },
    },
    .{
        .avatar_id = 1308,
        .buffs = &.{
            .{ .id = 130803, .dynamic_values = &.{
                .{ .key = .{ .Const = "SkillIndex" }, .value = 0 },
            } },
        },
    },
    .{
        .avatar_id = 1309,
        .buffs = &.{
            .{ .id = 130901, .dynamic_values = &.{
                .{ .key = .{ .Const = "SkillIndex" }, .value = 0 },
            } },
            .{ .id = 130902, .dynamic_values = &.{
                .{ .key = .{ .Const = "SkillIndex" }, .value = 0 },
            } },
        },
    },
    .{
        .avatar_id = 1310,
        .buffs = &.{
            .{ .id = 131001, .dynamic_values = &.{
                .{ .key = .{ .Const = "SkillIndex" }, .value = 0 },
            } },
            .{ .id = 131002, .dynamic_values = &.{
                .{ .key = .{ .Const = "SkillIndex" }, .value = 0 },
            } },
            .{ .id = 1000112, .dynamic_values = &.{
                .{ .key = .{ .Const = "SkillIndex" }, .value = 0 },
            } },
        },
    },
    .{
        .avatar_id = 1412,
        .buffs = &.{
            .{ .id = 141201, .dynamic_values = &.{
                .{ .key = .{ .Const = "SkillIndex" }, .value = 0 },
            } },
            .{
                .id = 1000121,
                .owner_is_avatar = false,
                .dynamic_values = &.{
                    .{ .key = .{ .Const = "SkillIndex" }, .value = 0 },
                },
            },
        },
    },
    .{
        .avatar_id = 1414,
        .buffs = &.{
            .{ .id = 141401, .dynamic_values = &.{
                .{ .key = .{ .Const = "SkillIndex" }, .value = 0 },
            } },
            .{
                .id = 1000121,
                .owner_is_avatar = false,
                .dynamic_values = &.{
                    .{ .key = .{ .Const = "SkillIndex" }, .value = 0 },
                },
            },
        },
    },
};

pub fn append(allocator: Allocator, battle: anytype, avatar_id: u32, avatar_index: u32, leader_index: u32) !void {
    const BuffType = std.meta.Child(@TypeOf(battle.buff_list.items));

    var targetIndexList = ArrayList(u32).init(allocator);
    errdefer targetIndexList.deinit();
    try targetIndexList.append(0);

    const buffedAvatarId = switch (avatar_id) {
        8004 => 8003,
        8006 => 8005,
        8008 => 8007,
        8010 => 8009,
        else => avatar_id,
    };

    if (std.mem.indexOfScalar(u32, &Data.IgnoreToughness, buffedAvatarId) != null) {
        var buff = BuffType{
            .id = 1000119,
            .level = 1,
            .owner_index = @intCast(avatar_index),
            .wave_flag = 0xFFFFFFFF,
            .target_index_list = try targetIndexList.clone(),
            .dynamic_values = ArrayList(BuffType.DynamicValuesEntry).init(allocator),
        };
        errdefer buff.deinit();
        try buff.dynamic_values.append(.{ .key = .{ .Const = "SkillIndex" }, .value = 0 });
        try battle.buff_list.append(buff);
    }

    var found_custom_buff = false;
    for (technique_buffs) |rule| {
        if (rule.avatar_id == buffedAvatarId) {
            found_custom_buff = true;
            for (rule.buffs) |buff_def| {
                var buff = BuffType{
                    .id = buff_def.id,
                    .level = 1,
                    .owner_index = if (buff_def.owner_is_avatar) @intCast(avatar_index) else leader_index,
                    .wave_flag = 0xFFFFFFFF,
                    .target_index_list = try targetIndexList.clone(),
                    .dynamic_values = ArrayList(BuffType.DynamicValuesEntry).init(allocator),
                };
                errdefer buff.deinit();
                for (buff_def.dynamic_values) |value| try buff.dynamic_values.append(.{ .key = value.key, .value = value.value });
                try battle.buff_list.append(buff);
            }
            break;
        }
    }
    if (!found_custom_buff) {
        var buff = BuffType{
            .id = buffedAvatarId * 100 + 1,
            .level = 1,
            .owner_index = @intCast(avatar_index),
            .wave_flag = 0xFFFFFFFF,
            .target_index_list = try targetIndexList.clone(),
            .dynamic_values = ArrayList(BuffType.DynamicValuesEntry).init(allocator),
        };
        errdefer buff.deinit();
        try buff.dynamic_values.append(.{ .key = .{ .Const = "SkillIndex" }, .value = 0 });
        try battle.buff_list.append(buff);
    }
    targetIndexList.deinit();
}

