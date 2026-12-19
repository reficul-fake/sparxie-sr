//! Equipment transformations backed by the 4.5.51 craft and upgrade tables.
//! Callers keep their ordinary active-state snapshot through the whole action.
const std = @import("std");
const wire = @import("protocol").client.grid_fight;

pub const State = struct {
    gold_bag_bonus_paid: bool = false,
    gold_bag_bonus_coins_remaining: u32 = 0,
    gold_bag_bonus_next_ms: i64 = 0,
    gold_bag_bonus_equipment_uid: u32 = 0,
    gold_bag_income: u32 = 1,
};

const gold_bag_id: u32 = 352201;
const gold_bag_interval_ms: i64 = 360;
const gold_bag_stagger_ms: i64 = 120;

// A real new bag starts its clock after preparation publishes the owned item.
// Moving or selling its wearer does not count as another acquisition.
pub fn onEquipmentGained(current: anytype, uid: u32) void {
    for (current.equipment.items) |*item| {
        if (item.info.uid == uid and item.info.item_id == gold_bag_id and !item.info.is_temporary) {
            item.gold_bag_coins_remaining = 15;
            item.gold_bag_next_ms = 0;
            current.equipment_effects.gold_bag_income = 1;
            return;
        }
    }
}

fn appendBagGold(current: anytype, a: std.mem.Allocator, notify: *wire.SyncUpdateResultScNotify, uid: u32, amount: u32) !void {
    var source = wire.UpdateSource.init(a);
    errdefer source.deinit();
    source.source_kind = @enumFromInt(23); // EquipModifier: item ID, equipment UID, modifier UID.
    try source.source_args.appendSlice(&.{ gold_bag_id, uid, 0 });
    current.gold += amount;
    try source.updates.append(.{ .payload = .{ .gold_total = current.gold } });
    try notify.sources.append(source);
}

pub fn resetGoldBagClocks(current: anytype, now_ms: i64) void {
    current.equipment_effects.gold_bag_income = 1;
    current.equipment_effects.gold_bag_bonus_next_ms = if (current.equipment_effects.gold_bag_bonus_coins_remaining != 0 and current.preparation_ready) now_ms + gold_bag_interval_ms else 0;
    var delay: i64 = 0;
    for (current.equipment.items) |*item| {
        if (item.info.item_id != gold_bag_id or item.info.is_temporary or item.gold_bag_coins_remaining == 0) continue;
        item.gold_bag_next_ms = if (current.preparation_ready) now_ms + gold_bag_interval_ms + delay else 0;
        delay += gold_bag_stagger_ms;
    }
}

pub fn goldBagsDue(current: anytype, now_ms: i64) bool {
    if (current.settlement_pending) return false;
    if (current.equipment_effects.gold_bag_bonus_coins_remaining != 0) {
        if (current.equipment_effects.gold_bag_bonus_next_ms == 0) {
            if (current.preparation_ready) return true;
        } else if (now_ms >= current.equipment_effects.gold_bag_bonus_next_ms) return true;
    }
    if (current.equipment_effects.gold_bag_income == 0) return false;
    for (current.equipment.items) |item| {
        if (item.info.item_id != gold_bag_id or item.info.is_temporary or item.gold_bag_coins_remaining == 0) continue;
        if (item.gold_bag_next_ms == 0) {
            if (current.preparation_ready) return true;
        } else if (now_ms >= item.gold_bag_next_ms) return true;
    }
    return false;
}

// Millisecond deadlines pace ordinary one-coin and bonus two-coin payouts.
// No catch-up burst, and each bag's clock clears when its balance reaches zero.
pub fn tickGoldBags(state: anytype, a: std.mem.Allocator, now_ms: i64, notify: *wire.SyncUpdateResultScNotify) !void {
    const current = if (state.active) |*value| value else return;
    if (current.settlement_pending) return;
    var delay: i64 = 0;
    for (current.equipment.items) |*item| {
        if (item.info.item_id != gold_bag_id or item.info.is_temporary or item.gold_bag_coins_remaining == 0) continue;
        if (item.gold_bag_next_ms == 0) {
            if (current.preparation_ready) {
                item.gold_bag_next_ms = now_ms + gold_bag_interval_ms + delay;
                delay += gold_bag_stagger_ms;
            }
            continue;
        }
        if (now_ms < item.gold_bag_next_ms) continue;
        const amount = @min(current.equipment_effects.gold_bag_income, item.gold_bag_coins_remaining);
        try appendBagGold(current, a, notify, item.info.uid, amount);
        item.gold_bag_coins_remaining -= amount;
        item.gold_bag_next_ms = if (item.gold_bag_coins_remaining != 0) now_ms + gold_bag_interval_ms else 0;
    }
    const effects = &current.equipment_effects;
    if (effects.gold_bag_bonus_coins_remaining == 0) return;
    if (effects.gold_bag_bonus_next_ms == 0) {
        if (current.preparation_ready) effects.gold_bag_bonus_next_ms = now_ms + gold_bag_interval_ms;
        return;
    }
    if (now_ms < effects.gold_bag_bonus_next_ms) return;
    const amount = @min(@as(u32, 2), effects.gold_bag_bonus_coins_remaining);
    try appendBagGold(current, a, notify, effects.gold_bag_bonus_equipment_uid, amount);
    effects.gold_bag_bonus_coins_remaining -= amount;
    effects.gold_bag_bonus_next_ms = if (effects.gold_bag_bonus_coins_remaining != 0) now_ms + gold_bag_interval_ms else 0;
}

