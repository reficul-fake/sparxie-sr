//! Identity replacement keeps each owned UID, star, position and compatible gear.
//! All identities are selected and committed before any automatic merge runs.
const std = @import("std");
const wire = @import("protocol").client.grid_fight;
const RoleMerge = @import("GridFightRoleMerge.zig");
const Shop = @import("GridFightShop.zig");
const RoleStages = @import("GridFightRoleStages.zig");

const Mode = enum { promote_deployed, reroll_rightmost_bench, reroll_leftmost_bench, promote_random_three, promote_random_four };
pub fn promoteRandomBenchCost(state: anytype, a: std.mem.Allocator, config: anytype, random: std.Random, cost: u32, source: *wire.UpdateSource) !usize {
    return transform(state, a, config, random, if (cost == 3) .promote_random_three else .promote_random_four, source);
}

pub fn promoteDeployed(state: anytype, a: std.mem.Allocator, config: anytype, random: std.Random, source: *wire.UpdateSource) !usize {
    return transform(state, a, config, random, .promote_deployed, source);
}

pub fn rerollRightmostBench(state: anytype, a: std.mem.Allocator, config: anytype, random: std.Random, source: *wire.UpdateSource) !usize {
    return transform(state, a, config, random, .reroll_rightmost_bench, source);
}

pub fn rerollLeftmostBench(state: anytype, a: std.mem.Allocator, config: anytype, random: std.Random, source: *wire.UpdateSource) !usize {
    return transform(state, a, config, random, .reroll_leftmost_bench, source);
}

// Filtering only by the authored star cap leaves season/module/Expert eligibility
// and uniform identity sampling with the shared reward sampler. A 4-star 2-cost
// cannot become 3-cost: those rows only have stars1..3, so leave that UID intact.
fn chooseForStar(a: std.mem.Allocator, shop: *const Shop, rules: anytype, random: std.Random, cost: u32, star: u32, module_id: u32, unlocked: []const u32, stage: ?u32) !?u32 {
    var compatible = std.ArrayList(Shop.Role).init(a);
    defer compatible.deinit();
    var has_candidates = false;
    var stage_metadata: ?Shop.Role = null;
    for (shop.roles.items) |base| {
        const role = shop.resolveStageRole(base, stage) orelse continue;
        if (shop.isBanned(base.role_id, module_id)) continue;
        if (role.rarity != cost or !shop.eligible(role, module_id, unlocked)) continue;
        has_candidates = true;
        const rule = rules.get(role.role_id) orelse return error.InvalidGridFightRole;
        if (star <= rule.max_star) {
            // Keep the one base ticket. The target row is metadata needed by
            // resolveStageRole in the filtered pool, not a parallel identity.
            try compatible.append(base);
            if (role.role_id != base.role_id) stage_metadata = role;
        }
    }
    if (!has_candidates) return error.MissingGridFightShopCandidates;
    if (compatible.items.len == 0) return null;
    if (stage_metadata) |metadata| try compatible.append(metadata);
    var pool = shop.*;
    pool.roles = compatible;
    return try pool.chooseRoleWithStage(random, cost, module_id, unlocked, stage);
}

fn selected(mode: Mode, role: RoleMerge.Role) bool {
    return switch (mode) {
        .promote_deployed => role.pos_index >= 1 and role.pos_index <= 13,
        .reroll_rightmost_bench => role.pos_index >= 20 and role.pos_index <= 22,
        .reroll_leftmost_bench => role.pos_index >= 14 and role.pos_index <= 19,
        .promote_random_three, .promote_random_four => role.pos_index >= 14 and role.pos_index <= 22,
    };
}

fn remember(storage: *[22]u32, count: *usize, uid: u32) void {
    if (std.mem.indexOfScalar(u32, storage[0..count.*], uid) != null) return;
    storage[count.*] = uid;
    count.* += 1;
}

