const std = @import("std");
const wire = @import("protocol").client.grid_fight;
const Config = @import("GridFightConfig.zig");
const Bootstrap = @import("GridFightBootstrap.zig");
const Rewards = @import("GridFightRewards.zig");
const Forge = @import("GridFightForge.zig");
const RoleChoices = @import("GridFightRoleChoices.zig");
const RoleStages = @import("GridFightRoleStages.zig");
const PreparationModifiers = @import("GridFightPreparationModifiers.zig");
const EquipmentEffects = @import("GridFightEquipmentEffects.zig");
const NodeEffects = @import("GridFightNodeEffects.zig");
const PairedRoleEffects = @import("GridFightPairedRoleEffects.zig");
const AffixEffects = @import("GridFightAffixEffects.zig");
const EconomyEffects = @import("GridFightEconomyEffects.zig");
const ShopFeedback = @import("GridFightShopFeedback.zig");
const TemporaryEffects = @import("GridFightTemporaryEffects.zig");
const LevelEffects = @import("GridFightLevelEffects.zig");
const FixedRoleEffects = @import("GridFightFixedRoleEffects.zig");
const ChapterShopEffects = @import("GridFightChapterShopEffects.zig");
const BenchEffects = @import("GridFightBenchEffects.zig");
const BasicChoiceEffects = @import("GridFightBasicChoiceEffects.zig");
const PrankEffects = @import("GridFightPrankEffects.zig");
const BattleSkipEffects = @import("GridFightBattleSkipEffects.zig");
const PortalEffects = @import("GridFightPortalEffects.zig");
const GlobalValues = @import("GridFightGlobalValues.zig");
const TraitBonusState = @import("GridFightTraitBonusState.zig");
const AugmentChoices = @import("GridFightAugmentChoices.zig");
pub const ExtraAugmentChoice = AugmentChoices.Choice;
pub const ForgeChoice = RoleChoices.Choice;
const RoleMerge = @import("GridFightRoleMerge.zig");
pub const Role = Active.Role;
pub const Npc = Active.Npc;
pub const Orb = Active.Orb;
pub const Equipment = Active.Equipment;
const Self = @This();

pub const Active = @import("GridFightRun.zig");
active: ?Active = null,
// Derived preparation display cache; omitted from saves and Active snapshots.
preparation_properties: @import("GridFightProperties.zig").Projection = .{},
next_session_uid: u32 = 1,
next_battle_id: u32 = 1,
season_exp: u32 = 0,
weekly_score: u32 = 0,
talent_coin: u32 = 0,
previous_first_chapter_cleared: bool = false,
reincarnator_equipment: ?@import("GridFightReincarnator.zig").EquipmentSet = null,
battle: ?BattleSnapshot = null,
damage_history: @import("GridFightDamageHistory.zig") = .{},
portal_rounds: ?std.ArrayList([3]u32) = null,
augment_qualities: ?std.ArrayList(Config.Catalog.NodeQuality) = null,
augment_rounds: ?std.ArrayList([3]u32) = null,

pub fn deinit(self: *Self) void {
    self.clearBattle();
    if (self.active) |*run| self.damage_history.deinit(run.augments.allocator);
    if (self.portal_rounds) |*rounds| rounds.deinit();
    self.portal_rounds = null;
    if (self.augment_qualities) |*plan| plan.deinit();
    self.augment_qualities = null;
    if (self.augment_rounds) |*rounds| rounds.deinit();
    self.augment_rounds = null;
    discardActive(&self.active);
    self.preparation_properties = .{};
}

// A rollback snapshot owns its runtime lists independently of the live run.
pub fn snapshotActive(self: *const Self) !?Active {
    return if (self.active) |*current| try current.clone() else null;
}

pub fn discardActive(active: *?Active) void {
    if (active.*) |*current| current.deinit();
    active.* = null;
}

pub fn restoreActive(self: *Self, saved: *?Active) void {
    discardActive(&self.active);
    self.active = saved.*;
    saved.* = null;
}

pub fn snapshotAugmentRounds(self: *const Self) !?std.ArrayList([3]u32) {
    return if (self.augment_rounds) |rounds| try rounds.clone() else null;
}

pub fn restoreAugmentRounds(self: *Self, previous: *?std.ArrayList([3]u32)) void {
    if (self.augment_rounds) |*rounds| rounds.deinit();
    self.augment_rounds = previous.*;
    previous.* = null;
}

pub fn preparePortalAugments(self: *Self, config: Config) !void {
    // A configured start may itself be the Portal's extra node. Its ordinary
    // plan was created before selection, when no Portal was owned yet.
    if (!self.active.?.augment_required and self.hasExtraAugmentNode()) {
        try self.prepareNodeAugments(config);
        return;
    }
    try PortalEffects.prepareAugments(self, config);
}

pub fn populationLimit(current: *const Active) !u32 {
    const base = @as(i64, current.role_max_num) - current.equipment_population_bonus;
    return @intCast(@max(0, base + try EquipmentEffects.populationBonus(current)));
}

// Wire team capacity includes a place for each NPC, capped at13. Hero deployment
// validation keeps using populationLimit, so an NPC does not grant a spare hero.
pub fn teamCapacity(current: *const Active) !u32 {
    return @min(13, (try populationLimit(current)) + @import("GridFightNpc.zig").teamPopulationBonus(current));
}

// Four front cells are fixed. Keep already opened back cells when capacity
// falls, so the client can still display and move their occupants.
fn backCapacity(current: *const Active, team_limit: u32) u32 {
    return @min(9, @max(current.initial.player.max_back_role_num, team_limit -| 4));
}

pub fn publishPopulation(self: *Self, source: *wire.UpdateSource) !void {
    const current = &self.active.?;
    const team_limit = try teamCapacity(current);
    const back = backCapacity(current, team_limit);
    const npc_bonus = @import("GridFightNpc.zig").teamPopulationBonus(current);
    try source.updates.append(.{ .payload = .{ .role_max_num = team_limit } });
    // NPC reservation can already have expanded the back row before this update.
    if (back > current.initial.player.max_back_role_num or npc_bonus > current.npc_effects.published_population_bonus) {
        try source.updates.append(.{ .payload = .{ .max_back_role_num = back } });
        current.initial.player.max_back_role_num = back;
    }
    current.npc_effects.published_population_bonus = npc_bonus;
}

pub fn synchronizePopulation(self: *Self, source: *wire.UpdateSource) !void {
    const current = if (self.active) |*value| value else return;
    const limit = try populationLimit(current);
    const npc_bonus = @import("GridFightNpc.zig").teamPopulationBonus(current);
    current.equipment_population_bonus = try EquipmentEffects.populationBonus(current);
    if (limit == current.role_max_num and npc_bonus == current.npc_effects.published_population_bonus) return;
    current.role_max_num = limit;
    try self.publishPopulation(source);
}

pub fn applyNodeStartEffects(self: *Self, a: std.mem.Allocator, config: Config, notify: *wire.SyncUpdateResultScNotify) !usize {
    const talent_applied = try @import("GridFightTalentEffects.zig").onNodeStart(self, a, config, notify);
    const npc_expired = try @import("GridFightNpc.zig").expireMembers(self, a, notify);
    const equipment_applied = equipment: {
        var source = wire.UpdateSource.init(a);
        errdefer source.deinit();
        const dice_count = try EquipmentEffects.syncDice(self, a, config, std.crypto.random, &source);
        const count = dice_count + try EquipmentEffects.onCrownNodeStart(self, a, &source) + try @import("GridFightFateEquipment.zig").onNodeStart(self, &source);
        if (source.updates.items.len != 0) {
            try notify.sources.append(source);
        } else {
            source.deinit();
        }
        break :equipment count;
    };
    Config.Effects.advanceDelayed(&self.active.?);
    AugmentChoices.onNodeStart(&self.active.?);
    const temporary_applied = try TemporaryEffects.onNodeStart(self, a, config, notify);
    const bench_applied = try BenchEffects.onNodeStart(self, a, config, notify);
    const fixed_applied = try FixedRoleEffects.onNodeStart(self, a, config, notify);
    const chapter_applied = try ChapterShopEffects.onNodeStart(self, a, config, notify);
    const prank_applied = try PrankEffects.onNodeStart(self, a, config, notify);
    const paired_applied = try PairedRoleEffects.onNodeStart(self, a, config, notify);
    const node_applied = try NodeEffects.onNodeStart(self, a, config, notify);
    const npc_applied = try @import("GridFightNpc.zig").onNodeStart(self, a, config, notify);
    const portal_applied = try PortalEffects.onNodeStart(self, a, notify) + try PortalEffects.onBossNodeStart(self, a, config, notify);
    return talent_applied + portal_applied + npc_expired + npc_applied + equipment_applied + temporary_applied + bench_applied + fixed_applied + chapter_applied + prank_applied + paired_applied + node_applied + try @import("GridFightDaylightEffects.zig").onNodeStart(self, a, config, notify);
}

pub fn shopRefreshWasPaid(self: *const Self) bool {
    const current = self.active orelse return false;
    return current.shop_free_refreshes == 0 and EconomyEffects.refreshCost(current) != 0;
}

pub fn applyShopRefreshEffects(self: *Self, a: std.mem.Allocator, config: Config, was_paid: bool, notify: *wire.SyncUpdateResultScNotify) !void {
    try EconomyEffects.onRefresh(self, a, config, was_paid, notify);
    _ = try self.applyEffects(a, config, .level_reached, null, notify);
}

pub fn generateBossWaves(config: Config, season_id: u32, node: Bootstrap.Node) ![3]Config.MonsterWaves.Plan {
    const waves = config.monster_waves orelse return error.MissingGridFightMonsterWaves;
    var result: [3]Config.MonsterWaves.Plan = undefined;
    for (node.chapter_camps, 0..) |profile, i| result[i] = try waves.generate(std.crypto.random, .{
        .season_id = season_id,
        .camp_id = profile.camp_id,
        .node_type = .boss,
        .chapter_id = @intCast(i + 1),
    });
    return result;
}

fn generateMonsterWaves(config: Config, season_id: u32, node: Bootstrap.Node, bosses: ?[3]Config.MonsterWaves.Plan, over_charge: bool, entertainment: @import("GridFightEntertainment.zig").State, portal_id: ?u32, time_assassin: bool) !Config.MonsterWaves.Plan {
    const inputs = config.battle_config orelse return error.MissingGridFightBattleConfig;
    const stage = try @import("GridFightEntertainment.zig").projectStage(entertainment, portal_id, node, &inputs);
    if (stage.is_boss) if (bosses) |plans| {
        const plan = plans[node.chapter_id - 1];
        if (plan.camp_id == node.camp().camp_id) return plan;
    };
    if (std.mem.eql(u8, stage.node_type, "Supply")) return .{ .camp_id = node.camp().camp_id };
    const waves = config.monster_waves orelse return error.MissingGridFightMonsterWaves;
    return waves.generate(std.crypto.random, .{
        .season_id = season_id,
        .camp_id = node.camp().camp_id,
        .node_type = try Config.MonsterWaves.NodeType.fromText(stage.node_type),
        .reward_theme = PortalEffects.rewardTheme(portal_id),
        .reward_profile = if (std.mem.eql(u8, stage.node_type, "Monster")) if (config.monster_loot) |*loot| loot.rewardProfile(stage.node_template_id) else null else null,
        .time_assassin = time_assassin,
        .talent_trotter_chance = @import("GridFightTalentEffects.zig").rules(config, over_charge).trotter_chance,
        .chapter_id = node.chapter_id,
    });
}

fn generateEncounter(a: std.mem.Allocator, config: Config, season_id: u32, initial: Bootstrap, owned: []const u32, portal_id: ?u32, entertainment: @import("GridFightEntertainment.zig").State, over_charge: bool) !Config.Encounters.State {
    const node = initial.node;
    const stage = try @import("GridFightEntertainment.zig").projectStage(entertainment, portal_id, node, &config.battle_config.?);
    if (!stage.is_encounter) return .{};
    return config.encounters.?.generate(a, &config.monster_waves.?, &config.rewards.?, std.crypto.random, .{
        .node_template_id = try @import("GridFightEntertainment.zig").encounterTemplate(node, &config.battle_config.?),
        .season_id = season_id,
        .camp_id = node.camp().camp_id,
        .chapter_id = node.chapter_id,
        .max_refresh_times = initial.encounter_max_roll_times,
        .max_quality = @import("GridFightTalentEffects.zig").rules(config, over_charge).encounter_max_quality,
        .talent_trotter_chance = @import("GridFightTalentEffects.zig").rules(config, over_charge).trotter_chance,
        .owned = owned,
    });
}

pub fn start(self: *Self, a: std.mem.Allocator, config: Config, request: wire.StartGameCsReq) !void {
    if (request.season_id != config.season_id or request.division_id == 0) return error.InvalidGridFightStart;
    const modes = config.bootstrap orelse return error.MissingGridFightBootstrap;
    var initial = modes.select(request.is_over_charge_mode);
    const wave_rules = config.monster_waves orelse return error.MissingGridFightMonsterWaves;
    initial.node.chapter_camps = try wave_rules.rollChapterCamps(std.crypto.random, request.season_id, initial.node.chapter_camps);
    if (initial.test_mode) {
        const route = try config.lifecycle.?.firstAugment(initial.node.route_id, modes.test_mode.chapter_id);
        initial.node.chapter_id = route.ChapterID;
        initial.node.section_id = route.SectionID;
        initial.node.stage_id = (try config.lifecycle.?.node(route)).StageID;
    }
    const rewards = config.rewards orelse return error.MissingGridFightRewards;
    const forge = config.forge orelse return error.MissingGridFightForge;
    const difficulty = config.difficulty orelse return error.MissingGridFightDifficulty;
    const affix_plan = try difficulty.roll(std.crypto.random, request.division_id);
    initial.player.hp = difficulty.startingHp(request.division_id, initial.player.hp, initial.player.begin_injury_hp_cost);
    initial.player.hp -|= AffixEffects.startingHpPenalty(affix_plan.ids[0..affix_plan.count]);
    const orb_count = std.crypto.random.intRangeAtMost(u32, initial.orb.count_min, initial.orb.count_max);
    const catalog = config.catalog orelse return error.MissingGridFightCatalog;
    const talents = @import("GridFightTalentEffects.zig").rules(config, request.is_over_charge_mode);
    // Keep explicit simulator limits; talents guarantee their authored minimum.
    if (!initial.test_mode) {
        initial.portal_max_roll_times = @max(initial.portal_max_roll_times, talents.portal_refreshes);
        initial.augment_max_roll_times = @max(initial.augment_max_roll_times, talents.augment_individual_refreshes);
    }
    initial.encounter_max_roll_times = @max(initial.encounter_max_roll_times, talents.encounter_refreshes);
    const shop = config.shop orelse return error.MissingGridFightShop;
    var shop_offers: [5]Config.Shop.Offer = undefined;
    var shop_random = @import("GridFightShopRandom.zig"){};
    try shop.rollConfigured(std.crypto.random, initial.player.level, .{ .module_id = config.activity_module_id, .random_state = &shop_random }, &shop_offers);
    const shop_weights = try shop.weights(initial.player.level);
    const augment_required = catalog.isAugmentNode(initial.node.route_id, initial.node.chapter_id, initial.node.section_id);
    self.deinit();
    errdefer self.deinit();
    self.augment_qualities = try catalog.planQualities(a, std.crypto.random, request.is_over_charge_mode, config.activity_module_id, initial.node.route_id, config.effects);
    if (!initial.test_mode) {
        self.portal_rounds = try catalog.planPortals(std.crypto.random, request.is_over_charge_mode, config.activity_module_id, initial.portal_max_roll_times);
        initial.portal_choices = self.portal_rounds.?.items[0];
        if (augment_required) {
            self.augment_rounds = try self.planNodeAugments(config, initial, request.is_over_charge_mode, &.{});
            initial.augment_choices = self.augment_rounds.?.items[0];
        }
    }
    const encounter = try generateEncounter(a, config, request.season_id, initial, &.{}, null, .{}, request.is_over_charge_mode);
    const boss_waves = try generateBossWaves(config, request.season_id, initial.node);
    const monster_waves = if (encounter.active) encounter.choices[0].monsters else try generateMonsterWaves(config, request.season_id, initial.node, boss_waves, request.is_over_charge_mode, .{}, null, std.mem.indexOfScalar(u32, affix_plan.ids[0..affix_plan.count], 4013) != null);
    self.active = .{
        .session_uid = self.next_session_uid,
        .season_id = request.season_id,
        .division_id = request.division_id,
        .is_over_charge_mode = request.is_over_charge_mode,
        .initial = initial,
        .talents = talents,
        .talent_state = .{ .previous_cleared_first = self.previous_first_chapter_cleared },
        .reincarnator_equipment = self.reincarnator_equipment orelse config.reincarnator_preset,
        .monster_waves = monster_waves,
        .boss_waves = boss_waves,
        .encounter = encounter,
        .role_rules = config.role_rules orelse return error.MissingGridFightRoleRules,
        .equipment_rules = config.equipment_rules orelse return error.MissingGridFightEquipmentRules,
        .effect_rules = config.effects,
        .battle_trait_rules = config.battle_traits orelse return error.MissingGridFightBattleTraits,
        .property_rules = @import("GridFightProperties.zig").rulesFromConfig(config),
        .portal_choices = initial.portal_choices,
        .augment_required = augment_required,
        .augment_choices = initial.augment_choices,
        .augments = std.ArrayList(u32).init(a),
        .forge_choices = std.ArrayList(ForgeChoice).init(a),
        .extra_augment_choices = std.ArrayList(ExtraAugmentChoice).init(a),
        .unlocked_experts = std.ArrayList(u32).init(a),
        .once_effects = std.ArrayList(Config.Effects.OnceEffect).init(a),
        .global_values = std.ArrayList(GlobalValues.Entry).init(a),
        .trait_bonus_counters = std.ArrayList(TraitBonusState.Entry).init(a),
        .trait_bonus_plans = std.ArrayList(TraitBonusState.Plan).init(a),
        .forges = undefined,
        .equipment = std.ArrayList(Equipment).init(a),
        .consumables = std.ArrayList(wire.ConsumableInfo).init(a),
        .affix_plan = affix_plan,
        .gold = initial.player.gold,
        .interest_limit = config.progression.?.interestLimit(request.is_over_charge_mode),
        .hp = initial.player.hp,
        .level = initial.player.level,
        .role_max_num = initial.player.role_max_num,
        .shop_offers = shop_offers,
        .shop_random = shop_random,
        .shop_feedback = .{ .eligible_slots = 31 },
        .shop_weights = shop_weights,
        .shop_refresh_cost = shop.refresh_cost,
        .orbs = std.ArrayList(Orb).init(a),
    };
    try @import("GridFightElation.zig").initialize(&self.active.?.elation_state, &self.active.?.battle_trait_rules, std.crypto.random);
    try TraitBonusState.ensurePlans(a, &self.active.?.trait_bonus_plans, &self.active.?.battle_trait_rules, &rewards);
    try self.prepareSupply(config);
    const plan = try rewards.rollOpening(a, std.crypto.random, &shop, config.activity_module_id, initial.orb.all_colors, orb_count);
    for (plan.items[0..plan.count]) |reward| _ = try self.addOrbReward(reward);
    for (forge.initialEquipment(std.crypto.random)) |id| _ = try self.addEquipment(id, 9);
    self.preparation_properties = .{};
    self.next_session_uid += 1;
}

