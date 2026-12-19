//! Persistent whole-game identity stages; stars, UIDs and equipment stay separate.
const std = @import("std");
const wire = @import("protocol").client.grid_fight;
const RoleMerge = @import("GridFightRoleMerge.zig");

pub const State = struct {
    // Zero means the special family has not been enabled. This scalar is saved
    // independently of the roster so selling the last copy cannot reset it.
    jingyuan_role_id: u32 = 0,
};

pub fn isJingYuanFamily(role_id: u32) bool {
    return role_id == 1204 or role_id == 12041 or role_id == 12042;
}

// Stable shop preference keys survive cost and faction identity changes.
pub fn canonicalFamily(role_id: u32) u32 {
    if (role_id >= 15061 and role_id <= 15063) return 15061;
    return if (isJingYuanFamily(role_id)) 1204 else role_id;
}

pub fn currentJingYuanRoleId(current: anytype) ?u32 {
    const id = current.role_stages.jingyuan_role_id;
    return if (id == 0) null else id;
}

pub fn resolve(current: anytype, role_id: u32) u32 {
    if (!isJingYuanFamily(role_id)) return current.role_options.resolve(role_id);
    return currentJingYuanRoleId(current) orelse role_id;
}

fn rank(role_id: u32) u32 {
    return switch (role_id) {
        12041 => 1,
        12042 => 2,
        1204 => 3,
        else => 0,
    };
}

pub fn onAcquire(state: anytype, a: std.mem.Allocator, config: anytype, id: u32, source: *wire.UpdateSource) !bool {
    if (id != 352701) return false;
    const current = if (state.active) |*value| value else return error.MissingGridFightSession;
    const enabled = current.role_stages.jingyuan_role_id == 0;
    if (enabled) current.role_stages.jingyuan_role_id = 12041;
    const changed = try afterRoleChanges(state, a, config, source);
    return enabled or changed;
}

fn replaceId(current: anytype, role_id: *u32) bool {
    const replacement = resolve(current, role_id.*);
    if (replacement == role_id.*) return false;
    role_id.* = replacement;
    return true;
}

// Fixed results stay fixed: only the family identity follows the current stage.
// Equipment Forge.Box candidates are item IDs, so they are intentionally absent.
fn syncPending(current: anytype) bool {
    var changed = false;
    for (current.orbs.items) |*orb| {
        if (replaceId(current, &orb.reward.role_id)) changed = true;
        if (orb.reward.extra) |*extra| for (extra.items) |*grant| {
            if (replaceId(current, &grant.role_id)) changed = true;
        };
    }
    for (current.forge_choices.items) |*choice| {
        for (choice.candidates[0..choice.count]) |*candidate| {
            if (replaceId(current, &candidate.role_id)) changed = true;
        }
    }
    for (current.supply.candidates[0..current.supply.count]) |*candidate| {
        if (replaceId(current, &candidate.role_id)) changed = true;
    }
    for (&current.fixed_role_effects.investments) |*investment| {
        if (replaceId(current, &investment.role_id)) changed = true;
    }
    for (&current.paired_role_effects.pairs) |*pair| {
        if (replaceId(current, &pair.pending_role_id)) changed = true;
    }
    // A shop removal follows the character family through later stages.
    // The array index still records which original cost triggered the effect.
    for (&current.economy_effects.upgraded_role_ids) |*role_id| {
        if (replaceId(current, role_id)) changed = true;
    }
    return changed;
}

fn remember(storage: *[22]u32, count: *usize, uid: u32) void {
    if (std.mem.indexOfScalar(u32, storage[0..count.*], uid) != null) return;
    storage[count.*] = uid;
    count.* += 1;
}

