//! Shared reward presentation: freeze character grants as role Orbs, including
//! attached equipment; deliver all other resolved grants through State.
const std = @import("std");
const Game = @import("GridFightState.zig");
const Config = @import("GridFightConfig.zig");
const Wire = @import("protocol").client.grid_fight;

pub fn grant(game: *Game, a: std.mem.Allocator, config: Config, value: Config.Rewards.Grant, source: *Wire.UpdateSource) !void {
    if (value.role_id == 0) return game.applyGrant(a, config, value, source);
    // The hero reward always goes into balls, even when the bench has space.
    const rarity = (game.active.?.role_rules.get(value.role_id) orelse return error.InvalidGridFightRole).rarity;
    const orb = try game.addOrbReward(.{
        .orb_id = try config.rewards.?.roleOrbId(rarity, value.role_star),
        .role_id = value.role_id,
        .role_star = value.role_star,
        .role_equipment = value.role_equipment,
    });
    try source.updates.append(.{ .payload = .{ .add_orb = .{ .uid = orb.uid, .orb_id = orb.orb_id } } });
}
