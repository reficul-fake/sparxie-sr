//! Portal candidate rules and rewards from deployed trait activation.
const std = @import("std");
const wire = @import("protocol").client.grid_fight;

pub const Quality = @import("GridFightEffects.zig").Quality;

pub fn rewardTheme(portal_id: ?u32) ?@import("GridFightMonsterWaves.zig").RewardTheme {
    return switch (portal_id orelse return null) {
        105 => .puman,
        119 => .super_puman,
        else => null,
    };
}

fn forcedQuality(portal: ?u32, owned_count: usize, slot: usize) ?Quality {
    return switch (portal orelse return null) {
        110 => .Prismatic,
        111 => .Gold,
        112 => .Silver,
        123 => if (owned_count == 0) .Prismatic else null,
        124 => if (owned_count == 2) .Prismatic else null,
        135 => ([_]Quality{ .Silver, .Gold, .Prismatic })[slot],
        else => null,
    };
}

pub fn changesAugmentOffers(portal: ?u32, owned_count: usize) bool {
    return forcedQuality(portal, owned_count, 0) != null;
}

// The authored +2 belongs to each strategy selection slot, matching the native
// per-slot refresh allowance already used by State and PendingAction.
pub fn rerollLimit(portal: ?u32, base: u32) u32 {
    return base + (if (portal == 135) @as(u32, 2) else 0);
}

pub fn augmentRerollLimit(current: anytype) u32 {
    if (current.initial.test_mode) return current.initial.augment_max_roll_times;
    return rerollLimit(current.selected_portal_id, current.initial.augment_max_roll_times);
}

// Call after Portal selection and at each authored strategy node. Build the
// replacement completely before replacing the saved plan. Its pre-drawn columns
// retain quality on refresh, obey season/chapter/OC/module rules, and exclude
// owned strategies and every previously offered candidate.
// Explicit test choices remain the user's test override.
pub fn prepareAugments(state: anytype, config: anytype) !void {
    const current = &state.active.?;
    if (!current.augment_required or current.initial.test_mode or
        !changesAugmentOffers(current.selected_portal_id, current.augments.items.len)) return;
    const catalog = config.catalog orelse return error.MissingGridFightCatalog;
    var qualities: [3]Quality = undefined;
    for (&qualities, 0..) |*grade, slot| {
        grade.* = forcedQuality(current.selected_portal_id, current.augments.items.len, slot).?;
    }
    const rounds = try catalog.planAugments(std.crypto.random, current.is_over_charge_mode, config.activity_module_id, current.initial.node.chapter_id, qualities, augmentRerollLimit(current), current.augments.items);
    if (state.augment_rounds) |*previous| previous.deinit();
    state.augment_rounds = rounds;
    current.augment_choices = rounds.items[0];
    current.augment_choice_count = current.augment_choices.len;
    current.augment_roll_times = .{ 0, 0, 0 };
}

// The four authored Break tiers are each rewarded once per game. This value
// follows Active snapshots and reflected save fields with no owned storage.
pub const HeroDelay = struct {
    rewarded: bool = false,
    role_id: u32 = 0,
    role_uid: u32 = 0,
    orb_uid: u32 = 0,
    remaining: u32 = 0,
    action_base: ?u32 = null,
    published_uid: u32 = 0,
    published_remaining: u32 = 0,
};

pub const State = struct {
    hero: HeroDelay = .{},
    growth_acquired: bool = false,
    growth_action_base: u32 = 0,
    labor_emblem_id: u32 = 0,
    labor_trait_id: u32 = 0,
    labor_boss_action_base: ?u32 = null,
    silver_wolf_expert_rewarded: bool = false,
    break_tiers_rewarded: u4 = 0,
    hunter_rewarded: bool = false,
    hunter_role_uid: u32 = 0,
    hunter_orb_uid: u32 = 0,
    hunter_remaining: u32 = 0,
    hunter_action_base: ?u32 = null,
    hunter_published_uid: u32 = 0,
    hunter_published_remaining: u32 = 0,
};

