//! Stateful advantage-layout rewards use the existing grant and node transactions.
const std = @import("std");
const Wire = @import("protocol").client.grid_fight;
const Talents = @import("GridFightTalents.zig");

pub const State = struct {
    opening_paid: bool = false,
    chapter_mask: u8 = 0,
    boss_mask: u8 = 0,
    previous_cleared_first: bool = false,
    cleared_first: bool = false,
    health_lost: u32 = 0,
    health_paid: u32 = 0,
    lethal_used: bool = false,
};

pub fn rules(config: anytype, over_charge: bool) Talents.Active {
    const catalog = config.catalog orelse return .{};
    const talents = catalog.talent_rules orelse return .{};
    return talents.activate(catalog.permanent_talents.items, catalog.season_talents.items, over_charge);
}

pub fn onOpening(state: anytype, a: std.mem.Allocator, config: anytype, source: *Wire.UpdateSource) !void {
    const current = &state.active.?;
    if (current.talent_state.opening_paid) return;
    for (0..current.talents.opening_basic_equipment) |_| {
        const id = try config.rewards.?.chooseEquipment(std.crypto.random, 1, false);
        try state.applyGrant(a, config, .{ .item_id = id }, source);
    }
    current.talent_state.opening_paid = true;
}

pub fn onNodeStart(state: anytype, a: std.mem.Allocator, config: anytype, notify: *Wire.SyncUpdateResultScNotify) !usize {
    const current = &state.active.?;
    const chapter = current.initial.node.chapter_id;
    const bit = @as(u8, 1) << @as(u3, @intCast(chapter - 1));
    if (current.talent_state.chapter_mask & bit != 0) return 0;
    var source = Wire.UpdateSource.init(a);
    errdefer source.deinit();
    // Generic inventory/economy updates need no augment lookup for talent IDs.
    if (current.talent_state.previous_cleared_first and current.talents.chapter_gold != 0)
        try state.applyGrant(a, config, .{ .gold = current.talents.chapter_gold }, &source);
    if (chapter >= 2 and current.talents.chapter_experience != 0)
        try state.applyGrant(a, config, .{ .experience = current.talents.chapter_experience }, &source);
    if (chapter == 2 and current.talents.chapter_two_items) {
        try state.applyGrant(a, config, .{ .item_id = 350103 }, &source); // Metallurgical Furnace
        try state.applyGrant(a, config, .{ .item_id = 350101 }, &source); // Removal Wrench
    }
    current.talent_state.chapter_mask |= bit;
    if (source.updates.items.len == 0) {
        source.deinit();
        return 0;
    }
    try notify.sources.append(source);
    return 1;
}

pub fn onBattleRewards(state: anytype, a: std.mem.Allocator, config: anytype, result: anytype, notify: *Wire.SyncUpdateResultScNotify) !usize {
    const current = &state.active.?;
    const stage = try @import("GridFightEntertainment.zig").stage(current, &config.battle_config.?);
    if (!stage.is_boss or !result.is_perfect_finish) return 0;
    const chapter = result.chapter_id;
    const bit = @as(u8, 1) << @as(u3, @intCast(chapter - 1));
    if (chapter == 1) current.talent_state.cleared_first = true;
    if (current.talent_state.boss_mask & bit != 0) return 0;
    current.talent_state.boss_mask |= bit;
    if (chapter >= 3 or !current.talents.boss_basic_equipment) return 0;
    var source = Wire.UpdateSource.init(a);
    errdefer source.deinit();
    const id = try config.rewards.?.chooseEquipment(std.crypto.random, 1, false);
    try state.applyGrant(a, config, .{ .item_id = id }, &source);
    try notify.sources.append(source);
    return 1;
}

// The strategy's larger resurrection keeps its existing priority. This fallback
// consumes only talent4061 and records the actual loss down to one HP.
pub fn healthLoss(current: anytype, before: u32, requested: u32) u32 {
    if (before != 0 and requested >= before and current.talents.first_lethal_protection and !current.talent_state.lethal_used) {
        current.talent_state.lethal_used = true;
        return before - 1;
    }
    return @min(before, requested);
}

pub fn flushHealthRewards(state: anytype, a: std.mem.Allocator, config: anytype, notify: *Wire.SyncUpdateResultScNotify) !void {
    const current = &state.active.?;
    if (current.talents.health_loss_step == 0) return;
    const earned = current.talent_state.health_lost / current.talents.health_loss_step;
    const count = earned -| current.talent_state.health_paid;
    if (count == 0) return;
    var source = Wire.UpdateSource.init(a);
    errdefer source.deinit();
    try state.applyGrant(a, config, .{ .gold = count * current.talents.health_loss_gold }, &source);
    current.talent_state.health_paid = earned;
    try notify.sources.append(source);
}
