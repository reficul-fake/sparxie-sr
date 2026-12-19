//! Explicit native combat bindings for the reviewed strategy and portal effects.
//! Direct bindings keep their MazeBuff defaults. SP income uses the strategy's
//! actual cost and the frozen team's coin cap instead.
const std = @import("std");
const Json = @import("data/json_resource.zig");
const Self = @This();

const Param = struct { Value: f64 };
const Row = struct { ID: u32, EffectParamList: []const Param = &.{} };
const BuffRow = struct {
    ID: u32,
    Lv: u32,
    InBattleBindingType: []const u8 = "",
    ParamList: []const Param = &.{},
};
const Binding = struct { augment_id: u32, buff_id: u32, base_damage_reduce: f64 = 0 };

// Only the reviewed native abilities are installed here. Other strategies keep
// their existing effect owners; sharing a MazeBuff does not install it twice.
const augment_ids = [_]u32{
    150201, 150301, 150501, 150601, 150801, 150901,
    200701, 201001, 250101, 250601, 250801, 250901,
    251001, 251101, 251201, 251401, 251801, 252001,
    252701, 252801, 253201, 253301, 253701, 253801,
    260801, 260901, 350101, 350401, 350402, 350403,
    350501, 351101, 351401, 351501, 351601, 351701,
    351901,
};

pub const GrowthRule = struct { base: f64, per_node: f64 };
pub const skill_point_buff: u32 = 35402040;
// The IDs identify the rule. The coefficients and thresholds come from
// EffectParamList, which also contains non-ratio values such as item IDs.
pub const Effect = enum(u32) {
    front_slot_one = 101001,
    team_silver = 150101,
    one_cost_contribution = 150701,
    lucky_spray = 151201,
    star_shift = 201601,
    skill_point_income = 203401,
    lucky_star = 230101,
    pocketknife = 230201,
    pistol = 230301,
    flower = 230401,
    armor = 230501,
    full_contact = 231001,
    lone_wolf = 250401,
    middle_class = 250501,
    triple_three = 250701,
    outfit = 251301,
    team_gold = 251501,
    doctorate = 251901,
    travelers = 252101,
    hunters = 252201,
    moonbox = 252501,
    quantum = 252901,
    wealth = 330201,
    pistol_fan = 330701,
    evolution = 331901,
    standout = 332001,
    basic_equipment = 332101,
    promotion = 350301,
    logistics = 350801,
    rear_team = 350901,
    insured = 351001,
    trait_power = 351801,
};
pub const Rule = struct {
    effect: Effect,
    values: [6]f64 = .{0} ** 6,

    pub fn units(self: *const Rule, index: usize) u32 {
        return @intFromFloat(@round(self.values[index]));
    }
    pub fn points(self: *const Rule, index: usize) u32 {
        return @intFromFloat(@round(self.values[index] * 1000));
    }
};
augments: std.ArrayList(Binding),
rules: std.AutoHashMap(u32, Rule),
tingyun_buff_id: u32,
speed_growth: GrowthRule,
power_growth: GrowthRule,
front_rank_gain: u32,

fn loadResource(comptime T: type, a: std.mem.Allocator, directory: []const u8, name: []const u8) !std.json.Parsed(T) {
    const path = try std.fs.path.join(a, &.{ directory, name });
    defer a.free(path);
    return Json.load(T, a, path);
}

fn rowById(rows: []const Row, id: u32) !Row {
    for (rows) |row| if (row.ID == id) return row;
    return error.MissingGridFightCombatBindingRow;
}

fn beforeBornBuff(rows: []const BuffRow, id: u32) !BuffRow {
    for (rows) |row| {
        if (row.ID != id or row.Lv != 1) continue;
        if (!std.mem.eql(u8, row.InBattleBindingType, "StageAbilityBeforeCharacterBorn"))
            return error.InvalidGridFightCombatBindingType;
        return row;
    }
    return error.MissingGridFightCombatBindingBuff;
}

