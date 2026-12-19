//! SilverWolfLV.999 optional cost promotion and real implant grants.
//! UI text: reaching2 stars opens a choice; only choosing8/13 promotes cost.
//! 3/4-cost choices contain the fixed promotion plus one random implant;
//! BlackSwan max-star selection shares this queue; native selected-card and
//! Arcana cards use authored Origin3002 bindings; selected-card UI transport
//! remains unconfirmed in the IFix-only preparation consumer.
const std = @import("std");
const Protocol = @import("protocol").client;
const Wire = Protocol.grid_fight;
const Game = @import("GridFightState.zig");
const Rules = @import("GridFightBattleTraits.zig");
const Seen = struct { uid: u32 = 0, phases: u8 = 0, portal_rewarded_phases: u8 = 0 };
pub const State = struct {
    seen: [22]Seen = [_]Seen{.{}} ** 22,
    seen_count: usize = 0,
    action_id: u32 = 0,
    owner_uid: u32 = 0,
    role_id: u32 = 0,
    owner_star: u32 = 0,
    options: [3]u32 = .{ 0, 0, 0 },
    option_count: usize = 0,
    final_upgrade: bool = false,
    last_action_id: u32 = 0,
    last_enhance_id: u32 = 0,
    ultra_unlocked: bool = false,
    monster_hp_ratio: u32 = 100,
    gm_left_counts: [3]u32 = .{ 3, 3, 3 },
    black_swan_cards: u32 = 0,
    black_swan_card_counts: [6]u32 = .{ 0, 0, 0, 0, 0, 0 },
    black_swan_battles: u32 = 0,
    black_swan_ready: u32 = 0,
    black_swan_max_claimed: bool = false,
    black_swan_max_page: u8 = 0,
    black_swan_page_confirmed: u8 = 0,
};
fn isFamily(id: u32) bool {
    return id == 1307 or (id >= 15061 and id <= 15063);
}
fn effect(id: u32) u32 {
    return if (id == 1307) 30021 else 30061 + id - 15061;
}
fn phase(id: u32, star: u32, final_upgrade: bool) u8 {
    if (id == 1307) return 16;
    if (final_upgrade) return 8;
    if (star == 3) return if (id == 15061) 32 else 64;
    return @as(u8, 1) << @as(u3, @intCast(id - 15061));
}
fn row(current: *const Game.Active, id: u32) !Rules.Enhance {
    for (current.battle_trait_rules.enhancements.value) |value| if (value.ID == id) return value;
    return error.InvalidGridFightChoice;
}
pub fn chooseImplant(current: *const Game.Active, random: std.Random, cost: u32) !u32 {
    const group: u32 = switch (cost) {
        3 => 30061,
        4 => 30062,
        5 => 30063,
        else => return error.InvalidGridFightChoice,
    };
    var count: usize = 0;
    var selected: ?u32 = null;
    for (current.battle_trait_rules.enhancements.value) |choice| {
        if (choice.GroupID != group or choice.SelectCondition.len != 0 or choice.EffectParamList.len == 0) continue;
        const id: u32 = @intFromFloat(choice.EffectParamList[0].Value);
        if (!@import("GridFightEquipmentRules.zig").isImplant((try current.equipment_rules.equipment(id)).*)) continue;
        count += 1;
        if (random.uintLessThan(usize, count) == 0) selected = id;
    }
    return selected orelse error.MissingGridFightEquipmentPool;
}

