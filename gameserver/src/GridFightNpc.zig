//! NPC grid members are distinct from owned heroes and do not consume population.
const std = @import("std");
const protocol = @import("protocol").client;
const wire = protocol.grid_fight;

const employee_ids = [_]u32{ 104, 105, 106, 107, 110, 111, 113 };
const employee_emblem_count = 2;
const coin_gemi_interval_ms: i64 = 360;

pub const Entry = struct { uid: u32 = 0, npc_id: u32 = 0, pos_index: u32 = 0 };

const Timer = struct {
    action_base: u32,
    remaining: u32,

    fn tick(self: *Timer, action_base: u32) bool {
        if (self.action_base == action_base) return false;
        self.action_base = action_base;
        self.remaining -= 1;
        return self.remaining == 0;
    }
};

const Bank = struct {
    balance: u32 = 30,
    action_base: u32,
    closed: bool = false,
};

// Value-only counters follow Active snapshots and the reflected save fields.
pub const State = struct {
    retirement: ?Timer = null,
    cameo: ?Timer = null,
    cameo_finished: bool = false,
    gemi_action_base: ?u32 = null,
    coin_gemi_action_base: ?u32 = null,
    coin_gemi_coins_remaining: u32 = 0,
    coin_gemi_next_ms: i64 = 0,
    gemi_purchases: u32 = 0,
    bank: ?Bank = null,
    published_population_bonus: u32 = 0,
    employee_action_base: ?u32 = null,
    employee_emblem_uids: [employee_emblem_count]u32 = @splat(0),
};

pub fn onAcquire(current: anytype, source: anytype, id: u32) void {
    if (source != .augment) return;
    switch (id) {
        204001 => current.npc_effects.retirement = .{ .action_base = current.action_base, .remaining = 2 },
        204101 => current.npc_effects.gemi_action_base = current.action_base,
        304001 => current.npc_effects.bank = .{ .action_base = current.action_base },
        304201 => current.npc_effects.employee_action_base = current.action_base,
        331001 => {
            current.npc_effects.cameo = .{ .action_base = current.action_base, .remaining = 5 };
            current.npc_effects.cameo_finished = false;
        },
        else => {},
    }
}

fn empty(current: anytype, pos: u32) bool {
    for (current.roles[0..current.role_count]) |role| if (role.pos_index == pos) return false;
    for (current.forges[0..current.forge_count]) |forge| if (!forge.opened and forge.pos_index == pos) return false;
    for (current.npcs[0..current.npc_count]) |npc| if (npc.pos_index == pos) return false;
    return true;
}
pub fn teamPopulationBonus(current: anytype) u32 {
    // All NPCs, including raccoon employees, request one team place each.
    return @intCast(current.npc_count);
}

