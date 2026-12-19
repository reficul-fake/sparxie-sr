//! Type2 trait material rewards. Native reports only the crossed subset of a
//! preloaded plan; never use its uploaded reward map as payout authority.
const std = @import("std");
const State = @import("GridFightState.zig");
const Config = @import("GridFightConfig.zig");
const Counters = @import("GridFightTraitBonusState.zig");
const wire = @import("protocol").client.grid_fight;

/// Simulator policy: cumulative milestones pay once, at the first completed
/// battle result. Source5/args identify already granted trait/effect rewards;
/// there is no confirmed current-version type2 claim request to wait for.
pub fn applyCompleted(
    a: std.mem.Allocator,
    state: *State,
    config: Config,
    previous: []const Counters.Entry,
    notify: *wire.SyncUpdateResultScNotify,
) !usize {
    const current = &state.active.?;
    var groups: usize = 0;
    for (current.trait_bonus_plans.items, 0..) |entry, index| {
        const first = for (current.trait_bonus_plans.items[0..index]) |prior| {
            if (prior.trait_id == entry.trait_id and prior.effect_id == entry.effect_id) break false;
        } else true;
        if (!first) continue;
        const old = Counters.counter(previous, entry.trait_id, entry.effect_id);
        const value = Counters.counter(current.trait_bonus_counters.items, entry.trait_id, entry.effect_id);
        var source = wire.UpdateSource.init(a);
        errdefer source.deinit();
        source.source_kind = @enumFromInt(5);
        try source.source_args.appendSlice(&.{ entry.trait_id, entry.effect_id });
        for (current.trait_bonus_plans.items) |*plan| {
            if (plan.trait_id != entry.trait_id or plan.effect_id != entry.effect_id) continue;
            if (plan.claimed or (!plan.pending and (plan.threshold <= old or plan.threshold > value))) continue;
            const was_pending = plan.pending;
            plan.pending = true;
            while (plan.delivered_orbs < plan.orb_ids.len) {
                const id = plan.orb_ids[plan.delivered_orbs];
                const first_orb = current.orbs.items.len;
                state.applyGrant(a, config, .{ .spawn_orb_id = id }, &source) catch |err| switch (err) {
                    error.UnsupportedGridFightOrbReward => {
                        // Keep unresolved awards pending rather than create an
                        // empty orb or abort the battle. A saved paid prefix also
                        // resumes when missing catalog contents are supplied.
                        if (!was_pending) std.log.warn("GridFight trait reward deferred: trait={d} effect={d} threshold={d} orb={d}: {s}", .{ plan.trait_id, plan.effect_id, plan.threshold, id, @errorName(err) });
                        break;
                    },
                    else => return err,
                };
                if (@import("GridFightMoonbox.zig").isNightTraitReward(plan.trait_id, plan.effect_id)) {
                    for (current.orbs.items[first_orb..]) |*orb| orb.moonbox_trait_reward = true;
                }
                plan.delivered_orbs += 1;
            }
            if (plan.delivered_orbs == plan.orb_ids.len) {
                plan.claimed = true;
                plan.pending = false;
            }
        }
        if (source.updates.items.len != 0) {
            try notify.sources.append(source);
            groups += 1;
        } else source.deinit();
    }
    return groups;
}
