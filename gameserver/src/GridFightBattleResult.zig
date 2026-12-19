//! GridFight stage-end settlement and rewards from uploaded battle statistics.
const std = @import("std");
const protocol = @import("protocol");
const State = @import("GridFightState.zig");
const Config = @import("GridFightConfig.zig");
const Result = protocol.client.grid_fight_battle;
const Pve = protocol.client.pve_battle_result;
const Wire = protocol.client.grid_fight;
const RolePassives = @import("GridFightRolePassives.zig");
const drop_log = std.log.scoped(.grid_fight_drop);

fn addHpChange(result: *Result.EndBattleStageNotify, before: u32, after: u32, reason: i32, source_id: u32) !void {
    if (before == after) return;
    try result.hp_changes.append(.{
        .before_hp = @intCast(before),
        .after_hp = @intCast(after),
        .reason = @enumFromInt(reason),
        .reason_param = source_id,
        .update_global_hp = @max(before, after) - @min(before, after),
    });
}

// MGMJOPHJCNL#11 is remaining countdown AV, serialized by C961050.
fn remainingActionReward(action_value: f64, step: f64, cap: u32) u32 {
    if (!(action_value > 0)) return 0;
    return @intFromFloat(@min(@floor(action_value / step), @as(f64, @floatFromInt(cap))));
}

pub fn perfectSubstitute(a: std.mem.Allocator, state: *const State, config: *const Config, request: Pve.PVEBattleResultCsReq) !?u32 {
    const current = &state.active.?;
    const ended = @intFromEnum(request.end_status);
    if ((ended != 1 and ended != 2) or request.stt.?.BBJPDFKAJEB.?.JIDPMKCLNJJ >= 100 or
        std.mem.indexOfScalar(u32, current.augments.items, 352801) == null) return null;
    const limit = for (config.effects.?.rules.items) |rule| {
        if (rule.source == .augment and rule.id == 352801 and rule.perfect_substitute_limit != 0) break rule.perfect_substitute_limit;
    } else 0;
    if (current.perfect_substitute_uses >= limit) return null;
    var entered = try protocol.client.cur_battle.SceneBattleInfo.decode(state.battle.?.payload, a);
    defer entered.deinit();
    const grid = entered.grid_fight_data orelse return null;
    // The first matching frozen actor is simulator policy when several qualify.
    for (grid.roles.items) |role| {
        if (role.pos_index < 1 or role.pos_index > 13) continue;
        const carries = for (role.equipment.items) |item| {
            if (item.item_id == 35051013) break true;
        } else false;
        if (!carries) continue;
        for (current.roles[0..current.role_count]) |owned| if (owned.uid == role.uid) return role.uid;
    }
    return null;
}

pub fn consumePerfectSubstitute(a: std.mem.Allocator, state: *State, config: Config, uid: u32, equipment_before: anytype, notify: *Wire.SyncUpdateResultScNotify) !void {
    var source = Wire.UpdateSource.init(a);
    errdefer source.deinit();
    source.source_kind = @enumFromInt(10);
    try source.source_args.append(352801);
    const sold = try state.recycleRole(config, uid);
    try source.updates.append(.{ .payload = .{ .remove_role_uid = sold.uid } });
    _ = try @import("GridFightEquipmentEffects.zig").onRoleSold(state, a, config, sold.uid, equipment_before, &source);
    try source.updates.append(.{ .payload = .{ .gold_total = state.active.?.gold } });
    try source.updates.append(.{ .payload = .{ .shop = try state.makeShopUpdate(a) } });
    state.active.?.perfect_substitute_uses += 1;
    try notify.sources.append(source);
}