// Claim once when three bags share a wearer; the existing clock pays the bonus.
pub fn synchronizeGoldBags(state: anytype, a: std.mem.Allocator, notify: *wire.SyncUpdateResultScNotify) !void {
    _ = a;
    _ = notify;
    const current = if (state.active) |*value| value else return;
    if (!current.preparation_ready) return;
    if (current.equipment_effects.gold_bag_bonus_paid) return;
    for (current.roles[0..current.role_count]) |role| {
        var count: usize = 0;
        var last_uid: u32 = 0;
        for (current.equipment.items) |item| {
            if (item.info.is_temporary or item.info.item_id != gold_bag_id or item.role_uid != role.uid) continue;
            count += 1;
            last_uid = item.info.uid;
        }
        if (count < 3) continue;
        current.equipment_effects.gold_bag_bonus_paid = true;
        current.equipment_effects.gold_bag_bonus_coins_remaining = 300;
        current.equipment_effects.gold_bag_bonus_next_ms = 0;
        current.equipment_effects.gold_bag_bonus_equipment_uid = last_uid;
        return;
    }
}

fn owns(current: anytype, id: u32) bool {
    return std.mem.indexOfScalar(u32, current.augments.items, id) != null;
}

fn category(rules: anytype, id: u32, name: []const u8) !bool {
    return std.mem.eql(u8, (try rules.equipment(id)).EquipCategory, name);
}

fn equipmentIndex(current: anytype, uid: u32) ?usize {
    for (current.equipment.items, 0..) |item, i| if (item.info.uid == uid) return i;
    return null;
}

fn roleByUid(current: anytype, uid: u32) !@TypeOf(current.roles[0]) {
    for (current.roles[0..current.role_count]) |role| if (role.uid == uid) return role;
    return error.InvalidGridFightRole;
}

fn appendEquipment(a: std.mem.Allocator, source: *wire.UpdateSource, info: @import("GridFightEquipmentInfo.zig"), removed: bool) !void {
    if (removed) {
        try source.updates.append(.{ .payload = .{ .remove_items = wire.ItemUpdate.init(a) } });
        try source.updates.items[source.updates.items.len - 1].get_payload_ptr(.remove_items).?.equipment.append((info).toWire(a));
    } else {
        try source.updates.append(.{ .payload = .{ .items = wire.ItemUpdate.init(a) } });
        try source.updates.items[source.updates.items.len - 1].get_payload_ptr(.items).?.equipment.append((info).toWire(a));
    }
}

fn appendToken(state: anytype, a: std.mem.Allocator, config: anytype, source: *wire.UpdateSource) !void {
    const item = try state.addConsumable(config, 350107);
    try source.updates.append(.{ .payload = .{ .items = wire.ItemUpdate.init(a) } });
    try source.updates.items[source.updates.items.len - 1].get_payload_ptr(.items).?.consumables.append(.{
        .item_id = item.item_id,
        .group_id = item.group_id,
        .count = item.count,
        .delay_round = item.delay_round,
        .change = 1,
    });
}

pub const decomposer_item_id: u32 = 35030507;

/// Resolve before validation/creation/dressing, including confirmed reward
/// choices. 331801 unifies Craftable identity; it does not replace other tiers.
pub fn transformedItemId(current: anytype, item_id: u32) !u32 {
    const resolved = try @import("GridFightEndorsement.zig").transformItemId(current, item_id);
    if (!owns(current, 331801) or !try category(&current.equipment_rules, resolved, "Craftable")) return resolved;
    if (!try category(&current.equipment_rules, decomposer_item_id, "Craftable")) return error.InvalidGridFightEquipment;
    return decomposer_item_id;
}

