//! PartnerRoleChoose3007/30071 selection lifecycle. Requests carry RoleID; saved preparation carries UID.
const std = @import("std");
const Protocol = @import("protocol").client;
const Wire = Protocol.grid_fight;
const Game = @import("GridFightState.zig");
const Rules = @import("GridFightBattleTraits.zig");
pub const State = struct {
    chosen_uid: u32 = 0,
    action_id: u32 = 0,
    last_action_id: u32 = 0,
    last_chosen_role_id: u32 = 0,
};
const Candidates = struct {
    uids: [22]u32 = undefined,
    count: usize = 0,
    active: bool = false,
    role_ids: [22]u32 = undefined,
    fn contains(self: Candidates, uid: u32) bool {
        return std.mem.indexOfScalar(u32, self.uids[0..self.count], uid) != null;
    }
};
fn candidates(a: std.mem.Allocator, current: *const Game.Active, module_id: u32) !Candidates {
    var roles: [22]Rules.Role = undefined;
    for (current.roles[0..current.role_count], 0..) |role, i| roles[i] = traitRole(current, role);
    var inventory = try Rules.equipmentInputs(a, current);
    defer inventory.deinit();
    var traits = try current.battle_trait_rules.buildWithAugments(a, roles[0..current.role_count], inventory.items, module_id, current.augments.items);
    defer Rules.deinitTraits(&traits);
    var result = Candidates{};
    for (traits.items) |trait| if (trait.team_trait_id == 3007) {
        result.active = trait.active_layer != 0;
    };
    const owner_id: u32 = @intFromFloat(current.battle_trait_rules.effectParameter(30071, 1, 0) orelse return error.MissingGridFightPartnerParameters);
    const eligible_trait: u32 = @intFromFloat(current.battle_trait_rules.effectParameter(30071, 1, 1) orelse return error.MissingGridFightPartnerParameters);
    for (traits.items) |trait| {
        if (trait.team_trait_id != eligible_trait) continue;
        for (roles[0..current.role_count]) |role| {
            if (role.pos_index < 1 or role.pos_index > 13 or role.role_id == owner_id) continue;
            const member = for (trait.members.items) |m| {
                if (m.role_id == role.role_id) break true;
            } else false;
            if (!member or current.battle_trait_rules.roleChooseSubTrait(3007, role, inventory.items) == 0) continue;
            result.uids[result.count] = role.uid;
            result.role_ids[result.count] = role.role_id;
            result.count += 1;
        }
    }
    return result;
}
pub fn hasPending(state: State) bool {
    return state.action_id != 0;
}
pub fn pending(a: std.mem.Allocator, current: *const Game.Active) !?Wire.PendingAction {
    if (!hasPending(current.partner_state)) return null;
    // Membership and candidate identity are independent of module subtrait overrides.
    const valid = try candidates(a, current, 0);
    var action = Wire.PendingAction{ .action_id = current.partner_state.action_id, .payload = .{ .partner_selection = Protocol.grid_fight_partner.Selection.init(a) } };
    errdefer action.deinit();
    action.get_payload_ptr(.partner_selection).?.trait_id = 3007;
    action.get_payload_ptr(.partner_selection).?.effect_id = 30071;
    try action.get_payload_ptr(.partner_selection).?.role_uids.appendSlice(valid.uids[0..valid.count]);
    return action;
}
// Re-evaluate on ordinary preparation updates; initial prompting is simulator policy.
pub fn refresh(game: *Game, a: std.mem.Allocator, module_id: u32) !void {
    if (game.hasLiveBattle()) return;
    const current = if (game.active) |*v| v else return;
    if (current.settlement_pending) return;
    const valid = try candidates(a, current, module_id);
    const state = &current.partner_state;
    if (!valid.active or !valid.contains(state.chosen_uid)) state.chosen_uid = 0;
    if (!valid.active or valid.count == 0 or state.chosen_uid != 0) {
        state.action_id = 0;
    } else if (state.action_id == 0 and current.selected_portal_id != null) {
        state.action_id = current.next_choice_action_id;
        current.next_choice_action_id += 1;
    }
}
pub fn appendPreparation(a: std.mem.Allocator, state: State, result: *Wire.TraitStateComponent) !void {
    var trait = Wire.TraitState.init(a);
    errdefer trait.deinit();
    trait.trait_id = 3007;
    try trait.effects.append(.{ .effect_id = 30071, .payload = .{ .partner = .{ .role_uid = state.chosen_uid } } });
    try result.traits.append(trait);
}
pub fn appendUpdate(a: std.mem.Allocator, state: State, source: *Wire.UpdateSource) !void {
    try source.updates.append(.{ .payload = .{ .trait_effect = .{ .trait_id = 3007, .effect = .{ .effect_id = 30071, .payload = .{ .partner = .{ .role_uid = state.chosen_uid } } } } } });
    _ = a;
}
pub fn synchronize(game: *Game, a: std.mem.Allocator, module_id: u32, notify: *Wire.SyncUpdateResultScNotify) !bool {
    const before = if (game.active) |current| current.partner_state else return false;
    if (game.hasLiveBattle()) return false;
    try refresh(game, a, module_id);
    const after = game.active.?.partner_state;
    var source = Wire.UpdateSource.init(a);
    errdefer source.deinit();
    if (before.chosen_uid != after.chosen_uid) try appendUpdate(a, after, &source);
    if (before.action_id != 0 and before.action_id != after.action_id) try source.updates.append(.{ .payload = .{ .finished_action_id = before.action_id } });
    if (before.action_id != after.action_id) if (try pending(a, &game.active.?)) |action| try source.updates.append(.{ .payload = .{ .pending_action = action } });
    if (source.updates.items.len == 0) {
        source.deinit();
        return false;
    }
    try notify.sources.append(source);
    return true;
}
fn choose(game: *Game, a: std.mem.Allocator, module_id: u32, role_id: u32) !u32 {
    const current = if (game.active) |*v| v else return error.MissingGridFightSession;
    if (game.hasLiveBattle() or current.settlement_pending) return error.InvalidGridFightChoice;
    const valid = try candidates(a, current, module_id);
    if (!valid.active) return error.InvalidGridFightChoice;
    for (valid.role_ids[0..valid.count], 0..) |id, i| {
        if (id != role_id) continue;
        current.partner_state.chosen_uid = valid.uids[i];
        return valid.uids[i];
    }
    return error.InvalidGridFightChoice;
}
pub fn select(game: *Game, a: std.mem.Allocator, module_id: u32, request: Wire.HandlePendingActionCsReq, source: *Wire.UpdateSource) !void {
    const state = if (game.active) |*v| &v.partner_state else return error.MissingGridFightSession;
    const selected = request.get_payload(.select_partner) orelse return error.InvalidGridFightChoice;
    if (state.action_id == 0 or state.action_id != request.action_id) return error.InvalidGridFightChoice;
    _ = try choose(game, a, module_id, selected.role_id);
    state.last_action_id = state.action_id;
    state.last_chosen_role_id = selected.role_id;
    state.action_id = 0;
    try appendUpdate(a, state.*, source);
}
pub fn repeated(state: State, request: Wire.HandlePendingActionCsReq) bool {
    const selected = request.get_payload(.select_partner) orelse return false;
    return state.last_action_id != 0 and request.action_id == state.last_action_id and selected.role_id == state.last_chosen_role_id;
}
pub fn update(game: *Game, a: std.mem.Allocator, module_id: u32, request: Protocol.grid_fight_elation.TraitUpdateCsReq, source: *Wire.UpdateSource) !void {
    if (request.trait_id != 3007 or request.effect_id != 30071 or request.get_payload(.partner) == null or request.get_payload(.composite) != null or request.get_payload(.pinacony) != null) return error.InvalidGridFightChoice;
    _ = try choose(game, a, module_id, request.get_payload(.partner).?.role_id);
    const state = &game.active.?.partner_state;
    if (state.action_id != 0) try source.updates.append(.{ .payload = .{ .finished_action_id = state.action_id } });
    state.action_id = 0;
    try appendUpdate(a, state.*, source);
}
// D10F920/D112E60 picks the first eligible item, in the same order as
// appendEquipmentUIDs. The copy has no inventory UID.
pub fn copiedItemId(current: *const Game.Active) !?u32 {
    const uid = current.partner_state.chosen_uid;
    if (uid == 0) return null;
    for (current.equipment.items) |item| {
        if (item.role_uid != uid) continue;
        const category = try current.battle_trait_rules.equipmentCategory(item.info.item_id);
        for ([_][]const u8{ "Basic", "Craftable", "Radiant", "Trash", "GoldTrash" }) |allowed| {
            if (std.mem.eql(u8, category, allowed)) return item.info.item_id;
        }
    }
    return null;
}

