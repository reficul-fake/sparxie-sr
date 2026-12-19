//! Preparation-only dynamic role membership; battle traits have their own data.
const std = @import("std");
const wire = @import("protocol").client.grid_fight;

// GreatGuardian keeps its selected skill identity but contributes to both
// factions. One shared mapping drives preparation unlocks and battle members.
pub const guardian_links = [_]struct { role_id: u32, trait_id: u32 }{
    .{ .role_id = 11012, .trait_id = 1005 },
    .{ .role_id = 11011, .trait_id = 2006 },
};
pub fn guardianEnabled(current: anytype) bool {
    if (current.role_options.guardian_modifiers_enabled) return true;
    for (current.roles[0..current.role_count]) |role| {
        for (guardian_links) |link| if (role.role_id == link.role_id) return true;
    }
    return false;
}
fn guardian(a: std.mem.Allocator, role_id: u32, trait_id: u32) !wire.Modifier {
    var result = wire.Modifier.init(a);
    errdefer result.deinit();
    result.uid = trait_id;
    result.payload = .{ .unlock_trait_member = wire.UnlockTraitMember.init(a) };
    result.get_payload_ptr(.unlock_trait_member).?.trait_id = trait_id;
    try result.get_payload_ptr(.unlock_trait_member).?.role_ids.append(role_id);
    return result;
}
pub fn appendGuardianUpdate(a: std.mem.Allocator, source: *wire.UpdateSource) !void {
    for (guardian_links) |link| {
        const modifier = try guardian(a, link.role_id, link.trait_id);
        errdefer modifier.deinit();
        try source.updates.append(.{ .payload = .{ .modifier = modifier } });
    }
}

// One aggregate modifier has a stable instance UID, so a later companion
// strategy updates the existing membership instead of creating duplicate traits.
pub fn mentor(a: std.mem.Allocator, current: anytype) !?wire.Modifier {
    const jingliu = std.mem.indexOfScalar(u32, current.augments.items, 352701) != null;
    const yanqing = std.mem.indexOfScalar(u32, current.augments.items, 352702) != null;
    if (!jingliu and !yanqing) return null;
    var result = wire.Modifier.init(a);
    errdefer result.deinit();
    result.uid = 1014;
    result.payload = .{ .unlock_trait_member = wire.UnlockTraitMember.init(a) };
    const unlock = result.get_payload_ptr(.unlock_trait_member).?;
    unlock.trait_id = 1014;
    // The client compares full RoleIDs; cover the family's entire stage chain.
    try unlock.role_ids.appendSlice(&.{ 1204, 12041, 12042 });
    if (jingliu) try unlock.role_ids.append(1212);
    if (yanqing) try unlock.role_ids.append(1209);
    return result;
}

fn traitLimit(current: anytype) ?wire.Modifier {
    if (std.mem.indexOfScalar(u32, current.augments.items, 330801) == null) return null;
    return .{ .uid = 330801, .payload = .{ .limit_trait_layer = .{ .population_limit = 4 } } };
}

pub fn traveler(current: anytype) wire.Modifier {
    const properties = @import("GridFightTraitProperties.zig");
    const choice = properties.travelerRandom(current);
    return .{ .uid = 10061, .payload = .{ .random_trait_property = .{
        .provider_role_id = 1501,
        .trait_id = 1006,
        .is_equipment = choice != null and choice.? == 6,
        .selected_id = if (choice) |index| properties.traveler_random_sources[index] else 0,
    } } };
}

pub fn snapshot(a: std.mem.Allocator, current: anytype) !wire.ModifierState {
    var result = wire.ModifierState.init(a);
    errdefer result.deinit();
    try @import("GridFightEntertainment.zig").appendSnapshot(current, &result);
    try result.modifiers.append(traveler(current));
    if (@import("GridFightNpc.zig").coinGemiModifier(current)) |modifier| try result.modifiers.append(modifier);
    if (traitLimit(current)) |limit| try result.modifiers.append(limit);
    if (try mentor(a, current)) |modifier| {
        errdefer modifier.deinit();
        try result.modifiers.append(modifier);
    }
    if (guardianEnabled(current)) for (guardian_links) |link| {
        const modifier = try guardian(a, link.role_id, link.trait_id);
        errdefer modifier.deinit();
        try result.modifiers.append(modifier);
    };
    if (@import("GridFightPortalEffects.zig").delayModifier(current)) |modifier| try result.modifiers.append(modifier);
    if (@import("GridFightWeakening.zig").modifier(current)) |weakening| try result.modifiers.append(weakening);
    if (try @import("GridFightEnhance.zig").monsterHpModifier(a, current.enhance_state)) |modifier| try result.modifiers.append(modifier);
    return result;
}

pub fn appendUpdate(a: std.mem.Allocator, current: anytype, source: *wire.UpdateSource) !bool {
    var appended = false;
    if (try mentor(a, current)) |modifier| {
        errdefer modifier.deinit();
        try source.updates.append(.{ .payload = .{ .modifier = modifier } });
        appended = true;
    }
    if (traitLimit(current)) |limit| {
        try source.updates.append(.{ .payload = .{ .modifier = limit } });
        appended = true;
    }
    return appended;
}
