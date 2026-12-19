const std = @import("std");
const Json = @import("data/json_resource.zig");
const Self = @This();

pub const Level = struct { level: u32, exp_to_next: u32, role_max_num: u32 };

levels: std.ArrayList(Level),
buy_exp_gain: u32,
deposit_per_interest: u32,
normal_interest_limit: u32,
oc_interest_limit: u32,

// Project only the scalar progression/economy entries from ConstCommon.
const Constants = struct {
    buy_exp_gain: u32,
    deposit_per_interest: u32,
    normal_interest_limit: u32,
    oc_interest_limit: u32,

    pub fn jsonParse(a: std.mem.Allocator, source: anytype, options: std.json.ParseOptions) std.json.ParseError(@TypeOf(source.*))!@This() {
        const rows = try std.json.innerParse(std.json.Value, a, source, options);
        var values = [_]?u32{null} ** 4;
        const names = [_][]const u8{ "GridFight_LevelUpExp", "GridFight_DepositPerInterest", "GridFight_GainInterestMax", "GridFight_OCGainInterestMax" };
        for (rows.array.items) |row| {
            const name = row.object.get("ConstValueName").?.string;
            for (names, 0..) |expected, index| {
                if (!std.mem.eql(u8, name, expected)) continue;
                values[index] = @intCast(row.object.get("Value").?.object.get("Value").?.integer);
                break;
            }
        }
        return .{
            .buy_exp_gain = values[0] orelse return error.MissingField,
            .deposit_per_interest = values[1] orelse return error.MissingField,
            .normal_interest_limit = values[2] orelse return error.MissingField,
            .oc_interest_limit = values[3] orelse return error.MissingField,
        };
    }
};

pub fn load(a: std.mem.Allocator, directory: []const u8) !Self {
    const LevelRow = struct { PlayerLevel: u32, LevelUpExp: u32, AvatarMaxNumber: u32 };
    const level_path = try std.fs.path.join(a, &.{ directory, "GridFightPlayerLevel.json" });
    defer a.free(level_path);
    const const_path = try std.fs.path.join(a, &.{ directory, "GridFightConstCommon.json" });
    defer a.free(const_path);
    const rows = try Json.load([]const LevelRow, a, level_path);
    defer rows.deinit();
    // GridFightPlayer.get_BuyExpGain reads ConstCommon.GridFight_LevelUpExp.
    const gain = try Json.load(Constants, a, const_path);
    defer gain.deinit();
    if (gain.value.deposit_per_interest == 0) return error.InvalidGridFightInterestDeposit;
    var result = Self{
        .levels = std.ArrayList(Level).init(a),
        .buy_exp_gain = gain.value.buy_exp_gain,
        .deposit_per_interest = gain.value.deposit_per_interest,
        .normal_interest_limit = gain.value.normal_interest_limit,
        .oc_interest_limit = gain.value.oc_interest_limit,
    };
    errdefer result.deinit();
    for (rows.value) |row| try result.levels.append(.{
        .level = row.PlayerLevel,
        .exp_to_next = row.LevelUpExp,
        .role_max_num = row.AvatarMaxNumber,
    });
    return result;
}

pub fn interestLimit(self: *const Self, over_charge: bool) u32 {
    return if (over_charge) self.oc_interest_limit else self.normal_interest_limit;
}

pub fn level(self: *const Self, id: u32) ?Level {
    for (self.levels.items) |row| if (row.level == id) return row;
    return null;
}

pub fn deinit(self: *Self) void {
    self.levels.deinit();
}