fn revalidateConverted(current: anytype, index: usize) !void {
    const uid = current.equipment.items[index].role_uid;
    if (uid == 0) return;
    const role = try roleByUid(current, uid);
    var worn: [4]u32 = undefined;
    var count: usize = 0;
    for (current.equipment.items, 0..) |item, other| {
        if (item.info.is_temporary or other == index or item.role_uid != uid) continue;
        if (count == worn.len) return error.GridFightEquipmentSlotsFull;
        worn[count] = item.info.item_id;
        count += 1;
    }
    current.equipment_rules.validateDress(current.equipment.items[index].info.item_id, role.role_id, worn[0..count]) catch {
        // An attachment that cannot legally keep its slot stays owned in bag.
        current.equipment.items[index].role_uid = 0;
    };
}

/// Called by331801 acquisition. Replace all identities before validating worn
/// equipment, retain UID/source, then refresh affected roles after item deltas.
pub fn convertOwnedAdvanced(state: anytype, a: std.mem.Allocator, source: *wire.UpdateSource) !usize {
    const current = if (state.active) |*value| value else return error.MissingGridFightSession;
    if (!owns(current, 331801)) return 0;
    const Conversion = struct { index: usize, old: @import("GridFightEquipmentInfo.zig"), role_uid: u32 };
    var converted = std.ArrayList(Conversion).init(a);
    defer converted.deinit();
    for (current.equipment.items, 0..) |item, index| {
        if (item.info.is_temporary) continue;
        const id = try transformedItemId(current, item.info.item_id);
        if (id != item.info.item_id) try converted.append(.{ .index = index, .old = item.info, .role_uid = item.role_uid });
    }
    for (converted.items) |item| current.equipment.items[item.index].info.item_id = decomposer_item_id;
    for (converted.items) |item| try revalidateConverted(current, item.index);
    for (converted.items) |item| {
        try appendEquipment(a, source, item.old, true);
        try appendEquipment(a, source, current.equipment.items[item.index].info, false);
    }
    for (converted.items, 0..) |item, index| {
        if (item.role_uid == 0) continue;
        const already_updated = for (converted.items[0..index]) |previous| {
            if (previous.role_uid == item.role_uid) break true;
        } else false;
        if (!already_updated) try source.updates.append(.{ .payload = .{ .update_role = try state.makeRole(a, try roleByUid(current, item.role_uid)) } });
    }
    return converted.items.len;
}

/// Ordinary newly gained Craftable equipment, including craft results. Explicit
/// simulator priority:331801 beats231601, and35030507 is terminal under331801.
/// Callers that resolve transformedItemId first retain their normal dress path.
pub fn replaceAdvancedGrant(state: anytype, a: std.mem.Allocator, config: anytype, item_id: u32, source: *wire.UpdateSource) !bool {
    const current = if (state.active) |*value| value else return error.MissingGridFightSession;
    if ((!owns(current, 331801) and !owns(current, 231601)) or !try category(&current.equipment_rules, item_id, "Craftable")) return false;
    if (owns(current, 331801)) {
        // State.addEquipment resolves the identity before creation. Continue the
        // caller's normal creation/dress path instead of consuming it as token.
        _ = try transformedItemId(current, item_id);
        return false;
    }
    try appendToken(state, a, config, source);
    return true;
}

/// Equipment created before its delta MUST still be unpublished. A true result
/// means this hook published the replacement (or token), so omit the old delta.
///331801 preserves an unpublished item's UID and legal owner;231601 removes it.
pub fn onEquipmentGranted(state: anytype, a: std.mem.Allocator, config: anytype, item: @import("GridFightEquipmentInfo.zig"), source: *wire.UpdateSource) !bool {
    if (item.is_temporary) return false;
    const current = if (state.active) |*value| value else return error.MissingGridFightSession;
    try @import("GridFightFateEquipment.zig").onGained(state, a, config, item, source);
    if ((!owns(current, 331801) and !owns(current, 231601)) or !try category(&current.equipment_rules, item.item_id, "Craftable")) return false;
    if (owns(current, 331801) and item.item_id == decomposer_item_id) return false;
    const index = equipmentIndex(current, item.uid) orelse return error.InvalidGridFightEquipment;
    if (current.equipment.items[index].info.is_temporary) return false;
    if (owns(current, 331801)) {
        const role_uid = current.equipment.items[index].role_uid;
        current.equipment.items[index].info.item_id = try transformedItemId(current, item.item_id);
        try revalidateConverted(current, index);
        try appendEquipment(a, source, current.equipment.items[index].info, false);
        if (role_uid != 0) try source.updates.append(.{ .payload = .{ .update_role = try state.makeRole(a, try roleByUid(current, role_uid)) } });
        return true;
    }
    try appendToken(state, a, config, source);
    _ = current.equipment.orderedRemove(index);
    return true;
}
fn splitRecipe(rules: anytype, id: u32) ![2]u32 {
    for (rules.craft_rows.value) |recipe| {
        if (recipe.CraftEquipID != id or recipe.CostEquipList.len != 2) continue;
        if (!try category(rules, recipe.CostEquipList[0], "Basic") or
            !try category(rules, recipe.CostEquipList[1], "Basic")) continue;
        return .{ recipe.CostEquipList[0], recipe.CostEquipList[1] };
    }
    return error.InvalidGridFightCraft;
}

