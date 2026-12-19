//! Owned values and heap storage for one GridFight run.
//! Rule tables are borrowed from Config; clone/deinit own runtime lists only.
const std = @import("std");
const wire = @import("protocol").client.grid_fight;
const Config = @import("GridFightConfig.zig");
const Bootstrap = @import("GridFightBootstrap.zig");
const Rewards = @import("GridFightRewards.zig");
const Forge = @import("GridFightForge.zig");
const RoleChoices = @import("GridFightRoleChoices.zig");
const RoleStages = @import("GridFightRoleStages.zig");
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
const PrankEffects = @import("GridFightPrankEffects.zig");
const BattleSkipEffects = @import("GridFightBattleSkipEffects.zig");
const PortalEffects = @import("GridFightPortalEffects.zig");
const GlobalValues = @import("GridFightGlobalValues.zig");
const TraitBonusState = @import("GridFightTraitBonusState.zig");
const AugmentChoices = @import("GridFightAugmentChoices.zig");
pub const ExtraAugmentChoice = AugmentChoices.Choice;
pub const ForgeChoice = RoleChoices.Choice;
const RoleMerge = @import("GridFightRoleMerge.zig");
pub const Role = RoleMerge.Role;
pub const Npc = @import("GridFightNpc.zig").Entry;
pub const Orb = struct { uid: u32, reward: Rewards.Reward, moonbox_trait_reward: bool = false };
pub const Equipment = struct {
    info: @import("GridFightEquipmentInfo.zig"),
    role_uid: u32 = 0,
    chip_activated: bool = false,
    ultra_activated: bool = false,
    copier_progress: u32 = 0,
    copier_pending: u32 = 0,
    copier_role_id: u32 = 0,
    dice_action_base: u32 = 0,
    dice_role_uid: u32 = 0,
    dice_parent_uid: u32 = 0,
    gold_bag_coins_remaining: u32 = 0,
    gold_bag_next_ms: i64 = 0,
    node_income_action_base: ?u32 = null,
    crown_progress: u32 = 0,
    crown_action_base: u32 = 0,
};
const Self = @This();

