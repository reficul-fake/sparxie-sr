//! Native immediate equipment recommendation selection; no board entity.
const std = @import("std");
const Wire = @import("protocol").client.grid_fight;
const Game = @import("GridFightState.zig");
const Config = @import("GridFightConfig.zig");

pub const State = struct {
    action_id: u32 = 0,
    equipment_ids: [4]u32 = .{ 0, 0, 0, 0 },
    last_action_id: u32 = 0,
    last_choice: u32 = 0,
};

pub fn hasPending(state: State) bool {
    return state.action_id != 0;
}

pub fn pending(a: std.mem.Allocator, state: State) !?Wire.PendingAction {
    if (!hasPending(state)) return null;
    var result = Wire.PendingAction{ .action_id = state.action_id, .payload = .{ .recommended_equipment_selection = Wire.RecommendedEquipmentSelection.init(a) } };
    errdefer result.deinit();
    try result.get_payload_ptr(.recommended_equipment_selection).?.equipment_ids.appendSlice(&state.equipment_ids);
    return result;
}

pub fn begin(game: *Game, a: std.mem.Allocator, equipment_ids: []const u32, source: *Wire.UpdateSource) !void {
    const current = if (game.active) |*value| value else return error.MissingGridFightSession;
    const state = &current.recommended_equipment_state;
    if (hasPending(state.*) or equipment_ids.len != state.equipment_ids.len) return error.InvalidGridFightChoice;
    @memcpy(&state.equipment_ids, equipment_ids);
    state.action_id = current.next_choice_action_id;
    current.next_choice_action_id += 1;
    try source.updates.append(.{ .payload = .{ .pending_action = (try pending(a, state.*)).? } });
}

// Native Select(uint) forwards the Lua argument unchanged. The recovered
// sender fixes the wire field, but does not expose whether Lua supplies an
// equipment ID or a zero-based list index. Accept only this offer's choices.
fn selectedItem(state: State, choice: u32) ?u32 {
    if (std.mem.indexOfScalar(u32, &state.equipment_ids, choice) != null) return choice;
    if (choice < state.equipment_ids.len) return state.equipment_ids[choice];
    return null;
}

pub fn repeated(state: State, request: Wire.HandlePendingActionCsReq) bool {
    const input = request.get_payload(.select_recommended_equipment) orelse return false;
    return state.last_action_id != 0 and request.action_id == state.last_action_id and input.choice == state.last_choice;
}

pub fn select(game: *Game, a: std.mem.Allocator, config: Config, request: Wire.HandlePendingActionCsReq, source: *Wire.UpdateSource) !void {
    const current = if (game.active) |*value| value else return error.MissingGridFightSession;
    const state = &current.recommended_equipment_state;
    const input = request.get_payload(.select_recommended_equipment) orelse return error.InvalidGridFightChoice;
    if (game.hasLiveBattle() or !hasPending(state.*) or request.action_id != state.action_id) return error.InvalidGridFightChoice;
    const id = selectedItem(state.*, input.choice) orelse return error.InvalidGridFightChoice;
    _ = try game.grantEquipment(a, config, id, source, .selected);
    state.last_action_id = state.action_id;
    state.last_choice = input.choice;
    state.action_id = 0;
}
