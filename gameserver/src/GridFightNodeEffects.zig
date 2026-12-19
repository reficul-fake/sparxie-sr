const std = @import("std");
const wire = @import("protocol").client.grid_fight;
const Config = @import("GridFightConfig.zig");
const Rewards = @import("GridFightRewards.zig");
const GlobalValues = @import("GridFightGlobalValues.zig");

pub const Recurring = struct {
    acquired: bool = false,
    acquired_action_base: u32 = 0,
};
const recurring_ids = [_]u32{ 200101, 200301, 300601, 202601, 202701, 301001, 301002 };
const inventory_recurring_ids = [_]u32{ 202401, 202402, 130101, 230601, 330601 };
const combat_growth_ids = [_]u32{ 250201, 351301 };
const CombatGrowth = struct {
    acquired: bool = false,
    acquired_action_base: u32 = 0,
    last_action_base: ?u32 = null,
    steps: u32 = 0,
};
pub fn combatGrowthSteps(current: anytype, id: u32) u32 {
    for (combat_growth_ids, current.node_effects.combat_growth) |known, growth| if (id == known) return growth.steps;
    return 0;
}

pub const Limited = struct {
    acquired: bool = false,
    acquired_action_base: u32 = 0,
    remaining: u32 = 0,
};

// Value-only storage is copied by Active rollback and serialized with its scalars.
pub const State = struct {
    entertainment: @import("GridFightEntertainment.zig").State = .{},
    combat_growth: [2]CombatGrowth = .{ .{}, .{} },
    march: Recurring = .{},
    fixed_income_chapters: [2]u32 = .{ 0, 0 },
    inventory_recurring: [inventory_recurring_ids.len]Recurring = [_]Recurring{.{}} ** inventory_recurring_ids.len,
    recurring: [recurring_ids.len]Recurring = [_]Recurring{.{}} ** recurring_ids.len,
    supply: Limited = .{},
    deposit: Recurring = .{},
    bench_shuffle: Recurring = .{},
    left_bench_shuffles: [2]Recurring = .{ .{}, .{} },
    thrifty: Recurring = .{},
    interest_buyout: Recurring = .{},
    arena_rewarded: bool = false,
    trait_milestone_action_base: ?u32 = null,
    trait_milestone_rewarded: bool = false,
    mentor_acquired_action_base: ?u32 = null,
    mentor_checked_action_base: ?u32 = null,
    long_term: [2]Limited = .{ .{}, .{} },
    search_acquired: bool = false,
    search_acquired_action_base: u32 = 0,
    search_boss_paid: bool = false,
    token_acquired: bool = false,
    token_acquired_action_base: u32 = 0,
    token_elapsed: u32 = 0,
    experience_started: bool = false,
    experience_trigger_action_base: u32 = 0,
    experience_remaining: u32 = 0,
};