/// 230701/230702: call after a successful recycleRole, passing equipment from
/// that action's independent snapshot. Current ownership is already unbound;
/// the snapshot identifies only items that were actually worn by the seller.
/// Bag gear, other roles, Emblems and Radiant equipment remain owned as before.
pub fn onRoleSold(state: anytype, a: std.mem.Allocator, config: anytype, sold_uid: u32, previous_equipment: anytype, source: *wire.UpdateSource) !usize {
    const current = if (state.active) |*value| value else return error.MissingGridFightSession;
    if (!owns(current, 230701) and !owns(current, 230702)) return 0;
    // Validate every selected recipe before consuming any item.
    for (previous_equipment) |old| {
        if (old.info.is_temporary or old.role_uid != sold_uid or !try category(&current.equipment_rules, old.info.item_id, "Craftable")) continue;
        const index = equipmentIndex(current, old.info.uid) orelse continue;
        if (current.equipment.items[index].role_uid != 0) continue;
        _ = try splitRecipe(&current.equipment_rules, old.info.item_id);
    }
    var count: usize = 0;
    for (previous_equipment) |old| {
        if (old.info.is_temporary or old.role_uid != sold_uid or !try category(&current.equipment_rules, old.info.item_id, "Craftable")) continue;
        const index = equipmentIndex(current, old.info.uid) orelse continue;
        if (current.equipment.items[index].role_uid != 0) continue;
        const recipe = try splitRecipe(&current.equipment_rules, old.info.item_id);
        _ = current.equipment.orderedRemove(index);
        try appendEquipment(a, source, old.info, true);
        for (recipe) |ingredient| try state.applyGrant(a, config, .{ .item_id = ingredient }, source);
        count += 1;
    }
    return count;
}

/// 332301: try before ordinary dressEquipment. Fusion validates the resulting
/// Radiant item, so Unique and three occupied slots do not block the duplicate
/// ingredient that is immediately consumed. A true result completes the dress.
pub fn fuseDress(state: anytype, a: std.mem.Allocator, request: wire.EquipDressCsReq, source: *wire.UpdateSource) !bool {
    const current = if (state.active) |*value| value else return error.MissingGridFightSession;
    if (!owns(current, 332301)) return false;
    const incoming_index = equipmentIndex(current, request.equipment_uid) orelse return error.InvalidGridFightEquipment;
    const incoming = current.equipment.items[incoming_index];
    if (incoming.info.is_temporary) return error.GridFightEquipmentCannotDress;
    const target = try roleByUid(current, request.role_uid);
    if (incoming.role_uid == target.uid) return error.GridFightEquipmentAlreadyDressed;
    if (!try category(&current.equipment_rules, incoming.info.item_id, "Craftable")) return false;
    const matched = for (current.equipment.items) |item| {
        if (!item.info.is_temporary and item.role_uid == target.uid and item.info.item_id == incoming.info.item_id and item.info.uid != incoming.info.uid) break item;
    } else return false;
    const result_id = try current.equipment_rules.upgradeResult(incoming.info.item_id);
    if (!try category(&current.equipment_rules, result_id, "Radiant")) return error.InvalidGridFightEquipmentUpgrade;
    var worn: [4]u32 = undefined;
    var worn_count: usize = 0;
    for (current.equipment.items) |item| {
        if (item.info.is_temporary or item.role_uid != target.uid or item.info.uid == incoming.info.uid or item.info.uid == matched.info.uid) continue;
        if (worn_count == worn.len) return error.GridFightEquipmentSlotsFull;
        worn[worn_count] = item.info.item_id;
        worn_count += 1;
    }
    try current.equipment_rules.validateDress(result_id, target.role_id, worn[0..worn_count]);
    // Copy both values above: orderedRemove can move the underlying entries.
    for ([_]u32{ incoming.info.uid, matched.info.uid }) |uid| {
        const index = equipmentIndex(current, uid) orelse return error.InvalidGridFightEquipment;
        _ = current.equipment.orderedRemove(index);
    }
    const result = try state.addEquipment(result_id, 5); // Existing Craft source.
    current.equipment.items[current.equipment.items.len - 1].role_uid = target.uid;
    try appendEquipment(a, source, incoming.info, true);
    try appendEquipment(a, source, matched.info, true);
    try appendEquipment(a, source, result, false);
    if (incoming.role_uid != 0) {
        const previous = try roleByUid(current, incoming.role_uid);
        try source.updates.append(.{ .payload = .{ .update_role = try state.makeRole(a, previous) } });
    }
    try source.updates.append(.{ .payload = .{ .update_role = try state.makeRole(a, target) } });
    return true;
}