pub fn apply(a: std.mem.Allocator, state: *State, config: *const Config, request: Pve.PVEBattleResultCsReq) !Result.EndBattleStageNotify {
    const current = &state.active.?;
    const inputs = &config.battle_config.?;
    const progression = &config.progression.?;
    const node = current.initial.node;
    const stage = try @import("GridFightEntertainment.zig").stage(current, inputs);
    const statistics = request.stt.?.BBJPDFKAJEB.?;
    var row = progression.level(current.level) orelse return error.MissingGridFightLevel;
    const before = Result.ResultExpState{ .level = current.level, .exp = current.exp, .exp_to_next = row.exp_to_next };
    const ended = @intFromEnum(request.end_status) == 1 or @intFromEnum(request.end_status) == 2;
    var fate_hp_cost: u32 = 0;
    if (ended) {
        try RolePassives.applyUploadedValues(current, statistics);
        const counters = @import("GridFightTraitBonusState.zig");
        try counters.capture(&current.trait_bonus_counters, &config.battle_traits.?, statistics.BNJGANLOAFP.items);
        var entered = try protocol.client.cur_battle.SceneBattleInfo.decode(state.battle.?.payload, a);
        defer entered.deinit();
        if (entered.grid_fight_data) |*grid| {
            const moonbox_bonus = @import("GridFightMoonbox.zig").perfectBonus(config, grid);
            try counters.settleParticipation(&current.trait_bonus_counters, &config.battle_traits.?, &current.equipment_rules, grid, statistics.JIDPMKCLNJJ >= 100, moonbox_bonus);
            fate_hp_cost = try @import("GridFightFatePray.zig").settleBattle(current, grid, statistics);
        }
    }
    // Installed constants identify base wave/Boss EXP. Paying that base for
    // both wins and losses is simulator policy, not recovered server scripting.
    const gain = if (ended) inputs.stageExp(stage, node.chapter_id, current.is_over_charge_mode) else 0;
    const gold = if (ended) stage.basic_gold else 0;
    // Danheng GridFightInstance.EndBattle: take interest from the balance
    // before base/EXP-conversion income, then pay the resulting streak tier.
    const interest = if (ended) @min(current.gold / progression.deposit_per_interest, state.interestLimit()) else 0;
    const previous_streak = current.keep_win_count;
    const keeps_streak = std.mem.indexOfScalar(u32, current.augments.items, 201701) != null;
    if (ended) current.keep_win_count = if (statistics.JIDPMKCLNJJ >= 100) previous_streak + 1 else if (keeps_streak) previous_streak else 0;
    var streak_gold: u32 = if (!ended) 0 else switch (current.keep_win_count) {
        0 => current.talents.zero_streak_gold,
        1 => 1,
        2...4 => 2,
        else => 3,
    };
    if (ended and current.talents.streak_threshold != 0 and current.keep_win_count >= current.talents.streak_threshold) streak_gold = @max(streak_gold, current.talents.streak_gold);
    if (std.mem.indexOfScalar(u32, current.augments.items, 302401) != null) streak_gold *= 3;
    const converted_exp = if (state.convertsExperience()) gain else 0;
    try state.grantExperience(config.*, gain);
    row = progression.level(current.level) orelse return error.MissingGridFightLevel;
    var result = Result.EndBattleStageNotify.init(a);
    errdefer result.deinit();
    // C9613C7..3E2: the client applies the node PenaltyRule, truncates its
    // fixed-point loss, and writes MGMJOPHJCNL#2. Use the uploaded result.
    var hp = current.hp;
    // E611D40 computes only the node PenaltyRule.201701's extra loss is a
    // server settlement effect, and applies to a loss result, not low progress.
    const strategy_loss: u32 = if (@intFromEnum(request.end_status) == 2 and keeps_streak) 5 else 0;
    const ordinary_loss = statistics.CCENLJNFIAH +| strategy_loss;
    const equipment_loss = if (ended) try @import("GridFightFateEquipment.zig").battleHpCost(current, @intFromEnum(request.end_status) == 2, ordinary_loss) else 0;
    const total_loss = ordinary_loss +| equipment_loss +| fate_hp_cost +| @import("GridFightEntertainment.zig").extraHpLoss(current, ordinary_loss);
    const protected = state.tryLethalProtection(hp, total_loss);
    const loss = if (protected) 0 else @import("GridFightTalentEffects.zig").healthLoss(current, hp, total_loss);
    const node_loss = @min(loss, statistics.CCENLJNFIAH);
    if (protected) hp = @min(current.initial.player.max_hp, 40);
    state.recordHealthLoss(loss);
    if (node_loss != 0) {
        if (statistics.JIDPMKCLNJJ < statistics.CMLKDIBPICE) {
            try addHpChange(&result, hp, hp - node_loss, 3, 0); // HpThresholdCost
            hp -= node_loss;
        } else {
            const base_loss = @min(node_loss, try inputs.basicHpPenalty(stage.penalty_rule_id));
            try addHpChange(&result, hp, hp - base_loss, 1, 0); // HpBaseCost
            hp -= base_loss;
            const extra_loss = node_loss - base_loss;
            try addHpChange(&result, hp, hp - extra_loss, 2, 0); // HpExtraCost
            hp -= extra_loss;
        }
    }
    const effect_loss = loss - node_loss;
    try addHpChange(&result, hp, hp - effect_loss, 4, 0); // EffectCost
    hp -= effect_loss;
    if (ended) {
        // Long-term Combat (1081) heals after a completed node battle,
        // independently of victory or progress.
        const final_boss_heal: u32 = if (stage.is_boss and node.chapter_id == 3 and @intFromEnum(request.end_status) == 1 and
            statistics.APLPAIKFCMI >= @as(f64, @floatFromInt(current.talents.final_boss_remaining_turns)) * 100)
            current.talents.final_boss_heal
        else
            0;
        const action_heal = if (std.mem.indexOfScalar(u32, current.augments.items, 202901) != null)
            remainingActionReward(statistics.APLPAIKFCMI, 10, 8)
        else
            0;
        // The client reads the explicit amount for reason 103 and after - before otherwise.
        const cap = current.initial.player.max_hp;
        const talent_hp = @min(cap, hp + current.talents.node_battle_heal);
        try addHpChange(&result, hp, talent_hp, 101, 1081);
        const final_hp = @min(cap, talent_hp + final_boss_heal);
        try addHpChange(&result, talent_hp, final_hp, 103, 2011);
        hp = @min(cap, final_hp + action_heal);
        try addHpChange(&result, final_hp, hp, 102, 202901);
    }
    current.last_progress_percent = statistics.JIDPMKCLNJJ;
    current.hp = hp;
    current.gold += gold + interest + streak_gold;
    @import("GridFightEconomyEffects.zig").recordInterest(current, interest);
    result.route_id = node.route_id;
    result.chapter_id = node.chapter_id;
    result.section_id = node.section_id;
    result.progress_percent = statistics.JIDPMKCLNJJ;
    result.deadline_percent = statistics.CMLKDIBPICE;
    result.is_perfect_finish = statistics.JIDPMKCLNJJ >= 100;
    result.coin_basic = gold + converted_exp;
    result.coin_interest = interest;
    result.coin_keep_win = streak_gold;
    result.last_keep_win_times = previous_streak;
    result.keep_win_times = current.keep_win_count;
    result.current_hp = current.hp;
    result.max_hp = current.initial.player.max_hp;
    result.statistics = Result.ResultStatistics.init(a);
    try fillStatistics(a, state, statistics, &result.statistics.?);
    result.exp_gain = gain;
    result.level_change = .{
        .exp_gain = gain,
        .before = before,
        .after = .{ .level = current.level, .exp = current.exp, .exp_to_next = row.exp_to_next },
    };
    return result;
}