fn position(current: anytype) !u32 {
    for ([_]u32{ 11, 12, 13, 10, 9, 8, 7, 6, 5 }) |pos| {
        if (empty(current, pos)) return pos;
    }
    for (23..123) |pos| if (empty(current, @intCast(pos))) return @intCast(pos);
    return error.GridFightPositionOccupied;
}
pub fn info(a: std.mem.Allocator, current: anytype, npc: Entry) !wire.NpcInfo {
    var result = wire.NpcInfo.init(a);
    errdefer result.deinit();
    result.uid = npc.uid;
    result.npc_id = npc.npc_id;
    result.pos_index = npc.pos_index;
    for (current.equipment.items) |item| if (item.role_uid == npc.uid) try result.equipment_uids.append(item.info.uid);
    return result;
}
pub fn isActiveOwner(current: anytype, uid: u32) bool {
    for (current.npcs[0..current.npc_count]) |npc| {
        if (npc.uid == uid) return npc.pos_index >= 1 and npc.pos_index <= 13;
    }
    return false;
}
fn reserve(current: anytype, npc_id: u32) !Entry {
    if (current.npc_count == current.npcs.len) return error.GridFightPositionOccupied;
    // A new NPC opens one extra backend cell, up to the authored9-cell region.
    // Default6 ->7 places the first NPC in pos11 instead of unopened pos13.
    if (current.initial.player.max_back_role_num < 9) current.initial.player.max_back_role_num += 1;
    const npc = Entry{ .uid = current.next_role_uid, .npc_id = npc_id, .pos_index = try position(current) };
    current.next_role_uid += 1;
    current.npcs[current.npc_count] = npc;
    current.npc_count += 1;
    return npc;
}
fn publish(state: anytype, a: std.mem.Allocator, npc: Entry, source: *wire.UpdateSource) !void {
    const current = &state.active.?;
    var message = try info(a, current, npc);
    errdefer message.deinit();
    // Publish both limits before the client creates the NPC view.
    try state.synchronizePopulation(source);
    try source.updates.append(.{ .payload = .{ .add_npc = message } });
}
pub fn add(state: anytype, a: std.mem.Allocator, npc_id: u32, source: *wire.UpdateSource) !void {
    const current = &state.active.?;
    const npc = try reserve(current, npc_id);
    if (npc_id == 902) {
        for (0..3) |_| try equip(state, a, npc, 350701, source);
        const emblem_id = try chooseEmblem(current, std.crypto.random, &.{});
        for (0..10) |_| {
            const item = try state.addEquipment(emblem_id, 1);
            try source.updates.append(.{ .payload = .{ .items = wire.ItemUpdate.init(a) } });
            try source.updates.items[source.updates.items.len - 1].get_payload_ptr(.items).?.equipment.append((item).toWire(a));
        }
    }
    try publish(state, a, npc, source);
}
// A twin is an independent copy of one existing Peppy, not an alias to its UID.
pub fn copyPeppy(state: anytype, a: std.mem.Allocator, random: std.Random, source: *wire.UpdateSource) !void {
    const current = &state.active.?;
    var selected: ?Entry = null;
    var seen: usize = 0;
    for (current.npcs[0..current.npc_count]) |npc| {
        if (npc.npc_id < 1 or npc.npc_id > 8) continue;
        seen += 1;
        if (random.uintLessThan(usize, seen) == 0) selected = npc;
    }
    const original = selected orelse return error.InvalidGridFightChoice;
    const twin = try reserve(current, original.npc_id);
    const count = current.equipment.items.len;
    // Append-only copy keeps each original index stable if inventory reallocates.
    for (0..count) |i| {
        var item = current.equipment.items[i];
        if (item.role_uid != original.uid) continue;
        item.info.uid = current.next_equipment_uid;
        current.next_equipment_uid += 1;
        item.role_uid = twin.uid;
        if (item.dice_role_uid == original.uid) item.dice_role_uid = twin.uid;
        try current.equipment.append(item);
        if (!item.info.is_temporary) {
            @import("GridFightSmithEffects.zig").onEquipmentGained(current);
            @import("GridFightEquipmentEffects.zig").onEquipmentGained(current, item.info.uid);
        }
    }
    var target_index = count;
    for (0..count) |i| {
        const original_item = current.equipment.items[i];
        if (original_item.role_uid != original.uid) continue;
        const copied = &current.equipment.items[target_index];
        if (original_item.dice_parent_uid != 0) {
            var parent_index = count;
            for (0..count) |j| {
                const parent = current.equipment.items[j];
                if (parent.role_uid != original.uid) continue;
                if (parent.info.uid == original_item.dice_parent_uid) {
                    copied.dice_parent_uid = current.equipment.items[parent_index].info.uid;
                    break;
                }
                parent_index += 1;
            }
        }
        try source.updates.append(.{ .payload = .{ .items = wire.ItemUpdate.init(a) } });
        try source.updates.items[source.updates.items.len - 1].get_payload_ptr(.items).?.equipment.append((copied.info).toWire(a));
        target_index += 1;
    }
    try publish(state, a, twin, source);
}

pub fn addEquipped(state: anytype, a: std.mem.Allocator, npc_id: u32, item_id: u32, source: *wire.UpdateSource) !void {
    const current = &state.active.?;
    const npc = try reserve(current, npc_id);
    try equip(state, a, npc, item_id, source);
    try publish(state, a, npc, source);
}

fn equip(state: anytype, a: std.mem.Allocator, npc: Entry, item_id: u32, source: *wire.UpdateSource) !void {
    const item = try state.addEquipment(item_id, 1);
    const current = &state.active.?;
    current.equipment.items[current.equipment.items.len - 1].role_uid = npc.uid;
    try source.updates.append(.{ .payload = .{ .items = wire.ItemUpdate.init(a) } });
    try source.updates.items[source.updates.items.len - 1].get_payload_ptr(.items).?.equipment.append((item).toWire(a));
}

