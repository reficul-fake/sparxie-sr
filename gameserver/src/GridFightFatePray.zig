//! Fate quest acceptance, snapshot/battle progress and curse conversion.
//! Original offer pools are absent; supported candidates are simulated.
const std = @import("std");
const Protocol = @import("protocol").client;
const Wire = Protocol.grid_fight;
const Leaf = Protocol.grid_fight_fate_pray;
const Game = @import("GridFightState.zig");
const Rules = @import("GridFightBattleTraits.zig");
const Config = @import("GridFightConfig.zig");
const Grid = Protocol.grid_fight_battle;
const Pve = Protocol.pve_battle_result;
const Globals = @import("GridFightGlobalValues.zig");
const star_key = "GP_Avatar_Gilgamesh_01";
// Same-version PrayDesc / PrayPriceDesc for the two ongoing/acceptance tasks.
const rank_star_gain: u32 = 10;
const rank_hp_loss: u32 = 3;
const emblem_star_gain: u32 = 50;
const Gift = struct { item_id: u32 = 0 };
pub const Entry = struct {
    quest_id: u32 = 0,
    progress: u32 = 0,
    published_progress: u32 = 0,
    status: u32 = 0,
    accept_bonus: u32 = 0,
    accept_rewarded: bool = false,
    curse_equipment_uid: u32 = 0,
    gifts: [8]Gift = [_]Gift{.{}} ** 8,
    gift_count: usize = 0,
};
pub const State = struct {
    entries: [88]Entry = [_]Entry{.{}} ** 88,
    count: usize = 0,
    options: [3]u32 = .{ 0, 0, 0 },
    option_count: usize = 0,
    action_id: u32 = 0,
    last_action_id: u32 = 0,
    last_quest_id: u32 = 0,
    offered_layers: u32 = 0,
    contract_rewarded: bool = false,
};
fn row(current: *const Game.Active, id: u32) Rules.PrayQuest {
    for (current.battle_trait_rules.pray_quests.value) |value| if (value.ID == id) return value;
    unreachable;
}
fn finish(current: *const Game.Active, id: u32) ?Rules.PrayFinish {
    for (current.battle_trait_rules.pray_finish.value) |value| if (value.ID == id) return value;
    return null;
}
fn condition(current: *const Game.Active, f: Rules.PrayFinish, progress: u32) ?u32 {
    // Battle events advance saved progress; preparation must not reset it.
    if (std.mem.eql(u8, f.FinishType, "GridFightBattleWithRoleAndStar") or
        std.mem.eql(u8, f.FinishType, "GridFightDressEquipSubStarNum")) return progress;
    if (std.mem.eql(u8, f.FinishType, "GridFightPutRoleToBattlePos")) {
        for (current.roles[0..current.role_count]) |role| {
            if (role.pos_index >= 1 and role.pos_index <= 13 and role.role_id == f.ParamInt1 and role.star >= f.ParamInt3) return 1;
        }
        return 0;
    }
    if (std.mem.eql(u8, f.FinishType, "GridFightCurCoinNum")) return @min(current.gold, f.Progress);
    if (std.mem.eql(u8, f.FinishType, "GridFightGlobalHpUnderValue")) return @intFromBool(current.hp <= f.ParamInt1);
    if (std.mem.eql(u8, f.FinishType, "GridFightGameplayLevel")) return @intFromBool(current.level >= f.ParamInt1);
    return null;
}
fn activeLayer(a: std.mem.Allocator, current: *const Game.Active, module_id: u32) !u32 {
    var roles: [22]Rules.Role = undefined;
    for (current.roles[0..current.role_count], 0..) |role, i| roles[i] = @import("GridFightPartner.zig").traitRole(current, role);
    var items = try Rules.equipmentInputs(a, current);
    defer items.deinit();
    var traits = try current.battle_trait_rules.buildWithAugments(a, roles[0..current.role_count], items.items, module_id, current.augments.items);
    defer Rules.deinitTraits(&traits);
    for (traits.items) |trait| {
        if (trait.team_trait_id == 1013 and trait.sub_trait_id == 10131) return trait.active_layer;
    }
    return 0;
}
fn entry(state: *State, id: u32) *Entry {
    for (state.entries[0..state.count]) |*value| if (value.quest_id == id) return value;
    unreachable;
}
fn preview(a: std.mem.Allocator, e: Entry) !Wire.BonusDropList {
    var drops = Wire.BonusDropList.init(a);
    errdefer drops.deinit();
    if (e.accept_bonus != 0 and (e.status != 3 or e.gift_count == 0)) {
        // Keep the acceptance reward until a curse task evolves its item.
        try drops.drops.append(.{ .drop_type = @enumFromInt(5), .drop_id = e.accept_bonus, .count = 1 });
    } else for (e.gifts[0..e.gift_count]) |gift| try drops.drops.append(.{ .drop_type = @enumFromInt(5), .drop_id = gift.item_id, .count = 1 });
    return drops;
}
fn quest(a: std.mem.Allocator, e: Entry) !Leaf.Quest {
    var result = Leaf.Quest.init(a);
    errdefer result.deinit();
    result.quest_id = e.quest_id;
    result.progress = e.progress;
    result.status = @enumFromInt(e.status);
    result.reward = try preview(a, e);
    return result;
}
pub fn manager(a: std.mem.Allocator, state: State) !Leaf.Manager {
    var result = Leaf.Manager.init(a);
    errdefer result.deinit();
    for (state.entries[0..state.count]) |e| if (e.status != 0) try result.quests.append(try quest(a, e));
    return result;
}
fn selected(a: std.mem.Allocator, state: State) !Leaf.Selected {
    var result = Leaf.Selected.init(a);
    errdefer result.deinit();
    for (state.entries[0..state.count]) |e| if (e.status != 0) try result.quest_ids.append(e.quest_id);
    return result;
}
pub fn appendPreparation(a: std.mem.Allocator, current: *const Game.Active, module_id: u32, result: *Wire.TraitStateComponent) !void {
    const rules = &current.battle_trait_rules;
    if (std.mem.indexOfScalar(u32, rules.subTraitEffectIds(1013, rules.subTrait(1013, module_id)), 101311) == null) return;
    const state = current.fate_pray_state;
    var trait = Wire.TraitState.init(a);
    errdefer trait.deinit();
    trait.trait_id = 1013;
    try trait.effects.append(.{ .effect_id = 101311, .payload = .{ .fate_pray = try selected(a, state) } });
    try result.traits.append(trait);
}
fn appendSelected(a: std.mem.Allocator, state: State, source: *Wire.UpdateSource) !void {
    try source.updates.append(.{ .payload = .{ .trait_effect = .{ .trait_id = 1013, .effect = .{ .effect_id = 101311, .payload = .{ .fate_pray = try selected(a, state) } } } } });
}
pub fn hasPending(state: State) bool {
    return state.action_id != 0;
}
pub fn pending(a: std.mem.Allocator, state: State) !?Wire.PendingAction {
    if (!hasPending(state)) return null;
    var result = Wire.PendingAction{ .action_id = state.action_id, .payload = .{ .fate_pray_selection = Leaf.Selection.init(a) } };
    errdefer result.deinit();
    for (state.options[0..state.option_count]) |id| {
        var copy = state;
        try result.get_payload_ptr(.fate_pray_selection).?.options.append(.{ .quest_id = id, .acceptable = true, .reward = try preview(a, entry(&copy, id).*) });
    }
    return result;
}
pub fn repeated(state: State, request: Wire.HandlePendingActionCsReq) bool {
    const input = request.get_payload(.select_fate_pray) orelse return false;
    return state.last_action_id != 0 and request.action_id == state.last_action_id and input.quest_id == state.last_quest_id;
}
pub fn select(game: *Game, a: std.mem.Allocator, config: Config, request: Wire.HandlePendingActionCsReq, source: *Wire.UpdateSource) !void {
    const current = if (game.active) |*v| v else return error.MissingGridFightSession;
    const state = &current.fate_pray_state;
    const input = request.get_payload(.select_fate_pray) orelse return error.InvalidGridFightChoice;
    if (game.hasLiveBattle() or request.action_id != state.action_id or state.action_id == 0 or std.mem.indexOfScalar(u32, state.options[0..state.option_count], input.quest_id) == null) return error.InvalidGridFightChoice;
    const e = entry(state, input.quest_id);
    e.status = 1;
    // Create task893 before416: native OnUpdate immediately resolves every selected QuestID.
    try source.updates.append(.{ .payload = .{ .pray_quest = .{ .change = .{ .add = try quest(a, e.*) } } } });
    try appendSelected(a, state.*, source);
    try accept(game, a, config, e, source);
    state.last_action_id = state.action_id;
    state.last_quest_id = input.quest_id;
    state.action_id = 0;
    state.option_count = 0;
}
pub fn synchronize(game: *Game, a: std.mem.Allocator, config: anytype, notify: *Wire.SyncUpdateResultScNotify) !bool {
    if (game.hasLiveBattle()) return false;
    const current = if (game.active) |*v| v else return false;
    if (current.settlement_pending) return false;
    var source = Wire.UpdateSource.init(a);
    errdefer source.deinit();
    const state = &current.fate_pray_state;
    for (state.entries[0..state.count]) |*e| {
        if (e.status != 1) continue;
        const f = finish(current, row(current, e.quest_id).FinishWayID) orelse continue;
        const progress = condition(current, f, e.progress) orelse continue;
        const changed = progress != e.published_progress;
        e.progress = progress;
        if (progress >= f.Progress) {
            // Simulator policy: automatically deliver the frozen item reward and
            // publish Clear(3); do not expose an unsupported manual claim button.
            try complete(game, a, config, e, &source);
        }
        if (changed or e.status == 3) {
            try source.updates.append(.{ .payload = .{ .pray_quest = .{ .change = .{ .update = try quest(a, e.*) } } } });
            e.published_progress = e.progress;
        }
    }
    if (current.selected_portal_id == 1202 and !state.contract_rewarded) {
        var cleared: usize = 0;
        for (state.entries[0..state.count]) |e| {
            if (e.status == 3) cleared += 1;
        }
        if (cleared >= 2) {
            // Portal1202.DelayedShowBonus identifies Archer; the UI requires
            // two completed trials. Full benches retain the fixed role in an Orb.
            source.source_kind = @enumFromInt(@intFromEnum(@import("GridFightEffects.zig").Source.portal));
            try source.source_args.append(1202);
            try game.grantRoleOrOrb(a, config, 1015, 1, &source);
            state.contract_rewarded = true;
        }
    }
    const layer = try activeLayer(a, current, config.activity_module_id);
    const bit = @as(u32, 1) << @as(u5, @intCast(layer));
    if (layer >= 2 and (state.offered_layers & bit) == 0 and !hasPending(state.*) and current.selected_portal_id != null) {
        // Original pools are empty. Uniformly offer supported, unoffered
        // definitions; do not invent a White->Red->Orange item upgrade path.
        var candidates: [88]u32 = undefined;
        var candidate_count: usize = 0;
        for (current.battle_trait_rules.pray_quests.value) |q| {
            if (!supportsQuest(current, q)) continue;
            const seen = for (state.entries[0..state.count]) |e| {
                if (e.quest_id == q.ID) break true;
            } else false;
            if (seen) continue;
            candidates[candidate_count] = q.ID;
            candidate_count += 1;
        }
        std.crypto.random.shuffle(u32, candidates[0..candidate_count]);
        for (candidates[0..candidate_count]) |id| {
            const q = row(current, id);
            var e = Entry{ .quest_id = q.ID, .accept_bonus = q.AcceptBonus };
            // Ongoing black quests have only an acceptance reward.
            if (q.FinishBonus != 0) {
                var reward = config.rewards.?.resolveBonus(a, std.crypto.random, q.FinishBonus) catch |err| switch (err) {
                    error.UnsupportedGridFightOrbReward => continue,
                    else => return err,
                };
                defer reward.deinit();
                var grants = std.ArrayList(@import("GridFightRewards.zig").Grant).init(a);
                defer grants.deinit();
                try grants.append(reward.first());
                if (reward.extra) |extra| try grants.appendSlice(extra.items);
                if (grants.items.len == 0 or grants.items.len > e.gifts.len) continue;
                var supported = true;
                for (grants.items) |grant| {
                    if (grant.item_id == 0 or grant.gold != 0 or grant.role_id != 0 or grant.experience != 0 or grant.refreshes != 0 or grant.spawn_orb_id != 0) {
                        supported = false;
                        break;
                    }
                    e.gifts[e.gift_count] = .{ .item_id = grant.item_id };
                    e.gift_count += 1;
                }
                if (!supported) continue;
            }
            state.entries[state.count] = e;
            state.count += 1;
            state.options[state.option_count] = q.ID;
            state.option_count += 1;
            if (state.option_count == state.options.len) break;
        }
        state.offered_layers |= bit;
        if (state.option_count != 0) {
            state.action_id = current.next_choice_action_id;
            current.next_choice_action_id += 1;
            try source.updates.append(.{ .payload = .{ .pending_action = (try pending(a, state.*)).? } });
        }
    }
    if (source.updates.items.len == 0) {
        source.deinit();
        return false;
    }
    try notify.sources.append(source);
    return true;
}