session_uid: u32,
season_id: u32,
division_id: u32,
is_over_charge_mode: bool,
initial: Bootstrap,
talents: @import("GridFightTalents.zig").Active = .{},
talent_state: @import("GridFightTalentEffects.zig").State = .{},
dream_stage: @import("GridFightDreamStage.zig").Progress = .{},
monster_waves: ?Config.MonsterWaves.Plan = null,
// Freeze all chapter bosses once so route previews match later battles.
boss_waves: ?[3]Config.MonsterWaves.Plan = null,
encounter: Config.Encounters.State = .{},
supply: Config.Supply.State = .{},
// Read-only rule storage is owned by the config cache, which outlives this game.
role_rules: Config.RoleRules,
equipment_rules: Config.EquipmentRules,
effect_rules: ?Config.Effects = null,
battle_trait_rules: Config.BattleTraits,
property_rules: ?@import("GridFightProperties.zig").Rules = null,
equipment_effects: @import("GridFightEquipmentEffects.zig").State = .{},
equipment_tracking: @import("GridFightEquipTracking.zig") = .{},
tracked_traits: std.ArrayListUnmanaged(u32) = .{},
elation_state: @import("GridFightElation.zig").State = .{},
core_role_state: @import("GridFightCoreRole.zig").State = .{},
weakening_state: @import("GridFightWeakening.zig").State = .{},
enhance_state: @import("GridFightEnhance.zig").State = .{},
recommended_equipment_state: @import("GridFightEquipmentChoices.zig").State = .{},
cyrene_state: @import("GridFightCyrene.zig").State = .{},
reincarnator_equipment: ?@import("GridFightReincarnator.zig").EquipmentSet = null,
shop_random: @import("GridFightShopRandom.zig") = .{},
shop_feedback: ShopFeedback.State = .{},
fate_pray_state: @import("GridFightFatePray.zig").State = .{},
partner_state: @import("GridFightPartner.zig").State = .{},
hunter_state: @import("GridFightHunter.zig").State = .{},
node_effects: NodeEffects.State = .{},
portal_effects: PortalEffects.State = .{},
global_values: std.ArrayList(GlobalValues.Entry),
pending_traffic: u32 = 0,
trait_bonus_counters: std.ArrayList(TraitBonusState.Entry),
trait_bonus_plans: std.ArrayList(TraitBonusState.Plan),
temporary_effects: TemporaryEffects.State = .{},
level_effects: LevelEffects.State = .{},
fixed_role_effects: FixedRoleEffects.State = .{},
endorsement_state: @import("GridFightEndorsement.zig").State = .{},
timed_shop: @import("GridFightTimedShop.zig").State = .{},
chapter_shop_effects: ChapterShopEffects.State = .{},
bench_effects: BenchEffects.State = .{},
prank_effects: PrankEffects.State = .{},
battle_skip_effects: BattleSkipEffects.State = .{},
economy_effects: EconomyEffects.State = .{},
orb_contracts: @import("GridFightOrbContracts.zig").State = .{},
daylight_effects: @import("GridFightDaylightEffects.zig").State = .{},
smith_effects: @import("GridFightSmithEffects.zig").State = .{},
paired_role_effects: PairedRoleEffects.State = .{},
role_stages: RoleStages.State = .{},
role_options: @import("GridFightRoleSwitch.zig").State = .{},
foresight_effects: @import("GridFightForesightEffects.zig").State = .{},
gold: u32,
keep_win_count: u32 = 0,
// Only actual acquisitions charge quality. Free Foresight nodes are exempt;
// this scalar follows the ordinary Active snapshot and save contract.
augment_enemy_difficulty: u32 = 0,
// Mode/config base; owned strategy modifiers are derived by interestLimit.
interest_limit: u32 = 5,
hp: u32,
level: u32,
role_max_num: u32,
equipment_population_bonus: i32 = 0,
npcs: [24]Npc = [_]Npc{.{}} ** 24,
npc_count: usize = 0,
npc_effects: @import("GridFightNpc.zig").State = .{},
perfect_substitute_uses: u32 = 0,
shop_offers: [5]Config.Shop.Offer,
shop_weights: [5]u32,
shop_sold: u8 = 0,
shop_locked: bool = false,
shop_free_refreshes: u32 = 0,
shop_refresh_cost: u32,
exp: u32 = 0,
selected_augment_id: ?u32 = null, // Current selection action, not ownership.
augments: std.ArrayList(u32),
forge_choices: std.ArrayList(ForgeChoice),
extra_augment_choices: std.ArrayList(ExtraAugmentChoice),
unlocked_experts: std.ArrayList(u32),
once_effects: std.ArrayList(Config.Effects.OnceEffect),
next_choice_action_id: u32 = 1000,
selected_portal_id: ?u32 = null,
// Preserve the submitted choice when Blue Ocean selects another environment.
portal_selection_id: ?u32 = null,
portal_choices: [3]u32,
portal_roll_times: u32 = 0,
augment_choices: [3]u32,
augment_choice_count: usize = 3,
augment_roll_times: [3]u32 = .{ 0, 0, 0 },
augment_required: bool = false,
settlement_pending: bool = false,
settlement_reason: u32 = 1,
settlement_exp: u32 = 0,
settlement_score: u32 = 0,
action_base: u32 = 0,
completed_chapter_id: u32 = 0,
completed_section_id: u32 = 0,
last_progress_percent: u32 = 0,
round_begin_handled: bool = false,
preparation_ready: bool = false,
orbs: std.ArrayList(Orb),
next_orb_uid: u32 = 1,
affix_plan: Config.Difficulty.Plan,
removed_affix_id: u32 = 0,
affix_effects: AffixEffects.State = .{},
// Owned-state storage covers board and bench; role_max_num limits deployment.
roles: [22]Role = undefined,
forges: [22]Forge.Box,
next_forge_uid: u32 = 1000,
forge_count: usize = 0,
equipment: std.ArrayList(Equipment),
consumables: std.ArrayList(wire.ConsumableInfo),
next_consumable_group: u32 = 1,
role_count: usize = 0,
next_role_uid: u32 = 100,
next_equipment_uid: u32 = 2000,

