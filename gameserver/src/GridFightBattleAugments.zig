//! Apply only to Battle.build's private role array and cloned equipment.
//! The same battle seed replays the same selections for the same board.
const std = @import("std");
const Run = @import("GridFightRun.zig");
const Grid = @import("protocol").client.grid_fight_battle;
const Bindings = @import("GridFightCombatBindings.zig");
const Equipment = @import("GridFightEquipmentRules.zig");

fn randomFor(seed: u32, effect: Bindings.Effect) std.Random.DefaultPrng {
    return std.Random.DefaultPrng.init((@as(u64, @intFromEnum(effect)) << 32) | seed);
}

fn radiant(rules: *const Equipment, random: std.Random, item_id: u32, role_id: u32, others: []const u32) !?u32 {
    // Use the authored upgrade when one exists. For pieces without a matching
    // upgrade, simulate a uniform draw from legal Radiant replacements.
    if (rules.upgradeResult(item_id)) |upgrade| {
        const row = try rules.equipment(upgrade);
        if (std.mem.eql(u8, row.EquipCategory, "Radiant")) {
            if (rules.validateDress(upgrade, role_id, others)) |_| return upgrade else |_| {}
        }
    } else |_| {}
    var choice: ?u32 = null;
    var seen: usize = 0;
    for (rules.equipment_rows.value) |row| {
        if (!std.mem.eql(u8, row.EquipCategory, "Radiant")) continue;
        rules.validateDress(row.ID, role_id, others) catch continue;
        seen += 1;
        if (random.uintLessThan(usize, seen) == 0) choice = row.ID;
    }
    return choice;
}

pub fn upgradeOne(view: *Run, role: Run.Role, slots: u32, random: std.Random) !void {
    var count: u32 = 0;
    var eligible: u32 = 0;
    var selected: ?usize = null;
    for (view.equipment.items, 0..) |item, index| {
        if (item.role_uid != role.uid) continue;
        const row = try view.equipment_rules.equipment(item.info.item_id);
        if (Equipment.isImplant(row.*)) continue;
        count += 1;
        if (std.mem.eql(u8, row.EquipCategory, "Radiant")) continue;
        eligible += 1;
        if (random.uintLessThan(u32, eligible) == 0) selected = index;
    }
    if (count != slots) return;
    const index = selected orelse return;
    var others = std.ArrayList(u32).init(view.equipment.allocator);
    defer others.deinit();
    for (view.equipment.items, 0..) |item, i| {
        if (item.role_uid == role.uid and i != index) try others.append(item.info.item_id);
    }
    const item = &view.equipment.items[index].info;
    if (try radiant(&view.equipment_rules, random, item.item_id, role.role_id, others.items)) |upgrade| {
        item.item_id = upgrade;
    }
}

// Resolve the original wearer before changing the item. Build the traits from
// the resulting board so replacing an emblem also changes its membership.
pub fn prepareEquipment(view: *Run, bindings: *const Bindings, seed: u32) !void {
    const evolution = bindings.selected(view.augments.items, .evolution) != null;
    const standout = bindings.selected(view.augments.items, .standout);
    if (!evolution and standout == null) return;
    var rng = randomFor(seed, .standout);
    for (view.roles[0..view.role_count]) |*role| {
        if (role.pos_index < 1 or role.pos_index > 13) continue;
        if (evolution and role.star == 1) {
            for (view.equipment.items) |item| {
                if (item.role_uid != role.uid or item.info.item_id != 35030208) continue;
                const entry = view.role_rules.get(role.role_id) orelse return error.InvalidGridFightRole;
                if (entry.max_star >= 2) role.star = 2;
                break;
            }
        }
        if (standout) |rule| try upgradeOne(view, role.*, rule.units(0), rng.random());
    }
}

pub const Promotion = struct { uid: u32, power: u32 };

fn promoteOne(view: *Run, traits: []const Grid.TeamTrait, rule: *const Bindings.Rule, seed: u32) ?u32 {
    var scholars: ?*const Grid.TeamTrait = null;
    if (rule.effect == .doctorate) {
        for (traits) |*trait| {
            if (trait.team_trait_id == 1003 and trait.active_layer != 0) scholars = trait;
        }
        if (scholars == null) return null;
    }
    const target: u32 = switch (rule.effect) {
        .star_shift => rule.units(1),
        .doctorate => 3,
        .promotion => 4,
        else => unreachable,
    };
    var rng = randomFor(seed, rule.effect);
    var chosen: ?*Run.Role = null;
    var eligible: u32 = 0;
    for (view.roles[0..view.role_count]) |*role| {
        if (role.pos_index < 1 or role.pos_index > 13 or role.star >= target) continue;
        const entry = view.role_rules.get(role.role_id) orelse continue;
        if (entry.max_star < target) continue;
        if (scholars) |trait| {
            if (entry.rarity != 1 and entry.rarity != 2) continue;
            if (!view.battle_trait_rules.isEffectRecipient(view, traits, trait, role.role_id)) continue;
        } else {
            const cost = if (rule.effect == .star_shift) rule.units(0) else 1;
            if (entry.rarity != cost) continue;
        }
        eligible += 1;
        if (rng.random().uintLessThan(u32, eligible) == 0) chosen = role;
    }
    const role = chosen orelse return null;
    role.star = target;
    return role.uid;
}

pub fn promote(view: *Run, traits: []const Grid.TeamTrait, bindings: *const Bindings, seed: u32) ?Promotion {
    // Do lower promotions first so a second rule never demotes a four-star.
    for ([_]Bindings.Effect{ .star_shift, .doctorate, .promotion }) |effect| {
        const rule = bindings.selected(view.augments.items, effect) orelse continue;
        const uid = promoteOne(view, traits, rule, seed) orelse continue;
        if (effect == .promotion) return .{ .uid = uid, .power = rule.points(0) };
    }
    return null;
}
