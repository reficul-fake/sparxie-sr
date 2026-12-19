//! Cross-battle trait counters, participation gains and frozen Orb plans.
//! Native uploads are absolute snapshots; completed-battle gains merge once.
//! Material payout remains owned by GridFightTraitRewards.
const std = @import("std");
const Protocol = @import("protocol").client;
const Grid = Protocol.grid_fight_battle;
const Prep = Protocol.grid_fight;
const Pve = Protocol.pve_battle_result;
const BattleTraits = @import("GridFightBattleTraits.zig");
const Rewards = @import("GridFightRewards.zig");

pub const Entry = struct {
    trait_id: u32,
    effect_id: u32,
    counter: u32,
};

pub fn counter(values: []const Entry, trait_id: u32, effect_id: u32) u32 {
    for (values) |entry| {
        if (entry.trait_id == trait_id and entry.effect_id == effect_id) return entry.counter;
    }
    return 0;
}

fn upsert(values: *std.ArrayList(Entry), entry: Entry) !void {
    for (values.items) |*saved| {
        if (saved.trait_id != entry.trait_id or saved.effect_id != entry.effect_id) continue;
        saved.counter = entry.counter;
        return;
    }
    try values.append(entry);
}

fn uploadedCounter(rules: *const BattleTraits, trait_id: u32, effect: Pve.OBIMHNFFLEM) ?Entry {
    if (effect.AFNHANNCAMC.items.len != 1) return null;
    if (!rules.isParentBonusEffect(trait_id, effect.ODCKBAEKGJG)) return null;
    return .{
        .trait_id = trait_id,
        .effect_id = effect.ODCKBAEKGJG,
        .counter = effect.AFNHANNCAMC.items[0],
    };
}

/// Replace explicitly reported scalars. Missing traits/effects and malformed
/// scalar lists do not reset previous progress. [0] is an explicit zero snapshot.
pub fn capture(values: *std.ArrayList(Entry), rules: *const BattleTraits, uploaded: []const Pve.ADHGIJPHLEB) !void {
    for (uploaded) |trait| {
        for (trait.NBDHLNFOENM.items) |effect| {
            const entry = uploadedCounter(rules, trait.MJIMFDKFGDE, effect) orelse continue;
            try upsert(values, entry);
        }
    }
}

