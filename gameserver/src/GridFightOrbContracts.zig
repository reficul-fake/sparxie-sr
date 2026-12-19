//! Successful native Orb pickups drive Portal128's repeating role contract.
const std = @import("std");
const wire = @import("protocol").client.grid_fight;

pub const State = struct {
    opened: u32 = 0,
    payouts: u32 = 0,
};

fn chooseSkillPointRole(current: anytype, config: anytype, random: std.Random) !u32 {
    const shop = config.shop orelse return error.MissingGridFightShop;
    var chosen: ?u32 = null;
    var seen: usize = 0;
    // Portal128.PortalGameRefTrait=2011. Season membership and module/Expert
    // restrictions are the same as ordinary role rewards, not shop removals.
    for (shop.roles.items) |role| {
        if (std.mem.indexOfScalar(u32, role.traits, 2011) == null or
            !shop.eligible(role, config.activity_module_id, current.unlocked_experts.items)) continue;
        seen += 1;
        if (random.uintLessThan(usize, seen) == 0) chosen = role.role_id;
    }
    return chosen orelse error.MissingGridFightSkillPointRole;
}

// The service owns the full batch Active snapshot. Only a newly completed
// collect counts: replayed UIDs, failed grants and merely spawned Orbs do not.
// All authored Orb colors use this same pickup path; no extra grade whitelist.
pub fn collect(state: anytype, a: std.mem.Allocator, config: anytype, uid: u32, notify: *wire.SyncUpdateResultScNotify) !?usize {
    return collectWithRandom(state, a, config, uid, std.crypto.random, notify);
}

pub fn collectWithRandom(state: anytype, a: std.mem.Allocator, config: anytype, uid: u32, random: std.Random, notify: *wire.SyncUpdateResultScNotify) !?usize {
    var orb_id: u32 = 0;
    var moonbox_trait_reward = false;
    if (state.active) |*current| {
        for (current.orbs.items) |orb| if (orb.uid == uid) {
            orb_id = orb.reward.orb_id;
            moonbox_trait_reward = orb.moonbox_trait_reward;
            break;
        };
    }
    var opened_source = (try state.collectOrb(a, config, uid)) orelse return null;
    const updates = opened_source.updates.items.len;
    notify.sources.append(opened_source) catch |err| {
        opened_source.deinit();
        return err;
    };
    try @import("GridFightEconomyEffects.zig").onOrbCollected(state, a, config, orb_id, random, notify);
    _ = try @import("GridFightMoonbox.zig").onCollected(state, a, config, moonbox_trait_reward, random, notify);
    const current = if (state.active) |*value| value else return error.MissingGridFightSession;
    if (current.selected_portal_id != 128) return updates;
    const progress = &current.orb_contracts;
    progress.opened += 1;
    if (progress.opened < 20 + progress.payouts * 10) return updates;
    const role_id = try chooseSkillPointRole(current, config, random);
    var source = wire.UpdateSource.init(a);
    errdefer source.deinit();
    source.source_kind = @enumFromInt(11);
    try source.source_args.append(128);
    // DelayedShowBonus1501 and the same-version role row identify Sparxie.
    // Full benches keep both independently frozen role rewards as saved Orbs.
    try state.grantRoleOrOrb(a, config, 1501, 1, &source);
    try state.grantRoleOrOrb(a, config, role_id, 1, &source);
    progress.payouts += 1;
    try notify.sources.append(source);
    return updates;
}