/// 230801 upgrades only a 350103 Roll applied to Basic equipment. Null leaves
/// the existing same-category reforge behavior in charge. Sampling stays uniform
/// like the ordinary Roll implementation and uses the full authored category.
pub fn rollResult(current: anytype, random: std.Random, consumable_id: u32, item_id: u32) !?u32 {
    if (consumable_id != 350103 or !owns(current, 230801) or !try category(&current.equipment_rules, item_id, "Basic")) return null;
    var result: ?u32 = null;
    var seen: usize = 0;
    for (current.equipment_rules.equipment_rows.value) |candidate| {
        if (!std.mem.eql(u8, candidate.EquipCategory, "Craftable")) continue;
        seen += 1;
        if (random.uintLessThan(usize, seen) == 0) result = candidate.ID;
    }
    return result orelse error.InvalidGridFightConsumable;
}

/// Both dice fill the remaining two ordinary slots; generated equipment is
/// temporary inventory, not an equipment acquisition or a craft reward.
fn diceCategory(row: anytype) ?[]const u8 {
    if (std.mem.eql(u8, row.EquipFunc, "CraftableThiefGlove")) return "Craftable";
    if (std.mem.eql(u8, row.EquipFunc, "RadiantThiefGlove")) return "Radiant";
    return null;
}

fn diceRecommended(config: anytype, role_id: u32, item_id: u32) !bool {
    const role = try config.battle_config.?.role(role_id);
    for (config.consumables.?.recommend.value) |entry| {
        if (entry.RoleID != role_id or !std.mem.eql(u8, entry.FrontBackType, role.FrontBackType)) continue;
        return std.mem.indexOfScalar(u32, entry.FirstRecommendEquipList, item_id) != null or
            std.mem.indexOfScalar(u32, entry.SecondRecommendEquipList, item_id) != null;
    }
    return false;
}

pub fn recommendedEntryItem(current: anytype, config: anytype, random: std.Random, role_id: u32, worn: []const u32) !?u32 {
    var selected: ?u32 = null;
    var seen: usize = 0;
    // Iterate the equipment catalog so repeated recommendation-list entries
    // do not receive extra tickets. The same recommendation lookup as dice
    // joins both authored lists for the role's actual FrontBackType.
    for (current.equipment_rules.equipment_rows.value) |candidate| {
        if (!std.mem.eql(u8, candidate.EquipCategory, "Craftable") or
            !try diceRecommended(config, role_id, candidate.ID)) continue;
        const final_id = try transformedItemId(current, candidate.ID);
        current.equipment_rules.validateDress(final_id, role_id, worn) catch continue;
        seen += 1;
        if (random.uintLessThan(usize, seen) == 0) selected = candidate.ID;
    }
    return selected;
}

