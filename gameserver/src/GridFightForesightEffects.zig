//! Foresight's automatic strategies use the ordinary catalog filters and
//! acquisition pipeline; independent investment choices remain real choices.
const std = @import("std");
const wire = @import("protocol").client.grid_fight;

// Value-only state is owned by Active snapshots and the reflected save format.
pub const State = struct {
    opening_paid: bool = false,
    acquired_action_base: ?u32 = null,
    pending_action_base: ?u32 = null,
    pending_augment_id: ?u32 = null,
    last_paid_action_base: ?u32 = null,
};

fn owns(current: anytype) bool {
    return std.mem.indexOfScalar(u32, current.augments.items, 303601) != null;
}

// Call after the newly acquired strategy's own activation and Portal147 income.
// The existing acquire rule retains the authored15gold. Paying that strategy's
// passive before this nested acquisition preserves the actual ownership count.
pub fn afterAcquired(state: anytype, a: std.mem.Allocator, config: anytype, id: u32, notify: *wire.SyncUpdateResultScNotify) anyerror!usize {
    if (id != 303601) return 0;
    const current = if (state.active) |*value| value else return error.MissingGridFightSession;
    const effects = &current.foresight_effects;
    if (effects.opening_paid) return 0;
    const catalog = config.catalog orelse return error.MissingGridFightCatalog;
    const chosen = try catalog.rollAugment(std.crypto.random, current.is_over_charge_mode, config.activity_module_id, current.initial.node.chapter_id, .Gold, current.augments.items);
    effects.opening_paid = true;
    effects.acquired_action_base = current.action_base;
    // The caller's existing transaction rolls back the ownership, rules,
    // anchors and notifications together if any nested reward cannot complete.
    return 1 + try state.acquireOwnedAugment(a, config, chosen, false, notify);
}

fn hideOrdinaryChoice(current: anytype) void {
    current.augment_required = false;
    current.augment_choice_count = 0;
    current.augment_roll_times = .{ 0, 0, 0 };
}

// Call immediately after computing the node's augment_required, before either
// test overrides or ordinary candidate/reroll planning. A true result replaces
// that normal plan; the caller releases its previous augment_rounds and returns.
// Only authored catalog nodes qualify: Portal122/147's additional coordinates
// and independent investment actions are deliberately not converted.
pub fn prepareNode(state: anytype, config: anytype) !bool {
    const current = if (state.active) |*value| value else return error.MissingGridFightSession;
    if (!owns(current)) return false;
    const catalog = config.catalog orelse return error.MissingGridFightCatalog;
    const node = current.initial.node;
    if (!catalog.isAugmentNode(node.route_id, node.chapter_id, node.section_id)) return false;
    const effects = &current.foresight_effects;
    // "Later" excludes the acquisition node, even when Foresight was obtained
    // from an independent choice before this node's original strategy UI.
    if (effects.acquired_action_base == current.action_base) return false;
    if (effects.last_paid_action_base == current.action_base) {
        hideOrdinaryChoice(current);
        return true;
    }
    if (current.selected_augment_id != null) return false;
    if (effects.pending_augment_id != null) {
        if (effects.pending_action_base != current.action_base) return error.InvalidGridFightChoice;
    } else {
        effects.pending_augment_id = try catalog.rollAugment(std.crypto.random, current.is_over_charge_mode, config.activity_module_id, node.chapter_id, .Prismatic, current.augments.items);
        effects.pending_action_base = current.action_base;
    }
    hideOrdinaryChoice(current);
    return true;
}

// Flush inside the transaction that publishes the newly reached node, before
// building its control source or PendingAction. Planning alone never changes
// ownership; its exact ID survives save/resume and repeated preparation.
pub fn flush(state: anytype, a: std.mem.Allocator, config: anytype, notify: *wire.SyncUpdateResultScNotify) !usize {
    const current = if (state.active) |*value| value else return error.MissingGridFightSession;
    const effects = &current.foresight_effects;
    const chosen = effects.pending_augment_id orelse return 0;
    if (effects.pending_action_base != current.action_base) return error.InvalidGridFightChoice;
    // Clear before entering the shared acquisition pipeline: its level/merge
    // drains may call other checkpoints and must never pay this node twice.
    effects.pending_augment_id = null;
    effects.pending_action_base = null;
    effects.last_paid_action_base = current.action_base;
    current.selected_augment_id = chosen;
    hideOrdinaryChoice(current);
    {
        var activation = wire.UpdateSource.init(a);
        errdefer activation.deinit();
        activation.source_kind = @enumFromInt(10);
        try activation.source_args.append(303601);
        try notify.sources.append(activation);
    }
    return 1 + try state.acquireOwnedAugment(a, config, chosen, true, notify);
}