pub fn resumeGame(self: *Self, session_uid: u32) !void {
    const current = self.active orelse return error.MissingGridFightSession;
    if (current.session_uid != session_uid) return error.GridFightSessionMismatch;
    if (self.hasUnfinishedBattle()) self.active.?.preparation_ready = true;
}

pub fn prepareExtraAugments(self: *Self, config: Config) !void {
    try AugmentChoices.prepare(&self.active.?, config);
}

// Charge the table's quality delta only at a real, paid-difficulty acquisition.
pub fn recordAugmentDifficulty(self: *Self, config: Config, id: u32) !void {
    const current = if (self.active) |*value| value else return error.MissingGridFightSession;
    const catalog = config.catalog orelse return error.MissingGridFightCatalog;
    const difficulty = config.difficulty orelse return error.MissingGridFightDifficulty;
    for (catalog.augment_pool.items) |entry| {
        if (entry.id != id) continue;
        current.augment_enemy_difficulty += try difficulty.augmentIncrease(current.division_id, @tagName(entry.quality));
        return;
    }
    return error.InvalidGridFightChoice;
}

// Automatic strategy grants share the manual ownership/effect pipeline.
pub fn acquireOwnedAugment(self: *Self, a: std.mem.Allocator, config: Config, id: u32, difficulty_free: bool, notify: *wire.SyncUpdateResultScNotify) anyerror!usize {
    const current = if (self.active) |*value| value else return error.MissingGridFightSession;
    if (std.mem.indexOfScalar(u32, current.augments.items, id) != null) return 0;
    try current.augments.append(id);
    if (!difficulty_free) try self.recordAugmentDifficulty(config, id);
    NodeEffects.onAcquire(current, .augment, id);
    {
        var ownership = wire.UpdateSource.init(a);
        errdefer ownership.deinit();
        try ownership.updates.append(.{ .payload = .{ .add_augment = .{ .owned = .{ .augment_id = id } } } });
        try notify.sources.append(ownership);
    }
    var applied = try self.applyAcquisitionEffects(a, config, .augment, id, notify);
    if (applied == 0) {
        var activation = wire.UpdateSource.init(a);
        errdefer activation.deinit();
        activation.source_kind = @enumFromInt(10);
        try activation.source_args.append(id);
        try notify.sources.append(activation);
        applied += 1;
    }
    applied += try self.applyEffects(a, config, .augment_acquired, .portal, notify);
    applied += try @import("GridFightForesightEffects.zig").afterAcquired(self, a, config, id, notify);
    _ = try self.applyEffects(a, config, .level_reached, null, notify);
    return applied;
}

pub fn selectAugment(self: *Self, request: wire.HandlePendingActionCsReq) !u32 {
    const current = if (self.active) |*value| value else return error.MissingGridFightSession;
    if (AugmentChoices.next(current) != null) {
        const id = try AugmentChoices.select(current, request);
        NodeEffects.onAcquire(current, .augment, id);
        return id;
    }
    const selected = request.get_payload(.select_augment) orelse return error.UnadaptedRequest;
    if (request.action_id != current.action_base + 2 or !current.augment_required or current.selected_portal_id == null or current.selected_augment_id != null) return error.InvalidGridFightChoice;
    for (current.augment_choices[0..current.augment_choice_count]) |id| {
        if (selected.augment_id == id) {
            if (std.mem.indexOfScalar(u32, current.augments.items, id) != null) return error.InvalidGridFightChoice;
            try current.augments.append(id);
            current.selected_augment_id = id;
            NodeEffects.onAcquire(current, .augment, id);
            return id;
        }
    }
    return error.InvalidGridFightChoice;
}

pub fn selectPortal(self: *Self, request: wire.HandlePendingActionCsReq) !u32 {
    const current = if (self.active) |*value| value else return error.MissingGridFightSession;
    const selected = request.get_payload(.select_portal) orelse return error.UnadaptedRequest;
    if (request.action_id != current.action_base + 1 or current.selected_portal_id != null) return error.InvalidGridFightChoice;
    for (current.portal_choices[0..current.initial.portal_choice_count]) |id| {
        if (selected.portal_id == id) {
            current.selected_portal_id = id;
            current.portal_selection_id = id;
            NodeEffects.onAcquire(current, .portal, id);
            return id;
        }
    }
    return error.InvalidGridFightChoice;
}

pub fn resolvePortalSelection(self: *Self, config: Config) !u32 {
    const current = if (self.active) |*value| value else return error.MissingGridFightSession;
    const selected = current.selected_portal_id orelse return error.InvalidGridFightChoice;
    if (selected != 113) return selected;
    const catalog = config.catalog orelse return error.MissingGridFightCatalog;
    // Reuse the season, OC and module filtering of normal environment offers.
    // Taking the first shuffled offer gives a uniform simulator draw.
    const candidates = try catalog.rollPortals(std.crypto.random, current.is_over_charge_mode, config.activity_module_id, &.{113});
    current.selected_portal_id = candidates[0];
    NodeEffects.onAcquire(current, .portal, candidates[0]);
    return candidates[0];
}

pub fn rerollPortal(self: *Self, request: wire.HandlePendingActionCsReq) !bool {
    const current = if (self.active) |*value| value else return error.MissingGridFightSession;
    if (request.get_payload(.reroll_portal) == null or request.action_id != current.action_base + 1 or current.selected_portal_id != null) return error.InvalidGridFightChoice;
    if (current.portal_roll_times >= current.initial.portal_max_roll_times) return false;
    current.portal_roll_times += 1;
    current.portal_choices = self.portal_rounds.?.items[current.portal_roll_times];
    return true;
}

pub fn rerollAugment(self: *Self, request: wire.HandlePendingActionCsReq) !bool {
    const current = if (self.active) |*value| value else return error.MissingGridFightSession;
    if (AugmentChoices.next(current) != null) return AugmentChoices.reroll(current, request);
    const choice = request.get_payload(.reroll_augment) orelse return error.UnadaptedRequest;
    if (request.action_id != current.action_base + 2 or !current.augment_required or current.selected_portal_id == null or current.selected_augment_id != null) return error.InvalidGridFightChoice;
    for (current.augment_choices[0..current.augment_choice_count], 0..) |id, i| {
        if (id != choice.augment_id) continue;
        if (current.augment_roll_times[i] >= PortalEffects.augmentRerollLimit(current)) return false;
        current.augment_roll_times[i] += 1;
        current.augment_choices[i] = self.augment_rounds.?.items[current.augment_roll_times[i]][i];
        return true;
    }
    return error.InvalidGridFightChoice;
}

fn preparationActionId(current: *const Active) u32 {
    const extra: u32 = if (current.supply.before_boss and !current.supply.active and current.supply.last_action_id == current.action_base + 4) 1 else 0;
    return current.action_base + 4 + extra;
}

pub fn makePendingAction(self: *const Self, a: std.mem.Allocator) !?wire.PendingAction {
    if (self.battle) |battle| if (!battle.node_advanced) return null;
    const current = self.active orelse return null;
    if (current.settlement_pending) return null;
    if (try @import("GridFightEquipmentChoices.zig").pending(a, current.recommended_equipment_state)) |action| return action;
    for (current.forge_choices.items) |choice| if (choice.selected == null) return try RoleChoices.pending(a, choice);
    if (try @import("GridFightElation.zig").pending(a, current.elation_state)) |action| return action;
    if (@import("GridFightCoreRole.zig").pending(current.core_role_state)) |action| return action;
    if (try @import("GridFightPartner.zig").pending(a, &current)) |action| return action;
    if (try @import("GridFightEnhance.zig").pending(a, current.enhance_state)) |action| return action;
    if (try @import("GridFightFatePray.zig").pending(a, current.fate_pray_state)) |action| return action;
    if (current.selected_portal_id == null) {
        var action = wire.PendingAction{ .action_id = current.action_base + 1, .payload = .{ .portal_selection = wire.PortalSelection.init(a) } };
        errdefer action.deinit();
        action.get_payload_ptr(.portal_selection).?.roll_times = current.portal_roll_times;
        action.get_payload_ptr(.portal_selection).?.max_roll_times = current.initial.portal_max_roll_times;
        try action.get_payload_ptr(.portal_selection).?.portal_ids.appendSlice(current.portal_choices[0..current.initial.portal_choice_count]);
        return action;
    }
    if (AugmentChoices.next(&current)) |index| return try AugmentChoices.pending(a, current.extra_augment_choices.items[index]);
    if (current.augment_required and current.selected_augment_id == null) {
        var action = wire.PendingAction{ .action_id = current.action_base + 2, .payload = .{ .augment_selection = wire.AugmentSelection.init(a) } };
        errdefer action.deinit();
        for (current.augment_choices[0..current.augment_choice_count], 0..) |id, i| try action.get_payload_ptr(.augment_selection).?.candidates.append(.{
            .augment_id = id,
            .roll_times = current.augment_roll_times[i],
            .max_roll_times = PortalEffects.augmentRerollLimit(current),
        });
        return action;
    }
    if (!current.round_begin_handled) return .{ .action_id = current.action_base + 3, .payload = .{ .round_begin = .{} } };
    if (current.encounter.active and current.encounter.selected_pos == 0) return .{
        .action_id = Config.Encounters.actionId(current.action_base),
        .payload = .{ .encounter_selection = .{ .refresh_times = current.encounter.refresh_times, .max_refresh_times = current.encounter.max_refresh_times } },
    };
    if (current.supply.active) return try Config.Supply.pending(a, current.supply, current.action_base + 4);
    if (!current.preparation_ready) return .{ .action_id = preparationActionId(&current), .payload = .{ .return_preparation = .{} } };
    return null;
}

pub fn repeatedAction(self: *const Self, request: wire.HandlePendingActionCsReq) bool {
    const current = self.active orelse return false;
    if (BattleSkipEffects.repeated(current, request)) return true;
    if (@import("GridFightEquipmentChoices.zig").repeated(current.recommended_equipment_state, request)) return true;
    if (request.get_payload(.select_supply)) |choice| return request.action_id == current.supply.last_action_id and choice.indices.items.len == 1 and choice.indices.items[0] == current.supply.last_index;
    if (request.get_payload(.select_forge_role) != null or request.get_payload(.select_forge_expert) != null) {
        const index = if (request.get_payload(.select_forge_role)) |choice| choice.selection_index else request.get_payload(.select_forge_expert).?.selection_index;
        for (current.forge_choices.items) |choice| if (choice.action_id == request.action_id and choice.expert == (request.get_payload(.select_forge_expert) != null)) return choice.selected == index;
        return false;
    }
    if (request.get_payload(.select_portal)) |choice| return request.action_id == current.action_base + 1 and (current.portal_selection_id orelse current.selected_portal_id) == choice.portal_id;
    if (request.get_payload(.select_augment)) |choice| {
        if (AugmentChoices.repeated(&current, request.action_id, choice.augment_id)) return true;
        return request.action_id == current.action_base + 2 and current.selected_augment_id == choice.augment_id;
    }
    if (request.get_payload(.select_enhance) != null) return @import("GridFightEnhance.zig").repeated(current.enhance_state, request);
    if (request.get_payload(.select_fate_pray) != null) return @import("GridFightFatePray.zig").repeated(current.fate_pray_state, request);
    if (request.get_payload(.select_partner) != null) return @import("GridFightPartner.zig").repeated(current.partner_state, request);
    if (request.get_payload(.select_core_role) != null) return @import("GridFightCoreRole.zig").repeated(current.core_role_state, request);
    if (request.get_payload(.select_elation_template) != null) return @import("GridFightElation.zig").repeated(current.elation_state, request);
    if (request.get_payload(.select_encounter)) |selected| return request.action_id == Config.Encounters.actionId(current.action_base) and current.encounter.active and current.encounter.selected_pos != 0 and current.encounter.selected_pos == selected.position;
    if (request.get_payload(.round_begin) != null) return request.action_id == current.action_base + 3 and current.round_begin_handled;
    if (request.get_payload(.return_preparation) != null) return request.action_id == preparationActionId(&current) and current.preparation_ready;
    return false;
}

pub fn rerollEncounter(self: *Self, config: Config, request: wire.HandlePendingActionCsReq) !bool {
    const current = if (self.active) |*value| value else return error.MissingGridFightSession;
    const old = current.encounter;
    if (request.get_payload(.reroll_encounter) == null or !old.active or old.selected_pos != 0 or request.action_id != Config.Encounters.actionId(current.action_base)) return error.InvalidGridFightChoice;
    if (old.refresh_times >= old.max_refresh_times) return false;
    try regenerateEncounter(current, config);
    current.encounter.refresh_times += 1;
    return true;
}

fn regenerateEncounter(current: *Active, config: Config) !void {
    var planned = try generateEncounter(current.augments.allocator, config, current.season_id, current.initial, current.augments.items, current.selected_portal_id, current.node_effects.entertainment, current.is_over_charge_mode);
    planned.refresh_times = current.encounter.refresh_times;
    planned.max_refresh_times = current.encounter.max_refresh_times;
    current.encounter = planned;
    current.monster_waves = planned.choices[0].monsters;
}

fn setEncounterPosition(self: *Self, config: Config, position: u32) !void {
    const current = &self.active.?;
    if (!current.encounter.active or position < 1 or position > 2) return error.InvalidGridFightChoice;
    const choice = current.encounter.choices[position - 1];
    const delta = try config.encounters.?.difficultyIncrease(current.division_id, choice.quality);
    current.encounter.selected_pos = position;
    current.encounter.difficulty_add = delta;
    current.monster_waves = choice.monsters;
}

