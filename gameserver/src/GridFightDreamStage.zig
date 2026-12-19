//! Dream Stage's permanent emblem milestones, settled by the first-result transaction.
//! Simulation: use frozen entry traits; mid-battle trait activation is not uploaded
//! through any recovered 252301 counter. Do not reinterpret its native SavedValue01.
const std = @import("std");
const Grid = @import("protocol").client.grid_fight_battle;
const Wire = @import("protocol").client.grid_fight;
const BattleTraits = @import("GridFightBattleTraits.zig");

pub const augment_id: u32 = 252301;
pub const trait_id: u32 = 1010;
pub const equipment_id: u32 = 35051010;
// GridFightAugment252301.EffectParamList[1..4], confirmed against current text.
pub const thresholds = [_]u32{ 3, 7, 10 };

/// Save this scalar with the run. Bits correspond to thresholds, independently
/// of current equipment ownership: selling an awarded emblem never resets it.
pub const Progress = struct {
    claimed_mask: u8 = 0,
};

/// Count distinct active parent traits using the same frozen projection as the
/// battle. Origin and Class qualify; Unique and child-selection effects do not.
/// The required active Festival Stars trait also counts toward the total.
pub fn activeTraitCount(rules: *const BattleTraits, entered: *const Grid.GridFightInfo) u32 {
    var festival_active = false;
    for (entered.traits.items) |trait| {
        if (trait.team_trait_id == trait_id and trait.active_layer != 0) {
            festival_active = true;
            break;
        }
    }
    if (!festival_active) return 0;
    var count: u32 = 0;
    for (rules.parentTraits()) |row| {
        if (std.mem.eql(u8, row.TraitType, "Unique")) continue;
        for (entered.traits.items) |trait| {
            if (trait.team_trait_id == row.ID and trait.active_layer != 0) {
                count += 1;
                break;
            }
        }
    }
    return count;
}

/// Call only for the first completed win/loss, inside existing Active rollback,
/// with the decoded saved battle payload. Replays use the ordinary saved receipt.
/// This does not alter entry buffs, initial role grants, or native global values.
pub fn applyCompleted(
    a: std.mem.Allocator,
    state: anytype,
    config: anytype,
    progress: *Progress,
    entered: *const Grid.GridFightInfo,
    notify: *Wire.SyncUpdateResultScNotify,
) !usize {
    const selected = for (entered.augments.items) |augment| {
        if (augment.augment_id == augment_id) break true;
    } else false;
    if (!selected) return 0;
    const rules = if (config.battle_traits) |*value| value else return error.MissingGridFightBattleTraits;
    const count = activeTraitCount(rules, entered);
    var pending: u8 = 0;
    for (thresholds, 0..) |threshold, index| {
        const bit = @as(u8, 1) << @as(u3, @intCast(index));
        if (count >= threshold and progress.claimed_mask & bit == 0) pending |= bit;
    }
    if (pending == 0) return 0;
    var source = Wire.UpdateSource.init(a);
    errdefer source.deinit();
    source.source_kind = @enumFromInt(10);
    try source.source_args.append(augment_id);
    var applied: usize = 0;
    for (thresholds, 0..) |_, index| {
        const bit = @as(u8, 1) << @as(u3, @intCast(index));
        if (pending & bit == 0) continue;
        try state.applyGrant(a, config, .{ .item_id = equipment_id }, &source);
        progress.claimed_mask |= bit;
        applied += 1;
    }
    try notify.sources.append(source);
    return applied;
}
