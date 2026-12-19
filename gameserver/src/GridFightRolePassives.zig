//! Role effects outside the client's combat callbacks.
const std = @import("std");
const Run = @import("GridFightRun.zig");
const Config = @import("GridFightConfig.zig");
const Protocol = @import("protocol").client;
const Grid = Protocol.grid_fight_battle;
const GlobalValues = @import("GridFightGlobalValues.zig");
const Equipment = @import("GridFightEquipmentEffects.zig");
const EquipmentRules = @import("GridFightEquipmentRules.zig");

const traffic_key = "GP_Avatar_Sparxie_00";

// 爆款代表作 counts every opened orb in the run, even before recruiting
// Sparxie. A pickup can itself trigger several merges. Send one final value.
pub fn onOrbOpened(current: *Run, rewards: *const Config.Rewards, orb_id: u32) void {
    const grade = rewards.orbGrade(orb_id) orelse return;
    current.pending_traffic += current.role_rules.passives.orb_traffic[grade];
}

pub fn onMerge(current: *Run, survivor: Run.Role) void {
    if (survivor.role_id != 1501 or survivor.star < 2 or survivor.star > 3) return;
    current.pending_traffic += current.role_rules.passives.star_traffic[survivor.star - 2];
}

pub fn flushTraffic(current: *Run, source: *Protocol.grid_fight.UpdateSource) !void {
    if (current.pending_traffic == 0) return;
    const total = GlobalValues.getValue(current.global_values.items, traffic_key) + current.pending_traffic;
    try GlobalValues.setValue(&current.global_values, traffic_key, total);
    try GlobalValues.appendUpdate(source, traffic_key, total);
    current.pending_traffic = 0;
}

// The battle reads traffic, but opening orbs and merging are server actions.
// A result without Sparxie must not reset traffic accumulated before entry.
pub fn applyUploadedValues(current: *Run, stats: Protocol.pve_battle_result.MGMJOPHJCNL) !void {
    const traffic = GlobalValues.getValue(current.global_values.items, traffic_key);
    try GlobalValues.replaceUploaded(&current.global_values, stats.ABHLIFEAGIG.items);
    if (traffic > GlobalValues.getValue(current.global_values.items, traffic_key))
        try GlobalValues.setValue(&current.global_values, traffic_key, traffic);
}

// Only the frozen lineup and its effective stars apply to battle drops.
pub fn topazCoinLimit(config: *const Config, grid: *const Protocol.grid_fight_battle.GridFightInfo) u32 {
    const rules = config.role_rules orelse return 0;
    for (grid.roles.items) |role| {
        if (role.role_id == 1112 and role.pos_index >= 5 and role.pos_index <= 13)
            return rules.passives.topaz_coin_limit[role.star - 1];
    }
    return 0;
}

pub fn sparxieDropLimit(current: *const Run, grid: *const Protocol.grid_fight_battle.GridFightInfo) u32 {
    for (grid.roles.items) |role| {
        if (role.role_id == 1501 and role.pos_index >= 1 and role.pos_index <= 4)
            return current.role_rules.passives.sparxie_drop_limit[role.star - 1];
    }
    return 0;
}

// 顶级流量 chooses the actual drop and its variant on the client. All
// Orb2/3/4 tasks become the same wire type 6, with the authored ID intact.
pub fn sparxieDrop(id: u32) bool {
    return switch (id) {
        100, 101, 200, 201, 300, 301, 400, 401 => true,
        else => false,
    };
}

// GridFightEquipMask.Mask_Default counts ordinary equipment and partner
// copies. Hack/Fate implants use a separate slot.
fn countsAsEquipment(current: *const Run, id: u32) !bool {
    return !EquipmentRules.isImplant((try current.equipment_rules.equipment(id)).*);
}

// 王律键. Native OnDynamicEquipmentTrigger handles additions during combat.
// This projection covers only equipment already present at battle entry.
pub fn gilgamesh(current: *const Run) !Config.RoleRules.LuckDamage {
    const deployed = current.roles[0..current.role_count];
    const star = for (deployed) |role| {
        if (role.role_id == 1509 and role.pos_index >= 1 and role.pos_index <= 13) break role.star;
    } else return .{};
    var count: u32 = 0;
    for (current.equipment.items) |item| {
        if (item.role_uid == 0) continue;
        const worn = for (deployed) |role| {
            if (role.uid == item.role_uid and role.pos_index >= 1 and role.pos_index <= 13) break true;
        } else @import("GridFightNpc.zig").isActiveOwner(current, item.role_uid);
        if (worn and try countsAsEquipment(current, item.info.item_id)) count += 1;
    }
    if (try @import("GridFightPartner.zig").copiedItemId(current) != null) count += 1;
    const bonus = current.role_rules.passives.gilgamesh[star - 1];
    return .{ .team = count * bonus.team, .own = count * bonus.own };
}

// 好戏连轴转. The native predicate at 15992C00 compares the caster's
// BattleExtInfo #102 case 1 with the target's RoleID, not its instance UID.
pub fn bindElationHero(current: *const Run, grid: *Grid.GridFightInfo) !void {
    const caster = for (grid.roles.items) |*role| {
        if (role.role_id == 8009 and role.pos_index >= 5 and role.pos_index <= 13) break role;
    } else return;
    const elation = for (grid.traits.items) |*trait| {
        if (trait.team_trait_id == 2012) break trait;
    } else return;
    var best: ?*const Grid.RoleData = null;
    var best_count: usize = 0;
    for (grid.roles.items) |*role| {
        if (!current.battle_trait_rules.isEffectRecipient(current, grid.traits.items, elation, role.role_id)) continue;
        var count: usize = 0;
        for (role.equipment.items) |item| {
            if (try countsAsEquipment(current, item.item_id)) count += 1;
        }
        // Equal counts use the earlier board position, independent of purchase order.
        if (best == null or count > best_count or (count == best_count and role.pos_index < best.?.pos_index)) {
            best = role;
            best_count = count;
        }
    }
    const target = best orelse return;
    if (caster.ext == null) caster.ext = .{};
    caster.ext.?.BIHAPBIFHKH = .{ .value = .{ .eAGPOCAGMCA = target.role_id } };
}

// 天工巧手 (15079901). Apply to the cloned battle board only. An implant
// occupies a separate slot and never competes with the temporary equipment.
pub fn prepareBlade(view: *Run, config: *const Config, seed: u32) !void {
    for (view.roles[0..view.role_count]) |role| {
        if (role.role_id != 1507 or role.pos_index < 1 or role.pos_index > 13) continue;
        var rng = std.Random.DefaultPrng.init((@as(u64, 15079901) << 32) | seed);
        var worn: [3]u32 = undefined;
        var count: usize = 0;
        for (view.equipment.items) |item| {
            if (item.role_uid != role.uid) continue;
            const row = try view.equipment_rules.equipment(item.info.item_id);
            if (EquipmentRules.isImplant(row.*)) continue;
            worn[count] = row.ID;
            count += 1;
            if (count == worn.len) break;
        }
        if (count == worn.len) {
            return @import("GridFightBattleAugments.zig").upgradeOne(view, role, worn.len, rng.random());
        }
        const item = try Equipment.recommendedEntryItem(view, config, rng.random(), role.role_id, worn[0..count]) orelse return;
        try view.equipment.append(.{
            .role_uid = role.uid,
            .info = .{ .uid = view.next_equipment_uid, .item_id = try Equipment.transformedItemId(view, item), .is_temporary = true },
        });
        view.next_equipment_uid += 1;
        return;
    }
}
