//! Entry score for the native skill target selector, carried by BattleAvatar #17.
const std = @import("std");
const Grid = @import("protocol").client.grid_fight_battle;
const BattleConfig = @import("GridFightBattleConfig.zig");
const Traits = @import("GridFightBattleTraits.zig");
const Self = @This();

Star: [4]f64 = @splat(1),
Cost: [5]f64 = @splat(1),
TraitUnit: [5]f64 = @splat(1),
BasicEquip: f64 = 1,
ForgeEquip: f64 = 1,
EnhanceEquip: f64 = 1,
WrongPlacePenalty: f64 = 1,

fn number(value: std.json.Value) !f64 {
    return switch (value) {
        .integer => |n| @floatFromInt(n),
        .float => |n| n,
        else => error.UnexpectedToken,
    };
}

pub fn read(self: *Self, name: []const u8, value: std.json.Value) !void {
    inline for (std.meta.fields(Self)) |field| {
        if (std.mem.eql(u8, name, "GridFight_CombatPower_" ++ field.name)) {
            const dest = &@field(self, field.name);
            if (comptime field.type == f64) {
                dest.* = try number(value);
            } else {
                if (value.array.items.len != dest.len) return error.UnexpectedToken;
                for (value.array.items, dest) |entry, *slot| slot.* = try number(entry.object.get("Value").?);
            }
            return;
        }
    }
}

fn equipmentFactor(self: *const Self, category: []const u8) f64 {
    if (std.mem.eql(u8, category, "Basic")) return self.BasicEquip;
    if (std.mem.eql(u8, category, "Artifacts") or std.mem.eql(u8, category, "Radiant")) return self.EnhanceEquip;
    for ([_][]const u8{ "Craftable", "Emblem", "Crown", "TraitSpecial" }) |kind| {
        if (std.mem.eql(u8, category, kind)) return self.ForgeEquip;
    }
    return 1;
}

pub fn score(self: *const Self, row: *const BattleConfig.RoleRow, traits: *const Traits, active: []const Grid.TeamTrait, role: *const Grid.RoleData) !u32 {
    var power = self.Star[role.star - 1];
    for (active) |*trait| {
        const quality = traits.activeQuality(trait, role.role_id) orelse continue;
        power *= self.TraitUnit[@intFromEnum(quality)];
    }
    // Power_GridFight branches on the authored preset, even when the role
    // occupies a different row. Back skips both cost and equipment factors.
    if (std.mem.eql(u8, row.FrontBackType, "Back")) {
        power *= self.WrongPlacePenalty;
    } else {
        if (row.power_from_equipment) {
            for (role.equipment.items) |item| power *= self.equipmentFactor(try traits.equipmentCategory(item.item_id));
        }
        power *= self.Cost[try traits.roleCost(role.role_id) - 1];
    }
    return @intFromFloat(@round(power * 1000));
}