pub fn load(a: std.mem.Allocator, directory: []const u8) !Self {
    const augments = try loadResource([]const Row, a, directory, "GridFightAugment.json");
    defer augments.deinit();
    const augment_buffs = try loadResource([]const BuffRow, a, directory, "GridFightAugmentMazebuff.json");
    defer augment_buffs.deinit();
    const portals = try loadResource([]const Row, a, directory, "GridFightPortalBuff.json");
    defer portals.deinit();
    const portal_buffs = try loadResource([]const BuffRow, a, directory, "GridFightPortalMazebuff.json");
    defer portal_buffs.deinit();
    var bindings = std.ArrayList(Binding).init(a);
    errdefer bindings.deinit();
    for (augment_ids) |id| {
        const row = try rowById(augments.value, id);
        if (row.EffectParamList.len == 0) return error.MissingGridFightCombatBindingId;
        const value = row.EffectParamList[0].Value;
        if (!std.math.isFinite(value) or value <= 0 or value > std.math.maxInt(u32) or @trunc(value) != value)
            return error.InvalidGridFightCombatBindingId;
        const buff_id: u32 = @intFromFloat(value);
        _ = try beforeBornBuff(augment_buffs.value, buff_id);
        // The native abilities handle the conditional extra reduction and its
        // damage conversion; the authored base reduction belongs to Properties.
        const reduction_index: ?usize = switch (id) {
            351501 => 2,
            351601 => 1,
            else => null,
        };
        var base_damage_reduce: f64 = 0;
        if (reduction_index) |index| {
            if (row.EffectParamList.len <= index) return error.MissingGridFightCombatBindingReduction;
            base_damage_reduce = row.EffectParamList[index].Value;
        }
        try bindings.append(.{ .augment_id = id, .buff_id = buff_id, .base_damage_reduce = base_damage_reduce });
    }
    // Portal141's parameters contain the conversion ratio, not a MazeBuff ID.
    // Its reviewed StageAbility marker is an explicit binding, checked against
    // both authored tables instead of deriving an ID from unrelated parameters.
    const tingyun = try rowById(portals.value, 141);
    const tingyun_buff = try beforeBornBuff(portal_buffs.value, 35500141);
    if (tingyun.EffectParamList.len != 1 or tingyun_buff.ParamList.len != 1 or
        tingyun.EffectParamList[0].Value != tingyun_buff.ParamList[0].Value)
        return error.InvalidGridFightTingyunBindingParameters;
    const speed = try rowById(augments.value, 250201);
    const power = try rowById(augments.value, 351301);
    const rank = try rowById(augments.value, 253101);
    _ = try beforeBornBuff(augment_buffs.value, skill_point_buff);
    var rules = std.AutoHashMap(u32, Rule).init(a);
    errdefer rules.deinit();
    for (std.enums.values(Effect)) |effect| {
        const row = try rowById(augments.value, @intFromEnum(effect));
        var rule = Rule{ .effect = effect };
        if (row.EffectParamList.len > rule.values.len) return error.InvalidGridFightAugmentParameters;
        for (row.EffectParamList, 0..) |param, i| rule.values[i] = param.Value;
        try rules.put(row.ID, rule);
    }
    return .{
        .augments = bindings,
        .rules = rules,
        .tingyun_buff_id = tingyun_buff.ID,
        .speed_growth = .{ .base = speed.EffectParamList[0].Value, .per_node = speed.EffectParamList[1].Value },
        .power_growth = .{ .base = power.EffectParamList[0].Value, .per_node = power.EffectParamList[1].Value },
        .front_rank_gain = @intFromFloat(rank.EffectParamList[0].Value),
    };
}

pub fn deinit(self: *Self) void {
    self.augments.deinit();
    self.rules.deinit();
}

pub fn selected(self: *const Self, owned: []const u32, effect: Effect) ?*const Rule {
    const id = @intFromEnum(effect);
    if (std.mem.indexOfScalar(u32, owned, id) == null) return null;
    return self.rules.getPtr(id);
}

fn appendUnique(buffs: anytype, id: u32) !void {
    for (buffs.items) |buff| if (buff.id == id) return;
    try buffs.append(.{ .id = id, .level = 1 });
}

pub fn append(self: *const Self, buffs: anytype, owned_augments: []const u32, portal: ?u32) !void {
    for (self.augments.items) |binding| {
        if (std.mem.indexOfScalar(u32, owned_augments, binding.augment_id) == null) continue;
        try appendUnique(buffs, binding.buff_id);
    }
    if (portal == 141) try appendUnique(buffs, self.tingyun_buff_id);
    if (self.selected(owned_augments, .skill_point_income) != null) try appendUnique(buffs, skill_point_buff);
}

pub fn damageReduction(self: *const Self, owned_augments: []const u32) f64 {
    var result: f64 = 0;
    for (self.augments.items) |binding| {
        if (std.mem.indexOfScalar(u32, owned_augments, binding.augment_id) != null)
            result += binding.base_damage_reduce;
    }
    return result;
}

pub fn frontRank(self: *const Self, owned_augments: []const u32) u32 {
    return if (std.mem.indexOfScalar(u32, owned_augments, 253101) != null) self.front_rank_gain else 0;
}

// Acquisition diagnostics must recognize effects owned outside declarative rules.
pub fn ownsAugment(self: *const Self, id: u32) bool {
    if (self.rules.contains(id)) return true;
    for (self.augments.items) |binding| if (binding.augment_id == id) return true;
    return id == 250201 or id == 351301 or id == 253101;
}
pub fn ownsPortal(self: *const Self, id: u32) bool {
    return id == 141 and self.tingyun_buff_id != 0;
}