pub fn selectEncounter(self: *Self, config: Config, request: wire.HandlePendingActionCsReq) !void {
    const current = if (self.active) |*value| value else return error.MissingGridFightSession;
    const selected = request.get_payload(.select_encounter) orelse return error.InvalidGridFightChoice;
    if (request.action_id != Config.Encounters.actionId(current.action_base) or current.encounter.selected_pos != 0) return error.InvalidGridFightChoice;
    try self.setEncounterPosition(config, selected.position);
}

pub fn editEncounter(self: *Self, config: Config, position: u32) !bool {
    const current = if (self.active) |*value| value else return error.MissingGridFightSession;
    if (self.hasUnfinishedBattle() or current.settlement_pending or !current.encounter.active or current.encounter.selected_pos == 0 or position < 1 or position > 2) return error.InvalidGridFightChoice;
    if (current.encounter.selected_pos == position) return false;
    try self.setEncounterPosition(config, position);
    return true;
}

pub fn handleStage(self: *Self, request: wire.HandlePendingActionCsReq) !void {
    const current = if (self.active) |*value| value else return error.MissingGridFightSession;
    if (@import("GridFightEquipmentChoices.zig").hasPending(current.recommended_equipment_state) or @import("GridFightEnhance.zig").hasPending(current.enhance_state) or @import("GridFightFatePray.zig").hasPending(current.fate_pray_state) or @import("GridFightPartner.zig").hasPending(current.partner_state) or @import("GridFightCoreRole.zig").hasPending(current.core_role_state) or @import("GridFightElation.zig").hasPending(current.elation_state) or AugmentChoices.next(current) != null or current.selected_portal_id == null or (current.augment_required and current.selected_augment_id == null)) return error.InvalidGridFightChoice;
    if (request.get_payload(.round_begin) != null and request.action_id == current.action_base + 3 and !current.round_begin_handled) {
        current.round_begin_handled = true;
    } else if (request.get_payload(.return_preparation) != null and request.action_id == preparationActionId(current) and current.round_begin_handled and !current.preparation_ready and !current.supply.active and (!current.encounter.active or current.encounter.selected_pos != 0)) {
        current.preparation_ready = true;
    } else return error.InvalidGridFightChoice;
}

pub fn makeForge(a: std.mem.Allocator, box: Forge.Box) !wire.ForgeInfo {
    var info = wire.ForgeInfo.init(a);
    errdefer info.deinit();
    info.uid = box.uid;
    info.forge_id = box.forge_id;
    info.pos_index = box.pos_index;
    for (box.candidates[0..box.candidate_count]) |id| try info.awards.append(.{ .payload = .{ .equipment = .{ .item_id = id } } });
    return info;
}

pub fn applyEffects(self: *Self, a: std.mem.Allocator, config: Config, event: Config.Effects.Event, only: ?Config.Effects.Source, notify: *wire.SyncUpdateResultScNotify) !usize {
    return @import("GridFightEffectRunner.zig").apply(self, a, config, event, only, null, notify);
}

// Acquisition matches the awarded ID while request identity is retained for retries.
// Match acquisition effects against the actual newly selected ID instead.
pub fn applyAcquisitionEffects(self: *Self, a: std.mem.Allocator, config: Config, source: Config.Effects.Source, id: u32, notify: *wire.SyncUpdateResultScNotify) !usize {
    var applied: usize = 0;
    if (source == .augment) @import("GridFightTimedShop.zig").onAcquire(&self.active.?, id, std.time.milliTimestamp());
    if (source == .augment and id == 331401) applied += try @import("GridFightEndorsement.zig").onAcquire(self, a, config, notify);
    if (source == .portal) {
        applied += try @import("GridFightPortalGrowth.zig").onAcquire(self, a, config, id, notify);
        applied += try PortalEffects.onAcquire(self, a, config, id, notify);
    }
    if (source == .portal and id == 117) {
        const portal_current = &self.active.?;
        const projection = @import("GridFightEntertainment.zig");
        const stage = try projection.stage(portal_current, &config.battle_config.?);
        if (stage.is_encounter) {
            portal_current.encounter = try generateEncounter(a, config, portal_current.season_id, portal_current.initial, portal_current.augments.items, id, portal_current.node_effects.entertainment, portal_current.is_over_charge_mode);
            portal_current.monster_waves = portal_current.encounter.choices[0].monsters;
        }
        var update = wire.UpdateSource.init(a);
        errdefer update.deinit();
        update.source_kind = @enumFromInt(11);
        try update.source_args.append(id);
        try update.updates.append(.{ .payload = .{ .modifier = projection.portalModifier(id).? } });
        const node = portal_current.initial.node;
        try update.updates.append(.{ .payload = .{ .node = .{ .chapter_id = node.chapter_id, .section_id = node.section_id, .node = try self.makeNode(a) } } });
        try notify.sources.append(update);
        applied += 1;
    }
    if (source == .portal and PortalEffects.rewardTheme(id) != null) {
        const portal_current = &self.active.?;
        const stage = try @import("GridFightEntertainment.zig").stage(portal_current, &config.battle_config.?);
        if (std.mem.eql(u8, stage.node_type, "Monster")) {
            portal_current.monster_waves = try generateMonsterWaves(config, portal_current.season_id, portal_current.initial.node, portal_current.boss_waves, portal_current.is_over_charge_mode, portal_current.node_effects.entertainment, id, AffixEffects.isActive(portal_current, 4013));
            var update = wire.UpdateSource.init(a);
            errdefer update.deinit();
            update.source_kind = @enumFromInt(11);
            try update.source_args.append(id);
            const node = portal_current.initial.node;
            try update.updates.append(.{ .payload = .{ .node = .{ .chapter_id = node.chapter_id, .section_id = node.section_id, .node = try self.makeNode(a) } } });
            try notify.sources.append(update);
            applied += 1;
        }
    }
    if (source == .augment and id == 352701) {
        var stage_update = wire.UpdateSource.init(a);
        errdefer stage_update.deinit();
        stage_update.source_kind = @enumFromInt(10);
        try stage_update.source_args.append(id);
        if (try RoleStages.onAcquire(self, a, config, id, &stage_update)) {
            self.active.?.shop_weights = try config.shop.?.configuredWeights(self.active.?.level, EconomyEffects.shopOptions(&self.active.?, config.activity_module_id, false));
            try stage_update.updates.append(.{ .payload = .{ .shop = try self.makeShopUpdate(a) } });
            if (try self.makePendingAction(a)) |pending_update| try stage_update.updates.append(.{ .payload = .{ .pending_action = pending_update } });
            try notify.sources.append(stage_update);
            applied += 1;
        } else stage_update.deinit();
    }
    applied += try @import("GridFightEffectRunner.zig").apply(self, a, config, .acquire, source, id, notify);
    if (source == .augment and id == 211301) {
        var elation_update = wire.UpdateSource.init(a);
        errdefer elation_update.deinit();
        elation_update.source_kind = @enumFromInt(10);
        try elation_update.source_args.append(id);
        try @import("GridFightElation.zig").onAugmentAcquired(self, a, config, &elation_update);
        try notify.sources.append(elation_update);
        applied += 1;
    }
    if (source == .augment and (id == 352701 or id == 352702)) try self.flushRoleEffects(a, config, notify);
    if (source == .augment and (id == 352701 or id == 352702 or id == 330801)) {
        var modifier_update = wire.UpdateSource.init(a);
        errdefer modifier_update.deinit();
        modifier_update.source_kind = @enumFromInt(10);
        try modifier_update.source_args.append(id);
        _ = try PreparationModifiers.appendUpdate(a, &self.active.?, &modifier_update);
        // ApplyModifiers runs after the source's role changes. Updating the
        // same UID notifies Team and rebuilds every existing role's trait IDs.
        try notify.sources.append(modifier_update);
        applied += 1;
    }
    const current = &self.active.?;
    if (source == .augment and id == 200801) {
        var options = EconomyEffects.shopOptions(current, config.activity_module_id, false);
        options.portal_id = null; // Only the newly acquired strategy gets a new check.
        var offers = current.shop_offers;
        if (try config.shop.?.applyStarChance(std.crypto.random, current.level, options, &offers, current.shop_sold)) {
            current.shop_offers = offers;
            var update = wire.UpdateSource.init(a);
            errdefer update.deinit();
            update.source_kind = @enumFromInt(10);
            try update.source_args.append(id);
            try update.updates.append(.{ .payload = .{ .shop = try self.makeShopUpdate(a) } });
            try notify.sources.append(update);
            applied += 1;
        }
    }
    if (source != .augment or !current.encounter.active or self.hasUnfinishedBattle()) return applied;
    switch (id) {
        103802 => {
            if (current.encounter.selected_pos != 0) return applied;
            try regenerateEncounter(current, config);
        },
        103901 => for (&current.encounter.choices) |*choice| {
            choice.rewards = try config.encounters.?.rollRewards(a, &config.rewards.?, std.crypto.random, choice.quality, current.augments.items);
        },
        302001 => {},
        else => return applied,
    }
    const node = current.initial.node;
    var update = wire.UpdateSource.init(a);
    errdefer update.deinit();
    try update.updates.ensureUnusedCapacity(1);
    update.updates.appendAssumeCapacity(.{ .payload = .{ .node = .{ .chapter_id = node.chapter_id, .section_id = node.section_id, .node = try self.makeNode(a) } } });
    try notify.sources.append(update);
    return applied;
}

pub fn grantRoleOrOrb(self: *Self, a: std.mem.Allocator, config: Config, id: u32, star: u32, source: *wire.UpdateSource) !void {
    const role = self.addRole(id, star) catch |err| {
        if (err != error.GridFightBenchFull) return err;
        const resolved_id = RoleStages.resolve(&self.active.?, id);
        const rarity = self.active.?.role_rules.get(resolved_id).?.rarity;
        const orb = try self.addOrbReward(.{ .orb_id = try config.rewards.?.roleOrbId(rarity, star), .role_id = resolved_id, .role_star = star });
        try source.updates.append(.{ .payload = .{ .add_orb = .{ .uid = orb.uid, .orb_id = orb.orb_id } } });
        return;
    };
    try self.appendRoleGrant(a, source, role);
}

pub fn grantForge(self: *Self, a: std.mem.Allocator, config: Config, id: u32, source: *wire.UpdateSource) !void {
    const current = &self.active.?;
    if (config.forge.?.selection(id)) |template| {
        const node = current.initial.node;
        const choice = try RoleChoices.createWithOptions(std.crypto.random, template, &current.role_rules, &config.shop.?, config.activity_module_id, node.chapter_id, node.section_id, current.is_over_charge_mode, current.unlocked_experts.items, current.next_choice_action_id, RoleStages.currentJingYuanRoleId(current), current.role_options);
        try current.forge_choices.append(choice);
        current.next_choice_action_id += 1;
    } else {
        const box = try self.addForge(config, id);
        try source.updates.append(.{ .payload = .{ .add_forge = try makeForge(a, box) } });
    }
}

pub fn selectForge(self: *Self, a: std.mem.Allocator, request: wire.HandlePendingActionCsReq, source: *wire.UpdateSource) !void {
    const current = if (self.active) |*value| value else return error.MissingGridFightSession;
    const index = if (request.get_payload(.select_forge_role)) |value| value.selection_index else if (request.get_payload(.select_forge_expert)) |value| value.selection_index else return error.InvalidGridFightChoice;
    const choice = for (current.forge_choices.items) |*entry| {
        if (entry.selected == null) break entry;
    } else return error.InvalidGridFightChoice;
    if (choice.action_id != request.action_id or choice.expert != (request.get_payload(.select_forge_expert) != null) or index >= choice.count) return error.InvalidGridFightChoice;
    const candidate = choice.candidates[index];
    if (candidate.role_id != 0) {
        const role = try self.addRole(candidate.role_id, candidate.star);
        try self.appendRoleGrant(a, source, role);
        if (choice.expert and std.mem.indexOfScalar(u32, current.unlocked_experts.items, candidate.role_id) == null) try current.unlocked_experts.append(candidate.role_id);
    } else {
        current.gold += candidate.gold;
        try source.updates.append(.{ .payload = .{ .gold_total = current.gold } });
    }
    choice.selected = index;
}

pub const RoleGrant = struct {
    role: Role,
    is_new: bool,
    removed: [6]u32 = undefined,
    removed_count: usize = 0,
    incoming: ?Role = null,
    merge_steps: [3]RoleMerge.Step = undefined,
    merge_count: usize = 0,
};
fn validateGrant(self: *const Self, config: Config, grant: Rewards.Grant) !void {
    const current = self.active orelse return error.MissingGridFightSession;
    if (grant.item_id != 0) {
        var is_forge = config.forge.?.selection(grant.item_id) != null;
        for (config.forge.?.tiers.items) |tier| if (tier.forge_id == grant.item_id) {
            is_forge = true;
            break;
        };
        if (!is_forge and config.consumables.?.get(grant.item_id) == null) _ = try current.equipment_rules.equipment(grant.item_id);
    }
    for (grant.role_equipment) |id| if (id != 0) {
        _ = try current.equipment_rules.equipment(id);
    };
    if (grant.role_id != 0 and current.role_rules.get(grant.role_id) == null) return error.InvalidGridFightRole;
    if (grant.spawn_orb_id != 0 and !config.rewards.?.hasOrbRoot(grant.spawn_orb_id)) return error.UnsupportedGridFightOrbReward;
}

pub fn addOrbReward(self: *Self, reward: Rewards.Reward) !wire.OrbInfo {
    const current = if (self.active) |*value| value else return error.MissingGridFightSession;
    const uid = current.next_orb_uid;
    try current.orbs.append(.{ .uid = uid, .reward = reward });
    current.next_orb_uid += 1;
    return .{ .uid = uid, .orb_id = reward.orb_id };
}

pub fn spawnOrb(self: *Self, config: Config, orb_id: u32) !wire.OrbInfo {
    const rewards = config.rewards orelse return error.MissingGridFightRewards;
    var staged_rewards = rewards;
    const level = config.progression.?.level(self.active.?.level) orelse return error.MissingGridFightLevel;
    staged_rewards.level_up_exp = if (self.active.?.level < self.active.?.initial.player.level_limit) level.exp_to_next - self.active.?.exp else config.progression.?.buy_exp_gain;
    staged_rewards.roles = try rewards.stageRolesWithOptions(self.active.?.orbs.allocator, &config.shop.?, RoleStages.currentJingYuanRoleId(&self.active.?), self.active.?.role_options);
    defer staged_rewards.roles.deinit();
    var reward = try staged_rewards.resolveOrb(self.active.?.orbs.allocator, std.crypto.random, orb_id);
    errdefer reward.deinit();
    try self.validateGrant(config, reward.first());
    if (reward.extra) |values| for (values.items) |grant| try self.validateGrant(config, grant);
    return self.addOrbReward(reward);
}

// Ordinary equipment grants share conversion, acquisition effects and publication.
// A null result means a strategy replaced the equipment with a choice/token.
pub const EquipmentGrantPolicy = enum { ordinary, selected };
pub fn grantEquipment(self: *Self, a: std.mem.Allocator, config: Config, id: u32, source: *wire.UpdateSource, policy: EquipmentGrantPolicy) !?@import("GridFightEquipmentInfo.zig") {
    if (policy == .ordinary and (try EquipmentEffects.replaceAdvancedGrant(self, a, config, id, source) or
        try BasicChoiceEffects.replaceBasicGrant(self, a, config, id, source))) return null;
    const item = try self.addEquipment(id, if (@intFromEnum(source.source_kind) == 17) 9 else 1);
    try @import("GridFightFateEquipment.zig").onGained(self, a, config, item, source);
    try source.updates.append(.{ .payload = .{ .items = wire.ItemUpdate.init(a) } });
    try source.updates.items[source.updates.items.len - 1].get_payload_ptr(.items).?.equipment.append(item.toWire(a));
    return item;
}

pub fn grantConsumable(self: *Self, a: std.mem.Allocator, config: Config, id: u32, source: *wire.UpdateSource) !void {
    const current = &self.active.?;
    if (id == 350101 or id == 350102) {
        for (current.consumables.items) |item| {
            if (item.item_id != 350102 or item.count == 0) continue;
            current.gold += 1;
            try source.updates.append(.{ .payload = .{ .gold_total = current.gold } });
            return;
        }
    }
    const item = try self.addConsumable(config, id);
    try appendConsumable(a, source, item, 1);
}

