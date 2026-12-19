const std = @import("std");
const protocol = @import("protocol");
const Session = @import("../Session.zig");
const Packet = @import("../Packet.zig");
const Data = @import("../data.zig");
const BattleManager = @import("../manager/battle_mgr.zig");
const ConfigManager = @import("../manager/config_mgr.zig");
const Logic = @import("../utils/logic.zig");

const Allocator = std.mem.Allocator;
const CmdID = protocol.CmdID;

const log = std.log.scoped(.scene_service);

pub fn selection(session: *const Session) !?BattleManager.Selection {
    const entry = session.lineup_state.current() orelse return null;
    const has_trial = entry.hasTrial();
    const trials: ?*const @import("../TrialState.zig") = if (has_trial)
        (if (session.game_config_cache.trial_config) |*value| value else return error.UnadaptedRequest)
    else
        null;
    return .{
        .entry = entry,
        .assist = &session.assist_state,
        .trial = trials,
        .world_level = if (has_trial) entry.trial_world_level else session.world_level,
    };
}

// Configured entrypoints share the current roster and world-level policy.
fn configuredBattle(session: *const Session, allocator: Allocator) !protocol.client.cur_battle.SceneBattleInfo {
    var manager = BattleManager.BattleManager.init(allocator);
    manager.selection = try selection(session);
    manager.world_level = session.world_level;
    return manager.createBattle();
}

pub fn onStartCocoonStage(session: *Session, packet: *const Packet, allocator: Allocator) !void {
    const req = try packet.getProto(protocol.client.business_battle.StartCocoonStageCsReq, allocator);
    defer req.deinit();
    var source_arena = std.heap.ArenaAllocator.init(allocator);
    defer source_arena.deinit();
    const source = try configuredBattle(session, source_arena.allocator());
    var rsp = try protocol.client.business_battle.cocoonResponse(allocator, req, source);
    defer rsp.deinit();
    try session.send(CmdID.CmdStartCocoonStageScRsp, rsp);
    session.ordinary_battle = .{ .active = true };
    session.scene_monsters.clearPending();
}
pub fn onQuickStartCocoonStage(session: *Session, packet: *const Packet, allocator: Allocator) !void {
    const req = try packet.getProto(protocol.client.business_battle.StartQuickCocoonStageReq, allocator);
    defer req.deinit();
    var source_arena = std.heap.ArenaAllocator.init(allocator);
    defer source_arena.deinit();
    const source = try configuredBattle(session, source_arena.allocator());
    var rsp = try protocol.client.business_battle.quickCocoonResponse(allocator, req, source);
    defer rsp.deinit();
    try session.send(CmdID.CmdQuickStartCocoonStageScRsp, rsp);
    session.ordinary_battle = .{ .active = true };
    session.scene_monsters.clearPending();
}
pub fn onQuickStartFarmElement(session: *Session, packet: *const Packet, allocator: Allocator) !void {
    const req = try packet.getProto(protocol.client.farm_element.StartQuickFarmElementReq, allocator);
    defer req.deinit();
    var source_arena = std.heap.ArenaAllocator.init(allocator);
    defer source_arena.deinit();
    const source = try configuredBattle(session, source_arena.allocator());
    var rsp = try protocol.client.farm_element.quickResponse(allocator, req, source);
    defer rsp.deinit();
    try session.send(CmdID.CmdQuickStartFarmElementScRsp, rsp);
    session.ordinary_battle = .{ .active = true };
    session.scene_monsters.clearPending();
}
pub fn onStartBattleCollege(session: *Session, packet: *const Packet, allocator: Allocator) !void {
    const req = try packet.getProto(protocol.client.business_battle.StartBattleCollegeCsReq, allocator);
    defer req.deinit();
    var source_arena = std.heap.ArenaAllocator.init(allocator);
    defer source_arena.deinit();
    const source = try configuredBattle(session, source_arena.allocator());
    var rsp = try protocol.client.business_battle.collegeResponse(allocator, req.id, source);
    defer rsp.deinit();
    try session.send(CmdID.CmdStartBattleCollegeScRsp, rsp);
    session.ordinary_battle = .{ .active = true };
    session.scene_monsters.clearPending();
}
fn sceneStage(session: *const Session, rsp: protocol.client.scene_cast_skill.SceneCastSkillScRsp) !*const ConfigManager.StageConfig.Stage {
    const Runtime = @import("../SceneBattleConfig.zig");
    const runtime = if (session.game_config_cache.scene_battle_config) |*value| value else return error.MissingSceneBattleConfig;
    var stage_id: ?u32 = null;
    for (rsp.monster_battle_info.items) |hit| {
        if (hit.monster_battle_type != .DOLGJFJBLNI) continue;
        const monster = try Runtime.findMonster(session.game_config_cache.res_config, session.scene_state.plane_id, session.scene_state.entry_id, hit.target_monster_entity_id);
        const selected = try runtime.stageFor(monster.eventId, session.world_level);
        if (stage_id) |existing| {
            if (existing != selected) return error.UnsupportedLinkedSceneBattle;
        }
        stage_id = selected;
    }
    return stageById(session, stage_id orelse return error.MissingSceneMonsterTarget);
}
fn stageById(session: *const Session, stage_id: u32) !*const ConfigManager.StageConfig.Stage {
    for (session.game_config_cache.stage_config.stage_config.items) |*stage| {
        if (stage.stage_id != stage_id) continue;
        if (stage.level == 0 or stage.monster_list.items.len == 0) return error.EmptySceneBattleStage;
        for (stage.monster_list.items) |wave| {
            if (wave.items.len == 0) return error.EmptySceneBattleStage;
            for (wave.items) |id| if (id == 0) return error.EmptySceneBattleStage;
        }
        return stage;
    }
    return error.UnknownSceneBattleStage;
}

