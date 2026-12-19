//! Ordinary 4.5.51 deployed-trait membership and authored activation tiers.
//! Persistent effect counters, dummy members and scripted layer modifiers are
//! not fabricated from configuration IDs.
const std = @import("std");
const Json = @import("data/json_resource.zig");
const TeamTrait = @import("protocol").client.grid_fight_battle.TeamTrait;
const Self = @This();

pub const Role = struct { uid: u32, role_id: u32, pos_index: u32, inherited_from_uid: u32 = 0 };
pub const Item = struct { uid: u32, item_id: u32, role_uid: u32, owner_is_npc: bool = false };

// Preparation and entry use the same ownership projection, including NPC
// emblems. Keep this conversion here rather than copying it into every trait.
pub fn equipmentInputs(a: std.mem.Allocator, current: anytype) !std.ArrayList(Item) {
    var result = std.ArrayList(Item).init(a);
    errdefer result.deinit();
    for (current.equipment.items) |item| try result.append(.{
        .uid = item.info.uid,
        .item_id = item.info.item_id,
        .role_uid = item.role_uid,
        .owner_is_npc = @import("GridFightNpc.zig").isActiveOwner(current, item.role_uid),
    });
    return result;
}
const RoleRow = struct { ID: u32, AvatarID: u32 = 0, Rarity: u32 = 0, TraitList: []const u32 = &.{} };
const ItemRow = struct { ID: u32, EquipCategory: []const u8 = "", EquipFunc: []const u8 = "", EquipFuncParamList: []const u32 = &.{} };
pub const TraitRow = struct { ID: u32, TraitType: []const u8 = "Origin", ActivationType: []const u8, BEIDList: []const u32 = &.{}, TraitEffectList: []const u32 = &.{} };
pub const LayerQuality = enum(u8) { Copper, Silver, Gold, Multicolor, Unique };
const LayerRow = struct { TraitID: u32, Layer: u32, Quality: LayerQuality = .Copper };
const SubTraitRow = struct { TraitID: u32, ModuleID: u32, SubTraitID: u32 };
const SubTraitBasicRow = struct { ID: u32, FatherTraitID: u32, TraitEffectList: []const u32 = &.{} };
const EffectRow = struct { ID: u32, TraitEffectType: []const u8 };
pub const BonusAddRule = struct { ID: u32, ParamList: []const u32 = &.{} };
pub const BonusRow = struct {
    ID: u32,
    BonusThreshold: u32,
    BonusType: []const u8,
    BonusParamList: []const u32 = &.{},
};

pub const EquipmentBuff = struct { ID: u32, Lv: u32 = 1, InBattleBindingKey: []const u8, InBattleBindingType: []const u8 };
pub const Enhance = struct { ID: u32, GroupID: u32, Cost: u32 = 0, SelectCondition: []const u8 = "", EffectParamList: []const struct { Value: f64 } = &.{} };
pub const PrayQuest = struct { ID: u32, PrayType: []const u8, FinishWayID: u32, AcceptBonus: u32 = 0, FinishBonus: u32 = 0 };
pub const PrayFinish = struct { ID: u32, FinishType: []const u8, Progress: u32 = 1, ParamInt1: u32 = 0, ParamInt2: u32 = 0, ParamInt3: u32 = 0 };
pub const ElationTemplate = struct { ID: u32, Weight: u32, PreEquipList: []const u32, FirstRecommendEquipList: []const u32, SecondRecommendEquipList: []const u32 };

equipment_buffs: std.json.Parsed([]const EquipmentBuff),
trait_buffs: std.json.Parsed([]const EquipmentBuff),
enhancements: std.json.Parsed([]const Enhance),
pray_quests: std.json.Parsed([]const PrayQuest),
pray_finish: std.json.Parsed([]const PrayFinish),
roles: std.json.Parsed([]const RoleRow),
items: std.json.Parsed([]const ItemRow),
traits: std.json.Parsed([]const TraitRow),
layers: std.json.Parsed([]const LayerRow),
sub_traits: std.json.Parsed([]const SubTraitRow),
sub_trait_basics: std.json.Parsed([]const SubTraitBasicRow),
effects: std.json.Parsed([]const EffectRow),
bonuses: std.json.Parsed([]const BonusRow),
bonus_add_rules: std.json.Parsed([]const BonusAddRule),
core_roles: std.json.Parsed([]const struct { TraitID: u32, Type: []const u8 = "Role", Parameter: u32, SubTraitID: u32 }),
elation_templates: std.json.Parsed([]const ElationTemplate),
effect_layers: std.json.Parsed([]const struct { ID: u32, Layer: u32, EffectParamList: []const struct { Value: f64 } }),

