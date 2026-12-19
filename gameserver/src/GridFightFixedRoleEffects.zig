const std = @import("std");
const wire = @import("protocol").client.grid_fight;
const Config = @import("GridFightConfig.zig");
const RoleStages = @import("GridFightRoleStages.zig");

const strategy_ids = [_]u32{ 200401, 302601 };
pub const Investment = struct {
    role_id: u32 = 0,
    acquired_action_base: u32 = 0,
    pending_supply_bonus: u32 = 0,
};

// Fixed identities and pending Supply rewards are copied by Active rollback and
// persisted by its reflected scalar save fields.
pub const State = struct {
    investments: [strategy_ids.len]Investment = [_]Investment{.{}} ** strategy_ids.len,
    identity_theft_rewarded: bool = false,
    traveler_triggered: bool = false,
    traveler_pending: bool = false,
    traveler_action_base: ?u32 = null,
};

fn investmentIndex(id: u32) !usize {
    for (strategy_ids, 0..) |strategy, index| if (id == strategy) return index;
    return error.InvalidGridFightFixedRoleInvestment;
}

// Called by the fixed_role_investment acquire reward, reusing its source10/id.
// The authored two-star opening grant and every future one-star grant use one
// frozen full RoleID. Reward selection ignores shop-only removal restrictions.
pub fn onAcquire(state: anytype, a: std.mem.Allocator, config: Config, id: u32, source: *wire.UpdateSource) !void {
    const current = if (state.active) |*value| value else return error.MissingGridFightSession;
    const index = try investmentIndex(id);
    const investment = &current.fixed_role_effects.investments[index];
    if (investment.role_id != 0) return;
    const shop = config.shop orelse return error.MissingGridFightShop;
    const role_id = try shop.chooseRoleWithStage(std.crypto.random, if (id == 200401) 1 else 2, config.activity_module_id, current.unlocked_experts.items, RoleStages.currentJingYuanRoleId(current));
    try state.grantRoleOrOrb(a, config, role_id, 2, source);
    investment.* = .{ .role_id = role_id, .acquired_action_base = current.action_base };
}

// Legacy skipped-Supply bookkeeping retained for old saves and fixtures.
// Production real Supply phases use afterSupply.
pub fn onSupplyNode(current: anytype) void {
    for (&current.fixed_role_effects.investments) |*investment| {
        if (investment.role_id != 0) investment.pending_supply_bonus += 2;
    }
}

pub const onSkippedSupply = onSupplyNode;

// The caller owns the RoundBegin duplicate guard and full Active transaction.
// Acquisition-node RoundBegin does not pay; entering a later real node pays one
// copy plus all pending skipped-Supply extras through the normal merge/orb path.
pub fn onNodeStart(state: anytype, a: std.mem.Allocator, config: Config, notify: *wire.SyncUpdateResultScNotify) !usize {
    const current = if (state.active) |*value| value else return error.MissingGridFightSession;
    var applied: usize = try identityTheft(state, a, config, notify);
    applied += try travelerRewardNode(state, a, config, notify);
    for (strategy_ids, &current.fixed_role_effects.investments) |id, *investment| {
        if (investment.role_id == 0 or current.action_base == investment.acquired_action_base) continue;
        var source = wire.UpdateSource.init(a);
        errdefer source.deinit();
        source.source_kind = @enumFromInt(10);
        try source.source_args.append(id);
        const copies = 1 + investment.pending_supply_bonus;
        for (0..copies) |_| try state.grantRoleOrOrb(a, config, investment.role_id, 1, &source);
        try notify.sources.append(source);
        investment.pending_supply_bonus = 0;
        applied += 1;
    }
    return applied;
}

