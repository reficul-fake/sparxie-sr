const std = @import("std");
const protocol = @import("protocol");
const wire = protocol.client.grid_fight;
const Session = @import("../Session.zig");
const GridFightState = @import("../GridFightState.zig");
const Preparation = @import("../GridFightPreparationSync.zig");
const Actions = @import("../GridFightActions.zig");
const Packet = @import("../Packet.zig");
const log = std.log.scoped(.grid_fight);

pub fn sendUpdate(session: *Session, a: std.mem.Allocator, notify: *wire.SyncUpdateResultScNotify) !void {
    try Preparation.synchronize(&session.grid_fight_state, a, session.game_config_cache.grid_fight_config.?, notify);
    try session.send(.CmdGridFightSyncUpdateResultScNotify, notify.*);
}

pub fn onSetMonsterHpRatio(session: *Session, packet: *const Packet, a: std.mem.Allocator) !void {
    const Messages = protocol.client.grid_fight_enhance;
    const input = try packet.getProto(Messages.SetMonsterHpRatioCsReq, a);
    const state = &session.grid_fight_state;
    var previous = try state.snapshotActive();
    defer GridFightState.discardActive(&previous);
    errdefer if (previous != null) state.restoreActive(&previous);
    var notify = wire.SyncUpdateResultScNotify.init(a);
    defer notify.deinit();
    try notify.sources.append(wire.UpdateSource.init(a));
    @import("../GridFightEnhance.zig").applyControl(state, a, session.game_config_cache.grid_fight_config.?, input, &notify.sources.items[0]) catch |err| {
        if (err != error.InvalidGridFightChoice) return err;
        state.restoreActive(&previous);
        try session.send(.CmdGridFightSetMonsterHpRatioScRsp, Messages.SetMonsterHpRatioScRsp{
            .retcode = @intFromEnum(protocol.Retcode.RET_GRID_FIGHT_PARAM_NOT_MATCH),
        });
        return;
    };
    try session.send(.CmdGridFightSetMonsterHpRatioScRsp, Messages.SetMonsterHpRatioScRsp{});
    try sendUpdate(session, a, &notify);
}

//Timer delivery shares the ordinary session serialization, update protocol,
//rollback and save ownership. Allocate only when an effect is actually due.
pub fn onTick(session: *Session, now_ms: i64) !void {
    const state = &session.grid_fight_state;
    const current = if (state.active) |*value| value else return;
    const TimedShop = @import("../GridFightTimedShop.zig");
    const EquipmentEffects = @import("../GridFightEquipmentEffects.zig");
    const shop_due = TimedShop.due(current, now_ms);
    const bags_due = session.grid_fight_income_active and EquipmentEffects.goldBagsDue(current, now_ms);
    const gemi_due = session.grid_fight_income_active and !state.hasLiveBattle() and @import("../GridFightNpc.zig").coinGemiDue(current, now_ms);
    if (!shop_due and !bags_due and !gemi_due) return;
    const config = session.game_config_cache.grid_fight_config orelse return error.MissingGridFightConfig;
    // Preparation effects may retain frozen reward lists in Active. Use the
    //session allocator, as ordinary requests do, rather than a tick-local arena.
    const a = session.allocator;
    var previous = try state.snapshotActive();
    defer GridFightState.discardActive(&previous);
    errdefer if (previous != null) state.restoreActive(&previous);
    var notify = wire.SyncUpdateResultScNotify.init(a);
    defer notify.deinit();
    if (shop_due) try TimedShop.update(state, a, config, now_ms, &notify);
    if (bags_due) try EquipmentEffects.tickGoldBags(state, a, now_ms, &notify);
    if (gemi_due) try @import("../GridFightNpc.zig").tickCoinGemi(state, a, now_ms, &notify);
    if (notify.sources.items.len != 0) {
        if (shop_due and !state.hasLiveBattle() and !current.settlement_pending) try Preparation.synchronize(state, a, config, &notify);
        try session.send(.CmdGridFightSyncUpdateResultScNotify, notify);
    }
    session.saveGridFight() catch |err| log.warn("timed effect save failed: {}", .{err});
}

fn activateTimedIncome(session: *Session) void {
    if (session.grid_fight_income_active) return;
    if (session.grid_fight_state.active) |*current| {
        const now_ms = std.time.milliTimestamp();
        @import("../GridFightEquipmentEffects.zig").resetGoldBagClocks(current, now_ms);
        @import("../GridFightNpc.zig").resetCoinGemiClock(current, now_ms);
        session.grid_fight_income_active = true;
    }
}

// Install the preparation UI adapter through the existing downloaded-Lua path.
// Re-entering/reconnecting replaces its previous wrappers; no probe is required.
fn installClientEffects(session: *Session, a: std.mem.Allocator) !void {
    const client_lua = @import("../ClientLua.zig");
    try client_lua.send(session, @embedFile("sell_equipment_return"));
    var directory = try std.fs.cwd().openDir("Lua", .{});
    defer directory.close();
    _ = try client_lua.sendFile(session, directory, "grid_fight_opening.lua", a);
    _ = try client_lua.sendFile(session, directory, "grid_fight_battle_compat.lua", a);
    _ = try client_lua.sendFile(session, directory, "grid_fight_mapping.lua", a);
}

pub fn onStart(session: *Session, packet: *const Packet, a: std.mem.Allocator) !void {
    const request = try packet.getProto(wire.StartGameCsReq, a);
    defer request.deinit();
    const config = session.game_config_cache.grid_fight_config orelse return error.MissingGridFightConfig;
    try session.grid_fight_state.start(session.allocator, config, request);
    try installClientEffects(session, a);
    var reply = wire.StartGameScRsp{ .active_session = try session.grid_fight_state.makeInfo(a, config.activity_module_id) };
    defer reply.deinit();
    try session.send(.CmdGridFightStartGamePlayScRsp, reply);
    session.grid_fight_income_active = false;
    activateTimedIncome(session);
    const current = session.grid_fight_state.active.?;
    log.info("started session={d} season={d} division={d} OC={} route={d} camps={any} orbs={d} all_colors={} affixes={any}", .{
        current.session_uid, current.season_id, current.division_id, current.is_over_charge_mode, current.initial.node.route_id, [_]u32{ current.initial.node.chapter_camps[0].camp_id, current.initial.node.chapter_camps[1].camp_id, current.initial.node.chapter_camps[2].camp_id }, current.orbs.items.len, current.initial.orb.all_colors, current.affix_plan.ids[0..current.affix_plan.count],
    });
}

pub fn onResume(session: *Session, packet: *const Packet, a: std.mem.Allocator) !void {
    const request = try packet.getProto(wire.ResumeGameCsReq, a);
    defer request.deinit();
    try session.grid_fight_state.resumeGame(request.session_uid);
    try installClientEffects(session, a);
    try session.send(.CmdGridFightResumeGamePlayScRsp, wire.ResumeGameScRsp{});
    session.grid_fight_income_active = false;
    activateTimedIncome(session);
    log.info("resumed session={d}", .{request.session_uid});
}

pub fn onGetFormations(session: *Session, _: *const Packet, a: std.mem.Allocator) !void {
    var reply = wire.GetGameFormationsScRsp.init(a);
    defer reply.deinit();
    reply.applied_formation_slot = session.grid_fight_formations.applied_slot;
    for (session.grid_fight_formations.slots) |entry| {
        if (entry) |saved| try reply.presets.append(savedFormation(saved));
    }
    try session.send(.CmdGridFightGetGameFormationsScRsp, reply);
}

