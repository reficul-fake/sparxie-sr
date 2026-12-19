//! Conditional strategy bonuses. Rebuild from the board for both the preparation
//! screen and the battle copy, including any battle-only promotions or gear.
const std = @import("std");
const Trait = @import("protocol").client.grid_fight_battle.TeamTrait;
const Game = @import("GridFightState.zig");
const Bindings = @import("GridFightCombatBindings.zig");
const Equipment = @import("GridFightEquipmentRules.zig");
const Npc = @import("GridFightNpc.zig");
const Bonuses = @import("GridFightProperties.zig").Bonuses;

pub const Team = struct {
    traits: u32 = 0,
    non_unique: u32 = 0,
    one_cost: u32 = 0,
    two_star: u32 = 0,
    back_count: u32 = 0,
    back_stars: u32 = 0,
    different_items: u32 = 0,
    quantum_stars: u32 = 0,
    traveler_bonus: f64 = 0,
};

fn deployed(role: Game.Role) bool {
    return role.pos_index >= 1 and role.pos_index <= 13;
}

fn activeNonUnique(current: *const Game.Active, trait: *const Trait) bool {
    if (trait.active_layer == 0) return false;
    for (current.battle_trait_rules.parentTraits()) |row| {
        if (row.ID == trait.team_trait_id) return !std.mem.eql(u8, row.TraitType, "Unique");
    }
    return false;
}

fn member(current: *const Game.Active, traits: []const Trait, trait_id: u32, role_id: u32) bool {
    for (traits) |*trait| {
        if (trait.team_trait_id != trait_id) continue;
        if (trait.active_layer == 0 and trait_id != 2009) return false;
        return current.battle_trait_rules.isEffectRecipient(current, traits, trait, role_id);
    }
    return false;
}

fn wornOnBoard(current: *const Game.Active, uid: u32) bool {
    if (uid == 0) return false;
    for (current.roles[0..current.role_count]) |role| {
        if (role.uid == uid) return deployed(role);
    }
    return Npc.isActiveOwner(current, uid);
}

fn distinctEquipment(current: *const Game.Active) u32 {
    var count: u32 = 0;
    next: for (current.equipment.items, 0..) |item, i| {
        if (!wornOnBoard(current, item.role_uid)) continue;
        for (current.equipment.items[0..i]) |earlier| {
            if (earlier.info.item_id == item.info.item_id and wornOnBoard(current, earlier.role_uid)) continue :next;
        }
        count += 1;
    }
    return count;
}

pub fn collect(current: *const Game.Active, traits: []const Trait, rules: *const Bindings) !Team {
    const owned = current.augments.items;
    var result = Team{};
    if (owned.len == 0) return result;
    for (traits) |*trait| {
        if (trait.active_layer == 0) continue;
        result.traits += 1;
        if (activeNonUnique(current, trait)) result.non_unique += 1;
    }
    if (rules.selected(owned, .outfit) != null) result.different_items = distinctEquipment(current);
    const one_cost = rules.selected(owned, .one_cost_contribution);
    const travelers = rules.selected(owned, .travelers);
    const quantum = rules.selected(owned, .quantum);
    var traveler_count: u32 = 0;
    for (current.roles[0..current.role_count]) |role| {
        if (!deployed(role)) continue;
        if (role.star == 2) result.two_star += 1;
        if (role.pos_index >= 5) {
            result.back_count += 1;
            result.back_stars += role.star;
        }
        if (one_cost) |rule| {
            if (try current.battle_trait_rules.roleCost(role.role_id) == 1)
                result.one_cost += if (role.star >= 3) rule.units(2) else 1;
        }
        if (travelers != null and member(current, traits, 1006, role.role_id)) traveler_count += 1;
        if (quantum != null and member(current, traits, 2009, role.role_id)) result.quantum_stars += role.star;
    }
    if (travelers) |rule| {
        if (traveler_count != 0 and traveler_count <= rule.units(1)) result.traveler_bonus = rule.values[2];
    }
    return result;
}

fn hasActiveTrait(current: *const Game.Active, traits: []const Trait, role_id: u32) bool {
    for (traits) |*trait| {
        if (activeNonUnique(current, trait) and current.battle_trait_rules.isEffectRecipient(current, traits, trait, role_id)) return true;
    }
    return false;
}

fn power(out: *Bonuses, amount: u32) void {
    out.front += amount;
    out.back += amount;
}

// Only the additional copies belong in the packet. The equipped item itself
// supplies its original GeneralPropertyList on the client.
fn amplifyBasic(row: *const Equipment.EquipmentRow, multiple: u32, out: *Bonuses) void {
    if (!std.mem.eql(u8, row.EquipCategory, "Basic")) return;
    const fields = .{
        .{ "ExtraSpeedAddedRatio1", "speed" },
        .{ "ExtraFrontPowerAddedRatio1", "front" },
        .{ "ExtraBackPowerAddedRatio1", "back" },
        .{ "ExtraLuckChance", "luck" },
        .{ "ExtraHPAddedRatio1", "hp" },
        .{ "ExtraAllDamageReduce", "damage_reduce" },
        .{ "StanceBreakAddedRatio", "break_effect" },
        .{ "ExtraInitSP", "init_sp" },
    };
    for (row.GeneralPropertyList) |property| {
        const value: u32 = @intFromFloat(@round(property.Value.Value * 1000));
        inline for (fields) |pair| {
            if (std.mem.eql(u8, pair[0], property.PropertyType)) @field(out.*, pair[1]) += value * multiple;
        }
    }
}