pub fn onSceneCastSkill(session: *Session, packet: *const Packet, allocator: Allocator) !void {
    const wire = protocol.client.scene_cast_skill;
    var request_arena = std.heap.ArenaAllocator.init(allocator);
    defer request_arena.deinit();
    const req = try packet.getProto(wire.SceneCastSkillCsReq, request_arena.allocator());
    defer req.deinit();
    const is_challenge = Logic.Challenge().ChallengeMode();
    var rsp = try wire.prepareResponse(allocator, req, is_challenge, &Data.IgnoreBattle, &Data.SkipBattle);
    defer rsp.deinit();
    const starts_battle = wire.requiresBattle(rsp);
    var committed_stage: ?u32 = null;
    var committed_attacker: u32 = 0;
    var pending: ?@import("../SceneMonsterState.zig").Battle = null;
    defer if (pending) |*value| value.deinit();
    if (starts_battle) {
        var source_arena = std.heap.ArenaAllocator.init(allocator);
        defer source_arena.deinit();
        if (is_challenge) {
            var manager = BattleManager.ChallegeStageManager.init(source_arena.allocator(), &ConfigManager.global_game_config_cache);
            rsp.battle_info = try protocol.client.cur_battle.copy(allocator, try manager.createChallegeStage());
        } else {
            var manager = BattleManager.BattleManager.init(source_arena.allocator());
            manager.selection = try selection(session);
            manager.world_level = session.world_level;
            manager.stage = try sceneStage(session, rsp);
            manager.runtime = &session.game_config_cache.scene_battle_config.?;
            manager.attacker_entity_id = if (req.attacked_by_entity_id >= 100000 and req.attacked_by_entity_id < 1000000) req.attacked_by_entity_id else 0;
            committed_stage = manager.stage.?.stage_id;
            committed_attacker = manager.attacker_entity_id;
            rsp.battle_info = try protocol.client.cur_battle.copy(allocator, try manager.createBattle());
        }
    }
    if (starts_battle and !is_challenge) {
        if (session.scene_monsters.next_battle_id == 0) return error.SceneBattleIdExhausted;
        rsp.battle_info.?.battle_id = session.scene_monsters.next_battle_id;
        pending = try session.scene_monsters.capture(session.allocator, session.scene_state, session.game_config_cache.res_config, rsp);
    }
    try session.send(CmdID.CmdSceneCastSkillScRsp, rsp);
    if (starts_battle and !is_challenge) {
        session.scene_monsters.commitBattle(pending.?);
        pending = null;
        session.ordinary_battle = .{ .active = true, .stage_id = committed_stage, .attacker_entity_id = committed_attacker };
    }
}

