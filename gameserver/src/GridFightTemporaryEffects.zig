const std = @import("std");
const wire = @import("protocol").client.grid_fight;
const Config = @import("GridFightConfig.zig");

// Value-only progress participates in Active snapshots and reflected save fields.
pub const State = struct {
    shop_lock_acquired_action_base: u32 = 0,
    shop_lock_remaining_nodes: u32 = 0,
    projector_expiry_pending: bool = false,
    projector_acquired_action_base: u32 = 0,
    learning_rewarded_chapter: u32 = 0,
};

// Immediate item rewards use the ordinary acquire rules. These anchors only
// reserve later accepted nodes, so the acquisition-node RoundBegin does not tick.
pub fn onAcquire(current: anytype, source: Config.Effects.Source, id: u32) void {
    if (source != .augment) return;
    const effects = &current.temporary_effects;
    switch (id) {
        102001 => {
            effects.shop_lock_acquired_action_base = current.action_base;
            effects.shop_lock_remaining_nodes = 3;
        },
        301901 => {
            effects.projector_expiry_pending = true;
            effects.projector_acquired_action_base = current.action_base;
        },
        330901 => effects.learning_rewarded_chapter = current.initial.node.chapter_id,
        else => {},
    }
}

// This restriction applies to buying roles and explicit refreshes, including
// free refreshes. Automatic node shelves retain their existing entry behavior.
pub fn shopLocked(current: anytype) bool {
    return current.temporary_effects.shop_lock_remaining_nodes != 0;
}

fn grant(state: anytype, a: std.mem.Allocator, config: Config, id: u32, reward: @import("GridFightRewards.zig").Grant, notify: *wire.SyncUpdateResultScNotify) !usize {
    var source = wire.UpdateSource.init(a);
    errdefer source.deinit();
    source.source_kind = @enumFromInt(10);
    try source.source_args.append(id);
    try state.applyGrant(a, config, reward, &source);
    try notify.sources.append(source);
    return 1;
}

fn expireProjectors(current: anytype, a: std.mem.Allocator, notify: *wire.SyncUpdateResultScNotify) !usize {
    var source = wire.UpdateSource.init(a);
    errdefer source.deinit();
    source.source_kind = @enumFromInt(10);
    try source.source_args.append(301901);
    var index: usize = 0;
    while (index < current.consumables.items.len) {
        const item = current.consumables.items[index];
        if (item.item_id != 350105) {
            index += 1;
            continue;
        }
        // The text expires every unused employee projector, including groups
        // owned before this strategy and any delayed groups of the same item.
        var expired = item;
        expired.count = 0;
        try @import("GridFightState.zig").appendConsumable(a, &source, expired, -@as(i32, @intCast(item.count)));
        _ = current.consumables.orderedRemove(index);
    }
    if (source.updates.items.len == 0) {
        source.deinit();
        return 0;
    }
    try notify.sources.append(source);
    return 1;
}

// The caller owns the Active transaction and RoundBegin duplicate guard. Empty
// Supply nodes are skipped before this hook; action_base anchors the real node.
pub fn onNodeStart(state: anytype, a: std.mem.Allocator, config: Config, notify: *wire.SyncUpdateResultScNotify) !usize {
    const current = if (state.active) |*value| value else return error.MissingGridFightSession;
    const effects = &current.temporary_effects;
    var applied: usize = 0;
    if (effects.shop_lock_remaining_nodes != 0 and current.action_base != effects.shop_lock_acquired_action_base) {
        // Match existing three-node delays: the third later entry matures it.
        effects.shop_lock_remaining_nodes -= 1;
        if (effects.shop_lock_remaining_nodes == 0) {
            applied += try grant(state, a, config, 102001, .{ .gold = 20 }, notify);
        }
    }
    if (effects.projector_expiry_pending and current.action_base != effects.projector_acquired_action_base) {
        applied += try expireProjectors(current, a, notify);
        effects.projector_expiry_pending = false;
    }
    const chapter = current.initial.node.chapter_id;
    if (effects.learning_rewarded_chapter != 0 and chapter > effects.learning_rewarded_chapter) {
        applied += try grant(state, a, config, 330901, .{ .item_id = 99991 }, notify);
        effects.learning_rewarded_chapter = chapter;
    }
    return applied;
}