fn loadRows(comptime T: type, a: std.mem.Allocator, directory: []const u8, name: []const u8) !std.json.Parsed([]const T) {
    const path = try std.fs.path.join(a, &.{ directory, name });
    defer a.free(path);
    return Json.load([]const T, a, path);
}

pub fn load(a: std.mem.Allocator, directory: []const u8) !Self {
    const equipment_buffs = try loadRows(EquipmentBuff, a, directory, "GridFightEquipMazebuff.json");
    errdefer equipment_buffs.deinit();
    const trait_buffs = try loadRows(EquipmentBuff, a, directory, "GridFightTraitMazebuff.json");
    errdefer trait_buffs.deinit();
    const enhancements = try loadRows(Enhance, a, directory, "GridFightEnhance.json");
    errdefer enhancements.deinit();
    const pray_quests = try loadRows(PrayQuest, a, directory, "GridFightPrayQuest.json");
    errdefer pray_quests.deinit();
    const pray_finish = try loadRows(PrayFinish, a, directory, "GridFightPrayQuestFinishWay.json");
    errdefer pray_finish.deinit();
    const roles = try loadRows(RoleRow, a, directory, "GridFightRoleBasicInfo.json");
    errdefer roles.deinit();
    const items = try loadRows(ItemRow, a, directory, "GridFightEquipment.json");
    errdefer items.deinit();
    const traits = try loadRows(TraitRow, a, directory, "GridFightTraitBasicInfo.json");
    errdefer traits.deinit();
    const layers = try loadRows(LayerRow, a, directory, "GridFightTraitLayer.json");
    errdefer layers.deinit();
    const sub_traits = try loadRows(SubTraitRow, a, directory, "GridFightModuleSubTrait.json");
    errdefer sub_traits.deinit();
    const sub_trait_basics = try loadRows(SubTraitBasicRow, a, directory, "GridFightSubTraitBasicInfo.json");
    errdefer sub_trait_basics.deinit();
    const effects = try loadRows(EffectRow, a, directory, "GridFightTraitEffect.json");
    errdefer effects.deinit();
    const bonuses = try loadRows(BonusRow, a, directory, "GridFightTraitBonus.json");
    errdefer bonuses.deinit();
    const bonus_add_rules = try loadRows(BonusAddRule, a, directory, "GridFightTraitBonusAddRule.json");
    errdefer bonus_add_rules.deinit();
    const core_roles = try loadRows(std.meta.Elem(@TypeOf(@as(Self, undefined).core_roles.value)), a, directory, "GridFightRoleChoose.json");
    errdefer core_roles.deinit();
    const elation_templates = try loadRows(ElationTemplate, a, directory, "GFTraitElationTemplate.json");
    errdefer elation_templates.deinit();
    const effect_layers = try loadRows(std.meta.Elem(@TypeOf(@as(Self, undefined).effect_layers.value)), a, directory, "GridFightTraitEffectLayerPa.json");
    return .{
        .equipment_buffs = equipment_buffs,
        .trait_buffs = trait_buffs,
        .enhancements = enhancements,
        .pray_quests = pray_quests,
        .pray_finish = pray_finish,
        .roles = roles,
        .items = items,
        .traits = traits,
        .layers = layers,
        .sub_traits = sub_traits,
        .sub_trait_basics = sub_trait_basics,
        .effects = effects,
        .bonuses = bonuses,
        .bonus_add_rules = bonus_add_rules,
        .core_roles = core_roles,
        .elation_templates = elation_templates,
        .effect_layers = effect_layers,
    };
}

pub fn deinit(self: *Self) void {
    self.equipment_buffs.deinit();
    self.trait_buffs.deinit();
    self.enhancements.deinit();
    self.pray_quests.deinit();
    self.pray_finish.deinit();
    self.roles.deinit();
    self.items.deinit();
    self.traits.deinit();
    self.layers.deinit();
    self.sub_traits.deinit();
    self.sub_trait_basics.deinit();
    self.effects.deinit();
    self.bonuses.deinit();
    self.bonus_add_rules.deinit();
    self.core_roles.deinit();
    self.elation_templates.deinit();
    self.effect_layers.deinit();
}