// Portal129 EffectParamList=[2]. The frozen battle list contains both front
// and backend roles; do not substitute the current roster or normal avatars.
pub fn onBattleEnd(state: anytype, a: std.mem.Allocator, config: anytype, notify: *wire.SyncUpdateResultScNotify) !usize {
    const current = &state.active.?;
    if (current.selected_portal_id != 129 or current.portal_effects.hunter_rewarded) return 0;
    const snapshot = state.battle orelse return 0;
    if (snapshot.result != null) return 0;
    var battle = try @import("protocol").client.cur_battle.SceneBattleInfo.decode(snapshot.payload, a);
    defer battle.deinit();
    const grid = battle.grid_fight_data orelse return 0;
    var blade = false;
    var kafka = false;
    var silver_wolf = false;
    for (grid.roles.items) |role| {
        const entry = current.role_rules.get(role.role_id) orelse continue;
        switch (entry.avatar_id) {
            1205, 1507 => blade = true,
            1005 => kafka = true,
            1006, 1506 => silver_wolf = true,
            else => {},
        }
    }
    if (!blade or !kafka or !silver_wolf) return 0;
    var source = wire.UpdateSource.init(a);
    errdefer source.deinit();
    source.source_kind = @enumFromInt(11);
    try source.source_args.append(129);
    try state.grantRoleOrOrb(a, config, 1310, 1, &source);
    current.portal_effects.hunter_rewarded = true;
    current.portal_effects.hunter_remaining = 2;
    current.portal_effects.hunter_action_base = current.action_base;
    captureHunterReward(current, &source);
    try publishHunterDelay(current, &source);
    try notify.sources.append(source);
    return 1;
}

fn captureHunterReward(current: anytype, source: *const wire.UpdateSource) void {
    for (source.updates.items) |update| {
        const role: ?wire.RoleInfo = if (update.get_payload(.add_role)) |value| value else update.get_payload(.update_role);
        if (role) |value| {
            if (value.role_id == 1310) current.portal_effects.hunter_role_uid = value.uid;
        }
        if (update.get_payload(.add_orb)) |orb| current.portal_effects.hunter_orb_uid = orb.uid;
    }
}

pub fn onCollectedOrb(current: anytype, uid: u32, source: *wire.UpdateSource) !void {
    if (current.selected_portal_id == 133) {
        const hero = &current.portal_effects.hero;
        if (uid == 0 or uid != hero.orb_uid) return;
        captureHeroReward(current, source);
        hero.orb_uid = 0;
        try publishHeroDelay(current, source);
        return;
    }
    if (uid != current.portal_effects.hunter_orb_uid or uid == 0) return;
    captureHunterReward(current, source);
    current.portal_effects.hunter_orb_uid = 0;
    try publishHunterDelay(current, source);
}

pub fn delayModifier(current: anytype) ?wire.Modifier {
    if (current.selected_portal_id == 133) {
        const hero = current.portal_effects.hero;
        if (!hero.rewarded or hero.role_uid == 0) return null;
        return .{ .uid = 133, .payload = .{ .delayed_role = .{ .role_id = hero.role_id, .role_uid = hero.role_uid, .remaining_nodes = hero.remaining } } };
    }
    const effect = current.portal_effects;
    if (!effect.hunter_rewarded or effect.hunter_role_uid == 0) return null;
    return .{ .uid = 129, .payload = .{ .delayed_role = .{ .role_id = 1310, .role_uid = effect.hunter_role_uid, .remaining_nodes = effect.hunter_remaining } } };
}

fn publishHunterDelay(current: anytype, source: *wire.UpdateSource) !void {
    const modifier = delayModifier(current) orelse return;
    try source.updates.append(.{ .payload = .{ .modifier = modifier } });
    current.portal_effects.hunter_published_uid = current.portal_effects.hunter_role_uid;
    current.portal_effects.hunter_published_remaining = current.portal_effects.hunter_remaining;
}

pub fn synchronizeDelay(state: anytype, a: std.mem.Allocator, notify: *wire.SyncUpdateResultScNotify) !void {
    const current = &state.active.?;
    if (current.selected_portal_id == 133) {
        const hero = current.portal_effects.hero;
        if (hero.role_uid == 0 or (hero.published_uid == hero.role_uid and hero.published_remaining == hero.remaining)) return;
        var source = wire.UpdateSource.init(a);
        errdefer source.deinit();
        source.source_kind = @enumFromInt(11);
        try source.source_args.append(133);
        try publishHeroDelay(current, &source);
        try notify.sources.append(source);
        return;
    }
    const effect = current.portal_effects;
    if (effect.hunter_role_uid == 0 or (effect.hunter_published_uid == effect.hunter_role_uid and effect.hunter_published_remaining == effect.hunter_remaining)) return;
    var source = wire.UpdateSource.init(a);
    errdefer source.deinit();
    source.source_kind = @enumFromInt(11);
    try source.source_args.append(129);
    try publishHunterDelay(current, &source);
    try notify.sources.append(source);
}

