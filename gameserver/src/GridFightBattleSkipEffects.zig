//! 151301 skips two accepted battle-node entries without battle result rewards.
const std = @import("std");
const wire = @import("protocol").client.grid_fight;

// Value-only progress and the two historical RoundBegin IDs survive Active
// rollback and reflected saves. No general pending-action history is needed.
pub const State = struct {
    acquired: bool = false,
    remaining: u32 = 0,
    skipped_action_ids: [2]u32 = .{ 0, 0 },
};
pub const Result = enum { none, advanced, route_complete };

pub fn onAcquire(current: anytype, id: u32) void {
    if (id != 151301 or current.battle_skip_effects.acquired) return;
    current.battle_skip_effects = .{ .acquired = true, .remaining = 2 };
}

// Advancing changes action_base, so the ordinary current-node duplicate check
// cannot recognize a retransmitted RoundBegin from either skipped node.
pub fn repeated(current: anytype, request: wire.HandlePendingActionCsReq) bool {
    if (request.get_payload(.round_begin) == null) return false;
    for (current.battle_skip_effects.skipped_action_ids) |id| {
        if (id != 0 and request.action_id == id) return true;
    }
    return false;
}

// Call after every old-node start effect, before finishing that RoundBegin and
// publishing the next pending action. The caller snapshots Active AND augment
// plans, because advanceNode replaces the next node's planned strategy rolls.
pub fn maybeSkip(state: anytype, a: std.mem.Allocator, config: anytype, notify: *wire.SyncUpdateResultScNotify) !Result {
    const current = if (state.active) |*value| value else return error.MissingGridFightSession;
    const effects = &current.battle_skip_effects;
    if (!effects.acquired or effects.remaining == 0 or current.hp == 0 or current.settlement_pending) return .none;
    if (!current.round_begin_handled or current.preparation_ready or state.hasLiveBattle()) return .none;
    const action_id = current.action_base + 3;
    if (repeated(current, .{ .action_id = action_id, .payload = .{ .round_begin = .{} } })) return .none;
    const node = try @import("GridFightEntertainment.zig").stage(current, &config.battle_config.?);
    if (std.mem.eql(u8, node.node_type, "Supply") or node.stage_id == 0) return .none;

    // Progress reaches this node, but there is no PVE victory, battle EXP,
    // base gold, health change or streak mutation. The initial30 EXP is a
    // separate ordinary acquisition reward and is never repeated here.
    current.completed_chapter_id = current.initial.node.chapter_id;
    current.completed_section_id = current.initial.node.section_id;
    const advanced = try state.advanceNode(a, config);
    effects.skipped_action_ids[effects.skipped_action_ids.len - effects.remaining] = action_id;
    effects.remaining -= 1;
    // Keep the strategy's activation. The handler finishes the old action,
    // publishes node/shop and the destination pending action in its ordinary
    // control group, or uses normal settle reason3 when the route is complete.
    var source = wire.UpdateSource.init(a);
    errdefer source.deinit();
    source.source_kind = @enumFromInt(10);
    try source.source_args.append(151301);
    try notify.sources.append(source);
    if (!advanced) return .route_complete;
    // Never recursively skip the destination. Its strategy UI and RoundBegin
    // run normally, even while the second use is still available.
    return .advanced;
}
