//! Persistent Elation templates, inventory-backed composites and battle state.
//! Template materials are configurations; only actual composites create items.
const std = @import("std");
const Protocol = @import("protocol").client;
const Prep = Protocol.grid_fight;
const Wire = Protocol.grid_fight_elation;
const Grid = Protocol.grid_fight_battle;
const Rules = @import("GridFightBattleTraits.zig");

pub const Slot = struct { equipment_uid: u32 = 0, recipe_item_id: u32 = 0, material_item_id: u32 = 0 };
pub const TemplateChoice = struct { action_id: u32 = 0, template_ids: [4]u32 = .{0} ** 4, count: u32 = 0, selected: ?u32 = null };
pub const State = struct {
    template_id: u32 = 0,
    slots: [3]Slot = [_]Slot{.{}} ** 3,
    // Read old saves from the withdrawn Trash experiment; never apply these.
    additional_properties: [6]u32 = .{0} ** 6,
    extra_damage_ratio: u32 = 0,
    template_choice: TemplateChoice = .{},
};
const Game = @import("GridFightState.zig");
pub const CompositeResult = struct { consumed: @import("GridFightEquipmentInfo.zig"), equipment: @import("GridFightEquipmentInfo.zig"), slot_index: u32 };

fn appendProperties(state: State, values: anytype) !void {
    try @import("GridFightProperties.zig").add(values, .elation_damage, state.extra_damage_ratio);
}

/// Weighted template selection is simulator policy. Keep it once per saved game,
/// including periods when the trait is inactive, rather than reroll on snapshots.
pub fn initialize(state: *State, rules: *const Rules, random: std.Random) !void {
    if (state.template_id != 0) return;
    var total: u64 = 0;
    for (rules.elation_templates.value) |row| total += row.Weight;
    if (total == 0) return error.MissingGridFightElationTemplate;
    var ticket = random.uintLessThan(u64, total);
    for (rules.elation_templates.value) |row| {
        if (ticket < row.Weight) {
            state.template_id = row.ID;
            return;
        }
        ticket -= row.Weight;
    }
    unreachable;
}

fn preparation(a: std.mem.Allocator, state: State) !Wire.PreparationState {
    var result = Wire.PreparationState.init(a);
    errdefer result.deinit();
    result.template_id = state.template_id;
    try appendProperties(state, &result.properties);
    for (state.slots, 0..) |slot, index| {
        if (slot.recipe_item_id == 0) continue;
        try result.slots.append(.{ .index = @intCast(index), .equipment_uid = slot.equipment_uid, .recipe_item_id = slot.recipe_item_id });
    }
    return result;
}

pub fn appendPreparation(a: std.mem.Allocator, state: State, result: *Prep.TraitStateComponent) !void {
    if (state.template_id == 0) return;
    var trait = Prep.TraitState.init(a);
    errdefer trait.deinit();
    trait.trait_id = 2012;
    try trait.effects.ensureUnusedCapacity(1);
    trait.effects.appendAssumeCapacity(.{ .effect_id = 20121, .payload = .{ .elation = try preparation(a, state) } });
    try result.traits.append(trait);
}

pub fn appendUpdate(a: std.mem.Allocator, state: State, source: *Prep.UpdateSource) !void {
    var update = Prep.TraitEffectUpdate.init(a);
    errdefer update.deinit();
    update.trait_id = 2012;
    update.effect = Prep.TraitEffectState.init(a);
    update.effect.?.effect_id = 20121;
    update.effect.?.payload = .{ .elation = try preparation(a, state) };
    try source.updates.append(.{ .payload = .{ .trait_effect = update } });
}