///331301: invoke only for the first accepted battle entry, within its existing
///Active rollback and before freezing the battle payload. Resume/replayed
///battle paths must not invoke this hook. The caller passes the authored
///EffectParamList[0]/[1] (currently2 equipment, up to4 deployed roles).
///Uniform eligible recipients and uniform legal recommended identities are
///simulator policy. Equipment persists; wearing the third item removes normal
///eligibility next time without a separate per-role or per-node timer.
pub fn onBattleEntry(state: anytype, a: std.mem.Allocator, config: anytype, random: std.Random, required_equipment: u32, limit: u32, notify: *wire.SyncUpdateResultScNotify) !usize {
    const current = if (state.active) |*value| value else return error.MissingGridFightSession;
    if (!owns(current, 331301) or limit == 0) return 0;
    const Candidate = struct { role_uid: u32, item_id: u32 };
    var candidates = std.ArrayList(Candidate).init(a);
    defer candidates.deinit();
    // Freeze eligibility before grants can add or transform inventory items.
    // NPCs and bench roles do not enter this deployed-hero selection.
    for (current.roles[0..current.role_count]) |role| {
        if (role.pos_index < 1 or role.pos_index > 13) continue;
        var worn: [3]u32 = undefined;
        var count: usize = 0;
        for (current.equipment.items) |item| {
            if (item.role_uid != role.uid) continue;
            // Implants have a separate slot and do not count toward the two
            // ordinary items or compete with the new Craftable equipment.
            if (@import("GridFightEquipmentRules.zig").isImplant((try current.equipment_rules.equipment(item.info.item_id)).*)) continue;
            if (count < worn.len) worn[count] = item.info.item_id;
            count += 1;
        }
        if (count != required_equipment or count > worn.len) continue;
        const id = try recommendedEntryItem(current, config, random, role.role_id, worn[0..count]) orelse continue;
        try candidates.append(.{ .role_uid = role.uid, .item_id = id });
    }
    const count = @min(candidates.items.len, limit);
    if (count == 0) return 0;
    random.shuffle(Candidate, candidates.items);
    var source = wire.UpdateSource.init(a);
    errdefer source.deinit();
    source.source_kind = @enumFromInt(10);
    try source.source_args.append(331301);
    for (candidates.items[0..count]) |candidate| {
        const next_uid = current.next_equipment_uid;
        // Ordinary grants retain331801conversion,231601tokens and acquired-
        // equipment progress. A converted token creates no equipment to dress.
        try state.applyGrant(a, config, .{ .item_id = candidate.item_id }, &source);
        if (equipmentIndex(current, next_uid)) |index| {
            const item_uid = current.equipment.items[index].info.uid;
            const dressed = try state.dressEquipment(.{ .role_uid = candidate.role_uid, .equipment_uid = item_uid });
            try source.updates.append(.{ .payload = .{ .update_role = try state.makeRole(a, dressed.new_role) } });
        }
    }
    try notify.sources.append(source);
    return count;
}

fn customizedDice(current: anytype, pool: []const u8) bool {
    return std.mem.eql(u8, pool, "Craftable") and std.mem.indexOfScalar(u32, current.augments.items, 330401) != null;
}

const DiceOwner = struct { uid: u32, role_id: u32 = 0 };

fn diceOwnerByUid(current: anytype, uid: u32) !DiceOwner {
    for (current.roles[0..current.role_count]) |role| if (role.uid == uid) return .{ .uid = uid, .role_id = role.role_id };
    for (current.npcs[0..current.npc_count]) |npc| if (npc.uid == uid) return .{ .uid = uid };
    return error.InvalidGridFightRole;
}

fn appendDiceOwner(state: anytype, a: std.mem.Allocator, uid: u32, source: *wire.UpdateSource) !void {
    const current = &state.active.?;
    if (roleByUid(current, uid)) |role| {
        try source.updates.append(.{ .payload = .{ .update_role = try state.makeRole(a, role) } });
    } else |_| {
        for (current.npcs[0..current.npc_count]) |npc| if (npc.uid == uid) {
            try source.updates.append(.{ .payload = .{ .update_npc = try @import("GridFightNpc.zig").info(a, current, npc) } });
            break;
        };
    }
}

fn chooseDiceItems(current: anytype, config: anytype, random: std.Random, role_id: u32, pool: []const u8) ![2]u32 {
    var result: [2]u32 = undefined;
    for (&result, 0..) |*selected, slot| {
        var seen: usize = 0;
        var chosen: ?u32 = null;
        for (current.equipment_rules.equipment_rows.value) |candidate| {
            if (!std.mem.eql(u8, candidate.EquipCategory, pool) or
                std.mem.eql(u8, candidate.DressRule, "DressRuleAllSlotEmpty")) continue;
            if (role_id != 0 and customizedDice(current, pool) and !try diceRecommended(config, role_id, candidate.ID)) continue;
            if (role_id == 0) {
                current.equipment_rules.validateNpcDress(candidate.ID, result[0..slot]) catch continue;
            } else current.equipment_rules.validateDress(candidate.ID, role_id, result[0..slot]) catch continue;
            seen += 1;
            if (random.uintLessThan(usize, seen) == 0) chosen = candidate.ID;
        }
        selected.* = chosen orelse return error.MissingGridFightEquipmentPool;
    }
    return result;
}