// Called once in the completed-result transaction. The damage list has already
// been filtered against the frozen battle roster by fillStatistics.
pub fn applyStatisticsRewards(a: std.mem.Allocator, state: *State, config: Config, result: *const Result.EndBattleStageNotify, uploaded: Pve.BattleStatistics, notify: *Wire.SyncUpdateResultScNotify) !usize {
    var zero_damage_roles: u32 = 0;
    for (result.statistics.?.roles.items) |role| {
        if (role.damage == 0) zero_damage_roles += 1;
    }
    var applied: usize = 0;
    for ([_]u32{ 103001, 103201, 103202, 202801 }) |id| {
        if (std.mem.indexOfScalar(u32, state.active.?.augments.items, id) == null) continue;
        // PVEGameStatistics.avatarDeathInfos is List<HDKEPPDIDIH>, uploaded
        // as BattleStatistics#21. It records deaths even after a revival;
        // MGM's damage/skill counters and final HP are not death history.
        const amount: u32 = if (id == 103001)
            @intFromBool(uploaded.JKMHPCEPCHP.items.len == 0)
        else if (id == 202801)
            remainingActionReward(uploaded.BBJPDFKAJEB.?.APLPAIKFCMI, 30, 4)
        else
            zero_damage_roles / 2;
        if (amount == 0) continue;
        const grant: Config.Rewards.Grant = if (id == 202801 or id == 103001) .{ .gold = amount } else .{ .experience = amount };
        var source = Wire.UpdateSource.init(a);
        errdefer source.deinit();
        source.source_kind = @enumFromInt(10);
        try source.source_args.append(id);
        try state.applyGrant(a, config, grant, &source);
        try notify.sources.append(source);
        applied += 1;
    }
    applied += try @import("GridFightTalentEffects.zig").onBattleRewards(state, a, config, result, notify);
    if (std.mem.indexOfScalar(u32, state.active.?.augments.items, 252301) != null or
        std.mem.indexOfScalar(u32, state.active.?.augments.items, 203401) != null)
    {
        var entered = try protocol.client.cur_battle.SceneBattleInfo.decode(state.battle.?.payload, a);
        defer entered.deinit();
        if (entered.grid_fight_data) |*grid| {
            applied += try @import("GridFightDreamStage.zig").applyCompleted(a, state, config, &state.active.?.dream_stage, grid, notify);
            if (uploaded.BBJPDFKAJEB) |statistics| @import("GridFightSkillPointRewards.zig").observe(&config, state.battle.?.battle_id, grid, statistics);
        }
    }
    return applied;
}