fn supportsQuest(current: *const Game.Active, q: Rules.PrayQuest) bool {
    if (q.ID == 7330016 or q.ID == 7330018) return true;
    const f = finish(current, q.FinishWayID) orelse return false;
    if (std.mem.eql(u8, q.PrayType, "FateBlack")) {
        return q.AcceptBonus == 352702 and q.FinishBonus == 352802 and
            std.mem.eql(u8, f.FinishType, "GridFightDressEquipSubStarNum");
    }
    return std.mem.eql(u8, q.PrayType, "FateWhite") and q.AcceptBonus == 0 and
        q.FinishBonus != 0 and condition(current, f, 0) != null;
}

fn addStars(current: *Game.Active, amount: u32, source: *Wire.UpdateSource) !void {
    try Globals.setValue(&current.global_values, star_key, Globals.getValue(current.global_values.items, star_key) + amount);
    try Globals.appendUpdate(source, star_key, Globals.getValue(current.global_values.items, star_key));
}

fn consumeEmblems(game: *Game, a: std.mem.Allocator, source: *Wire.UpdateSource) !u32 {
    const current = &game.active.?;
    var removed = Wire.ItemUpdate.init(a);
    errdefer removed.deinit();
    var owners = std.AutoHashMap(u32, void).init(a);
    defer owners.deinit();
    var index: usize = 0;
    while (index < current.equipment.items.len) {
        const item = current.equipment.items[index];
        const equip = try current.equipment_rules.equipment(item.info.item_id);
        if (item.info.is_temporary or !std.mem.eql(u8, equip.EquipCategory, "Emblem")) {
            index += 1;
            continue;
        }
        try removed.equipment.append((item.info).toWire(a));
        if (item.role_uid != 0) try owners.put(item.role_uid, {});
        _ = current.equipment.orderedRemove(index);
    }
    const count: u32 = @intCast(removed.equipment.items.len);
    if (count == 0) {
        removed.deinit();
        return 0;
    }
    // Removal may also release equipment whose TraitOnly rule used the Emblem.
    for (current.roles[0..current.role_count]) |role| {
        if (!owners.contains(role.uid)) continue;
        try game.releaseInvalidEquipment(role, 0);
        try source.updates.append(.{ .payload = .{ .update_role = try game.makeRole(a, role) } });
    }
    for (current.npcs[0..current.npc_count]) |npc| {
        if (owners.contains(npc.uid)) try source.updates.append(.{ .payload = .{ .update_npc = try @import("GridFightNpc.zig").info(a, current, npc) } });
    }
    // Clear wearer references before deleting their inventory objects.
    try source.updates.append(.{ .payload = .{ .remove_items = removed } });
    removed = Wire.ItemUpdate.init(a); // Ownership moved into the notification.
    return count;
}

