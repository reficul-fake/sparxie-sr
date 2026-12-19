//! Three-star special shelf and ordinary single-slot Cyrene poems.
const std = @import("std");
const Game = @import("GridFightState.zig");
const Config = @import("GridFightConfig.zig");
const Wire = @import("protocol").client.grid_fight;
const Self = @This();
pub const State = struct {
    shelf_unlocked: bool = false,
    poems_unlocked: bool = false,
    left_star_node: u32 = 0,
    left_star_active: bool = false,
    perfect_gold: u32 = 0,
    front_rank: u32 = 0,
    poem_damage: u32 = 0,
    poem_speed: u32 = 0,
    poem_damage_reduce: u32 = 0,
    memory_front: u32 = 0,
    difficulty_reduction: u32 = 0,
    damage: u32 = 0,
    damage_reduce: u32 = 0,
};
pub const Row = struct { ID: u32, Cost: u32, Quality: u32 = 1, EffectParamList: []const struct { Value: f64 } = &.{} };
rows: std.json.Parsed([]const Row),
pub fn load(a: std.mem.Allocator, directory: []const u8) !Self {
    const path = try std.fs.path.join(a, &.{ directory, "GridFightSpecialGoods.json" });
    defer a.free(path);
    return .{ .rows = try @import("data/json_resource.zig").load([]const Row, a, path) };
}
pub fn deinit(self: *Self) void {
    self.rows.deinit();
}
fn row(self: *const Self, id: u32) !Row {
    for (self.rows.value) |value| if (value.ID == id) return value;
    return error.InvalidGridFightGoods;
}
pub fn parameter(value: Row, index: usize, scale: f64) u32 {
    return @intFromFloat(@round(value.EffectParamList[index].Value * scale));
}
pub fn hasShelf(game: *const Game) bool {
    const current = game.active orelse return false;
    for (current.shop_offers) |offer| if (offer.special_goods_id != 0) return true;
    return false;
}
pub fn synchronize(game: *Game, a: std.mem.Allocator, config: Config, notify: *Wire.SyncUpdateResultScNotify) !bool {
    const current = if (game.active) |*v| v else return false;
    if (current.cyrene_state.shelf_unlocked or game.hasLiveBattle()) return false;
    const role = for (current.roles[0..current.role_count]) |owned| {
        if (owned.role_id == 1415 and owned.star >= 3) break owned;
    } else return false;
    _ = role;
    const rules = config.cyrene orelse return error.MissingGridFightCyrene;
    for (&current.shop_offers, 0..) |*offer, index| {
        const goods_id: u32 = 201 + @as(u32, @intCast(index));
        const goods = try rules.row(goods_id);
        offer.* = .{ .role_id = 0, .special_goods_id = goods_id, .price = goods.Cost };
    }
    @import("GridFightShopFeedback.zig").neutralReplacement(current, 31);
    current.shop_sold = 0;
    current.shop_locked = false;
    current.cyrene_state.shelf_unlocked = true;
    var source = Wire.UpdateSource.init(a);
    errdefer source.deinit();
    // D142A70 accepts22 alongside purchases8; this carries the special shelf,
    // not the ordinary refresh source7. No fabricated role-acquisition event.
    source.source_kind = @enumFromInt(22);
    try source.updates.append(.{ .payload = .{ .shop = try game.makeShopUpdate(a) } });
    try notify.sources.append(source);
    std.log.scoped(.grid_fight).info("Cyrene star3 special shelf unlocked: goods201..205", .{});
    return true;
}
pub fn bonus(game: *Game, a: std.mem.Allocator, config: Config, id: u32, source: *Wire.UpdateSource) !void {
    var reward = try config.rewards.?.resolveBonus(a, std.crypto.random, id);
    defer reward.deinit();
    try @import("GridFightRewardDelivery.zig").grant(game, a, config, reward.first(), source);
    if (reward.extra) |values| for (values.items) |value| try @import("GridFightRewardDelivery.zig").grant(game, a, config, value, source);
}
// Only a requested special slot uses this route. Roles beside a poem keep the
// ordinary purchase/automatic-merge path, including a full bench pair purchase.
pub fn redeemPoem(game: *Game, a: std.mem.Allocator, config: Config, id: u32, source: *Wire.UpdateSource) anyerror!void {
    const rules = config.cyrene orelse return error.MissingGridFightCyrene;
    try @import("GridFightCyrenePoems.zig").apply(game, a, config, try rules.row(id), source);
}
pub fn isSpecialPurchase(game: *const Game, indices: []const u32) bool {
    const current = game.active orelse return false;
    for (indices) |index| {
        if (index < current.shop_offers.len and current.shop_offers[index].special_goods_id != 0) return true;
    }
    return false;
}

