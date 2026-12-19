//! 4.5.51 equipment restrictions and authored crafting lookup.
//! validateDress receives other worn item IDs, excluding the incoming UID.
const std = @import("std");
const Json = @import("data/json_resource.zig");
const Self = @This();

pub const EquipmentRow = struct {
    ID: u32,
    AbilityName: []const u8 = "",
    EquipFunc: []const u8 = "",
    ParamList: []const struct { Value: f64 = 0 } = &.{},
    GeneralPropertyList: []const struct {
        PropertyType: []const u8,
        Value: struct { Value: f64 = 0 } = .{},
    } = &.{},
    DressRule: []const u8 = "",
    DressRuleParamList: []const u32 = &.{},
    EquipCategory: []const u8,
    EquipType: []const u8 = "",
    EquipFuncParamList: []const u32 = &.{},
};
const RoleRow = struct { ID: u32, TraitList: []const u32 = &.{} };
const CraftRow = struct { CraftID: u32, CraftEquipID: u32, CostEquipList: []const u32 };
pub const CraftRecipe = struct { craft_id: u32, item_id: u32 };
const UpgradeRow = struct { PreID: u32, UpgradeID: u32 };
const TraitEquipRow = struct { EquipID: u32, TraitEquipIDList: []const u32 };

equipment_rows: std.json.Parsed([]const EquipmentRow),
role_rows: std.json.Parsed([]const RoleRow),
craft_rows: std.json.Parsed([]const CraftRow),
upgrade_rows: std.json.Parsed([]const UpgradeRow),
trait_equip_rows: std.json.Parsed([]const TraitEquipRow),
max_equipment_per_role: u32,
max_implants_per_role: u32,

const Constants = struct {
    normal: u32,
    implants: u32,
    pub fn jsonParse(a: std.mem.Allocator, source: anytype, options: std.json.ParseOptions) std.json.ParseError(@TypeOf(source.*))!@This() {
        const rows = try std.json.innerParse(std.json.Value, a, source, options);
        var normal: ?u32 = null;
        var implants: ?u32 = null;
        for (rows.array.items) |row| {
            const name = row.object.get("ConstValueName").?.string;
            if (std.mem.eql(u8, name, "GridFight_AvatarDressEquipNum")) {
                normal = @intCast(row.object.get("Value").?.object.get("Value").?.integer);
            } else if (std.mem.eql(u8, name, "GridFight_AvatarDressImplantsNum")) {
                implants = @intCast(row.object.get("Value").?.object.get("Value").?.integer);
            }
        }
        return .{ .normal = normal orelse return error.MissingField, .implants = implants orelse return error.MissingField };
    }
};

fn loadRows(comptime T: type, a: std.mem.Allocator, directory: []const u8, name: []const u8) !std.json.Parsed([]const T) {
    const path = try std.fs.path.join(a, &.{ directory, name });
    defer a.free(path);
    return Json.load([]const T, a, path);
}

pub fn load(a: std.mem.Allocator, directory: []const u8) !Self {
    const equipment_rows = try loadRows(EquipmentRow, a, directory, "GridFightEquipment.json");
    errdefer equipment_rows.deinit();
    const role_rows = try loadRows(RoleRow, a, directory, "GridFightRoleBasicInfo.json");
    errdefer role_rows.deinit();
    const craft_rows = try loadRows(CraftRow, a, directory, "GridFightCraftConfig.json");
    errdefer craft_rows.deinit();
    const upgrade_rows = try loadRows(UpgradeRow, a, directory, "GridFightEquipUpgrade.json");
    errdefer upgrade_rows.deinit();
    const trait_equip_rows = try loadRows(TraitEquipRow, a, directory, "GridFightTraitEquipRelation.json");
    errdefer trait_equip_rows.deinit();
    const path = try std.fs.path.join(a, &.{ directory, "GridFightConstCommon.json" });
    defer a.free(path);
    const constants = try Json.load(Constants, a, path);
    defer constants.deinit();
    return .{
        .equipment_rows = equipment_rows,
        .role_rows = role_rows,
        .craft_rows = craft_rows,
        .upgrade_rows = upgrade_rows,
        .trait_equip_rows = trait_equip_rows,
        .max_equipment_per_role = constants.value.normal,
        .max_implants_per_role = constants.value.implants,
    };
}

pub fn deinit(self: *Self) void {
    self.equipment_rows.deinit();
    self.role_rows.deinit();
    self.craft_rows.deinit();
    self.upgrade_rows.deinit();
    self.trait_equip_rows.deinit();
}

pub fn equipment(self: *const Self, id: u32) !*const EquipmentRow {
    for (self.equipment_rows.value) |*row| if (row.ID == id) return row;
    return error.InvalidGridFightEquipment;
}

fn isDaylight(row: *const EquipmentRow) bool {
    return std.mem.eql(u8, row.EquipCategory, "TraitSpecial") and
        std.mem.eql(u8, row.DressRule, "DressRuleTraitOnly") and
        std.mem.indexOfScalar(u32, row.DressRuleParamList, 1011) != null and
        std.mem.startsWith(u8, row.AbilityName, "GridFight_Equipment_Day_");
}