fn accept(game: *Game, a: std.mem.Allocator, config: Config, e: *Entry, source: *Wire.UpdateSource) !void {
    if (e.accept_rewarded) return;
    e.accept_rewarded = true;
    const current = &game.active.?;
    const first_uid = current.next_equipment_uid;
    if (e.accept_bonus != 0) try game.applyBonus(a, config, e.accept_bonus, source);
    if (e.accept_bonus == 352702) {
        for (current.equipment.items) |item| {
            if (item.info.uid >= first_uid and item.info.item_id == 352702) {
                e.curse_equipment_uid = item.info.uid;
                break;
            }
        }
    }
    if (e.quest_id == 7330018) {
        const count = try consumeEmblems(game, a, source);
        try addStars(current, count * emblem_star_gain, source);
        e.status = 3;
        try source.updates.append(.{ .payload = .{ .pray_quest = .{ .change = .{ .update = try quest(a, e.*) } } } });
    }
}

fn complete(game: *Game, a: std.mem.Allocator, config: Config, e: *Entry, source: *Wire.UpdateSource) !void {
    const current = &game.active.?;
    var owner: u32 = 0;
    if (e.curse_equipment_uid != 0) {
        for (current.equipment.items, 0..) |item, index| {
            if (item.info.uid != e.curse_equipment_uid) continue;
            owner = item.role_uid;
            _ = current.equipment.orderedRemove(index);
            for (current.roles[0..current.role_count]) |role| {
                if (role.uid == owner) try source.updates.append(.{ .payload = .{ .update_role = try game.makeRole(a, role) } });
            }
            try source.updates.append(.{ .payload = .{ .remove_items = Wire.ItemUpdate.init(a) } });
            try source.updates.items[source.updates.items.len - 1].get_payload_ptr(.remove_items).?.equipment.append((item.info).toWire(a));
            break;
        }
    }
    const first_uid = current.next_equipment_uid;
    for (e.gifts[0..e.gift_count]) |gift| try game.applyGrant(a, config, .{ .item_id = gift.item_id }, source);
    if (owner != 0) {
        for (current.equipment.items) |item| {
            if (item.info.uid < first_uid or item.info.item_id != 352802) continue;
            const dressed = try game.dressEquipment(.{ .role_uid = owner, .equipment_uid = item.info.uid });
            try source.updates.append(.{ .payload = .{ .update_role = try game.makeRole(a, dressed.new_role) } });
            break;
        }
    }
    e.status = 3;
}

