const std = @import("std");
const wire = @import("protocol").client.grid_fight;
const Config = @import("GridFightConfig.zig");

pub const State = struct {
    acquired: bool = false,
    acquired_action_base: u32 = 0,
    remaining_nodes: u32 = 0,
    original_slots: u32 = 0,
};

pub fn activeSlots(current: anytype) u32 {
    return current.initial.player.max_bench_role_num;
}

pub fn occupiedCount(current: anytype) u32 {
    var count: u32 = 0;
    for (current.roles[0..current.role_count]) |role| {
        if (role.pos_index >= 14 and role.pos_index <= 22) count += 1;
    }
    for (current.forges[0..current.forge_count]) |box| {
        if (!box.opened and box.pos_index >= 14 and box.pos_index <= 22) count += 1;
    }
    return count;
}

// New arrivals share the cap across roles and unopened equipment boxes. A full
// bench may still accept the virtual incoming role of the existing merge path.
pub fn canAdd(current: anytype) bool {
    return occupiedCount(current) < activeSlots(current);
}

// Candidate cell for a new role or box. Existing overflow occupants are kept;
// their moves and swaps are validated as a complete arrangement below.
pub fn canOccupy(current: anytype, position: u32) bool {
    return position >= 14 and position <= 22 and position - 14 < activeSlots(current);
}

// Grandfather existing overflow without allowing its occupied count to grow.
// Batch swaps, deployment and retreat into a cell vacated in the same request
// are evaluated from the final state, not the request's intermediate positions.
pub fn canArrange(before: anytype, after: anytype) bool {
    if (before.bench_effects.remaining_nodes == 0) return true;
    return occupiedCount(after) <= @max(activeSlots(before), occupiedCount(before));
}

// The acquire rule owns the source10/id101901 activation and live bench update.
pub fn onAcquire(state: anytype, source: *wire.UpdateSource) !void {
    const current = if (state.active) |*value| value else return error.MissingGridFightSession;
    const effects = &current.bench_effects;
    if (effects.acquired) return;
    effects.* = .{
        .acquired = true,
        .acquired_action_base = current.action_base,
        .remaining_nodes = 3,
        .original_slots = current.initial.player.max_bench_role_num,
    };
    current.initial.player.max_bench_role_num = @min(3, effects.original_slots);
    try source.updates.append(.{ .payload = .{ .max_bench_role_num = current.initial.player.max_bench_role_num } });
}

// The caller owns RoundBegin's duplicate guard and Active rollback.
// The third accepted RoundBegin after acquisition restores the bench slots.
pub fn onNodeStart(state: anytype, a: std.mem.Allocator, config: Config, notify: *wire.SyncUpdateResultScNotify) !usize {
    const current = if (state.active) |*value| value else return error.MissingGridFightSession;
    const effects = &current.bench_effects;
    if (effects.remaining_nodes == 0 or current.action_base == effects.acquired_action_base) return 0;
    effects.remaining_nodes -= 1;
    if (effects.remaining_nodes != 0) return 0;
    current.initial.player.max_bench_role_num = effects.original_slots;
    var source = wire.UpdateSource.init(a);
    errdefer source.deinit();
    source.source_kind = @enumFromInt(10);
    try source.source_args.append(101901);
    try source.updates.append(.{ .payload = .{ .max_bench_role_num = effects.original_slots } });
    // Same-version EffectParamList is 3/3/2. The Chinese reward repeats #2;
    // use its distinct third parameter for the two Basic equipment grants.
    const rewards = config.rewards orelse return error.MissingGridFightRewards;
    for (0..2) |_| {
        const id = try rewards.chooseEquipment(std.crypto.random, 1, false);
        try state.applyGrant(a, config, .{ .item_id = id }, &source);
    }
    try notify.sources.append(source);
    return 1;
}
