//! Shared configured gifts for Augment303401, Portal134 and star-tiered Portal148.
const std = @import("std");
const Rewards = @import("GridFightRewards.zig");
const wire = @import("protocol").client.grid_fight;
const Self = @This();

pub const Pool = struct {
    kind: enum { gold, economy, roles, equipment, emblems, consumables },
    weight: u32 = 1,
    variants: []Rewards.ConfiguredVariant,
};
const Tier = struct { star: u32, pools: []const Pool };
const Document = struct {
    format: []const u8,
    role_pool: enum { reward, shop } = .reward,
    pools: []const Pool = &.{},
    star_tiers: []const Tier = &.{},
};
data: std.json.Parsed(Document),

pub fn load(a: std.mem.Allocator, directory: []const u8) !Self {
    return loadFile(a, directory, "GridFightIdolGiftConfig.json", "GridFightIdolGift/v1");
}

pub fn loadSurprise(a: std.mem.Allocator, directory: []const u8) !Self {
    return loadFile(a, directory, "GridFightSurpriseGiftConfig.json", "GridFightSurpriseGift/v1");
}

pub fn loadSampo(a: std.mem.Allocator, directory: []const u8) !Self {
    return loadFile(a, directory, "GridFightSampoGiftConfig.json", "GridFightSampoGift/v1");
}

fn loadFile(a: std.mem.Allocator, directory: []const u8, name: []const u8, expected_format: []const u8) !Self {
    const path = try std.fs.path.join(a, &.{ directory, name });
    defer a.free(path);
    const parsed = try @import("data/json_resource.zig").load(Document, a, path);
    errdefer parsed.deinit();
    if (!std.mem.eql(u8, parsed.value.format, expected_format)) return error.InvalidGridFightIdolGift;
    return .{ .data = parsed };
}

pub fn deinit(self: *Self) void {
    self.data.deinit();
}

// Called only for a completed perfect result, inside the existing first-result
// transaction. Acquisition/node countdown and one-shot payment use OnceEffect.
pub fn onPerfect(current: anytype) void {
    for (current.once_effects.items) |*entry| {
        const matches = (entry.source == .augment and entry.id == 303401) or (entry.source == .portal and (entry.id == 134 or entry.id == 148));
        if (matches and entry.pending and entry.remaining_nodes != 0) entry.remaining_nodes -= 1;
    }
}

pub fn grant(self: *const Self, state: anytype, a: std.mem.Allocator, config: anytype, source: *wire.UpdateSource) !void {
    return self.grantPools(self.data.value.pools, state, a, config, source);
}

// Resolve the tier at the delayed gift-open event, not at acquisition or each
// countdown step. Undeployed Sampo leaves the basic tier; front/back stars upgrade it.
pub fn grantSampo(self: *const Self, state: anytype, a: std.mem.Allocator, config: anytype, source: *wire.UpdateSource) !void {
    const current = &state.active.?;
    var star: u32 = 1;
    for (current.roles[0..current.role_count]) |role| {
        if (role.role_id == 1108 and role.pos_index >= 1 and role.pos_index <= 13) star = @max(star, role.star);
    }
    try self.grantForStar(star, state, a, config, source);
    std.log.scoped(.grid_fight).info("Sampo gift opened: star={d} node={d}", .{ star, current.action_base });
}

pub fn grantForStar(self: *const Self, star: u32, state: anytype, a: std.mem.Allocator, config: anytype, source: *wire.UpdateSource) !void {
    for (self.data.value.star_tiers) |tier| {
        if (tier.star == star) return self.grantPools(tier.pools, state, a, config, source);
    }
    return error.MissingGridFightSampoGiftTier;
}

fn grantPools(self: *const Self, pools: []const Pool, state: anytype, a: std.mem.Allocator, config: anytype, source: *wire.UpdateSource) !void {
    var total: u64 = 0;
    for (pools) |pool| total += pool.weight;
    if (total == 0) return error.UnsupportedGridFightIdolGift;
    const random = std.crypto.random;
    var ticket = random.uintLessThan(u64, total);
    const selected = for (pools) |pool| {
        if (ticket < pool.weight) break pool;
        ticket -= pool.weight;
    } else unreachable;
    const current = &state.active.?;
    // Keep the ordinary reward catalog's season/module/conditional identities,
    // just as State.spawnOrb does before freezing an ordinary reward.
    var rewards = config.rewards.?;
    rewards.roles = try config.rewards.?.stageRolesWithOptions(a, &config.shop.?, @import("GridFightRoleStages.zig").currentJingYuanRoleId(current), current.role_options);
    defer rewards.roles.deinit();
    if (self.data.value.role_pool == .shop) {
        var index: usize = 0;
        while (index < rewards.roles.items.len) {
            const definition = rewards.roles.items[index];
            const entry = current.role_rules.get(definition.role_id) orelse return error.InvalidGridFightRole;
            if (!config.shop.?.eligible(.{ .role_id = definition.role_id, .rarity = entry.rarity, .ordinary_pool = entry.ordinary_pool, .expert = entry.expert }, config.activity_module_id, current.unlocked_experts.items)) {
                _ = rewards.roles.orderedRemove(index);
                continue;
            }
            index += 1;
        }
    }
    var reward = try rewards.resolveConfiguredPool(a, random, selected.variants);
    defer reward.deinit();
    // Shared reward delivery: character rewards become fixed-role balls;
    // inventory/forge/nested-orb rewards retain their existing production paths.
    try @import("GridFightRewardDelivery.zig").grant(state, a, config, reward.first(), source);
    if (reward.extra) |values| for (values.items) |value| try @import("GridFightRewardDelivery.zig").grant(state, a, config, value, source);
    std.log.scoped(.grid_fight).info("Gift opened: source={d} ids={any} category={s}", .{ source.source_kind, source.source_args.items, @tagName(selected.kind) });
}
