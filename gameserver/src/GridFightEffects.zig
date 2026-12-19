const std = @import("std");
const Json = @import("data/json_resource.zig");
const Self = @This();
pub const Source = enum(u32) { augment = 10, portal = 11 };
pub const Event = enum { acquire, augment_acquired, equipment_crafted, level_reached, round_begin, chapter_begin, battle_start, battle_end, battle_win, battle_loss, battle_perfect, battle_not_perfect };
pub const NodeType = enum { Boss, CampMonster, EliteBranch, Monster, Supply };
pub const Quality = enum { Silver, Gold, Prismatic };
pub const AugmentInvestment = struct { quality: Quality, delay_nodes: u32, immediate: bool = true, rerolls: u32 = 3 };
pub const ExtraAugmentNode = struct { chapter_id: u32, section_id: u32 };
pub const GlobalValueCondition = struct { key: []const u8, minimum: u32 = 1 };
pub const BuyExpDiscount = struct { min_level: u32, amount: u32 };
pub const Reward = struct {
    kind: enum { gold, bench_limit, exchange_health_gold, fixed_role_investment, chapter_shop, role, expert_role, promote_deployed, sell_all_roles, free_purchases, recruit_roles, acquisition_gold, spend_all_gold, gold_missing_health, health_loss, level_limit, random_item, random_implant, npc, npc_copy, npc_reroll_emblems, reincarnator_equipment, idol_gift, surprise_gift, sampo_gift, npc_random_equipment, npc_with_emblems, role_growth_per_ingredient, gold_per_owned_augment, forge, orb, gold_orb, bonus, experience, refreshes, item, random_role, all_roles, random_equipment, all_equipment, copy_emblem, health, shop_stock },
    amount: u32,
    id: u32 = 0,
    star: u32 = 1,
    second_id: u32 = 0,
    unit_cost: u32 = 1,
    max_hp_gain: u32 = 0,
};
// Pending and paid one-shot effects share the existing saved/rollback-owned list.
pub const OnceEffect = struct {
    source: Source,
    id: u32,
    pending: bool = false,
    acquired_action_base: u32 = 0,
    remaining_nodes: u32 = 0,
    gold_at_acquire: u32 = 0,
};

pub const Rule = struct {
    source: Source,
    id: u32,
    event: Event,
    complete: bool = true,
    perfect_substitute_limit: u32 = 0,
    npc_emblem_drop_chance: ?f64 = null,
    once: bool = false,
    delay_nodes: ?u32 = null,
    minimum_level: ?u32 = null,
    global_value: ?GlobalValueCondition = null,
    chapter_id: ?u32 = null,
    node_type: ?NodeType = null,
    buy_exp_discount: ?BuyExpDiscount = null,
    interest_cap: ?u32 = null,
    disable_interest: bool = false,
    keep_win_count: ?u32 = null,
    invalidate_affix: bool = false,
    extra_augment_node: ?ExtraAugmentNode = null,
    augment_investment: ?AugmentInvestment = null,
    rewards: std.ArrayList(Reward),
};
rules: std.ArrayList(Rule),

pub fn load(a: std.mem.Allocator, path: []const u8) !Self {
    const Row = struct {
        source: Source,
        id: u32,
        event: Event,
        complete: bool = true,
        perfect_substitute_limit: u32 = 0,
        npc_emblem_drop_chance: ?f64 = null,
        once: bool = false,
        delay_nodes: ?u32 = null,
        minimum_level: ?u32 = null,
        global_value: ?GlobalValueCondition = null,
        chapter_id: ?u32 = null,
        node_type: ?NodeType = null,
        buy_exp_discount: ?BuyExpDiscount = null,
        interest_cap: ?u32 = null,
        disable_interest: bool = false,
        keep_win_count: ?u32 = null,
        invalidate_affix: bool = false,
        extra_augment_node: ?ExtraAugmentNode = null,
        augment_investment: ?AugmentInvestment = null,
        rewards: []const Reward,
    };
    const Document = struct { format: []const u8, rules: []const Row };
    const parsed = try Json.load(Document, a, path);
    defer parsed.deinit();
    if (!std.mem.eql(u8, parsed.value.format, "GridFightEffects/4.5.51/v1")) return error.InvalidGridFightEffects;
    var result = Self{ .rules = std.ArrayList(Rule).init(a) };
    errdefer result.deinit();
    for (parsed.value.rules) |row| {
        if (row.npc_emblem_drop_chance) |chance| {
            if (!(chance >= 0 and chance <= 1)) return error.InvalidGridFightEffects;
        }
        var rewards = std.ArrayList(Reward).init(a);
        errdefer rewards.deinit();
        try rewards.appendSlice(row.rewards);
        const global_value: ?GlobalValueCondition = if (row.global_value) |condition|
            .{ .key = try a.dupe(u8, condition.key), .minimum = condition.minimum }
        else
            null;
        errdefer if (global_value) |condition| a.free(condition.key);
        try result.rules.append(.{ .source = row.source, .id = row.id, .event = row.event, .complete = row.complete, .perfect_substitute_limit = row.perfect_substitute_limit, .npc_emblem_drop_chance = row.npc_emblem_drop_chance, .once = row.once, .delay_nodes = row.delay_nodes, .minimum_level = row.minimum_level, .global_value = global_value, .chapter_id = row.chapter_id, .node_type = row.node_type, .buy_exp_discount = row.buy_exp_discount, .interest_cap = row.interest_cap, .disable_interest = row.disable_interest, .keep_win_count = row.keep_win_count, .invalidate_affix = row.invalidate_affix, .extra_augment_node = row.extra_augment_node, .augment_investment = row.augment_investment, .rewards = rewards });
    }
    return result;
}
pub fn deinit(self: *Self) void {
    for (self.rules.items) |*rule| {
        if (rule.global_value) |condition| self.rules.allocator.free(condition.key);
        rule.rewards.deinit();
    }
    self.rules.deinit();
}

