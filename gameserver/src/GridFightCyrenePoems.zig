//! Ordinary poem effects follow current GoodDesc/EffectParamList.
const std = @import("std");
const Game = @import("GridFightState.zig");
const Config = @import("GridFightConfig.zig");
const Cyrene = @import("GridFightCyrene.zig");
const Wire = @import("protocol").client.grid_fight;
fn health(game: *Game, value: u32, raise_cap: bool, source: *Wire.UpdateSource) !void {
    const current = &game.active.?;
    if (raise_cap) current.initial.player.max_hp += value;
    current.hp = @min(current.initial.player.max_hp, current.hp + value);
    try source.updates.append(.{ .payload = .{ .health = .{ .hp = current.hp, .max_hp = current.initial.player.max_hp } } });
}
fn roleBall(game: *Game, a: std.mem.Allocator, config: Config, id: u32, star: u32, source: *Wire.UpdateSource) !void {
    try @import("GridFightRewardDelivery.zig").grant(game, a, config, .{ .role_id = id, .role_star = star }, source);
}
fn forceShop(game: *Game, config: Config, rarity: ?u32) !void {
    const current = &game.active.?;
    var options = @import("GridFightEconomyEffects.zig").shopOptions(current, config.activity_module_id, false);
    options.forced_rarity = rarity;
    if (rarity != null) {
        try config.shop.?.rollConfigured(std.crypto.random, current.level, options, &current.shop_offers);
    } else {
        for (&current.shop_offers, 1..) |*offer, cost| {
            const id = try config.shop.?.chooseRoleWithOptions(std.crypto.random, @intCast(cost), config.activity_module_id, current.unlocked_experts.items, options.jingyuan_role_id, options.role_options);
            offer.* = .{ .role_id = id, .price = try config.shop.?.buyPrice(id, 1) };
        }
    }
    @import("GridFightShopFeedback.zig").neutralReplacement(current, 31);
    current.shop_sold = 0;
    current.shop_locked = false;
    // A forced all-cost shelf is exactly what the poem describes, not another
    // ordinary refresh that might replace the rightmost role with a poem.
}
pub fn apply(game: *Game, a: std.mem.Allocator, config: Config, goods: Cyrene.Row, source: *Wire.UpdateSource) anyerror!void {
    const current = &game.active.?;
    const param = if (goods.EffectParamList.len != 0) Cyrene.parameter(goods, 0, 1) else 0;
    switch (goods.ID) {
        101 => {
            const shop = &config.shop.?;
            for (shop.roles.items) |base| {
                const role = shop.resolveRoleOptions(base, @import("GridFightRoleStages.zig").currentJingYuanRoleId(current), current.role_options) orelse continue;
                if (!shop.eligible(role, config.activity_module_id, current.unlocked_experts.items)) continue;
                if (std.mem.indexOfScalar(u32, role.traits, 1011) == null and std.mem.indexOfScalar(u32, role.traits, 1012) == null) continue;
                try roleBall(game, a, config, role.role_id, 1, source);
            }
        },
        102, 103 => try game.applyGrant(a, config, .{ .item_id = if (goods.ID == 102) 35051011 else 35051012 }, source),
        104, 105 => try game.applyGrant(a, config, .{ .item_id = if (goods.ID == 104) 350601 else 350602 }, source),
        106 => try health(game, param, true, source),
        107 => try game.applyGrant(a, config, .{ .gold = param }, source),
        108 => try game.applyGrant(a, config, .{ .experience = param }, source),
        109 => try game.applyGrant(a, config, .{ .refreshes = param }, source),
        110 => try game.applyGrant(a, config, .{ .item_id = 99999 }, source),
        111, 112 => try game.applyGrant(a, config, .{ .item_id = if (goods.ID == 111) 350106 else 350105 }, source),
        113 => try game.applyGrant(a, config, .{ .item_id = 350104 }, source),
        114 => try game.applyGrant(a, config, .{ .item_id = 99991 }, source),
        115, 116 => try roleBall(game, a, config, if (goods.ID == 115) 8007 else 1415, 1, source),
        117, 118, 119 => for (0..param) |_| try game.applyGrant(a, config, .{ .item_id = switch (goods.ID) {
            117 => 99994,
            118 => 99993,
            else => 99992,
        } }, source),
        120 => {
            try game.applyGrant(a, config, .{ .item_id = 350103 }, source);
            try game.applyGrant(a, config, .{ .item_id = 350101 }, source);
        },
        121 => current.cyrene_state.front_rank += 1,
        122 => {
            current.cyrene_state.left_star_node = current.action_base;
            current.cyrene_state.left_star_active = true;
        },
        123, 124, 125 => try forceShop(game, config, switch (goods.ID) {
            123 => 5,
            124 => 4,
            else => 3,
        }),
        126 => current.cyrene_state.perfect_gold += param,
        127 => current.cyrene_state.poem_damage += Cyrene.parameter(goods, 0, 1000),
        128 => current.cyrene_state.poem_speed += Cyrene.parameter(goods, 0, 1000),
        129 => current.cyrene_state.poem_damage_reduce += Cyrene.parameter(goods, 0, 1000),
        130, 131 => {
            _ = try @import("GridFightRoleEffects.zig").promoteRandomBenchCost(game, a, config, std.crypto.random, if (goods.ID == 130) 3 else 4, source);
        },
        132 => {
            // JsonEnum(GridFightCustomType,19) is this saved context key;
            // Cyrene's native GoldCharacterBuff reads it into MDF_BuffLayer.
            const Values = @import("GridFightGlobalValues.zig");
            const key = "GP_Avatar_Cyrene_01";
            try Values.setValue(&current.global_values, key, Values.getValue(current.global_values.items, key) + param);
        },
        133 => {
            try roleBall(game, a, config, 1415, 3, source);
            try roleBall(game, a, config, 8007, 3, source);
            current.cyrene_state.memory_front += Cyrene.parameter(goods, 0, 1000);
        },
        134 => try health(game, param, false, source),
        135 => current.cyrene_state.difficulty_reduction += param,
        136 => try forceShop(game, config, null),
        137 => {
            current.hp = 1;
            try source.updates.append(.{ .payload = .{ .health = .{ .hp = 1, .max_hp = current.initial.player.max_hp } } });
            for (0..param) |_| {
                const orb = try game.spawnOrb(config, config.rewards.?.color_orbs[3].orb_id);
                try source.updates.append(.{ .payload = .{ .add_orb = .{ .uid = orb.uid, .orb_id = orb.orb_id } } });
            }
        },
        138 => {
            current.gold = 0;
            try source.updates.append(.{ .payload = .{ .gold_total = 0 } });
            for (0..param) |_| try game.applyGrant(a, config, .{ .item_id = 350106 }, source);
        },
        else => return error.InvalidGridFightGoods,
    }
}