pub fn onGetCurBattleInfo(session: *Session, _: *const Packet, allocator: Allocator) !void {
    const current_battle = protocol.client.cur_battle;
    var rsp = current_battle.GetCurBattleInfoScRsp.init(allocator);
    defer rsp.deinit();
    if (session.grid_fight_state.battle) |saved| {
        if (session.grid_fight_state.hasLiveBattle()) rsp.battle_info = try current_battle.SceneBattleInfo.decode(saved.payload, allocator);
        try session.send(CmdID.CmdGetCurBattleInfoScRsp, rsp);
        return;
    }
    switch (current_battle.selectMode(Logic.Challenge().ChallengeMode(), session.ordinary_battle.active)) {
        .none => rsp.battle_info = current_battle.SceneBattleInfo.init(allocator),
        .ordinary => {
            var arena = std.heap.ArenaAllocator.init(allocator);
            defer arena.deinit();
            var manager = BattleManager.BattleManager.init(arena.allocator());
            manager.selection = try selection(session);
            manager.world_level = session.world_level;
            if (session.ordinary_battle.stage_id) |stage_id| {
                manager.stage = try stageById(session, stage_id);
                manager.runtime = if (session.game_config_cache.scene_battle_config) |*value| value else return error.MissingSceneBattleConfig;
                manager.attacker_entity_id = session.ordinary_battle.attacker_entity_id;
            }
            rsp.battle_info = try current_battle.copy(allocator, try manager.createBattle());
            if (session.scene_monsters.pending) |pending| rsp.battle_info.?.battle_id = pending.battle_id;
        },
        .challenge => {
            var arena = std.heap.ArenaAllocator.init(allocator);
            defer arena.deinit();
            var manager = BattleManager.ChallegeStageManager.init(arena.allocator(), &ConfigManager.global_game_config_cache);
            rsp.battle_info = try current_battle.copy(allocator, try manager.createChallegeStage());
        },
    }
    try session.send(CmdID.CmdGetCurBattleInfoScRsp, rsp);
}