pub fn applyGrant(self: *Self, a: std.mem.Allocator, config: Config, grant: Rewards.Grant, source: *wire.UpdateSource) !void {
    if (grant.cyrene_poem_id != 0) return @import("GridFightCyrene.zig").redeemPoem(self, a, config, grant.cyrene_poem_id, source);
    const current = &self.active.?;
    if (grant.gold != 0) {
        current.gold += grant.gold;
        try source.updates.append(.{ .payload = .{ .gold_total = current.gold } });
    }
    if (grant.role_id != 0) {
        const role = try self.addRole(grant.role_id, grant.role_star);
        // Add enabling Emblems first; an incompatible/full-slot item stays owned in the bag.
        for ([_]bool{ true, false }) |emblems_first| {
            for (grant.role_equipment) |original_id| {
                if (original_id == 0) continue;
                const id = try EquipmentEffects.transformedItemId(current, original_id);
                const row = try current.equipment_rules.equipment(id);
                if (std.mem.eql(u8, row.EquipCategory, "Emblem") != emblems_first) continue;
                if (try EquipmentEffects.replaceAdvancedGrant(self, a, config, id, source)) continue;
                if (try BasicChoiceEffects.replaceBasicGrant(self, a, config, id, source)) continue;
                const item = try self.addEquipment(id, if (@intFromEnum(source.source_kind) == 17) 9 else 1);
                try @import("GridFightFateEquipment.zig").onGained(self, a, config, item, source);
                try source.updates.append(.{ .payload = .{ .items = wire.ItemUpdate.init(a) } });
                try source.updates.items[source.updates.items.len - 1].get_payload_ptr(.items).?.equipment.append((item).toWire(a));
                _ = self.dressEquipment(.{ .role_uid = role.role.uid, .equipment_uid = item.uid }) catch continue;
            }
        }
        try self.appendRoleGrant(a, source, role);
    }
    if (grant.item_id != 0) {
        var is_forge = config.forge.?.selection(grant.item_id) != null;
        for (config.forge.?.tiers.items) |tier| if (tier.forge_id == grant.item_id) {
            is_forge = true;
            break;
        };
        if (config.consumables.?.get(grant.item_id) != null) {
            try self.grantConsumable(a, config, grant.item_id, source);
        } else if (is_forge) {
            try self.grantForge(a, config, grant.item_id, source);
        } else {
            _ = try self.grantEquipment(a, config, grant.item_id, source, .ordinary);
        }
    }
    if (grant.refreshes != 0) {
        current.shop_free_refreshes += grant.refreshes;
        try source.updates.append(.{ .payload = .{ .shop = try self.makeShopUpdate(a) } });
    }
    if (grant.experience != 0) {
        const converted = self.convertsExperience();
        const previous_level = current.level;
        try self.grantExperience(config, grant.experience);
        if (converted) {
            try source.updates.append(.{ .payload = .{ .gold_total = current.gold } });
        } else {
            try source.updates.append(.{ .payload = .{ .experience = .{ .exp = current.exp, .level = current.level, .level_limit = current.initial.player.level_limit } } });
            try self.publishPopulation(source);
            if (current.level != previous_level) try source.updates.append(.{ .payload = .{ .shop = try self.makeShopUpdate(a) } });
        }
    }
    if (grant.spawn_orb_id != 0) {
        const orb = try self.spawnOrb(config, grant.spawn_orb_id);
        try source.updates.append(.{ .payload = .{ .add_orb = .{ .orb_id = orb.orb_id, .uid = orb.uid } } });
    }
}

pub fn applyBonus(self: *Self, a: std.mem.Allocator, config: Config, bonus_id: u32, source: *wire.UpdateSource) !void {
    var staged_rewards = config.rewards.?;
    staged_rewards.roles = try config.rewards.?.stageRolesWithOptions(a, &config.shop.?, RoleStages.currentJingYuanRoleId(&self.active.?), self.active.?.role_options);
    defer staged_rewards.roles.deinit();
    var reward = try staged_rewards.resolveBonus(a, std.crypto.random, bonus_id);
    defer reward.deinit();
    try self.applyReward(a, config, reward, source);
}

pub fn appendOwnedOrbs(self: *const Self, source: *wire.UpdateSource) !void {
    for (self.active.?.orbs.items) |orb| try source.updates.append(.{
        .payload = .{ .add_orb = .{ .uid = orb.uid, .orb_id = orb.reward.orb_id } },
    });
}

pub fn applyInitialSupply(self: *Self, a: std.mem.Allocator, config: Config, source: *wire.UpdateSource) !void {
    // These rewards were rolled and saved at Start, before the board existed.
    // Publish them for the first time in InitialSupply so the client's Add event
    // creates their visible objects. Reusing existing UIDs in an early snapshot
    // followed by AddOrb only updates those objects and skips the Add event.
    try self.appendOwnedOrbs(source);
    if (self.active.?.initial.test_mode) {
        for (config.bootstrap.?.test_mode.opening_equipment) |id| {
            try self.applyGrant(a, config, .{ .item_id = id }, source);
        }
    }
    if (self.active.?.selected_portal_id == 144) {
        const current = &self.active.?;
        // The ordinary opening equipment pool was reserved at Start and sent
        // in inventory. Replace that reservation too, rather than stacking a
        // second opening supply on top of the three authored three-cost roles.
        var removed = wire.ItemUpdate.init(a);
        defer removed.deinit();
        var index: usize = 0;
        while (index < current.equipment.items.len) {
            const item = current.equipment.items[index];
            if (item.info.source_type != 9) {
                index += 1;
                continue;
            }
            try removed.equipment.append((item.info).toWire(a));
            _ = current.equipment.orderedRemove(index);
        }
        if (removed.equipment.items.len != 0) {
            try source.updates.append(.{ .payload = .{ .remove_items = removed } });
            removed = wire.ItemUpdate.init(a);
        }
        for (0..3) |_| {
            const id = try config.shop.?.chooseRoleWithOptions(std.crypto.random, 3, config.activity_module_id, current.unlocked_experts.items, RoleStages.currentJingYuanRoleId(current), current.role_options);
            try self.grantRoleOrOrb(a, config, id, 1, source);
        }
        try @import("GridFightTalentEffects.zig").onOpening(self, a, config, source);
        return;
    }
    const rewards = &config.rewards.?;
    for (rewards.initial_pools.items) |pool_id| {
        // GridFightForge.initialEquipment reserved this pool at Start. Do not
        // give a second pair when completing the rest of the opening supply.
        if (pool_id == Forge.initial_pool_id) continue;
        var reward = try rewards.resolveInitialBonus(a, std.crypto.random, &config.shop.?, config.activity_module_id, pool_id);
        defer reward.deinit();
        try self.applyReward(a, config, reward, source);
    }
    try @import("GridFightTalentEffects.zig").onOpening(self, a, config, source);
}

fn applyReward(self: *Self, a: std.mem.Allocator, config: Config, reward: Rewards.Reward, source: *wire.UpdateSource) !void {
    try self.validateGrant(config, reward.first());
    if (reward.extra) |values| for (values.items) |grant| try self.validateGrant(config, grant);
    try self.applyGrant(a, config, reward.first(), source);
    if (reward.extra) |values| for (values.items) |grant| try self.applyGrant(a, config, grant, source);
}

pub fn collectOrb(self: *Self, a: std.mem.Allocator, config: Config, uid: u32) !?wire.UpdateSource {
    const current = if (self.active) |*value| value else return error.MissingGridFightSession;
    if (uid == 0 or uid >= current.next_orb_uid) return error.InvalidGridFightOrb;
    for (current.orbs.items, 0..) |orb, i| {
        if (orb.uid != uid) continue;
        const choices_before = current.forge_choices.items.len;
        var source = wire.UpdateSource.init(a);
        errdefer source.deinit();
        source.source_kind = @enumFromInt(1);
        try source.source_args.append(uid);
        try self.applyGrant(a, config, orb.reward.first(), &source);
        if (orb.reward.extra) |values| for (values.items) |grant| try self.applyGrant(a, config, grant, &source);
        if (current.forge_choices.items.len != choices_before) try source.updates.append(.{ .payload = .{ .pending_action = (try self.makePendingAction(a)).? } });
        try PortalEffects.onCollectedOrb(current, uid, &source);
        @import("GridFightEndorsement.zig").onCollectedOrb(current, uid, &source);
        if (config.rewards) |*rewards| @import("GridFightRolePassives.zig").onOrbOpened(current, rewards, orb.reward.orb_id);
        try source.updates.append(.{ .payload = .{ .remove_orb_uid = uid } });
        var removed = current.orbs.orderedRemove(i);
        removed.reward.deinit();
        return source;
    }
    return null;
}

pub fn grantEncounterReward(self: *Self, source: *wire.UpdateSource) !void {
    const current = &self.active.?;
    if (!current.encounter.active or current.encounter.selected_pos == 0) return;
    const choice = current.encounter.choices[current.encounter.selected_pos - 1];
    const multiplier = Config.Encounters.rewardMultiplier(current.augments.items);
    for (choice.rewards.drops()) |reward| {
        for (0..multiplier) |_| {
            const orb = try self.addOrbReward(.{ .orb_id = reward.orb_id, .item_id = reward.item_id });
            try source.updates.append(.{ .payload = .{ .add_orb = .{ .uid = orb.uid, .orb_id = orb.orb_id } } });
        }
    }
}

pub fn applyBattleEffects(self: *Self, a: std.mem.Allocator, config: Config, won: bool, progress: u32, notify: *wire.SyncUpdateResultScNotify) !usize {
    var applied = try @import("GridFightCopier.zig").onBattleEnd(self, a);
    applied += try @import("GridFightEnhance.zig").onBattleEnd(self, a);
    applied += try @import("GridFightCyrene.zig").onBattleEnd(self, a, config, won, progress, notify);
    applied += try PortalEffects.onBattleEnd(self, a, config, notify);
    applied += try EconomyEffects.applyInterestContract(self, a, config, notify);
    applied += try self.applyEffects(a, config, .battle_end, null, notify);
    applied += try NodeEffects.onBattleEnd(self, a, config, won, notify);
    applied += try self.applyEffects(a, config, if (won) .battle_win else .battle_loss, null, notify);
    if (won and progress >= 100) {
        @import("GridFightIdolGift.zig").onPerfect(&self.active.?);
        try PortalEffects.onPerfect(self, a, notify);
    }
    applied += try self.applyEffects(a, config, if (progress >= 100) .battle_perfect else .battle_not_perfect, null, notify);
    try self.flushRoleEffects(a, config, notify);
    return applied;
}

pub fn addRole(self: *Self, role_id: u32, star: u32) !RoleGrant {
    const current = if (self.active) |*value| value else return error.MissingGridFightSession;
    const pos = self.freeBenchPosition() catch |err| switch (err) {
        error.GridFightBenchFull => 0, // A full bench can still accept a merge.
        else => return err,
    };
    const incoming = Role{ .uid = current.next_role_uid, .role_id = RoleStages.resolve(current, role_id), .star = star, .pos_index = pos };
    return self.commitRolePlan(incoming, try self.planRole(incoming, null));
}

pub fn planRole(self: *const Self, incoming: Role, virtual_peer: ?Role) !RoleMerge.Plan {
    const current = &self.active.?;
    var owned: [23]Role = undefined;
    @memcpy(owned[0..current.role_count], current.roles[0..current.role_count]);
    var count = current.role_count;
    if (virtual_peer) |peer| {
        owned[count] = peer;
        count += 1;
    }
    var equipped: [23]RoleMerge.EquipmentCount = undefined;
    for (owned[0..count], 0..) |role, i| {
        equipped[i] = .{ .uid = role.uid, .count = 0 };
        for (current.equipment.items) |item| if (item.role_uid == role.uid) {
            equipped[i].count += 1;
        };
    }
    return RoleMerge.plan(&current.role_rules, owned[0..count], incoming, .{ .equipment_counts = equipped[0..count], .paired_roles = PairedRoleEffects.activePairs(current) });
}

fn commitRolePlan(self: *Self, incoming: Role, plan: RoleMerge.Plan) RoleGrant {
    const current = &self.active.?;
    var grant = RoleGrant{ .role = plan.result, .is_new = plan.incoming_added, .incoming = incoming, .merge_count = plan.step_count };
    @memcpy(grant.merge_steps[0..plan.step_count], plan.steps[0..plan.step_count]);
    @import("GridFightCopier.zig").onRoleObtained(current, incoming, std.crypto.random);
    for (plan.steps[0..plan.step_count]) |step| {
        self.recordRoleMerge(step);
        self.mergeEquipment(step);
        for (step.removed) |uid| {
            if (uid == incoming.uid) continue; // Never sent to the client.
            grant.removed[grant.removed_count] = uid;
            grant.removed_count += 1;
        }
    }
    @memcpy(current.roles[0..plan.count], plan.roles[0..plan.count]);
    current.role_count = plan.count;
    current.next_role_uid += 1;
    PairedRoleEffects.onRoleObtained(current, incoming);
    PairedRoleEffects.onRoleObtained(current, plan.result);
    if (incoming.role_id == 1013 and incoming.star == 3 and std.mem.indexOfScalar(u32, current.augments.items, 352601) != null)
        current.economy_effects.herta_rewards += 1;
    return grant;
}

// Two paid arrivals may occupy transient shop cells while the bench is full.
// Plan them together; neither virtual role may remain in the committed roster.
fn addShopMergePair(self: *Self, role_id: u32, star: u32) ![2]RoleGrant {
    const current = &self.active.?;
    const first = Role{ .uid = current.next_role_uid, .role_id = RoleStages.resolve(current, role_id), .star = star, .pos_index = 0 };
    const second = Role{ .uid = first.uid + 1, .role_id = first.role_id, .star = star, .pos_index = 0 };
    const plan = try self.planRole(second, first);
    @import("GridFightCopier.zig").onRoleObtained(current, first, std.crypto.random);
    PairedRoleEffects.onRoleObtained(current, first);
    const final = self.commitRolePlan(second, plan);
    current.next_role_uid += 1;
    return .{ .{ .role = first, .is_new = true, .incoming = first }, final };
}

// Same-version equipment supports three ordinary items plus one implant.
fn wornItems(current: *const Active, uid: u32, except_uid: u32, out: *[4]u32) ![]const u32 {
    var count: usize = 0;
    for (current.equipment.items) |item| {
        if (item.info.is_temporary or item.role_uid != uid or item.info.uid == except_uid) continue;
        if (count == out.len) return error.GridFightEquipmentSlotsFull;
        out[count] = item.info.item_id;
        count += 1;
    }
    return out[0..count];
}

// One use per game is simulator policy: the original description does not
// specify a repeat count. Block the triggering loss before death settlement.
pub fn tryLethalProtection(self: *Self, before: u32, loss: u32) bool {
    const current = &self.active.?;
    if (before == 0 or loss < before or current.economy_effects.lethal_protection_used or std.mem.indexOfScalar(u32, current.augments.items, 302801) == null) return false;
    current.economy_effects.lethal_protection_used = true;
    current.economy_effects.lethal_protection_pending = true;
    return true;
}

pub fn flushLethalProtection(self: *Self, a: std.mem.Allocator, config: Config, notify: *wire.SyncUpdateResultScNotify) !void {
    const current = &self.active.?;
    if (!current.economy_effects.lethal_protection_pending) return;
    current.economy_effects.lethal_protection_pending = false;
    var source = wire.UpdateSource.init(a);
    errdefer source.deinit();
    source.source_kind = @enumFromInt(10);
    try source.source_args.append(302801);
    try source.updates.append(.{ .payload = .{ .health = .{ .hp = current.hp, .max_hp = current.initial.player.max_hp } } });
    try self.applyGrant(a, config, .{ .gold = 80, .experience = 30 }, &source);
    try notify.sources.append(source);
}

pub fn recordHealthLoss(self: *Self, amount: u32) void {
    const current = &self.active.?;
    if (current.talents.health_loss_step != 0) current.talent_state.health_lost += amount;
    if (std.mem.indexOfScalar(u32, current.augments.items, 130501) != null) current.economy_effects.insurance_hp_lost += amount;
}

pub fn recordRoleMerge(self: *Self, step: RoleMerge.Step) void {
    const current = &self.active.?;
    @import("GridFightRolePassives.zig").onMerge(current, step.survivor);
    PairedRoleEffects.recordMerge(current, step);
    PortalEffects.recordMerge(current, step);
    if (step.survivor.role_id == 1013 and step.survivor.star == 3 and std.mem.indexOfScalar(u32, current.augments.items, 352601) != null)
        current.economy_effects.herta_rewards += 1;
    if (step.survivor.star == 3 and std.mem.indexOfScalar(u32, current.augments.items, 104001) != null) current.economy_effects.three_star_merges += 1;
    if (step.survivor.star == 2 and current.role_rules.get(step.survivor.role_id).?.rarity == 2 and std.mem.indexOfScalar(u32, current.augments.items, 201501) != null) current.economy_effects.two_cost_merges += 1;
    if (current.selected_portal_id == 125 and (step.survivor.role_id == 1306 or step.survivor.role_id == 1403)) current.economy_effects.quantum_merges += 1;
}

