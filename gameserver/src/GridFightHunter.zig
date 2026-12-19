//! Automatic equipment-ranked Hunter cores, with saved tie continuity.
const std = @import("std");
const Protocol = @import("protocol").client;
const Prep = Protocol.grid_fight;
const Wire = @import("protocol").client.grid_fight_hunter;
const Game = @import("GridFightState.zig");
const Rules = @import("GridFightBattleTraits.zig");
pub const State = struct {
    core_uids: [2]u32 = .{ 0, 0 },
    count: usize = 0,
    fn same(self: State, other: State) bool {
        return self.count == other.count and std.mem.eql(u32, self.core_uids[0..self.count], other.core_uids[0..other.count]);
    }
};
const Candidate = struct { uid: u32, pos_index: u32, equipment_count: u32 };
fn preferred(previous: State, lhs: Candidate, rhs: Candidate) bool {
    if (lhs.equipment_count != rhs.equipment_count) return lhs.equipment_count > rhs.equipment_count;
    const left = std.mem.indexOfScalar(u32, previous.core_uids[0..previous.count], lhs.uid) orelse previous.core_uids.len;
    const right = std.mem.indexOfScalar(u32, previous.core_uids[0..previous.count], rhs.uid) orelse previous.core_uids.len;
    if (left != right) return left < right;
    return lhs.pos_index < rhs.pos_index;
}
/// Text explicitly picks the most-equipped trait members. Counting all worn
/// items and retaining previous cores on ties (then board position) is simulator
/// policy. No client-side sort/tie backend script was recovered.
fn select(current: *const Game.Active, traits: []const Protocol.grid_fight_battle.TeamTrait) !State {
    const trait = for (traits) |value| {
        if (value.team_trait_id == 1002 and value.active_layer != 0) break value;
    } else return .{};
    const parameter = current.battle_trait_rules.effectParameter(10021, trait.active_layer, 0) orelse return error.MissingGridFightHunterParameters;
    var candidates: [22]Candidate = undefined;
    var count: usize = 0;
    for (current.roles[0..current.role_count]) |role| {
        if (role.pos_index < 1 or role.pos_index > 13) continue;
        if (!current.battle_trait_rules.isEffectRecipient(current, traits, &trait, role.role_id)) continue;
        var equipment_count: u32 = 0;
        for (current.equipment.items) |item| if (item.role_uid == role.uid) {
            equipment_count += 1;
        };
        candidates[count] = .{ .uid = role.uid, .pos_index = role.pos_index, .equipment_count = equipment_count };
        count += 1;
    }
    std.sort.insertion(Candidate, candidates[0..count], current.hunter_state, preferred);
    var result = State{};
    result.count = @min(@as(usize, @intFromFloat(parameter)), @min(count, result.core_uids.len));
    for (candidates[0..result.count], 0..) |candidate, i| result.core_uids[i] = candidate.uid;
    return result;
}
fn currentSelection(a: std.mem.Allocator, current: *const Game.Active, module_id: u32) !State {
    var roles: [22]Rules.Role = undefined;
    for (current.roles[0..current.role_count], 0..) |role, i| roles[i] = @import("GridFightPartner.zig").traitRole(current, role);
    var items = try Rules.equipmentInputs(a, current);
    defer items.deinit();
    var traits = try current.battle_trait_rules.buildWithAugments(a, roles[0..current.role_count], items.items, module_id, current.augments.items);
    defer Rules.deinitTraits(&traits);
    return select(current, traits.items);
}
pub fn refresh(game: *Game, a: std.mem.Allocator, module_id: u32) !void {
    if (game.hasLiveBattle()) return;
    const current = if (game.active) |*v| v else return;
    if (current.settlement_pending) return;
    current.hunter_state = try currentSelection(a, current, module_id);
}
fn preparation(a: std.mem.Allocator, state: State) !Wire.PreparationState {
    var result = Wire.PreparationState.init(a);
    errdefer result.deinit();
    try result.core_role_uids.appendSlice(state.core_uids[0..state.count]);
    return result;
}
pub fn appendPreparation(a: std.mem.Allocator, state: State, result: *Prep.TraitStateComponent) !void {
    var trait = Prep.TraitState.init(a);
    errdefer trait.deinit();
    trait.trait_id = 1002;
    try trait.effects.append(.{ .effect_id = 10021, .payload = .{ .hunter = try preparation(a, state) } });
    try result.traits.append(trait);
}
pub fn synchronize(game: *Game, a: std.mem.Allocator, module_id: u32, notify: *Prep.SyncUpdateResultScNotify) !bool {
    const previous = if (game.active) |current| current.hunter_state else return false;
    try refresh(game, a, module_id);
    const state = game.active.?.hunter_state;
    if (state.same(previous)) return false;
    var source = Prep.UpdateSource.init(a);
    errdefer source.deinit();
    try source.updates.append(.{ .payload = .{ .trait_effect = .{ .trait_id = 1002, .effect = .{ .effect_id = 10021, .payload = .{ .hunter = try preparation(a, state) } } } } });
    try notify.sources.append(source);
    std.log.scoped(.grid_fight).debug("Hunter cores: {any}", .{state.core_uids[0..state.count]});
    return true;
}
pub fn appendBattle(a: std.mem.Allocator, current: *const Game.Active, traits: []Protocol.grid_fight_battle.TeamTrait) !void {
    const state = try select(current, traits);
    for (traits) |*trait| {
        if (trait.team_trait_id != 1002 or trait.active_layer == 0) continue;
        var effect = Protocol.grid_fight_battle.TraitEffect.init(a);
        errdefer effect.deinit();
        effect.effect_id = 10021;
        effect.payload = .{ .hunter = Wire.BattleState.init(a) };
        for (state.core_uids[0..state.count]) |uid| {
            for (current.roles[0..current.role_count]) |role| {
                if (role.uid != uid) continue;
                try effect.get_payload_ptr(.hunter).?.core_role_ids.append(role.role_id);
                break;
            }
        }
        try trait.effects.append(effect);
    }
}