// Same-version TraitEquipRelation names each prototype and both Day variants.
// Radiant category alone is not evidence that an item belongs to this family.
pub fn isDaylightOrPrototype(self: *const Self, id: u32) !bool {
    if (isDaylight(try self.equipment(id))) return true;
    for (self.trait_equip_rows.value) |relation| {
        if (relation.EquipID != id) continue;
        for (relation.TraitEquipIDList) |daylight_id| {
            if (isDaylight(try self.equipment(daylight_id))) return true;
        }
    }
    return false;
}

pub fn isImplant(row: EquipmentRow) bool {
    return std.mem.eql(u8, row.EquipType, "Implants");
}

fn has(values: []const u32, id: u32) bool {
    return std.mem.indexOfScalar(u32, values, id) != null;
}

fn overlaps(left: []const u32, right: []const u32) bool {
    for (left) |value| if (has(right, value)) return true;
    return false;
}

fn role(self: *const Self, id: u32) !RoleRow {
    for (self.role_rows.value) |row| if (row.ID == id) return row;
    return error.InvalidGridFightRole;
}

pub fn validateDress(self: *const Self, item_id: u32, role_id: u32, existing_item_ids: []const u32) !void {
    const incoming = (try self.equipment(item_id)).*;
    const target = try self.role(role_id);
    try self.validateDressWithTraits(incoming, role_id, target.TraitList, existing_item_ids);
}

pub fn validateNpcDress(self: *const Self, item_id: u32, existing_item_ids: []const u32) !void {
    try self.validateDressWithTraits((try self.equipment(item_id)).*, 0, &.{}, existing_item_ids);
}

fn validateDressWithTraits(self: *const Self, incoming: EquipmentRow, role_id: u32, traits: []const u32, existing_item_ids: []const u32) !void {
    const implants = isImplant(incoming);
    var same_type_count: usize = 0;
    for (existing_item_ids) |existing_id| {
        const current = (try self.equipment(existing_id)).*;
        if (isImplant(current) != implants) continue;
        same_type_count += 1;
        // Thief gloves reserve ordinary slots in both directions; implant
        // slots are a separate authored equipment type.
        if (!implants and std.mem.eql(u8, current.DressRule, "DressRuleAllSlotEmpty")) return error.GridFightEquipmentCannotDress;
        if (std.mem.eql(u8, incoming.DressRule, "DressRuleUnique") or
            std.mem.eql(u8, incoming.DressRule, "DressRuleUniqueAndExclusiveTrait"))
        {
            if (existing_id == incoming.ID) return error.GridFightEquipmentUnique;
        }
    }
    const limit = if (implants) self.max_implants_per_role else self.max_equipment_per_role;
    if (same_type_count >= limit) return error.GridFightEquipmentSlotsFull;
    if (std.mem.eql(u8, incoming.DressRule, "DressRuleAllSlotEmpty") and same_type_count != 0) return error.GridFightEquipmentCannotDress;
    if (std.mem.eql(u8, incoming.DressRule, "DressRuleRoleOnly") and !has(incoming.DressRuleParamList, role_id)) return error.GridFightEquipmentCannotDress;
    if (std.mem.eql(u8, incoming.DressRule, "DressRuleUniqueAndExclusiveTrait") and overlaps(incoming.DressRuleParamList, traits)) return error.GridFightEquipmentTraitConflict;
    if (std.mem.eql(u8, incoming.DressRule, "DressRuleTraitOnly")) {
        if (overlaps(incoming.DressRuleParamList, traits)) return;
        // Native TraitOnlyDressRule also searches already-worn Emblem
        // category3 and compares its first EquipFuncParamList trait.
        for (existing_item_ids) |existing_id| {
            const current = (try self.equipment(existing_id)).*;
            if (std.mem.eql(u8, current.EquipCategory, "Emblem") and current.EquipFuncParamList.len != 0 and
                has(incoming.DressRuleParamList, current.EquipFuncParamList[0])) return;
        }
        return error.GridFightEquipmentTraitRequired;
    }
}

/// Normal two-component recipes are multisets: order does not matter and
/// duplicate ingredients still require two distinct owned equipment UIDs.
pub fn containsIngredient(self: *const Self, item_id: u32, ingredient: u32) bool {
    if (item_id == ingredient) return true;
    for (self.craft_rows.value) |recipe| {
        if (recipe.CraftEquipID != item_id) continue;
        for (recipe.CostEquipList) |part| if (self.containsIngredient(part, ingredient)) return true;
    }
    for (self.upgrade_rows.value) |upgrade| {
        if (upgrade.UpgradeID == item_id and self.containsIngredient(upgrade.PreID, ingredient)) return true;
    }
    return false;
}

pub fn craftResult(self: *const Self, left_id: u32, right_id: u32) !u32 {
    return (try self.craftRecipe(left_id, right_id)).item_id;
}

pub fn craftRecipe(self: *const Self, left_id: u32, right_id: u32) !CraftRecipe {
    for (self.craft_rows.value) |row| {
        if (row.CostEquipList.len != 2) continue;
        const left = row.CostEquipList[0];
        const right = row.CostEquipList[1];
        if ((left == left_id and right == right_id) or (left == right_id and right == left_id)) return .{ .craft_id = row.CraftID, .item_id = row.CraftEquipID };
    }
    return error.InvalidGridFightCraft;
}

pub fn upgradeResult(self: *const Self, item_id: u32) !u32 {
    for (self.upgrade_rows.value) |row| if (row.PreID == item_id) return row.UpgradeID;
    return error.InvalidGridFightEquipmentUpgrade;
}
