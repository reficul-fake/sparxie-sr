//! Preparation-time trait reward transactions, using the common trait projection.
//! Keep these phases at their established positions in PreparationSync: Day
//! equipment after dice, Break rewards after Partner and before RoleSwitch.
//! Run fields remain in their existing save locations; no mirrored state.
const std = @import("std");
const wire = @import("protocol").client.grid_fight;
const Traits = @import("GridFightBattleTraits.zig");

// Lower tiers grant the current row's ordinary Day equipment cumulatively.
// At9 the user-selected direct grant awards the enhanced three once instead of
// upgrading/replacing existing items. A direct jump to9 grants only that row.
pub fn synchronizeDaylight(state: anytype, a: std.mem.Allocator, config: anytype, notify: *wire.SyncUpdateResultScNotify) !bool {
    const current = if (state.active) |*value| value else return false;
    if (current.daylight_effects.full_tier_rewarded or state.hasLiveBattle() or current.settlement_pending) return false;
    const rules = &(config.battle_traits orelse return error.MissingGridFightBattleTraits);
    var roles: [22]Traits.Role = undefined;
    for (current.roles[0..current.role_count], 0..) |role, index| roles[index] = @import("GridFightPartner.zig").traitRole(current, role);
    var items = try Traits.equipmentInputs(a, current);
    defer items.deinit();
    var traits = try rules.buildWithAugments(a, roles[0..current.role_count], items.items, config.activity_module_id, current.augments.items);
    defer Traits.deinitTraits(&traits);
    const layer = for (traits.items) |trait| {
        if (trait.team_trait_id == 1011) break trait.active_layer;
    } else return false;
    if (layer == 0) return false;
    const row = for (rules.effect_layers.value) |entry| {
        if (entry.ID == 10111 and entry.Layer == layer) break entry;
    } else return error.MissingGridFightDaylightEquipment;
    var source = wire.UpdateSource.init(a);
    errdefer source.deinit();
    source.source_kind = @enumFromInt(5);
    try source.source_args.appendSlice(&.{ 1011, 10111 });
    try source.updates.append(.{ .payload = .{ .items = wire.ItemUpdate.init(a) } });
    for (row.EffectParamList, 0..) |parameter, index| {
        const bit = @as(u3, 1) << @as(u2, @intCast(index));
        if (layer < 9 and current.daylight_effects.ordinary_equipment_awarded & bit != 0) continue;
        const equipment = try state.addEquipment(@intFromFloat(parameter.Value), 3); // ByTrait
        try source.updates.items[0].get_payload_ptr(.items).?.equipment.append((equipment).toWire(a));
        if (layer < 9) current.daylight_effects.ordinary_equipment_awarded |= bit;
    }
    if (source.updates.items[0].get_payload_ptr(.items).?.equipment.items.len == 0) {
        source.deinit();
        return false;
    }
    if (layer == 9) current.daylight_effects.full_tier_rewarded = true;
    try notify.sources.append(source);
    return true;
}

// Call after accepted inventory or placement changes inside the caller's Active
// transaction. Removing and restoring a trait member does not repeat a tier.
pub fn flushBreakRewards(state: anytype, a: std.mem.Allocator, config: anytype, notify: *wire.SyncUpdateResultScNotify) !usize {
    const current = if (state.active) |*value| value else return error.MissingGridFightSession;
    if (current.selected_portal_id != 142 or current.portal_effects.break_tiers_rewarded == 0xf) return 0;
    const rules = config.battle_traits orelse return error.MissingGridFightBattleTraits;
    var roles: [22]Traits.Role = undefined;
    for (current.roles[0..current.role_count], roles[0..current.role_count]) |owned, *role| {
        role.* = @import("GridFightPartner.zig").traitRole(current, owned);
    }
    const items = try a.alloc(Traits.Item, current.equipment.items.len);
    defer a.free(items);
    for (current.equipment.items, items) |owned, *item| {
        item.* = .{ .uid = owned.info.uid, .item_id = owned.info.item_id, .role_uid = owned.role_uid };
    }
    var traits = try rules.buildWithAugments(a, roles[0..current.role_count], items, config.activity_module_id, current.augments.items);
    defer Traits.deinitTraits(&traits);
    const layer = for (traits.items) |trait| {
        if (trait.team_trait_id == 2002) break trait.active_layer;
    } else return 0;
    var reached: u4 = 0;
    for ([_]u32{ 2, 4, 6, 9 }, 0..) |threshold, index| {
        if (layer >= threshold) reached |= @as(u4, 1) << @intCast(index);
    }
    const newly_reached = reached & ~current.portal_effects.break_tiers_rewarded;
    if (newly_reached == 0) return 0;
    var source = wire.UpdateSource.init(a);
    errdefer source.deinit();
    source.source_kind = @enumFromInt(11);
    try source.source_args.append(142);
    for (0..4) |index| {
        if (newly_reached & (@as(u4, 1) << @intCast(index)) != 0) {
            try state.applyGrant(a, config, .{ .item_id = 350207 }, &source);
        }
    }
    try notify.sources.append(source);
    current.portal_effects.break_tiers_rewarded |= newly_reached;
    return 1;
}
