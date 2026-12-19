//! Fate equipment: inventory obligations, acquisition rewards and battle-only
//! curses. Installed item abilities keep combat skills and static properties.
const std = @import("std");
const wire = @import("protocol").client.grid_fight;
const Globals = @import("GridFightGlobalValues.zig");
const stars_key = "GP_Avatar_Gilgamesh_01";

fn parameter(current: anytype, id: u32, index: usize) !f64 {
    const row = try current.equipment_rules.equipment(id);
    if (index >= row.ParamList.len) return error.InvalidGridFightEquipment;
    return row.ParamList[index].Value;
}

// Star weapons share the run counter. Only the current wearer determines
// which authored ratio applies; preparation and battle use this same delta.
pub fn appendProperties(current: anytype, role: anytype, out: anytype) !void {
    const stars = Globals.getValue(current.global_values.items, stars_key);
    if (stars == 0) return;
    for (current.equipment.items) |item| {
        if (item.role_uid != role.uid) continue;
        switch (item.info.item_id) {
            352602, 352702, 352802 => {
                const index: usize = if (role.role_id == 1509) 1 else 0;
                const ratio = try parameter(current, item.info.item_id, index);
                out.damage += @intFromFloat(@round(@as(f64, @floatFromInt(stars)) * ratio * 1000));
            },
            else => {},
        }
    }
}

// Gain rewards can create another equipment item through State.applyGrant.
pub fn onGained(state: anytype, a: std.mem.Allocator, config: anytype, item: @import("GridFightEquipmentInfo.zig"), source: *wire.UpdateSource) anyerror!void {
    const current = &state.active.?;
    switch (item.item_id) {
        352801 => try state.applyGrant(a, config, .{ .item_id = 350701 }, source),
        352802 => {
            const gain: u32 = @intFromFloat(@round(try parameter(current, item.item_id, 2)));
            try Globals.setValue(&current.global_values, stars_key, Globals.getValue(current.global_values.items, stars_key) + gain);
            try Globals.appendUpdate(source, stars_key, Globals.getValue(current.global_values.items, stars_key));
        },
        352803 => {
            const gain: u32 = @intFromFloat(@round(try parameter(current, item.item_id, 4)));
            current.hp = @min(current.initial.player.max_hp, current.hp + gain);
            try source.updates.append(.{ .payload = .{ .health = .{ .hp = current.hp, .max_hp = current.initial.player.max_hp } } });
        },
        else => {},
    }
}

pub fn populationPenalty(current: anytype) i32 {
    var count: i32 = 0;
    for (current.equipment.items) |item| {
        if (!item.info.is_temporary and item.info.item_id == 352701) count += 1;
    }
    return count;
}

pub fn battleHpCost(current: anytype, lost: bool, ordinary_loss: u32) !u32 {
    var cost: u32 = 0;
    var doubled = false;
    for (current.equipment.items) |item| {
        if (item.info.is_temporary) continue;
        if (item.info.item_id == 352605 and lost) doubled = true;
        if (item.info.item_id == 352703) cost += @intFromFloat(@round(try parameter(current, item.info.item_id, 4)));
    }
    return cost + (if (doubled) ordinary_loss else 0);
}

pub fn onNodeStart(state: anytype, source: *wire.UpdateSource) !usize {
    const current = &state.active.?;
    var count: usize = 0;
    var gold: u32 = 0;
    for (current.equipment.items) |*item| {
        if (item.info.is_temporary or item.info.item_id != 352608 or item.role_uid == 0 or item.node_income_action_base == current.action_base) continue;
        const wearer = for (current.roles[0..current.role_count]) |role| {
            if (role.uid == item.role_uid) break true;
        } else @import("GridFightNpc.zig").isActiveOwner(current, item.role_uid);
        if (!wearer) continue;
        gold += @intFromFloat(@round(try parameter(current, item.info.item_id, 0)));
        item.node_income_action_base = current.action_base;
        count += 1;
    }
    if (gold != 0) {
        current.gold += gold;
        try source.updates.append(.{ .payload = .{ .gold_total = current.gold } });
    }
    return count;
}

// The caller owns a shallow Active view and a separate equipment array. Curses
// alter only that view; the persistent roster/inventory and preparation UI stay
// at their real stars/identities when the battle finishes or is resumed.
pub fn prepareBattle(current: anytype, random: std.Random) !void {
    var downgrade_limit: usize = 0;
    for (current.equipment.items) |item| {
        if (item.info.is_temporary) continue;
        if (item.info.item_id == 352702) for (current.roles[0..current.role_count]) |*role| {
            if (role.uid == item.role_uid) role.star = 1;
        };
        if (item.info.item_id == 352704) downgrade_limit += @intFromFloat(@round(try parameter(current, item.info.item_id, 0)));
    }
    if (downgrade_limit == 0) return;
    var candidates = std.ArrayList(usize).init(current.equipment.allocator);
    defer candidates.deinit();
    for (current.equipment.items, 0..) |item, index| {
        if (item.info.is_temporary) continue;
        const row = try current.equipment_rules.equipment(item.info.item_id);
        if (@import("GridFightEquipmentRules.zig").isImplant(row.*) or std.mem.eql(u8, row.EquipCategory, "Material") or std.mem.eql(u8, row.EquipCategory, "Other")) continue;
        try candidates.append(index);
    }
    random.shuffle(usize, candidates.items);
    for (candidates.items[0..@min(downgrade_limit, candidates.items.len)]) |index| {
        var chosen: ?u32 = null;
        var seen: usize = 0;
        for (current.equipment_rules.equipment_rows.value) |row| {
            if (!std.mem.eql(u8, row.EquipCategory, "Basic")) continue;
            seen += 1;
            if (random.uintLessThan(usize, seen) == 0) chosen = row.ID;
        }
        current.equipment.items[index].info.item_id = chosen orelse return error.MissingGridFightEquipmentPool;
    }
}