// Called only after a successful new selection. Immediate grants belong to the
// ordinary acquire rules; these anchors reserve future nodes without paying now.
pub fn onAcquire(current: anytype, source: Config.Effects.Source, id: u32) void {
    @import("GridFightTemporaryEffects.zig").onAcquire(current, source, id);
    if (source == .augment) {
        @import("GridFightLevelEffects.zig").onAcquire(current, id);
        @import("GridFightPrankEffects.zig").onAcquire(current, id);
        @import("GridFightBattleSkipEffects.zig").onAcquire(current, id);
        @import("GridFightDaylightEffects.zig").onAcquire(current, id);
        @import("GridFightSmithEffects.zig").onAcquire(current, id);
        @import("GridFightPairedRoleEffects.zig").onAcquire(current, id);
    }
    const effects = &current.node_effects;
    if (source == .portal) {
        if (id == 138) onLevelChanged(current);
        return;
    }
    for (combat_growth_ids, &effects.combat_growth) |known, *growth| {
        if (id == known and !growth.acquired) growth.* = .{ .acquired = true, .acquired_action_base = current.action_base };
    }
    switch (id) {
        352501 => effects.march = .{ .acquired = true, .acquired_action_base = current.action_base },
        352702 => {
            if (effects.mentor_acquired_action_base == null) effects.mentor_acquired_action_base = current.action_base;
        },
        201801, 201802 => effects.fixed_income_chapters[if (id == 201801) 0 else 1] = current.initial.node.chapter_id,
        102101 => effects.bench_shuffle = .{ .acquired = true, .acquired_action_base = current.action_base },
        352101, 352102 => effects.left_bench_shuffles[if (id == 352101) 0 else 1] = .{ .acquired = true, .acquired_action_base = current.action_base },
        100501 => effects.deposit = .{ .acquired = true, .acquired_action_base = current.action_base },
        300101 => effects.thrifty = .{ .acquired = true, .acquired_action_base = current.action_base },
        300901 => effects.interest_buyout = .{ .acquired = true, .acquired_action_base = current.action_base },
        330501 => effects.supply = .{ .acquired = true, .acquired_action_base = current.action_base, .remaining = 5 },
        201301, 201302 => effects.long_term[if (id == 201301) 0 else 1] = .{
            .acquired = true,
            .acquired_action_base = current.action_base,
            .remaining = 3,
        },
        303701 => {
            effects.search_acquired = true;
            effects.search_acquired_action_base = current.action_base;
            effects.search_boss_paid = false;
        },
        331601 => {
            effects.token_acquired = true;
            effects.token_acquired_action_base = current.action_base;
            effects.token_elapsed = 0;
        },
        else => {
            for (recurring_ids, 0..) |recurring_id, i| {
                if (id != recurring_id) continue;
                effects.recurring[i] = .{ .acquired = true, .acquired_action_base = current.action_base };
                break;
            }
            for (inventory_recurring_ids, 0..) |recurring_id, i| {
                if (id != recurring_id) continue;
                effects.inventory_recurring[i] = .{ .acquired = true, .acquired_action_base = current.action_base };
                break;
            }
        },
    }
}

// grantExperience calls this after committing the resulting level. Acquiring
// Portal138 at or above level 8 uses the same anchor; further EXP never restarts it.
pub fn onLevelChanged(current: anytype) void {
    if (current.selected_portal_id != 138 or current.level < 8 or current.node_effects.experience_started) return;
    current.node_effects.experience_started = true;
    current.node_effects.experience_trigger_action_base = current.action_base;
    current.node_effects.experience_remaining = 3;
}

fn grant(self: anytype, a: std.mem.Allocator, config: Config, kind: Config.Effects.Source, id: u32, reward: Rewards.Grant, notify: *wire.SyncUpdateResultScNotify) !usize {
    var source = wire.UpdateSource.init(a);
    errdefer source.deinit();
    source.source_kind = @enumFromInt(@intFromEnum(kind));
    try source.source_args.append(id);
    try self.applyGrant(a, config, reward, &source);
    if (source.updates.items.len == 0) {
        source.deinit();
        return 0;
    }
    try notify.sources.append(source);
    return 1;
}

const Bench = struct { count: u32 = 0, left_role_id: u32 = 0, left_position: u32 = 23 };
fn benchInfo(current: anytype) Bench {
    var result = Bench{};
    for (current.roles[0..current.role_count]) |role| {
        if (role.pos_index < 14 or role.pos_index > 22) continue;
        result.count += 1;
        if (role.pos_index >= result.left_position) continue;
        result.left_position = role.pos_index;
        result.left_role_id = role.role_id;
    }
    return result;
}