fn wornCount(current: *const Game.Active, uid: u32, item_id: ?u32) u32 {
    var count: u32 = 0;
    for (current.equipment.items) |item| {
        if (item.role_uid != uid) continue;
        if (item_id) |id| if (id != item.info.item_id) continue;
        count += 1;
    }
    return count;
}

pub fn append(current: *const Game.Active, traits: []const Trait, rules: *const Bindings, team: Team, role: Game.Role, out: *Bonuses) !void {
    if (!deployed(role)) return;
    for (current.augments.items) |id| {
        const rule = rules.rules.getPtr(id) orelse continue;
        switch (rule.effect) {
            .front_slot_one => if (role.pos_index == 1) {
                out.damage += rule.points(0);
                out.hp += rule.points(1);
            },
            .team_silver => power(out, rule.points(0) * team.non_unique),
            .one_cost_contribution => {
                out.speed += rule.points(0) * team.one_cost;
                out.damage_reduce += rule.points(1) * team.one_cost;
            },
            .lucky_spray => out.luck_damage += rule.points(0),
            .lucky_star => {
                out.luck += rule.points(1);
                out.speed += rule.points(2);
            },
            .pocketknife => {
                out.front += rule.points(1);
                out.damage += rule.points(2);
            },
            .pistol => {
                out.back += rule.points(1);
                out.init_sp += rule.points(2);
            },
            .flower => {
                out.hp += rule.points(1);
                out.heal += rule.points(2);
            },
            .armor => {
                out.damage_reduce += rule.points(1);
                out.shield += rule.points(2);
            },
            .full_contact => {
                const copies = wornCount(current, role.uid, 35030203);
                out.luck += rule.points(1) * copies;
                out.luck_damage += rule.points(2) * copies;
                out.speed += rule.points(3) * copies;
            },
            .lone_wolf => if (!hasActiveTrait(current, traits, role.role_id)) {
                power(out, rule.points(0));
                out.damage_reduce += rule.points(1);
            },
            .middle_class => {
                out.damage_reduce += rule.points(0) * team.two_star;
                power(out, rule.points(1) * team.two_star);
            },
            .triple_three => {
                var stacks: u32 = @intFromBool(role.star == 3);
                if (try current.battle_trait_rules.roleCost(role.role_id) == 3) stacks += 1;
                if (wornCount(current, role.uid, null) == 3) stacks += 1;
                out.speed += rule.points(0) * stacks;
                power(out, rule.points(1) * stacks);
            },
            .outfit => {
                out.hp += rule.points(0) * team.different_items;
                power(out, rule.points(1) * team.different_items);
            },
            .team_gold => {
                power(out, rule.points(0) * team.traits);
                out.hp += rule.points(1) * team.traits;
            },
            .hunters => if (member(current, traits, 1008, role.role_id)) {
                const count = wornCount(current, role.uid, null);
                out.damage += rule.points(1) * count;
                out.speed += rule.points(2) * count;
            },
            .quantum => if (member(current, traits, 2009, role.role_id)) {
                var layers: u32 = 0;
                for (0..3) |i| {
                    if (team.quantum_stars >= rule.units(i)) layers = rule.points(i + 3);
                }
                out.quantum += layers;
            },
            .wealth => {
                const copies = wornCount(current, role.uid, 350701);
                power(out, rule.points(0) * copies);
                out.speed += rule.points(1) * copies;
            },
            .pistol_fan => out.luck += rule.points(2) * wornCount(current, role.uid, rule.units(0)),
            .basic_equipment => for (current.equipment.items) |item| {
                if (item.role_uid == role.uid) amplifyBasic(try current.equipment_rules.equipment(item.info.item_id), rule.units(0), out);
            },
            .logistics => out.back += rule.points(0) * team.back_stars,
            .rear_team => if (team.back_count >= 3) {
                const tier: usize = @intFromBool(team.back_count >= 5);
                out.speed += rule.points(tier);
                power(out, rule.points(tier + 2));
            },
            .insured => if (wornCount(current, role.uid, null) > 0) {
                out.hp += rule.points(0);
                out.damage += rule.points(1);
            },
            .trait_power => {
                out.damage += rule.points(0) * team.non_unique;
                out.damage_reduce += rule.points(1) * team.non_unique;
            },
            // Handled when building the traveler contributions, creating the
            // temporary battle roster, or settling a completed battle.
            .travelers, .star_shift, .doctorate, .evolution, .standout, .promotion, .moonbox, .skill_point_income => {},
        }
    }
}