pub fn grantImplant(game: *Game, a: std.mem.Allocator, config: anytype, id: u32, source: *Wire.UpdateSource) !void {
    try game.applyGrant(a, config, .{ .item_id = id }, source);
    // Shared acquisition effects: obtaining these implants is sufficient.
    switch (id) {
        352405, 352504 => {
            const current = &game.active.?;
            if (std.mem.indexOfScalar(u32, current.unlocked_experts.items, 1006) == null) try current.unlocked_experts.append(1006);
            try game.grantRoleOrOrb(a, config, 1006, if (id == 352504) 2 else 1, source);
        },
        352501 => try game.grantRoleOrOrb(a, config, 15063, 1, source),
        352506 => try game.applyGrant(a, config, .{ .spawn_orb_id = 121009 }, source),
        else => {},
    }
}
fn seen(state: *State, uid: u32) *Seen {
    for (state.seen[0..state.seen_count]) |*value| if (value.uid == uid) return value;
    const value = &state.seen[state.seen_count];
    value.* = .{ .uid = uid };
    state.seen_count += 1;
    return value;
}
pub fn hasPending(state: State) bool {
    return state.action_id != 0;
}
pub fn pending(a: std.mem.Allocator, state: State) !?Wire.PendingAction {
    if (!hasPending(state)) return null;
    var result = Wire.PendingAction{ .action_id = state.action_id, .payload = .{ .enhance_selection = Protocol.grid_fight_enhance.Selection.init(a) } };
    errdefer result.deinit();
    const selection = result.get_payload_ptr(.enhance_selection).?;
    selection.trait_id = if (state.role_id == 1307) 3002 else 3006;
    selection.effect_id = effect(state.role_id);
    // BlackSwan confirmations use the ordinary selector on both pages.
    // Keep SilverWolf's takeover display separate.
    selection.is_get_all = state.final_upgrade and state.role_id == 15063;
    try selection.option_ids.appendSlice(state.options[0..state.option_count]);
    return result;
}
pub fn repeated(state: State, request: Wire.HandlePendingActionCsReq) bool {
    const input = request.get_payload(.select_enhance) orelse return false;
    return state.last_action_id != 0 and request.action_id == state.last_action_id and input.enhance_id == state.last_enhance_id;
}
fn promote(game: *Game, a: std.mem.Allocator, config: anytype, owner_uid: u32, old_id: u32, new_id: u32, source: *Wire.UpdateSource) !void {
    const current = &game.active.?;
    const cost = (current.role_rules.get(old_id) orelse return error.InvalidGridFightRole).rarity;
    // Tooltip promises a refund by copy count. Use full1-star cost per copy,
    // rather than the discounted2-star sell price (explicit simulator policy).
    var index: usize = 0;
    while (index < current.role_count) {
        const role = current.roles[index];
        if (role.uid == owner_uid or role.role_id != old_id) {
            index += 1;
            continue;
        }
        const gold_before = current.gold;
        _ = try game.recycleRole(config, role.uid);
        current.gold = gold_before + cost * @import("GridFightShopStock.zig").copies(role.star);
        try source.updates.append(.{ .payload = .{ .remove_role_uid = role.uid } });
    }
    for (current.roles[0..current.role_count]) |*role| if (role.uid == owner_uid) {
        // Keep this UID, position and equipped implants; the text explicitly resets star.
        role.role_id = new_id;
        role.star = 1;
        break;
    };
    current.role_options.silverwolf_role_id = new_id;
    _ = try @import("GridFightRoleStages.zig").synchronizeIdentities(game, a, config, source);
    for (current.roles[0..current.role_count]) |role| if (role.uid == owner_uid) {
        try source.updates.append(.{ .payload = .{ .update_role = try game.makeRole(a, role) } });
        break;
    };
    current.shop_weights = try config.shop.?.configuredWeights(current.level, @import("GridFightEconomyEffects.zig").shopOptions(current, config.activity_module_id, false));
    try source.updates.append(.{ .payload = .{ .gold_total = current.gold } });
    try source.updates.append(.{ .payload = .{ .shop = try game.makeShopUpdate(a) } });
    var options = Protocol.grid_fight_role_options.Update.init(a);
    errdefer options.deinit();
    try @import("GridFightRoleSwitch.zig").appendOptions(a, current, &options.options);
    try source.updates.append(.{ .payload = .{ .role_options = options } });
}
fn queueBlackSwanPage(current: *Game.Active) void {
    const state = &current.enhance_state;
    state.option_count = 0;
    if (state.black_swan_max_page == 1) {
        state.options = .{ 1, 2, 3 };
        state.option_count = 3;
    } else {
        for ([_]u32{ 4, 5 }) |id| {
            if (state.black_swan_page_confirmed & (@as(u8, 1) << @as(u3, @intCast(id))) != 0) continue;
            state.options[state.option_count] = id;
            state.option_count += 1;
        }
        // The second page stays pending until this equipment choice is made.
        state.options[state.option_count] = 7;
        state.option_count += 1;
    }
    state.action_id = current.next_choice_action_id;
    current.next_choice_action_id += 1;
}
fn grantBlackSwanEquipment(game: *Game, a: std.mem.Allocator, config: anytype, owner: Game.Role, source: *Wire.UpdateSource) !void {
    const current = &game.active.?;
    const front = try config.battle_config.?.role(owner.role_id);
    const recommended = for (config.consumables.?.recommend.value) |entry| {
        if (entry.RoleID == owner.role_id and std.mem.eql(u8, entry.FrontBackType, front.FrontBackType)) break entry.FirstRecommendEquipList;
    } else return error.InvalidGridFightRole;
    for (recommended) |base_id| {
        const id = try current.equipment_rules.upgradeResult(base_id);
        try game.applyGrant(a, config, .{ .item_id = id }, source);
    }
}
pub fn select(game: *Game, a: std.mem.Allocator, config: anytype, request: Wire.HandlePendingActionCsReq, source: *Wire.UpdateSource) !void {
    const current = if (game.active) |*v| v else return error.MissingGridFightSession;
    const state = &current.enhance_state;
    const input = request.get_payload(.select_enhance) orelse return error.InvalidGridFightChoice;
    if (game.hasLiveBattle() or state.action_id == 0 or request.action_id != state.action_id or std.mem.indexOfScalar(u32, state.options[0..state.option_count], input.enhance_id) == null) return error.InvalidGridFightChoice;
    const owner = for (current.roles[0..current.role_count]) |role| {
        if (role.uid == state.owner_uid and role.role_id == state.role_id) break role;
    } else return error.InvalidGridFightChoice;
    const black_swan = owner.role_id == 1307;
    if (black_swan) {
        if ((state.final_upgrade and owner.star != 3) or (!state.final_upgrade and state.black_swan_ready == 0)) return error.InvalidGridFightChoice;
    } else if (owner.star != (if (state.owner_star != 0) state.owner_star else if (state.final_upgrade) @as(u32, 3) else 2)) return error.InvalidGridFightChoice;
    const choice = try row(current, input.enhance_id);
    const confirmation_page = if (black_swan) state.black_swan_max_page else 0;
    const cost = if (confirmation_page != 0) 0 else choice.Cost;
    if (choice.GroupID != effect(owner.role_id) or (choice.EffectParamList.len == 0 and choice.ID != 7) or current.gold < cost) return error.InvalidGridFightChoice;
    current.gold -= cost;
    const target: u32 = if (choice.ID == 7) 0 else @intFromFloat(choice.EffectParamList[0].Value);
    if (!black_swan or state.final_upgrade) seen(state, owner.uid).phases |= phase(owner.role_id, owner.star, state.final_upgrade);
    state.last_action_id = state.action_id;
    state.last_enhance_id = input.enhance_id;
    state.action_id = 0;
    state.option_count = 0;
    if (confirmation_page != 0) {
        // These clicks confirm abilities already activated by MaxStar7. They
        // never charge normal card costs or add another copy of an ability.
        if (confirmation_page == 1) {
            state.black_swan_max_page = 2;
        } else if (input.enhance_id == 7) {
            try grantBlackSwanEquipment(game, a, config, owner, source);
            state.black_swan_max_page = 0;
        } else {
            state.black_swan_page_confirmed |= @as(u8, 1) << @as(u3, @intCast(input.enhance_id));
        }
        if (state.black_swan_max_page != 0) queueBlackSwanPage(current);
    } else if (input.enhance_id == 7) {
        // Activate every ability, including the blank card's existing passive.
        // Confirmation is two pages; equipment waits for option7 on page two.
        state.black_swan_cards = 0x3f;
        for (&state.black_swan_card_counts) |*count| count.* = @max(count.*, 1);
        state.black_swan_max_claimed = true;
        state.black_swan_ready = 0;
        state.black_swan_max_page = 1;
        state.black_swan_page_confirmed = 0;
        queueBlackSwanPage(current);
    } else if (black_swan) {
        state.black_swan_card_counts[input.enhance_id - 1] = blackSwanCount(state.*, input.enhance_id) + 1;
        state.black_swan_cards |= @as(u32, 1) << @as(u5, @intCast(input.enhance_id - 1));
        state.black_swan_ready -= 1;
    } else if (input.enhance_id == 8 or input.enhance_id == 13) {
        try promote(game, a, config, owner.uid, owner.role_id, target, source);
    } else {
        try grantImplant(game, a, config, target, source);
    }
    if (black_swan and confirmation_page == 0) {
        if (cost != 0) try source.updates.append(.{ .payload = .{ .gold_total = current.gold } });
        current.shop_weights = try config.shop.?.configuredWeights(current.level, @import("GridFightEconomyEffects.zig").shopOptions(current, config.activity_module_id, false));
        try source.updates.append(.{ .payload = .{ .shop = try game.makeShopUpdate(a) } });
    }
}
pub fn synchronize(game: *Game, a: std.mem.Allocator, config: anytype, notify: *Wire.SyncUpdateResultScNotify) !bool {
    if (game.hasLiveBattle()) return false;
    const current = if (game.active) |*v| v else return false;
    const state = &current.enhance_state;
    if (current.settlement_pending) return false;
    // Creating or obtaining352507 only places it in inventory. Activate from
    // an actual wearer, once per physical item; replacement/transfer cannot
    // refill GM uses. Rebuild the cached flag to discard old acquisition-only
    // unlocks on loading an unworn glove from an earlier save.
    var worn_once = false;
    for (current.equipment.items) |*item| {
        if (item.info.item_id != 352507) continue;
        if (item.role_uid != 0) item.ultra_activated = true;
        worn_once = worn_once or item.ultra_activated;
    }
    const activation_changed = state.ultra_unlocked != worn_once;
    state.ultra_unlocked = worn_once;
    if (activation_changed and worn_once) {
        var source = Wire.UpdateSource.init(a);
        errdefer source.deinit();
        try source.updates.append(.{ .payload = .{ .modifier = (try monsterHpModifier(a, state.*)).? } });
        try notify.sources.append(source);
    }
    if (current.selected_portal_id == null or hasPending(state.*)) return activation_changed;
    // Only currently held UIDs need a ledger. Removed copies cannot trigger again.
    var count: usize = 0;
    for (state.seen[0..state.seen_count]) |value| {
        for (current.roles[0..current.role_count]) |role| if (role.uid == value.uid) {
            state.seen[count] = value;
            count += 1;
            break;
        };
    }
    state.seen_count = count;
    for (current.roles[0..current.role_count]) |role| {
        if (!isFamily(role.role_id) or role.pos_index < 1 or role.pos_index > 13) continue;
        const black_swan = role.role_id == 1307;
        if (black_swan and state.black_swan_ready == 0 and (role.star != 3 or state.black_swan_max_claimed)) continue;
        const mark = seen(state, role.uid);
        const black_max = black_swan and role.star == 3 and !state.black_swan_max_claimed and (mark.phases & 16) == 0;
        const final_upgrade = (role.role_id == 15063 and role.star == 3) or black_max;
        if (black_swan) {
            if (!final_upgrade and state.black_swan_ready == 0) continue;
        } else {
            if (!final_upgrade and role.star != 2 and role.star != 3) continue;
            if ((mark.phases & phase(role.role_id, role.star, final_upgrade)) != 0) continue;
        }
        state.option_count = 0;
        var pool: [8]u32 = undefined;
        var pool_count: usize = 0;
        for (current.battle_trait_rules.enhancements.value) |choice| {
            if (choice.GroupID != effect(role.role_id)) continue;
            if (final_upgrade) {
                if (choice.ID == (if (black_swan) @as(u32, 7) else 25)) {
                    state.options[0] = choice.ID;
                    state.option_count = 1;
                }
            } else if (choice.ID != 25 and choice.ID != 7) {
                if (black_swan and !std.mem.eql(u8, choice.SelectCondition, "Permanent") and blackSwanCount(state.*, choice.ID) != 0) continue;
                if (std.mem.eql(u8, choice.SelectCondition, "Permanent")) {
                    if (!black_swan and role.star == 3) continue;
                    state.options[state.option_count] = choice.ID;
                    state.option_count += 1;
                } else {
                    pool[pool_count] = choice.ID;
                    pool_count += 1;
                }
            }
        }
        // Candidate number and sampling are simulator policy; promotion always
        // stays optional beside one implant at3/4cost;5cost keeps two implants.
        var picks: usize = 0;
        const pick_count: usize = if (black_swan) @as(usize, @intFromFloat(current.battle_trait_rules.effectParameter(30021, 1, 2).?)) - state.option_count else if (role.star == 3 or role.role_id == 15063) 2 else 1;
        while (pool_count != 0 and picks < pick_count) : (picks += 1) {
            const index = std.crypto.random.uintLessThan(usize, pool_count);
            state.options[state.option_count] = pool[index];
            state.option_count += 1;
            pool_count -= 1;
            pool[index] = pool[pool_count];
        }
        if (state.option_count == 0) continue;
        state.owner_uid = role.uid;
        state.role_id = role.role_id;
        state.owner_star = role.star;
        state.final_upgrade = final_upgrade;
        state.action_id = current.next_choice_action_id;
        current.next_choice_action_id += 1;
        var source = Wire.UpdateSource.init(a);
        errdefer source.deinit();
        try source.updates.append(.{ .payload = .{ .pending_action = (try pending(a, state.*)).? } });
        if (!black_swan and current.selected_portal_id == 1201) {
            const reward_phase = phase(role.role_id, role.star, final_upgrade);
            if (mark.portal_rewarded_phases & reward_phase == 0) {
                // Portal text rewards opening the HeadPlayer option, not the
                // later purchase. Equal selection between the named4-costs is
                // simulator policy; identity resolution and full-bench Orbs
                // reuse the ordinary role grant path.
                source.source_kind = @enumFromInt(11);
                try source.source_args.append(1201);
                mark.portal_rewarded_phases |= reward_phase;
                try game.grantRoleOrOrb(a, config, if (std.crypto.random.boolean()) @as(u32, 1501) else 8007, 1, &source);
            }
        }
        try notify.sources.append(source);
        return true;
    }
    return activation_changed;
}