pub fn onGetData(session: *Session) !void {
    // Full snapshots include regenerated/retained temporary items; do not send
    // an incremental update before the client has received its session.
    var temporary = wire.SyncUpdateResultScNotify.init(session.allocator);
    defer temporary.deinit();
    const config = session.game_config_cache.grid_fight_config orelse return error.MissingGridFightConfig;
    try Preparation.synchronizeEquipment(&session.grid_fight_state, session.allocator, config, &temporary);
    var reply = protocol.client.login_initialization.GridFightGetDataScRsp{
        .OKBMHHFOEMO = .{ .CPNGELFIPEE = .{}, .EINIOEIIGOJ = .{
            .GJJDLFJNHFJ = .{},
            .season_id = config.season_id,
            .sub_season_id = config.sub_season_id,
            .division_id = config.division_id,
        } },
        .active_session = try session.grid_fight_state.makeInfo(session.allocator, config.activity_module_id),
    };
    defer reply.deinit();
    // Default-max talent policy is derived from the tables on every query,
    // including a reconnect with an older local save.
    reply.OKBMHHFOEMO.?.CPNGELFIPEE.?.INAGEMADPEB = protocol.client.login_initialization.GridFightTalentTree.init(session.allocator);
    reply.OKBMHHFOEMO.?.EINIOEIIGOJ.?.INAGEMADPEB = protocol.client.login_initialization.GridFightTalentTree.init(session.allocator);
    if (config.catalog) |catalog| {
        reply.OKBMHHFOEMO.?.EINIOEIIGOJ.?.handbook = try catalog.makeHandbook(session.allocator);
        try reply.OKBMHHFOEMO.?.CPNGELFIPEE.?.INAGEMADPEB.?.unlocked_ids.appendSlice(catalog.permanent_talents.items);
        try reply.OKBMHHFOEMO.?.EINIOEIIGOJ.?.INAGEMADPEB.?.unlocked_ids.appendSlice(catalog.season_talents.items);
    }
    // Snapshot repair can create or rebind temporary items. Persist the same
    // inventory we publish so a reconnect without another action keeps it.
    if (temporary.sources.items.len != 0) try session.saveGridFight();
    // The handbook enumerates client equipment rows even outside a run.
    if (config.catalog != null) try @import("../ClientLua.zig").send(session, @embedFile("grid_fight_handbook"));
    if (session.grid_fight_state.active != null) try installClientEffects(session, session.allocator);
    try session.send(.CmdGridFightGetDataScRsp, reply);
    activateTimedIncome(session);
    if (session.grid_fight_state.active) |current| {
        if (current.settlement_pending) {
            var pending = try session.grid_fight_state.settlementReply(session.allocator, config);
            defer if (pending) |*value| value.deinit();
            if (pending) |value| try sendSettlement(session, value);
        }
    }
    if (session.grid_fight_state.active) |current| {
        log.debug("query session={d} gold={d} HP={d}", .{ current.session_uid, current.gold, current.hp });
    } else log.info("initialization season={d}/{d} division={d}", .{ config.season_id, config.sub_season_id, config.division_id });
}

fn resetClientEffects(session: *Session) !void {
    try @import("../ClientLua.zig").send(session,
        \\local opening=rawget(_G,"HSR_GridFightOpening");if opening and opening.reset then opening.reset("leave")end
        \\local sale=rawget(_G,"HSR_SellEquipmentReturn");if sale and sale.reset then sale.reset()end
        \\local compat=rawget(_G,"HSR_GridFightBattleCompat");if compat then compat.stop()end
        \\local mapping=rawget(_G,"HSR_GridFightMapping");if mapping then mapping.stop()end
    );
}

pub fn sendSettlement(session: *Session, notify: wire.SettleNotify) !void {
    if (notify.record) |record| {
        const reason = @intFromEnum(record.reason);
        // Manual quit and defeat animate RankTextLose. Grades above C select
        // RankTextWin independently, so only this mismatch needs a UI fix.
        if ((reason == 1 or reason == 2) and record.rank_type != 0) {
            try @import("../ClientLua.zig").send(session, @embedFile("grid_fight_settle_rank"));
        }
    }
    try session.send(.CmdGridFightSettleNotify, notify);
}

pub fn onQuitSettle(session: *Session, _: *const Packet, a: std.mem.Allocator) !void {
    const config = session.game_config_cache.grid_fight_config orelse return error.MissingGridFightConfig;
    const run_uid = if (session.grid_fight_state.active) |current| current.session_uid else 0;
    var settlement = try session.grid_fight_state.settleGame(a, config, 1);
    defer if (settlement) |*notify| notify.deinit();
    try session.send(.CmdGridFightQuitSettleScRsp, wire.QuitSettleScRsp{});
    if (settlement) |notify| try sendSettlement(session, notify);
    // Abandon-and-settle ends this run here; it does not require another leave
    // packet before a fresh start/query sees an empty active session.
    _ = session.grid_fight_state.leaveGame();
    session.grid_fight_income_active = false;
    try resetClientEffects(session);
    log.info("abandoned and settled: session={d}; run and timed income cleared", .{run_uid});
}

pub fn onQuitLeaveGame(session: *Session, _: *const Packet, _: std.mem.Allocator) !void {
    try session.send(.CmdGridFightQuitLeaveGamePlayScRsp, wire.QuitLeaveGameScRsp{});
    const completed = session.grid_fight_state.leaveGame();
    session.grid_fight_income_active = false;
    try resetClientEffects(session);
    log.info("left game: cleared_pending={} resumable={}", .{ completed, session.grid_fight_state.active != null });
}

pub fn onHandlePendingAction(session: *Session, packet: *const Packet, a: std.mem.Allocator) !void {
    const request = try packet.getProto(wire.HandlePendingActionCsReq, a);
    defer request.deinit();
    const state = &session.grid_fight_state;
    var previous = try state.snapshotActive();
    defer GridFightState.discardActive(&previous);
    const changes_plan = request.get_payload(.select_portal) != null or request.get_payload(.return_preparation) != null or request.get_payload(.round_begin) != null or request.get_payload(.select_supply) != null;
    var previous_rounds: ?std.ArrayList([3]u32) = if (changes_plan) try state.snapshotAugmentRounds() else null;
    defer if (previous_rounds) |*rounds| rounds.deinit();
    handlePendingAction(session, request, a) catch |err| {
        state.restoreActive(&previous);
        if (changes_plan) state.restoreAugmentRounds(&previous_rounds);
        try session.send(.CmdGridFightHandlePendingActionScRsp, wire.HandlePendingActionScRsp{
            .action_id = request.action_id,
            .retcode = try gameplayRetcode(err),
        });
        log.info("action {d} not applied: {s}", .{ request.action_id, @errorName(err) });
    };
}