// Reconnects may replay a completed battle. Restore the receipt, never apply
// economy/effects twice. Old saves lack receipt bytes; use their settled totals
// and an unchanged EXP before/after pair rather than awarding the battle again.
pub fn replay(a: std.mem.Allocator, state: *const State, config: *const Config) !Result.EndBattleStageNotify {
    if (state.battle.?.result_notice) |bytes| return Result.EndBattleStageNotify.decode(bytes, a);
    const current = &state.active.?;
    const node = current.initial.node;
    const row = config.progression.?.level(current.level) orelse return error.MissingGridFightLevel;
    const exp = Result.ResultExpState{ .level = current.level, .exp = current.exp, .exp_to_next = row.exp_to_next };
    var result = Result.EndBattleStageNotify.init(a);
    result.route_id = node.route_id;
    result.chapter_id = if (current.completed_chapter_id != 0) current.completed_chapter_id else node.chapter_id;
    result.section_id = if (current.completed_section_id != 0) current.completed_section_id else node.section_id;
    result.progress_percent = current.last_progress_percent;
    result.is_perfect_finish = current.last_progress_percent >= 100;
    result.keep_win_times = current.keep_win_count;
    result.last_keep_win_times = current.keep_win_count;
    result.current_hp = current.hp;
    result.max_hp = current.initial.player.max_hp;
    result.statistics = Result.ResultStatistics.init(a);
    result.level_change = .{ .before = exp, .after = exp };
    return result;
}

// Older receipts were saved before the damage lists were implemented. A
// repeated result already carries this battle's client statistics; fill only
// its missing display data, without replaying any reward operation.
pub fn supplementReplayStatistics(a: std.mem.Allocator, state: *const State, uploaded: Pve.MGMJOPHJCNL, result: *Result.EndBattleStageNotify) !void {
    if (result.statistics == null) result.statistics = Result.ResultStatistics.init(a);
    const summary = &result.statistics.?;
    if (summary.roles.items.len == 0 and summary.traits.items.len == 0 and summary.augments.items.len == 0) {
        try fillStatistics(a, state, uploaded, summary);
    }
}