pub fn monsterWaves(self: *const Self) Config.MonsterWaves.Plan {
    if (self.monster_waves) |plan| {
        return if (AffixEffects.isActive(self, 4013)) Config.MonsterWaves.withTimeAssassin(plan) else plan;
    }
    return self.campPreview();
}

// The chapter roll stores one ordinary monster for the camp's portrait.
pub fn campPreview(self: *const Self) Config.MonsterWaves.Plan {
    const node = self.initial.node;
    var plan = Config.MonsterWaves.Plan{ .camp_id = node.camp().camp_id, .wave_count = 1 };
    plan.waves[0].count = 1;
    plan.waves[0].monsters[0] = .{ .monster_id = node.camp().monster_id, .star = node.star };
    return plan;
}

// Keep all generated entries for client display and settlement history;
// project only active IDs when constructing battle effects.
pub fn activeAffixIds(self: *const Self, storage: *[4]u32) []const u32 {
    var count: usize = 0;
    for (self.affix_plan.ids[0..self.affix_plan.count]) |id| {
        if (AffixEffects.isRemoved(self, id)) continue;
        storage[count] = id;
        count += 1;
    }
    return storage[0..count];
}

fn deinitOrbs(orbs: *std.ArrayList(Orb)) void {
    for (orbs.items) |*orb| orb.reward.deinit();
    orbs.deinit();
}
fn cloneOrbs(orbs: std.ArrayList(Orb)) !std.ArrayList(Orb) {
    var copy = std.ArrayList(Orb).init(orbs.allocator);
    errdefer deinitOrbs(&copy);
    for (orbs.items) |orb| {
        var entry = orb;
        entry.reward = try orb.reward.clone();
        copy.append(entry) catch |err| {
            entry.reward.deinit();
            return err;
        };
    }
    return copy;
}

// A rollback copy owns its lists independently of the live run.
pub fn clone(self: *const Self) !Self {
    var saved = self.*;
    saved.equipment_tracking = try self.equipment_tracking.clone();
    errdefer saved.equipment_tracking.deinit();
    saved.tracked_traits = try self.tracked_traits.clone(self.augments.allocator);
    errdefer saved.tracked_traits.deinit(self.augments.allocator);
    saved.equipment = try saved.equipment.clone();
    errdefer saved.equipment.deinit();
    saved.orbs = try cloneOrbs(saved.orbs);
    errdefer deinitOrbs(&saved.orbs);
    saved.augments = try saved.augments.clone();
    errdefer saved.augments.deinit();
    saved.consumables = try saved.consumables.clone();
    errdefer saved.consumables.deinit();
    saved.forge_choices = try saved.forge_choices.clone();
    errdefer saved.forge_choices.deinit();
    saved.extra_augment_choices = try saved.extra_augment_choices.clone();
    errdefer saved.extra_augment_choices.deinit();
    saved.unlocked_experts = try saved.unlocked_experts.clone();
    errdefer saved.unlocked_experts.deinit();
    saved.once_effects = try saved.once_effects.clone();
    errdefer saved.once_effects.deinit();
    saved.trait_bonus_counters = try saved.trait_bonus_counters.clone();
    errdefer saved.trait_bonus_counters.deinit();
    saved.trait_bonus_plans = try TraitBonusState.clonePlans(saved.trait_bonus_plans.allocator, saved.trait_bonus_plans.items);
    errdefer TraitBonusState.deinitPlans(&saved.trait_bonus_plans);
    saved.global_values = try GlobalValues.clone(saved.global_values.allocator, saved.global_values.items);
    return saved;
}

pub fn deinit(self: *Self) void {
    self.tracked_traits.deinit(self.augments.allocator);
    self.equipment_tracking.deinit();
    self.equipment.deinit();
    self.consumables.deinit();
    deinitOrbs(&self.orbs);
    self.augments.deinit();
    self.forge_choices.deinit();
    self.extra_augment_choices.deinit();
    self.unlocked_experts.deinit();
    self.once_effects.deinit();
    GlobalValues.deinit(&self.global_values);
    self.trait_bonus_counters.deinit();
    TraitBonusState.deinitPlans(&self.trait_bonus_plans);
}