// Drain after complete successful grants so all incoming roles use one merge
// chain. New merges caused by an awarded role are handled by the next iteration.
pub fn syncRoleStages(self: *Self, a: std.mem.Allocator, config: Config, notify: *wire.SyncUpdateResultScNotify) !bool {
    var source = wire.UpdateSource.init(a);
    errdefer source.deinit();
    source.source_kind = @enumFromInt(10);
    try source.source_args.append(352701);
    if (!try RoleStages.afterRoleChanges(self, a, config, &source)) {
        source.deinit();
        return false;
    }
    self.active.?.shop_weights = try config.shop.?.configuredWeights(self.active.?.level, EconomyEffects.shopOptions(&self.active.?, config.activity_module_id, false));
    try source.updates.append(.{ .payload = .{ .shop = try self.makeShopUpdate(a) } });
    if (try self.makePendingAction(a)) |pending_update| try source.updates.append(.{ .payload = .{ .pending_action = pending_update } });
    try notify.sources.append(source);
    return true;
}

pub fn flushRoleEffects(self: *Self, a: std.mem.Allocator, config: Config, notify: *wire.SyncUpdateResultScNotify) !void {
    _ = try self.syncRoleStages(a, config, notify);
    while (true) {
        try self.flushRoleEffectsInner(a, config, notify);
        // A merge reward can itself upgrade Jingliu. Drain the resulting
        // stage replacement and its merge rewards before publishing the shelf.
        if (!try self.syncRoleStages(a, config, notify)) break;
    }
}

fn flushRoleEffectsInner(self: *Self, a: std.mem.Allocator, config: Config, notify: *wire.SyncUpdateResultScNotify) !void {
    const current = &self.active.?;
    try LevelEffects.checkpoint(self, a, config, notify);
    try @import("GridFightTalentEffects.zig").flushHealthRewards(self, a, config, notify);
    while (current.economy_effects.insurance_rewards_paid < current.economy_effects.insurance_hp_lost / 20) {
        var source = wire.UpdateSource.init(a);
        errdefer source.deinit();
        source.source_kind = @enumFromInt(10);
        try source.source_args.append(130501);
        try self.applyGrant(a, config, .{ .gold = 5 }, &source);
        const id = try config.rewards.?.chooseEquipment(std.crypto.random, 1, false);
        try self.applyGrant(a, config, .{ .item_id = id }, &source);
        current.economy_effects.insurance_rewards_paid += 1;
        try notify.sources.append(source);
    }
    while (current.economy_effects.three_star_merges != 0 or current.economy_effects.two_cost_merges != 0 or current.economy_effects.quantum_merges != 0 or current.economy_effects.herta_rewards != 0 or PairedRoleEffects.hasPending(current) or @import("GridFightCopier.zig").hasPending(current)) {
        if (current.economy_effects.three_star_merges != 0) {
            const count = current.economy_effects.three_star_merges;
            current.economy_effects.three_star_merges = 0;
            var source = wire.UpdateSource.init(a);
            errdefer source.deinit();
            source.source_kind = @enumFromInt(10);
            try source.source_args.append(104001);
            try self.applyGrant(a, config, .{ .gold = count * 5 }, &source);
            try notify.sources.append(source);
        }
        if (current.economy_effects.two_cost_merges != 0) {
            const count = current.economy_effects.two_cost_merges;
            current.economy_effects.two_cost_merges = 0;
            var source = wire.UpdateSource.init(a);
            errdefer source.deinit();
            source.source_kind = @enumFromInt(10);
            try source.source_args.append(201501);
            for (0..count) |_| try self.grantRoleOrOrb(a, config, 1304, 1, &source);
            try notify.sources.append(source);
        }
        if (current.economy_effects.quantum_merges != 0) {
            const count = current.economy_effects.quantum_merges;
            current.economy_effects.quantum_merges = 0;
            var source = wire.UpdateSource.init(a);
            errdefer source.deinit();
            source.source_kind = @enumFromInt(11);
            try source.source_args.append(125);
            for (0..count) |_| try self.grantRoleOrOrb(a, config, if (std.crypto.random.boolean()) 1208 else 1102, 1, &source);
            try notify.sources.append(source);
        }
        if (current.economy_effects.herta_rewards != 0) {
            const count = current.economy_effects.herta_rewards;
            current.economy_effects.herta_rewards = 0;
            var source = wire.UpdateSource.init(a);
            errdefer source.deinit();
            source.source_kind = @enumFromInt(10);
            try source.source_args.append(352601);
            for (0..count) |_| try self.grantRoleOrOrb(a, config, 1401, 1, &source);
            try notify.sources.append(source);
        }
        _ = try PairedRoleEffects.flushRewards(self, a, config, notify);
        _ = try @import("GridFightCopier.zig").flushRewards(self, a, config, notify);
    }
    if (std.mem.indexOfScalar(u32, current.augments.items, 101301) == null or current.economy_effects.duplicate_eight_paid) return;
    for (current.roles[0..current.role_count]) |target| {
        var copies: u32 = 0;
        for (current.roles[0..current.role_count]) |role| {
            if (role.role_id != target.role_id) continue;
            var value: u32 = 1;
            for (1..role.star) |_| value *= Config.RoleRules.merge_count;
            copies += value;
        }
        if (copies < 8) continue;
        var source = wire.UpdateSource.init(a);
        errdefer source.deinit();
        source.source_kind = @enumFromInt(10);
        try source.source_args.append(101301);
        try self.applyGrant(a, config, .{ .item_id = 350106 }, &source);
        current.economy_effects.duplicate_eight_paid = true;
        try notify.sources.append(source);
        break;
    }
}

pub fn mergeEquipment(self: *Self, step: RoleMerge.Step) void {
    const current = &self.active.?;
    // Survivor gear keeps priority; a donor Emblem may enable another donor's
    // TraitOnly item. Incompatible/overflow items remain owned in the bag.
    for ([_]bool{ true, false }) |emblems_first| {
        for (current.equipment.items) |*item| {
            if (item.info.is_temporary or std.mem.indexOfScalar(u32, &step.removed, item.role_uid) == null) continue;
            const row = current.equipment_rules.equipment(item.info.item_id) catch {
                item.role_uid = 0;
                continue;
            };
            if (std.mem.eql(u8, row.EquipCategory, "Emblem") != emblems_first) continue;
            item.role_uid = 0;
            var ids: [4]u32 = undefined;
            const worn = wornItems(current, step.survivor.uid, 0, &ids) catch continue;
            current.equipment_rules.validateDress(item.info.item_id, step.survivor.role_id, worn) catch continue;
            item.role_uid = step.survivor.uid;
        }
    }
}

pub fn appendRoleGrant(self: *const Self, a: std.mem.Allocator, source: *wire.UpdateSource, grant: RoleGrant) !void {
    for (grant.removed[0..grant.removed_count]) |uid| try source.updates.append(.{ .payload = .{ .remove_role_uid = uid } });
    const role = try self.makeRole(a, grant.role);
    if (grant.is_new) {
        try source.updates.append(.{ .payload = .{ .add_role = role } });
    } else try source.updates.append(.{ .payload = .{ .update_role = role } });
    // Effect grants can also reach the cap while an old shelf is still open.
    if (@import("GridFightShopStock.zig").fromCurrent(&self.active.?).remaining(grant.role.role_id) == 0)
        try source.updates.append(.{ .payload = .{ .shop = try self.makeShopUpdate(a) } });
}

pub fn freeBenchPosition(self: *const Self) !u32 {
    const current = self.active orelse return error.MissingGridFightSession;
    if (!BenchEffects.canAdd(current)) return error.GridFightBenchFull;
    for (14..23) |slot| {
        if (!BenchEffects.canOccupy(current, @intCast(slot))) continue;
        var occupied = false;
        for (current.roles[0..current.role_count]) |role| if (role.pos_index == slot) {
            occupied = true;
        };
        for (current.forges[0..current.forge_count]) |forge| if (!forge.opened and forge.pos_index == slot) {
            occupied = true;
        };
        if (!occupied) return @intCast(slot);
    }
    return error.GridFightBenchFull;
}

fn addForge(self: *Self, config: Config, forge_id: u32) !Forge.Box {
    const current = if (self.active) |*value| value else return error.MissingGridFightSession;
    const forge = config.forge orelse return error.MissingGridFightForge;
    const slot = for (current.forges[0..current.forge_count], 0..) |box, i| {
        if (box.opened) break i;
    } else current.forge_count;
    if (slot == current.forges.len) return error.GridFightForgeFull;
    const box = try forge.makeBox(std.crypto.random, forge_id, current.next_forge_uid, try self.freeBenchPosition());
    current.forges[slot] = box;
    if (slot == current.forge_count) current.forge_count += 1;
    current.next_forge_uid += 1;
    return box;
}

pub fn returnEquipment(self: *Self, item_id: u32) !@import("GridFightEquipmentInfo.zig") {
    return self.createEquipment(item_id, 0, false);
}

pub fn addEquipment(self: *Self, item_id: u32, source: u32) !@import("GridFightEquipmentInfo.zig") {
    return self.createEquipment(item_id, source, source != 6); // Elation equipment is not an ordinary gain.
}

// Forge/craft create an unpublished result; only the retained final equipment
// is a gain after recommendation-token/Basic-choice conversions finish.
fn createEquipment(self: *Self, item_id: u32, source: u32, count_gain: bool) !@import("GridFightEquipmentInfo.zig") {
    const current = if (self.active) |*value| value else return error.MissingGridFightSession;
    const info = @import("GridFightEquipmentInfo.zig"){ .uid = current.next_equipment_uid, .item_id = try EquipmentEffects.transformedItemId(current, item_id), .source_type = source };
    try current.equipment.append(.{ .info = info });
    current.next_equipment_uid += 1;
    if (count_gain) {
        @import("GridFightSmithEffects.zig").onEquipmentGained(current);
        EquipmentEffects.onEquipmentGained(current, info.uid);
    }
    return info;
}

// Forge/craft results were created without counting a gain. Resolve replacements
// before publishing or counting the retained item; 99999 selections are terminal Basic rewards.
pub fn publishEquipmentResult(self: *Self, a: std.mem.Allocator, config: Config, item: @import("GridFightEquipmentInfo.zig"), source: *wire.UpdateSource, from_forge_id: ?u32) !void {
    if (!try EquipmentEffects.onEquipmentGranted(self, a, config, item, source) and
        !try BasicChoiceEffects.onEquipmentGranted(self, a, config, item, source, from_forge_id))
    {
        try source.updates.append(.{ .payload = .{ .items = wire.ItemUpdate.init(a) } });
        try source.updates.items[source.updates.items.len - 1].get_payload_ptr(.items).?.equipment.append((item).toWire(a));
    }
    @import("GridFightSmithEffects.zig").onEquipmentPublished(&self.active.?, item.uid);
    EquipmentEffects.onEquipmentGained(&self.active.?, item.uid);
}

pub fn shopRoleAllowed(current: *const Active, role_id: u32) bool {
    if (role_id >= 15061 and role_id <= 15063 and current.role_options.resolve(role_id) != role_id) return false;
    if (RoleStages.isJingYuanFamily(role_id) and role_id != (RoleStages.currentJingYuanRoleId(current) orelse 1204)) return false;
    const role = current.role_rules.get(role_id) orelse return false;
    return role.ordinary_pool or (role.expert and std.mem.indexOfScalar(u32, current.unlocked_experts.items, role_id) != null);
}

pub const Purchase = struct { grants: [5]RoleGrant = undefined, offers: [5]Config.Shop.Offer = undefined, indices: [5]u32 = undefined, count: usize = 0 };

pub const PurchaseOrigin = enum { player, npc };

pub fn buyGoods(self: *Self, indices: []const u32, origin: PurchaseOrigin) !Purchase {
    if (self.active) |*current| if (TemporaryEffects.shopLocked(current)) return error.GridFightShopLocked;
    var previous = try self.snapshotActive();
    defer discardActive(&previous);
    errdefer self.restoreActive(&previous);
    const current = if (self.active) |*value| value else return error.MissingGridFightSession;
    var result = Purchase{};
    var auto_purchased: u8 = 0;
    for (indices) |index| {
        if (index >= current.shop_offers.len) return error.InvalidGridFightGoods;
        const bit = @as(u8, 1) << @as(u3, @intCast(index));
        // An explicit batch may already contain the automatically paired slot.
        if (auto_purchased & bit != 0) {
            auto_purchased &= ~bit;
            continue;
        }
        if (current.shop_sold & bit != 0) return error.GridFightGoodsSold;
        const offer = current.shop_offers[index];
        if (!shopRoleAllowed(current, offer.role_id)) return error.InvalidGridFightRole;
        if (!@import("GridFightShopStock.zig").fromCurrent(current).available(offer.role_id, offer.star)) return error.GridFightGoodsSold;
        const terms = try EconomyEffects.rolePurchase(current, offer);
        const price = terms.price;
        if (current.gold < price) return error.GridFightCoinNotEnough;
        const rarity = terms.rarity;
        const promote_four = terms.promote_four;
        const promote_cost = terms.promote_cost;
        const purchased_star = terms.star;
        var companion_index: ?u32 = null;
        var companion_grant: RoleGrant = undefined;
        result.grants[result.count] = self.addRole(offer.role_id, purchased_star) catch |err| pair: {
            if (err != error.GridFightBenchFull) return err;
            // The first purchase cannot fit by itself. Find the second same-star
            // arrival needed for the merge, whether the client sent one or both.
            const other = for (current.shop_offers, 0..) |candidate, slot| {
                if (slot == index or current.shop_sold & (@as(u8, 1) << @as(u3, @intCast(slot))) != 0) continue;
                if (RoleStages.resolve(current, candidate.role_id) != RoleStages.resolve(current, offer.role_id) or candidate.star != purchased_star or !shopRoleAllowed(current, candidate.role_id)) continue;
                break @as(u32, @intCast(slot));
            } else return err;
            const companion = current.shop_offers[other];
            const stock = @import("GridFightShopStock.zig");
            if (stock.copies(offer.star) + stock.copies(companion.star) > stock.fromCurrent(current).remaining(offer.role_id)) return error.GridFightGoodsSold;
            // The first purchase consumes any one-shot promotion/free credit;
            // a matching shelf star already describes the companion's real star.
            const second_price = EconomyEffects.purchasePrice(current, companion, 1);
            if (current.gold < price + second_price) return error.GridFightCoinNotEnough;
            const grants = try self.addShopMergePair(offer.role_id, purchased_star);
            companion_index = other;
            companion_grant = grants[1];
            break :pair grants[0];
        };
        result.offers[result.count] = offer;
        result.indices[result.count] = index;
        result.count += 1;
        if (promote_four) current.economy_effects.promoted_four_cost = true;
        if (promote_cost) current.economy_effects.upgraded_role_ids[rarity - 1] = offer.role_id;
        if (current.economy_effects.free_role_purchases != 0) current.economy_effects.free_role_purchases -= 1;
        current.gold -= price;
        if (price != 0) current.economy_effects.gold_spent_this_node = true;
        current.shop_sold |= bit;
        if (companion_index) |other| {
            const companion = current.shop_offers[other];
            const second_price = EconomyEffects.purchasePrice(current, companion, 0);
            result.grants[result.count] = companion_grant;
            result.offers[result.count] = companion;
            result.indices[result.count] = other;
            result.count += 1;
            if (current.economy_effects.free_role_purchases != 0) current.economy_effects.free_role_purchases -= 1;
            current.gold -= second_price;
            if (second_price != 0) current.economy_effects.gold_spent_this_node = true;
            const companion_bit = @as(u8, 1) << @as(u3, @intCast(other));
            current.shop_sold |= companion_bit;
            auto_purchased |= companion_bit;
        }
    }
    if (origin == .player) ShopFeedback.purchased(current, result.offers[0..result.count]);
    return result;
}

