//! First-wear Cracking Chip window. Native IsEasy counts CampMonster/EliteBranch.
const std = @import("std");
const Game = @import("GridFightState.zig");
const Wire = @import("protocol").client.grid_fight;
pub const State = struct {
    remaining: u32 = 0,
    route_id: u32 = 0,
    chapter_id: u32 = 0,
    section_id: u32 = 0,
};
pub fn eligible(kind: []const u8) bool {
    return std.mem.eql(u8, kind, "CampMonster") or std.mem.eql(u8, kind, "EliteBranch");
}
fn before(ac: u32, as: u32, bc: u32, bs: u32) bool {
    return ac < bc or (ac == bc and as < bs);
}
pub fn modifier(current: *const Game.Active) ?Wire.Modifier {
    if (current.weakening_state.route_id == 0) return null;
    return .{ .uid = 352303, .payload = .{ .easy_nodes = .{ .remaining_nodes = current.weakening_state.remaining } } };
}
pub fn active(current: *const Game.Active, config: anytype) !bool {
    if (current.weakening_state.remaining == 0) return false;
    const node = current.initial.node;
    const stage = try config.battle_config.?.stage(node.route_id, node.chapter_id, node.section_id);
    return eligible(stage.node_type);
}
pub fn synchronize(game: *Game, a: std.mem.Allocator, config: anytype, notify: *Wire.SyncUpdateResultScNotify) !bool {
    if (game.hasLiveBattle()) return false;
    const current = if (game.active) |*v| v else return false;
    if (current.settlement_pending) return false;
    const state = &current.weakening_state;
    const node = current.initial.node;
    const previous = state.remaining;
    // Count passed eligible nodes across chapter boundaries and skipped routes;
    // Supply/Boss/plain Monster do not spend a charge. Current node stays included.
    if (state.route_id == node.route_id and before(state.chapter_id, state.section_id, node.chapter_id, node.section_id)) {
        for (config.lifecycle.?.routes.value) |r| {
            if (r.ID != node.route_id or before(r.ChapterID, r.SectionID, state.chapter_id, state.section_id) or !before(r.ChapterID, r.SectionID, node.chapter_id, node.section_id)) continue;
            const row = try config.lifecycle.?.node(r);
            if (eligible(row.NodeType)) state.remaining -|= 1;
        }
    }
    var activated = false;
    for (current.equipment.items) |*item| {
        if (item.info.item_id != 352303 or item.chip_activated or item.role_uid == 0) continue;
        for (current.battle_trait_rules.enhancements.value) |row| {
            if (row.ID != 12) continue;
            state.remaining += @as(u32, @intFromFloat(row.EffectParamList[1].Value));
            item.chip_activated = true;
            activated = true;
            break;
        }
    }
    if (state.route_id != 0 or activated) {
        state.route_id = node.route_id;
        state.chapter_id = node.chapter_id;
        state.section_id = node.section_id;
    }
    if (!activated and state.remaining == previous) return false;
    var source = Wire.UpdateSource.init(a);
    errdefer source.deinit();
    source.source_kind = @enumFromInt(10);
    try source.source_args.append(352303);
    try source.updates.append(.{ .payload = .{ .modifier = modifier(current).? } });
    try notify.sources.append(source);
    return true;
}

// GridFightEquipMazebuff3570352303 binds this authored StageAbility before
// character birth. Its own params supply HP-/Fatigue+/Speed- to all enemies;
// no invented root flag, monster stat rewrite or wearer-only aura is needed.
pub fn appendBattleBuff(a: std.mem.Allocator, current: *const Game.Active, config: anytype, battle: *@import("protocol").client.cur_battle.SceneBattleInfo) !void {
    if (!try active(current, config)) return;
    const row = for (current.battle_trait_rules.equipment_buffs.value) |row| {
        if (std.mem.eql(u8, row.InBattleBindingKey, "GridFight_Equipment_SilverWolf999_352303")) break row;
    } else return error.MissingGridFightChipBuff;
    var buff = @import("protocol").client.cur_battle.BattleBuff.init(a);
    errdefer buff.deinit();
    buff.id = row.ID;
    buff.level = row.Lv;
    buff.owner_index = 0xffffffff;
    buff.wave_flag = 0xffffffff;
    try buff.target_index_list.append(0);
    try battle.buff_list.append(buff);
}