pub fn onNodeStart(state: anytype, a: std.mem.Allocator, notify: *wire.SyncUpdateResultScNotify) !usize {
    const current = &state.active.?;
    if (current.selected_portal_id == 133) {
        const hero = &current.portal_effects.hero;
        if (!hero.rewarded or hero.remaining == 0 or hero.action_base == current.action_base) return 0;
        hero.action_base = current.action_base;
        hero.remaining -= 1;
        try synchronizeDelay(state, a, notify);
        return 1;
    }
    const effect = &current.portal_effects;
    if (!effect.hunter_rewarded or effect.hunter_remaining == 0 or effect.hunter_action_base == current.action_base) return 0;
    effect.hunter_action_base = current.action_base;
    effect.hunter_remaining -= 1;
    try synchronizeDelay(state, a, notify);
    return 1;
}

pub fn recordMerge(current: anytype, step: anytype) void {
    if (current.selected_portal_id == 133) {
        const hero = &current.portal_effects.hero;
        for (step.inputs) |role| {
            if (role.uid != hero.role_uid or hero.role_uid == 0) continue;
            hero.role_uid = step.survivor.uid;
            hero.role_id = step.survivor.role_id;
            return;
        }
        return;
    }
    if (current.portal_effects.hunter_role_uid == 0) return;
    for (step.inputs) |role| {
        if (role.uid == current.portal_effects.hunter_role_uid) {
            current.portal_effects.hunter_role_uid = step.survivor.uid;
            return;
        }
    }
}

pub fn deploymentDelayed(current: anytype, uid: u32) bool {
    if (current.selected_portal_id == 133) {
        const hero = current.portal_effects.hero;
        return uid != 0 and hero.remaining != 0 and hero.role_uid == uid;
    }
    return current.portal_effects.hunter_remaining != 0 and current.portal_effects.hunter_role_uid == uid and uid != 0;
}

fn laborRole(current: anytype, config: anytype, base: @import("GridFightShop.zig").Role, trait_id: u32) ?@import("GridFightShop.zig").Role {
    const shop = &config.shop.?;
    const role = shop.resolveRoleOptions(base, @import("GridFightRoleStages.zig").currentJingYuanRoleId(current), current.role_options) orelse return null;
    if (std.mem.indexOfScalar(u32, role.traits, trait_id) == null or
        !shop.eligible(role, config.activity_module_id, current.unlocked_experts.items) or
        shop.isBanned(base.role_id, config.activity_module_id)) return null;
    return role;
}

// Portal118's singular UI rewards are one Emblem and one1-star role per Boss.
// Uniform eligible Emblems/roles are simulator policy; hidden params6/8/25
// are not interpreted as quantities or a recovered cost schedule.
pub fn onAcquire(state: anytype, a: std.mem.Allocator, config: anytype, id: u32, notify: *wire.SyncUpdateResultScNotify) !usize {
    if (id == 133) return acquireHero(state, a, config, notify);
    const current = if (state.active) |*value| value else return error.MissingGridFightSession;
    if (id != 118 or current.portal_effects.labor_emblem_id != 0) return 0;
    const shop = config.shop orelse return error.MissingGridFightShop;
    var emblem_id: u32 = 0;
    var trait_id: u32 = 0;
    var count: usize = 0;
    for (current.equipment_rules.equipment_rows.value) |item| {
        if (!std.mem.eql(u8, item.EquipCategory, "Emblem") or item.EquipFuncParamList.len != 1) continue;
        const has_role = for (shop.roles.items) |base| {
            if (laborRole(current, config, base, item.EquipFuncParamList[0]) != null) break true;
        } else false;
        if (!has_role) continue;
        count += 1;
        if (std.crypto.random.uintLessThan(usize, count) == 0) {
            emblem_id = item.ID;
            trait_id = item.EquipFuncParamList[0];
        }
    }
    if (emblem_id == 0) return error.MissingGridFightEquipmentPool;
    var source = wire.UpdateSource.init(a);
    errdefer source.deinit();
    source.source_kind = @enumFromInt(11);
    try source.source_args.append(118);
    try state.applyGrant(a, config, .{ .item_id = emblem_id }, &source);
    current.portal_effects.labor_emblem_id = emblem_id;
    current.portal_effects.labor_trait_id = trait_id;
    try notify.sources.append(source);
    return 1;
}