fn handlePendingAction(session: *Session, request: wire.HandlePendingActionCsReq, a: std.mem.Allocator) !void {
    const state = &session.grid_fight_state;
    const config = session.game_config_cache.grid_fight_config orelse return error.MissingGridFightConfig;
    var notify = wire.SyncUpdateResultScNotify.init(a);
    defer notify.deinit();
    const result = try Actions.apply(state, a, config, request, &notify);
    try session.send(.CmdGridFightHandlePendingActionScRsp, wire.HandlePendingActionScRsp{
        .action_id = request.action_id,
        .retcode = result.retcode,
    });
    if (!result.publish_update) return;
    try sendUpdate(session, a, &notify);
    if (result.effect_groups) |applied| {
        log.info("action completed: id={d} effect_groups={d} preparation_ready={}", .{ request.action_id, applied, state.active.?.preparation_ready });
    }
    if (result.settlement_reason) |reason| {
        if (try state.settleGame(a, config, reason)) |message| {
            var settled = message;
            defer settled.deinit();
            try sendSettlement(session, settled);
        }
    }
}

pub fn onGetOrb(session: *Session, packet: *const Packet, a: std.mem.Allocator) !void {
    const request = try packet.getProto(wire.GetOrbCsReq, a);
    defer request.deinit();
    const state = &session.grid_fight_state;
    var previous = try state.snapshotActive();
    defer GridFightState.discardActive(&previous);
    errdefer if (previous != null) state.restoreActive(&previous);
    var notify = wire.SyncUpdateResultScNotify.init(a);
    defer notify.deinit();
    for (request.orb_uids.items) |uid| {
        const update_count = (@import("../GridFightOrbContracts.zig").collect(state, a, session.game_config_cache.grid_fight_config.?, uid, &notify) catch |err| {
            state.restoreActive(&previous);
            try session.send(.CmdGridFightGetOrbScRsp, wire.GetOrbScRsp{ .retcode = try gameplayRetcode(err) });
            return;
        }) orelse continue;
        log.info("orb collected: uid={d} updates={d}", .{ uid, update_count });
    }
    _ = try state.applyEffects(a, session.game_config_cache.grid_fight_config.?, .level_reached, null, &notify);
    try session.send(.CmdGridFightGetOrbScRsp, wire.GetOrbScRsp{});
    if (notify.sources.items.len != 0) try sendUpdate(session, a, &notify);
}

pub fn onUseForge(session: *Session, packet: *const Packet, a: std.mem.Allocator) !void {
    const request = try packet.getProto(wire.UseForgeCsReq, a);
    defer request.deinit();
    const state = &session.grid_fight_state;
    const config = session.game_config_cache.grid_fight_config orelse return error.MissingGridFightConfig;
    var previous = try state.snapshotActive();
    defer GridFightState.discardActive(&previous);
    errdefer if (previous != null) state.restoreActive(&previous);
    const equipment = state.useForge(request) catch |err| {
        try session.send(.CmdGridFightUseForgeScRsp, wire.UseForgeScRsp{ .retcode = try gameplayRetcode(err) });
        return;
    };
    var notify = wire.SyncUpdateResultScNotify.init(a);
    defer notify.deinit();
    try notify.sources.append(wire.UpdateSource.init(a));
    const source = &notify.sources.items[0];
    const source_forge_id: ?u32 = for (previous.?.forges[0..previous.?.forge_count]) |box| {
        if (box.uid == request.forge_uid) break box.forge_id;
    } else null;
    try state.publishEquipmentResult(a, config, equipment, source, source_forge_id);
    try source.updates.append(.{ .payload = .{ .remove_forge_uid = request.forge_uid } });
    try session.send(.CmdGridFightUseForgeScRsp, wire.UseForgeScRsp{});
    try sendUpdate(session, a, &notify);
    log.info("equipment box used: forge={d} option={d} equipment={d}", .{ request.forge_uid, request.selection_index, equipment.item_id });
}

pub fn onEquipDress(session: *Session, packet: *const Packet, a: std.mem.Allocator) !void {
    const request = try packet.getProto(wire.EquipDressCsReq, a);
    defer request.deinit();
    var previous = try session.grid_fight_state.snapshotActive();
    defer GridFightState.discardActive(&previous);
    errdefer if (previous != null) session.grid_fight_state.restoreActive(&previous);
    var fusion = wire.SyncUpdateResultScNotify.init(a);
    defer fusion.deinit();
    try fusion.sources.append(wire.UpdateSource.init(a));
    const fused = @import("../GridFightEquipmentEffects.zig").fuseDress(&session.grid_fight_state, a, request, &fusion.sources.items[0]) catch |err| {
        session.grid_fight_state.restoreActive(&previous);
        try session.send(.CmdGridFightEquipDressScRsp, wire.EquipDressScRsp{ .retcode = try gameplayRetcode(err) });
        return;
    };
    if (fused) {
        try session.send(.CmdGridFightEquipDressScRsp, wire.EquipDressScRsp{});
        try sendUpdate(session, a, &fusion);
        return;
    }
    const changed = session.grid_fight_state.dressEquipment(request) catch |err| {
        try session.send(.CmdGridFightEquipDressScRsp, wire.EquipDressScRsp{ .retcode = try gameplayRetcode(err) });
        return;
    };
    try session.send(.CmdGridFightEquipDressScRsp, wire.EquipDressScRsp{});
    var notify = wire.SyncUpdateResultScNotify.init(a);
    defer notify.deinit();
    try notify.sources.append(wire.UpdateSource.init(a));
    const source = &notify.sources.items[0];
    try source.updates.ensureTotalCapacity(2);
    if (changed.old_role) |old| source.updates.appendAssumeCapacity(.{ .payload = .{ .update_role = try session.grid_fight_state.makeRole(a, old) } });
    source.updates.appendAssumeCapacity(.{ .payload = .{ .update_role = try session.grid_fight_state.makeRole(a, changed.new_role) } });
    try sendUpdate(session, a, &notify);
    log.info("equipment dressed: equipment={d} role={d}", .{ request.equipment_uid, request.role_uid });
}

pub fn onUpdatePos(session: *Session, packet: *const Packet, a: std.mem.Allocator) !void {
    const request = try packet.getProto(wire.UpdatePosCsReq, a);
    defer request.deinit();
    const state = &session.grid_fight_state;
    var previous = try state.snapshotActive();
    defer GridFightState.discardActive(&previous);
    errdefer if (previous != null) state.restoreActive(&previous);
    state.updatePositions(request) catch |err| {
        const retcode: u32 = switch (err) {
            error.GridFightPopulationFull => @intFromEnum(protocol.Retcode.RET_GRID_FIGHT_REGION_FULL),
            error.GridFightBenchFull => @intFromEnum(protocol.Retcode.RET_GRID_FIGHT_NO_EMPTY_POS),
            error.InvalidGridFightPosition => @intFromEnum(protocol.Retcode.RET_GRID_FIGHT_POS_NOT_VALID),
            error.GridFightPositionOccupied => @intFromEnum(protocol.Retcode.RET_GRID_FIGHT_POS_EXIST_ITEM),
            error.GridFightRoleDelayed => @intFromEnum(protocol.Retcode.RET_GRID_FIGHT_DATA_LOCKED),
            else => return err,
        };
        var rejected = wire.UpdatePosScRsp.init(a);
        defer rejected.deinit();
        rejected.retcode = retcode;
        try session.send(.CmdGridFightUpdatePosScRsp, rejected);
        return;
    };
    const current = state.active.?;
    var reply = wire.UpdatePosScRsp.init(a);
    defer reply.deinit();
    try reply.positions.appendSlice(request.positions.items);
    var notify = wire.SyncUpdateResultScNotify.init(a);
    defer notify.deinit();
    try notify.sources.append(wire.UpdateSource.init(a));
    const source = &notify.sources.items[0];
    for (request.positions.items) |position| {
        for (current.roles[0..current.role_count]) |role| {
            if (role.uid == position.uid) try source.updates.append(.{ .payload = .{ .update_role = try state.makeRole(a, role) } });
        }
        for (current.forges[0..current.forge_count]) |forge| {
            if (!forge.opened and forge.uid == position.uid) try source.updates.append(.{ .payload = .{ .update_forge = try GridFightState.makeForge(a, forge) } });
        }
        for (current.npcs[0..current.npc_count]) |npc| {
            if (npc.uid == position.uid) try source.updates.append(.{ .payload = .{ .update_npc = try @import("../GridFightNpc.zig").info(a, &current, npc) } });
        }
    }
    // Native8543 emits GridMoveSucceed3561. Let that acknowledgement reach
    // the client before the member delta refreshes the displayed grid.
    try session.send(.CmdGridFightUpdatePosScRsp, reply);
    if (source.updates.items.len != 0) try sendUpdate(session, a, &notify);
    log.debug("grid items moved: {any}", .{request.positions.items});
}