pub fn appendBattle(a: std.mem.Allocator, rules: *const Rules, state: State, inventory: []const Game.Equipment, traits: []Grid.TeamTrait) !void {
    if (state.template_id == 0) return;
    for (traits) |*trait| {
        if (trait.team_trait_id != 2012) continue;
        var effect = Grid.TraitEffect.init(a);
        errdefer effect.deinit();
        effect.effect_id = 20121;
        effect.payload = .{ .elation = Wire.BattleState.init(a) };
        effect.get_payload_ptr(.elation).?.template_id = state.template_id;
        try appendProperties(state, &effect.get_payload_ptr(.elation).?.properties);
        const enabled = slotLimit(rules, trait.active_layer);
        for (state.slots, 0..) |slot, index| {
            if (slot.recipe_item_id == 0) continue;
            try effect.get_payload_ptr(.elation).?.slots.append(.{ .index = @intCast(index), .equipment_uid = slot.equipment_uid, .recipe_item_id = slot.recipe_item_id });
            if (index >= enabled) continue;
            for (inventory) |item| {
                if (item.info.uid != slot.equipment_uid or item.role_uid != 0) continue;
                // Inventory source6 is not BattleEquipment's separate source enum.
                var equipment = Wire.BattleEquipment.init(a);
                equipment.item_id = item.info.item_id;
                equipment.uid = item.info.uid;
                try effect.get_payload_ptr(.elation).?.equipment.append(equipment);
                break;
            }
        }
        try trait.effects.append(effect);
    }
}

fn activeLayer(a: std.mem.Allocator, current: *const Game.Active, module_id: u32) !u32 {
    var roles = std.ArrayList(Rules.Role).init(a);
    defer roles.deinit();
    for (current.roles[0..current.role_count]) |role| try roles.append(@import("GridFightPartner.zig").traitRole(current, role));
    var items = try Rules.equipmentInputs(a, current);
    defer items.deinit();
    var traits = try current.battle_trait_rules.buildWithAugments(a, roles.items, items.items, module_id, current.augments.items);
    defer Rules.deinitTraits(&traits);
    const layer = for (traits.items) |trait| {
        if (trait.team_trait_id == 2012) break trait.active_layer;
    } else return 0;
    return layer;
}

fn slotLimit(rules: *const Rules, layer: u32) u32 {
    for (rules.effect_layers.value) |row| {
        if (row.ID == 20121 and row.Layer == layer and row.EffectParamList.len > 0) return @intFromFloat(row.EffectParamList[0].Value);
    }
    return 0;
}

/// The request contains only a source UID. First compatible unlocked slot is
/// simulator policy; it does not claim to recover the original backend choice.
pub fn composite(game: *Game, a: std.mem.Allocator, module_id: u32, request: Wire.TraitUpdateCsReq) !CompositeResult {
    const current = if (game.active) |*value| value else return error.MissingGridFightSession;
    if (game.hasLiveBattle() or request.trait_id != 2012 or request.effect_id != 20121 or request.get_payload(.composite) == null) return error.InvalidGridFightCraft;
    const source_index = for (current.equipment.items, 0..) |item, index| {
        if (item.info.uid == request.get_payload(.composite).?.equipment_uid) break index;
    } else return error.InvalidGridFightEquipment;
    const consumed = current.equipment.items[source_index];
    if (consumed.role_uid != 0) return error.GridFightCraftCostEquipped;
    if (!std.mem.eql(u8, (try current.equipment_rules.equipment(consumed.info.item_id)).EquipCategory, "Basic")) return error.InvalidGridFightCraft;
    const template = for (current.battle_trait_rules.elation_templates.value) |row| {
        if (row.ID == current.elation_state.template_id) break row;
    } else return error.MissingGridFightElationTemplate;
    const layer = try activeLayer(a, current, module_id);
    const unlocked = @min(slotLimit(&current.battle_trait_rules, layer), current.elation_state.slots.len);
    for (template.PreEquipList[0..unlocked], 0..) |base, index| {
        const slot = current.elation_state.slots[index];
        const occupied = for (current.equipment.items) |item| {
            if (item.info.uid == slot.equipment_uid) break true;
        } else false;
        if (occupied) continue;
        const recipe = current.equipment_rules.craftRecipe(base, consumed.info.item_id) catch |err| switch (err) {
            error.InvalidGridFightCraft => continue,
            else => return err,
        };
        if (slot.recipe_item_id != 0 and slot.recipe_item_id != recipe.item_id) continue;
        const baseline = try game.addEquipment(recipe.item_id, 6);
        var created = baseline;
        created.item_id = try effectiveItemId(current, baseline.item_id, layer);
        current.equipment.items[current.equipment.items.len - 1].info = created;
        _ = current.equipment.orderedRemove(source_index);
        // Keep the locked recipe while the actual equipment uses its tier variant.
        current.elation_state.slots[index] = .{ .equipment_uid = created.uid, .recipe_item_id = baseline.item_id, .material_item_id = consumed.info.item_id };
        return .{ .consumed = consumed.info, .equipment = created, .slot_index = @intCast(index) };
    }
    return error.InvalidGridFightCraft;
}