/// Call inside the ordinary Active transaction, before preparation or battle
/// snapshots. Persist the parent/children together. Sampling uniformly from
/// legal authored categories and retaining a pair on same-node transfers is
/// simulator policy. ByThief=2 is the inventory source, not battle SrcType.
pub fn syncDice(state: anytype, a: std.mem.Allocator, config: anytype, random: std.Random, source: *wire.UpdateSource) !usize {
    const current = if (state.active) |*value| value else return error.MissingGridFightSession;
    var changed: usize = 0;
    var index: usize = 0;
    while (index < current.equipment.items.len) {
        const child = current.equipment.items[index];
        if (child.dice_parent_uid == 0) {
            index += 1;
            continue;
        }
        const parent_index = equipmentIndex(current, child.dice_parent_uid);
        const keep = if (parent_index) |pi| blk: {
            const parent = current.equipment.items[pi];
            const dice_pool = diceCategory(try current.equipment_rules.equipment(parent.info.item_id)) orelse break :blk false;
            const wearer = diceOwnerByUid(current, parent.role_uid) catch break :blk false;
            if (customizedDice(current, dice_pool) and wearer.role_id != 0) {
                // Replace the complete pair if a transfer/form change or a new
                // strategy leaves either child outside this wearer's recommendations.
                for (current.equipment.items) |other| {
                    if (other.dice_parent_uid == parent.info.uid and !try diceRecommended(config, wearer.role_id, other.info.item_id)) break :blk false;
                }
            }
            break :blk parent.role_uid != 0 and parent.dice_action_base == current.action_base and
                diceCategory(try current.equipment_rules.equipment(parent.info.item_id)) != null and
                (diceOwnerByUid(current, parent.role_uid) catch break :blk false).uid != 0;
        } else false;
        if (keep) {
            index += 1;
            continue;
        }
        // Remove both children together; filtering a recommendation must not
        // leave one survivor that prevents generating a complete replacement.
        var remove_index: usize = 0;
        while (remove_index < current.equipment.items.len) {
            const removed = current.equipment.items[remove_index];
            if (removed.dice_parent_uid != child.dice_parent_uid) {
                remove_index += 1;
                continue;
            }
            _ = current.equipment.orderedRemove(remove_index);
            try appendEquipment(a, source, removed.info, true);
            changed += 1;
            if (removed.role_uid != 0) {
                try appendDiceOwner(state, a, removed.role_uid, source);
            }
        }
        index = 0;
    }
    // Appends can relocate the ArrayList; retain indices/values only.
    const original_count = current.equipment.items.len;
    for (0..original_count) |pi| {
        const parent = current.equipment.items[pi];
        if (parent.dice_parent_uid != 0) continue;
        const pool = diceCategory(try current.equipment_rules.equipment(parent.info.item_id)) orelse continue;
        const role = diceOwnerByUid(current, parent.role_uid) catch {
            current.equipment.items[pi].dice_role_uid = 0;
            current.equipment.items[pi].dice_action_base = 0;
            continue;
        };
        var children: [2]u32 = undefined;
        var count: usize = 0;
        for (current.equipment.items) |child| {
            if (child.dice_parent_uid != parent.info.uid) continue;
            if (count == children.len) return error.InvalidGridFightEquipment;
            children[count] = child.info.uid;
            count += 1;
        }
        if (count == 2) {
            var needs_rebind = parent.dice_role_uid != role.uid;
            for (children) |uid| {
                if (current.equipment.items[equipmentIndex(current, uid).?].role_uid != role.uid) needs_rebind = true;
            }
            if (needs_rebind) {
                for (children) |uid| {
                    const ci = equipmentIndex(current, uid).?;
                    current.equipment.items[ci].role_uid = role.uid;
                }
                if (parent.dice_role_uid != role.uid) try appendDiceOwner(state, a, parent.dice_role_uid, source);
                try appendDiceOwner(state, a, role.uid, source);
                changed += 1;
            }
        } else {
            if (count != 0) return error.InvalidGridFightEquipment;
            const ids = try chooseDiceItems(current, config, random, role.role_id, pool);
            for (ids) |id| {
                const info = @import("GridFightEquipmentInfo.zig"){ .uid = current.next_equipment_uid, .item_id = id, .is_temporary = true, .source_type = 2 };
                try current.equipment.append(.{ .info = info, .role_uid = role.uid, .dice_parent_uid = parent.info.uid });
                current.next_equipment_uid += 1;
                try appendEquipment(a, source, info, false);
            }
            try appendDiceOwner(state, a, role.uid, source);
            changed += 1;
        }
        current.equipment.items[pi].dice_action_base = current.action_base;
        current.equipment.items[pi].dice_role_uid = role.uid;
    }
    return changed;
}