pub fn onBuyExp(session: *Session, _: *const Packet, a: std.mem.Allocator) !void {
    const config = session.game_config_cache.grid_fight_config orelse return error.MissingGridFightConfig;
    const state = &session.grid_fight_state;
    var previous = try state.snapshotActive();
    defer GridFightState.discardActive(&previous);
    errdefer if (previous != null) state.restoreActive(&previous);
    const retcode: u32 = result: {
        state.buyExp(config) catch |err| break :result switch (err) {
            error.GridFightLevelMax => @intFromEnum(protocol.Retcode.RET_GRID_FIGHT_GAMEPLAY_LEVEL_MAX),
            error.GridFightHpNotEnough => @intFromEnum(protocol.Retcode.RET_GRID_FIGHT_GLOBAL_HP_NOT_ENOUGH),
            error.GridFightCoinNotEnough => @intFromEnum(protocol.Retcode.RET_GRID_FIGHT_COIN_NOT_ENOUGH),
            else => return err,
        };
        break :result 0;
    };
    try session.send(.CmdGridFightBuyExpScRsp, wire.BuyExpScRsp{ .retcode = retcode });
    if (retcode != 0) return;
    const current = state.active.?;
    var notify = wire.SyncUpdateResultScNotify.init(a);
    defer notify.deinit();
    try notify.sources.append(wire.UpdateSource.init(a));
    const source = &notify.sources.items[0];
    try source.updates.append(.{ .payload = .{ .gold_total = current.gold } });
    try source.updates.append(.{ .payload = .{ .experience = .{
        .exp = current.exp,
        .level = current.level,
        .level_limit = current.initial.player.level_limit,
    } } });
    try state.publishPopulation(source);
    if (current.level != previous.?.level) try source.updates.append(.{ .payload = .{ .shop = try state.makeShopUpdate(a) } });
    if (current.hp != previous.?.hp) try source.updates.append(.{ .payload = .{ .health = .{ .hp = current.hp, .max_hp = current.initial.player.max_hp } } });
    try @import("../GridFightEconomyEffects.zig").onExperiencePurchase(state, a, config, &notify);
    _ = try state.applyEffects(a, config, .level_reached, null, &notify);
    try sendUpdate(session, a, &notify);
    log.info("experience bought: gold={d} level={d} exp={d} population={d}", .{ current.gold, current.level, current.exp, current.role_max_num });
}

fn gameplayRetcode(err: anyerror) !u32 {
    return switch (err) {
        error.UnsupportedGridFightOrbReward, error.MissingGridFightOrbCatalog => @intFromEnum(protocol.Retcode.RET_FAIL),
        error.MissingGridFightSession => @intFromEnum(protocol.Retcode.RET_GRID_FIGHT_NOT_IN_GAMEPLAY),
        error.InvalidGridFightChoice, error.InvalidGridFightOrb, error.InvalidGridFightGoods, error.InvalidGridFightForgeSelection => @intFromEnum(protocol.Retcode.RET_GRID_FIGHT_PARAM_NOT_MATCH),
        error.GridFightGoodsSold => @intFromEnum(protocol.Retcode.RET_GRID_FIGHT_GOODS_SOLD),
        error.GridFightShopLocked => @intFromEnum(protocol.Retcode.RET_GRID_FIGHT_SHOP_LOCKED),
        error.GridFightForgeFull => @intFromEnum(protocol.Retcode.RET_GRID_FIGHT_ADD_FORGE_FAIL),
        error.InvalidGridFightForge => @intFromEnum(protocol.Retcode.RET_GRID_FIGHT_FORGE_NOT_EXIST),
        error.GridFightBenchFull => @intFromEnum(protocol.Retcode.RET_GRID_FIGHT_NO_EMPTY_POS),
        error.GridFightCoinNotEnough => @intFromEnum(protocol.Retcode.RET_GRID_FIGHT_COIN_NOT_ENOUGH),
        error.InvalidGridFightRole => @intFromEnum(protocol.Retcode.RET_GRID_FIGHT_ROLE_NOT_EXIST),
        error.InvalidGridFightEquipment => @intFromEnum(protocol.Retcode.RET_GRID_FIGHT_EQUIP_NOT_EXIST),
        error.GridFightEquipmentAlreadyDressed => @intFromEnum(protocol.Retcode.RET_GRID_FIGHT_EQUIP_DRESS_SAME),
        error.GridFightEquipmentSlotsFull, error.GridFightEquipmentCannotDress, error.GridFightEquipmentUnique => @intFromEnum(protocol.Retcode.RET_GRID_FIGHT_EQUIP_CANNOT_DRESS),
        error.GridFightEquipmentTraitConflict, error.GridFightEquipmentTraitRequired => @intFromEnum(protocol.Retcode.RET_GRID_FIGHT_EQUIP_TRAIT_LIMIT),
        error.InvalidGridFightShopStar => @intFromEnum(protocol.Retcode.RET_GRID_FIGHT_PARAM_NOT_MATCH),
        error.InvalidGridFightCraft => @intFromEnum(protocol.Retcode.RET_GRID_FIGHT_PARAM_NOT_MATCH),
        error.GridFightCraftCostEquipped => @intFromEnum(protocol.Retcode.RET_GRID_FIGHT_CRAFT_COST_EQUIP_DRESSED),
        error.GridFightCraftRoleMismatch => @intFromEnum(protocol.Retcode.RET_GRID_FIGHT_CRAFT_EQUIP_ON_DIFF_ROLE),
        else => return err,
    };
}