// The first real dressing triggers takeover. Retain its control state across
// later Hack replacements without repaying or refilling the GM actions.
// Client buttons:1 Gold,2 fullHP,3 Gold ore. Three uses each remain simulation.
pub fn monsterHpModifier(a: std.mem.Allocator, state: State) !?Wire.Modifier {
    if (!state.ultra_unlocked) return null;
    var result = Wire.Modifier.init(a);
    errdefer result.deinit();
    result.uid = 352507;
    result.payload = .{ .monster_hp = Protocol.grid_fight_enhance.MonsterHpModifier.init(a) };
    result.get_payload_ptr(.monster_hp).?.min = 1;
    result.get_payload_ptr(.monster_hp).?.max = 1000;
    result.get_payload_ptr(.monster_hp).?.current = state.monster_hp_ratio;
    result.get_payload_ptr(.monster_hp).?.enhance_id = 25;
    try result.get_payload_ptr(.monster_hp).?.option_left_counts.appendSlice(&state.gm_left_counts);
    return result;
}

pub fn appendBattle(a: std.mem.Allocator, current: *const Game.Active, battle: *Protocol.cur_battle.SceneBattleInfo) !void {
    const black_deployed = for (battle.grid_fight_data.?.roles.items) |role| {
        if (role.role_id == 1307) break true;
    } else false;
    if (black_deployed) {
        // Exact authored Origin3002 Type1/2/3 bindings. Their own abilities
        // attach to BlackSwan BE62351 and handle wave/bossphase/Arcana events;
        // no fabricated selected-card wire or server damage rewrite is needed.
        for ([_]u32{ 35300211, 35300221, 35300231 }, 1..) |id, card| {
            if (blackSwanCount(current.enhance_state, @intCast(card)) == 0) continue;
            const binding = for (current.battle_trait_rules.trait_buffs.value) |value| {
                if (value.ID == id and value.Lv == 1) break value;
            } else return error.MissingGridFightBlackSwanBuff;
            var buff = Protocol.cur_battle.BattleBuff.init(a);
            errdefer buff.deinit();
            buff.id = binding.ID;
            buff.level = binding.Lv;
            buff.owner_index = 0xffffffff;
            buff.wave_flag = 0xffffffff;
            try buff.target_index_list.append(0);
            try battle.buff_list.append(buff);
        }
    }
    const state = current.enhance_state;
    if (!state.ultra_unlocked) return;
    battle.grid_fight_data.?.monster_hp_ratio = state.monster_hp_ratio;
    const binding = for (current.battle_trait_rules.equipment_buffs.value) |value| {
        if (std.mem.eql(u8, value.InBattleBindingKey, "GridFight_Equipment_SilverWolf999_UltraMode")) break value;
    } else return error.MissingGridFightUltraModeBuff;
    var buff = Protocol.cur_battle.BattleBuff.init(a);
    errdefer buff.deinit();
    buff.id = binding.ID;
    buff.level = binding.Lv;
    buff.owner_index = 0xffffffff;
    buff.wave_flag = 0xffffffff;
    try buff.target_index_list.append(0);
    try battle.buff_list.append(buff);
}