pub const replacement_percent: u32 = 15; // User-chosen simulator probability.
// Provisional interpretation of30041's25/4/1: Quality2/3/4; remainder Quality1.
pub const quality_weights = [_]u32{ 70, 25, 4, 1 };
pub fn applyLeftStar(current: *const Game.Active, offers: []Config.Shop.Offer, shop: *const Config.Shop) !void {
    if (current.cyrene_state.left_star_active and current.cyrene_state.left_star_node == current.action_base) {
        offers[0].star = 2;
        // Use the authored star2 price; ordinary free-purchase credits remain separate.
        // The Shop caller normally fills price for star1.
        offers[0].price = try shop.buyPrice(offers[0].role_id, 2);
    }
}
pub fn rollPoem(self: *const Self, random: std.Random, current: *Game.Active, offers: []Config.Shop.Offer, shop: *const Config.Shop) !void {
    try applyLeftStar(current, offers, shop);
    if (self.choosePoem(random, current)) |offer| offers[offers.len - 1] = offer;
}
// Choose before ordinary sampling so a crystal does not consume a hidden role roll.
pub fn choosePoem(self: *const Self, random: std.Random, current: *const Game.Active) ?Config.Shop.Offer {
    if (!current.cyrene_state.poems_unlocked) return null;
    const deployed = for (current.roles[0..current.role_count]) |role| {
        if (role.role_id == 1415 and role.pos_index >= 1 and role.pos_index <= 13) break true;
    } else false;
    if (!deployed or random.uintLessThan(u32, 100) >= replacement_percent) return null;
    var quality_roll = random.uintLessThan(u32, 100);
    const quality: u32 = for (quality_weights, 1..) |weight, tier| {
        if (quality_roll < weight) break @intCast(tier);
        quality_roll -= weight;
    } else unreachable;
    var choices: [38]Row = undefined;
    var count: usize = 0;
    for (self.rows.value) |goods| {
        if (goods.ID < 101 or goods.ID > 138 or goods.Quality != quality) continue;
        choices[count] = goods;
        count += 1;
    }
    if (count == 0) return null;
    const goods = choices[random.uintLessThan(usize, count)];
    return .{ .role_id = 0, .special_goods_id = goods.ID, .price = goods.Cost };
}

pub fn onBattleEnd(game: *Game, a: std.mem.Allocator, config: Config, won: bool, progress: u32, notify: *Wire.SyncUpdateResultScNotify) !usize {
    const snapshot = game.battle orelse return 0;
    if (snapshot.result != null) return 0;
    var battle = try @import("protocol").client.cur_battle.SceneBattleInfo.decode(snapshot.payload, a);
    defer battle.deinit();
    const grid = battle.grid_fight_data orelse return 0;
    const current = &game.active.?;
    var changed: usize = 0;
    // Frozen GridFight RoleData includes both front and backend. Avatar-list
    // membership is deliberately not used; bench members are absent here.
    if (won and !current.cyrene_state.poems_unlocked) for (grid.roles.items) |role| {
        if (role.role_id == 1415) {
            current.cyrene_state.poems_unlocked = true;
            changed += 1;
            break;
        }
    };
    const gold = current.cyrene_state.perfect_gold;
    current.cyrene_state.perfect_gold = 0;
    if (gold != 0 and won and progress >= 100) {
        var source = Wire.UpdateSource.init(a);
        errdefer source.deinit();
        source.source_kind = @enumFromInt(22);
        try game.applyGrant(a, config, .{ .gold = gold }, &source);
        try notify.sources.append(source);
        changed += 1;
    }
    return changed;
}

pub fn buyGoods(game: *Game, a: std.mem.Allocator, config: Config, indices: []const u32, notify: *Wire.SyncUpdateResultScNotify) !void {
    const current = if (game.active) |*v| v else return error.MissingGridFightSession;
    const rules = config.cyrene orelse return error.MissingGridFightCyrene;
    // A regular poem is one purchase. The independent3star201..205 shelf keeps
    // its previous multi-buy behavior exactly as requested.
    for (indices) |index| {
        if (index < current.shop_offers.len) {
            const id = current.shop_offers[index].special_goods_id;
            if (id >= 101 and id <= 138 and indices.len != 1) return error.InvalidGridFightGoods;
        }
    }
    for (indices) |index| {
        if (index >= current.shop_offers.len) return error.InvalidGridFightGoods;
        const offer = current.shop_offers[index];
        const bit = @as(u8, 1) << @as(u3, @intCast(index));
        if (current.shop_sold & bit != 0) return error.GridFightGoodsSold;
        const goods = try rules.row(offer.special_goods_id);
        if (current.gold < goods.Cost) return error.GridFightCoinNotEnough;
        current.gold -= goods.Cost;
        current.shop_sold |= bit;
        var source = Wire.UpdateSource.init(a);
        errdefer source.deinit();
        // Source8 caches the clicked special good before rewards; D142BB3
        // only reads the shelf index for8, even though22 is also concerned.
        source.source_kind = @enumFromInt(8);
        try source.source_args.append(index);
        if (goods.Cost != 0) {
            current.economy_effects.gold_spent_this_node = true;
            try source.updates.append(.{ .payload = .{ .gold_total = current.gold } });
        }
        switch (goods.ID) {
            101...138 => {
                const orb = try game.addOrbReward(.{
                    .orb_id = config.rewards.?.color_orbs[goods.Quality - 1].orb_id,
                    .cyrene_poem_id = goods.ID,
                });
                try source.updates.append(.{ .payload = .{ .add_orb = .{ .uid = orb.uid, .orb_id = orb.orb_id } } });
            },
            201 => {
                current.hp = @min(current.initial.player.max_hp, current.hp + parameter(goods, 0, 1));
                try source.updates.append(.{ .payload = .{ .health = .{ .hp = current.hp, .max_hp = current.initial.player.max_hp } } });
            },
            202 => try bonus(game, a, config, 11059, &source),
            203 => try bonus(game, a, config, 11060, &source),
            204 => {
                current.cyrene_state.damage_reduce = parameter(goods, 0, 1000);
                current.cyrene_state.damage = parameter(goods, 1, 1000);
            },
            205 => try bonus(game, a, config, 11063, &source),
            else => return error.InvalidGridFightGoods,
        }
        current.shop_weights = try config.shop.?.configuredWeights(current.level, @import("GridFightEconomyEffects.zig").shopOptions(current, config.activity_module_id, false));
        try source.updates.append(.{ .payload = .{ .shop = try game.makeShopUpdate(a) } });
        try notify.sources.append(source);
        std.log.scoped(.grid_fight).info("Cyrene special good purchased: index={d} goods={d}", .{ index, goods.ID });
    }
    _ = try game.applyEffects(a, config, .level_reached, null, notify);
}
