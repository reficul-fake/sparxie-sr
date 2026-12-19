const std = @import("std");
const Self = @This();

// This pool is already reserved as the two opening equipment items.
pub const initial_pool_id: u32 = 3000102;
const Json = @import("data/json_resource.zig");

pub const Box = struct {
    forge_id: u32,
    uid: u32,
    pos_index: u32,
    candidates: [4]u32,
    candidate_count: u32 = 4,
    opened: bool = false,
};
pub const Tier = struct { forge_id: u32, category: []const u8, equipment: std.ArrayList(u32) };
pub const Selection = struct { forge_id: u32, expert: bool, params: [2]u32 };
pub const InitialItem = struct { item_id: u32, value: u32, weight: u32, max_number: u32 };
tiers: std.ArrayList(Tier),
selections: std.ArrayList(Selection),
initial_items: std.ArrayList(InitialItem),
initial_budget: u32,

pub fn load(a: std.mem.Allocator, directory: []const u8) !Self {
    const ForgeRow = struct { ID: u32, EquipNum: u32, FuncType: []const u8, EquipCategory: []const u8, ParamList: []const u32 };
    const EquipRow = struct { ID: u32, EquipCategory: []const u8 };
    const PoolRow = struct { RandomBonusID: u32, TotalValue: u32, BonusList: []const u32, BonusMaxNumberList: []const u32, BonusWeightList: []const u32 };
    const BasicRow = struct { BonusID: u32, Value: u32, BonusType: []const u8 = "Gold", BonusTypeParam: u32 };
    const forge_path = try std.fs.path.join(a, &.{ directory, "GridFightForge.json" });
    defer a.free(forge_path);
    const equip_path = try std.fs.path.join(a, &.{ directory, "GridFightEquipment.json" });
    defer a.free(equip_path);
    const pool_path = try std.fs.path.join(a, &.{ directory, "GridFightBonusPoolV2.json" });
    defer a.free(pool_path);
    const basic_path = try std.fs.path.join(a, &.{ directory, "GridFightBasicBonusPoolV2.json" });
    defer a.free(basic_path);
    const forges = try Json.load([]const ForgeRow, a, forge_path);
    defer forges.deinit();
    const equipment = try Json.load([]const EquipRow, a, equip_path);
    defer equipment.deinit();
    const pools = try Json.load([]const PoolRow, a, pool_path);
    defer pools.deinit();
    const basics = try Json.load([]const BasicRow, a, basic_path);
    defer basics.deinit();
    var result = Self{ .tiers = std.ArrayList(Tier).init(a), .selections = std.ArrayList(Selection).init(a), .initial_items = std.ArrayList(InitialItem).init(a), .initial_budget = 0 };
    errdefer result.deinit();
    for (forges.value) |forge| {
        if (std.mem.eql(u8, forge.FuncType, "Role") or std.mem.eql(u8, forge.FuncType, "Expert")) {
            if (forge.ParamList.len != 2 or forge.EquipNum != 4) return error.InvalidGridFightForge;
            try result.selections.append(.{ .forge_id = forge.ID, .expert = std.mem.eql(u8, forge.FuncType, "Expert"), .params = .{ forge.ParamList[0], forge.ParamList[1] } });
            continue;
        }
        if (!std.mem.eql(u8, forge.FuncType, "Equip")) continue;
        if (forge.EquipNum != 4) return error.InvalidGridFightForge;
        const category = try a.dupe(u8, forge.EquipCategory);
        errdefer a.free(category);
        var tier = Tier{ .forge_id = forge.ID, .category = category, .equipment = std.ArrayList(u32).init(a) };
        errdefer tier.equipment.deinit();
        for (equipment.value) |item| {
            if (std.mem.eql(u8, item.EquipCategory, forge.EquipCategory)) try tier.equipment.append(item.ID);
        }
        if (tier.equipment.items.len < 4) return error.MissingGridFightForgeEquipment;
        try result.tiers.append(tier);
    }
    if (result.tiers.items.len != 4) return error.InvalidGridFightForge;
    for (pools.value) |pool| {
        if (pool.RandomBonusID != initial_pool_id) continue;
        if (pool.BonusList.len != pool.BonusWeightList.len or pool.BonusList.len != pool.BonusMaxNumberList.len) return error.InvalidGridFightInitialEquipment;
        result.initial_budget = pool.TotalValue;
        for (pool.BonusList, 0..) |id, i| {
            var found = false;
            for (basics.value) |basic| {
                if (basic.BonusID != id) continue;
                if (!std.mem.eql(u8, basic.BonusType, "Item") or basic.Value == 0 or pool.BonusWeightList[i] == 0 or pool.BonusMaxNumberList[i] == 0) return error.InvalidGridFightInitialEquipment;
                try result.initial_items.append(.{ .item_id = basic.BonusTypeParam, .value = basic.Value, .weight = pool.BonusWeightList[i], .max_number = pool.BonusMaxNumberList[i] });
                found = true;
                break;
            }
            if (!found) return error.InvalidGridFightInitialEquipment;
        }
        break;
    }
    if (result.initial_budget == 0 or result.initial_items.items.len < 2) return error.MissingGridFightInitialEquipment;
    return result;
}

pub fn deinit(self: *Self) void {
    for (self.tiers.items) |*tier| {
        self.tiers.allocator.free(tier.category);
        tier.equipment.deinit();
    }
    self.tiers.deinit();
    self.selections.deinit();
    self.initial_items.deinit();
}

pub fn selection(self: *const Self, id: u32) ?Selection {
    for (self.selections.items) |entry| if (entry.forge_id == id) return entry;
    return null;
}

fn boxForTier(tier: Tier, random: std.Random, uid: u32, pos: u32) Box {
    var box = Box{ .forge_id = tier.forge_id, .uid = uid, .pos_index = pos, .candidates = undefined };
    for (tier.equipment.items, 0..) |id, i| {
        if (i < 4) box.candidates[i] = id else {
            const slot = random.uintLessThan(usize, i + 1);
            if (slot < 4) box.candidates[slot] = id;
        }
    }
    random.shuffle(u32, &box.candidates);
    return box;
}
pub fn makeBox(self: *const Self, random: std.Random, forge_id: u32, uid: u32, pos: u32) !Box {
    for (self.tiers.items) |tier| if (tier.forge_id == forge_id) return boxForTier(tier, random, uid, pos);
    return error.InvalidGridFightForge;
}
// One test box of every authored equipment tier. Four distinct options stay fixed.
pub fn boxes(self: *const Self, random: std.Random) [4]Box {
    var result: [4]Box = undefined;
    for (self.tiers.items, 0..) |tier, n| result[n] = boxForTier(tier, random, @intCast(1000 + n), @intCast(14 + n));
    return result;
}

pub fn initialEquipment(self: *const Self, random: std.Random) [2]u32 {
    var result: [2]u32 = undefined;
    var remaining = self.initial_budget;
    for (0..2) |n| {
        var total: u64 = 0;
        for (self.initial_items.items) |item| {
            const used = std.mem.count(u32, result[0..n], &.{item.item_id});
            if (used < item.max_number and item.value <= remaining) total += item.weight;
        }
        std.debug.assert(total != 0);
        var ticket = random.uintLessThan(u64, total);
        for (self.initial_items.items) |item| {
            const used = std.mem.count(u32, result[0..n], &.{item.item_id});
            if (used >= item.max_number or item.value > remaining) continue;
            if (ticket >= item.weight) {
                ticket -= item.weight;
                continue;
            }
            result[n] = item.item_id;
            remaining -= item.value;
            break;
        }
    }
    return result;
}
