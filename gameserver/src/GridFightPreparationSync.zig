//! Shared preparation synchronization before publishing updates or freezing entry.
//! Ordering is gameplay behavior: equipment first, Partner before RoleSwitch,
//! and population after effects that may grant equipment.
const std = @import("std");
const wire = @import("protocol").client.grid_fight;
const State = @import("GridFightState.zig");
const Config = @import("GridFightConfig.zig");

pub fn synchronizeEquipment(state: *State, a: std.mem.Allocator, config: Config, notify: *wire.SyncUpdateResultScNotify) !void {
    if (state.active == null or state.hasLiveBattle() or state.active.?.settlement_pending) return;
    var source = wire.UpdateSource.init(a);
    errdefer source.deinit();
    _ = try @import("GridFightEquipmentEffects.zig").syncDice(state, a, config, std.crypto.random, &source);
    if (source.updates.items.len == 0) {
        source.deinit();
    } else try notify.sources.append(source);
    _ = try @import("GridFightTraitEffects.zig").synchronizeDaylight(state, a, config, notify);
}

pub fn synchronize(state: *State, a: std.mem.Allocator, config: Config, notify: *wire.SyncUpdateResultScNotify) !void {
    if (state.active == null) return;
    _ = try @import("GridFightPortalEffects.zig").synchronizeExpert(state, a, config, notify);
    _ = try @import("GridFightNpc.zig").synchronizeBank(state, a, notify);
    try synchronizeEquipment(state, a, config, notify);
    _ = try @import("GridFightWeakening.zig").synchronize(state, a, config, notify);
    _ = try @import("GridFightPartner.zig").synchronize(state, a, config.activity_module_id, notify);
    _ = try @import("GridFightTraitEffects.zig").flushBreakRewards(state, a, config, notify);
    _ = try @import("GridFightRoleSwitch.zig").synchronize(state, a, config, notify);
    _ = try @import("GridFightFixedRoleEffects.zig").synchronizeTraveler(state, a, config, notify);
    _ = try @import("GridFightEnhance.zig").synchronize(state, a, config, notify);
    _ = try @import("GridFightCyrene.zig").synchronize(state, a, config, notify);
    _ = try @import("GridFightFatePray.zig").synchronize(state, a, config, notify);
    _ = try @import("GridFightElation.zig").synchronizeEquipment(state, a, config.activity_module_id, notify);
    _ = try @import("GridFightCoreRole.zig").synchronize(state, a, config.activity_module_id, notify);
    _ = try @import("GridFightProperties.zig").synchronize(state, a, config.activity_module_id, notify);
    _ = try @import("GridFightHunter.zig").synchronize(state, a, config.activity_module_id, notify);
    try @import("GridFightPortalEffects.zig").synchronizeDelay(state, a, notify);
    try @import("GridFightTimedShop.zig").reconcile(state, config, std.time.milliTimestamp());
    // Grants during preparation may change both capacity and Sparxie's traffic.
    {
        var source = wire.UpdateSource.init(a);
        errdefer source.deinit();
        try state.synchronizePopulation(&source);
        try @import("GridFightRolePassives.zig").flushTraffic(&state.active.?, &source);
        if (source.updates.items.len != 0) {
            try notify.sources.append(source);
        } else {
            source.deinit();
        }
    }
    try @import("GridFightEquipmentEffects.zig").synchronizeGoldBags(state, a, notify);
    coalescePendingActions(notify);
}

// Action handling and identity effects can publish the same pending choice.
// The client AugmentInfo.Sync replaces its selection object on every call, so
// emit only the latest snapshot of each action after preparation has finished.
fn coalescePendingActions(notify: *wire.SyncUpdateResultScNotify) void {
    for (notify.sources.items, 0..) |*source, source_index| {
        var index: usize = 0;
        while (index < source.updates.items.len) {
            const action = source.updates.items[index].get_payload_ptr(.pending_action) orelse {
                index += 1;
                continue;
            };
            const superseded = search: {
                for (notify.sources.items[source_index..], 0..) |later_source, offset| {
                    const start = if (offset == 0) index + 1 else 0;
                    for (later_source.updates.items[start..]) |update| {
                        if (update.get_payload(.pending_action)) |later| {
                            if (later.action_id == action.action_id) break :search true;
                        }
                    }
                }
                break :search false;
            };
            if (superseded) {
                var removed = source.updates.orderedRemove(index);
                removed.deinit();
            } else index += 1;
        }
    }
}