/// Event actors are independent of trait MazeBuff bindings, which GameCore
/// already creates from each active layer. Only deployed roles and active traits
/// contribute events; shared actors appear once even with several providers.
pub fn appendBattleEvents(self: *const Self, current: anytype, traits: []const TeamTrait, events: anytype) !void {
    for (current.roles[0..current.role_count]) |role| {
        if (role.pos_index < 1 or role.pos_index > 13) continue;
        const row = current.role_rules.get(role.role_id) orelse return error.InvalidGridFightRole;
        try addBattleEvent(events, row.battle_event_ids[role.star - 1]);
    }
    for (traits) |trait| {
        if (trait.active_layer == 0) continue;
        for (self.traits.value) |row| {
            if (row.ID != trait.team_trait_id) continue;
            for (row.BEIDList) |id| try addBattleEvent(events, id);
            break;
        }
    }
}
fn addBattleEvent(events: anytype, id: u32) !void {
    if (id == 0) return;
    for (events.items) |event| if (event.battle_event_id == id) return;
    var event = @import("protocol").client.cur_battle.BattleEventBattleInfo.init(events.allocator);
    errdefer event.deinit();
    event.battle_event_id = id;
    // Match the simulator's event-actor SP initialization; action properties
    // and skills remain owned by the installed BattleEvent character config.
    event.status = .{ .sp_bar = .{ .cur_sp = 0, .max_sp = 100000 } };
    try events.append(event);
}

fn has(values: []const u32, value: u32) bool {
    return std.mem.indexOfScalar(u32, values, value) != null;
}

fn findRole(self: *const Self, role_id: u32) !RoleRow {
    for (self.roles.value) |row| if (row.ID == role_id) return row;
    return error.InvalidGridFightRole;
}

fn findItem(self: *const Self, item_id: u32) !ItemRow {
    for (self.items.value) |row| if (row.ID == item_id) return row;
    return error.InvalidGridFightEquipment;
}

fn addMember(trait: *TeamTrait, role_id: u32, source_type: i32) !void {
    // Ordinary duplicate copies do not add another native-role contribution.
    // Source1 (Role) and source2 (Emblem) remain distinct contributions.
    for (trait.members.items) |member| {
        if (member.role_id == role_id and @intFromEnum(member.source_type) == source_type) return;
    }
    try trait.members.append(.{ .member_type = @enumFromInt(1), .role_id = role_id, .source_type = @enumFromInt(source_type) });
}

pub fn subTrait(self: *const Self, trait_id: u32, module_id: u32) u32 {
    var fallback: u32 = 0;
    for (self.sub_traits.value) |row| {
        if (row.TraitID != trait_id) continue;
        if (row.ModuleID == module_id) return row.SubTraitID;
        if (row.ModuleID == 0) fallback = row.SubTraitID;
    }
    return fallback;
}

// Source ordinal3 maps to GridFightTraitSourceMask.Dummy (1<<3).
// GameCore property collectors include it; MemberCountExceptDummy and the
// battle trait UI exclude it. Activation thresholds always use real sources.
const inherited_source: i32 = 3;
fn hasRole(trait: *const TeamTrait, role_id: u32, real_only: bool) bool {
    for (trait.members.items) |entry| {
        if (@intFromEnum(entry.member_type) != 1 or entry.role_id != role_id) continue;
        if (!real_only or @intFromEnum(entry.source_type) == 1 or @intFromEnum(entry.source_type) == 2) return true;
    }
    return false;
}
fn inheritsTrait(self: *const Self, current: anytype, traits: []const TeamTrait, trait: *const TeamTrait, role_id: u32) bool {
    if (trait.active_layer == 0) return false;
    const savior = for (traits) |*candidate| {
        if (candidate.team_trait_id == 3005 and candidate.active_layer != 0) break candidate;
    } else return false;
    if (!hasRole(savior, role_id, true)) return false;
    const definition = for (self.traits.value) |row| {
        if (row.ID == trait.team_trait_id) break row;
    } else return false;
    if (!std.mem.eql(u8, definition.TraitType, "Origin") and !std.mem.eql(u8, definition.TraitType, "Class")) return false;
    for (current.roles[0..current.role_count]) |front| {
        // Inspect actual front contributors, never a previously inherited link.
        // This keeps two Saviours from creating a recursive inheritance chain.
        if (front.pos_index >= 1 and front.pos_index <= 4 and hasRole(trait, front.role_id, true)) return true;
    }
    return false;
}
/// Attribute recipients share the battle projection's inheritance semantics.
/// A recipient is not an additional contribution toward activation/population.
pub fn isEffectRecipient(self: *const Self, current: anytype, traits: []const TeamTrait, trait: *const TeamTrait, role_id: u32) bool {
    return hasRole(trait, role_id, false) or self.inheritsTrait(current, traits, trait, role_id);
}
/// Only mutate the owned battle snapshot, after real contributors selected its
/// authored layer. Preparation/saves retain the original contribution roster.
pub fn appendBattleInheritance(self: *const Self, current: anytype, traits: []TeamTrait) !void {
    for (traits) |*trait| {
        for (current.roles[0..current.role_count]) |role| {
            if (role.pos_index < 1 or role.pos_index > 13 or hasRole(trait, role.role_id, false)) continue;
            if (self.inheritsTrait(current, traits, trait, role.role_id)) try addMember(trait, role.role_id, inherited_source);
        }
    }
}