fn fillStatistics(a: std.mem.Allocator, state: *const State, uploaded: Pve.MGMJOPHJCNL, output: *Result.ResultStatistics) !void {
    var entered = try protocol.client.cur_battle.SceneBattleInfo.decode(state.battle.?.payload, a);
    defer entered.deinit();
    const grid = &entered.grid_fight_data.?;
    for (uploaded.KKAOBDGDCAG.items) |row| {
        const role = for (grid.roles.items) |role| {
            if (role.role_id == row.PPNELLDGNPC) break role;
        } else continue;
        var damage = Result.ResultRoleDamage.init(a);
        errdefer damage.deinit();
        damage.role_id = role.role_id;
        damage.star = role.star;
        damage.damage = row.BCLKCLDFMOA;
        for (role.equipment.items) |item| try damage.equipment_ids.append(item.item_id);
        try output.roles.append(damage);
    }
    for (uploaded.BNJGANLOAFP.items) |row| {
        const layer: u32 = for (grid.traits.items) |trait| {
            if (trait.team_trait_id == row.MJIMFDKFGDE) break trait.active_layer;
        } else 0;
        try output.traits.append(.{ .trait_id = row.MJIMFDKFGDE, .layer = layer, .damage = row.BCLKCLDFMOA });
    }
    for (uploaded.GNMAONIGACH.items) |row| try output.augments.append(.{
        .augment_id = row.BGGMKOBGPDA,
        .damage = row.BCLKCLDFMOA,
        .LEOIDKJCJML = row.LEOIDKJCJML,
    });
}

// Authored BigPuman phases in GridFight_06_Monster.json. Each pair is the
//800210901 branch followed by the other variant. A unique phase crystal is
// the source marker; infer only its own accompanying grants, never consume
// generic Coin/Orb199 uploads belonging to unrelated strategy producers.
const PumanPhase = struct {
    ids: [2]u32,
    gold: [2]u32 = .{ 0, 0 },
    coin_crystals: [2]u32 = .{ 0, 0 },
    equipment_crystals: bool = false,
};
const puman_phases = [_]PumanPhase{
    .{ .ids = .{ 190281, 190271 }, .gold = .{ 2, 4 } },
    .{ .ids = .{ 190282, 190272 }, .gold = .{ 2, 2 }, .coin_crystals = .{ 1, 2 } },
    .{ .ids = .{ 190283, 190273 }, .gold = .{ 2, 6 }, .coin_crystals = .{ 2, 2 } },
    .{ .ids = .{ 190284, 190274 }, .equipment_crystals = true },
    .{ .ids = .{ 190285, 190275 } },
};
fn monsterOrbs(a: std.mem.Allocator, state: *State, config: Config, id: u32, count: u32, source: *Wire.UpdateSource) !usize {
    for (0..count) |_| try state.applyGrant(a, config, .{ .spawn_orb_id = id }, source);
    return count;
}
fn logDrops(entered: protocol.client.cur_battle.SceneBattleInfo, current: *const State.Active, drops: []const Pve.BCCONKJHDJL, sources: []const Wire.UpdateSource, applied: *const Wire.UpdateSource) void {
    const battle_id = entered.battle_id;
    const node = current.initial.node;
    drop_log.info("battle={d} stage={d} route={d} node={d}-{d} portal={?d} augments={any} uploaded={d}", .{
        battle_id, entered.stage_id, node.route_id, node.chapter_id, node.section_id, current.selected_portal_id, current.augments.items, drops.len,
    });
    for (entered.monster_wave_list.items, 1..) |wave, index| {
        var ids: [@import("GridFightMonsterWaves.zig").max_monsters]u32 = undefined;
        const count = @min(ids.len, wave.monster_list.items.len);
        for (ids[0..count], wave.monster_list.items[0..count]) |*id, monster| id.* = monster.monster_id;
        drop_log.info("battle={d} wave={d} monster_count={d} monsters={any}", .{ battle_id, index, wave.monster_list.items.len, ids[0..count] });
    }
    for (drops) |drop| {
        const tag: ?u32, const value: ?u32 = if (drop.NMABHKCOLCM) |extra|
            if (extra.kMIDFEPFPFP) |detail| switch (detail) {
                .bDCOFIOCJFO => |raw| .{ 101, raw },
                .pIHGNNMBCEJ => |raw| .{ 102, raw },
            } else .{ null, null }
        else
            .{ null, null };
        drop_log.info("battle={d} uploaded kind={d} id={d} amount={d} extra_present={} extra_tag={?d} extra_value={?d}", .{
            battle_id, @intFromEnum(drop.EICKOKLIKLL), drop.HJFJAACGNJF, drop.BOHLIADLMJN, drop.NMABHKCOLCM != null, tag, value,
        });
    }
    for (sources) |*source| logDropUpdates(battle_id, "server_effect", source);
    logDropUpdates(battle_id, "upload_applied", applied);
}