//352401: chapter-two Boss entry, not a fixed section number or battle win.
//The caller's ordinary node transaction rolls both grants back together. The
//saved flag prevents repeated entry/restore from issuing another pair. As with
//other named-role rewards, unspecified stars mean one-star incoming copies.
fn identityTheft(state: anytype, a: std.mem.Allocator, config: Config, notify: *wire.SyncUpdateResultScNotify) !usize {
    const current = if (state.active) |*value| value else return error.MissingGridFightSession;
    if (current.fixed_role_effects.identity_theft_rewarded or current.initial.node.chapter_id != 2 or
        std.mem.indexOfScalar(u32, current.augments.items, 352401) == null) return 0;
    const node = current.initial.node;
    const stage = try config.battle_config.?.stage(node.route_id, node.chapter_id, node.section_id);
    if (!stage.is_boss) return 0;
    var source = wire.UpdateSource.init(a);
    errdefer source.deinit();
    source.source_kind = @enumFromInt(10);
    try source.source_args.append(352401);
    const equipment = [4]u32{ 35030207, 35030207, 35051001, 0 };
    //Reuse the ordinary equipped-role grant, including Emblem-first dressing,
    //merges and equipment transformations. A full bench freezes the entire
    //bundle in one fixed-role Orb, rather than losing its attached equipment.
    state.applyGrant(a, config, .{ .role_id = 1501, .role_star = 1, .role_equipment = equipment }, &source) catch |err| {
        if (err != error.GridFightBenchFull) return err;
        const rarity = (current.role_rules.get(1501) orelse return error.InvalidGridFightRole).rarity;
        const orb = try state.addOrbReward(.{
            .orb_id = try config.rewards.?.roleOrbId(rarity, 1),
            .role_id = 1501,
            .role_star = 1,
            .role_equipment = equipment,
        });
        try source.updates.append(.{ .payload = .{ .add_orb = .{ .uid = orb.uid, .orb_id = orb.orb_id } } });
    };
    try state.grantRoleOrOrb(a, config, 8009, 1, &source);
    try notify.sources.append(source);
    current.fixed_role_effects.identity_theft_rewarded = true;
    return 1;
}

// New real Supply phases pay the extra copies after choosing, not on entry.
pub fn afterSupply(state: anytype, a: std.mem.Allocator, config: Config, notify: *wire.SyncUpdateResultScNotify) !void {
    const current = &state.active.?;
    for (strategy_ids, current.fixed_role_effects.investments) |id, investment| {
        if (investment.role_id == 0) continue;
        var source = wire.UpdateSource.init(a);
        errdefer source.deinit();
        source.source_kind = @enumFromInt(10);
        try source.source_args.append(id);
        for (0..2) |_| try state.grantRoleOrOrb(a, config, investment.role_id, 1, &source);
        try notify.sources.append(source);
    }
}

//253601 EffectParamList=[4,3,2]: activate four GalaxyRangers; three discuss;
//the resulting two-star1308 carries35051006. No role consumption is authored.
pub fn synchronizeTraveler(state: anytype, a: std.mem.Allocator, config: Config, notify: *wire.SyncUpdateResultScNotify) !usize {
    const current = if (state.active) |*value| value else return error.MissingGridFightSession;
    if (current.fixed_role_effects.traveler_triggered or state.hasLiveBattle() or current.settlement_pending or
        std.mem.indexOfScalar(u32, current.augments.items, 253601) == null) return 0;
    const Traits = @import("GridFightBattleTraits.zig");
    var roles: [22]Traits.Role = undefined;
    for (current.roles[0..current.role_count], roles[0..current.role_count]) |owned, *role| {
        role.* = @import("GridFightPartner.zig").traitRole(current, owned);
    }
    var items = try Traits.equipmentInputs(a, current);
    defer items.deinit();
    var traits = try current.battle_trait_rules.buildWithAugments(a, roles[0..current.role_count], items.items, config.activity_module_id, current.augments.items);
    defer Traits.deinitTraits(&traits);
    const ready = for (traits.items) |trait| {
        if (trait.team_trait_id == 1009 and trait.active_layer >= 4) break true;
    } else false;
    if (!ready) return 0;
    var source = wire.UpdateSource.init(a);
    errdefer source.deinit();
    source.source_kind = @enumFromInt(10);
    try source.source_args.append(253601);
    // Freeze the entire equipped-role reward in the existing character Orb
    // path. Pickup/merge/full-bench handling stays in the established flow.
    try @import("GridFightRewardDelivery.zig").grant(state, a, config, .{
        .role_id = 1308,
        .role_star = 2,
        .role_equipment = .{ 35051006, 0, 0, 0 },
    }, &source);
    try notify.sources.append(source);
    current.fixed_role_effects.traveler_triggered = true;
    current.fixed_role_effects.traveler_pending = true;
    current.fixed_role_effects.traveler_action_base = current.action_base;
    return 1;
}

fn travelerRewardNode(state: anytype, a: std.mem.Allocator, config: Config, notify: *wire.SyncUpdateResultScNotify) !usize {
    const current = &state.active.?;
    const effects = &current.fixed_role_effects;
    if (!effects.traveler_pending or effects.traveler_action_base == current.action_base) return 0;
    const stage = try @import("GridFightEntertainment.zig").stage(current, &config.battle_config.?);
    if (!std.mem.eql(u8, stage.node_type, "Monster")) return 0;
    var source = wire.UpdateSource.init(a);
    errdefer source.deinit();
    source.source_kind = @enumFromInt(10);
    try source.source_args.append(253601);
    try @import("GridFightRewardDelivery.zig").grant(state, a, config, .{ .role_id = 1315, .role_star = 1 }, &source);
    try notify.sources.append(source);
    effects.traveler_pending = false;
    return 1;
}
