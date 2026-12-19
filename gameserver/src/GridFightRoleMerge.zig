const std = @import("std");
const Rules = @import("GridFightRoleRules.zig");

pub const Role = struct { uid: u32, role_id: u32, star: u32, pos_index: u32, permanent_damage: u32 = 0, portal_growth: @import("GridFightPortalGrowth.zig").Values = .{} };
pub const EquipmentCount = struct { uid: u32, count: usize };
pub const Options = struct {
    equipment_counts: []const EquipmentCount = &.{},
    paired_roles: [2][2]u32 = .{ .{ 0, 0 }, .{ 0, 0 } },
};
pub const Step = struct {
    inputs: [Rules.merge_count]Role,
    survivor: Role,
    removed: [Rules.merge_count - 1]u32,
};
pub const Plan = struct {
    roles: [22]Role = undefined,
    count: usize,
    result: Role,
    steps: [3]Step = undefined,
    step_count: usize = 0,
    incoming_added: bool,
};

fn equipmentCount(options: Options, uid: u32) usize {
    for (options.equipment_counts) |entry| if (entry.uid == uid) return entry.count;
    return 0;
}

fn onBoard(role: Role) bool {
    return role.pos_index > 0 and role.pos_index < 14;
}

// Selection among same-ID copies is simulator policy: preserve a deployed copy,
// then the better-equipped copy, then the older UID. Star caps and merge counts
// come from the original version; this preference is not a recovered server rule.
fn preferred(options: Options, left: Role, right: Role) bool {
    if (onBoard(left) != onBoard(right)) return onBoard(left);
    const left_equipment = equipmentCount(options, left.uid);
    const right_equipment = equipmentCount(options, right.uid);
    if (left_equipment != right_equipment) return left_equipment > right_equipment;
    return left.uid < right.uid;
}

fn partner(options: Options, role_id: u32) ?u32 {
    for (options.paired_roles) |pair| {
        if (pair[0] == 0 or pair[1] == 0) continue;
        if (pair[0] == role_id) return pair[1];
        if (pair[1] == role_id) return pair[0];
    }
    return null;
}

fn selectPeers(work: []const Role, focus: usize, options: Options, paired_id: ?u32, peers: *[2]usize) usize {
    const role = work[focus];
    var peer_count: usize = 0;
    for (work, 0..) |candidate, i| {
        if (i == focus or candidate.star != role.star) continue;
        // Full RoleID remains the identity except for explicitly active pairs.
        if (candidate.role_id != role.role_id and (paired_id == null or candidate.role_id != paired_id.?)) continue;
        if (peer_count < peers.len) {
            peers[peer_count] = i;
            peer_count += 1;
        } else {
            const worse: usize = if (preferred(options, work[peers[0]], work[peers[1]])) 1 else 0;
            if (preferred(options, candidate, work[peers[worse]])) peers[worse] = i;
        }
    }
    return peer_count;
}

// incoming.pos_index=0 is a virtual arrival when the bench is full. It can be
// consumed by a merge without ever creating an invalid positional client object.
// No state or equipment is mutated until the caller commits this returned plan.
pub fn plan(rules: *const Rules, owned: []const Role, incoming: Role, options: Options) !Plan {
    const entry = rules.get(incoming.role_id) orelse return error.InvalidGridFightRole;
    if (incoming.star < 1 or incoming.star > entry.max_star) return error.InvalidGridFightShopStar;
    // A shop pair may supply one virtual first purchase alongside the roster;
    // its second purchase must consume it before the plan can commit.
    if (owned.len > 23) return error.GridFightBenchFull;
    var work: [24]Role = undefined;
    @memcpy(work[0..owned.len], owned);
    work[owned.len] = incoming;
    var count = owned.len + 1;
    var focus_uid = incoming.uid;
    var result = Plan{ .count = 0, .result = incoming, .incoming_added = false };
    while (true) {
        var focus: usize = 0;
        while (work[focus].uid != focus_uid) : (focus += 1) {}
        const role = work[focus];
        const current_entry = rules.get(role.role_id) orelse return error.InvalidGridFightRole;
        if (role.star >= current_entry.max_star) break;
        var peers: [2]usize = undefined;
        var peer_count = selectPeers(work[0..count], focus, options, null, &peers);
        // A complete ordinary same-ID merge retains its original selection.
        // Only fill a missing ordinary triple from an explicitly active pair.
        if (peer_count != peers.len) {
            if (partner(options, role.role_id)) |paired_id| {
                peer_count = selectPeers(work[0..count], focus, options, paired_id, &peers);
            }
        }
        if (peer_count != peers.len) break;
        const inputs = [3]Role{ role, work[peers[0]], work[peers[1]] };
        const resulting_id = if (inputs[1].role_id == inputs[2].role_id) inputs[1].role_id else inputs[0].role_id;
        const resulting_entry = rules.get(resulting_id) orelse return error.InvalidGridFightRole;
        if (role.star >= resulting_entry.max_star) break;
        // Keep a majority-identity input at its existing side/cell. A deployed
        // or better-equipped minority never forces an identity change in place.
        var survivor = if (inputs[0].role_id == resulting_id) inputs[0] else inputs[1];
        for (inputs) |candidate| {
            if (candidate.role_id == resulting_id and preferred(options, candidate, survivor)) survivor = candidate;
        }
        // Permanent growth follows the strongest input, without multiplying
        // the same node's gain by the number of copies consumed (simulation).
        for (inputs) |candidate| {
            survivor.permanent_damage = @max(survivor.permanent_damage, candidate.permanent_damage);
            survivor.portal_growth.keepStrongest(candidate.portal_growth);
        }
        survivor.star += 1;
        var removed: [2]u32 = undefined;
        var removed_count: usize = 0;
        for (inputs) |candidate| {
            if (candidate.uid == survivor.uid) continue;
            removed[removed_count] = candidate.uid;
            removed_count += 1;
        }
        result.steps[result.step_count] = .{ .inputs = inputs, .survivor = survivor, .removed = removed };
        result.step_count += 1;
        var write: usize = 0;
        for (work[0..count]) |candidate| {
            if (candidate.uid == removed[0] or candidate.uid == removed[1]) continue;
            work[write] = if (candidate.uid == survivor.uid) survivor else candidate;
            write += 1;
        }
        count = write;
        focus_uid = survivor.uid;
    }
    if (count > result.roles.len) return error.GridFightBenchFull;
    for (work[0..count]) |role| {
        if (role.pos_index == 0) return error.GridFightBenchFull;
        if (role.uid == focus_uid) result.result = role;
        if (role.uid == incoming.uid) {
            result.incoming_added = true;
        }
    }
    result.count = count;
    @memcpy(result.roles[0..count], work[0..count]);
    return result;
}