fn logDropUpdates(battle_id: u32, origin: []const u8, source: *const Wire.UpdateSource) void {
    for (source.updates.items) |update| {
        if (update.get_payload(.add_orb)) |orb| drop_log.info("battle={d} {s} orb={d} uid={d} source_kind={d} args={any}", .{
            battle_id, origin, orb.orb_id, orb.uid, source.source_kind, source.source_args.items,
        });
        if (update.get_payload(.gold_total)) |total| drop_log.info("battle={d} {s} gold_total={d} source_kind={d} args={any}", .{
            battle_id, origin, total, source.source_kind, source.source_args.items,
        });
    }
}

// The client can report the kills without echoing any of the planned orbs.
// Wave and monster slots are 1-based. Repeated monster IDs are common.
fn monsterKilled(stats: *const Pve.MGMJOPHJCNL, wave_id: u32, slot: usize, monster_id: u32) bool {
    for (stats.IHOGEAPINMJ.items) |wave| {
        if (wave.HLODGEJKHLD != wave_id) continue;
        for (wave.LFCEKLMLLCB.items) |kill| {
            if (kill.OMGJOGCPEMA == slot and kill.OEPOBIODAJH == monster_id) return true;
        }
    }
    return false;
}

// Called only inside the service's first completed win/loss transaction.
// Preserve partial HP-phase drops on losses and do not manufacture later phases.
pub fn applyMonsterDrops(a: std.mem.Allocator, state: *State, config: Config, uploaded: Pve.MGMJOPHJCNL, notify: *Wire.SyncUpdateResultScNotify) !usize {
    if (uploaded.DEOPGHMGJFH.items.len == 0 and uploaded.IHOGEAPINMJ.items.len == 0) return 0;
    var entered = try protocol.client.cur_battle.SceneBattleInfo.decode(state.battle.?.payload, a);
    defer entered.deinit();
    const grid = entered.grid_fight_data orelse return 0;
    const context = grid.context orelse return 0;
    const node = state.active.?.initial.node;
    const stage = try config.battle_config.?.stage(node.route_id, context.chapter_id, context.section_id);
    const virus = enabled: {
        if (stage.is_boss) break :enabled false;
        for (grid.roles.items) |role| for (role.equipment.items) |item| switch (item.item_id) {
            352304, 352406, 352506 => break :enabled true,
            else => {},
        };
        break :enabled false;
    };
    // Kill-crystal OrbIDs121006/7/8 use Bonus roots21006/7/8.
    const kill_crystals = enabled: {
        for (grid.augments.items) |augment| switch (augment.augment_id) {
            102601, 202001, 301501 => break :enabled true,
            else => {},
        };
        break :enabled false;
    };
    var source = Wire.UpdateSource.init(a);
    errdefer source.deinit();
    source.source_kind = @enumFromInt(18);
    try source.source_args.appendSlice(&.{ context.chapter_id, context.section_id });
    // Match each frozen slot once. A reported drop and a kill can describe
    // the same orb, so only the larger count is payable for each ID.
    const OrbCount = struct { planned: u32 = 0, killed: u32 = 0, reported: u32 = 0 };
    var prescribed = std.AutoArrayHashMap(u32, OrbCount).init(a);
    defer prescribed.deinit();
    for (entered.monster_wave_list.items) |wave| for (wave.monster_list.items, 1..) |monster, slot| {
        const extra = monster.extra_info orelse continue;
        const value = extra.value orelse continue;
        const data = switch (value) {
            .grid_fight => |v| v,
        };
        if (data.drops.items.len == 0) continue;
        const killed = monsterKilled(&uploaded, wave.battle_wave_id, slot, monster.monster_id);
        for (data.drops.items) |drop| {
            if (@intFromEnum(drop.EICKOKLIKLL) != 6) continue;
            const entry = try prescribed.getOrPut(drop.HJFJAACGNJF);
            if (!entry.found_existing) entry.value_ptr.* = .{};
            entry.value_ptr.planned += drop.BOHLIADLMJN;
            if (killed) entry.value_ptr.killed += drop.BOHLIADLMJN;
        }
    };
    var applied: usize = 0;
    var paid_native_coins: u32 = 0;
    var sparxie_left = RolePassives.sparxieDropLimit(&state.active.?, &grid);
    for (uploaded.DEOPGHMGJFH.items) |drop| {
        if (@intFromEnum(drop.EICKOKLIKLL) != 6) continue;
        var remaining = drop.BOHLIADLMJN;
        if (prescribed.getPtr(drop.HJFJAACGNJF)) |entry| {
            const matched = @min(entry.planned - entry.reported, remaining);
            entry.reported += matched;
            remaining -= matched;
            if (remaining == 0 or !RolePassives.sparxieDrop(drop.HJFJAACGNJF)) continue;
        }
        if (sparxie_left != 0 and RolePassives.sparxieDrop(drop.HJFJAACGNJF)) {
            const count = @min(sparxie_left, remaining);
            applied += try monsterOrbs(a, state, config, drop.HJFJAACGNJF, count, &source);
            sparxie_left -= count;
            continue;
        }
        if (kill_crystals and std.mem.indexOfScalar(u32, &.{ 121006, 121007, 121008 }, drop.HJFJAACGNJF) != null) {
            applied += try monsterOrbs(a, state, config, drop.HJFJAACGNJF, drop.BOHLIADLMJN, &source);
            continue;
        }
        if (drop.HJFJAACGNJF == 190299 and virus) {
            applied += try monsterOrbs(a, state, config, 190299, drop.BOHLIADLMJN, &source);
        }
        for (puman_phases) |phase| for (phase.ids, 0..) |id, variant| {
            if (drop.HJFJAACGNJF != id or drop.BOHLIADLMJN == 0) continue;
            applied += try monsterOrbs(a, state, config, id, drop.BOHLIADLMJN, &source);
            const gold = phase.gold[variant] * drop.BOHLIADLMJN;
            if (gold != 0) {
                try state.applyGrant(a, config, .{ .gold = gold }, &source);
                paid_native_coins += gold;
                applied += 1;
            }
            applied += try monsterOrbs(a, state, config, 199, phase.coin_crystals[variant] * drop.BOHLIADLMJN, &source);
            if (phase.equipment_crystals) {
                applied += try monsterOrbs(a, state, config, 200004, drop.BOHLIADLMJN, &source);
                applied += try monsterOrbs(a, state, config, 200006, drop.BOHLIADLMJN, &source);
            }
        };
    }
    for (prescribed.keys(), prescribed.values()) |id, counts| {
        applied += try monsterOrbs(a, state, config, id, @max(counts.killed, counts.reported), &source);
    }
    const skillpoint_applied = try @import("GridFightSkillPointRewards.zig").apply(a, state, config, &grid, uploaded, paid_native_coins, &source, notify);
    logDrops(entered, &state.active.?, uploaded.DEOPGHMGJFH.items, notify.sources.items, &source);
    if (source.updates.items.len == 0) {
        source.deinit();
    } else {
        try notify.sources.append(source);
    }
    return applied + skillpoint_applied;
}
