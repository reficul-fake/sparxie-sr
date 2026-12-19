//! User-authorized Moonbox simulation: Moon tier selects the ordinary shop
//! level's cost weights; the extra one-star role belongs to Night Demi-gods.
//! The original strategy asset is absent from the current Persistent DesignV.
const std = @import("std");
const wire = @import("protocol").client.grid_fight;
const Shop = @import("GridFightShop.zig");
const BattleTraits = @import("GridFightBattleTraits.zig");
const Counters = @import("GridFightTraitBonusState.zig");
const RoleStages = @import("GridFightRoleStages.zig");

pub const augment_id: u32 = 252501;
pub const trait_id: u32 = 1012;
pub const effect_id: u32 = 10121;

/// Apply the strategy to the perfect-clear award only. Ownership is frozen
/// with the entry roster, independently of the subsequent orb pickup.
pub fn perfectBonus(config: anytype, entered: *const @import("protocol").client.grid_fight_battle.GridFightInfo) f64 {
    const bindings = config.combat_bindings orelse return 0;
    for (entered.augments.items) |augment| {
        if (augment.augment_id != augment_id) continue;
        const rule = bindings.rules.getPtr(augment_id) orelse return 0;
        return rule.values[0];
    }
    return 0;
}

/// Mark the actual issued Orb UID, including issuance before acquiring Moonbox.
/// Persist Orb.moonbox_trait_reward; never infer this source from Orb color/ID.
pub fn isNightTraitReward(source_trait: u32, source_effect: u32) bool {
    return source_trait == trait_id and source_effect == effect_id;
}

/// Native UI CurBonusLevel = CurBonusIndex + 2 (0xD202AC0). No crossed
/// milestone has index -1 and displays level 1; crossing the nine authored
/// Bonus thresholds yields levels 2..10. Counter is cumulative essence, not
/// a shop level. Count distinct Bonus milestones, independent of payout state.
pub fn moonLevel(rules: *const BattleTraits, essence: u32) u32 {
    var level: u32 = 1;
    const rows = rules.bonusRows();
    for (rows, 0..) |row, index| {
        if (row.ID != effect_id or !std.mem.eql(u8, row.BonusType, "Bonus") or row.BonusThreshold > essence) continue;
        const duplicate = for (rows[0..index]) |prior| {
            if (prior.ID == effect_id and std.mem.eql(u8, prior.BonusType, "Bonus") and prior.BonusThreshold == row.BonusThreshold) break true;
        } else false;
        if (!duplicate) level += 1;
    }
    return level;
}

fn eligibleNightRole(current: anytype, config: anytype, shop: *const Shop, base: Shop.Role) ?Shop.Role {
    const role = shop.resolveRoleOptions(base, RoleStages.currentJingYuanRoleId(current), current.role_options) orelse return null;
    if (!shop.eligible(role, config.activity_module_id, current.unlocked_experts.items)) return null;
    if (base.role_id != role.role_id and shop.isBanned(base.role_id, config.activity_module_id)) return null;
    if (std.mem.indexOfScalar(u32, role.traits, trait_id) == null) return null;
    return role;
}

/// Costs retain the authored shop weights. Missing eligible costs contribute
/// no tickets; available costs keep their original relative weights. Identity
/// selection within the chosen Night cost is uniform, like ordinary rewards.
pub fn chooseRole(current: anytype, config: anytype, random: std.Random) !u32 {
    const shop = &(config.shop orelse return error.MissingGridFightShop);
    const essence = Counters.counter(current.trait_bonus_counters.items, trait_id, effect_id);
    const weights = try shop.weights(moonLevel(&current.battle_trait_rules, essence));
    var available = [_]bool{false} ** 5;
    for (shop.roles.items) |base| {
        const role = eligibleNightRole(current, config, shop, base) orelse continue;
        available[role.rarity - 1] = true;
    }
    var total: u64 = 0;
    for (weights, available) |weight, present| {
        if (present) total += weight;
    }
    if (total == 0) return error.MissingGridFightShopCandidates;
    var ticket = random.uintLessThan(u64, total);
    const cost: u32 = selected: {
        for (weights, available, 1..) |weight, present, rarity| {
            if (!present) continue;
            if (ticket < weight) break :selected @intCast(rarity);
            ticket -= weight;
        }
        unreachable;
    };
    var chosen: ?u32 = null;
    var seen: usize = 0;
    for (shop.roles.items) |base| {
        const role = eligibleNightRole(current, config, shop, base) orelse continue;
        if (role.rarity != cost) continue;
        seen += 1;
        if (random.uintLessThan(usize, seen) == 0) chosen = role.role_id;
    }
    return chosen orelse error.MissingGridFightShopCandidates;
}

/// Call only after collectOrb returned a newly completed pickup, under the
/// service's existing full-batch rollback. The bool must be read from the
/// exact requested Orb UID before collectOrb removes it. Additional role Orbs
/// stay unmarked, so picking up an overflow role cannot recurse into Moonbox.
pub fn onCollected(state: anytype, a: std.mem.Allocator, config: anytype, night_trait_reward: bool, random: std.Random, notify: *wire.SyncUpdateResultScNotify) !usize {
    if (!night_trait_reward) return 0;
    const current = if (state.active) |*value| value else return error.MissingGridFightSession;
    if (std.mem.indexOfScalar(u32, current.augments.items, augment_id) == null) return 0;
    const role_id = try chooseRole(current, config, random);
    var source = wire.UpdateSource.init(a);
    errdefer source.deinit();
    source.source_kind = @enumFromInt(10);
    try source.source_args.append(augment_id);
    try state.grantRoleOrOrb(a, config, role_id, 1, &source);
    try notify.sources.append(source);
    return 1;
}