pub fn addWithEmblems(state: anytype, a: std.mem.Allocator, npc_id: u32, count: u32, random: std.Random, source: *wire.UpdateSource) !void {
    const current = &state.active.?;
    const npc = try reserve(current, npc_id);
    var traits = std.ArrayList(u32).init(a);
    defer traits.deinit();
    for (0..count) |_| {
        const id = try chooseEmblem(current, random, traits.items);
        const item = try state.addEquipment(id, 1);
        current.equipment.items[current.equipment.items.len - 1].role_uid = npc.uid;
        try traits.append((try current.equipment_rules.equipment(id)).EquipFuncParamList[0]);
        try source.updates.append(.{ .payload = .{ .items = wire.ItemUpdate.init(a) } });
        try source.updates.items[source.updates.items.len - 1].get_payload_ptr(.items).?.equipment.append((item).toWire(a));
    }
    // Inventory objects must exist before CreateNPC resolves their UID list.
    try publish(state, a, npc, source);
}
fn chooseEmblem(current: anytype, random: std.Random, traits: []const u32) !u32 {
    var seen: usize = 0;
    var selected: ?u32 = null;
    for (current.equipment_rules.equipment_rows.value) |item| {
        if (!std.mem.eql(u8, item.EquipCategory, "Emblem") or
            !std.mem.eql(u8, item.EquipFunc, "OriginEmblem") or item.EquipFuncParamList.len == 0 or
            std.mem.indexOfScalar(u32, traits, item.EquipFuncParamList[0]) != null) continue;
        seen += 1;
        if (random.uintLessThan(usize, seen) == 0) selected = item.ID;
    }
    return selected orelse error.MissingGridFightEquipmentPool;
}

fn rightToLeft(_: void, left: Entry, right: Entry) bool {
    return left.pos_index > right.pos_index;
}

pub fn rerollRaccoonEmblems(state: anytype, a: std.mem.Allocator, max_count: u32, random: std.Random, source: *wire.UpdateSource) !void {
    const current = &state.active.?;
    var raccoons: @TypeOf(current.npcs) = undefined;
    var count: usize = 0;
    for (current.npcs[0..current.npc_count]) |npc| {
        if (npc.npc_id < 101 or npc.npc_id > 113 or npc.pos_index < 1 or npc.pos_index > 13) continue;
        raccoons[count] = npc;
        count += 1;
    }
    std.mem.sort(Entry, raccoons[0..count], {}, rightToLeft);
    const Change = struct { index: usize, previous: @import("GridFightEquipmentInfo.zig") };
    var changes = std.ArrayList(Change).init(a);
    defer changes.deinit();
    var traits = std.ArrayList(u32).init(a);
    defer traits.deinit();
    for (raccoons[0..@min(count, max_count)]) |npc| {
        changes.clearRetainingCapacity();
        traits.clearRetainingCapacity();
        for (current.equipment.items, 0..) |*item, index| {
            if (item.role_uid != npc.uid) continue;
            const row = try current.equipment_rules.equipment(item.info.item_id);
            if (!std.mem.eql(u8, row.EquipCategory, "Emblem") or !std.mem.eql(u8, row.EquipFunc, "OriginEmblem")) continue;
            const replacement = try chooseEmblem(current, random, traits.items);
            try changes.append(.{ .index = index, .previous = item.info });
            item.info.item_id = replacement;
            try traits.append((try current.equipment_rules.equipment(replacement)).EquipFuncParamList[0]);
        }
        if (changes.items.len == 0) continue;
        // Release only the changed client references before replacing inventory
        // objects. Preserve UID/lifetime so employee-node cleanup stays valid.
        {
            var detached = try info(a, current, npc);
            errdefer detached.deinit();
            var i: usize = 0;
            while (i < detached.equipment_uids.items.len) {
                const changed = for (changes.items) |change| {
                    if (change.previous.uid == detached.equipment_uids.items[i]) break true;
                } else false;
                if (changed) {
                    _ = detached.equipment_uids.orderedRemove(i);
                } else i += 1;
            }
            try source.updates.append(.{ .payload = .{ .update_npc = detached } });
        }
        for (changes.items) |change| {
            try source.updates.append(.{ .payload = .{ .remove_items = wire.ItemUpdate.init(a) } });
            try source.updates.items[source.updates.items.len - 1].get_payload_ptr(.remove_items).?.equipment.append((change.previous).toWire(a));
            try source.updates.append(.{ .payload = .{ .items = wire.ItemUpdate.init(a) } });
            try source.updates.items[source.updates.items.len - 1].get_payload_ptr(.items).?.equipment.append((current.equipment.items[change.index].info).toWire(a));
        }
        try source.updates.append(.{ .payload = .{ .update_npc = try info(a, current, npc) } });
    }
}