pub fn hasRules(self: *const Self, source: Source, id: u32) bool {
    for (self.rules.items) |rule| if (rule.source == source and rule.id == id) return true;
    return false;
}

pub fn hasCompleteRules(self: *const Self, source: Source, id: u32) bool {
    var found = false;
    for (self.rules.items) |rule| {
        if (rule.source != source or rule.id != id) continue;
        found = true;
        if (!rule.complete) return false;
    }
    return found;
}
pub fn buyExpDiscount(self: *const Self, portal: ?u32, augments: []const u32, level: u32) u32 {
    var amount: u32 = 0;
    for (self.rules.items) |rule| {
        const discount = rule.buy_exp_discount orelse continue;
        const owned = if (rule.source == .portal) portal == rule.id else std.mem.indexOfScalar(u32, augments, rule.id) != null;
        if (owned and level >= discount.min_level) amount += discount.amount;
    }
    return amount;
}

// Raising the cap cannot lower an already higher cap. Explicitly disabling
// interest takes precedence over all raises, independently of acquisition order.
pub fn interestLimit(self: *const Self, portal: ?u32, augments: []const u32, base: u32) u32 {
    var limit = base;
    for (self.rules.items) |rule| {
        const owned = if (rule.source == .portal) portal == rule.id else std.mem.indexOfScalar(u32, augments, rule.id) != null;
        if (!owned) continue;
        if (rule.disable_interest) return 0;
        if (rule.interest_cap) |cap| limit = @max(limit, cap);
    }
    return limit;
}

// Authored extra-selection coordinates use the existing per-node action flow.
pub fn hasExtraAugmentNode(self: *const Self, portal: ?u32, augments: []const u32, chapter: u32, section: u32) bool {
    for (self.rules.items) |rule| {
        const node = rule.extra_augment_node orelse continue;
        if (node.chapter_id != chapter or node.section_id != section) continue;
        const owned = if (rule.source == .portal) portal == rule.id else std.mem.indexOfScalar(u32, augments, rule.id) != null;
        if (owned) return true;
    }
    return false;
}

pub fn scheduleDelayed(current: anytype, rule: Rule) !void {
    const delay = rule.delay_nodes orelse return;
    for (current.once_effects.items) |entry| if (entry.source == rule.source and entry.id == rule.id) return;
    try current.once_effects.append(.{
        .source = rule.source,
        .id = rule.id,
        .pending = true,
        .acquired_action_base = current.action_base,
        .remaining_nodes = delay,
        .gold_at_acquire = current.gold,
    });
}

pub fn advanceDelayed(current: anytype) void {
    for (current.once_effects.items) |*entry| {
        if (!entry.pending or entry.remaining_nodes == 0 or entry.acquired_action_base == current.action_base) continue;
        entry.remaining_nodes -= 1;
    }
}

pub fn delayedReady(current: anytype, rule: Rule) bool {
    if (rule.delay_nodes == null) return true;
    for (current.once_effects.items) |entry| if (entry.source == rule.source and entry.id == rule.id) {
        return entry.pending and entry.remaining_nodes == 0;
    };
    return false;
}

pub fn markOnce(current: anytype, rule: Rule) !void {
    for (current.once_effects.items) |*entry| if (entry.source == rule.source and entry.id == rule.id) {
        entry.pending = false;
        return;
    };
    try current.once_effects.append(.{ .source = rule.source, .id = rule.id });
}
