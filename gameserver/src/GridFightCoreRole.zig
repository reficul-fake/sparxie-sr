//! Persistent CoreRoleChoose(1010/10101), including initial and later selection.
const std = @import("std");
const Protocol = @import("protocol").client;
const Wire = Protocol.grid_fight;
const Game = @import("GridFightState.zig");
const Rules = @import("GridFightBattleTraits.zig");
pub const State = struct {
    chosen_uid: u32 = 0,
    action_id: u32 = 0,
    last_action_id: u32 = 0,
    last_chosen_uid: u32 = 0,
};
const Candidates = struct {
    uids: [22]u32 = undefined,
    count: usize = 0,
    active: bool = false,
    fn contains(self: Candidates, uid: u32) bool {
        return std.mem.indexOfScalar(u32, self.uids[0..self.count], uid) != null;
    }
};
fn candidates(a: std.mem.Allocator, current: *const Game.Active, module_id: u32) !Candidates {
    var roles: [22]Rules.Role = undefined;
    for (current.roles[0..current.role_count], 0..) |role, i| roles[i] = @import("GridFightPartner.zig").traitRole(current, role);
    var inventory = try Rules.equipmentInputs(a, current);
    defer inventory.deinit();
    var traits = try current.battle_trait_rules.buildWithAugments(a, roles[0..current.role_count], inventory.items, module_id, current.augments.items);
    defer Rules.deinitTraits(&traits);
    var result = Candidates{};
    for (traits.items) |trait| {
        if (trait.team_trait_id != 1010) continue;
        result.active = trait.active_layer != 0;
        for (roles[0..current.role_count]) |role| {
            if (role.pos_index < 1 or role.pos_index > 13) continue;
            if (!current.battle_trait_rules.isEffectRecipient(current, traits.items, &trait, role.role_id) or current.battle_trait_rules.coreRoleSubTrait(role, inventory.items) == 0) continue;
            result.uids[result.count] = role.uid;
            result.count += 1;
        }
    }
    return result;
}
pub fn hasPending(state: State) bool {
    return state.action_id != 0;
}
pub fn pending(state: State) ?Wire.PendingAction {
    if (!hasPending(state)) return null;
    return .{ .action_id = state.action_id, .payload = .{ .core_role_selection = .{ .trait_id = 1010, .effect_id = 10101 } } };
}
/// Keep an eligible selected member when the trait loses a tier; native
/// _HandleInActive only clears ChoosedUID if that member is no longer on board.
pub fn refresh(game: *Game, a: std.mem.Allocator, module_id: u32) !void {
    if (game.hasLiveBattle()) return;
    const current = if (game.active) |*v| v else return;
    if (current.settlement_pending) return;
    const valid = try candidates(a, current, module_id);
    const state = &current.core_role_state;
    if (!valid.contains(state.chosen_uid)) state.chosen_uid = 0;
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
    trait.trait_id = 1010;
    try trait.effects.append(.{ .effect_id = 10101, .payload = .{ .core_role_uid = state.chosen_uid } });
    try result.traits.append(trait);
}
pub fn appendUpdate(a: std.mem.Allocator, state: State, source: *Wire.UpdateSource) !void {
    try source.updates.append(.{ .payload = .{ .trait_effect = .{ .trait_id = 1010, .effect = .{ .effect_id = 10101, .payload = .{ .core_role_uid = state.chosen_uid } } } } });
    _ = a;
}
pub fn synchronize(game: *Game, a: std.mem.Allocator, module_id: u32, notify: *Wire.SyncUpdateResultScNotify) !bool {
    const before = if (game.active) |current| current.core_role_state else return false;
    if (game.hasLiveBattle()) return false;
    try refresh(game, a, module_id);
    const after = game.active.?.core_role_state;
    var source = Wire.UpdateSource.init(a);
    errdefer source.deinit();
    if (before.chosen_uid != after.chosen_uid) try appendUpdate(a, after, &source);
    if (before.action_id != 0 and before.action_id != after.action_id) try source.updates.append(.{ .payload = .{ .finished_action_id = before.action_id } });
    if (before.action_id != after.action_id) if (pending(after)) |action| try source.updates.append(.{ .payload = .{ .pending_action = action } });

    if (source.updates.items.len == 0) {
        source.deinit();
        return false;
    }
    try notify.sources.append(source);
    return true;
}
fn choose(game: *Game, a: std.mem.Allocator, module_id: u32, uid: u32) !void {
    const current = if (game.active) |*v| v else return error.MissingGridFightSession;
    if (game.hasLiveBattle() or current.settlement_pending) return error.InvalidGridFightChoice;
    const valid = try candidates(a, current, module_id);
    if (!valid.active or !valid.contains(uid)) return error.InvalidGridFightChoice;
    current.core_role_state.chosen_uid = uid;
}
pub fn select(game: *Game, a: std.mem.Allocator, module_id: u32, request: Wire.HandlePendingActionCsReq, source: *Wire.UpdateSource) !void {
    const state = if (game.active) |*v| &v.core_role_state else return error.MissingGridFightSession;
    const selected = request.get_payload(.select_core_role) orelse return error.InvalidGridFightChoice;
    if (state.action_id == 0 or state.action_id != request.action_id) return error.InvalidGridFightChoice;
    try choose(game, a, module_id, selected.role_uid);
    state.last_action_id = state.action_id;
    state.last_chosen_uid = selected.role_uid;
    state.action_id = 0;
    try appendUpdate(a, state.*, source);
}
pub fn repeated(state: State, request: Wire.HandlePendingActionCsReq) bool {
    const selected = request.get_payload(.select_core_role) orelse return false;
    return state.last_action_id != 0 and request.action_id == state.last_action_id and selected.role_uid == state.last_chosen_uid;
}
pub fn update(game: *Game, a: std.mem.Allocator, module_id: u32, request: Protocol.grid_fight_elation.TraitUpdateCsReq, source: *Wire.UpdateSource) !void {
    if (request.trait_id != 1010 or request.effect_id != 10101 or request.get_payload(.pinacony) == null or request.get_payload(.composite) != null) return error.InvalidGridFightChoice;
    try choose(game, a, module_id, request.get_payload(.pinacony).?.role_uid);
    const state = &game.active.?.core_role_state;
    if (state.action_id != 0) try source.updates.append(.{ .payload = .{ .finished_action_id = state.action_id } });
    state.action_id = 0;
    try appendUpdate(a, state.*, source);
}
pub fn appendBattle(a: std.mem.Allocator, current: *const Game.Active, traits: []Protocol.grid_fight_battle.TeamTrait) !void {
    if (current.core_role_state.chosen_uid == 0) return;
    const selected = for (current.roles[0..current.role_count]) |role| {
        if (role.uid == current.core_role_state.chosen_uid and role.pos_index >= 1 and role.pos_index <= 13) break role;
    } else return;
    var inventory = try Rules.equipmentInputs(a, current);
    defer inventory.deinit();
    const subtype = current.battle_trait_rules.coreRoleSubTrait(.{ .uid = selected.uid, .role_id = selected.role_id, .pos_index = selected.pos_index }, inventory.items);
    if (subtype == 0) return;
    for (traits) |*trait| {
        if (trait.team_trait_id != 1010) continue;
        trait.sub_trait_id = subtype;
        try trait.effects.append(.{ .effect_id = 10101, .payload = .{ .core_role = .{ .role_id = selected.role_id, .role_uid = selected.uid } } });
    }
}