fn refreshEmployeeEmblems(state: anytype, a: std.mem.Allocator, notify: *wire.SyncUpdateResultScNotify) !usize {
    const current = &state.active.?;
    if (std.mem.indexOfScalar(u32, current.augments.items, 304201) == null) return 0;
    const previous = current.npc_effects.employee_action_base;
    current.npc_effects.employee_action_base = current.action_base;
    // Saves from before this effect have no acquisition anchor.
    if (previous == null or previous.? == current.action_base) return 0;

    var employees: [employee_ids.len]Entry = undefined;
    var employee_count: usize = 0;
    for (current.npcs[0..current.npc_count]) |npc| {
        if (std.mem.indexOfScalar(u32, &employee_ids, npc.npc_id) == null) continue;
        employees[employee_count] = npc;
        employee_count += 1;
    }
    if (employee_count == 0) {
        current.npc_effects.employee_emblem_uids = @splat(0);
        return 0;
    }

    var source = wire.UpdateSource.init(a);
    errdefer source.deinit();
    source.source_kind = @enumFromInt(10);
    try source.source_args.append(304201);
    for (current.npc_effects.employee_emblem_uids) |uid| {
        for (current.equipment.items, 0..) |item, index| {
            if (item.info.uid != uid or !item.info.is_temporary) continue;
            const removed = current.equipment.orderedRemove(index);
            // Clear NPC equipment references before removing the inventory object.
            for (employees[0..employee_count]) |npc| {
                if (npc.uid == removed.role_uid) try publishEmployeeUpdate(a, current, npc, &source);
            }
            try source.updates.append(.{ .payload = .{ .remove_items = wire.ItemUpdate.init(a) } });
            try source.updates.items[source.updates.items.len - 1].get_payload_ptr(.remove_items).?.equipment.append((removed.info).toWire(a));
            break;
        }
    }

    var wearers: [employee_emblem_count]Entry = undefined;
    var traits: [employee_emblem_count]u32 = undefined;
    {
        var added = wire.ItemUpdate.init(a);
        errdefer added.deinit();
        for (&current.npc_effects.employee_emblem_uids, 0..) |*uid, index| {
            const npc = employees[std.crypto.random.uintLessThan(usize, employee_count)];
            wearers[index] = npc;
            const used_traits = if (index != 0 and npc.uid == wearers[0].uid) traits[0..index] else &.{};
            const item_id = try chooseEmblem(current, std.crypto.random, used_traits);
            traits[index] = (try current.equipment_rules.equipment(item_id)).EquipFuncParamList[0];
            const item = @import("GridFightEquipmentInfo.zig"){
                .uid = current.next_equipment_uid,
                .item_id = item_id,
                .is_temporary = true,
                .source_type = 1,
            };
            try current.equipment.append(.{ .info = item, .role_uid = npc.uid });
            current.next_equipment_uid += 1;
            uid.* = item.uid;
            try added.equipment.append((item).toWire(a));
        }
        try source.updates.append(.{ .payload = .{ .items = added } });
    }
    try publishEmployeeUpdate(a, current, wearers[0], &source);
    if (wearers[1].uid != wearers[0].uid) try publishEmployeeUpdate(a, current, wearers[1], &source);
    try notify.sources.append(source);
    return 1;
}

fn publishEmployeeUpdate(a: std.mem.Allocator, current: anytype, npc: Entry, source: *wire.UpdateSource) !void {
    var update = try info(a, current, npc);
    errdefer update.deinit();
    try source.updates.append(.{ .payload = .{ .update_npc = update } });
}

pub fn appendBattle(a: std.mem.Allocator, current: anytype, grid: *protocol.grid_fight_battle.GridFightInfo) !void {
    for (current.npcs[0..current.npc_count]) |npc| {
        if (npc.pos_index < 1 or npc.pos_index > 13) continue;
        var result = protocol.grid_fight_battle.NpcData.init(a);
        errdefer result.deinit();
        result.uid = npc.uid;
        result.npc_id = npc.npc_id;
        result.pos_index = npc.pos_index;
        for (current.equipment.items) |item| {
            if (item.role_uid != npc.uid) continue;
            var equipment = protocol.grid_fight_battle.EquipmentData.init(a);
            equipment.item_id = item.info.item_id;
            equipment.uid = item.info.uid;
            equipment.source_type = @enumFromInt(0);
            try result.equipment.append(equipment);
        }
        try grid.npcs.append(result);
    }
}

