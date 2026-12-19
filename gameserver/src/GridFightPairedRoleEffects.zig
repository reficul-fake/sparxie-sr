const std = @import("std");
const wire = @import("protocol").client.grid_fight;

const strategy_ids = [_]u32{ 352201, 352301 };
const role_pairs = [2][2]u32{ .{ 1408, 1313 }, .{ 1213, 1414 } };

pub const PairState = struct {
    acquired: bool = false,
    acquired_action_base: u32 = 0,
    remaining_nodes: u32 = 0,
    paid: bool = false,
    pending_role_id: u32 = 0,
};
pub const State = struct {
    pairs: [2]PairState = .{ .{}, .{} },
};

fn owns(current: anytype, id: u32) bool {
    return std.mem.indexOfScalar(u32, current.augments.items, id) != null;
}

pub fn activePairs(current: anytype) [2][2]u32 {
    var result = [2][2]u32{ .{ 0, 0 }, .{ 0, 0 } };
    for (strategy_ids, role_pairs, 0..) |id, pair, index| {
        if (owns(current, id)) result[index] = pair;
    }
    return result;
}

// Immediate role grants remain ordinary acquisition rules. Only the white-clad
// pair schedules an additional one-star1313 after three later accepted nodes.
pub fn onAcquire(current: anytype, id: u32) void {
    for (strategy_ids, 0..) |strategy, index| {
        if (id != strategy) continue;
        const entry = &current.paired_role_effects.pairs[index];
        if (entry.acquired) return;
        entry.acquired = true;
        entry.acquired_action_base = current.action_base;
        entry.remaining_nodes = if (index == 0) 3 else 0;
        return;
    }
}

// Called after a successful addRole commit for both its incoming and result.
// A direct three-star gift consumed into four stars still counts as obtained.
// Reserve paid together with pending before any companion can cause new merges.
pub fn onRoleObtained(current: anytype, role: anytype) void {
    if (role.star != 3) return;
    for (strategy_ids, role_pairs, 0..) |strategy, pair, index| {
        if (!owns(current, strategy) or (role.role_id != pair[0] and role.role_id != pair[1])) continue;
        const entry = &current.paired_role_effects.pairs[index];
        if (entry.paid) continue;
        entry.paid = true;
        entry.pending_role_id = if (role.role_id == pair[0]) pair[1] else pair[0];
    }
}

// The batch identity-replacement path also reports its merge steps here.
pub fn recordMerge(current: anytype, step: anytype) void {
    onRoleObtained(current, step.survivor);
}

pub fn hasPending(current: anytype) bool {
    for (current.paired_role_effects.pairs) |entry| if (entry.pending_role_id != 0) return true;
    return false;
}

// Participate in the caller's shared merge-reward drain. The full transaction
// owns rollback; full benches retain the exact companion/star in a role orb.
pub fn flushRewards(state: anytype, a: std.mem.Allocator, config: anytype, notify: *wire.SyncUpdateResultScNotify) !usize {
    const current = if (state.active) |*value| value else return error.MissingGridFightSession;
    var applied: usize = 0;
    for (strategy_ids, &current.paired_role_effects.pairs) |strategy, *entry| {
        if (entry.pending_role_id == 0) continue;
        const role_id = entry.pending_role_id;
        entry.pending_role_id = 0;
        entry.paid = true;
        var source = wire.UpdateSource.init(a);
        errdefer source.deinit();
        source.source_kind = @enumFromInt(10);
        try source.source_args.append(strategy);
        try state.grantRoleOrOrb(a, config, role_id, 3, &source);
        try notify.sources.append(source);
        applied += 1;
    }
    return applied;
}

// Acquisition RoundBegin and skipped empty Supply do not tick the delay. The
// caller keeps the existing accepted-node duplicate guard and Active snapshot.
pub fn onNodeStart(state: anytype, a: std.mem.Allocator, config: anytype, notify: *wire.SyncUpdateResultScNotify) !usize {
    const current = if (state.active) |*value| value else return error.MissingGridFightSession;
    const entry = &current.paired_role_effects.pairs[0];
    if (!entry.acquired or entry.remaining_nodes == 0 or current.action_base == entry.acquired_action_base) return 0;
    entry.remaining_nodes -= 1;
    if (entry.remaining_nodes != 0) return 0;
    var source = wire.UpdateSource.init(a);
    errdefer source.deinit();
    source.source_kind = @enumFromInt(10);
    try source.source_args.append(352201);
    try state.grantRoleOrOrb(a, config, 1313, 1, &source);
    try notify.sources.append(source);
    return 1;
}
