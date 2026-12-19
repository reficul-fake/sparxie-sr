const std = @import("std");
const wire = @import("protocol").client.grid_fight;

pub const State = struct {
    acquired: bool = false,
    acquired_action_base: u32 = 0,
    full_tier_rewarded: bool = false,
    ordinary_equipment_awarded: u3 = 0,
};

pub fn onAcquire(current: anytype, id: u32) void {
    if (id != 252401 or current.daylight_effects.acquired) return;
    current.daylight_effects.acquired = true;
    current.daylight_effects.acquired_action_base = current.action_base;
}

// Equipment ownership is the inventory instance list, including attached gear.
// The caller owns RoundBegin's duplicate guard and full Active transaction.
pub fn onNodeStart(state: anytype, a: std.mem.Allocator, config: anytype, notify: *wire.SyncUpdateResultScNotify) !usize {
    const current = if (state.active) |*value| value else return error.MissingGridFightSession;
    const effects = current.daylight_effects;
    if (!effects.acquired or current.action_base == effects.acquired_action_base) return 0;
    var experience: u32 = 0;
    for (current.equipment.items) |item| {
        if (try current.equipment_rules.isDaylightOrPrototype(item.info.item_id)) experience += 1;
    }
    if (experience == 0) return 0;
    var source = wire.UpdateSource.init(a);
    errdefer source.deinit();
    source.source_kind = @enumFromInt(10);
    try source.source_args.append(252401);
    try state.applyGrant(a, config, .{ .experience = experience }, &source);
    try notify.sources.append(source);
    return 1;
}