pub fn onBuyGoods(session: *Session, packet: *const Packet, a: std.mem.Allocator) !void {
    const request = try packet.getProto(wire.BuyGoodsCsReq, a);
    defer request.deinit();
    const state = &session.grid_fight_state;
    var previous = try state.snapshotActive();
    defer GridFightState.discardActive(&previous);
    errdefer if (previous != null) state.restoreActive(&previous);
    var reply = wire.BuyGoodsScRsp.init(a);
    defer reply.deinit();
    // The client clears pending slots from these indices even for a failure.
    const requested_indices = request.goods_indices.items;
    try reply.goods_indices.appendSlice(requested_indices);
    if (@import("../GridFightCyrene.zig").isSpecialPurchase(state, requested_indices)) {
        var special_notify = wire.SyncUpdateResultScNotify.init(a);
        defer special_notify.deinit();
        @import("../GridFightCyrene.zig").buyGoods(state, a, session.game_config_cache.grid_fight_config.?, requested_indices, &special_notify) catch |err| {
            state.restoreActive(&previous);
            reply.retcode = try gameplayRetcode(err);
            try session.send(.CmdCBEEKLPIEMK, reply);
            return;
        };
        try session.send(.CmdCBEEKLPIEMK, reply);
        try sendUpdate(session, a, &special_notify);
        return;
    }
    const purchase = state.buyGoods(requested_indices, .player) catch |err| {
        reply.retcode = try gameplayRetcode(err);
        try session.send(.CmdCBEEKLPIEMK, reply);
        if (err == error.GridFightGoodsSold) {
            var correction = wire.SyncUpdateResultScNotify.init(a);
            defer correction.deinit();
            try @import("../GridFightRoleSync.zig").appendShopSnapshot(a, state, &correction);
            try session.send(.CmdGridFightSyncUpdateResultScNotify, correction);
        }
        return;
    };
    reply.goods_indices.clearRetainingCapacity();
    try reply.goods_indices.appendSlice(purchase.indices[0..purchase.count]);
    const config = session.game_config_cache.grid_fight_config.?;
    state.active.?.shop_weights = try config.shop.?.configuredWeights(state.active.?.level, @import("../GridFightEconomyEffects.zig").shopOptions(&state.active.?, config.activity_module_id, false));
    var notify = wire.SyncUpdateResultScNotify.init(a);
    defer notify.deinit();
    try @import("../GridFightRoleSync.zig").appendPurchase(a, state, purchase, purchase.indices[0..purchase.count], &notify);
    try @import("../GridFightEconomyEffects.zig").onPurchase(state, a, config, purchase.offers[0..purchase.count], &notify);
    _ = try state.applyEffects(a, config, .level_reached, null, &notify);
    // Shared purchase sync publishes arrivals/merges before the current
    // shelf snapshot, whose sold flags remove the bought cards without rerolls.
    try session.send(.CmdCBEEKLPIEMK, reply);
    try sendUpdate(session, a, &notify);
    if (request.EIAMPOIDJPM) log.info("shop purchase tag13=true; applied ordinary paid purchase policy", .{});
    log.info("shop purchased: indices={any} roles={d} gold={d}", .{ purchase.indices[0..purchase.count], purchase.count, state.active.?.gold });
}

pub fn onRefreshShop(session: *Session, _: *const Packet, a: std.mem.Allocator) !void {
    const config = session.game_config_cache.grid_fight_config orelse return error.MissingGridFightConfig;
    const state = &session.grid_fight_state;
    var previous = try state.snapshotActive();
    defer GridFightState.discardActive(&previous);
    errdefer if (previous != null) state.restoreActive(&previous);
    const was_paid = state.shopRefreshWasPaid();
    var notify = wire.SyncUpdateResultScNotify.init(a);
    defer notify.deinit();
    const retcode: u32 = refreshed: {
        state.refreshShop(config) catch |err| break :refreshed try gameplayRetcode(err);
        // Publish spending before bonuses so native reward collection sees the
        // actual positive delta, rather than a duplicate final coin total.
        try notify.sources.append(wire.UpdateSource.init(a));
        try notify.sources.items[0].updates.append(.{ .payload = .{ .gold_total = state.active.?.gold } });
        try notify.sources.items[0].updates.append(.{ .payload = .{ .shop = try state.makeShopUpdate(a) } });
        state.applyShopRefreshEffects(a, config, was_paid, &notify) catch |err| break :refreshed try gameplayRetcode(err);
        break :refreshed 0;
    };
    if (retcode != 0) {
        state.restoreActive(&previous);
        try session.send(.CmdGridFightRefreshShopScRsp, wire.RefreshShopScRsp{ .retcode = retcode });
        return;
    }
    try session.send(.CmdGridFightRefreshShopScRsp, wire.RefreshShopScRsp{});
    try sendUpdate(session, a, &notify);
    log.info("shop refreshed: gold={d} free_refreshes={d}", .{ state.active.?.gold, state.active.?.shop_free_refreshes });
}

pub fn onLockShop(session: *Session, packet: *const Packet, a: std.mem.Allocator) !void {
    const request = try packet.getProto(wire.LockShopCsReq, a);
    defer request.deinit();
    const state = &session.grid_fight_state;
    var previous = try state.snapshotActive();
    defer GridFightState.discardActive(&previous);
    errdefer if (previous != null) state.restoreActive(&previous);
    state.lockShop(request.is_locked) catch |err| {
        try session.send(.CmdGridFightLockShopScRsp, wire.LockShopScRsp{ .retcode = try gameplayRetcode(err) });
        return;
    };
    try session.send(.CmdGridFightLockShopScRsp, wire.LockShopScRsp{});
    var notify = wire.SyncUpdateResultScNotify.init(a);
    defer notify.deinit();
    try notify.sources.append(wire.UpdateSource.init(a));
    const source = &notify.sources.items[0];
    try source.updates.append(.{ .payload = .{ .gold_total = state.active.?.gold } });
    // ShopUpdate replaces the shelf, including sold slots and all five weights.
    try source.updates.append(.{ .payload = .{ .shop = try state.makeShopUpdate(a) } });
    try sendUpdate(session, a, &notify);
    log.debug("shop lock={}", .{request.is_locked});
}

pub fn onRecycleRole(session: *Session, packet: *const Packet, a: std.mem.Allocator) !void {
    const request = try packet.getProto(wire.RecycleRoleCsReq, a);
    defer request.deinit();
    const config = session.game_config_cache.grid_fight_config orelse return error.MissingGridFightConfig;
    const state = &session.grid_fight_state;
    var previous = try state.snapshotActive();
    defer GridFightState.discardActive(&previous);
    errdefer if (previous != null) state.restoreActive(&previous);
    const removed = state.recycleRole(config, request.role_uid) catch |err| {
        try session.send(.CmdGridFightRecycleRoleScRsp, wire.RecycleRoleScRsp{ .retcode = try gameplayRetcode(err) });
        return;
    };
    try session.send(.CmdGridFightRecycleRoleScRsp, wire.RecycleRoleScRsp{});
    var notify = wire.SyncUpdateResultScNotify.init(a);
    defer notify.deinit();
    try notify.sources.append(wire.UpdateSource.init(a));
    const source = &notify.sources.items[0];
    // Preserve manual-sale context. Empty equipped-role data creates the native
    // return action; the preparation adapter supplies its actual sale UI origin.
    source.source_kind = @enumFromInt(25); // RecycleRole.
    try source.source_args.append(removed.uid);
    try source.updates.append(.{ .payload = .{ .gold_total = state.active.?.gold } });
    for (previous.?.equipment.items) |equipment| {
        if (equipment.role_uid == removed.uid and !equipment.info.is_temporary) {
            try source.updates.append(.{ .payload = .{ .update_role = try state.makeRole(a, removed) } });
            break;
        }
    }
    try source.updates.append(.{ .payload = .{ .remove_role_uid = removed.uid } });
    _ = try @import("../GridFightEquipmentEffects.zig").onRoleSold(state, a, config, removed.uid, previous.?.equipment.items, source);
    // Selling returns copies and reopens stock-blocked goods on a locked shelf.
    try source.updates.append(.{ .payload = .{ .shop = try state.makeShopUpdate(a) } });
    try sendUpdate(session, a, &notify);
    log.info("role sold: uid={d} role={d} star={d} gold={d}", .{ removed.uid, removed.role_id, removed.star, state.active.?.gold });
}