fn wornItems(current: anytype, uid: u32, except_uid: u32, out: *[4]u32) ![]const u32 {
    var count: usize = 0;
    for (current.equipment.items) |item| {
        if (item.info.is_temporary or item.role_uid != uid or item.info.uid == except_uid) continue;
        if (count == out.len) return error.GridFightEquipmentSlotsFull;
        out[count] = item.info.item_id;
        count += 1;
    }
    return out[0..count];
}

fn revalidateEquipment(current: anytype, role: RoleMerge.Role) !void {
    // Remove invalid Emblems first so dependent TraitOnly gear sees the final
    // trait sources. Every removed attachment remains an owned inventory item.
    for ([_]bool{ true, false }) |emblems_first| {
        for (current.equipment.items) |*item| {
            if (item.info.is_temporary or item.role_uid != role.uid) continue;
            const row = current.equipment_rules.equipment(item.info.item_id) catch {
                item.role_uid = 0;
                continue;
            };
            if (std.mem.eql(u8, row.EquipCategory, "Emblem") != emblems_first) continue;
            var ids: [4]u32 = undefined;
            const worn = try wornItems(current, role.uid, item.info.uid, &ids);
            current.equipment_rules.validateDress(item.info.item_id, role.role_id, worn) catch {
                item.role_uid = 0;
            };
        }
    }
}

fn transform(state: anytype, a: std.mem.Allocator, config: anytype, random: std.Random, mode: Mode, source: *wire.UpdateSource) !usize {
    const current = if (state.active) |*value| value else return error.MissingGridFightSession;
    const shop = config.shop orelse return error.MissingGridFightShop;
    var selected_uid: ?u32 = null;
    if (mode == .promote_random_three or mode == .promote_random_four) {
        var ids: [22]u32 = undefined;
        var n: usize = 0;
        const from: u32 = if (mode == .promote_random_three) 3 else 4;
        for (current.roles[0..current.role_count]) |role| {
            if (!selected(mode, role) or current.role_rules.get(role.role_id).?.rarity != from) continue;
            ids[n] = role.uid;
            n += 1;
        }
        if (n == 0) return 0;
        selected_uid = ids[random.uintLessThan(usize, n)];
    }
    var replacements = current.roles;
    var targets: [22]u32 = undefined;
    var target_count: usize = 0;
    for (current.roles[0..current.role_count], 0..) |role, i| {
        if (!selected(mode, role)) continue;
        if (selected_uid) |uid| if (role.uid != uid) continue;
        const rule = current.role_rules.get(role.role_id) orelse return error.InvalidGridFightRole;
        if (rule.rarity < 1 or rule.rarity > 5 or role.star < 1 or role.star > rule.max_star) return error.InvalidGridFightRole;
        const cost = if (mode == .promote_deployed or mode == .promote_random_three or mode == .promote_random_four) @min(rule.rarity + 1, 5) else rule.rarity;
        const id = try chooseForStar(a, &shop, &current.role_rules, random, cost, role.star, config.activity_module_id, current.unlocked_experts.items, RoleStages.currentJingYuanRoleId(current)) orelse continue;
        replacements[i].role_id = @import("GridFightRoleStages.zig").resolve(current, id);
        targets[target_count] = role.uid;
        target_count += 1;
    }
    if (target_count == 0) return 0;

    // A target consumed by an earlier merge must already have changed identity.
    // Selecting and replacing the whole batch also keeps later draws independent
    // of any survivor's newly increased star or moved array index.
    @memcpy(current.roles[0..current.role_count], replacements[0..current.role_count]);
    for (current.roles[0..current.role_count]) |role| {
        if (std.mem.indexOfScalar(u32, targets[0..target_count], role.uid) != null) try revalidateEquipment(current, role);
    }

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
        const plan = try RoleMerge.plan(&current.role_rules, owned[0..owned_count], incoming, .{ .equipment_counts = equipped[0..current.role_count], .paired_roles = @import("GridFightPairedRoleEffects.zig").activePairs(current) });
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
    return target_count;
}
