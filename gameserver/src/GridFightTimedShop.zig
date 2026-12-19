//! Wall-clock shop effects, driven by the existing serialized Session tick.
const std = @import("std");
const wire = @import("protocol").client.grid_fight;

pub const State = struct {
    decision_started: bool = false,
    decision_deadline_ms: i64 = 0,
    market_action_base: ?u32 = null,
    market_remaining: u32 = 0,
    market_next_ms: i64 = 0,
};

//301701 EffectParamList=[9999,45]. The ordinary acquire rule grants the free
//refreshes; this module owns only their real-time lifetime.
pub fn onAcquire(current: anytype, id: u32, now_ms: i64) void {
    if (id != 301701 or current.timed_shop.decision_started) return;
    current.timed_shop.decision_started = true;
    current.timed_shop.decision_deadline_ms = now_ms + 45 * std.time.ms_per_s;
}

//201901 EffectParamList=[4,7]. Arm once per actual reward-node preparation;
//leaving that phase cancels its remainder, without restarting on every update.
pub fn reconcile(game: anytype, config: anytype, now_ms: i64) !void {
    const current = if (game.active) |*value| value else return;
    const effect = &current.timed_shop;
    var eligible = std.mem.indexOfScalar(u32, current.augments.items, 201901) != null and
        current.preparation_ready and !current.settlement_pending and !game.hasLiveBattle();
    if (eligible) {
        const stage = try @import("GridFightEntertainment.zig").stage(current, &config.battle_config.?);
        eligible = std.mem.eql(u8, stage.node_type, "Monster");
    }
    if (!eligible) {
        effect.market_remaining = 0;
        effect.market_next_ms = 0;
        return;
    }
    if (effect.market_action_base == current.action_base) return;
    effect.market_action_base = current.action_base;
    effect.market_remaining = 7;
    effect.market_next_ms = now_ms + 4 * std.time.ms_per_s;
}

pub fn due(current: anytype, now_ms: i64) bool {
    const effect = current.timed_shop;
    return (effect.decision_deadline_ms != 0 and now_ms >= effect.decision_deadline_ms) or
        (effect.market_next_ms != 0 and now_ms >= effect.market_next_ms);
}

pub fn update(game: anytype, a: std.mem.Allocator, config: anytype, now_ms: i64, notify: *wire.SyncUpdateResultScNotify) !void {
    try reconcile(game, config, now_ms);
    const current = &game.active.?;
    const effect = &current.timed_shop;
    if (effect.decision_deadline_ms != 0 and now_ms >= effect.decision_deadline_ms) {
        var source = wire.UpdateSource.init(a);
        errdefer source.deinit();
        source.source_kind = @enumFromInt(10);
        try source.source_args.append(301701);
        //The authored expiry removes ALL free refreshes, including other gains
        //during the window. It does not subtract a remembered9999 remainder.
        current.shop_free_refreshes = 0;
        effect.decision_deadline_ms = 0;
        try source.updates.append(.{ .payload = .{ .shop = try game.makeShopUpdate(a) } });
        try notify.sources.append(source);
    }
    if (effect.market_remaining == 0 or effect.market_next_ms == 0 or now_ms < effect.market_next_ms) return;
    var source = wire.UpdateSource.init(a);
    errdefer source.deinit();
    source.source_kind = @enumFromInt(10);
    try source.source_args.append(201901);
    //Forced replacement discards a lock. The ordinary free-roll path retains
    //membership/pity/poem behavior and does not charge or record manual refusal.
    current.shop_locked = false;
    try game.refreshShopFree(config);
    effect.market_remaining -= 1;
    effect.market_next_ms = if (effect.market_remaining == 0) 0 else now_ms + 4 * std.time.ms_per_s;
    try source.updates.append(.{ .payload = .{ .shop = try game.makeShopUpdate(a) } });
    try notify.sources.append(source);
}