pub fn refreshShop(self: *Self, config: Config) !void {
    const current = if (self.active) |*value| value else return error.MissingGridFightSession;
    if (TemporaryEffects.shopLocked(current)) return error.GridFightShopLocked;
    const shop = config.shop orelse return error.MissingGridFightShop;
    const cost = if (current.shop_free_refreshes != 0) 0 else EconomyEffects.refreshCost(current);
    if (current.gold < cost) return error.GridFightCoinNotEnough;
    var offers: [5]Config.Shop.Offer = undefined;
    const weights = try shop.configuredWeights(current.level, EconomyEffects.shopOptions(current, config.activity_module_id, false));
    const previous_random = current.shop_random;
    const previous_feedback = current.shop_feedback;
    errdefer {
        current.shop_random = previous_random;
        current.shop_feedback = previous_feedback;
    }
    ShopFeedback.beforeManualRefresh(self);
    try EconomyEffects.rollShop(config, std.crypto.random, current, true, false, &offers);
    current.shop_offers = offers;
    current.shop_weights = weights;
    current.shop_sold = 0;
    // An explicit paid/free refresh replaces the locked shelf as well.
    current.shop_locked = false;
    if (current.shop_free_refreshes != 0) current.shop_free_refreshes -= 1;
    current.gold -= cost;
    if (cost != 0) current.economy_effects.gold_spent_this_node = true;
}

pub fn lockShop(self: *Self, is_locked: bool) !void {
    const current = if (self.active) |*value| value else return error.MissingGridFightSession;
    current.shop_locked = is_locked;
}

pub fn recycleRole(self: *Self, config: Config, uid: u32) !Role {
    const current = if (self.active) |*value| value else return error.MissingGridFightSession;
    const shop = config.shop orelse return error.MissingGridFightShop;
    for (current.roles[0..current.role_count], 0..) |role, index| {
        if (role.uid != uid) continue;
        const price = try shop.sellPrice(role.role_id, role.star);
        for (current.equipment.items) |*equipment| {
            if (equipment.role_uid == uid) equipment.role_uid = 0;
        }
        current.role_count -= 1;
        current.roles[index] = current.roles[current.role_count];
        current.gold += price;
        ShopFeedback.sold(current, role.role_id);
        return role;
    }
    return error.InvalidGridFightRole;
}

fn makeShop(self: *const Self, comptime Message: type, a: std.mem.Allocator) !Message {
    const current = self.active orelse return error.MissingGridFightSession;
    var result = Message.init(a);
    errdefer result.deinit();
    result.is_locked = current.shop_locked;
    result.free_refresh_times = current.shop_free_refreshes;
    result.refresh_cost = EconomyEffects.refreshCost(current);
    result.weights = wire.ShopRarityWeights.init(a);
    for (current.shop_weights) |weight| try result.weights.?.entries.append(.{ .weight = weight });
    for (current.shop_offers, 0..) |offer, i| {
        const sold = current.shop_sold & (@as(u8, 1) << @as(u3, @intCast(i))) != 0;
        if (offer.special_goods_id != 0) {
            try result.goods.append(.{ .payload = .{ .special = .{ .goods_id = offer.special_goods_id } }, .cost = offer.price, .sold = sold });
        } else try result.goods.append(.{
            .payload = .{ .role = .{ .role_id = offer.role_id, .star = offer.star } },
            .cost = if (current.economy_effects.free_role_purchases != 0) 0 else offer.price,
            .sold = sold or !shopRoleAllowed(&current, offer.role_id) or
                !@import("GridFightShopStock.zig").fromCurrent(current).available(offer.role_id, offer.star),
        });
    }
    return result;
}

pub fn makeShopState(self: *const Self, a: std.mem.Allocator) !wire.ShopState {
    return self.makeShop(wire.ShopState, a);
}
pub fn makeShopUpdate(self: *const Self, a: std.mem.Allocator) !wire.ShopUpdate {
    return self.makeShop(wire.ShopUpdate, a);
}

pub fn interestLimit(self: *const Self) u32 {
    const current = self.active orelse return 0;
    return if (current.effect_rules) |effects|
        effects.interestLimit(current.selected_portal_id, current.augments.items, current.interest_limit)
    else
        current.interest_limit;
}

pub fn convertsExperience(self: *const Self) bool {
    const current = self.active orelse return false;
    return std.mem.indexOfScalar(u32, current.augments.items, 103601) != null;
}

pub fn grantExperience(self: *Self, config: Config, amount: u32) !void {
    if (self.convertsExperience()) {
        self.active.?.gold += amount;
        return;
    }
    try self.addExperience(config, amount);
}

pub fn addExperience(self: *Self, config: Config, amount: u32) !void {
    const current = if (self.active) |*value| value else return error.MissingGridFightSession;
    const progression = config.progression orelse return error.MissingGridFightProgression;
    const limit = current.initial.player.level_limit;
    var level = current.level;
    var exp = current.exp + amount;
    var row = progression.level(level) orelse return error.MissingGridFightLevel;
    while (level < limit and row.exp_to_next != 0 and exp >= row.exp_to_next) {
        exp -= row.exp_to_next;
        level += 1;
        row = progression.level(level) orelse return error.MissingGridFightLevel;
    }
    current.shop_weights = try config.shop.?.configuredWeights(level, EconomyEffects.shopOptions(current, config.activity_module_id, false));
    current.level = level;
    current.exp = if (level >= limit) 0 else exp;
    current.equipment_population_bonus = try EquipmentEffects.populationBonus(current);
    current.role_max_num = @intCast(@max(0, @as(i64, row.role_max_num) + current.equipment_population_bonus));
    NodeEffects.onLevelChanged(current);
}

pub fn buyExpCost(self: *const Self) !u32 {
    const current = self.active orelse return error.MissingGridFightSession;
    const discount = if (current.effect_rules) |effects| effects.buyExpDiscount(current.selected_portal_id, current.augments.items, current.level) else 0;
    const base_cost = if (std.mem.indexOfScalar(u32, current.augments.items, 301801) != null) 0 else current.initial.player.buy_exp_cost -| discount;
    return base_cost + AffixEffects.buyExpPenalty(current);
}
pub fn buyExp(self: *Self, config: Config) !void {
    const current = if (self.active) |*value| value else return error.MissingGridFightSession;
    const progression = config.progression orelse return error.MissingGridFightProgression;
    const row = progression.level(current.level) orelse return error.MissingGridFightLevel;
    if (current.level >= current.initial.player.level_limit or row.exp_to_next == 0) return error.GridFightLevelMax;
    const cost = try self.buyExpCost();
    const health_cost: u32 = if (std.mem.indexOfScalar(u32, current.augments.items, 301801) != null) 6 else 0;
    if (health_cost != 0 and current.hp <= health_cost) return error.GridFightHpNotEnough;
    if (current.gold < cost) return error.GridFightCoinNotEnough;
    try self.addExperience(config, progression.buy_exp_gain);
    current.gold -= cost;
    self.recordHealthLoss(health_cost);
    current.hp -= health_cost;
    if (cost != 0) current.economy_effects.gold_spent_this_node = true;
}

pub fn updatePositions(self: *Self, request: wire.UpdatePosCsReq) !void {
    var next = self.active orelse return error.MissingGridFightSession;
    // Apply the complete move/swap before committing; both old occupied slots
    // may be destinations in the same request.
    for (request.positions.items) |position| {
        if (position.pos_index < 1 or position.pos_index > 22) return error.InvalidGridFightPosition;
        var found = false;
        for (next.roles[0..next.role_count]) |*role| {
            if (role.uid != position.uid) continue;
            if (position.pos_index <= 13 and PortalEffects.deploymentDelayed(&next, role.uid)) return error.GridFightRoleDelayed;
            role.pos_index = position.pos_index;
            found = true;
            break;
        }
        if (!found) for (next.forges[0..next.forge_count]) |*forge| {
            if (forge.uid != position.uid or forge.opened) continue;
            forge.pos_index = position.pos_index;
            found = true;
            break;
        };
        if (!found) for (next.npcs[0..next.npc_count]) |*npc| {
            if (npc.uid != position.uid) continue;
            if (position.pos_index < 5 or position.pos_index > 13) return error.InvalidGridFightPosition;
            npc.pos_index = position.pos_index;
            found = true;
            break;
        };
        if (!found) return error.InvalidGridFightPosition;
    }
    // Validate the final arrangement, after all items in a swap have moved.
    var occupied = [_]bool{false} ** 23;
    for (next.roles[0..next.role_count]) |role| {
        if (occupied[role.pos_index]) return error.GridFightPositionOccupied;
        occupied[role.pos_index] = true;
    }
    for (next.forges[0..next.forge_count]) |forge| {
        if (forge.opened) continue;
        if (occupied[forge.pos_index]) return error.GridFightPositionOccupied;
        occupied[forge.pos_index] = true;
    }
    for (next.npcs[0..next.npc_count]) |npc| {
        if (npc.pos_index > 22) continue;
        if (occupied[npc.pos_index]) return error.GridFightPositionOccupied;
        occupied[npc.pos_index] = true;
    }
    const deployed = @import("GridFightPopulationEffects.zig").deployedCount(next, next.roles[0..next.role_count]);
    if (deployed > try populationLimit(&next)) return error.GridFightPopulationFull;
    if (!BenchEffects.canArrange(self.active.?, next)) return error.GridFightBenchFull;
    @import("GridFightRoleSwitch.zig").recordDeployments(&next, self.active.?.roles[0..self.active.?.role_count], request);
    self.active = next;
}

pub fn useForge(self: *Self, request: wire.UseForgeCsReq) !@import("GridFightEquipmentInfo.zig") {
    const current = if (self.active) |*value| value else return error.MissingGridFightSession;
    for (current.forges[0..current.forge_count]) |*forge| {
        if (forge.uid != request.forge_uid) continue;
        if (forge.opened or request.selection_index >= forge.candidate_count) return error.InvalidGridFightForgeSelection;
        const chosen_id = forge.candidates[request.selection_index];
        const info = try self.createEquipment(chosen_id, 8, false);
        forge.opened = true;
        @import("GridFightEndorsement.zig").onSelected(current, forge.uid, chosen_id);
        return info;
    }
    return error.InvalidGridFightForge;
}

pub fn makeRole(self: *const Self, a: std.mem.Allocator, role: Role) !wire.RoleInfo {
    const current = self.active orelse return error.MissingGridFightSession;
    var info = wire.RoleInfo.init(a);
    errdefer info.deinit();
    info.uid = role.uid;
    info.role_id = role.role_id;
    info.star = role.star;
    info.pos_index = role.pos_index;
    try @import("GridFightProperties.zig").appendRoleProperties(a, &current, role, &info.properties);
    try @import("GridFightProperties.zig").appendEquipmentUIDs(&current, role.uid, &info.equipment_uids);
    return info;
}

// Shared by transfers/replacement and Fate task consumption of Emblems.
pub fn releaseInvalidEquipment(self: *Self, role: Role, skip_uid: u32) !void {
    const current = &self.active.?;
    var ids: [4]u32 = undefined;
    for (current.equipment.items) |*item| {
        if (item.info.is_temporary or item.role_uid != role.uid or item.info.uid == skip_uid) continue;
        const remaining = try wornItems(current, role.uid, item.info.uid, &ids);
        current.equipment_rules.validateDress(item.info.item_id, role.role_id, remaining) catch {
            item.role_uid = 0;
        };
    }
}

pub const DressResult = struct { old_role: ?Role, new_role: Role };
pub fn dressEquipment(self: *Self, request: wire.EquipDressCsReq) !DressResult {
    const current = if (self.active) |*value| value else return error.MissingGridFightSession;
    var target: ?Role = null;
    for (current.roles[0..current.role_count]) |role| if (role.uid == request.role_uid) {
        target = role;
    };
    const role = target orelse return error.InvalidGridFightRole;
    for (current.equipment.items) |*equip| {
        if (equip.info.uid != request.equipment_uid) continue;
        if (equip.info.is_temporary or equip.info.source_type == 6) return error.GridFightEquipmentCannotDress;
        var old: ?Role = null;
        for (current.roles[0..current.role_count]) |previous| if (previous.uid == equip.role_uid and previous.uid != role.uid) {
            old = previous;
        };
        if (equip.role_uid == role.uid) return error.GridFightEquipmentAlreadyDressed;
        var ids: [4]u32 = undefined;
        const incoming = try current.equipment_rules.equipment(equip.info.item_id);
        const replace_implant = @import("GridFightEquipmentRules.zig").isImplant(incoming.*);
        const worn = try wornItems(current, role.uid, equip.info.uid, &ids);
        var count: usize = 0;
        for (worn) |id| {
            const previous = try current.equipment_rules.equipment(id);
            if (replace_implant and @import("GridFightEquipmentRules.zig").isImplant(previous.*)) continue;
            ids[count] = id;
            count += 1;
        }
        // Validate before releasing the old implant; an invalid replacement
        // must not strip the target. All implants share this replacement slot.
        try current.equipment_rules.validateDress(equip.info.item_id, role.role_id, ids[0..count]);
        if (replace_implant) for (current.equipment.items) |*item| {
            if (item.role_uid != role.uid) continue;
            const previous = try current.equipment_rules.equipment(item.info.item_id);
            if (@import("GridFightEquipmentRules.zig").isImplant(previous.*)) item.role_uid = 0;
        };
        equip.role_uid = role.uid;
        // Lost Emblems/implants can release dependent TraitOnly equipment.
        try self.releaseInvalidEquipment(role, equip.info.uid);
        if (old) |previous| try self.releaseInvalidEquipment(previous, 0);
        return .{ .old_role = old, .new_role = role };
    }
    return error.InvalidGridFightEquipment;
}

pub fn makeManualSettlement(self: *const Self, a: std.mem.Allocator, activity_module_id: u32) !?wire.SettleNotify {
    if (self.active) |current| {
        if (current.settlement_pending) return null;
    }
    return self.makeSettlement(a, activity_module_id, 1);
}
pub fn makeSettlement(self: *const Self, a: std.mem.Allocator, activity_module_id: u32, reason: u32) !?wire.SettleNotify {
    const current = self.active orelse return null;
    var notify = wire.SettleNotify.init(a);
    errdefer notify.deinit();
    notify.division_id = current.division_id;
    notify.season_level = 1;
    notify.record = wire.SettleRecord.init(a);
    const record = &notify.record.?;
    record.reason = @enumFromInt(reason);
    try self.damage_history.fillRecord(a, record);
    record.rank_type = if (current.hp >= 100) 5 else if (current.hp >= 90) 4 else if (current.hp >= 70) 3 else if (current.hp >= 40) 2 else if (current.hp > 0) 1 else 0;
    record.is_over_charge_mode = current.is_over_charge_mode;
    record.context_data = try @import("GridFightReincarnator.zig").context(a, current.reincarnator_equipment orelse .{});
    record.excepted_roles = .{};
    record.statistics = wire.SettleStatistics.init(a);
    const stats = &record.statistics.?;
    stats.route_id = current.initial.node.route_id;
    stats.left_hp = current.hp;
    stats.total_coin = current.gold;
    stats.section_id = current.initial.node.section_id;
    stats.chapter_id = current.initial.node.chapter_id;
    stats.division_id = current.division_id;
    stats.total_hp = current.initial.player.max_hp;
    if (activity_module_id != 0) try stats.activity_module_ids.append(activity_module_id);
    try record.roles.ensureTotalCapacity(current.role_count);
    for (current.roles[0..current.role_count]) |role| {
        record.roles.appendAssumeCapacity(try self.makeRole(a, role));
        if (role.pos_index >= 1 and role.pos_index <= 13) {
            if (current.property_rules) |*rules| record.team_value += try rules.shop.buyPrice(role.role_id, role.star);
        }
    }
    for (current.equipment.items) |equip| try record.equipment.append((equip.info).toWire(a));
    for (current.augments.items) |id| try record.augments.append(.{ .augment_id = id });
    if (current.selected_portal_id) |id| try record.portals.append(.{ .portal_id = id });
    for (current.affix_plan.ids[0..current.affix_plan.count]) |id| try record.affixes.append(.{ .affix_id = id, .removed = AffixEffects.isRemoved(current, id) });
    return notify;
}

pub fn leaveGame(self: *Self) bool {
    const current = self.active orelse return false;
    if (!current.settlement_pending) {
        if (self.hasUnfinishedBattle()) self.active.?.preparation_ready = true;
        return false;
    }
    self.deinit();
    return true;
}