// The caller owns the full Active transaction and the round_begin duplicate
// guard. Count once for each accepted node, including a new chapter's first node.
pub fn onNodeStart(self: anytype, a: std.mem.Allocator, config: Config, notify: *wire.SyncUpdateResultScNotify) !usize {
    const current = if (self.active) |*value| value else return error.MissingGridFightSession;
    const effects = &current.node_effects;
    for ([_]u32{ 201801, 201802 }, [_]u32{ 4, 6 }, [_]u32{ 2, 3 }, &effects.fixed_income_chapters) |id, exp, refreshes, *chapter| {
        if (chapter.* == 0 or chapter.* >= current.initial.node.chapter_id) continue;
        _ = try grant(self, a, config, .augment, id, .{ .experience = exp, .refreshes = refreshes }, notify);
        chapter.* = current.initial.node.chapter_id;
    }
    const starting_gold = current.gold;
    const bench = benchInfo(current);
    var applied: usize = try @import("GridFightPortalGrowth.zig").onNodeStart(self, a, config, notify);
    for (combat_growth_ids, &effects.combat_growth) |known, *growth| {
        if (std.mem.indexOfScalar(u32, current.augments.items, known) == null) continue;
        // Old saves have no acquisition anchor; start future growth here.
        if (!growth.acquired) {
            growth.* = .{ .acquired = true, .acquired_action_base = current.action_base };
            continue;
        }
        if (current.action_base == growth.acquired_action_base or growth.last_action_base == current.action_base) continue;
        growth.steps += 1;
        growth.last_action_base = current.action_base;
        applied += 1;
    }
    if (effects.march.acquired and current.action_base != effects.march.acquired_action_base) {
        var source = wire.UpdateSource.init(a);
        errdefer source.deinit();
        source.source_kind = @enumFromInt(10);
        try source.source_args.append(352501);
        try self.grantRoleOrOrb(a, config, 1001, 1, &source);
        try notify.sources.append(source);
        applied += 1;
    }
    if (effects.mentor_acquired_action_base) |acquired| {
        if (current.action_base != acquired and effects.mentor_checked_action_base != current.action_base) {
            // Freeze the entry condition even when the pair is on the bench;
            // moving them afterward cannot turn a retry into another node.
            effects.mentor_checked_action_base = current.action_base;
            var yanqing = false;
            var jingyuan = false;
            for (current.roles[0..current.role_count]) |role| {
                if (role.pos_index < 1 or role.pos_index > 13) continue;
                if (role.role_id == 1209) yanqing = true;
                const entry = current.role_rules.get(role.role_id) orelse return error.InvalidGridFightRole;
                if (entry.avatar_id == 1204) jingyuan = true;
            }
            if (yanqing and jingyuan) {
                const key = "Augment352702_SavedValue01";
                try GlobalValues.setValue(&current.global_values, key, GlobalValues.getValue(current.global_values.items, key) + 1);
                applied += 1;
            }
        }
    }
    if (effects.trait_milestone_action_base) |completed_node| {
        if (!effects.trait_milestone_rewarded and current.action_base != completed_node) {
            const rewards = config.rewards orelse return error.MissingGridFightRewards;
            var source = wire.UpdateSource.init(a);
            errdefer source.deinit();
            source.source_kind = @enumFromInt(10);
            try source.source_args.append(200901);
            // chooseEquipment category3 is Emblem. Use the existing uniform
            // simulator draw, allowing repeated identities among the five rolls.
            for (0..5) |_| {
                const id = try rewards.chooseEquipment(std.crypto.random, 3, false);
                try self.applyGrant(a, config, .{ .item_id = id }, &source);
            }
            try notify.sources.append(source);
            effects.trait_milestone_rewarded = true;
            effects.trait_milestone_action_base = null;
            applied += 1;
        }
    }
    if (effects.bench_shuffle.acquired and current.action_base != effects.bench_shuffle.acquired_action_base) {
        var source = wire.UpdateSource.init(a);
        errdefer source.deinit();
        source.source_kind = @enumFromInt(10);
        try source.source_args.append(102101);
        if (try @import("GridFightRoleEffects.zig").rerollRightmostBench(self, a, config, std.crypto.random, &source) != 0) {
            try notify.sources.append(source);
            applied += 1;
        } else source.deinit();
    }
    for ([_]u32{ 352101, 352102 }, effects.left_bench_shuffles) |id, anchor| {
        if (!anchor.acquired or current.action_base == anchor.acquired_action_base) continue;
        var source = wire.UpdateSource.init(a);
        errdefer source.deinit();
        source.source_kind = @enumFromInt(10);
        try source.source_args.append(id);
        if (try @import("GridFightRoleEffects.zig").rerollLeftmostBench(self, a, config, std.crypto.random, &source) != 0) {
            try notify.sources.append(source);
            applied += 1;
        } else source.deinit();
    }
    if (effects.deposit.acquired and current.action_base != effects.deposit.acquired_action_base and !current.economy_effects.previous_node_spent_gold) {
        applied += try grant(self, a, config, .augment, 100501, .{ .refreshes = 2 }, notify);
    }
    if (effects.thrifty.acquired and current.action_base != effects.thrifty.acquired_action_base and !current.economy_effects.previous_node_spent_gold) {
        const maximum_interest = self.interestLimit();
        if (maximum_interest != 0) {
            applied += try grant(self, a, config, .augment, 300101, .{ .gold = maximum_interest }, notify);
            @import("GridFightEconomyEffects.zig").recordInterest(current, maximum_interest);
            applied += try @import("GridFightEconomyEffects.zig").applyInterestContract(self, a, config, notify);
        }
    }
    if (effects.interest_buyout.acquired and current.action_base != effects.interest_buyout.acquired_action_base) {
        applied += try grant(self, a, config, .augment, 300901, .{ .experience = 4 }, notify);
    }
    if (effects.supply.acquired and effects.supply.remaining != 0 and current.action_base != effects.supply.acquired_action_base) {
        applied += try grant(self, a, config, .augment, 330501, .{ .item_id = 99999 }, notify);
        effects.supply.remaining -= 1;
    }
    for ([_]u32{ 201301, 201302 }, [_]u32{ 7, 9 }, &effects.long_term) |id, amount, *schedule| {
        if (!schedule.acquired or schedule.remaining == 0 or current.action_base == schedule.acquired_action_base) continue;
        applied += try grant(self, a, config, .augment, id, .{ .gold = amount }, notify);
        schedule.remaining -= 1;
    }
    if (effects.search_acquired and current.action_base != effects.search_acquired_action_base) {
        applied += try grant(self, a, config, .augment, 303701, .{ .refreshes = 1 }, notify);
    }
    if (effects.token_acquired and current.action_base != effects.token_acquired_action_base) {
        if (effects.token_elapsed == 3) {
            applied += try grant(self, a, config, .augment, 331601, .{ .item_id = 350107 }, notify);
            effects.token_elapsed = 0;
        } else {
            effects.token_elapsed += 1;
        }
    }
    for (recurring_ids ++ inventory_recurring_ids, 0..) |id, index| {
        const anchor = if (index < recurring_ids.len) effects.recurring[index] else effects.inventory_recurring[index - recurring_ids.len];
        if (!anchor.acquired or current.action_base == anchor.acquired_action_base) continue;
        if (id == 130101 or id == 230601 or id == 330601) {
            applied += try rerollInventory(self, a, config, id, notify);
            continue;
        }
        const reward: Rewards.Grant = switch (id) {
            200101 => .{ .gold = 2 },
            200301 => .{ .refreshes = 1 },
            300601 => if (bench.left_role_id == 0) .{} else .{
                .experience = (current.role_rules.get(bench.left_role_id) orelse return error.InvalidGridFightRole).rarity,
            },
            202601 => if (bench.count <= 4) .{ .experience = 3 } else .{},
            202401, 202402 => if (hasStoredEquipment(current)) .{} else .{ .experience = 2 },
            202701 => if (bench.count >= 8) .{ .experience = 3 } else .{},
            301001, 301002 => .{ .refreshes = @min(3, (starting_gold -| 50) / 10) },
            else => unreachable,
        };
        if (reward.gold == 0 and reward.experience == 0 and reward.refreshes == 0) continue;
        applied += try grant(self, a, config, .augment, id, reward, notify);
    }
    if (current.selected_portal_id == 138 and effects.experience_remaining != 0 and current.action_base != effects.experience_trigger_action_base) {
        applied += try grant(self, a, config, .portal, 138, .{ .experience = 12 }, notify);
        effects.experience_remaining -= 1;
    }
    return applied;
}