pub fn operationBranch(request: Wire.TraitUpdateCsReq) u32 {
    if (request.get_payload(.pinacony) != null) return 1827;
    if (request.get_payload(.composite) != null) return 1194;
    return 0;
}

pub fn operationUid(request: Wire.TraitUpdateCsReq) u32 {
    if (request.get_payload(.pinacony)) |choice| return choice.role_uid;
    if (request.get_payload(.composite)) |item| return item.equipment_uid;
    return 0;
}

pub fn hasPending(state: State) bool {
    return state.template_choice.action_id != 0 and state.template_choice.selected == null;
}

pub fn pending(a: std.mem.Allocator, state: State) !?Prep.PendingAction {
    if (!hasPending(state)) return null;
    var action = Prep.PendingAction{ .action_id = state.template_choice.action_id, .payload = .{ .elation_template_selection = Wire.TemplateSelection.init(a) } };
    errdefer action.deinit();
    action.get_payload_ptr(.elation_template_selection).?.trait_id = 2012;
    action.get_payload_ptr(.elation_template_selection).?.effect_id = 20121;
    try action.get_payload_ptr(.elation_template_selection).?.template_ids.appendSlice(state.template_choice.template_ids[0..state.template_choice.count]);
    return action;
}

pub fn onAugmentAcquired(game: *Game, a: std.mem.Allocator, config: @import("GridFightConfig.zig"), source: *Prep.UpdateSource) !void {
    const current = &game.active.?;
    if (current.elation_state.template_choice.action_id != 0) return;
    var choice = TemplateChoice{ .action_id = current.next_choice_action_id };
    // These authored templates have identical materials in every slot. There
    // are exactly four in this version, matching211301's four visible choices.
    for (current.battle_trait_rules.elation_templates.value) |row| {
        if (row.PreEquipList.len != 3 or row.PreEquipList[0] != row.PreEquipList[1] or row.PreEquipList[0] != row.PreEquipList[2]) continue;
        choice.template_ids[choice.count] = row.ID;
        choice.count += 1;
        if (choice.count == config.battle_config.?.elation_template_count) break;
    }
    if (choice.count == 0) return error.MissingGridFightElationTemplate;
    current.next_choice_action_id += 1;
    current.elation_state.template_choice = choice;
    current.elation_state.extra_damage_ratio = @intFromFloat(@round(config.battle_config.?.elation_damage_ratio * 1000));
    try appendUpdate(a, current.elation_state, source);
    try source.updates.append(.{ .payload = .{ .pending_action = (try pending(a, current.elation_state)).? } });
}

pub fn repeated(state: State, request: Prep.HandlePendingActionCsReq) bool {
    const input = request.get_payload(.select_elation_template) orelse return false;
    return request.action_id == state.template_choice.action_id and input.trait_id == 2012 and input.effect_id == 20121 and state.template_choice.selected == input.template_id;
}