// Every reply owns its protobuf lists. Mutable game state remains in this object.
pub fn makeInfo(self: *const Self, a: std.mem.Allocator, activity_module_id: u32) !?wire.SessionInfo {
    const current = self.active orelse return null;
    const seed = current.initial;
    var info = wire.SessionInfo.init(a);
    errdefer info.deinit();
    info.modifiers = try PreparationModifiers.snapshot(a, &current);
    info.context_data = try @import("GridFightReincarnator.zig").context(a, current.reincarnator_equipment orelse .{});
    info.session_uid = current.session_uid;
    info.season_id = current.season_id;
    info.division_id = current.division_id;
    info.is_over_charge_mode = current.is_over_charge_mode;
    try info.components.ensureTotalCapacity(10);
    info.components.appendAssumeCapacity(.{ .payload = .{ .player = wire.PlayerInfo.init(a) } });
    const player = info.components.items[0].get_payload_ptr(.player).?;
    try current.equipment_tracking.appendSnapshot(a, &player.equipment_tracks);
    try player.tracked_traits.appendSlice(current.tracked_traits.items);
    player.lock_info = .{};
    player.tutorial_info = wire.TutorialInfo.init(a);
    // InitialSupply source2 must produce a positive client-side coin delta.
    // Reserve the opening balance on the server; publish it after Portal selection.
    player.gold = if (current.selected_portal_id == null) 0 else current.gold;
    player.hp = current.hp;
    player.max_hp = seed.player.max_hp;
    player.level = current.level;
    player.exp = current.exp;
    player.level_limit = seed.player.level_limit;
    player.role_max_num = try teamCapacity(&current);
    player.max_back_role_num = backCapacity(&current, player.role_max_num);
    player.max_bench_role_num = seed.player.max_bench_role_num;
    player.buy_exp_cost = try self.buyExpCost();
    player.keep_win_count = current.keep_win_count;
    player.max_interest_num = self.interestLimit();
    if (activity_module_id != 0) try player.activity_module_ids.append(activity_module_id);
    info.components.appendAssumeCapacity(.{ .payload = .{ .stage = wire.StageInfo.init(a) } });
    const stage = info.components.items[1].get_payload_ptr(.stage).?;
    stage.route_id = seed.node.route_id;
    stage.chapter_id = seed.node.chapter_id;
    stage.section_id = seed.node.section_id;
    stage.battle_statistics = .{};
    if (current.boss_waves) |bosses| {
        stage.boss_info = wire.BossInfo.init(a);
        for (bosses) |plan| {
            const monster = plan.waves[0].monsters[0];
            try stage.boss_info.?.monsters.append(.{
                .monster_id = monster.monster_id,
                .star = monster.star,
                .camp_id = plan.camp_id,
                .stage_invasion_level = seed.node.invasion_level,
            });
        }
    }
    for (seed.node.chapter_camps) |profile| try stage.camps.append(.{ .camp_id = profile.camp_id });
    for (current.affix_plan.ids[0..current.affix_plan.count]) |id| try stage.affixes.append(.{ .affix_id = id, .removed = AffixEffects.isRemoved(current, id) });
    if (current.selected_portal_id) |id| try stage.portals.append(.{ .portal_id = id });
    stage.current_node = try self.makeNode(a);
    // Sync consumes both components, including the current preparation values.
    info.components.appendAssumeCapacity(.{ .payload = .{ .context_value = wire.ContextValue.init(a) } });
    try GlobalValues.appendContext(current.global_values.items, info.components.items[2].get_payload_ptr(.context_value).?);
    info.components.appendAssumeCapacity(.{ .payload = .{ .pray_quest = try @import("GridFightFatePray.zig").manager(a, current.fate_pray_state) } });
    info.components.appendAssumeCapacity(.{ .payload = .{ .augments = wire.AugmentState.init(a) } });
    const augments = info.components.items[4].get_payload_ptr(.augments).?;
    for (current.augments.items) |id| try augments.owned.append(.{ .augment_id = id });
    info.pending_action = try self.makePendingAction(a);
    info.components.appendAssumeCapacity(.{ .payload = .{ .orbs = wire.OrbState.init(a) } });
    const orbs = info.components.items[5].get_payload_ptr(.orbs).?;
    // Like opening gold, hold bootstrap orbs until the Portal -> Preparation
    // InitialSupply. Subsequent snapshots restore all unclaimed existing UIDs.
    if (current.selected_portal_id != null) for (current.orbs.items) |orb| try orbs.orbs.append(.{ .uid = orb.uid, .orb_id = orb.reward.orb_id });
    info.components.appendAssumeCapacity(.{ .payload = .{ .team = wire.TeamState.init(a) } });
    const team = info.components.items[6].get_payload_ptr(.team).?;
    try team.roles.ensureTotalCapacity(current.role_count);
    for (current.roles[0..current.role_count]) |role| team.roles.appendAssumeCapacity(try self.makeRole(a, role));
    for (current.npcs[0..current.npc_count]) |npc| try team.npcs.append(try @import("GridFightNpc.zig").info(a, &current, npc));
    try team.forges.ensureTotalCapacity(current.forge_count);
    for (current.forges[0..current.forge_count]) |forge| {
        if (!forge.opened) team.forges.appendAssumeCapacity(try makeForge(a, forge));
    }
    info.components.appendAssumeCapacity(.{ .payload = .{ .inventory = wire.InventoryState.init(a) } });
    for (current.equipment.items) |equip| try info.components.items[7].get_payload_ptr(.inventory).?.equipment.append((equip.info).toWire(a));
    try info.components.items[7].get_payload_ptr(.inventory).?.consumables.appendSlice(current.consumables.items);
    info.components.appendAssumeCapacity(.{ .payload = .{ .shop = try self.makeShopState(a) } });
    // Append so established player/stage/context component positions stay stable.
    var traits = try TraitBonusState.snapshot(a, current.trait_bonus_counters.items, &current.battle_trait_rules);
    errdefer traits.deinit();
    try @import("GridFightElation.zig").appendPreparation(a, current.elation_state, &traits);
    try @import("GridFightCoreRole.zig").appendPreparation(a, current.core_role_state, &traits);
    try @import("GridFightHunter.zig").appendPreparation(a, current.hunter_state, &traits);
    try @import("GridFightFatePray.zig").appendPreparation(a, &current, activity_module_id, &traits);
    try @import("GridFightPartner.zig").appendPreparation(a, current.partner_state, &traits);
    try @import("GridFightRoleSwitch.zig").appendOptions(a, &current, &traits.role_options);
    info.components.appendAssumeCapacity(.{ .payload = .{ .traits = traits } });
    return info;
}

pub fn makeNode(self: *const Self, a: std.mem.Allocator) !wire.NodeInfo {
    const current = &self.active.?;
    const seed = current.initial;
    // The preparation page reads the first monster's Star before binding the
    // board and HP. Supply has no combat waves, so use the camp portrait here.
    const plan = if (current.supply.active and !current.supply.before_boss) current.campPreview() else current.monsterWaves();
    var result = wire.NodeInfo{
        .payload = .{ .battle_node = wire.BattleNodeInfo.init(a) },
        .show_augment = current.augment_required and current.selected_augment_id == null,
    };
    errdefer result.deinit();
    const node = result.get_payload_ptr(.battle_node).?;
    node.camp_id = plan.camp_id;
    node.elite_branch_option_pos = current.encounter.selected_pos;
    const choice_count: usize = if (current.encounter.active) 2 else 1;
    for (0..choice_count) |choice_index| {
        const chosen = if (current.encounter.active) current.encounter.choices[choice_index].monsters else plan;
        var choice = wire.MonsterChoice.init(a);
        errdefer choice.deinit();
        choice.option_id = if (current.encounter.active) current.encounter.choices[choice_index].option_id else seed.node.normal_option_id;
        if (current.encounter.active) {
            const rewards = &current.encounter.choices[choice_index].rewards;
            const multiplier = Config.Encounters.rewardMultiplier(current.augments.items);
            choice.bonus_drops = wire.BonusDropList.init(a);
            for (rewards.drops()) |reward| {
                try choice.bonus_drops.?.drops.append(.{ .drop_type = @enumFromInt(5), .drop_id = reward.item_id, .count = multiplier });
            }
        }
        for (chosen.waves[0..chosen.wave_count], 0..) |planned, index| {
            var wave = wire.MonsterWave.init(a);
            errdefer wave.deinit();
            wave.wave_id = @intCast(index + 1);
            for (planned.monsters[0..planned.count]) |monster| try wave.monsters.append(.{
                .monster_id = monster.monster_id,
                .star = monster.star,
                .camp_id = chosen.camp_id,
                .stage_invasion_level = seed.node.invasion_level,
            });
            try choice.waves.append(wave);
        }
        try node.monster_choices.append(choice);
    }
    return result;
}

pub const CraftResult = struct {
    consumed: [2]@import("GridFightEquipmentInfo.zig"),
    equipment: @import("GridFightEquipmentInfo.zig"),
    role: ?Role,
    smith_upgraded: bool = false,
};

pub fn craftEquipment(self: *Self, request: wire.EquipCraftCsReq) !CraftResult {
    const current = if (self.active) |*value| value else return error.MissingGridFightSession;
    const ids = request.cost_equipment_uids.items;
    if (ids.len != 2 or ids[0] == ids[1] or @intFromEnum(request.mode) > 3) return error.InvalidGridFightCraft;
    var costs: [2]Equipment = undefined;
    for (ids, 0..) |uid, n| {
        const item = for (current.equipment.items) |equipment| {
            if (equipment.info.uid == uid) break equipment;
        } else return error.InvalidGridFightEquipment;
        if (item.info.is_temporary) return error.GridFightEquipmentCannotDress;
        costs[n] = item;
    }
    const recipe = try current.equipment_rules.craftRecipe(costs[0].info.item_id, costs[1].info.item_id);
    if (recipe.item_id != request.target_item_id) return error.InvalidGridFightCraft;
    const smith_result = try @import("GridFightSmithEffects.zig").upgradedCraftResult(current, request.role_uid, recipe.item_id);
    const affix_result = try AffixEffects.craftResult(current, std.crypto.random, try EquipmentEffects.transformedItemId(current, smith_result orelse recipe.item_id));
    const result_id = affix_result.item_id;
    var target: ?Role = null;
    if (request.role_uid != 0) {
        target = for (current.roles[0..current.role_count]) |role| {
            if (role.uid == request.role_uid) break role;
        } else return error.InvalidGridFightRole;
    }
    for (costs) |item| {
        if (item.role_uid == 0) continue;
        if (request.role_uid == 0) return error.GridFightCraftCostEquipped;
        if (item.role_uid != request.role_uid) return error.GridFightCraftRoleMismatch;
    }
    if (target) |role| {
        var worn: [4]u32 = undefined;
        var count: usize = 0;
        for (current.equipment.items) |item| {
            if (item.info.is_temporary or item.role_uid != role.uid or item.info.uid == ids[0] or item.info.uid == ids[1]) continue;
            if (count == worn.len) return error.GridFightEquipmentSlotsFull;
            worn[count] = item.info.item_id;
            count += 1;
        }
        const replaces_result = std.mem.indexOfScalar(u32, current.augments.items, 331801) == null and std.mem.indexOfScalar(u32, current.augments.items, 231601) != null and std.mem.eql(u8, (try current.equipment_rules.equipment(result_id)).EquipCategory, "Craftable");
        if (!replaces_result) try current.equipment_rules.validateDress(result_id, role.role_id, worn[0..count]);
    }
    // Validation precedes mutation. Two removals leave enough existing capacity
    // for one result, so this append cannot need a larger inventory buffer.
    for (ids) |uid| {
        for (current.equipment.items, 0..) |item, i| {
            if (item.info.uid != uid) continue;
            _ = current.equipment.orderedRemove(i);
            break;
        }
    }
    const created = try self.createEquipment(result_id, 5, false); // GridFightAddItemSourceType.Craft
    current.equipment.items[current.equipment.items.len - 1].role_uid = request.role_uid;
    current.affix_effects.crafted_chapters |= affix_result.chapter_bit;
    if (smith_result != null) current.smith_effects.charges -= 1;
    return .{ .consumed = .{ costs[0].info, costs[1].info }, .equipment = created, .role = target, .smith_upgraded = smith_result != null };
}

pub const BattleSnapshot = struct {
    allocator: std.mem.Allocator,
    payload: []u8,
    battle_id: u32,
    stage_id: u32,
    result: ?i32 = null,
    result_notice: ?[]u8 = null,
    node_advanced: bool = false,
    // The board recreates carried orbs on a new Add event. Reconnects get a
    // fresh OrbState, so this display marker lives only in the current session.
    orb_cursor_at_entry: ?u32 = null,

    pub fn deinit(self: BattleSnapshot) void {
        self.allocator.free(self.payload);
        if (self.result_notice) |bytes| self.allocator.free(bytes);
    }
};

pub fn hasLiveBattle(self: *const Self) bool {
    return if (self.battle) |battle| !battle.node_advanced and !self.active.?.preparation_ready else false;
}

pub fn hasUnfinishedBattle(self: *const Self) bool {
    return if (self.battle) |battle| !battle.node_advanced and battle.result != 1 and battle.result != 2 else false;
}

pub fn clearBattle(self: *Self) void {
    if (self.battle) |battle| battle.deinit();
    self.battle = null;
}

// Takes ownership only after the reply has been queued successfully.
pub fn commitBattle(self: *Self, a: std.mem.Allocator, payload: []u8, battle_id: u32, stage_id: u32) void {
    self.clearBattle();
    self.battle = .{ .allocator = a, .payload = payload, .battle_id = battle_id, .stage_id = stage_id };
    if (self.active.?.orbs.items.len != 0) self.battle.?.orb_cursor_at_entry = self.active.?.next_orb_uid;
    self.active.?.preparation_ready = false;
    self.next_battle_id += 1;
}

pub fn cacheBattleResultNotice(self: *Self, bytes: []const u8) !void {
    const battle = if (self.battle) |*value| value else return error.MissingGridFightBattle;
    const owned = try battle.allocator.dupe(u8, bytes);
    if (battle.result_notice) |old| battle.allocator.free(old);
    battle.result_notice = owned;
}

pub fn recordBattleResult(self: *Self, battle_id: u32, stage_id: u32, end_status: i32) !void {
    const battle = if (self.battle) |*value| value else return error.MissingGridFightBattle;
    if (battle.battle_id != battle_id or battle.stage_id != stage_id) return error.GridFightBattleMismatch;
    battle.result = end_status;
    if (end_status == 1 or end_status == 2) {
        self.active.?.completed_chapter_id = self.active.?.initial.node.chapter_id;
        self.active.?.completed_section_id = self.active.?.initial.node.section_id;
    }
}

// Return to editable preparation, retaining the attempt as the retry's seed
// and monster plan. RoundBegin and entry rewards must not run a second time.
pub fn returnToPreparation(self: *Self) !void {
    const current = if (self.active) |*value| value else return error.MissingGridFightSession;
    if (current.settlement_pending) return error.InvalidGridFightChoice;
    if (self.battle == null and !current.preparation_ready) return error.InvalidGridFightChoice;
    if (!self.hasUnfinishedBattle()) self.clearBattle();
    current.preparation_ready = true;
}

pub const CompletedAdvance = enum { unchanged, advanced, route_complete };

fn appendPreparation(self: *const Self, a: std.mem.Allocator, notify: *wire.SyncUpdateResultScNotify) !void {
    try notify.sources.append(wire.UpdateSource.init(a));
    const source = &notify.sources.items[notify.sources.items.len - 1];
    source.source_kind = @enumFromInt(18);
    const current = &self.active.?;
    try source.source_args.appendSlice(&.{ current.completed_chapter_id, current.completed_section_id });
    const node = current.initial.node;
    try source.updates.append(.{ .payload = .{ .node = .{ .chapter_id = node.chapter_id, .section_id = node.section_id, .node = try self.makeNode(a) } } });
    try source.updates.append(.{ .payload = .{ .shop = try self.makeShopUpdate(a) } });
    if (try self.makePendingAction(a)) |pending| try source.updates.append(.{ .payload = .{ .pending_action = pending } });
}

// Settlement advances the route. BackToPrepare only acknowledges the later UI
// transition; it must not be required to supply the next node to the client.
pub fn advanceCompletedBattle(self: *Self, a: std.mem.Allocator, config: Config, notify: *wire.SyncUpdateResultScNotify) !CompletedAdvance {
    var completed = self.battle orelse return .unchanged;
    if (self.active.?.hp == 0 or self.active.?.settlement_pending) return .unchanged;
    if (completed.result != 1 and completed.result != 2) return .unchanged;
    if (completed.node_advanced) {
        try self.appendPreparation(a, notify);
        return .unchanged;
    }
    var previous = try self.snapshotActive();
    defer discardActive(&previous);
    errdefer self.restoreActive(&previous);
    var previous_rounds = try self.snapshotAugmentRounds();
    defer if (previous_rounds) |*rounds| rounds.deinit();
    errdefer self.restoreAugmentRounds(&previous_rounds);
    // beginNode clears the old entry. Keep its completed receipt for duplicate
    // results until the next real battle replaces it.
    self.battle = null;
    defer self.battle = completed;
    if (!try self.advanceNode(a, config)) {
        completed.node_advanced = true;
        return .route_complete;
    }
    _ = try @import("GridFightForesightEffects.zig").flush(self, a, config, notify);
    try self.prepareExtraAugments(config);
    try self.appendPreparation(a, notify);
    completed.node_advanced = true;
    return .advanced;
}