fn syncOwned(state: anytype, a: std.mem.Allocator, source: *wire.UpdateSource) !bool {
    const current = &state.active.?;
    var targets: [22]u32 = undefined;
    var target_count: usize = 0;
    // As in RoleEffects.transform, replace the complete batch before merging;
    // an early survivor must not consume a later copy under its old identity.
    for (current.roles[0..current.role_count]) |*role| {
        const id = resolve(current, role.role_id);
        if (id == role.role_id) continue;
        const rule = current.role_rules.get(id) orelse return error.InvalidGridFightRole;
        if (role.star < 1 or role.star > rule.max_star) return error.InvalidGridFightRole;
        role.role_id = id;
        targets[target_count] = role.uid;
        target_count += 1;
    }
    if (target_count == 0) return false;
    // All three identities are the same Avatar and have the same traits.
    // Keep attached gear; ordinary mergeEquipment handles consumed UIDs.
    var changed = targets;
    var changed_count = target_count;
    var removed: [22]u32 = undefined;
    var removed_count: usize = 0;
    for (targets[0..target_count]) |uid| {
        const incoming = for (current.roles[0..current.role_count]) |role| {
            if (role.uid == uid) break role;
        } else continue;
        var owned: [22]RoleMerge.Role = undefined;
        var owned_count: usize = 0;
        var equipped: [22]RoleMerge.EquipmentCount = undefined;
        for (current.roles[0..current.role_count], 0..) |role, i| {
            equipped[i] = .{ .uid = role.uid, .count = 0 };
            for (current.equipment.items) |item| if (item.role_uid == role.uid) {
                equipped[i].count += 1;
            };
            if (role.uid != uid) {
                owned[owned_count] = role;
                owned_count += 1;
            }
        }
        const plan = try RoleMerge.plan(&current.role_rules, owned[0..owned_count], incoming, .{
            .equipment_counts = equipped[0..current.role_count],
            .paired_roles = @import("GridFightPairedRoleEffects.zig").activePairs(current),
        });
        if (plan.step_count == 0) continue;
        for (plan.steps[0..plan.step_count]) |step| {
            state.mergeEquipment(step);
            state.recordRoleMerge(step);
            remember(&changed, &changed_count, step.survivor.uid);
            for (step.removed) |removed_uid| remember(&removed, &removed_count, removed_uid);
        }
        @memcpy(current.roles[0..plan.count], plan.roles[0..plan.count]);
        current.role_count = plan.count;
    }
    for (removed[0..removed_count]) |uid| try source.updates.append(.{ .payload = .{ .remove_role_uid = uid } });
    for (current.roles[0..current.role_count]) |role| {
        if (std.mem.indexOfScalar(u32, changed[0..changed_count], role.uid) == null) continue;
        try source.updates.append(.{ .payload = .{ .update_role = try state.makeRole(a, role) } });
    }
    return true;
}

// The caller owns the Active transaction and sends shelf/pending-action updates.
// Call after complete role grants/merges, not inside recordRoleMerge itself.
pub fn afterRoleChanges(state: anytype, a: std.mem.Allocator, config: anytype, source: *wire.UpdateSource) !bool {
    const current = if (state.active) |*value| value else return error.MissingGridFightSession;
    var changed = false;
    if (current.role_stages.jingyuan_role_id == 0) {
        if (std.mem.indexOfScalar(u32, current.augments.items, 352701) == null) return false;
        current.role_stages.jingyuan_role_id = 12041;
        changed = true;
    }
    var mirror_star: u32 = 1;
    for (current.roles[0..current.role_count]) |role| {
        if (role.role_id == 1212) mirror_star = @max(mirror_star, role.star);
    }
    const desired: u32 = if (mirror_star >= 3) 1204 else if (mirror_star == 2) 12042 else 12041;
    if (rank(desired) > rank(current.role_stages.jingyuan_role_id)) {
        current.role_stages.jingyuan_role_id = desired;
        changed = true;
    }
    if (try synchronizeIdentities(state, a, config, source)) changed = true;
    return changed;
}

/// Shared replacement mechanics; conditional choices do not emit JingYuan augment events.
pub fn synchronizeIdentities(state: anytype, a: std.mem.Allocator, config: anytype, source: *wire.UpdateSource) !bool {
    const current = if (state.active) |*value| value else return error.MissingGridFightSession;
    var changed = false;
    if (try syncOwned(state, a, source)) changed = true;
    if (syncPending(current)) changed = true;
    const shop = config.shop orelse return error.MissingGridFightShop;
    for (&current.shop_offers, 0..) |*offer, slot| {
        // Sold cells are purchase history; every remaining cell follows the form.
        if (current.shop_sold & (@as(u8, 1) << @as(u3, @intCast(slot))) != 0) continue;
        const id = resolve(current, offer.role_id);
        if (id == offer.role_id) continue;
        offer.role_id = id;
        offer.price = try shop.buyPrice(id, offer.star);
        changed = true;
    }
    return changed;
}