pub fn appendBattle(a: std.mem.Allocator, current: *const Game.Active, traits: []Protocol.grid_fight_battle.TeamTrait, owner: *Protocol.grid_fight_battle.RoleData) !void {
    if (current.partner_state.chosen_uid == 0) return;
    const owner_id: u32 = @intFromFloat(current.battle_trait_rules.effectParameter(30071, 1, 0) orelse return error.MissingGridFightPartnerParameters);
    if (owner.role_id != owner_id) return;
    const selected = for (current.roles[0..current.role_count]) |role| {
        if (role.uid == current.partner_state.chosen_uid and role.pos_index >= 1 and role.pos_index <= 13) break role;
    } else return;
    var inventory = try Rules.equipmentInputs(a, current);
    defer inventory.deinit();
    const subtype = current.battle_trait_rules.roleChooseSubTrait(3007, .{ .uid = selected.uid, .role_id = selected.role_id, .pos_index = selected.pos_index }, inventory.items);
    if (subtype == 0) return;
    for (traits) |*trait| {
        if (trait.team_trait_id != 3007 or trait.active_layer == 0) continue;
        trait.sub_trait_id = subtype;
        try trait.effects.append(.{ .effect_id = 30071, .payload = .{ .partner = .{ .role_id = selected.role_id } } });
        // D0C6DAB/F06 treats source2 as the Partner override branch.
        const item_id = try copiedItemId(current) orelse return;
        var equipment = Protocol.grid_fight_battle.EquipmentData.init(a);
        errdefer equipment.deinit();
        equipment.item_id = item_id;
        equipment.source_type = @enumFromInt(2);
        try owner.equipment.append(equipment);
        return;
    }
}

/// Partner's BonusTraitConfigs/BonusTraits filter TraitType.Class in native.
/// Origin and unique traits are never inherited.
pub fn traitRole(current: *const Game.Active, role: Game.Role) Rules.Role {
    var result = Rules.Role{ .uid = role.uid, .role_id = role.role_id, .pos_index = role.pos_index };
    const owner_id: u32 = @intFromFloat(current.battle_trait_rules.effectParameter(30071, 1, 0) orelse return result);
    if (role.role_id == owner_id) result.inherited_from_uid = current.partner_state.chosen_uid;
    return result;
}