pub fn advanceNode(self: *Self, a: std.mem.Allocator, config: Config) !bool {
    const current = &self.active.?;
    const lifecycle = &config.lifecycle.?;
    const next = lifecycle.next(current.initial.node.route_id, current.initial.node.chapter_id, current.initial.node.section_id) orelse return false;
    const node = try lifecycle.node(next);
    current.initial.node.chapter_id = next.ChapterID;
    current.initial.node.section_id = next.SectionID;
    current.initial.node.stage_id = node.StageID;
    try self.beginNode(config);
    _ = a;
    return true;
}

// Test progression reuses normal node initialization and keeps owned state.
pub fn advanceTestChapter(self: *Self, config: Config) !bool {
    const current = &self.active.?;
    if (!current.initial.test_continuous_chapters or !current.preparation_ready or current.initial.node.chapter_id >= 3) return false;
    const route = try config.lifecycle.?.firstAugment(current.initial.node.route_id, current.initial.node.chapter_id + 1);
    current.initial.node.chapter_id = route.ChapterID;
    current.initial.node.section_id = route.SectionID;
    current.initial.node.stage_id = (try config.lifecycle.?.node(route)).StageID;
    try self.beginNode(config);
    return true;
}

fn hasExtraAugmentNode(self: *const Self) bool {
    const current = self.active orelse return false;
    const effects = current.effect_rules orelse return false;
    const node = current.initial.node;
    return effects.hasExtraAugmentNode(current.selected_portal_id, current.augments.items, node.chapter_id, node.section_id);
}

fn planNodeAugments(self: *const Self, config: Config, initial: Bootstrap, over_charge: bool, owned: []const u32) !std.ArrayList([3]u32) {
    const node = initial.node;
    const plan = self.augment_qualities orelse return error.MissingGridFightAugmentCandidates;
    const grade = Config.Catalog.nodeQuality(plan.items, node.chapter_id, node.section_id) orelse return error.MissingGridFightAugmentCandidates;
    return config.catalog.?.planAugments(std.crypto.random, over_charge, config.activity_module_id, node.chapter_id, [_]Config.Effects.Quality{grade} ** 3, initial.augment_max_roll_times, owned);
}

// Ordinary and extra nodes share candidate filters, rerolls and saved plans.
fn prepareNodeAugments(self: *Self, config: Config) !void {
    const current = &self.active.?;
    current.augment_roll_times = .{ 0, 0, 0 };
    const extra_node = self.hasExtraAugmentNode();
    current.augment_required = config.catalog.?.isAugmentNode(current.initial.node.route_id, current.initial.node.chapter_id, current.initial.node.section_id) or extra_node;
    if (try @import("GridFightForesightEffects.zig").prepareNode(self, config)) {
        if (self.augment_rounds) |*rounds| rounds.deinit();
        self.augment_rounds = null;
        return;
    }
    if (current.augment_required and !current.initial.test_mode and
        PortalEffects.changesAugmentOffers(current.selected_portal_id, current.augments.items.len))
        return PortalEffects.prepareAugments(self, config);
    var new_rounds: ?std.ArrayList([3]u32) = null;
    errdefer if (new_rounds) |*rounds| rounds.deinit();
    current.augment_choice_count = 3;
    if (current.augment_required) {
        if (current.initial.test_mode) {
            current.augment_choice_count = 0;
            for (config.bootstrap.?.test_mode.augment_choices) |id| {
                if (std.mem.indexOfScalar(u32, current.augments.items, id) != null) continue;
                current.augment_choices[current.augment_choice_count] = id;
                current.augment_choice_count += 1;
            }
        }
        // Fixed tests usually provide only three IDs. Once they are all owned,
        // an extra selection still needs new candidates. Ordinary test nodes
        // retain their fixed-only behavior and the configured reroll limit.
        if (!current.initial.test_mode or (extra_node and current.augment_choice_count == 0)) {
            current.augment_choice_count = 3;
            new_rounds = try self.planNodeAugments(config, current.initial, current.is_over_charge_mode, current.augments.items);
            current.augment_choices = new_rounds.?.items[0];
        }
        current.augment_required = current.augment_choice_count != 0;
    }
    if (self.augment_rounds) |*rounds| rounds.deinit();
    self.augment_rounds = new_rounds;
    new_rounds = null;
}

fn prepareSupply(self: *Self, config: Config) !void {
    const current = &self.active.?;
    const node = current.initial.node;
    const stage = try config.battle_config.?.stage(node.route_id, node.chapter_id, node.section_id);
    const before_boss = current.selected_portal_id == 107 and stage.is_boss;
    if (@import("GridFightEntertainment.zig").replaces(current.node_effects.entertainment, node.chapter_id, node.section_id) or (!std.mem.eql(u8, stage.node_type, "Supply") and !before_boss)) {
        current.supply.active = false;
        return;
    }
    var planned = try Config.Supply.rollWithOptions(std.crypto.random, Config.Supply.settingsFor(current, config.supply), &config.shop.?, &config.rewards.?, config.activity_module_id, current.unlocked_experts.items, RoleStages.currentJingYuanRoleId(current), current.role_options);
    for (planned.candidates[0..planned.count]) |*candidate| candidate.role_id = RoleStages.resolve(current, candidate.role_id);
    Config.Supply.inherit(&planned, current.supply);
    planned.before_boss = before_boss;
    current.supply = planned;
}

pub fn rerollSupply(self: *Self, config: Config, request: wire.HandlePendingActionCsReq) !bool {
    const current = if (self.active) |*value| value else return error.MissingGridFightSession;
    if (request.get_payload(.reroll_supply) == null or !current.supply.active or !current.round_begin_handled or request.action_id != current.action_base + 4) return error.InvalidGridFightChoice;
    if (current.supply.refresh_count >= current.supply.max_refreshes) return false;
    var planned = try Config.Supply.rollWithOptions(std.crypto.random, Config.Supply.settingsFor(current, config.supply), &config.shop.?, &config.rewards.?, config.activity_module_id, current.unlocked_experts.items, RoleStages.currentJingYuanRoleId(current), current.role_options);
    planned.refresh_count = current.supply.refresh_count + 1;
    for (planned.candidates[0..planned.count]) |*candidate| candidate.role_id = RoleStages.resolve(current, candidate.role_id);
    Config.Supply.inherit(&planned, current.supply);
    current.supply = planned;
    return true;
}

pub fn selectSupply(self: *Self, a: std.mem.Allocator, config: Config, request: wire.HandlePendingActionCsReq, source: *wire.UpdateSource) !void {
    const current = if (self.active) |*value| value else return error.MissingGridFightSession;
    const selection = request.get_payload(.select_supply) orelse return error.InvalidGridFightChoice;
    if (!current.supply.active or !current.round_begin_handled or request.action_id != current.action_base + 4 or selection.indices.items.len != current.supply.select_count or selection.indices.items.len != 1) return error.InvalidGridFightChoice;
    const index = selection.indices.items[0];
    if (index == 0 or index > current.supply.count) return error.InvalidGridFightChoice;
    const candidate = current.supply.candidates[index - 1];
    source.source_kind = @enumFromInt(17);
    try source.source_args.append(index);
    try self.grantSupplyCandidate(a, config, candidate, source);
    current.supply.last_action_id = request.action_id;
    current.supply.last_index = index;
    current.supply.active = false;
    if (!current.supply.before_boss) {
        current.completed_chapter_id = current.initial.node.chapter_id;
        current.completed_section_id = current.initial.node.section_id;
    }
}

fn grantSupplyCandidate(self: *Self, a: std.mem.Allocator, config: Config, candidate: Config.Supply.Candidate, source: *wire.UpdateSource) !void {
    // Supply pairs a role with loose equipment. Only the role waits in an
    // orb when the bench is full, so the gear is usable straight away.
    try self.grantRoleOrOrb(a, config, candidate.role_id, 1, source);
    for (candidate.equipment_ids) |id| {
        if (id == 0) continue;
        const item_id = try EquipmentEffects.transformedItemId(&self.active.?, id);
        _ = try self.grantEquipment(a, config, item_id, source, .ordinary);
    }
}

pub fn applySupplyEntryEffects(self: *Self, a: std.mem.Allocator, config: Config, notify: *wire.SyncUpdateResultScNotify) !usize {
    const current = &self.active.?;
    if (!current.supply.active or current.supply.final_gold_paid or std.mem.indexOfScalar(u32, current.augments.items, 100601) == null) return 0;
    const node = current.initial.node;
    for (config.lifecycle.?.routes.value) |route| {
        if (route.ID != node.route_id or route.ChapterID < node.chapter_id or (route.ChapterID == node.chapter_id and route.SectionID <= node.section_id)) continue;
        const future = try config.lifecycle.?.node(route);
        if (@import("GridFightEntertainment.zig").replaces(current.node_effects.entertainment, route.ChapterID, route.SectionID)) continue;
        if (std.mem.eql(u8, future.NodeType, "Supply") or (current.selected_portal_id == 107 and std.mem.eql(u8, future.NodeType, "Boss"))) return 0;
    }
    try notify.sources.append(wire.UpdateSource.init(a));
    const source = &notify.sources.items[notify.sources.items.len - 1];
    source.source_kind = @enumFromInt(10);
    try source.source_args.append(100601);
    try self.applyGrant(a, config, .{ .gold = 30 }, source);
    current.supply.final_gold_paid = true;
    return 1;
}

pub fn applySupplySelectionEffects(self: *Self, a: std.mem.Allocator, config: Config, notify: *wire.SyncUpdateResultScNotify) !void {
    const current = &self.active.?;
    const selected = current.supply.last_index - 1;
    for (Config.Supply.all_ids, Config.Supply.all_limits, 0..) |id, limit, effect| {
        if (std.mem.indexOfScalar(u32, current.augments.items, id) == null or current.supply.all_used[effect] >= limit) continue;
        try notify.sources.append(wire.UpdateSource.init(a));
        const source = &notify.sources.items[notify.sources.items.len - 1];
        source.source_kind = @enumFromInt(10);
        try source.source_args.append(id);
        for (current.supply.candidates[0..current.supply.count], 0..) |candidate, i| if (i != selected) try self.grantSupplyCandidate(a, config, candidate, source);
        current.supply.all_used[effect] += 1;
    }
    for ([_]u32{ 100701, 100702 }) |id| {
        if (std.mem.indexOfScalar(u32, current.augments.items, id) == null or current.supply.count <= 1) continue;
        var index = std.crypto.random.uintLessThan(usize, current.supply.count - 1);
        if (index >= selected) index += 1;
        try notify.sources.append(wire.UpdateSource.init(a));
        const source = &notify.sources.items[notify.sources.items.len - 1];
        source.source_kind = @enumFromInt(10);
        try source.source_args.append(id);
        try self.grantSupplyCandidate(a, config, current.supply.candidates[index], source);
    }
    try FixedRoleEffects.afterSupply(self, a, config, notify);
}

pub fn advanceSupply(self: *Self, a: std.mem.Allocator, config: Config) !bool {
    if (self.active.?.supply.before_boss) return true;
    const receipt = self.battle;
    self.battle = null;
    defer self.battle = receipt;
    return self.advanceNode(a, config);
}

fn beginNode(self: *Self, config: Config) !void {
    const current = &self.active.?;
    current.shop_random.intent.advanceNode();
    current.economy_effects.previous_node_spent_gold = current.economy_effects.gold_spent_this_node;
    current.economy_effects.gold_spent_this_node = false;
    current.action_base += 4;
    current.encounter = try generateEncounter(current.augments.allocator, config, current.season_id, current.initial, current.augments.items, current.selected_portal_id, current.node_effects.entertainment, current.is_over_charge_mode);
    current.monster_waves = if (current.encounter.active) current.encounter.choices[0].monsters else try generateMonsterWaves(config, current.season_id, current.initial.node, current.boss_waves, current.is_over_charge_mode, current.node_effects.entertainment, current.selected_portal_id, AffixEffects.isActive(current, 4013));
    current.selected_augment_id = null;
    try self.prepareSupply(config);
    try self.prepareNodeAugments(config);
    current.round_begin_handled = false;
    current.preparation_ready = false;
    try EconomyEffects.beginPreparation(&config.shop.?, std.crypto.random, current, config.activity_module_id);
    try self.refreshShopFree(config);
    current.shop_locked = false;
    self.clearBattle();
}
// The first shelf predates Portal selection. Apply a concept bias or begin the
// first rotation phase without spending or advancing manual refresh counters.
pub fn preparePortalShop(self: *Self, config: Config) !bool {
    const current = if (self.active) |*value| value else return error.MissingGridFightSession;
    if (current.selected_portal_id == 121) {
        var options = EconomyEffects.shopOptions(current, config.activity_module_id, false);
        options.market_vitality = false;
        var offers = current.shop_offers;
        const changed = try config.shop.?.applyStarChance(std.crypto.random, current.level, options, &offers, current.shop_sold);
        current.shop_offers = offers;
        return changed;
    }
    if (current.selected_portal_id == 114) {
        if (current.economy_effects.rotating_rarity != 0) return false;
        try EconomyEffects.beginPreparation(&config.shop.?, std.crypto.random, current, config.activity_module_id);
    } else if (config.shop.?.portalBias(current.selected_portal_id) == null) return false;
    try self.refreshShopFree(config);
    return true;
}

pub fn refreshShopFree(self: *Self, config: Config) !void {
    const current = &self.active.?;
    var offers: [5]Config.Shop.Offer = undefined;
    const options = EconomyEffects.shopOptions(current, config.activity_module_id, false);
    const weights = try config.shop.?.configuredWeights(current.level, options);
    try EconomyEffects.rollShop(config, std.crypto.random, current, false, true, &offers);
    current.shop_offers = offers;
    current.shop_weights = weights;
    current.shop_sold = 0;
}

pub fn settlementReply(self: *const Self, a: std.mem.Allocator, config: Config) !?wire.SettleNotify {
    const current = self.active orelse return null;
    var notify = (try self.makeSettlement(a, config.activity_module_id, current.settlement_reason)).?;
    notify.earned_exp_base = current.settlement_exp;
    notify.season_exp = self.season_exp;
    notify.season_level = config.lifecycle.?.seasonLevel(self.season_exp);
    notify.weekly_score = self.weekly_score;
    notify.talent_coin = self.talent_coin;
    return notify;
}
pub fn settleGame(self: *Self, a: std.mem.Allocator, config: Config, reason: u32) !?wire.SettleNotify {
    const current = if (self.active) |*value| value else return null;
    if (current.settlement_pending) return null;
    const gain = try config.lifecycle.?.reward(current.division_id, current.is_over_charge_mode, current.completed_chapter_id, current.completed_section_id);
    current.settlement_reason = reason;
    current.settlement_exp = gain.exp;
    current.settlement_score = gain.weekly_score;
    self.season_exp += gain.exp;
    self.weekly_score += gain.weekly_score;
    current.settlement_pending = true;
    self.previous_first_chapter_cleared = current.talent_state.cleared_first or current.completed_chapter_id > 1;
    @import("GridFightReincarnator.zig").capture(self);
    return self.settlementReply(a, config);
}

pub fn appendConsumable(a: std.mem.Allocator, source: *wire.UpdateSource, item: wire.ConsumableInfo, change: i32) !void {
    try source.updates.append(.{ .payload = .{ .items = wire.ItemUpdate.init(a) } });
    try source.updates.items[source.updates.items.len - 1].get_payload_ptr(.items).?.consumables.append(.{
        .item_id = item.item_id,
        .group_id = item.group_id,
        .count = item.count,
        .delay_round = item.delay_round,
        .change = change,
    });
}
pub fn addConsumable(self: *Self, config: Config, id: u32) !wire.ConsumableInfo {
    const row = config.consumables.?.get(id) orelse return error.InvalidGridFightConsumable;
    const current = &self.active.?;
    if (row.IfStack) for (current.consumables.items) |*item| {
        if (item.item_id == id and item.delay_round == 0) {
            item.count += 1;
            return item.*;
        }
    };
    const item = wire.ConsumableInfo{ .item_id = id, .group_id = current.next_consumable_group, .count = 1 };
    try current.consumables.append(item);
    current.next_consumable_group += 1;
    return item;
}