fn applyTier(self: *const Self, trait: *TeamTrait) void {
    const count: u32 = @intCast(trait.members.items.len);
    // All33 installed TraitBasicInfo rows use GreaterEqualThan. ActivatedLayer
    // is the authored tier, not the raw number of contributing members.
    for (self.layers.value) |row| {
        if (row.TraitID != trait.team_trait_id) continue;
        trait.layer_limit = @max(trait.layer_limit, row.Layer);
        if (row.Layer <= count) trait.active_layer = @max(trait.active_layer, row.Layer);
    }
}

/// Preparation uses the live board. Entry uses its private copy after gear changes.
pub fn fromBoard(self: *const Self, a: std.mem.Allocator, current: anytype, module_id: u32) !std.ArrayList(TeamTrait) {
    var roles: [22]Role = undefined;
    for (current.roles[0..current.role_count], 0..) |role, i| roles[i] = @import("GridFightPartner.zig").traitRole(current, role);
    var items = try equipmentInputs(a, current);
    defer items.deinit();
    return self.buildWithAugments(a, roles[0..current.role_count], items.items, module_id, current.augments.items);
}

/// Project the same augmented tiers for preparation decisions, rewards and
/// battle entry. Apply the cap after mentor membership has been added.
pub fn buildWithAugments(self: *const Self, a: std.mem.Allocator, roles: []const Role, items: []const Item, module_id: u32, augments: []const u32) !std.ArrayList(TeamTrait) {
    var result = try self.build(a, roles, items, module_id);
    errdefer deinitTraits(&result);
    try self.appendAugmentTraits(a, &result, roles, augments, module_id);
    return result;
}

fn applyAugmentTierLimit(self: *const Self, traits: []TeamTrait, augments: []const u32) void {
    if (!has(augments, 330801)) return;
    for (traits) |*trait| {
        // Four means population, not the fourth tier or a synthetic Layer4.
        // Keep the real contributors for membership-dependent effects.
        trait.layer_limit = 0;
        trait.active_layer = 0;
        const count = @min(trait.members.items.len, 4);
        for (self.layers.value) |row| {
            if (row.TraitID != trait.team_trait_id or row.Layer > 4) continue;
            trait.layer_limit = @max(trait.layer_limit, row.Layer);
            if (row.Layer <= count) trait.active_layer = @max(trait.active_layer, row.Layer);
        }
    }
}