fn publishGold(state: anytype, a: std.mem.Allocator, id: u32, amount: u32, notify: *wire.SyncUpdateResultScNotify) !usize {
    if (amount == 0) return 0;
    var source = wire.UpdateSource.init(a);
    errdefer source.deinit();
    source.source_kind = @enumFromInt(10);
    try source.source_args.append(id);
    const current = &state.active.?;
    current.gold += amount;
    try source.updates.append(.{ .payload = .{ .gold_total = current.gold } });
    try notify.sources.append(source);
    return 1;
}

fn dropCarelessPeppyEmblem(a: std.mem.Allocator, current: anytype, notify: *wire.SyncUpdateResultScNotify) !usize {
    if (current.selected_portal_id != 116) return 0;
    const effects = current.effect_rules orelse return 0;
    const chance = for (effects.rules.items) |rule| {
        if (rule.source == .portal and rule.id == 116) {
            if (rule.npc_emblem_drop_chance) |value| break value;
        }
    } else return 0;
    const peppy = for (current.npcs[0..current.npc_count]) |npc| {
        if (npc.npc_id == 7) break npc;
    } else return 0;

    const random = std.crypto.random;
    if (random.float(f64) >= chance) return 0;
    var seen: usize = 0;
    var chosen: ?usize = null;
    for (current.equipment.items, 0..) |item, index| {
        if (item.role_uid != peppy.uid or item.info.is_temporary) continue;
        const row = try current.equipment_rules.equipment(item.info.item_id);
        if (!std.mem.eql(u8, row.EquipCategory, "Emblem") or !std.mem.eql(u8, row.EquipFunc, "OriginEmblem")) continue;
        seen += 1;
        if (random.uintLessThan(usize, seen) == 0) chosen = index;
    }
    const index = chosen orelse return 0;

    var source = wire.UpdateSource.init(a);
    errdefer source.deinit();
    source.source_kind = @enumFromInt(11);
    try source.source_args.append(116);
    // The original inventory object remains; UpdateNPC clears its wearer.
    current.equipment.items[index].role_uid = 0;
    errdefer current.equipment.items[index].role_uid = peppy.uid;
    {
        var update = try info(a, current, peppy);
        errdefer update.deinit();
        try source.updates.append(.{ .payload = .{ .update_npc = update } });
    }
    try notify.sources.append(source);
    return 1;
}

pub fn onBattleEnd(state: anytype, a: std.mem.Allocator, config: anytype, won: bool, result: *const protocol.grid_fight_battle.EndBattleStageNotify, notify: *wire.SyncUpdateResultScNotify) !usize {
    const current = &state.active.?;
    var applied = try dropCarelessPeppyEmblem(a, current, notify);
    if (!won) return applied;
    // Read the applied settlement, including perfect-result substitution and
    // protection. Healing after a real loss does not turn it into a no-loss win.
    const lost_hp = for (result.hp_changes.items) |change| {
        if (change.after_hp < change.before_hp) break true;
    } else false;
    if (!lost_hp and std.mem.indexOfScalar(u32, current.augments.items, 103501) != null) {
        var amount: u32 = 0;
        for (current.npcs[0..current.npc_count]) |npc| {
            if (npc.npc_id >= 1 and npc.npc_id <= 8 and isActiveOwner(current, npc.uid)) amount += 1;
        }
        applied += try publishGold(state, a, 103501, amount, notify);
    }
    if (result.is_perfect_finish and std.mem.indexOfScalar(u32, current.augments.items, 331001) != null) {
        var source = wire.UpdateSource.init(a);
        errdefer source.deinit();
        source.source_kind = @enumFromInt(10);
        try source.source_args.append(331001);
        for (current.npcs[0..current.npc_count]) |npc| {
            if (npc.npc_id != 6 or !isActiveOwner(current, npc.uid)) continue;
            const id = try config.rewards.?.chooseEquipment(std.crypto.random, 2, false);
            try equip(state, a, npc, id, &source);
            try source.updates.append(.{ .payload = .{ .update_npc = try info(a, current, npc) } });
        }
        if (source.updates.items.len != 0) {
            try notify.sources.append(source);
            applied += 1;
        } else source.deinit();
    }
    return applied;
}

