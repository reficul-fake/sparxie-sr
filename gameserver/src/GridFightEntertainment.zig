//! Entertainment Planet and Portal117 share one node projection for UI and combat.
const std = @import("std");
const wire = @import("protocol").client.grid_fight;
const BattleConfig = @import("GridFightBattleConfig.zig");
const Bootstrap = @import("GridFightBootstrap.zig");

pub const State = struct {
    activated: bool = false,
    // The installed routes have three chapters; bit N represents SectionID N.
    reward_nodes: [3]u32 = .{ 0, 0, 0 },
};

pub fn replaces(saved: State, chapter: u32, section: u32) bool {
    return saved.activated and (saved.reward_nodes[chapter - 1] & (@as(u32, 1) << @intCast(section))) != 0;
}

pub fn projectStage(saved: State, portal_id: ?u32, node: Bootstrap.Node, inputs: *const BattleConfig) !BattleConfig.StageInfo {
    var result = try inputs.stage(node.route_id, node.chapter_id, node.section_id);
    if (replaces(saved, node.chapter_id, node.section_id)) {
        // Native NodeType changes independently of StageID and IsAugment.
        // Monster1 is the reward node; CampMonster2 is ordinary combat.
        result.node_type = "Monster";
        result.is_encounter = false;
    } else if (portal_id == 117 and node.chapter_id == 3 and std.mem.eql(u8, result.node_type, "CampMonster")) {
        result.node_type = "EliteBranch";
        result.is_encounter = true;
    }
    return result;
}

pub fn stage(current: anytype, inputs: *const BattleConfig) !BattleConfig.StageInfo {
    return projectStage(current.node_effects.entertainment, current.selected_portal_id, current.initial.node, inputs);
}

// Converted combat nodes retain their authored StageID, base rewards and
// augment flag. Only the binary-choice rule comes from an encounter template.
pub fn encounterTemplate(node: Bootstrap.Node, inputs: *const BattleConfig) !u32 {
    const original = try inputs.stage(node.route_id, node.chapter_id, node.section_id);
    if (original.is_encounter) return original.node_template_id;
    var chapter_template: ?u32 = null;
    for (inputs.routes.value) |route| {
        if (route.ChapterID != node.chapter_id) continue;
        const candidate = try inputs.stage(route.ID, route.ChapterID, route.SectionID);
        if (!candidate.is_encounter) continue;
        if (route.ID == node.route_id) return candidate.node_template_id;
        // Ordinary routes can have no authored encounter at all. Keep the
        // current chapter's candidate prefix rather than borrowing an earlier
        // chapter; OverCharge routes keep their own authored rule above.
        if (chapter_template == null) chapter_template = candidate.node_template_id;
    }
    return chapter_template orelse error.MissingGridFightEncounterRule;
}

pub fn portalModifier(portal_id: ?u32) ?wire.Modifier {
    if (portal_id != 117) return null;
    return .{
        .uid = 117000003,
        .payload = .{ .replace_node = .{ .chapter_id = 3, .source_type = 2, .target_type = 3 } },
    };
}

fn modifier(chapter: u32, section: u32) wire.Modifier {
    return .{
        .uid = 302301000 + chapter * 100 + section,
        .payload = .{ .replace_node = .{ .chapter_id = chapter, .section_id = section, .target_type = 1 } },
    };
}

pub fn appendSnapshot(current: anytype, out: *wire.ModifierState) !void {
    if (portalModifier(current.selected_portal_id)) |replacement| try out.modifiers.append(replacement);
    for (current.node_effects.entertainment.reward_nodes, 0..) |mask, index| {
        for (1..32) |section| {
            if (mask & (@as(u32, 1) << @intCast(section)) == 0) continue;
            try out.modifiers.append(modifier(@intCast(index + 1), @intCast(section)));
        }
    }
}

// Called within the existing entry transaction, after entry eligibility and
// before freezing the outgoing battle. Gold is a threshold, not a payment.
pub fn onBattleEntry(state: anytype, a: std.mem.Allocator, config: anytype, notify: *wire.SyncUpdateResultScNotify) !bool {
    const current = &state.active.?;
    if (current.node_effects.entertainment.activated or current.gold < 180 or std.mem.indexOfScalar(u32, current.augments.items, 302301) == null) return false;
    const here = current.initial.node;
    var saved = State{ .activated = true };
    for (config.lifecycle.?.routes.value) |route| {
        if (route.ID != here.route_id or route.ChapterID < here.chapter_id or (route.ChapterID == here.chapter_id and route.SectionID < here.section_id)) continue;
        const raw = try config.lifecycle.?.node(route);
        if (std.mem.eql(u8, raw.NodeType, "Boss")) continue;
        saved.reward_nodes[route.ChapterID - 1] |= @as(u32, 1) << @intCast(route.SectionID);
    }
    current.node_effects.entertainment = saved;
    if (replaces(saved, here.chapter_id, here.section_id)) {
        const raw = try config.battle_config.?.stage(here.route_id, here.chapter_id, here.section_id);
        if (!std.mem.eql(u8, raw.node_type, "Monster")) {
            current.encounter = .{};
            current.monster_waves = try config.monster_waves.?.generate(std.crypto.random, .{
                .season_id = current.season_id,
                .camp_id = here.camp().camp_id,
                .node_type = .monster,
                .reward_theme = @import("GridFightPortalEffects.zig").rewardTheme(current.selected_portal_id),
                .chapter_id = here.chapter_id,
            });
        }
    }
    var source = wire.UpdateSource.init(a);
    errdefer source.deinit();
    source.source_kind = @enumFromInt(10);
    try source.source_args.append(302301);
    for (saved.reward_nodes, 0..) |mask, index| {
        for (1..32) |section| {
            if (mask & (@as(u32, 1) << @intCast(section)) == 0) continue;
            try source.updates.append(.{ .payload = .{ .modifier = modifier(@intCast(index + 1), @intCast(section)) } });
        }
    }
    try source.updates.append(.{ .payload = .{ .node = .{ .chapter_id = here.chapter_id, .section_id = here.section_id, .node = try state.makeNode(a) } } });
    try notify.sources.append(source);
    return true;
}

// The native uploaded penalty is the node's ordinary cost; this strategy is a
// server settlement effect, displayed through the established EffectCost path.
pub fn extraHpLoss(current: anytype, ordinary_loss: u32) u32 {
    return if (std.mem.indexOfScalar(u32, current.augments.items, 302301) != null) ordinary_loss else 0;
}