/// Owned population delta combines AvatarMaxNumberAdd and Fate curses.
/// Ownership includes unequipped and bench
/// equipment. It is derived from the inventory so acquiring/losing an item or
/// levelling cannot permanently double-count it. Temporary battle gear is not
/// an owned population source. Stacking separate owned instances is simulator
/// policy; the authored equipment function supplies the amount.
pub fn populationBonus(current: anytype) !i32 {
    var result: i32 = -@import("GridFightFateEquipment.zig").populationPenalty(current);
    for (current.equipment.items) |item| {
        if (item.info.is_temporary) continue;
        const row = try current.equipment_rules.equipment(item.info.item_id);
        if (!std.mem.eql(u8, row.EquipFunc, "AvatarMaxNumberAdd")) continue;
        if (row.EquipFuncParamList.len != 1) return error.InvalidGridFightEquipment;
        result += @intCast(row.EquipFuncParamList[0]);
    }
    return result;
}

/// Invoke only for a genuinely accepted preparation phase, inside the caller's
/// Active transaction. Snapshot/Resume paths must not advance this counter.
/// Progress follows the owned instance through transfers; unworn phases pause
/// it. This interpretation of the authored three-phase wording is simulator policy.
pub fn onCrownNodeStart(state: anytype, a: std.mem.Allocator, source: *wire.UpdateSource) !usize {
    const current = if (state.active) |*value| value else return error.MissingGridFightSession;
    var advanced: usize = 0;
    var gold: u32 = 0;
    for (current.equipment.items) |*item| {
        if (item.info.is_temporary) continue;
        const row = try current.equipment_rules.equipment(item.info.item_id);
        if (!std.mem.eql(u8, row.EquipFunc, "AvatarMaxNumberAdd")) continue;
        if (item.crown_action_base == current.action_base) continue;
        item.crown_action_base = current.action_base;
        const has_wearer = if (roleByUid(current, item.role_uid)) |_| true else |_| @import("GridFightNpc.zig").isActiveOwner(current, item.role_uid);
        if (!has_wearer) continue;
        if (row.ParamList.len != 2 or row.ParamList[0].Value < 1 or row.ParamList[1].Value < 0) return error.InvalidGridFightEquipment;
        const period: u32 = @intFromFloat(@round(row.ParamList[0].Value));
        const amount: u32 = @intFromFloat(@round(row.ParamList[1].Value));
        item.crown_progress += 1;
        if (item.crown_progress >= period) {
            item.crown_progress = 0;
            gold += amount;
        }
        advanced += 1;
    }
    if (gold != 0) {
        current.gold += gold;
        try source.updates.append(.{ .payload = .{ .gold_total = current.gold } });
    }
    _ = a;
    return advanced;
}

// These implants have no installed ability and their GeneralPropertyList holds
// only base power. Conditional damage/speed joins the common attribute delta.
pub fn appendProperties(current: anytype, role: anytype, out: anytype) !void {
    for (current.equipment.items) |item| {
        const own = item.role_uid == role.uid;
        switch (item.info.item_id) {
            352301, 352401, 352501 => {
                if (!own or (role.star < 2 and item.info.item_id != 352501)) continue;
                const row = try current.equipment_rules.equipment(item.info.item_id);
                const index: usize = if (item.info.item_id == 352501 or role.star == 2) 1 else 3;
                out.damage += @intFromFloat(@round(row.ParamList[index].Value * 1000));
            },
            352405, 352504 => {
                if (role.pos_index < 1 or role.pos_index > 13 or (role.role_id != 1006 and (role.role_id < 15061 or role.role_id > 15063))) continue;
                var expert = false;
                var carrier = false;
                for (current.roles[0..current.role_count]) |member| {
                    if (member.pos_index < 1 or member.pos_index > 13) continue;
                    if (member.role_id == 1006) expert = true;
                    if (member.uid == item.role_uid and member.role_id >= 15061 and member.role_id <= 15063) carrier = true;
                }
                if (!expert or !carrier) continue;
                const row = try current.equipment_rules.equipment(item.info.item_id);
                out.speed += @intFromFloat(@round(row.ParamList[0].Value * 1000));
                out.damage += @intFromFloat(@round(row.ParamList[1].Value * 1000));
            },
            else => {},
        }
    }
    try @import("GridFightFateEquipment.zig").appendProperties(current, role, out);
}