pub fn applyControl(game: *Game, a: std.mem.Allocator, config: anytype, input: Protocol.grid_fight_enhance.SetMonsterHpRatioCsReq, source: *Wire.UpdateSource) !void {
    const current = if (game.active) |*v| v else return error.InvalidGridFightChoice;
    const state = &current.enhance_state;
    if (!state.ultra_unlocked or current.settlement_pending or game.hasLiveBattle()) return error.InvalidGridFightChoice;
    if (input.ratio != 0) {
        if (input.gm_option != 0 or input.ratio > 1000) return error.InvalidGridFightChoice;
        state.monster_hp_ratio = input.ratio;
    } else {
        if (input.gm_option < 1 or input.gm_option > state.gm_left_counts.len) return error.InvalidGridFightChoice;
        const index = input.gm_option - 1;
        if (state.gm_left_counts[index] == 0) return error.InvalidGridFightChoice;
        switch (input.gm_option) {
            // Client-observed mapping:1 is Gold,2 is full HP.
            1 => try game.applyGrant(a, config, .{ .gold = 50 }, source),
            2 => {
                current.hp = current.initial.player.max_hp;
                try source.updates.append(.{ .payload = .{ .health = .{ .hp = current.hp, .max_hp = current.initial.player.max_hp } } });
            },
            // Reward amounts remain simulator values; use the real Gold orb.
            3 => try game.applyGrant(a, config, .{ .spawn_orb_id = 121008 }, source),
            else => unreachable,
        }
        state.gm_left_counts[index] -= 1;
    }
    try source.updates.append(.{ .payload = .{ .modifier = (try monsterHpModifier(a, state.*)).? } });
}