// These two gains are awarded after participation, while the installed
// abilities consume the saved level/essence rather than granting that income.
// Read frozen entry state; an uploaded absolute count and this deterministic
// increment describe the same battle, so take the larger total, never add both.
pub fn settleParticipation(values: *std.ArrayList(Entry), rules: *const BattleTraits, equipment_rules: anytype, entered: *const Grid.GridFightInfo, perfect: bool, moonbox_bonus: f64) !void {
    for (entered.traits.items) |trait| {
        if (trait.active_layer == 0 or (trait.team_trait_id != 1008 and trait.team_trait_id != 1012)) continue;
        const effect_id: u32 = if (trait.team_trait_id == 1008) 10081 else 10121;
        const start = for (trait.effects.items) |effect| {
            if (effect.effect_id == effect_id) if (effect.get_payload(.bonus_counter)) |state| break state.counter;
        } else continue;
        const parameter = rules.effectParameter(effect_id, trait.active_layer, 0) orelse return error.MissingGridFightTraitBonusParameters;
        const addition = for (rules.bonus_add_rules.value) |row| {
            if (row.ID == effect_id) break row;
        } else return error.MissingGridFightTraitBonusParameters;
        if (addition.ParamList.len < 2) return error.MissingGridFightTraitBonusParameters;
        var gain: f64 = undefined;
        if (trait.team_trait_id == 1012) {
            // Simulation: Moonbox increases the perfect-clear yield. Compare
            // against the uploaded total below, never multiply that total.
            gain = parameter;
            if (perfect) gain *= @as(f64, @floatFromInt(addition.ParamList[1])) * (1 + moonbox_bonus);
        } else {
            var weight: u32 = addition.ParamList[1];
            for (entered.roles.items) |role| for (role.equipment.items) |item| {
                weight += try equipmentWeight(equipment_rules, item.item_id, addition.ParamList[0]);
            };
            for (entered.npcs.items) |npc| for (npc.equipment.items) |item| {
                weight += try equipmentWeight(equipment_rules, item.item_id, addition.ParamList[0]);
            };
            weight += try elationEquipmentWeight(rules, equipment_rules, entered, addition.ParamList[0]);
            gain = parameter * @as(f64, @floatFromInt(weight));
        }
        const expected = start + @as(u32, @intFromFloat(@round(gain)));
        try upsert(values, .{ .trait_id = trait.team_trait_id, .effect_id = effect_id, .counter = @max(expected, counter(values.items, trait.team_trait_id, effect_id)) });
    }
}
// Native D201B60: Basic/Material score one unit; other equipment scores
// two, except the two random-item gloves (their generated items count instead).
fn equipmentWeight(rules: anytype, item_id: u32, unit: u32) !u32 {
    const row = try rules.equipment(item_id);
    if (std.mem.eql(u8, row.EquipCategory, "Basic") or std.mem.eql(u8, row.EquipCategory, "Material")) return unit;
    if (std.mem.eql(u8, row.EquipFunc, "CraftableThiefGlove") or std.mem.eql(u8, row.EquipFunc, "RadiantThiefGlove")) return 0;
    return 2 * unit;
}
// Aha's unlocked slots are a separate owner from heroes/NPCs. Native forecast
// includes both its initial materials and real composites still in those slots.
fn elationEquipmentWeight(rules: *const BattleTraits, equipment_rules: anytype, entered: *const Grid.GridFightInfo, unit: u32) !u32 {
    const trait = for (entered.traits.items) |*value| {
        if (value.team_trait_id == 2012 and value.active_layer != 0) break value;
    } else return 0;
    const state = for (trait.effects.items) |effect| {
        if (effect.get_payload(.elation)) |value| break value;
    } else return 0;
    const template = for (rules.elation_templates.value) |row| {
        if (row.ID == state.template_id) break row;
    } else return error.MissingGridFightElationTemplate;
    const enabled: usize = @intFromFloat(rules.effectParameter(20121, trait.active_layer, 0) orelse return error.MissingGridFightElationTemplate);
    var total: u32 = 0;
    for (0..@min(enabled, template.PreEquipList.len)) |index| {
        const slot = for (state.slots.items) |saved| {
            if (saved.index == index) break saved;
        } else {
            total += try equipmentWeight(equipment_rules, template.PreEquipList[index], unit);
            continue;
        };
        for (state.equipment.items) |item| {
            if (item.uid == slot.equipment_uid) {
                total += try equipmentWeight(equipment_rules, item.item_id, unit);
                break;
            }
        }
    }
    return total;
}

pub const Plan = struct {
    trait_id: u32,
    effect_id: u32,
    threshold: u32,
    bonus_id: u32,
    claimed: bool = false,
    delivered_orbs: u32 = 0,
    pending: bool = false,
    orb_ids: []const u32,
};

/// Frozen Orb IDs belong to the returned list's allocator.
pub fn clonePlans(a: std.mem.Allocator, values: []const Plan) !std.ArrayList(Plan) {
    var result = std.ArrayList(Plan).init(a);
    errdefer deinitPlans(&result);
    for (values) |plan| {
        var copy = plan;
        copy.orb_ids = try a.dupe(u32, plan.orb_ids);
        errdefer a.free(copy.orb_ids);
        try result.append(copy);
    }
    return result;
}

pub fn deinitPlans(values: *std.ArrayList(Plan)) void {
    for (values.items) |plan| values.allocator.free(plan.orb_ids);
    values.deinit();
}