pub fn onPVEBattleResult(session: *Session, packet: *const Packet, allocator: Allocator) !void {
    const wire = protocol.client.pve_battle_result;
    // Capture partial nested decoder allocations on malformed/allocation-failed requests.
    var request_arena = std.heap.ArenaAllocator.init(allocator);
    defer request_arena.deinit();
    const req = try packet.getProto(wire.PVEBattleResultCsReq, request_arena.allocator());
    defer req.deinit();
    var rsp = wire.PVEBattleResultScRsp.init(allocator);
    defer rsp.deinit();
    // Preserve the existing simulator echo policy using the current identifiers.
    rsp.EEBKDMBJHEC = req.battle_id;
    rsp.HJEGLCJEOKC = req.stage_id;
    rsp.end_status = req.end_status;
    if (session.grid_fight_state.battle) |saved| {
        const state = &session.grid_fight_state;
        const matches = saved.battle_id == req.battle_id and saved.stage_id == req.stage_id;
        if (!matches) rsp.retcode = @intFromEnum(protocol.Retcode.RET_GRID_FIGHT_PARAM_NOT_MATCH);
        if (!matches) {
            try session.send(CmdID.CmdPVEBattleResultScRsp, rsp);
            return;
        }
        if (saved.result) |ended| {
            rsp.end_status = @enumFromInt(ended);
            const config = &session.game_config_cache.grid_fight_config.?;
            var replay = try @import("../GridFightBattleResult.zig").replay(allocator, state, config);
            defer replay.deinit();
            if (req.stt) |stt| if (stt.BBJPDFKAJEB) |uploaded| {
                try @import("../GridFightBattleResult.zig").supplementReplayStatistics(allocator, state, uploaded, &replay);
            };
            const encoded = try replay.encode(allocator);
            defer allocator.free(encoded);
            try state.cacheBattleResultNotice(encoded);
            var updates = protocol.client.grid_fight.SyncUpdateResultScNotify.init(allocator);
            defer updates.deinit();
            try updates.sources.append(protocol.client.grid_fight.UpdateSource.init(allocator));
            const source = &updates.sources.items[0];
            source.source_kind = @enumFromInt(18);
            try source.source_args.appendSlice(&.{ replay.chapter_id, replay.section_id });
            const current = &state.active.?;
            try source.updates.append(.{ .payload = .{ .gold_total = current.gold } });
            try source.updates.append(.{ .payload = .{ .health = .{ .hp = current.hp, .max_hp = current.initial.player.max_hp } } });
            try source.updates.append(.{ .payload = .{ .experience = .{ .exp = current.exp, .level = current.level, .level_limit = current.initial.player.level_limit } } });
            try state.publishPopulation(source);
            try @import("../GridFightTraitBonusState.zig").appendRecoveryUpdates(allocator, current.trait_bonus_counters.items, &config.battle_traits.?, source);
            for (current.global_values.items) |entry| try @import("../GridFightGlobalValues.zig").appendUpdate(source, entry.key, entry.value);
            const advanced = try state.advanceCompletedBattle(allocator, config.*, &updates);
            try session.send(CmdID.CmdGridFightEndBattleStageNotify, replay);
            try @import("grid_fight.zig").sendUpdate(session, allocator, &updates);
            try session.send(CmdID.CmdPVEBattleResultScRsp, rsp);
            if (advanced == .route_complete) if (try state.settleGame(allocator, config.*, 3)) |settled| {
                defer settled.deinit();
                try @import("grid_fight.zig").sendSettlement(session, settled);
            };
            log.info("GridFight completed battle receipt replayed: battle={d} stage={d}; rewards unchanged", .{ req.battle_id, req.stage_id });
            return;
        }
        if (req.stt == null or req.stt.?.BBJPDFKAJEB == null) {
            rsp.retcode = @intFromEnum(protocol.Retcode.RET_GRID_FIGHT_PARAM_NOT_MATCH);
            try session.send(CmdID.CmdPVEBattleResultScRsp, rsp);
            log.warn("GridFight result battle={d} stage={d} has no stt.GridFight#43; settlement not applied", .{ req.battle_id, req.stage_id });
            return;
        }
        var previous = try state.snapshotActive();
        defer @import("../GridFightState.zig").discardActive(&previous);
        errdefer if (previous != null) state.restoreActive(&previous);
        const config = &session.game_config_cache.grid_fight_config.?;
        const outcome = @import("../GridFightBattleResult.zig");
        const substitute_uid = try outcome.perfectSubstitute(allocator, state, config, req);
        var effective_request = req;
        if (substitute_uid != null) {
            effective_request.end_status = @enumFromInt(1);
            effective_request.stt.?.BBJPDFKAJEB.?.JIDPMKCLNJJ = 100;
            effective_request.stt.?.BBJPDFKAJEB.?.CCENLJNFIAH = 0;
        }
        const result = try outcome.apply(allocator, state, config, effective_request);
        defer result.deinit();
        const current = state.active.?;
        const updates = protocol.client.grid_fight;
        var notify = updates.SyncUpdateResultScNotify.init(allocator);
        defer notify.deinit();
        try notify.sources.append(updates.UpdateSource.init(allocator));
        const source = &notify.sources.items[0];
        // BattleEnd must reach BattleResultBonusSummarizer, not the neutral
        // state-only collector. Its context is the completed chapter/section.
        source.source_kind = @enumFromInt(18);
        try source.source_args.appendSlice(&.{ result.chapter_id, result.section_id });
        try source.updates.append(.{ .payload = .{ .gold_total = current.gold } });
        try source.updates.append(.{ .payload = .{ .health = .{ .hp = current.hp, .max_hp = current.initial.player.max_hp } } });
        try source.updates.append(.{ .payload = .{ .experience = .{
            .exp = current.exp,
            .level = current.level,
            .level_limit = current.initial.player.level_limit,
        } } });
        try state.publishPopulation(source);
        if (current.level != previous.?.level) try source.updates.append(.{ .payload = .{ .shop = try state.makeShopUpdate(allocator) } });
        if (@intFromEnum(req.end_status) == 1 or @intFromEnum(req.end_status) == 2) {
            try @import("../GridFightTraitBonusState.zig").appendSettledUpdates(allocator, current.trait_bonus_counters.items, previous.?.trait_bonus_counters.items, &config.battle_traits.?, req.stt.?.BBJPDFKAJEB.?.BNJGANLOAFP.items, source, false);
            try @import("../GridFightGlobalValues.zig").appendChanges(source, previous.?.global_values.items, current.global_values.items);
        }
        if (substitute_uid) |uid| try outcome.consumePerfectSubstitute(allocator, state, config.*, uid, previous.?.equipment.items, &notify);
        const won = @intFromEnum(effective_request.end_status) == 1;
        if (won) try state.grantEncounterReward(source);
        var effects_applied: usize = 0;
        const history_count = state.damage_history.entries.items.len;
        errdefer state.damage_history.truncate(session.allocator, history_count);
        if (won or @intFromEnum(req.end_status) == 2) {
            effects_applied = state.applyBattleEffects(allocator, config.*, won, result.progress_percent, &notify) catch |err| {
                state.restoreActive(&previous);
                rsp.retcode = @intFromEnum(protocol.Retcode.RET_FAIL);
                try session.send(CmdID.CmdPVEBattleResultScRsp, rsp);
                log.warn("GridFight battle effects not applied: battle={d} stage={d}: {s}", .{ req.battle_id, req.stage_id, @errorName(err) });
                return;
            };
            effects_applied += try @import("../GridFightBattleResult.zig").applyStatisticsRewards(allocator, state, config.*, &result, req.stt.?, &notify);
            effects_applied += try @import("../GridFightNpc.zig").onBattleEnd(state, allocator, config.*, won, &result, &notify);
            effects_applied += try @import("../GridFightTraitRewards.zig").applyCompleted(allocator, state, config.*, previous.?.trait_bonus_counters.items, &notify);
            effects_applied += try @import("../GridFightBattleResult.zig").applyMonsterDrops(allocator, state, config.*, req.stt.?.BBJPDFKAJEB.?, &notify);
            try state.damage_history.capture(session.allocator, req.battle_id, &result);
        }
        const result_bytes = try result.encode(allocator);
        defer allocator.free(result_bytes);
        try state.cacheBattleResultNotice(result_bytes);
        try state.recordBattleResult(req.battle_id, req.stage_id, @intFromEnum(effective_request.end_status));
        errdefer {
            state.battle.?.result = null;
            state.battle.?.node_advanced = false;
        }
        const advanced = try state.advanceCompletedBattle(allocator, config.*, &notify);
        // Install the result before its bonus collector and before releasing
        // the ordinary battle-result response continuation.
        try session.send(CmdID.CmdGridFightEndBattleStageNotify, result);
        try @import("grid_fight.zig").sendUpdate(session, allocator, &notify);
        try session.send(CmdID.CmdPVEBattleResultScRsp, rsp);
        if (current.hp == 0 or advanced == .route_complete) {
            if (try state.settleGame(allocator, config.*, if (current.hp == 0) 2 else 3)) |settled| {
                defer settled.deinit();
                try @import("grid_fight.zig").sendSettlement(session, settled);
            }
        }
        log.info("GridFight battle finished: battle={d} stage={d} progress={d}% HP={d}->{d} level={d}->{d} EXP={d} basic_gold={d} interest={d} streak={d}->{d} streak_gold={d} effect_groups={d}", .{
            req.battle_id,              req.stage_id,          result.progress_percent, previous.?.hp,     current.hp,
            previous.?.level,           current.level,         current.exp,             result.coin_basic, result.coin_interest,
            result.last_keep_win_times, result.keep_win_times, result.coin_keep_win,    effects_applied,
        });
        return;
    }

    var removal: ?protocol.client.scene_cleanup.SceneGroupRefreshScNotify = null;
    defer if (removal) |*value| value.deinit();
    var defeated_count: usize = 0;
    if (!Logic.Challenge().ChallengeMode()) {
        if (session.scene_monsters.pending) |pending| {
            if (pending.battle_id != req.battle_id or pending.stage_id != req.stage_id) return error.StaleSceneBattleResult;
            const target = pending.targets.items[0];
            const same_scene = target.plane_id == session.scene_state.plane_id and target.floor_id == session.scene_state.scene_identifier.floor_id and target.entry_id == session.scene_state.entry_id;
            // Same-version live winning result has end_status=1; losing/quitting keeps monsters.
            if (@intFromEnum(req.end_status) == 1 and same_scene) {
                try session.scene_monsters.prepareVictory(session.allocator);
                removal = try protocol.client.scene_cleanup.removal(allocator, pending.targets.items);
                defeated_count = pending.targets.items.len;
            }
        }
    }
    try session.send(CmdID.CmdPVEBattleResultScRsp, rsp);
    if (removal) |notify| {
        try session.send(CmdID.CmdSceneGroupRefreshScNotify, notify);
        session.scene_monsters.commitVictory();
        log.info("scene battle {d} stage={d}: removed {d} monster entities", .{ req.battle_id, req.stage_id, defeated_count });
    }
    session.ordinary_battle = .{};
    session.scene_monsters.clearPending();
}

pub fn onSceneCastSkillCostMp(session: *Session, packet: *const Packet, allocator: Allocator) !void {
    const req = try packet.getProto(protocol.client.business_actions.SceneCastSkillCostMpCsReq, allocator);
    defer req.deinit();
    try session.send(CmdID.CmdSceneCastSkillCostMpScRsp, protocol.client.business_actions.SceneCastSkillCostMpScRsp{
        .retcode = 0,
        .cast_entity_id = req.cast_entity_id,
    });
}

pub fn onSyncClientResVersion(session: *Session, packet: *const Packet, allocator: Allocator) !void {
    const req = try packet.getProto(protocol.client.SyncClientResVersionCsReq, allocator);
    defer req.deinit();
    try session.send(CmdID.CmdSyncClientResVersionScRsp, protocol.client.SyncClientResVersionScRsp{
        .retcode = 0,
        .client_res_version = req.client_res_version,
    });
}
