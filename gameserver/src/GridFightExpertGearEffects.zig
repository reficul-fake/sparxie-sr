//! Authored starting-gear bundles for the Qingque and Gallagher Expert rules.
const std = @import("std");
const wire = @import("protocol").client.grid_fight;

fn chooseLegalStartingGear(current: anytype, rewards: anytype, random: std.Random, bonus_id: u32, role_id: u32) ![4]u32 {
    const rows = rewards.basic_rows orelse return error.MissingGridFightOrbCatalog;
    const params = for (rows.value) |row| {
        if (row.BonusID == bonus_id and std.mem.eql(u8, row.BonusType, "SpecificAvatarWithRandomEquip")) break row.BonusTypeParamList;
    } else return error.UnsupportedGridFightOrbReward;
    if (params.len != 4 or params[0] != role_id or params[2] == 0 or params[2] > 4) return error.UnsupportedGridFightOrbReward;
    const example = try rewards.chooseEquipment(random, params[3], false);
    const category = (try current.equipment_rules.equipment(example)).EquipCategory;
    var result = [_]u32{0} ** 4;
    // Authored data supplies role/count/category. Choose uniformly from legal,
    // distinct identities per slot so a newly granted Expert really wears all
    // three Emblems. This constrained sampling order is simulator policy.
    for (result[0..params[2]], 0..) |*selected, slot| {
        var seen: usize = 0;
        var chosen: ?u32 = null;
        for (current.equipment_rules.equipment_rows.value) |candidate| {
            if (!std.mem.eql(u8, candidate.EquipCategory, category) or std.mem.indexOfScalar(u32, result[0..slot], candidate.ID) != null) continue;
            current.equipment_rules.validateDress(candidate.ID, role_id, result[0..slot]) catch continue;
            seen += 1;
            if (random.uintLessThan(usize, seen) == 0) chosen = candidate.ID;
        }
        selected.* = chosen orelse return error.MissingGridFightEquipmentPool;
    }
    return result;
}
/// The caller performs the ordinary Expert unlock before this hook. Other
/// rule/role pairs return false and keep their existing expert_role behavior.
/// Full-bench grants store the already-resolved complete bundle, not a bare role.
pub fn grantExpertRole(state: anytype, a: std.mem.Allocator, config: anytype, rule_id: u32, role_id: u32, star: u32, source: *wire.UpdateSource) !bool {
    const bonus_id: u32 = switch (rule_id) {
        360301 => if (role_id == 1201) 12011123 else return false,
        360501 => if (role_id == 1301) 13011258 else return false,
        else => return false,
    };
    const current = if (state.active) |*value| value else return error.MissingGridFightSession;
    const rewards = config.rewards orelse return error.MissingGridFightRewards;
    // Resolve random Emblems once in inventory-owned storage. If the role must
    // wait in an Orb, these exact IDs survive retries, snapshots and saves.
    var reward = try rewards.resolveBonus(current.orbs.allocator, std.crypto.random, bonus_id);
    var owns_reward = true;
    defer if (owns_reward) reward.deinit();
    if (reward.role_id != role_id) return error.InvalidGridFightRole;
    reward.role_star = star;
    if (rule_id == 360301) reward.role_equipment = try chooseLegalStartingGear(current, &rewards, std.crypto.random, bonus_id, role_id);
    state.applyGrant(a, config, reward.first(), source) catch |err| {
        if (err != error.GridFightBenchFull) return err;
        const role = current.role_rules.get(role_id) orelse return error.InvalidGridFightRole;
        reward.orb_id = try rewards.roleOrbId(role.rarity, star);
        const orb = try state.addOrbReward(reward);
        owns_reward = false;
        try source.updates.append(.{ .payload = .{ .add_orb = .{ .uid = orb.uid, .orb_id = orb.orb_id } } });
        return true;
    };
    if (reward.extra) |values| for (values.items) |grant| try state.applyGrant(a, config, grant, source);
    return true;
}