fn hasPlan(values: []const Plan, trait_id: u32, effect_id: u32, threshold: u32) bool {
    for (values) |plan| {
        if (plan.trait_id == trait_id and plan.effect_id == effect_id and plan.threshold == threshold) return true;
    }
    return false;
}

fn appendOrbId(ids: *std.ArrayList(u32), grant: Rewards.Grant) !void {
    if (grant.spawn_orb_id == 0 or grant.gold != 0 or grant.role_id != 0 or
        grant.role_star != 0 or grant.item_id != 0 or grant.experience != 0 or
        grant.refreshes != 0) return error.UnsupportedGridFightTraitBonusReward;
    for (grant.role_equipment) |id| {
        if (id != 0) return error.UnsupportedGridFightTraitBonusReward;
    }
    try ids.append(grant.spawn_orb_id);
}

/// Resolve each missing authored Bonus milestone once, retaining primary and
/// extra Orbs. Existing keys keep their frozen IDs and claimed state.
pub fn ensurePlans(
    a: std.mem.Allocator,
    values: *std.ArrayList(Plan),
    rules: *const BattleTraits,
    rewards: *const Rewards,
) !void {
    for (rules.parentTraits()) |trait| {
        for (rules.bonusRows()) |row| {
            if (!std.mem.eql(u8, row.BonusType, "Bonus")) continue;
            if (!rules.isParentBonusEffect(trait.ID, row.ID)) continue;
            if (hasPlan(values.items, trait.ID, row.ID, row.BonusThreshold)) continue;
            if (row.BonusParamList.len != 1) return error.UnsupportedGridFightTraitBonusReward;
            const bonus_id = row.BonusParamList[0];
            var rolled = try rewards.resolveBonus(a, std.crypto.random, bonus_id);
            defer rolled.deinit();
            var ids = std.ArrayList(u32).init(values.allocator);
            defer ids.deinit();
            try appendOrbId(&ids, rolled.first());
            if (rolled.extra) |extra| {
                for (extra.items) |grant| try appendOrbId(&ids, grant);
            }
            const orb_ids = try ids.toOwnedSlice();
            errdefer values.allocator.free(orb_ids);
            try values.append(.{
                .trait_id = trait.ID,
                .effect_id = row.ID,
                .threshold = row.BonusThreshold,
                .bonus_id = bonus_id,
                .orb_ids = orb_ids,
            });
        }
    }
}

fn battleCounter(
    a: std.mem.Allocator,
    values: []const Entry,
    plans: []const Plan,
    trait_id: u32,
    effect_id: u32,
) !Grid.BonusCounterState {
    var state = Grid.BonusCounterState.init(a);
    errdefer state.deinit();
    state.counter = counter(values, trait_id, effect_id);
    for (plans) |plan| {
        if (plan.trait_id != trait_id or plan.effect_id != effect_id) continue;
        // Claimed milestones remain in the cumulative client preview.
        var bundle = Pve.CLPENACKJJE.init(a);
        errdefer bundle.deinit();
        for (plan.orb_ids) |orb_id| {
            try bundle.PCMEBEOHJCK.append(.{
                .EICKOKLIKLL = @enumFromInt(6),
                .HJFJAACGNJF = orb_id,
                .BOHLIADLMJN = 1,
            });
        }
        try state.reward_plan.append(.{ .key = plan.threshold, .value = bundle });
    }
    return state;
}

fn appendBattleEffect(values: []const Entry, plans: []const Plan, rules: *const BattleTraits, trait: *Grid.TeamTrait, effect_id: u32) !void {
    if (!rules.isBonusEffect(effect_id)) return;
    var state = try battleCounter(trait.effects.allocator, values, plans, trait.team_trait_id, effect_id);
    errdefer state.deinit();
    for (trait.effects.items) |*effect| {
        if (effect.effect_id != effect_id) continue;
        if (effect.get_payload_ptr(.bonus_counter)) |previous| previous.deinit();
        effect.payload = .{ .bonus_counter = state };
        return;
    }
    try trait.effects.append(.{ .effect_id = effect_id, .payload = .{ .bonus_counter = state } });
}

