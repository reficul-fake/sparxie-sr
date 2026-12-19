//! Data Copier implants: authored participation interval and acquisition chance.
//! Progress belongs to the physical equipment UID and survives wearer changes.
const std = @import("std");
const Game = @import("GridFightState.zig");
const Protocol = @import("protocol").client;
const Wire = Protocol.grid_fight;
pub const Rule = struct { battles: u32, chance: f64 };
pub fn rule(current: *const Game.Active, item_id: u32) ?Rule {
    switch (item_id) {
        352301, 352401, 352501 => {},
        else => return null,
    }
    for (current.battle_trait_rules.enhancements.value) |row| {
        const p = row.EffectParamList;
        if (p.len < 4 or p[0].Value != @as(f64, @floatFromInt(item_id))) continue;
        return .{ .battles = @intFromFloat(p[1].Value), .chance = p[3].Value };
    }
    return null;
}
// Called once for the committed incoming role, before merging moves equipment.
// A synthesized2/3-star result is not a second acquisition of the same input.
// Obtained copies are real acquisitions too; their authored chance is retained.
pub fn onRoleObtained(current: *Game.Active, incoming: Game.Role, random: std.Random) void {
    for (current.equipment.items) |*item| {
        if (item.role_uid == 0) continue;
        const config = rule(current, item.info.item_id) orelse continue;
        const matches = for (current.roles[0..current.role_count]) |owner| {
            if (owner.uid == item.role_uid) break owner.role_id == incoming.role_id;
        } else false;
        if (!matches or random.float(f64) >= config.chance) continue;
        item.copier_pending += 1;
        item.copier_role_id = incoming.role_id;
    }
}
pub fn hasPending(current: *const Game.Active) bool {
    for (current.equipment.items) |item| if (item.copier_pending != 0) return true;
    return false;
}
// The caller runs inside the existing first win/loss settlement transaction.
// Frozen front/back roles, not current bench membership or wave count, participate.
pub fn onBattleEnd(game: *Game, a: std.mem.Allocator) !usize {
    const snapshot = game.battle orelse return 0;
    if (snapshot.result != null) return 0;
    var battle = try Protocol.cur_battle.SceneBattleInfo.decode(snapshot.payload, a);
    defer battle.deinit();
    const grid = battle.grid_fight_data orelse return 0;
    const current = &game.active.?;
    var count: usize = 0;
    for (grid.roles.items) |role| for (role.equipment.items) |worn| {
        const config = rule(current, worn.item_id) orelse continue;
        for (current.equipment.items) |*item| {
            if (item.info.uid != worn.uid) continue;
            item.copier_progress += 1;
            if (item.copier_progress >= config.battles) {
                item.copier_progress -= config.battles;
                item.copier_pending += 1;
                item.copier_role_id = role.role_id;
                count += 1;
            }
            break;
        }
    };
    return count;
}
pub fn flushRewards(game: *Game, a: std.mem.Allocator, config: anytype, notify: *Wire.SyncUpdateResultScNotify) !usize {
    const current = &game.active.?;
    var applied: usize = 0;
    // Role grants may enqueue later procs. The common merge-reward loop drains
    // them using normal ownership/merge rules; a full bench keeps a role Orb.
    for (current.equipment.items) |*item| {
        if (item.copier_pending == 0) continue;
        const count = item.copier_pending;
        const role_id = item.copier_role_id;
        const item_id = item.info.item_id;
        item.copier_pending = 0;
        var source = Wire.UpdateSource.init(a);
        errdefer source.deinit();
        source.source_kind = @enumFromInt(10);
        try source.source_args.append(item_id);
        for (0..count) |_| try game.grantRoleOrOrb(a, config, role_id, 1, &source);
        try notify.sources.append(source);
        applied += count;
    }
    return applied;
}
