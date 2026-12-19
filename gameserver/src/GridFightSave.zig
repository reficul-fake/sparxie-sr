//! Owned local single-player save. No allocator/config pointers are serialized.
const std = @import("std");
const State = @import("GridFightState.zig");
const Config = @import("GridFightConfig.zig");
const Formation = @import("GridFightFormation.zig");
const Reward = @import("GridFightRewards.zig");
const GlobalValues = @import("GridFightGlobalValues.zig");
const TraitBonusState = @import("GridFightTraitBonusState.zig");

// Scalars follow Active's fields so adding normal state does not silently omit it.
fn scalarType() type {
    @setEvalBranchQuota(10_000);
    comptime var fields: []const std.builtin.Type.StructField = &.{};
    for (std.meta.fields(State.Active)) |f| {
        const omit = comptime blk: {
            for ([_][]const u8{ "role_rules", "property_rules", "equipment_rules", "effect_rules", "roles", "forges", "equipment", "orbs", "augments", "forge_choices", "extra_augment_choices", "unlocked_experts", "once_effects", "affix_plan", "consumables", "global_values", "trait_bonus_counters", "trait_bonus_plans", "battle_trait_rules", "equipment_tracking", "tracked_traits" }) |name| if (std.mem.eql(u8, f.name, name)) break :blk true;
            break :blk false;
        };
        if (!omit) fields = fields ++ .{f};
    }
    return @Type(.{ .@"struct" = .{ .layout = .auto, .fields = fields, .decls = &.{}, .is_tuple = false } });
}
const Scalars = scalarType();
const Orb = struct { uid: u32, orb_id: u32, grants: []const Reward.Grant, moonbox_trait_reward: bool = false };
const Active = struct {
    scalar: Scalars,
    damage_history: []const @import("GridFightDamageHistory.zig").Entry = &.{},
    roles: []const State.Role,
    forges: []const @import("GridFightForge.zig").Box,
    equipment: []const State.Equipment,
    consumables: []const @import("protocol").client.grid_fight.ConsumableInfo,
    augments: []const u32,
    forge_choices: []const State.ForgeChoice = &.{},
    extra_augment_choices: []const State.ExtraAugmentChoice = &.{},
    unlocked_experts: []const u32 = &.{},
    once_effects: []const Config.Effects.OnceEffect = &.{},
    global_values: []const GlobalValues.Entry = &.{},
    trait_bonus_counters: []const @import("GridFightTraitBonusState.zig").Entry = &.{},
    trait_bonus_plans: []const TraitBonusState.Plan = &.{},
    affixes: []const u32,
    equipment_tracks: []const @import("GridFightEquipTracking.zig").Entry = &.{},
    tracked_traits: []const u32 = &.{},
    orbs: []const Orb,
};
const Battle = struct { payload: []const u8, battle_id: u32, stage_id: u32, result: ?i32, result_notice: ?[]const u8 = null, node_advanced: bool = false };
const Document = struct {
    version: u32 = 1,
    season_id: u32,
    next_session_uid: u32,
    next_battle_id: u32,
    season_exp: u32,
    weekly_score: u32,
    talent_coin: u32,
    previous_first_chapter_cleared: bool = false,
    reincarnator_equipment: ?@import("GridFightReincarnator.zig").EquipmentSet = null,
    active: ?Active,
    battle: ?Battle,
    portal_rounds: ?[]const [3]u32,
    augment_qualities: ?[]const Config.Catalog.NodeQuality = null,
    augment_rounds: ?[]const [3]u32,
    formations: [Formation.slot_count]?Formation.Entry,
    applied_slot: u32,
};
pub fn encode(a: std.mem.Allocator, state: *const State, formations: *const Formation, config: Config) ![]u8 {
    var arena = std.heap.ArenaAllocator.init(a);
    defer arena.deinit();
    const temp = arena.allocator();
    var doc = Document{
        .season_id = config.season_id,
        .next_session_uid = state.next_session_uid,
        .next_battle_id = state.next_battle_id,
        .season_exp = state.season_exp,
        .weekly_score = state.weekly_score,
        .talent_coin = state.talent_coin,
        .previous_first_chapter_cleared = state.previous_first_chapter_cleared,
        .reincarnator_equipment = state.reincarnator_equipment,
        .active = null,
        .battle = null,
        .portal_rounds = if (state.portal_rounds) |rounds| rounds.items else null,
        .augment_qualities = if (state.augment_qualities) |plan| plan.items else null,
        .augment_rounds = if (state.augment_rounds) |rounds| rounds.items else null,
        .formations = formations.slots,
        .applied_slot = formations.applied_slot,
    };
    if (state.active) |current| {
        var scalar: Scalars = undefined;
        inline for (std.meta.fields(Scalars)) |f| @field(scalar, f.name) = @field(current, f.name);
        const orbs = try temp.alloc(Orb, current.orbs.items.len);
        for (current.orbs.items, orbs) |orb, *saved| {
            const extra: []const Reward.Grant = if (orb.reward.extra) |values| values.items else &.{};
            const grants = try temp.alloc(Reward.Grant, extra.len + 1);
            grants[0] = orb.reward.first();
            @memcpy(grants[1..], extra);
            saved.* = .{ .uid = orb.uid, .orb_id = orb.reward.orb_id, .grants = grants, .moonbox_trait_reward = orb.moonbox_trait_reward };
        }
        doc.active = .{
            .scalar = scalar,
            .damage_history = state.damage_history.entries.items,
            .equipment_tracks = current.equipment_tracking.entries.items,
            .tracked_traits = current.tracked_traits.items,
            .roles = current.roles[0..current.role_count],
            .forges = current.forges[0..current.forge_count],
            .equipment = current.equipment.items,
            .consumables = current.consumables.items,
            .augments = current.augments.items,
            .forge_choices = current.forge_choices.items,
            .extra_augment_choices = current.extra_augment_choices.items,
            .unlocked_experts = current.unlocked_experts.items,
            .once_effects = current.once_effects.items,
            .global_values = current.global_values.items,
            .trait_bonus_counters = current.trait_bonus_counters.items,
            .trait_bonus_plans = current.trait_bonus_plans.items,
            .affixes = current.affix_plan.ids[0..current.affix_plan.count],
            .orbs = orbs,
        };
    }
    if (state.battle) |battle| doc.battle = .{ .payload = battle.payload, .battle_id = battle.battle_id, .stage_id = battle.stage_id, .result = battle.result, .result_notice = battle.result_notice, .node_advanced = battle.node_advanced };
    // Protobuf snapshots and formation data contain arbitrary bytes.
    return std.json.stringifyAlloc(a, doc, .{ .emit_strings_as_arrays = true });
}
pub fn decode(a: std.mem.Allocator, bytes: []const u8, state: *State, formations: *Formation, config: Config) !void {
    const parsed = try std.json.parseFromSlice(Document, a, bytes, .{ .ignore_unknown_fields = true });
    defer parsed.deinit();
    const doc = parsed.value;
    if (doc.version != 1 or doc.season_id != config.season_id) return error.IncompatibleGridFightSave;
    var restored = State{};
    errdefer restored.deinit();
    var presets = Formation{};
    errdefer presets.deinit();
    restored.next_session_uid = doc.next_session_uid;
    restored.next_battle_id = doc.next_battle_id;
    restored.season_exp = doc.season_exp;
    restored.weekly_score = doc.weekly_score;
    restored.talent_coin = doc.talent_coin;
    restored.previous_first_chapter_cleared = doc.previous_first_chapter_cleared;
    restored.reincarnator_equipment = doc.reincarnator_equipment;
    if (doc.active) |saved| {
        var current: State.Active = undefined;
        inline for (std.meta.fields(Scalars)) |f| @field(current, f.name) = @field(saved.scalar, f.name);
        if (current.reincarnator_equipment == null) current.reincarnator_equipment = doc.reincarnator_equipment orelse config.reincarnator_preset;
        current.talents = @import("GridFightTalentEffects.zig").rules(config, current.is_over_charge_mode);
        current.role_rules = config.role_rules.?;
        current.equipment_rules = config.equipment_rules.?;
        current.effect_rules = config.effects;
        current.battle_trait_rules = config.battle_traits.?;
        current.property_rules = @import("GridFightProperties.zig").rulesFromConfig(config);
        try @import("GridFightElation.zig").initialize(&current.elation_state, &current.battle_trait_rules, std.crypto.random);
        // Trash equipment never grants permanent cumulative trait properties.
        current.elation_state.additional_properties = .{0} ** 6;
        if (current.encounter.active) {
            // Give old choices a stable roll until the upgraded save is written.
            var prng = std.Random.DefaultPrng.init(@as(u64, current.session_uid) << 32 | current.action_base);
            for (&current.encounter.choices) |*choice| {
                if (choice.rewards.count == 0) choice.rewards = try config.encounters.?.rollRewards(a, &config.rewards.?, prng.random(), choice.quality, saved.augments);
            }
        }
        const node = current.initial.node;
        const stage = try @import("GridFightEntertainment.zig").stage(&current, &config.battle_config.?);
        if (current.boss_waves == null) current.boss_waves = try State.generateBossWaves(config, current.season_id, node);
        if (stage.is_boss) if (current.monster_waves) |plan| {
            current.boss_waves.?[node.chapter_id - 1] = plan;
        };
        for (&current.boss_waves.?) |*plan| plan.normalizeBoss();
        if (stage.is_boss) {
            current.monster_waves = current.boss_waves.?[node.chapter_id - 1];
        } else if (std.mem.eql(u8, stage.node_type, "CampMonster") and (doc.battle == null or doc.battle.?.node_advanced)) {
            if (current.monster_waves) |*plan| {
                var prng = std.Random.DefaultPrng.init(@as(u64, current.session_uid) << 32 | current.action_base);
                try config.monster_waves.?.normalizeOrdinary(plan, prng.random());
            }
        }
        current.interest_limit = config.progression.?.interestLimit(current.is_over_charge_mode);
        current.orbs = std.ArrayList(State.Orb).init(a);
        current.augments = std.ArrayList(u32).init(a);
        current.forge_choices = std.ArrayList(State.ForgeChoice).init(a);
        current.extra_augment_choices = std.ArrayList(State.ExtraAugmentChoice).init(a);
        current.unlocked_experts = std.ArrayList(u32).init(a);
        current.once_effects = std.ArrayList(Config.Effects.OnceEffect).init(a);
        current.global_values = std.ArrayList(GlobalValues.Entry).init(a);
        current.trait_bonus_counters = std.ArrayList(TraitBonusState.Entry).init(a);
        current.trait_bonus_plans = std.ArrayList(TraitBonusState.Plan).init(a);
        current.equipment = std.ArrayList(State.Equipment).init(a);
        current.consumables = std.ArrayList(@import("protocol").client.grid_fight.ConsumableInfo).init(a);
        current.affix_plan = .{};
        if (saved.roles.len > current.roles.len or saved.forges.len > current.forges.len or saved.affixes.len > current.affix_plan.ids.len) return error.IncompatibleGridFightSave;
        @memcpy(current.roles[0..saved.roles.len], saved.roles);
        @memcpy(current.forges[0..saved.forges.len], saved.forges);
        @memcpy(current.affix_plan.ids[0..saved.affixes.len], saved.affixes);
        current.affix_plan.count = @intCast(saved.affixes.len);
        current.equipment_tracking = .{};
        current.tracked_traits = .{};
        restored.active = current;
        try restored.damage_history.restore(a, saved.damage_history);
        restored.active.?.equipment_tracking = try @import("GridFightEquipTracking.zig").restore(a, saved.equipment_tracks);
        try restored.active.?.tracked_traits.appendSlice(a, saved.tracked_traits);
        try restored.active.?.augments.appendSlice(saved.augments);
        try restored.active.?.forge_choices.appendSlice(saved.forge_choices);
        try restored.active.?.extra_augment_choices.appendSlice(saved.extra_augment_choices);
        try restored.active.?.unlocked_experts.appendSlice(saved.unlocked_experts);
        try restored.active.?.once_effects.appendSlice(saved.once_effects);
        // Newly configured delayed rules may not exist in an older save.
        // Start their missing anchor here; never back-pay unknown prior nodes.
        if (config.effects) |effects| for (effects.rules.items) |rule| {
            if (rule.delay_nodes == null) continue;
            const owned = if (rule.source == .portal)
                restored.active.?.selected_portal_id == rule.id
            else
                std.mem.indexOfScalar(u32, restored.active.?.augments.items, rule.id) != null;
            if (owned) try Config.Effects.scheduleDelayed(&restored.active.?, rule);
        };

        restored.active.?.global_values = try GlobalValues.clone(a, saved.global_values);
        try restored.active.?.trait_bonus_counters.appendSlice(saved.trait_bonus_counters);
        restored.active.?.trait_bonus_plans = try TraitBonusState.clonePlans(a, saved.trait_bonus_plans);
        const existing_plan_count = restored.active.?.trait_bonus_plans.items.len;
        try TraitBonusState.ensurePlans(a, &restored.active.?.trait_bonus_plans, &restored.active.?.battle_trait_rules, &config.rewards.?);
        // Older saves have counters but no payout ledger. Treat already reached
        // milestones as settled; upgrading must not replay their old rewards.
        for (restored.active.?.trait_bonus_plans.items[existing_plan_count..]) |*plan| {
            if (plan.threshold > TraitBonusState.counter(saved.trait_bonus_counters, plan.trait_id, plan.effect_id)) continue;
            plan.claimed = true;
            plan.delivered_orbs = @intCast(plan.orb_ids.len);
        }
        try restored.active.?.equipment.appendSlice(saved.equipment);
        try restored.active.?.consumables.appendSlice(saved.consumables);
        for (saved.orbs) |orb| {
            if (orb.grants.len == 0) return error.IncompatibleGridFightSave;
            const first = orb.grants[0];
            var reward = Reward.Reward{ .orb_id = orb.orb_id, .gold = first.gold, .role_id = first.role_id, .role_star = first.role_star, .item_id = first.item_id, .experience = first.experience, .refreshes = first.refreshes, .spawn_orb_id = first.spawn_orb_id, .cyrene_poem_id = first.cyrene_poem_id, .role_equipment = first.role_equipment };
            errdefer reward.deinit();
            if (orb.grants.len > 1) {
                reward.extra = std.ArrayList(Reward.Grant).init(a);
                try reward.extra.?.appendSlice(orb.grants[1..]);
            }
            try restored.active.?.orbs.append(.{ .uid = orb.uid, .reward = reward, .moonbox_trait_reward = orb.moonbox_trait_reward });
        }
    }
    if (doc.battle) |battle| {
        var snapshot = State.BattleSnapshot{ .allocator = a, .payload = try a.dupe(u8, battle.payload), .battle_id = battle.battle_id, .stage_id = battle.stage_id, .result = battle.result, .node_advanced = battle.node_advanced };
        errdefer snapshot.deinit();
        if (battle.result_notice) |notice| snapshot.result_notice = try a.dupe(u8, notice);
        restored.battle = snapshot;
    }
    if (doc.portal_rounds) |rounds| {
        restored.portal_rounds = std.ArrayList([3]u32).init(a);
        try restored.portal_rounds.?.appendSlice(rounds);
    }
    if (doc.augment_rounds) |rounds| {
        restored.augment_rounds = std.ArrayList([3]u32).init(a);
        try restored.augment_rounds.?.appendSlice(rounds);
    }
    if (restored.active) |*current| {
        if (doc.augment_qualities) |plan| {
            restored.augment_qualities = std.ArrayList(Config.Catalog.NodeQuality).init(a);
            try restored.augment_qualities.?.appendSlice(plan);
        } else {
            // Existing runs keep the current offers and their remaining refreshes.
            const catalog = config.catalog orelse return error.MissingGridFightCatalog;
            restored.augment_qualities = try catalog.planQualities(a, std.crypto.random, current.is_over_charge_mode, config.activity_module_id, current.initial.node.route_id, config.effects);
        }
    }
    for (doc.formations) |entry| if (entry) |value| {
        _ = try presets.save(a, value);
    };
    presets.applied_slot = doc.applied_slot;
    if (restored.active != null) {
        // Older saves may own the strategy without the new scalar stage.
        // Restore and normalize before the first full preparation snapshot.
        var updates = @import("protocol").client.grid_fight.UpdateSource.init(a);
        defer updates.deinit();
        if (std.mem.indexOfScalar(u32, restored.active.?.augments.items, 211301) != null) {
            // Upgrade an already-owned partial strategy without paying its box again.
            try @import("GridFightElation.zig").onAugmentAcquired(&restored, a, config, &updates);
        }
        if (try @import("GridFightRoleStages.zig").afterRoleChanges(&restored, a, config, &updates)) {
            const current = &restored.active.?;
            current.shop_weights = try config.shop.?.configuredWeights(current.level, @import("GridFightEconomyEffects.zig").shopOptions(current, config.activity_module_id, false));
        }
    }
    if (restored.active != null) {
        var equipment_updates = @import("protocol").client.grid_fight.SyncUpdateResultScNotify.init(a);
        defer equipment_updates.deinit();
        _ = try @import("GridFightRoleSwitch.zig").synchronize(&restored, a, config, &equipment_updates);
        _ = try @import("GridFightWeakening.zig").synchronize(&restored, a, config, &equipment_updates);
        _ = try @import("GridFightEnhance.zig").synchronize(&restored, a, config, &equipment_updates);
        _ = try @import("GridFightFatePray.zig").synchronize(&restored, a, config, &equipment_updates);
        try @import("GridFightPartner.zig").refresh(&restored, a, config.activity_module_id);
        _ = try @import("GridFightElation.zig").synchronizeEquipment(&restored, a, config.activity_module_id, &equipment_updates);
        try @import("GridFightCoreRole.zig").refresh(&restored, a, config.activity_module_id);
        try @import("GridFightHunter.zig").refresh(&restored, a, config.activity_module_id);
    }
    state.deinit();
    formations.deinit();
    state.* = restored;
    formations.* = presets;
}
pub fn save(path: []const u8, a: std.mem.Allocator, state: *const State, formations: *const Formation, config: Config) !void {
    const bytes = try encode(a, state, formations, config);
    defer a.free(bytes);
    var file = try std.fs.cwd().atomicFile(path, .{});
    defer file.deinit();
    try file.file.writeAll(bytes);
    try file.finish();
}
pub fn load(path: []const u8, a: std.mem.Allocator, state: *State, formations: *Formation, config: Config) !void {
    const bytes = std.fs.cwd().readFileAlloc(a, path, 32 * 1024 * 1024) catch |err| switch (err) {
        error.FileNotFound => return,
        else => return err,
    };
    defer a.free(bytes);
    try decode(a, bytes, state, formations, config);
}