pub fn selectTemplate(game: *Game, a: std.mem.Allocator, request: Prep.HandlePendingActionCsReq, source: *Prep.UpdateSource) !void {
    const current = if (game.active) |*value| value else return error.MissingGridFightSession;
    const input = request.get_payload(.select_elation_template) orelse return error.InvalidGridFightChoice;
    const choice = current.elation_state.template_choice;
    if (game.hasLiveBattle() or !hasPending(current.elation_state) or request.action_id != choice.action_id or input.trait_id != 2012 or input.effect_id != 20121 or std.mem.indexOfScalar(u32, choice.template_ids[0..choice.count], input.template_id) == null) return error.InvalidGridFightChoice;
    const old_template = for (current.battle_trait_rules.elation_templates.value) |row| {
        if (row.ID == current.elation_state.template_id) break row;
    } else return error.MissingGridFightElationTemplate;
    // Return only the player's contributed Basic, not Aha's template material.
    for (current.elation_state.slots, 0..) |slot, index| {
        if (slot.recipe_item_id == 0) continue;
        const item_index = for (current.equipment.items, 0..) |item, i| {
            if (item.info.uid == slot.equipment_uid) break i;
        } else continue;
        var material = slot.material_item_id;
        if (material == 0) {
            for (current.equipment_rules.craft_rows.value) |row| {
                if (row.CraftEquipID != slot.recipe_item_id or row.CostEquipList.len != 2) continue;
                const left = row.CostEquipList[0];
                const right = row.CostEquipList[1];
                if (left == old_template.PreEquipList[index]) material = right else if (right == old_template.PreEquipList[index]) material = left;
                if (material != 0) break;
            }
        }
        if (material == 0) return error.InvalidGridFightCraft;
        const removed = current.equipment.orderedRemove(item_index);
        try source.updates.append(.{ .payload = .{ .remove_items = Prep.ItemUpdate.init(a) } });
        try source.updates.items[source.updates.items.len - 1].get_payload_ptr(.remove_items).?.equipment.append((removed.info).toWire(a));
        const returned = try game.returnEquipment(material);
        try source.updates.append(.{ .payload = .{ .items = Prep.ItemUpdate.init(a) } });
        try source.updates.items[source.updates.items.len - 1].get_payload_ptr(.items).?.equipment.append((returned).toWire(a));
    }
    current.elation_state.slots = [_]Slot{.{}} ** 3;
    current.elation_state.template_id = input.template_id;
    current.elation_state.template_choice.selected = input.template_id;
    try appendUpdate(a, current.elation_state, source);
}

fn effectiveItemId(current: *const Game.Active, baseline: u32, layer: u32) !u32 {
    if (layer < 7) return baseline;
    const row = try current.equipment_rules.equipment(baseline);
    if (!std.mem.eql(u8, row.EquipCategory, "Craftable")) return baseline;
    return current.equipment_rules.upgradeResult(baseline);
}

/// Seven-trait BuffDesc explicitly upgrades Aha's equipment to Radiant. Keep
/// the recipe/UID and project its tier variant; reverting below seven is the
/// current simulator policy, rather than a claim of recovered removal scripts.
pub fn synchronizeEquipment(game: *Game, a: std.mem.Allocator, module_id: u32, notify: *Prep.SyncUpdateResultScNotify) !bool {
    const current = if (game.active) |*value| value else return false;
    if (game.hasLiveBattle()) return false;
    var has_equipment = false;
    for (current.elation_state.slots) |slot| {
        if (slot.equipment_uid != 0) has_equipment = true;
    }
    if (!has_equipment) return false;
    const layer = try activeLayer(a, current, module_id);
    var source = Prep.UpdateSource.init(a);
    errdefer source.deinit();
    for (current.elation_state.slots) |slot| {
        if (slot.recipe_item_id == 0) continue;
        const desired = try effectiveItemId(current, slot.recipe_item_id, layer);
        for (current.equipment.items) |*item| {
            if (item.info.uid != slot.equipment_uid or item.info.item_id == desired) continue;
            const old = item.info;
            item.info.item_id = desired;
            try source.updates.append(.{ .payload = .{ .remove_items = Prep.ItemUpdate.init(a) } });
            try source.updates.items[source.updates.items.len - 1].get_payload_ptr(.remove_items).?.equipment.append((old).toWire(a));
            try source.updates.append(.{ .payload = .{ .items = Prep.ItemUpdate.init(a) } });
            try source.updates.items[source.updates.items.len - 1].get_payload_ptr(.items).?.equipment.append((item.info).toWire(a));
            break;
        }
    }
    if (source.updates.items.len == 0) {
        source.deinit();
        return false;
    }
    // Resolve the same slot UIDs again after replacing inventory instances.
    try appendUpdate(a, current.elation_state, &source);
    try notify.sources.append(source);
    return true;
}