// The card ledger is server-owned until the native IFix-only selected-list
// projection is recovered. Ordinary cards1..5 are unique; Permanent6 repeats.
pub fn blackSwanCount(state: State, id: u32) u32 {
    const count = state.black_swan_card_counts[id - 1];
    if (count != 0) return count;
    return if ((state.black_swan_cards & (@as(u32, 1) << @as(u5, @intCast(id - 1)))) != 0) 1 else 0;
}
pub fn blackSwanParameter(current: *const Game.Active, id: u32) f64 {
    const count = blackSwanCount(current.enhance_state, id);
    if (count == 0) return 0;
    for (current.battle_trait_rules.enhancements.value) |choice| {
        if (choice.ID == id and choice.GroupID == 30021) return choice.EffectParamList[0].Value * @as(f64, @floatFromInt(count));
    }
    return 0;
}
pub fn onBattleEnd(game: *Game, a: std.mem.Allocator) !usize {
    const snapshot = game.battle orelse return 0;
    if (snapshot.result != null) return 0;
    var battle = try Protocol.cur_battle.SceneBattleInfo.decode(snapshot.payload, a);
    defer battle.deinit();
    const grid = battle.grid_fight_data orelse return 0;
    const participates = for (grid.roles.items) |role| {
        if (role.role_id == 1307) break true;
    } else false;
    if (!participates) return 0;
    const current = &game.active.?;
    const state = &current.enhance_state;
    state.black_swan_battles += 1;
    const period: u32 = @intFromFloat(current.battle_trait_rules.effectParameter(30021, 1, 1).?);
    if (state.black_swan_battles >= period) {
        state.black_swan_battles -= period;
        state.black_swan_ready += 1;
    }
    return 1;
}