fn retire(state: anytype, a: std.mem.Allocator, index: usize, source: *wire.UpdateSource) !void {
    const current = &state.active.?;
    const npc = current.npcs[index];
    // RemoveNPC does not run the hero-only equipment cleanup listener.
    // UpdateNPC(empty equips) clears client ownership without destroying gear.
    var detached = wire.NpcInfo.init(a);
    detached.uid = npc.uid;
    detached.npc_id = npc.npc_id;
    detached.pos_index = npc.pos_index;
    try source.updates.append(.{ .payload = .{ .update_npc = detached } });
    var i: usize = 0;
    while (i < current.equipment.items.len) {
        const item = &current.equipment.items[i];
        if (item.role_uid != npc.uid) {
            i += 1;
            continue;
        }
        if (item.info.is_temporary) {
            const removed = current.equipment.orderedRemove(i);
            try source.updates.append(.{ .payload = .{ .remove_items = wire.ItemUpdate.init(a) } });
            try source.updates.items[source.updates.items.len - 1].get_payload_ptr(.remove_items).?.equipment.append((removed.info).toWire(a));
        } else {
            item.role_uid = 0;
            i += 1;
        }
    }
    try source.updates.append(.{ .payload = .{ .remove_npc_uid = npc.uid } });
    std.mem.copyForwards(Entry, current.npcs[index .. current.npc_count - 1], current.npcs[index + 1 .. current.npc_count]);
    current.npc_count -= 1;
    current.npcs[current.npc_count] = .{};
}

// Run before node dice are generated, so departing NPCs do not roll a new pair.
pub fn expireMembers(state: anytype, a: std.mem.Allocator, notify: *wire.SyncUpdateResultScNotify) !usize {
    const current = &state.active.?;
    var applied: usize = 0;
    if (std.mem.indexOfScalar(u32, current.augments.items, 204001) != null) {
        if (current.npc_effects.retirement == null)
            current.npc_effects.retirement = .{ .action_base = current.action_base, .remaining = 2 };
        if (current.npc_effects.retirement.?.tick(current.action_base)) {
            current.npc_effects.retirement.?.remaining = 2;
            var chosen: ?usize = null;
            var seen: usize = 0;
            // The description explicitly includes raccoons from other strategies.
            for (current.npcs[0..current.npc_count], 0..) |npc, index| {
                if (npc.npc_id < 101 or npc.npc_id > 113) continue;
                seen += 1;
                if (std.crypto.random.uintLessThan(usize, seen) == 0) chosen = index;
            }
            if (chosen) |index| {
                var source = wire.UpdateSource.init(a);
                errdefer source.deinit();
                source.source_kind = @enumFromInt(10);
                try source.source_args.append(204001);
                try retire(state, a, index, &source);
                try notify.sources.append(source);
                applied += 1;
            }
        }
    }
    if (!current.npc_effects.cameo_finished and std.mem.indexOfScalar(u32, current.augments.items, 331001) != null) {
        if (current.npc_effects.cameo == null)
            current.npc_effects.cameo = .{ .action_base = current.action_base, .remaining = 5 };
        if (current.npc_effects.cameo.?.tick(current.action_base)) {
            current.npc_effects.cameo_finished = true;
            current.npc_effects.cameo = null;
            var source = wire.UpdateSource.init(a);
            errdefer source.deinit();
            source.source_kind = @enumFromInt(10);
            try source.source_args.append(331001);
            var i: usize = 0;
            while (i < current.npc_count) {
                const id = current.npcs[i].npc_id;
                if (id >= 1 and id <= 8) {
                    try retire(state, a, i, &source);
                } else i += 1;
            }
            if (source.updates.items.len != 0) {
                try notify.sources.append(source);
                applied += 1;
            } else source.deinit();
        }
    }
    return applied;
}

// Stable coin-Gemi source binding for finite node income and full snapshots.
pub fn coinGemiModifier(current: anytype) ?wire.Modifier {
    for (current.npcs[0..current.npc_count]) |npc| {
        if (npc.npc_id != 901) continue;
        return .{ .uid = 303201, .payload = .{ .auto_add_bonus = .{ .npc_uid = npc.uid } } };
    }
    return null;
}

fn coinGemiIncome(state: anytype, a: std.mem.Allocator, notify: *wire.SyncUpdateResultScNotify) !usize {
    const current = &state.active.?;
    const modifier = coinGemiModifier(current) orelse return 0;
    if (current.npc_effects.coin_gemi_action_base == current.action_base) return 0;
    // UpdateBefore resolves the modifier before processing the payout source.
    // Publish it in a preceding source, not inside that same payout source.
    {
        var binding = wire.UpdateSource.init(a);
        errdefer binding.deinit();
        try binding.updates.append(.{ .payload = .{ .modifier = modifier } });
        try notify.sources.append(binding);
    }
    current.npc_effects.coin_gemi_coins_remaining = 200;
    current.npc_effects.coin_gemi_next_ms = 0;
    current.npc_effects.coin_gemi_action_base = current.action_base;
    return 1;
}