fn savedFormation(entry: @import("../GridFightFormation.zig").Entry) wire.SavedFormation {
    return .{
        .slot = entry.slot,
        .title = .{ .Const = entry.title },
        .description = .{ .Const = entry.description },
        .data = .{ .Const = entry.data },
        .from_ref_id = .{ .Const = entry.from_ref_id },
    };
}

fn formationRetcode(err: anyerror) !u32 {
    return switch (err) {
        error.InvalidGridFightFormationSlot, error.MissingGridFightFormation, error.InvalidGridFightFormationOperation => @intFromEnum(protocol.Retcode.RET_GRID_FIGHT_PARAM_NOT_MATCH),
        else => return err,
    };
}

pub fn onSaveFormation(session: *Session, packet: *const Packet, a: std.mem.Allocator) !void {
    const input = try packet.getProto(wire.UpdateGameFormationCsReq, a);
    defer input.deinit();
    const entry = session.grid_fight_formations.save(session.allocator, .{
        .slot = input.slot,
        .title = input.title.getSlice(),
        .description = input.description.getSlice(),
        .data = input.data.getSlice(),
        .from_ref_id = input.from_ref_id.getSlice(),
    }) catch |err| {
        try session.send(.CmdGridFightUpdateGameFormationScRsp, wire.UpdateGameFormationScRsp{ .retcode = try formationRetcode(err) });
        return;
    };
    var reply = wire.UpdateGameFormationScRsp{ .formation = savedFormation(entry.*) };
    defer reply.deinit();
    try session.send(.CmdGridFightUpdateGameFormationScRsp, reply);
    log.info("formation saved: slot={d} bytes={d}", .{ entry.slot, entry.data.len });
}

pub fn onDeleteFormation(session: *Session, packet: *const Packet, a: std.mem.Allocator) !void {
    const input = try packet.getProto(wire.DeleteGameFormationCsReq, a);
    defer input.deinit();
    session.grid_fight_formations.delete(input.slot) catch |err| {
        try session.send(.CmdGridFightDeleteGameFormationScRsp, wire.DeleteGameFormationScRsp{ .retcode = try formationRetcode(err) });
        return;
    };
    try session.send(.CmdGridFightDeleteGameFormationScRsp, wire.DeleteGameFormationScRsp{
        .applied_formation_slot = session.grid_fight_formations.applied_slot,
    });
}

pub fn onSetFormation(session: *Session, packet: *const Packet, a: std.mem.Allocator) !void {
    const input = try packet.getProto(wire.SetGameFormationCsReq, a);
    defer input.deinit();
    session.grid_fight_formations.setApplied(@intCast(@intFromEnum(input.operation)), input.slot) catch |err| {
        try session.send(.CmdGridFightSetGameFormationScRsp, wire.SetGameFormationScRsp{
            .retcode = try formationRetcode(err),
            .applied_formation_slot = session.grid_fight_formations.applied_slot,
        });
        return;
    };
    try session.send(.CmdGridFightSetGameFormationScRsp, wire.SetGameFormationScRsp{
        .applied_formation_slot = session.grid_fight_formations.applied_slot,
    });
}

pub fn onEquipCraft(session: *Session, packet: *const Packet, a: std.mem.Allocator) !void {
    const config = session.game_config_cache.grid_fight_config orelse return error.MissingGridFightConfig;
    const input = try packet.getProto(wire.EquipCraftCsReq, a);
    defer input.deinit();
    const state = &session.grid_fight_state;
    var previous = try state.snapshotActive();
    defer GridFightState.discardActive(&previous);
    errdefer if (previous != null) state.restoreActive(&previous);
    const result = state.craftEquipment(input) catch |err| {
        try session.send(.CmdGridFightEquipCraftScRsp, wire.EquipCraftScRsp{ .retcode = try gameplayRetcode(err) });
        log.info("craft not applied: costs={any} target={d} role={d} mode={d}: {s}", .{
            input.cost_equipment_uids.items, input.target_item_id, input.role_uid, input.mode, @errorName(err),
        });
        return;
    };
    var notify = wire.SyncUpdateResultScNotify.init(a);
    defer notify.deinit();
    try notify.sources.append(wire.UpdateSource.init(a));
    const source = &notify.sources.items[0]; // General update source0; no invented Craft source enum.
    try source.updates.append(.{ .payload = .{ .remove_items = wire.ItemUpdate.init(a) } });
    for (result.consumed) |item| try source.updates.items[0].get_payload_ptr(.remove_items).?.equipment.append(item.toWire(a));
    try state.publishEquipmentResult(a, config, result.equipment, source, null);
    if (result.role) |role| try source.updates.append(.{ .payload = .{ .update_role = try state.makeRole(a, role) } });
    if (result.smith_upgraded) try @import("../GridFightSmithEffects.zig").appendActivation(a, &notify);
    _ = try state.applyEffects(a, config, .equipment_crafted, .augment, &notify);
    // Make the new inventory and craft rewards available before the waiter.
    try sendUpdate(session, a, &notify);
    try session.send(.CmdGridFightEquipCraftScRsp, wire.EquipCraftScRsp{});
    log.info("equipment crafted: costs={any} item={d} uid={d} role={d} mode={d}", .{
        input.cost_equipment_uids.items, result.equipment.item_id, result.equipment.uid, input.role_uid, input.mode,
    });
}

