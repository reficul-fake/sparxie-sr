//! Pending choices, rewards and node transitions. Transport and rollback stay in the service.
const std = @import("std");
const protocol = @import("protocol");
const wire = protocol.client.grid_fight;
const State = @import("GridFightState.zig");
const Config = @import("GridFightConfig.zig");
const log = std.log.scoped(.grid_fight);

pub const Result = struct {
    retcode: u32 = 0,
    publish_update: bool = false,
    effect_groups: ?usize = null,
    settlement_reason: ?u32 = null,
};

pub fn apply(state: *State, a: std.mem.Allocator, config: Config, request: wire.HandlePendingActionCsReq, notify: *wire.SyncUpdateResultScNotify) !Result {
    if (state.repeatedAction(request)) return .{};
    if (request.get_payload(.reroll_portal) != null or request.get_payload(.reroll_augment) != null or request.get_payload(.reroll_encounter) != null or request.get_payload(.reroll_supply) != null) {
        const portal = request.get_payload(.reroll_portal) != null;
        const encounter = request.get_payload(.reroll_encounter) != null;
        const refreshed = if (request.get_payload(.reroll_supply) != null) try state.rerollSupply(config, request) else if (portal) try state.rerollPortal(request) else if (encounter) try state.rerollEncounter(config, request) else try state.rerollAugment(request);
        if (!refreshed) {
            return .{ .retcode = @intFromEnum(protocol.Retcode.RET_GRID_FIGHT_NO_REROLL_CNT) };
        }
        // Refresh the same action; finishing it would close the choice UI.
        try notify.sources.append(wire.UpdateSource.init(a));
        if (encounter) {
            const node = state.active.?.initial.node;
            try notify.sources.items[0].updates.append(.{ .payload = .{ .node = .{ .chapter_id = node.chapter_id, .section_id = node.section_id, .node = try state.makeNode(a) } } });
        }
        try notify.sources.items[0].updates.append(.{ .payload = .{ .pending_action = (try state.makePendingAction(a)).? } });
        const current = state.active.?;
        if (portal) {
            log.info("Portal rerolled: action={d} rolls={d}/{d} candidates={any}", .{ request.action_id, current.portal_roll_times, current.initial.portal_max_roll_times, current.portal_choices });
        } else if (encounter) {
            log.info("encounter rerolled: action={d} rolls={d}/{d}", .{ request.action_id, current.encounter.refresh_times, current.encounter.max_refresh_times });
        } else if (request.get_payload(.reroll_supply) != null) {
            log.info("Supply rerolled: action={d} rolls={d}/{d}", .{ request.action_id, current.supply.refresh_count, current.supply.max_refreshes });
        } else log.info("Augment rerolled: action={d} requested={d}", .{ request.action_id, request.get_payload(.reroll_augment).?.augment_id });
        return .{ .publish_update = true };
    }
    var applied: usize = 0;
    var supply_advanced = false;
    var supply_complete = false;
    if (request.get_payload(.select_recommended_equipment) != null) {
        try notify.sources.append(wire.UpdateSource.init(a));
        try @import("GridFightEquipmentChoices.zig").select(state, a, config, request, &notify.sources.items[0]);
    } else if (request.get_payload(.select_enhance) != null) {
        try notify.sources.append(wire.UpdateSource.init(a));
        try @import("GridFightEnhance.zig").select(state, a, config, request, &notify.sources.items[0]);
        try state.flushRoleEffects(a, config, notify);
    } else if (request.get_payload(.select_fate_pray) != null) {
        try notify.sources.append(wire.UpdateSource.init(a));
        try @import("GridFightFatePray.zig").select(state, a, config, request, &notify.sources.items[0]);
    } else if (request.get_payload(.select_partner) != null) {
        try notify.sources.append(wire.UpdateSource.init(a));
        try @import("GridFightPartner.zig").select(state, a, config.activity_module_id, request, &notify.sources.items[0]);
    } else if (request.get_payload(.select_core_role) != null) {
        try notify.sources.append(wire.UpdateSource.init(a));
        try @import("GridFightCoreRole.zig").select(state, a, config.activity_module_id, request, &notify.sources.items[0]);
    } else if (request.get_payload(.select_elation_template) != null) {
        try notify.sources.append(wire.UpdateSource.init(a));
        try @import("GridFightElation.zig").selectTemplate(state, a, request, &notify.sources.items[0]);
    } else if (request.get_payload(.select_supply) != null) {
        try notify.sources.append(wire.UpdateSource.init(a));
        try state.selectSupply(a, config, request, &notify.sources.items[0]);
        try state.applySupplySelectionEffects(a, config, notify);
        try state.flushRoleEffects(a, config, notify);
        supply_advanced = try state.advanceSupply(a, config);
        supply_complete = !supply_advanced;
    } else if (request.get_payload(.select_encounter) != null) {
        try state.selectEncounter(config, request);
        try appendEncounterSelection(a, state, notify);
    } else if (request.get_payload(.select_forge_role) != null or request.get_payload(.select_forge_expert) != null) {
        try notify.sources.append(wire.UpdateSource.init(a));
        try state.selectForge(a, request, &notify.sources.items[0]);
    } else if (request.get_payload(.select_portal) != null or request.get_payload(.select_augment) != null) {
        const portal = request.get_payload(.select_portal) != null;
        const submitted_id = if (portal) try state.selectPortal(request) else try state.selectAugment(request);
        const id = if (portal) try state.resolvePortalSelection(config) else submitted_id;
        if (!portal) try state.recordAugmentDifficulty(config, id);
        try notify.sources.append(wire.UpdateSource.init(a));
        if (portal) {
            const opening = &notify.sources.items[0];
            opening.source_kind = @enumFromInt(2); // InitialSupply, consumed by the Portal -> Preparation flow.
            try opening.updates.append(.{ .payload = .{ .add_portal = .{ .portal_id = id } } });
            try opening.updates.append(.{ .payload = .{ .gold_total = state.active.?.gold } });
            try state.applyInitialSupply(a, config, opening);
        } else try notify.sources.items[0].updates.append(.{ .payload = .{ .add_augment = .{ .owned = .{ .augment_id = id } } } });
        applied = try state.applyAcquisitionEffects(a, config, if (portal) .portal else .augment, id, notify);
        if (portal) try publishOpeningForges(notify);
        if (applied == 0) {
            // Deferred Portal rules need the same acquisition source as
            // immediate rewards, before finishing the selection action.
            try notify.sources.append(wire.UpdateSource.init(a));
            const activation = &notify.sources.items[notify.sources.items.len - 1];
            activation.source_kind = @enumFromInt(@as(u32, if (portal) 11 else 10));
            try activation.source_args.append(id);
        }
        // Keep the selected strategy's own activation even if its acquire rule
        // has no immediate reward, then apply environment-wide acquire effects.
        if (portal and submitted_id != id) applied += try state.applyAcquisitionEffects(a, config, .portal, submitted_id, notify);
        if (!portal) {
            applied += try state.applyEffects(a, config, .augment_acquired, .portal, notify);
            applied += try @import("GridFightForesightEffects.zig").afterAcquired(state, a, config, id, notify);
        }
        const owned_by_module = if (config.combat_bindings) |combat_rules|
            (if (portal) combat_rules.ownsPortal(id) else combat_rules.ownsAugment(id))
        else
            false;
        const completed_reward = !portal and (id == @import("GridFightDreamStage.zig").augment_id or id == @import("GridFightSkillPointRewards.zig").augment_id);
        if (!owned_by_module and !completed_reward) {
            if (config.effects == null or !config.effects.?.hasRules(if (portal) .portal else .augment, id)) {
                log.warn("no server effect rule for {s} {d}; ownership saved for client battle effects; no server hook applied", .{ if (portal) "Portal" else "Augment", id });
            } else if (!config.effects.?.hasCompleteRules(if (portal) .portal else .augment, id)) {
                log.warn("partial server effect rule for {s} {d}; configured rewards applied; remaining server hooks incomplete", .{ if (portal) "Portal" else "Augment", id });
            }
        }
    } else {
        try state.handleStage(request);
        if (request.get_payload(.round_begin) != null) {
            applied += try state.applyNodeStartEffects(a, config, notify);
            applied += try state.applySupplyEntryEffects(a, config, notify);
            applied += try state.applyEffects(a, config, .round_begin, null, notify);
            const current = &state.active.?;
            // Test entry skips to the authored strategy node for this chapter.
            const test_entry = current.initial.test_mode and (current.action_base == 0 or current.initial.test_continuous_chapters);
            if (current.initial.node.section_id == 1 or test_entry) applied += try state.applyEffects(a, config, .chapter_begin, null, notify);
        }
    }
    _ = try state.applyEffects(a, config, .level_reached, null, notify);
    if (request.get_payload(.select_portal) != null) try state.preparePortalAugments(config);
    applied += try @import("GridFightForesightEffects.zig").flush(state, a, config, notify);
    // Freeze choices earned by the old node before an automatic skip changes
    // chapter filters, then preserve them across the ordinary route transition.
    try state.prepareExtraAugments(config);
    const skip_result = if (request.get_payload(.round_begin) != null)
        try @import("GridFightBattleSkipEffects.zig").maybeSkip(state, a, config, notify)
    else
        @import("GridFightBattleSkipEffects.zig").Result.none;
    if (skip_result == .advanced) {
        applied += try @import("GridFightForesightEffects.zig").flush(state, a, config, notify);
        try state.prepareExtraAugments(config);
    }
    const continuous_advanced = request.get_payload(.return_preparation) != null and state.active.?.hp != 0 and try state.advanceTestChapter(config);
    if (continuous_advanced) {
        applied += try @import("GridFightForesightEffects.zig").flush(state, a, config, notify);
        try state.prepareExtraAugments(config);
    }
    try notify.sources.append(wire.UpdateSource.init(a));
    const control = &notify.sources.items[notify.sources.items.len - 1];
    if (request.get_payload(.select_portal) != null and try state.preparePortalShop(config)) try control.updates.append(.{ .payload = .{ .shop = try state.makeShopUpdate(a) } });
    try control.updates.append(.{ .payload = .{ .finished_action_id = request.action_id } });
    if (request.get_payload(.select_augment) != null or skip_result == .advanced or supply_advanced) {
        const node = state.active.?.initial.node;
        // Selection clears the map's augment marker on this same node.
        try control.updates.append(.{ .payload = .{ .node = .{ .chapter_id = node.chapter_id, .section_id = node.section_id, .node = try state.makeNode(a) } } });
        if (skip_result == .advanced or supply_advanced) try control.updates.append(.{ .payload = .{ .shop = try state.makeShopUpdate(a) } });
    }
    if (continuous_advanced) {
        const node = state.active.?.initial.node;
        try control.updates.append(.{ .payload = .{ .node = .{ .chapter_id = node.chapter_id, .section_id = node.section_id, .node = try state.makeNode(a) } } });
        try control.updates.append(.{ .payload = .{ .shop = try state.makeShopUpdate(a) } });
        log.info("continuous test advanced to chapter={d} stage={d}; Portal={any} owned_augments={any}", .{
            node.chapter_id, node.stage_id, state.active.?.selected_portal_id, state.active.?.augments.items,
        });
    }
    if (state.active.?.hp != 0 and skip_result != .route_complete and !supply_complete) {
        if (try state.makePendingAction(a)) |action| try control.updates.append(.{ .payload = .{ .pending_action = action } });
    }
    return .{
        .publish_update = true,
        .effect_groups = applied,
        .settlement_reason = if ((state.active.?.hp == 0 or skip_result == .route_complete or supply_complete) and !state.active.?.settlement_pending)
            @as(u32, if (state.active.?.hp == 0) 2 else 3)
        else
            null,
    };
}

// The opening dialog creates its reward presentation from InitialSupply.
fn publishOpeningForges(notify: *wire.SyncUpdateResultScNotify) !void {
    const opening = &notify.sources.items[0];
    for (notify.sources.items[1..]) |*source| {
        var index: usize = 0;
        while (index < source.updates.items.len) {
            const update = source.updates.items[index];
            if (update.get_payload(.add_forge) != null) {
                try opening.updates.append(update);
                _ = source.updates.orderedRemove(index);
            } else {
                index += 1;
            }
        }
    }
}

pub fn appendEncounterSelection(a: std.mem.Allocator, state: *State, notify: *wire.SyncUpdateResultScNotify) !void {
    const current = &state.active.?;
    var source = wire.UpdateSource.init(a);
    errdefer source.deinit();
    try source.updates.append(.{ .payload = .{ .encounter_selection = .{ .position = current.encounter.selected_pos } } });
    const node = current.initial.node;
    try source.updates.append(.{ .payload = .{ .node = .{ .chapter_id = node.chapter_id, .section_id = node.section_id, .node = try state.makeNode(a) } } });
    try notify.sources.append(source);
}