pub fn resetCoinGemiClock(current: anytype, now_ms: i64) void {
    current.npc_effects.coin_gemi_next_ms = if (current.npc_effects.coin_gemi_coins_remaining != 0 and current.preparation_ready) now_ms + coin_gemi_interval_ms else 0;
}
pub fn coinGemiDue(current: anytype, now_ms: i64) bool {
    if (current.settlement_pending or !current.preparation_ready or current.npc_effects.coin_gemi_coins_remaining == 0) return false;
    if (coinGemiModifier(current) == null) return false;
    return current.npc_effects.coin_gemi_next_ms == 0 or now_ms >= current.npc_effects.coin_gemi_next_ms;
}
pub fn tickCoinGemi(state: anytype, a: std.mem.Allocator, now_ms: i64, notify: *wire.SyncUpdateResultScNotify) !void {
    const current = if (state.active) |*value| value else return;
    if (!coinGemiDue(current, now_ms)) return;
    if (current.npc_effects.coin_gemi_next_ms == 0) {
        current.npc_effects.coin_gemi_next_ms = now_ms + coin_gemi_interval_ms;
        return;
    }
    const modifier = coinGemiModifier(current).?;
    var payout = wire.UpdateSource.init(a);
    errdefer payout.deinit();
    payout.source_kind = @enumFromInt(10);
    try payout.source_args.appendSlice(&.{ 303201, modifier.uid });
    current.gold += 1;
    current.npc_effects.coin_gemi_coins_remaining -= 1;
    current.npc_effects.coin_gemi_next_ms = if (current.npc_effects.coin_gemi_coins_remaining != 0) now_ms + coin_gemi_interval_ms else 0;
    try payout.updates.append(.{ .payload = .{ .gold_total = current.gold } });
    try notify.sources.append(payout);
}

pub fn onNodeStart(state: anytype, a: std.mem.Allocator, config: anytype, notify: *wire.SyncUpdateResultScNotify) !usize {
    const coin_gemi_applied = try coinGemiIncome(state, a, notify);
    const bank_applied = try bankNode(state, a, config, notify);
    const income = try brothersIncome(state, a, notify);
    const gemi_applied = try gemiShop(state, a, config, notify);
    return coin_gemi_applied + bank_applied + income + gemi_applied + try refreshEmployeeEmblems(state, a, notify);
}

fn gemiShop(state: anytype, a: std.mem.Allocator, config: anytype, notify: *wire.SyncUpdateResultScNotify) !usize {
    const current = &state.active.?;
    if (std.mem.indexOfScalar(u32, current.augments.items, 204101) == null) return 0;
    const previous = current.npc_effects.gemi_action_base;
    current.npc_effects.gemi_action_base = current.action_base;
    // Old saves have no trustworthy node-operation history. Anchor once.
    if (previous == null or previous.? == current.action_base) return 0;
    const present = for (current.npcs[0..current.npc_count]) |npc| {
        if (npc.npc_id == 112 and isActiveOwner(current, npc.uid)) break true;
    } else false;
    if (!present or @import("GridFightTemporaryEffects.zig").shopLocked(current)) return 0;
    const Feedback = @import("GridFightShopFeedback.zig");
    const Economy = @import("GridFightEconomyEffects.zig");
    var applied: usize = 0;
    for (0..2) |round| {
        // These are explicit NPC refreshes, so ordinary shelf locks clear.
        // They do not spend free-refresh credit or progress manual-refresh effects.
        current.shop_locked = false;
        try state.refreshShopFree(config);
        if (round == 0) Feedback.neutralReplacement(current, 31);
        {
            var source = wire.UpdateSource.init(a);
            errdefer source.deinit();
            source.source_kind = @enumFromInt(10);
            try source.source_args.append(204101);
            try source.updates.append(.{ .payload = .{ .shop = try state.makeShopUpdate(a) } });
            try notify.sources.append(source);
        }
        applied += 1;
        for (0..current.shop_offers.len) |slot| {
            const offer = current.shop_offers[slot];
            if (offer.special_goods_id != 0 or current.shop_sold & (@as(u8, 1) << @as(u3, @intCast(slot))) != 0) continue;
            const held = for (current.roles[0..current.role_count]) |role| {
                if (role.pos_index >= 1 and role.pos_index <= 13 and Feedback.family(current, role.role_id) == Feedback.family(current, offer.role_id)) break true;
            } else false;
            if (!held) continue;
            const requested_indices = [_]u32{@intCast(slot)};
            const purchase = state.buyGoods(&requested_indices, .npc) catch |err| switch (err) {
                error.GridFightCoinNotEnough, error.GridFightBenchFull, error.GridFightGoodsSold, error.InvalidGridFightRole => continue,
                else => return err,
            };
            current.npc_effects.gemi_purchases += @intCast(purchase.count);
            current.shop_weights = try config.shop.?.configuredWeights(current.level, Economy.shopOptions(current, config.activity_module_id, false));
            try @import("GridFightRoleSync.zig").appendPurchase(a, state, purchase, purchase.indices[0..purchase.count], notify);
            try Economy.onPurchase(state, a, config, purchase.offers[0..purchase.count], notify);
            _ = try state.applyEffects(a, config, .level_reached, null, notify);
            _ = try synchronizeBank(state, a, notify);
        }
    }
    return applied;
}

