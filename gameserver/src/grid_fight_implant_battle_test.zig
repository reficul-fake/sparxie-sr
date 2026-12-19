const std = @import("std");
const protocol = @import("protocol");
const TestWire = protocol.client.grid_fight;
const scene = protocol.client.cur_battle;
const Grid = protocol.client.grid_fight_battle;
const Config = @import("GridFightConfig.zig");
const State = @import("GridFightState.zig");
const Battle = @import("GridFightBattle.zig");
const ExpertGear = @import("GridFightExpertGearEffects.zig");
const Trial = @import("TrialState.zig");

fn battleRole(grid: Grid.GridFightInfo, uid: u32) !Grid.RoleData {
    for (grid.roles.items) |role| if (role.uid == uid) return role;
    return error.MissingImplantBattleRole;
}
fn expectEquipment(state: *const State, grid: Grid.GridFightInfo, owner: u32) !void {
    const role = try battleRole(grid, owner);
    var count: usize = 0;
    for (state.active.?.equipment.items) |item| {
        if (item.role_uid != owner) continue;
        count += 1;
        const projected = for (role.equipment.items) |entry| {
            if (entry.uid == item.info.uid) break entry;
        } else return error.MissingImplantBattleEquipment;
        try std.testing.expectEqual(item.info.item_id, projected.item_id);
        try std.testing.expectEqual(@as(u32, 0), projected.source_type);
    }
    try std.testing.expectEqual(count, role.equipment.items.len);
}
fn expectTraits(a: std.mem.Allocator, before: Grid.GridFightInfo, after: Grid.GridFightInfo) !void {
    try std.testing.expectEqual(before.traits.items.len, after.traits.items.len);
    for (before.traits.items, after.traits.items) |left, right| {
        const left_bytes = try left.encode(a);
        defer a.free(left_bytes);
        const right_bytes = try right.encode(a);
        defer a.free(right_bytes);
        try std.testing.expectEqualSlices(u8, left_bytes, right_bytes);
    }
}

test "GridFight battle projects legal Implant IDs beside three Qingque Emblems and ordinary equipment without changing traits" {
    const a = std.testing.allocator;
    var cfg = try Config.load(a, "../resources/GridFightSeasonModule.json", "../resources/GridFightDivisionInfo.json");
    defer cfg.deinit();
    cfg.bootstrap.?.test_mode.enabled = false;
    cfg.bootstrap.?.orb.all_colors = false;
    var trials = try Trial.load(a, "../resources/TrialAvatarConfig.json");
    defer trials.deinit();
    var state = State{};
    defer state.deinit();
    try state.start(a, cfg, .{ .season_id = cfg.season_id, .division_id = cfg.division_id });
    state.active.?.selected_portal_id = 109;
    try state.active.?.unlocked_experts.append(1201);
    try state.active.?.augments.append(360301);
    var gear = TestWire.UpdateSource.init(a);
    defer gear.deinit();
    try std.testing.expect(try ExpertGear.grantExpertRole(&state, a, cfg, 360301, 1201, 1, &gear));
    const qingque_uid = for (state.active.?.roles[0..state.active.?.role_count]) |*role| {
        if (role.role_id == 1201) {
            role.pos_index = 1;
            break role.uid;
        }
    } else return error.MissingImplantTestQingque;
    const ordinary = try state.addRole(1004, 2);
    for (state.active.?.roles[0..state.active.?.role_count]) |*role| if (role.uid == ordinary.role.uid) {
        role.pos_index = 2;
    };
    const normal = try state.addEquipment(350201, 9);
    _ = try state.dressEquipment(.{ .equipment_uid = normal.uid, .role_uid = ordinary.role.uid });
    var emblems: usize = 0;
    for (state.active.?.equipment.items) |item| {
        if (item.role_uid != qingque_uid) continue;
        const row = try cfg.equipment_rules.?.equipment(item.info.item_id);
        try std.testing.expectEqualStrings("Emblem", row.EquipCategory);
        try std.testing.expect(!Config.EquipmentRules.isImplant(row.*));
        emblems += 1;
    }
    try std.testing.expectEqual(@as(usize, 3), emblems);

    // Known ordinary battle projection before adding a genuine Implant.
    var baseline = try Battle.build(a, &state.active.?, &cfg, .{ .trials = &trials }, 701, 91);
    defer baseline.deinit();
    try std.testing.expectEqual(@as(usize, 2), baseline.battle_avatar_list.items.len);
    try std.testing.expectEqual(@as(usize, 3), (try battleRole(baseline.grid_fight_data.?, qingque_uid)).equipment.items.len);
    try std.testing.expectEqual(@as(usize, 1), (try battleRole(baseline.grid_fight_data.?, ordinary.role.uid)).equipment.items.len);
    const implant_row = try cfg.equipment_rules.?.equipment(352601);
    try std.testing.expect(Config.EquipmentRules.isImplant(implant_row.*));
    try std.testing.expectEqualStrings("FateEquip", implant_row.EquipCategory);
    const implant = try state.addEquipment(implant_row.ID, 1);
    // This passes production dress rules with three ordinary Emblem slots full;
    // Implant capacity is independently checked by EquipmentRules.
    _ = try state.dressEquipment(.{ .equipment_uid = implant.uid, .role_uid = qingque_uid });
    const inventory_count = state.active.?.equipment.items.len;
    var battle = try Battle.build(a, &state.active.?, &cfg, .{ .trials = &trials }, 702, 92);
    defer battle.deinit();
    const grid = battle.grid_fight_data.?;
    try std.testing.expectEqual(@as(usize, 2), grid.roles.items.len);
    try std.testing.expectEqual(@as(usize, 4), (try battleRole(grid, qingque_uid)).equipment.items.len);
    try expectEquipment(&state, grid, qingque_uid);
    try expectEquipment(&state, grid, ordinary.role.uid);
    try expectTraits(a, baseline.grid_fight_data.?, grid);
    try std.testing.expectEqual(inventory_count, state.active.?.equipment.items.len);

    const bytes = try battle.encode(a);
    defer a.free(bytes);
    var decoded = try scene.SceneBattleInfo.decode(bytes, a);
    defer decoded.deinit();
    try std.testing.expectEqual(@as(u32, 702), decoded.battle_id);
    try std.testing.expect(decoded.grid_fight_data != null and decoded.grid_fight_data.?.context != null);
    try expectEquipment(&state, decoded.grid_fight_data.?, qingque_uid);
    try expectEquipment(&state, decoded.grid_fight_data.?, ordinary.role.uid);
    try expectTraits(a, grid, decoded.grid_fight_data.?);
    var copied = try scene.copy(a, decoded);
    defer copied.deinit();
    try expectEquipment(&state, copied.grid_fight_data.?, qingque_uid);
    try expectEquipment(&state, copied.grid_fight_data.?, ordinary.role.uid);
}