pub fn onTraitUpdate(session: *Session, packet: *const Packet, a: std.mem.Allocator) !void {
    const elation = protocol.client.grid_fight_elation;
    const input = try packet.getProto(elation.TraitUpdateCsReq, a);
    defer input.deinit();
    const state = &session.grid_fight_state;
    var previous = try state.snapshotActive();
    defer GridFightState.discardActive(&previous);
    errdefer if (previous != null) state.restoreActive(&previous);
    const Elation = @import("../GridFightElation.zig");
    if (input.get_payload(.partner) != null) {
        var notify = wire.SyncUpdateResultScNotify.init(a);
        defer notify.deinit();
        try notify.sources.append(wire.UpdateSource.init(a));
        @import("../GridFightPartner.zig").update(state, a, session.game_config_cache.grid_fight_config.?.activity_module_id, input, &notify.sources.items[0]) catch |err| {
            try session.send(.CmdGridFightTraitUpdateScRsp, elation.TraitUpdateScRsp{ .retcode = try gameplayRetcode(err) });
            log.info("PartnerRoleChoose rejected: trait={d} effect={d} role={d}: {s}", .{ input.trait_id, input.effect_id, input.get_payload(.partner).?.role_id, @errorName(err) });
            return;
        };
        try sendUpdate(session, a, &notify);
        try session.send(.CmdGridFightTraitUpdateScRsp, elation.TraitUpdateScRsp{});
        log.info("PartnerRoleChoose selected: role={d} uid={d}", .{ input.get_payload(.partner).?.role_id, state.active.?.partner_state.chosen_uid });
        return;
    }
    if (input.get_payload(.pinacony) != null) {
        var notify = wire.SyncUpdateResultScNotify.init(a);
        defer notify.deinit();
        try notify.sources.append(wire.UpdateSource.init(a));
        @import("../GridFightCoreRole.zig").update(state, a, session.game_config_cache.grid_fight_config.?.activity_module_id, input, &notify.sources.items[0]) catch |err| {
            try session.send(.CmdGridFightTraitUpdateScRsp, elation.TraitUpdateScRsp{ .retcode = try gameplayRetcode(err) });
            log.info("CoreRoleChoose rejected: trait={d} effect={d} uid={d}: {s}", .{ input.trait_id, input.effect_id, input.get_payload(.pinacony).?.role_uid, @errorName(err) });
            return;
        };
        try sendUpdate(session, a, &notify);
        try session.send(.CmdGridFightTraitUpdateScRsp, elation.TraitUpdateScRsp{});
        log.info("CoreRoleChoose selected: uid={d}", .{input.get_payload(.pinacony).?.role_uid});
        return;
    }
    const result = Elation.composite(state, a, session.game_config_cache.grid_fight_config.?.activity_module_id, input) catch |err| {
        try session.send(.CmdGridFightTraitUpdateScRsp, elation.TraitUpdateScRsp{ .retcode = try gameplayRetcode(err) });
        log.info("trait operation rejected: trait={d} effect={d} oneof={d} uid={d}: {s}", .{ input.trait_id, input.effect_id, Elation.operationBranch(input), Elation.operationUid(input), @errorName(err) });
        return;
    };
    var notify = wire.SyncUpdateResultScNotify.init(a);
    defer notify.deinit();
    try notify.sources.append(wire.UpdateSource.init(a));
    const source = &notify.sources.items[0];
    try source.updates.append(.{ .payload = .{ .remove_items = wire.ItemUpdate.init(a) } });
    try source.updates.items[0].get_payload_ptr(.remove_items).?.equipment.append(result.consumed.toWire(a));
    try source.updates.append(.{ .payload = .{ .items = wire.ItemUpdate.init(a) } });
    try source.updates.items[1].get_payload_ptr(.items).?.equipment.append(result.equipment.toWire(a));
    try Elation.appendUpdate(a, state.active.?.elation_state, source);
    try sendUpdate(session, a, &notify);
    try session.send(.CmdGridFightTraitUpdateScRsp, elation.TraitUpdateScRsp{});
    log.info("Elation composite: oneof={d} consumed={d}/{d} slot={d} result={d} uid={d}", .{ Elation.operationBranch(input), result.consumed.uid, result.consumed.item_id, result.slot_index, result.equipment.item_id, result.equipment.uid });
}

pub fn onBackToPrepare(session: *Session, _: *const Packet, a: std.mem.Allocator) !void {
    backToPrepare(session, a) catch |err| {
        try session.send(.CmdGridFightBackToPrepareScRsp, wire.BackToPrepareScRsp{ .retcode = gameplayRetcode(err) catch @intFromEnum(protocol.Retcode.RET_FAIL) });
        log.warn("return to preparation not applied: {s}", .{@errorName(err)});
    };
}

fn confirmBoardReturn(session: *Session, a: std.mem.Allocator) !void {
    try session.send(.CmdGridFightBackToPrepareScRsp, wire.BackToPrepareScRsp{});
    const state = &session.grid_fight_state;
    const battle = if (state.battle) |*value| value else return;
    const cursor = battle.orb_cursor_at_entry orelse return;
    battle.orb_cursor_at_entry = null;
    const current = &state.active.?;
    if (current.next_orb_uid != cursor or current.orbs.items.len == 0) return;

    // With no fresh drops OrbDict survives, but OrbArea can be empty. Two
    // neutral deltas recreate the scene objects without collecting or rerolling.
    var notify = wire.SyncUpdateResultScNotify.init(a);
    defer notify.deinit();
    try notify.sources.append(wire.UpdateSource.init(a));
    const source = &notify.sources.items[0];
    for (current.orbs.items) |orb| try source.updates.append(.{ .payload = .{ .remove_orb_uid = orb.uid } });
    try session.send(.CmdGridFightSyncUpdateResultScNotify, notify);
    source.updates.clearRetainingCapacity();
    try state.appendOwnedOrbs(source);
    try session.send(.CmdGridFightSyncUpdateResultScNotify, notify);
}

fn backToPrepare(session: *Session, a: std.mem.Allocator) !void {
    const state = &session.grid_fight_state;
    const retcode: u32 = if (state.active) |current|
        if (!current.settlement_pending and (current.preparation_ready or state.battle != null)) 0 else @intFromEnum(protocol.Retcode.RET_GRID_FIGHT_PARAM_NOT_MATCH)
    else
        @intFromEnum(protocol.Retcode.RET_GRID_FIGHT_NOT_IN_GAMEPLAY);
    if (retcode != 0) {
        try session.send(.CmdGridFightBackToPrepareScRsp, wire.BackToPrepareScRsp{ .retcode = retcode });
        return;
    }
    const ended = if (state.battle) |battle| battle.result == 1 or battle.result == 2 else false;
    if (!ended) {
        try state.returnToPreparation();
        return confirmBoardReturn(session, a);
    }
    const config = session.game_config_cache.grid_fight_config.?;
    if (state.battle.?.node_advanced) return confirmBoardReturn(session, a);
    var notify = wire.SyncUpdateResultScNotify.init(a);
    defer notify.deinit();
    const advanced = try state.advanceCompletedBattle(a, config, &notify);
    try confirmBoardReturn(session, a);
    if (notify.sources.items.len != 0) try sendUpdate(session, a, &notify);
    if (advanced == .route_complete) if (try state.settleGame(a, config, 3)) |settled| {
        defer settled.deinit();
        try sendSettlement(session, settled);
    };
}

pub fn onUpdateEliteBranchSelect(session: *Session, packet: *const Packet, a: std.mem.Allocator) !void {
    const request = try packet.getProto(wire.UpdateEliteBranchSelectCsReq, a);
    defer request.deinit();
    const state = &session.grid_fight_state;
    const config = session.game_config_cache.grid_fight_config orelse return error.MissingGridFightConfig;
    var previous = try state.snapshotActive();
    defer GridFightState.discardActive(&previous);
    errdefer state.restoreActive(&previous);
    var notify = wire.SyncUpdateResultScNotify.init(a);
    defer notify.deinit();
    const changed = state.editEncounter(config, request.position) catch |err| {
        const retcode = gameplayRetcode(err) catch @intFromEnum(protocol.Retcode.RET_GRID_FIGHT_PARAM_NOT_MATCH);
        try session.send(.CmdGridFightUpdateEliteBranchSelectScRsp, wire.UpdateEliteBranchSelectScRsp{ .retcode = retcode });
        return;
    };
    if (changed) try Actions.appendEncounterSelection(a, state, &notify);
    try session.send(.CmdGridFightUpdateEliteBranchSelectScRsp, wire.UpdateEliteBranchSelectScRsp{});
    if (changed) try session.send(.CmdGridFightSyncUpdateResultScNotify, notify);
    log.info("encounter selection: position={d} quality={d} difficulty_add={d}", .{
        state.active.?.encounter.selected_pos,
        state.active.?.encounter.choices[request.position - 1].quality,
        state.active.?.encounter.difficulty_add,
    });
}

