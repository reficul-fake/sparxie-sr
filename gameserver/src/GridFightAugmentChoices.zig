//! Extra strategy offers retain independent action IDs and pre-drawn rerolls.
const std = @import("std");
const wire = @import("protocol").client.grid_fight;
const Effects = @import("GridFightEffects.zig");

// Existing investments grant three per-slot rerolls; futures grant none.
pub const reroll_limit: u32 = 3;
pub const Choice = struct {
    action_id: u32,
    source_id: u32,
    quality: Effects.Quality,
    acquired_action_base: u32,
    remaining_nodes: u32,
    max_roll_times: u32 = reroll_limit,
    prepared: bool = false,
    rounds: [4][3]u32 = [_][3]u32{.{ 0, 0, 0 }} ** 4,
    roll_times: [3]u32 = .{ 0, 0, 0 },
    selected: ?u32 = null,
};

pub fn schedule(current: anytype, source_id: u32, investment: Effects.AugmentInvestment) !void {
    for ([_]u32{ 0, investment.delay_nodes }, 0..) |delay, index| {
        if (index == 0 and !investment.immediate) continue;
        try current.extra_augment_choices.append(.{
            .action_id = current.next_choice_action_id,
            .source_id = source_id,
            .quality = investment.quality,
            .acquired_action_base = current.action_base,
            .remaining_nodes = delay,
            .max_roll_times = investment.rerolls,
        });
        current.next_choice_action_id += 1;
    }
}

pub fn next(current: anytype) ?usize {
    for (current.extra_augment_choices.items, 0..) |choice, i| {
        if (choice.selected == null and choice.remaining_nodes == 0) return i;
    }
    return null;
}

// The existing RoundBegin guard counts each accepted later node once, skipping
// the acquisition node and the route's skipped empty Supply checkpoints.
pub fn onNodeStart(current: anytype) void {
    for (current.extra_augment_choices.items) |*choice| {
        if (choice.selected != null or choice.remaining_nodes == 0 or choice.acquired_action_base == current.action_base) continue;
        choice.remaining_nodes -= 1;
    }
}

pub fn prepare(current: anytype, config: anytype) !void {
    const index = next(current) orelse return;
    const choice = &current.extra_augment_choices.items[index];
    if (choice.prepared) return;
    const catalog = config.catalog orelse return error.MissingGridFightCatalog;
    var rounds = try catalog.planAugments(std.crypto.random, current.is_over_charge_mode, config.activity_module_id, current.initial.node.chapter_id, [_]Effects.Quality{choice.quality} ** 3, choice.max_roll_times, current.augments.items);
    defer rounds.deinit();
    @memcpy(choice.rounds[0..rounds.items.len], rounds.items);
    choice.prepared = true;
}

pub fn pending(a: std.mem.Allocator, choice: Choice) !wire.PendingAction {
    var action = wire.PendingAction{ .action_id = choice.action_id, .payload = .{ .augment_selection = wire.AugmentSelection.init(a) } };
    errdefer action.deinit();
    for (choice.roll_times, 0..) |roll, slot| try action.get_payload_ptr(.augment_selection).?.candidates.append(.{
        .augment_id = choice.rounds[roll][slot],
        .roll_times = roll,
        .max_roll_times = choice.max_roll_times,
    });
    return action;
}

pub fn select(current: anytype, request: wire.HandlePendingActionCsReq) !u32 {
    const choice = &current.extra_augment_choices.items[next(current) orelse return error.InvalidGridFightChoice];
    const input = request.get_payload(.select_augment) orelse return error.UnadaptedRequest;
    if (request.action_id != choice.action_id or !choice.prepared) return error.InvalidGridFightChoice;
    for (choice.roll_times, 0..) |roll, slot| {
        if (choice.rounds[roll][slot] != input.augment_id) continue;
        if (std.mem.indexOfScalar(u32, current.augments.items, input.augment_id) != null) return error.InvalidGridFightChoice;
        try current.augments.append(input.augment_id);
        choice.selected = input.augment_id;
        return input.augment_id;
    }
    return error.InvalidGridFightChoice;
}

pub fn reroll(current: anytype, request: wire.HandlePendingActionCsReq) !bool {
    const choice = &current.extra_augment_choices.items[next(current) orelse return error.InvalidGridFightChoice];
    const input = request.get_payload(.reroll_augment) orelse return error.UnadaptedRequest;
    if (request.action_id != choice.action_id or !choice.prepared) return error.InvalidGridFightChoice;
    for (&choice.roll_times, 0..) |*roll, slot| {
        if (choice.rounds[roll.*][slot] != input.augment_id) continue;
        if (roll.* >= choice.max_roll_times) return false;
        roll.* += 1;
        return true;
    }
    return error.InvalidGridFightChoice;
}

pub fn repeated(current: anytype, action_id: u32, augment_id: u32) bool {
    for (current.extra_augment_choices.items) |choice| {
        if (choice.action_id == action_id) return choice.selected == augment_id;
    }
    return false;
}