/// Returns owned messages; assign this list to GridFightInfo.traits or call
/// deinitTraits. Roles in bench cells14..22 are excluded. Board cells1..13 are
/// the current State's confirmed deployment domain.
pub fn build(self: *const Self, a: std.mem.Allocator, roles: []const Role, items: []const Item, module_id: u32) !std.ArrayList(TeamTrait) {
    var result = std.ArrayList(TeamTrait).init(a);
    errdefer deinitTraits(&result);
    for (self.traits.value) |row| {
        if (!std.mem.eql(u8, row.ActivationType, "GreaterEqualThan")) return error.UnsupportedGridFightTraitActivation;
        var trait = TeamTrait.init(a);
        errdefer trait.deinit();
        trait.team_trait_id = row.ID;
        trait.sub_trait_id = self.subTrait(row.ID, module_id);
        for (roles) |role| {
            if (role.pos_index < 1 or role.pos_index > 13) continue;
            const role_row = try self.findRole(role.role_id);
            if (has(role_row.TraitList, row.ID)) try addMember(&trait, role.role_id, 1);
            for (@import("GridFightPreparationModifiers.zig").guardian_links) |link| {
                if (role.role_id == link.role_id and row.ID == link.trait_id) try addMember(&trait, role.role_id, 1);
            }
            if (role.inherited_from_uid != 0 and std.mem.eql(u8, row.TraitType, "Class")) {
                for (roles) |partner| {
                    if (partner.uid != role.inherited_from_uid or partner.pos_index < 1 or partner.pos_index > 13) continue;
                    var inherited = has((try self.findRole(partner.role_id)).TraitList, row.ID);
                    for (items) |item| {
                        if (item.role_uid != partner.uid) continue;
                        const equipment = try self.findItem(item.item_id);
                        if (std.mem.eql(u8, equipment.EquipCategory, "Emblem") and has(equipment.EquipFuncParamList, row.ID)) inherited = true;
                    }
                    // Inherited class counts once as the owner's role membership.
                    // This source classification is simulator policy, not a recovered producer.
                    if (inherited) try addMember(&trait, role.role_id, 1);
                }
            }
            for (items) |item| {
                if (item.role_uid != role.uid) continue;
                const item_row = try self.findItem(item.item_id);
                // Hack cassettes explicitly add a trait contribution even to a native member.
                if ((!std.mem.eql(u8, item_row.EquipCategory, "Emblem") and !std.mem.eql(u8, item_row.EquipFunc, "AddTraitLayer")) or item_row.EquipFuncParamList.len == 0) continue;
                if (item_row.EquipFuncParamList[0] == row.ID) try addMember(&trait, role.role_id, 2);
            }
        }
        // NPC equipment contributes to counts without inventing a hero ID.
        // Type2 is the non-role member variant; GetRoleIdListBySource accepts
        // only type1. Its unbound tag1 stays zero, as for ordinary members.
        for (items, 0..) |item, index| {
            if (!item.owner_is_npc) continue;
            const equipment = try self.findItem(item.item_id);
            if (!std.mem.eql(u8, equipment.EquipCategory, "Emblem") or !has(equipment.EquipFuncParamList, row.ID)) continue;
            const duplicate = for (items[0..index]) |prior| {
                if (!prior.owner_is_npc or prior.role_uid != item.role_uid) continue;
                const previous = try self.findItem(prior.item_id);
                if (std.mem.eql(u8, previous.EquipCategory, "Emblem") and has(previous.EquipFuncParamList, row.ID)) break true;
            } else false;
            if (!duplicate) try trait.members.append(.{ .member_type = @enumFromInt(2), .source_type = @enumFromInt(2) });
        }
        if (trait.members.items.len == 0) {
            trait.deinit();
            continue;
        }
        self.applyTier(&trait);
        // Tag1 of TraitMember stays at its schema default: its independent
        // semantic name has not been recovered. Do not invent a role UID.
        // Scripted IHID effect-state oneofs likewise require real saved state.
        try result.append(trait);
    }
    return result;
}

/// The Feiguang strategies grant mentor membership to their deployed roles.
/// Stage identities keep their full RoleID; AvatarID identifies Jing Yuan.
pub fn appendAugmentTraits(self: *const Self, a: std.mem.Allocator, traits: *std.ArrayList(TeamTrait), roles: []const Role, augments: []const u32, module_id: u32) !void {
    defer self.applyAugmentTierLimit(traits.items, augments);
    const jingliu = has(augments, 352701);
    const yanqing = has(augments, 352702);
    if (!jingliu and !yanqing) return;
    var mentor = TeamTrait.init(a);
    errdefer mentor.deinit();
    mentor.team_trait_id = 1014;
    mentor.sub_trait_id = self.subTrait(1014, module_id);
    for (roles) |role| {
        if (role.pos_index < 1 or role.pos_index > 13) continue;
        const row = try self.findRole(role.role_id);
        const avatar_id = if (row.AvatarID == 0) row.ID else row.AvatarID;
        if (avatar_id != 1204 and !(jingliu and avatar_id == 1212) and !(yanqing and avatar_id == 1209)) continue;
        try addMember(&mentor, role.role_id, 1);
    }
    if (mentor.members.items.len == 0) {
        mentor.deinit();
        return;
    }
    for (traits.items) |*trait| {
        if (trait.team_trait_id != 1014) continue;
        for (mentor.members.items) |member| try addMember(trait, member.role_id, @intFromEnum(member.source_type));
        trait.sub_trait_id = mentor.sub_trait_id;
        self.applyTier(trait);
        mentor.deinit();
        return;
    }
    self.applyTier(&mentor);
    try traits.append(mentor);
}

