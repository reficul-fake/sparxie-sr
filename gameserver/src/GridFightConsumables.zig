const std = @import("std");
const Json = @import("data/json_resource.zig");
const State = @import("GridFightState.zig");
const Config = @import("GridFightConfig.zig");
const wire = @import("protocol").client.grid_fight;
const Self = @This();
pub const Row = struct { ID: u32, ConsumableRule: []const u8 = "Remove", ConsumableParamList: []const u32, IfStack: bool, IfConsume: bool };
const Recommend = struct { RoleID: u32, FrontBackType: []const u8, FirstRecommendEquipList: []const u32, SecondRecommendEquipList: []const u32 };
rows: std.json.Parsed([]const Row),
recommend: std.json.Parsed([]const Recommend),
pub fn load(a: std.mem.Allocator, dir: []const u8) !Self {
    const p = try std.fs.path.join(a, &.{ dir, "GridFightConsumables.json" });
    defer a.free(p);
    const rows = try Json.load([]const Row, a, p);
    errdefer rows.deinit();
    const q = try std.fs.path.join(a, &.{ dir, "GridFightRoleRecommendEquip.json" });
    defer a.free(q);
    return .{ .rows = rows, .recommend = try Json.load([]const Recommend, a, q) };
}
pub fn deinit(self: *Self) void {
    self.rows.deinit();
    self.recommend.deinit();
}
pub fn get(self: *const Self, id: u32) ?Row {
    for (self.rows.value) |row| if (row.ID == id) return row;
    return null;
}
fn role(state: *State, uid: u32) !State.Role {
    for (state.active.?.roles[0..state.active.?.role_count]) |entry| if (entry.uid == uid) return entry;
    return error.InvalidGridFightRole;
}
fn appendRole(state: *State, a: std.mem.Allocator, source: *wire.UpdateSource, value: State.Role) !void {
    try source.updates.append(.{ .payload = .{ .update_role = try state.makeRole(a, value) } });
}
fn equipment(state: *State, uid: u32) !usize {
    for (state.active.?.equipment.items, 0..) |item, i| if (item.info.uid == uid) return i;
    return error.InvalidGridFightEquipment;
}
fn canRollEquipment(current: *const State.Active, item: State.Equipment) !bool {
    if (item.info.is_temporary) return false;
    const entry = try current.equipment_rules.equipment(item.info.item_id);
    // Native CanBeRoll (D05BE80) excludes implants and category bits 4/11/12.
    return !@import("GridFightEquipmentRules.zig").isImplant(entry.*) and
        !std.mem.eql(u8, entry.EquipCategory, "Crown") and
        !std.mem.eql(u8, entry.EquipCategory, "Trash") and
        !std.mem.eql(u8, entry.EquipCategory, "GoldTrash");
}
fn transformEquipment(state: *State, a: std.mem.Allocator, config: Config, uid: u32, consumable_id: u32, source: *wire.UpdateSource, upgrade: bool, keep_wearer: bool) !void {
    const current = &state.active.?;
    const slot = try equipment(state, uid);
    const old = current.equipment.items[slot];
    if (upgrade and old.info.is_temporary) return error.GridFightEquipmentCannotDress;
    var next_id: u32 = 0;
    if (upgrade) next_id = try current.equipment_rules.upgradeResult(old.info.item_id) else {
        if (!try canRollEquipment(current, old)) return error.GridFightEquipmentCannotDress;
        const old_row = try current.equipment_rules.equipment(old.info.item_id);
        var seen: usize = 0;
        for (current.equipment_rules.equipment_rows.value) |candidate| {
            if (candidate.ID == old.info.item_id or !std.mem.eql(u8, candidate.EquipCategory, old_row.EquipCategory)) continue;
            seen += 1;
            if (std.crypto.random.uintLessThan(usize, seen) == 0) next_id = candidate.ID;
        }
        if (try @import("GridFightEquipmentEffects.zig").rollResult(current, std.crypto.random, consumable_id, old.info.item_id)) |special| next_id = special;
        if (next_id == 0) return error.InvalidGridFightConsumable;
    }
    _ = current.equipment.orderedRemove(slot);
    try source.updates.append(.{ .payload = .{ .remove_items = wire.ItemUpdate.init(a) } });
    try source.updates.items[source.updates.items.len - 1].get_payload_ptr(.remove_items).?.equipment.append(old.info.toWire(a));
    const item = try state.grantEquipment(a, config, next_id, source, .ordinary);
    if (keep_wearer and old.role_uid != 0) {
        if (item) |created| _ = state.dressEquipment(.{ .equipment_uid = created.uid, .role_uid = old.role_uid }) catch {};
    }
}
pub fn apply(self: *const Self, state: *State, a: std.mem.Allocator, config: Config, req: wire.UseConsumableCsReq, source: *wire.UpdateSource) !void {
    const current = if (state.active) |*value| value else return error.MissingGridFightSession;
    if (state.hasLiveBattle() or current.settlement_pending) return error.InvalidGridFightChoice;
    const row = self.get(req.item_id) orelse return error.InvalidGridFightConsumable;
    const index = for (current.consumables.items, 0..) |item, i| {
        if (item.item_id == req.item_id and item.group_id == req.group_id and item.count > 0 and item.delay_round == 0) break i;
    } else return error.InvalidGridFightConsumable;
    const target = req.target orelse return error.InvalidGridFightConsumable;
    if (std.mem.eql(u8, row.ConsumableRule, "Remove")) {
        const selected = try role(state, (target.get_payload(.remove) orelse return error.InvalidGridFightConsumable).role_uid);
        for (current.equipment.items) |*item| if (item.role_uid == selected.uid) {
            item.role_uid = 0;
        };
        try appendRole(state, a, source, selected);
    } else if (std.mem.eql(u8, row.ConsumableRule, "Upgrade") or std.mem.eql(u8, row.ConsumableRule, "Roll")) {
        const upgrade = std.mem.eql(u8, row.ConsumableRule, "Upgrade");
        if (!upgrade) {
            const selected = target.get_payload(.roll) orelse return error.InvalidGridFightConsumable;
            if (selected.equipment_uid == 0) {
                const owner = try role(state, selected.role_uid);
                var uids = std.ArrayList(u32).init(a);
                defer uids.deinit();
                for (current.equipment.items) |item| {
                    if (item.role_uid != owner.uid) continue;
                    if (!try canRollEquipment(current, item)) continue;
                    try uids.append(item.info.uid);
                }
                if (uids.items.len == 0) return error.InvalidGridFightConsumable;
                // A role target removes and reforges eligible equipment. Freeze
                // UIDs before grants append or replace inventory entries.
                for (uids.items) |uid| try transformEquipment(state, a, config, uid, req.item_id, source, false, false);
                try appendRole(state, a, source, owner);
            } else {
                const old = current.equipment.items[try equipment(state, selected.equipment_uid)];
                if (selected.role_uid != old.role_uid) return error.InvalidGridFightConsumable;
                try transformEquipment(state, a, config, selected.equipment_uid, req.item_id, source, false, true);
                if (old.role_uid != 0) try appendRole(state, a, source, try role(state, old.role_uid));
            }
        } else {
            const selected = target.get_payload(.upgrade) orelse return error.InvalidGridFightConsumable;
            const old = current.equipment.items[try equipment(state, selected.equipment_uid)];
            try transformEquipment(state, a, config, selected.equipment_uid, req.item_id, source, true, true);
            if (old.role_uid != 0) try appendRole(state, a, source, try role(state, old.role_uid));
        }
    } else if (std.mem.eql(u8, row.ConsumableRule, "Copy")) {
        const selected = try role(state, (target.get_payload(.copy) orelse return error.InvalidGridFightConsumable).role_uid);
        const entry = current.role_rules.get(selected.role_id).?;
        if (row.ConsumableParamList.len != 2 or entry.rarity > row.ConsumableParamList[0]) return error.InvalidGridFightConsumable;
        try state.appendRoleGrant(a, source, try state.addRole(selected.role_id, row.ConsumableParamList[1]));
    } else if (std.mem.eql(u8, row.ConsumableRule, "GainRecommendEquip")) {
        const selected = try role(state, (target.get_payload(.recommend) orelse return error.InvalidGridFightConsumable).role_uid);
        const front = config.battle_config.?.role(selected.role_id) catch return error.InvalidGridFightRole;
        const choices = for (self.recommend.value) |entry| {
            if (entry.RoleID == selected.role_id and std.mem.eql(u8, entry.FrontBackType, front.FrontBackType)) break entry;
        } else return error.InvalidGridFightConsumable;
        var ids = std.ArrayList(u32).init(a);
        defer ids.deinit();
        for ([_][]const u32{ choices.FirstRecommendEquipList, choices.SecondRecommendEquipList }) |pool| for (pool) |id| {
            if (std.mem.indexOfScalar(u32, ids.items, id) == null) try ids.append(id);
        };
        if (row.ConsumableParamList.len != 1 or ids.items.len < row.ConsumableParamList[0]) return error.InvalidGridFightConsumable;
        std.crypto.random.shuffle(u32, ids.items);
        try @import("GridFightEquipmentChoices.zig").begin(state, a, ids.items[0..row.ConsumableParamList[0]], source);
    } else return error.InvalidGridFightConsumable;
    if (row.IfConsume) {
        current.consumables.items[index].count -= 1;
        const updated = current.consumables.items[index];
        try State.appendConsumable(a, source, updated, -1);
        if (updated.count == 0) _ = current.consumables.orderedRemove(index);
    }
}