pub fn onEnterBattleStage(session: *Session, _: *const Packet, a: std.mem.Allocator) !void {
    const state = &session.grid_fight_state;
    if (state.battle) |saved| if (!saved.node_advanced and !state.active.?.preparation_ready) {
        var replay = wire.EnterBattleStageScRsp{
            .battle_info = try protocol.client.cur_battle.SceneBattleInfo.decode(saved.payload, a),
        };
        defer replay.deinit();
        try session.send(.CmdGridFightEnterBattleStageScRsp, replay);
        return;
    };
    if (session.game_config_cache.grid_fight_config) |config| {
        var upgraded = wire.SyncUpdateResultScNotify.init(a);
        defer upgraded.deinit();
        try Preparation.synchronize(state, a, config, &upgraded);
        if (upgraded.sources.items.len != 0) try session.send(.CmdGridFightSyncUpdateResultScNotify, upgraded);
    }
    const retcode: u32 = rejected: {
        const current = state.active orelse break :rejected @intFromEnum(protocol.Retcode.RET_GRID_FIGHT_NOT_IN_GAMEPLAY);
        if (@import("../GridFightEquipmentChoices.zig").hasPending(current.recommended_equipment_state) or @import("../GridFightEnhance.zig").hasPending(current.enhance_state) or @import("../GridFightFatePray.zig").hasPending(current.fate_pray_state) or @import("../GridFightPartner.zig").hasPending(current.partner_state) or @import("../GridFightCoreRole.zig").hasPending(current.core_role_state) or !current.preparation_ready or current.settlement_pending or (current.encounter.active and current.encounter.selected_pos == 0)) break :rejected @intFromEnum(protocol.Retcode.RET_GRID_FIGHT_PARAM_NOT_MATCH);
        var deployed: usize = 0;
        for (current.roles[0..current.role_count]) |role| if (role.pos_index > 0 and role.pos_index < 14) {
            if (@import("../GridFightPortalEffects.zig").deploymentDelayed(&current, role.uid)) break :rejected @intFromEnum(protocol.Retcode.RET_GRID_FIGHT_DATA_LOCKED);
            deployed += 1;
        };
        if (deployed == 0) break :rejected @intFromEnum(protocol.Retcode.RET_GRID_FIGHT_ROLE_NOT_EXIST);
        const config = if (session.game_config_cache.grid_fight_config) |*value| value else break :rejected @intFromEnum(protocol.Retcode.RET_FAIL);
        if (config.battle_config == null or config.battle_traits == null) break :rejected @intFromEnum(protocol.Retcode.RET_FAIL);
        const trials = if (session.game_config_cache.trial_config) |*value| value else break :rejected @intFromEnum(protocol.Retcode.RET_FAIL);
        var previous = try state.snapshotActive();
        defer GridFightState.discardActive(&previous);
        errdefer if (previous != null) state.restoreActive(&previous);
        var notify = wire.SyncUpdateResultScNotify.init(a);
        defer notify.deinit();
        var previous_battle: ?protocol.client.cur_battle.SceneBattleInfo = if (state.hasUnfinishedBattle())
            try protocol.client.cur_battle.SceneBattleInfo.decode(state.battle.?.payload, a)
        else
            null;
        defer if (previous_battle) |*value| value.deinit();
        // Entry grants belong to the node's first attempt, not every edited retry.
        if (previous_battle == null) {
            _ = try @import("../GridFightEquipmentEffects.zig").onBattleEntry(state, a, config.*, std.crypto.random, 2, 4, &notify);
            _ = try @import("../GridFightEntertainment.zig").onBattleEntry(state, a, config.*, &notify);
        }
        const entered = state.active.?;
        const Battle = @import("../GridFightBattle.zig");
        const profiles = Battle.Profiles{ .trials = trials, .configured = session.game_config_cache.game_config.avatar_config.items };
        var battle = (if (previous_battle) |previous_entry|
            Battle.rebuild(a, &entered, config, profiles, state.next_battle_id, previous_entry)
        else
            Battle.build(a, &entered, config, profiles, state.next_battle_id, std.crypto.random.int(u32))) catch |err| {
            state.restoreActive(&previous);
            log.warn("GridFight entry not applied: route={d} chapter={d} section={d}: {s}", .{
                current.initial.node.route_id, current.initial.node.chapter_id, current.initial.node.section_id, @errorName(err),
            });
            break :rejected switch (err) {
                error.InvalidGridFightRole => @intFromEnum(protocol.Retcode.RET_GRID_FIGHT_ROLE_NOT_EXIST),
                error.DuplicateGridFightBattleAvatar => @intFromEnum(protocol.Retcode.RET_GRID_FIGHT_SAME_ROLE_IN_BATTLE),
                else => @intFromEnum(protocol.Retcode.RET_FAIL),
            };
        };
        defer battle.deinit();
        const encoded = try battle.encode(session.allocator);
        errdefer session.allocator.free(encoded);
        _ = try @import("../GridFightTraitEffects.zig").flushBreakRewards(state, a, config.*, &notify);
        if (previous_battle == null) {
            _ = state.applyEffects(a, config.*, .battle_start, null, &notify) catch |err| {
                state.restoreActive(&previous);
                // A normal failure reply is still a successful function return.
                session.allocator.free(encoded);
                log.warn("GridFight entry effects not applied: {s}", .{@errorName(err)});
                break :rejected @intFromEnum(protocol.Retcode.RET_FAIL);
            };
        }
        if (notify.sources.items.len != 0) try session.send(.CmdGridFightSyncUpdateResultScNotify, notify);
        const reply = wire.EnterBattleStageScRsp{ .battle_info = battle };
        try session.send(.CmdGridFightEnterBattleStageScRsp, reply);
        const battle_id = battle.battle_id;
        const stage_id = battle.stage_id;
        state.commitBattle(session.allocator, encoded, battle_id, stage_id);
        log.info("GridFight battle entered: battle={d} stage={d} front={d} back={d} traits={d} buffs={d}", .{
            battle_id, stage_id, battle.battle_avatar_list.items.len, battle.grid_fight_data.?.lineup.items.len, battle.grid_fight_data.?.traits.items.len, battle.buff_list.items.len,
        });
        return;
    };
    try session.send(.CmdGridFightEnterBattleStageScRsp, wire.EnterBattleStageScRsp{ .retcode = retcode });
}

pub fn onUseConsumable(session: *Session, packet: *const Packet, a: std.mem.Allocator) !void {
    const request = try packet.getProto(wire.UseConsumableCsReq, a);
    defer request.deinit();
    const state = &session.grid_fight_state;
    var saved = try state.snapshotActive();
    defer GridFightState.discardActive(&saved);
    errdefer if (saved != null) state.restoreActive(&saved);
    var notify = wire.SyncUpdateResultScNotify.init(a);
    defer notify.deinit();
    try notify.sources.append(wire.UpdateSource.init(a));
    const config = session.game_config_cache.grid_fight_config.?;
    config.consumables.?.apply(state, a, config, request, &notify.sources.items[0]) catch |err| {
        state.restoreActive(&saved);
        const retcode = gameplayRetcode(err) catch @intFromEnum(protocol.Retcode.RET_GRID_FIGHT_PARAM_NOT_MATCH);
        try session.send(.CmdGridFightUseConsumableScRsp, wire.UseConsumableScRsp{ .retcode = retcode });
        log.info("consumable {d}/{d} not applied: {s}", .{ request.item_id, request.group_id, @errorName(err) });
        return;
    };
    _ = try state.applyEffects(a, config, .level_reached, null, &notify);
    try session.send(.CmdGridFightUseConsumableScRsp, wire.UseConsumableScRsp{});
    try sendUpdate(session, a, &notify);
}