// Call in the existing accepted-node transaction. Boss supply and subsequent
// preparation share action_base, so neither refresh nor repeat entry repays it.
pub fn onBossNodeStart(state: anytype, a: std.mem.Allocator, config: anytype, notify: *wire.SyncUpdateResultScNotify) !usize {
    const current = if (state.active) |*value| value else return error.MissingGridFightSession;
    const effect = &current.portal_effects;
    if (current.selected_portal_id != 118 or effect.labor_trait_id == 0 or effect.labor_boss_action_base == current.action_base) return 0;
    const node = current.initial.node;
    const stage = try config.battle_config.?.stage(node.route_id, node.chapter_id, node.section_id);
    if (!stage.is_boss) return 0;
    const shop = config.shop orelse return error.MissingGridFightShop;
    var selected: u32 = 0;
    var count: usize = 0;
    for (shop.roles.items) |base| {
        const role = laborRole(current, config, base, effect.labor_trait_id) orelse continue;
        count += 1;
        if (std.crypto.random.uintLessThan(usize, count) == 0) selected = role.role_id;
    }
    if (selected == 0) return error.MissingGridFightRewardRole;
    var source = wire.UpdateSource.init(a);
    errdefer source.deinit();
    source.source_kind = @enumFromInt(11);
    try source.source_args.append(118);
    try state.grantRoleOrOrb(a, config, selected, 1, &source);
    effect.labor_boss_action_base = current.action_base;
    try notify.sources.append(source);
    return 1;
}

// Run at the start of preparation synchronization, after ordinary role grants
// and merges. All three SilverWolf999 cost identities qualify; expert1006 does
// not. The paid marker and expert membership follow the normal reflected save.
pub fn synchronizeExpert(state: anytype, a: std.mem.Allocator, config: anytype, notify: *wire.SyncUpdateResultScNotify) !usize {
    const current = if (state.active) |*value| value else return error.MissingGridFightSession;
    if (current.selected_portal_id != 143 or current.portal_effects.silver_wolf_expert_rewarded) return 0;
    const obtained = for (current.roles[0..current.role_count]) |role| {
        if (role.role_id >= 15061 and role.role_id <= 15063) break true;
    } else false;
    if (!obtained) return 0;
    var source = wire.UpdateSource.init(a);
    errdefer source.deinit();
    source.source_kind = @enumFromInt(11);
    try source.source_args.append(143);
    if (std.mem.indexOfScalar(u32, current.unlocked_experts.items, 1006) == null) try current.unlocked_experts.append(1006);
    try state.grantRoleOrOrb(a, config, 1006, 1, &source);
    current.portal_effects.silver_wolf_expert_rewarded = true;
    try notify.sources.append(source);
    return 1;
}

// Portal133: authored19 later nodes. The current acquisition node is excluded;
// taking a fixed-role Orb later retains its original elapsed countdown.
fn acquireHero(state: anytype, a: std.mem.Allocator, config: anytype, notify: *wire.SyncUpdateResultScNotify) !usize {
    const current = &state.active.?;
    if (current.portal_effects.hero.rewarded) return 0;
    const id = try config.shop.?.chooseRoleWithOptions(std.crypto.random, 5, config.activity_module_id, current.unlocked_experts.items, @import("GridFightRoleStages.zig").currentJingYuanRoleId(current), current.role_options);
    var source = wire.UpdateSource.init(a);
    errdefer source.deinit();
    source.source_kind = @enumFromInt(11);
    try source.source_args.append(133);
    try state.grantRoleOrOrb(a, config, id, 2, &source);
    current.portal_effects.hero = .{ .rewarded = true, .role_id = id, .remaining = 19, .action_base = current.action_base };
    captureHeroReward(current, &source);
    try publishHeroDelay(current, &source);
    try notify.sources.append(source);
    return 1;
}

fn captureHeroReward(current: anytype, source: *const wire.UpdateSource) void {
    const hero = &current.portal_effects.hero;
    for (source.updates.items) |update| {
        const role: ?wire.RoleInfo = if (update.get_payload(.add_role)) |value| value else update.get_payload(.update_role);
        if (role) |value| {
            if (value.role_id == hero.role_id) hero.role_uid = value.uid;
        }
        if (update.get_payload(.add_orb)) |orb| hero.orb_uid = orb.uid;
    }
}

fn publishHeroDelay(current: anytype, source: *wire.UpdateSource) !void {
    const modifier = delayModifier(current) orelse return;
    try source.updates.append(.{ .payload = .{ .modifier = modifier } });
    current.portal_effects.hero.published_uid = current.portal_effects.hero.role_uid;
    current.portal_effects.hero.published_remaining = current.portal_effects.hero.remaining;
}

// Same first-result transaction as the existing perfect-clear payouts. Only a
// real100% victory accelerates the lock; later-node countdown remains separate.
pub fn onPerfect(state: anytype, a: std.mem.Allocator, notify: *wire.SyncUpdateResultScNotify) !void {
    const current = &state.active.?;
    const battle = state.battle orelse return;
    if (current.selected_portal_id != 133 or battle.result != null or current.portal_effects.hero.remaining == 0) return;
    current.portal_effects.hero.remaining -= 1;
    try synchronizeDelay(state, a, notify);
}