// Called once inside the existing completed-battle transaction/replay guard.
// Entry stars and item UIDs come from the frozen battle, not later board edits.
pub fn settleBattle(current: *Game.Active, grid: *const Grid.GridFightInfo, uploaded: Pve.MGMJOPHJCNL) !u32 {
    var top_role: u32 = 0;
    var top_damage: f64 = 0;
    for (uploaded.KKAOBDGDCAG.items) |stat| {
        const deployed = for (grid.roles.items) |role| {
            if (role.role_id == stat.PPNELLDGNPC) break true;
        } else false;
        if (deployed and stat.BCLKCLDFMOA > top_damage) {
            top_damage = stat.BCLKCLDFMOA;
            top_role = stat.PPNELLDGNPC;
        }
    }
    var stars: u32 = 0;
    var hp_cost: u32 = 0;
    const state = &current.fate_pray_state;
    for (state.entries[0..state.count]) |*e| {
        if (e.status != 1) continue;
        if (e.quest_id == 7330016) {
            if (top_role == 1509) stars += rank_star_gain else hp_cost += rank_hp_loss;
            continue;
        }
        const f = finish(current, row(current, e.quest_id).FinishWayID) orelse continue;
        if (std.mem.eql(u8, f.FinishType, "GridFightBattleWithRoleAndStar")) {
            for (grid.roles.items) |role| {
                if (role.role_id == f.ParamInt1 and role.star >= f.ParamInt2) {
                    e.progress = @min(f.Progress, e.progress + 1);
                    break;
                }
            }
        } else if (std.mem.eql(u8, f.FinishType, "GridFightDressEquipSubStarNum")) {
            for (grid.roles.items) |role| {
                const carries = for (role.equipment.items) |item| {
                    if (item.uid == e.curse_equipment_uid and item.item_id == f.ParamInt1) break true;
                } else false;
                if (!carries) continue;
                for (current.roles[0..current.role_count]) |owned| {
                    if (owned.uid == role.uid) {
                        e.progress = @min(f.Progress, e.progress + (owned.star -| role.star));
                        break;
                    }
                }
            }
        }
    }
    if (stars != 0) {
        var entry_stars: u32 = 0;
        for (grid.ABHLIFEAGIG.items) |value| {
            if (std.mem.eql(u8, value.key.getSlice(), star_key)) entry_stars = value.value;
        }
        // Native uploaded counters are absolute. Credit a missing server gain,
        // but do not add the same task gain twice when the client already did.
        try Globals.setValue(&current.global_values, star_key, @max(entry_stars + stars, Globals.getValue(current.global_values.items, star_key)));
    }
    return hp_cost;
}
