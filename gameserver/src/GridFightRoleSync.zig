const std = @import("std");
const wire = @import("protocol").client.grid_fight;

// Native DIPKIAKHPAK consumes source8 add_role as a shop arrival and source9
// remove_role/add_role as one merge. A direct star update skips that animation.
// Keep every step, including an intermediate two-star result consumed again.
pub fn appendPurchase(a: std.mem.Allocator, state: anytype, purchase: anytype, indices: []const u32, notify: *wire.SyncUpdateResultScNotify) !void {
    for (purchase.grants[0..purchase.count], indices, 0..) |grant, index, n| {
        try notify.sources.append(wire.UpdateSource.init(a));
        const arrival = &notify.sources.items[notify.sources.items.len - 1];
        arrival.source_kind = @enumFromInt(8);
        try arrival.source_args.append(index);
        if (n == 0) {
            try arrival.updates.append(.{ .payload = .{ .gold_total = state.active.?.gold } });
        }
        var incoming = grant.incoming orelse return error.MissingGridFightRoleArrival;
        // Native F2160DB..EB sets Overcrowd start=Front4+Back9+Bench9+1.
        // F215CE8/DCE tests this placement before looking up the shop BuyIndex.
        // Buy-event validity15568E80 accepts real cells<=22. Every arrival
        // consumed by a merge must stay transient, even with free bench space,
        // so it flies from the shop directly rather than buying onto the bench
        // first. This wire position is never saved or used for deployment.
        if (grant.merge_count != 0 or incoming.pos_index == 0) incoming.pos_index = 23 + index;
        try arrival.updates.append(.{ .payload = .{ .add_role = try state.makeRole(a, incoming) } });
        for (grant.merge_steps[0..grant.merge_count]) |step| {
            try notify.sources.append(wire.UpdateSource.init(a));
            const merge = &notify.sources.items[notify.sources.items.len - 1];
            merge.source_kind = @enumFromInt(9);
            // Native F215C50..7B takes removed[1]/[2] as the two flying
            // materials. removed[0] must be the old survivor at the merge target.
            try merge.updates.append(.{ .payload = .{ .remove_role_uid = step.survivor.uid } });
            for (step.inputs) |input| {
                if (input.uid != step.survivor.uid) try merge.updates.append(.{ .payload = .{ .remove_role_uid = input.uid } });
            }
            try merge.updates.append(.{ .payload = .{ .add_role = try state.makeRole(a, step.survivor) } });
        }
    }
    // Publish sold flags after all arrivals/merges captured their animation
    // data. makeShopUpdate projects the current shelf; it does not roll offers.
    try appendShopSnapshot(a, state, notify);
}

pub fn appendShopSnapshot(a: std.mem.Allocator, state: anytype, notify: *wire.SyncUpdateResultScNotify) !void {
    var source = wire.UpdateSource.init(a);
    errdefer source.deinit();
    try source.updates.append(.{ .payload = .{ .shop = try state.makeShopUpdate(a) } });
    try notify.sources.append(source);
}
