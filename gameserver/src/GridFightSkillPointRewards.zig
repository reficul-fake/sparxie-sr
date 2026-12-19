//! Topaz, skill point income and Origin 2011 share the same Coin upload.
const std = @import("std");
const Bindings = @import("GridFightCombatBindings.zig");
const State = @import("GridFightState.zig");
const Config = @import("GridFightConfig.zig");
const Client = @import("protocol").client;
const Grid = Client.grid_fight_battle;
const Pve = Client.pve_battle_result;
const Wire = Client.grid_fight;
const RolePassives = @import("GridFightRolePassives.zig");

pub const augment_id: u32 = @intFromEnum(Bindings.Effect.skill_point_income);
pub const buff_id = Bindings.skill_point_buff;
pub const trait_id: u32 = 2011;
const log = std.log.scoped(.grid_fight_strategy_rewards);

fn ownsStrategy(frozen_grid: *const Grid.GridFightInfo) bool {
    for (frozen_grid.augments.items) |augment| if (augment.augment_id == augment_id) return true;
    return false;
}
fn nativeCoins(uploaded: Pve.MGMJOPHJCNL) u32 {
    var amount: u32 = 0;
    for (uploaded.DEOPGHMGJFH.items) |drop| {
        if (@intFromEnum(drop.EICKOKLIKLL) == 1) amount +|= drop.BOHLIADLMJN;
    }
    return amount;
}

pub fn observe(config: *const Config, battle_id: u32, frozen_grid: *const Grid.GridFightInfo, uploaded: Pve.MGMJOPHJCNL) void {
    const layer = traitLayer(frozen_grid.traits.items);
    const strategy = ownsStrategy(frozen_grid);
    if (!strategy and layer < 6) return;
    log.info("battle={d} sp_layer={d} uploaded_coin={d} strategy_cap={d}", .{ battle_id, layer, nativeCoins(uploaded), if (strategy) goldLimit(config, layer) else 0 });
}

fn traitLayer(traits: []const Grid.TeamTrait) u32 {
    for (traits) |trait| if (trait.team_trait_id == trait_id) return trait.active_layer;
    return 0;
}

fn goldLimit(config: *const Config, layer: u32) u32 {
    const index: usize = switch (layer) {
        0...1 => 1,
        2...3 => 2,
        4...5 => 3,
        6...7 => 4,
        else => 5,
    };
    return config.combat_bindings.?.rules.getPtr(augment_id).?.units(index);
}

pub fn appendParameters(buff: *Client.cur_battle.BattleBuff, config: *const Config, traits: []const Grid.TeamTrait) !void {
    const cost = config.combat_bindings.?.rules.getPtr(augment_id).?.units(0);
    const cap = goldLimit(config, traitLayer(traits));
    // The native switch exposes a default and three branches. Resolve all five
    // current tiers here, then give every branch the same entry-specific cap.
    const keys = [_][]const u8{ "#ADF_1", "#ADF_2", "#ADF_3", "#ADF_4", "#ADF_5" };
    for (keys, 0..) |key, i| try buff.dynamic_values.append(.{
        .key = .{ .Const = key },
        .value = @floatFromInt(if (i == 0) cost else cap),
    });
}

// At 6/8 members the trait itself can drop coins. Otherwise the client's
// merged amount is limited by all eligible sources after paid enemy drops.
pub fn rewardGold(config: *const Config, frozen_grid: *const Grid.GridFightInfo, uploaded: Pve.MGMJOPHJCNL, other_native_coins: u32) u32 {
    const remaining = nativeCoins(uploaded) -| other_native_coins;
    const layer = traitLayer(frozen_grid.traits.items);
    if (layer >= 6) return remaining;
    const strategy = if (ownsStrategy(frozen_grid)) goldLimit(config, layer) else 0;
    return @min(remaining, strategy + RolePassives.topazCoinLimit(config, frozen_grid));
}

// Call only in the existing first completed-result transaction. Its receipt,
// rollback and saved battle state own deduplication; no second counter is needed.
pub fn apply(a: std.mem.Allocator, state: *State, config: Config, frozen_grid: *const Grid.GridFightInfo, uploaded: Pve.MGMJOPHJCNL, other_native_coins: u32, settlement: *Wire.UpdateSource, notify: *Wire.SyncUpdateResultScNotify) !usize {
    const amount = rewardGold(&config, frozen_grid, uploaded, other_native_coins);
    if (amount == 0) return 0;
    if (traitLayer(frozen_grid.traits.items) >= 6 or RolePassives.topazCoinLimit(&config, frozen_grid) != 0) {
        try state.applyGrant(a, config, .{ .gold = amount }, settlement);
    } else {
        var source = Wire.UpdateSource.init(a);
        errdefer source.deinit();
        source.source_kind = @enumFromInt(10);
        try source.source_args.append(augment_id);
        try state.applyGrant(a, config, .{ .gold = amount }, &source);
        try notify.sources.append(source);
    }
    log.info("battle={d} credited_gold={d} other_native_coins_paid={d}", .{ state.battle.?.battle_id, amount, other_native_coins });
    return 1;
}