pub fn deinitTraits(traits: *std.ArrayList(TeamTrait)) void {
    for (traits.items) |*trait| trait.deinit();
    traits.deinit();
}

/// Configured effect inventory for a parent or subtrait. The counter module
/// handles type2 separately; this inventory does not imply other script support.
pub fn unmodeledEffects(self: *const Self, trait_id: u32) []const u32 {
    return self.effectIds(trait_id);
}

/// Bonus rows are keyed by effect ID and cumulative milestone.
pub fn bonusRows(self: *const Self) []const BonusRow {
    return self.bonuses.value;
}

/// Authored parent rows are used to construct preparation counter snapshots.
pub fn parentTraits(self: *const Self) []const TraitRow {
    return self.traits.value;
}

/// Return configured effects for either a parent trait or an exact subtrait ID.
pub fn effectIds(self: *const Self, trait_id: u32) []const u32 {
    for (self.traits.value) |row| if (row.ID == trait_id) return row.TraitEffectList;
    for (self.sub_trait_basics.value) |row| if (row.ID == trait_id) return row.TraitEffectList;
    return &.{};
}

pub fn subTraitEffectIds(self: *const Self, parent_id: u32, sub_trait_id: u32) []const u32 {
    if (sub_trait_id == 0) return &.{};
    for (self.sub_trait_basics.value) |row| {
        if (row.ID == sub_trait_id and row.FatherTraitID == parent_id) return row.TraitEffectList;
    }
    return &.{};
}

pub fn isBonusEffect(self: *const Self, effect_id: u32) bool {
    for (self.effects.value) |row| {
        if (row.ID == effect_id) return std.mem.eql(u8, row.TraitEffectType, "TraitBonus");
    }
    return false;
}

/// Incoming battle snapshots may update only a type2 effect authored on this
/// parent. Other IDs, subtrait effects and unrelated effects are not counters.
pub fn isParentBonusEffect(self: *const Self, trait_id: u32, effect_id: u32) bool {
    for (self.traits.value) |row| {
        if (row.ID == trait_id) return has(row.TraitEffectList, effect_id) and self.isBonusEffect(effect_id);
    }
    return false;
}

/// Native D1F40F0 uses GridFightRole._ID (full RoleID), first Role then
/// GainFrontTrait. D1F3EA0 falls back to the selected role's worn equipment.
pub fn coreRoleSubTrait(self: *const Self, role: Role, inventory: []const Item) u32 {
    return self.roleChooseSubTrait(1010, role, inventory);
}
pub fn roleChooseSubTrait(self: *const Self, parent_id: u32, role: Role, inventory: []const Item) u32 {
    for ([_][]const u8{ "Role", "GainFrontTrait" }) |kind| {
        for (self.core_roles.value) |row| {
            if (row.TraitID == parent_id and row.Parameter == role.role_id and std.mem.eql(u8, row.Type, kind)) return row.SubTraitID;
        }
    }
    for (self.core_roles.value) |row| {
        if (row.TraitID != parent_id or !std.mem.eql(u8, row.Type, "Equip")) continue;
        for (inventory) |item| if (item.role_uid == role.uid and item.item_id == row.Parameter) return row.SubTraitID;
    }
    return 0;
}

/// Count each active trait once, including inherited battle membership.
pub fn activeQuality(self: *const Self, trait: *const TeamTrait, role_id: u32) ?LayerQuality {
    if (trait.active_layer == 0 or !hasRole(trait, role_id, false)) return null;
    for (self.layers.value) |row| {
        if (row.TraitID == trait.team_trait_id and row.Layer == trait.active_layer) return row.Quality;
    }
    return null;
}

pub fn equipmentCategory(self: *const Self, item_id: u32) ![]const u8 {
    return (try self.findItem(item_id)).EquipCategory;
}
pub fn roleCost(self: *const Self, role_id: u32) !u32 {
    return (try self.findRole(role_id)).Rarity;
}
pub fn effectParameter(self: *const Self, effect_id: u32, layer: u32, index: usize) ?f64 {
    for (self.effect_layers.value) |row| {
        if (row.ID == effect_id and row.Layer == layer and index < row.EffectParamList.len) return row.EffectParamList[index].Value;
    }
    return null;
}