fn bankAccount(current: anytype) ?*Bank {
    if (std.mem.indexOfScalar(u32, current.augments.items, 304001) == null) return null;
    // Existing saves acquired the NPC before bank behavior was implemented.
    if (current.npc_effects.bank == null)
        current.npc_effects.bank = .{ .action_base = current.action_base };
    return &current.npc_effects.bank.?;
}

// Simulation policy: node interest grows the separate deposit, not ordinary
// battle coin_interest. The acquisition node does not accrue interest.
fn bankNode(state: anytype, a: std.mem.Allocator, config: anytype, notify: *wire.SyncUpdateResultScNotify) !usize {
    const current = &state.active.?;
    const bank = bankAccount(current) orelse return 0;
    if (bank.closed) return 0;
    if (bank.action_base != current.action_base) {
        bank.action_base = current.action_base;
        bank.balance += 2;
    }
    const node = current.initial.node;
    if (node.chapter_id == 3 and (try config.battle_config.?.stage(node.route_id, node.chapter_id, node.section_id)).is_boss) {
        const amount = bank.balance;
        bank.balance = 0;
        bank.closed = true;
        return publishGold(state, a, 304001, amount, notify);
    }
    return synchronizeBank(state, a, notify);
}

// Shared by normal preparation publication and each NPC purchase. Top up in
// ten-coin batches until20 or exhaustion, so repeated queries cannot drain more.
pub fn synchronizeBank(state: anytype, a: std.mem.Allocator, notify: *wire.SyncUpdateResultScNotify) !usize {
    const current = if (state.active) |*value| value else return 0;
    if (state.hasLiveBattle() or current.settlement_pending) return 0;
    const bank = bankAccount(current) orelse return 0;
    if (bank.closed or bank.balance == 0 or current.gold >= 20) return 0;
    const amount = @min(bank.balance, ((20 - current.gold + 9) / 10) * 10);
    bank.balance -= amount;
    return publishGold(state, a, 304001, amount, notify);
}

fn brothersIncome(state: anytype, a: std.mem.Allocator, notify: *wire.SyncUpdateResultScNotify) !usize {
    const current = &state.active.?;
    if (std.mem.indexOfScalar(u32, current.augments.items, 304101) == null) return 0;
    var matched = std.ArrayList(u32).init(a);
    defer matched.deinit();
    for (current.npcs[0..current.npc_count]) |npc| {
        if ((npc.npc_id != 108 and npc.npc_id != 109) or !isActiveOwner(current, npc.uid)) continue;
        for (current.equipment.items) |item| {
            if (item.role_uid != npc.uid or std.mem.indexOfScalar(u32, matched.items, item.info.item_id) != null) continue;
            const shared = for (current.equipment.items) |other| {
                if (other.info.item_id != item.info.item_id) continue;
                const deployed = for (current.roles[0..current.role_count]) |role| {
                    if (role.uid == other.role_uid and role.pos_index >= 1 and role.pos_index <= 13) break true;
                } else false;
                if (deployed) break true;
            } else false;
            if (shared) try matched.append(item.info.item_id);
        }
    }
    return publishGold(state, a, 304101, @as(u32, @intCast(matched.items.len)) * 4, notify);
}