fn isBoss(current: anytype, config: Config) !bool {
    const lifecycle = config.lifecycle orelse return error.MissingGridFightLifecycle;
    const node = current.initial.node;
    for (lifecycle.routes.value) |route| {
        if (route.ID != node.route_id or route.ChapterID != node.chapter_id or route.SectionID != node.section_id) continue;
        return std.mem.eql(u8, (try lifecycle.node(route)).NodeType, "Boss");
    }
    return error.MissingGridFightNode;
}

// The authored text says "clear the next Boss", unlike the unconditional
// "after the next Boss" of 303501. A loss does not consume this one-time payout.
pub fn onBattleEnd(self: anytype, a: std.mem.Allocator, config: Config, won: bool, notify: *wire.SyncUpdateResultScNotify) !usize {
    const current = if (self.active) |*value| value else return error.MissingGridFightSession;
    const effects = &current.node_effects;
    var applied: usize = 0;
    // Treat the authored eight-trait condition as a once-per-game milestone.
    // Independent traits use the same activation table and count here as well.
    if (!effects.trait_milestone_rewarded and effects.trait_milestone_action_base == null and
        std.mem.indexOfScalar(u32, current.augments.items, 200901) != null)
    {
        const battle = self.battle orelse return error.MissingGridFightBattle;
        const entered = try @import("protocol").client.cur_battle.SceneBattleInfo.decode(battle.payload, a);
        defer entered.deinit();
        const grid = entered.grid_fight_data orelse return error.MissingGridFightBattle;
        var active_traits: [8]u32 = undefined;
        var trait_count: usize = 0;
        for (grid.traits.items) |trait| {
            if (trait.active_layer == 0 or std.mem.indexOfScalar(u32, active_traits[0..trait_count], trait.team_trait_id) != null) continue;
            active_traits[trait_count] = trait.team_trait_id;
            trait_count += 1;
            if (trait_count == active_traits.len) {
                effects.trait_milestone_action_base = current.action_base;
                break;
            }
        }
    }
    if (current.selected_portal_id == 104 and current.keep_win_count >= 5 and !effects.arena_rewarded) {
        // Portal104.DelayedShowBonus350701 -> Item350701 (wealth diamond).
        applied += try grant(self, a, config, .portal, 104, .{ .item_id = 350701 }, notify);
        effects.arena_rewarded = true;
    }
    if (!effects.search_acquired or effects.search_boss_paid or !won or !try isBoss(current, config)) return applied;
    const shop = config.shop orelse return error.MissingGridFightShop;
    var value: u32 = 0;
    for (current.roles[0..current.role_count]) |role| value += try shop.sellPrice(role.role_id, role.star);
    applied += try grant(self, a, config, .augment, 303701, .{ .gold = value }, notify);
    // An empty team has value zero, which still consumes the next-Boss trigger.
    effects.search_boss_paid = true;
    return applied;
}

