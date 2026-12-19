//! Supply/Draft candidate policy and frozen action state.
//! Each offer freezes a role and the loose items granted alongside it.
const std = @import("std");
const wire = @import("protocol").client.grid_fight;
const Shop = @import("GridFightShop.zig");
const Rewards = @import("GridFightRewards.zig");
pub const capacity = 8;
// Red and Blue Diamonds are Materials outside both chapter pools.
pub const diamond_supply_equipment = [_]u32{ 350601, 350602 };
pub const Settings = struct {
    candidate_count: u32 = 4,
    max_rarity: u32 = 5,
    max_refreshes: u32 = 1,
    select_count: u32 = 1,
    equipment_count: u32 = 1,
    equipment_pool: enum { basic, advanced } = .basic,
    diamond_supply: bool = false,
};
pub const Candidate = struct { role_id: u32 = 0, equipment_ids: [2]u32 = .{ 0, 0 } };
pub const State = struct {
    active: bool = false,
    before_boss: bool = false,
    all_used: [3]u32 = .{ 0, 0, 0 },
    final_gold_paid: bool = false,
    count: usize = 0,
    candidates: [capacity]Candidate = [_]Candidate{.{}} ** capacity,
    refresh_count: u32 = 0,
    max_refreshes: u32 = 1,
    select_count: u32 = 1,
    last_action_id: u32 = 0,
    last_index: u32 = 0,
};
pub fn roll(random: std.Random, settings: Settings, shop: *const Shop, rewards: *const Rewards, module_id: u32, unlocked: []const u32) !State {
    return rollWithStage(random, settings, shop, rewards, module_id, unlocked, null);
}

pub fn rollWithStage(random: std.Random, settings: Settings, shop: *const Shop, rewards: *const Rewards, module_id: u32, unlocked: []const u32, stage: ?u32) !State {
    return rollWithOptions(random, settings, shop, rewards, module_id, unlocked, stage, .{});
}

pub fn rollWithOptions(random: std.Random, settings: Settings, shop: *const Shop, rewards: *const Rewards, module_id: u32, unlocked: []const u32, stage: ?u32, role_options: @import("GridFightRoleSwitch.zig").State) !State {
    var result = State{ .active = true, .max_refreshes = settings.max_refreshes, .select_count = settings.select_count };
    var seen: usize = 0;
    for (shop.roles.items) |base| {
        const role = shop.resolveRoleOptions(base, stage, role_options) orelse continue;
        if (shop.isBanned(base.role_id, module_id)) continue;
        if (role.rarity > settings.max_rarity or !shop.eligible(role, module_id, unlocked)) continue;
        seen += 1;
        if (result.count < settings.candidate_count) {
            result.candidates[result.count].role_id = role.role_id;
            result.count += 1;
        } else {
            const i = random.uintLessThan(usize, seen);
            if (i < result.count) result.candidates[i].role_id = role.role_id;
        }
    }
    if (result.count != settings.candidate_count) return error.MissingGridFightSupplyCandidates;
    random.shuffle(Candidate, result.candidates[0..result.count]);
    for (result.candidates[0..result.count]) |*candidate| {
        for (candidate.equipment_ids[0..settings.equipment_count], 0..) |*id, i| {
            const category: u32 = switch (settings.equipment_pool) {
                .basic => 1,
                .advanced => if (random.float(f64) < 0.10) 3 else 2, // Emblem / Craftable
            };
            id.* = try rewards.chooseEquipment(random, category, false);
            while (i != 0 and id.* == candidate.equipment_ids[0]) id.* = try rewards.chooseEquipment(random, category, false);
        }
    }
    // Simulator policy, not an authored table probability: each new Supply
    // plan has a 10% chance to replace one candidate's first item with a red/blue diamond.
    // The replacement is visible in the offer and stays fixed until a reroll.
    if (settings.diamond_supply and result.count != 0 and random.float(f64) < 0.10) {
        const index = random.uintLessThan(usize, result.count);
        result.candidates[index].equipment_ids[0] = diamond_supply_equipment[random.uintLessThan(usize, diamond_supply_equipment.len)];
    }
    return result;
}
pub fn pending(a: std.mem.Allocator, current: State, action_id: u32) !wire.PendingAction {
    var result = wire.PendingAction{ .action_id = action_id, .payload = .{ .supply_selection = wire.SupplySelection.init(a) } };
    errdefer result.deinit();
    const selection = result.get_payload_ptr(.supply_selection).?;
    selection.max_refreshes = current.max_refreshes;
    selection.refresh_count = current.refresh_count;
    selection.select_count = current.select_count;
    for (current.candidates[0..current.count]) |candidate| {
        var item = wire.SupplyCandidate.init(a);
        errdefer item.deinit();
        item.role_id = candidate.role_id;
        for (candidate.equipment_ids) |id| if (id != 0) try item.equipment_ids.append(id);
        try selection.candidates.append(item);
    }
    return result;
}

pub const all_ids = [_]u32{ 131001, 203501, 331701 };
pub const all_limits = [_]u32{ 1, 2, 99 };
pub fn settingsFor(current: anytype, base: Settings) Settings {
    var settings = base;
    // Approximate the chapter-specific Draft pools with cost ceilings 3/4/5.
    settings.max_rarity = @min(base.max_rarity, current.initial.node.chapter_id + 2);
    settings.equipment_pool = if (current.initial.node.chapter_id == 3) .advanced else .basic;
    for (all_ids) |id| if (std.mem.indexOfScalar(u32, current.augments.items, id) != null) {
        settings.candidate_count = @max(@as(u32, 1), settings.candidate_count -| 2);
    };
    if (current.talents.extra_supply_choice) settings.candidate_count = @min(capacity, settings.candidate_count + 1);
    settings.max_refreshes = @max(base.max_refreshes, current.talents.supply_refreshes);
    settings.diamond_supply = current.talents.diamond_supply;
    if (current.selected_portal_id == 108) settings.equipment_count = 2;
    return settings;
}
pub fn inherit(current: *State, previous: State) void {
    current.last_action_id = previous.last_action_id;
    current.last_index = previous.last_index;
    current.all_used = previous.all_used;
    current.final_gold_paid = previous.final_gold_paid;
    current.before_boss = previous.before_boss;
}