/// Authored type2 effects carry their saved counter and frozen milestone plan.
/// Static EffectParamList values remain client-side configuration.
pub fn appendBattle(values: []const Entry, plans: []const Plan, rules: *const BattleTraits, traits: []Grid.TeamTrait) !void {
    for (traits) |*trait| {
        for (rules.effectIds(trait.team_trait_id)) |effect_id| {
            try appendBattleEffect(values, plans, rules, trait, effect_id);
        }
        for (rules.subTraitEffectIds(trait.team_trait_id, trait.sub_trait_id)) |effect_id| {
            try appendBattleEffect(values, plans, rules, trait, effect_id);
        }
    }
}

/// Preparation state includes all authored parent type2 effects, with zero for
/// entries that have never been reported. This does not manufacture rewards.
pub fn snapshot(a: std.mem.Allocator, values: []const Entry, rules: *const BattleTraits) !Prep.TraitStateComponent {
    var result = Prep.TraitStateComponent.init(a);
    errdefer result.deinit();
    for (rules.parentTraits()) |row| {
        var trait = Prep.TraitState.init(a);
        errdefer trait.deinit();
        trait.trait_id = row.ID;
        for (row.TraitEffectList) |effect_id| {
            if (!rules.isParentBonusEffect(row.ID, effect_id)) continue;
            try trait.effects.append(.{
                .effect_id = effect_id,
                .payload = .{ .counter = counter(values, row.ID, effect_id) },
            });
        }
        if (trait.effects.items.len == 0) {
            trait.deinit();
            continue;
        }
        try result.traits.append(trait);
    }
    return result;
}

fn appendUpdate(a: std.mem.Allocator, entry: Entry, source: *Prep.UpdateSource, is_recover: bool) !void {
    var update = Prep.TraitEffectUpdate.init(a);
    errdefer update.deinit();
    update.trait_id = entry.trait_id;
    update.is_recover = is_recover;
    update.effect = Prep.TraitEffectState.init(a);
    update.effect.?.effect_id = entry.effect_id;
    update.effect.?.payload = .{ .counter = entry.counter };
    try source.updates.append(.{ .payload = .{ .trait_effect = update } });
}

/// Publish final absolute values, including server-owned participation gains.
/// Native reports still refresh unchanged counters; other saved counters remain
/// silent unless this settlement changed them.
pub fn appendSettledUpdates(
    a: std.mem.Allocator,
    values: []const Entry,
    previous: []const Entry,
    rules: *const BattleTraits,
    uploaded: []const Pve.ADHGIJPHLEB,
    source: *Prep.UpdateSource,
    is_recover: bool,
) !void {
    for (values) |entry| {
        if (!rules.isParentBonusEffect(entry.trait_id, entry.effect_id)) continue;
        const reported = search: {
            for (uploaded) |trait| for (trait.NBDHLNFOENM.items) |effect| {
                const native = uploadedCounter(rules, trait.MJIMFDKFGDE, effect) orelse continue;
                if (native.trait_id == entry.trait_id and native.effect_id == entry.effect_id) break :search true;
            };
            break :search false;
        };
        if (reported or counter(previous, entry.trait_id, entry.effect_id) != entry.counter) try appendUpdate(a, entry, source, is_recover);
    }
}

/// Replay saved values without triggering the live counter-change presentation.
pub fn appendRecoveryUpdates(a: std.mem.Allocator, values: []const Entry, rules: *const BattleTraits, source: *Prep.UpdateSource) !void {
    for (values) |entry| {
        if (!rules.isParentBonusEffect(entry.trait_id, entry.effect_id)) continue;
        try appendUpdate(a, entry, source, true);
    }
}