fn hasStoredEquipment(current: anytype) bool {
    for (current.equipment.items) |item| {
        if (item.role_uid == 0) return true;
        for (current.roles[0..current.role_count]) |role| {
            if (role.uid == item.role_uid and role.pos_index >= 14 and role.pos_index <= 22) return true;
        }
    }
    return false;
}

fn rerollInventory(state: anytype, a: std.mem.Allocator, config: Config, id: u32, notify: *wire.SyncUpdateResultScNotify) !usize {
    _ = config;
    const current = &state.active.?;
    var source = wire.UpdateSource.init(a);
    errdefer source.deinit();
    source.source_kind = @enumFromInt(10);
    try source.source_args.append(id);
    var update = wire.ItemUpdate.init(a);
    errdefer update.deinit();
    for (current.equipment.items) |*item| {
        if (item.role_uid != 0) continue;
        const old = try current.equipment_rules.equipment(item.info.item_id);
        var chosen: ?u32 = null;
        var seen: usize = 0;
        for (current.equipment_rules.equipment_rows.value) |candidate| {
            if (candidate.ID == old.ID or !std.mem.eql(u8, old.EquipCategory, candidate.EquipCategory)) continue;
            seen += 1;
            if (std.crypto.random.uintLessThan(usize, seen) == 0) chosen = candidate.ID;
        }
        if (chosen) |next| {
            item.info.item_id = next;
            try update.equipment.append((item.info).toWire(a));
        }
    }
    if (update.equipment.items.len == 0) {
        update.deinit();
        source.deinit();
        return 0;
    }
    try source.updates.append(.{ .payload = .{ .items = update } });
    update = wire.ItemUpdate.init(a);
    try notify.sources.append(source);
    return 1;
}
