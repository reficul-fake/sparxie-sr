//! Mode role attributes: one server-granted delta for preparation and battle.
//! Native RoleStar, equipment modifiers and trait effects remain client sources;
//! do not send their base/static values a second time through AdditionalProperty.
const std = @import("std");
const Protocol = @import("protocol").client;
const Wire = Protocol.grid_fight;
const Game = @import("GridFightState.zig");
const Config = @import("GridFightConfig.zig");
const Traits = @import("GridFightBattleTraits.zig");
const Core = @import("GridFightCoreRole.zig");
const RolePassives = @import("GridFightRolePassives.zig");
const AugmentProperties = @import("GridFightAugmentProperties.zig");

// AvatarPropertyType IDs, not AbilityProperty/RtAbilityProperty ordinals.
// Ratios and changes use the existing uint/1000 wire representation.
pub const Id = enum(u32) {
    crit_chance = 5,
    crit_damage = 6,
    resist = 11,
    break_effect = 58,
    attack = 1001,
    defense = 1005,
    hp = 1009,
    heal = 1013,
    damage = 1014,
    damage_reduce = 1018,
    shield = 1019,
    speed = 1020,
    luck = 1024,
    luck_damage = 1025,
    front = 1027,
    back = 1030,
    init_sp = 1045,
    elation_damage = 1051,
    quantum = 1052,
};
const Binding = struct { id: Id, field: []const u8 };
const bindings = [_]Binding{
    .{ .id = .attack, .field = "attack" },
    .{ .id = .defense, .field = "defense" },
    .{ .id = .crit_chance, .field = "crit_chance" },
    .{ .id = .crit_damage, .field = "crit_damage" },
    .{ .id = .break_effect, .field = "break_effect" },
    .{ .id = .resist, .field = "resist" },
    .{ .id = .front, .field = "front" },
    .{ .id = .back, .field = "back" },
    .{ .id = .damage, .field = "damage" },
    .{ .id = .damage_reduce, .field = "damage_reduce" },
    .{ .id = .speed, .field = "speed" },
    .{ .id = .hp, .field = "hp" },
    .{ .id = .luck, .field = "luck" },
    .{ .id = .luck_damage, .field = "luck_damage" },
    .{ .id = .heal, .field = "heal" },
    .{ .id = .shield, .field = "shield" },
    .{ .id = .init_sp, .field = "init_sp" },
    .{ .id = .quantum, .field = "quantum" },
};

// Borrow the existing config tables. This binding is rebuilt on save restore;
// only granted gains/role state are saved, not rule storage or derived totals.
pub const Rules = struct { shop: Config.Shop, herta_epoch_power_ratio: f64, combat_bindings: ?Config.CombatBindings = null };
pub fn rulesFromConfig(config: Config) ?Rules {
    const shop = config.shop orelse return null;
    const battle = config.battle_config orelse return null;
    return .{ .shop = shop, .herta_epoch_power_ratio = battle.herta_epoch_power_ratio, .combat_bindings = config.combat_bindings };
}

pub fn add(properties: anytype, id: Id, value: u32) !void {
    if (value == 0) return;
    for (properties.items) |*entry| {
        if (entry.key == @intFromEnum(id)) {
            entry.value += value;
            return;
        }
    }
    try properties.append(.{ .key = @intFromEnum(id), .value = value });
}

pub fn hertaValue(current: *const Game.Active) !u32 {
    if (std.mem.indexOfScalar(u32, current.augments.items, 352601) == null) return 0;
    const rules = current.property_rules orelse return 0;
    var total: u32 = 0;
    for (current.roles[0..current.role_count]) |owned| {
        if (owned.role_id == 1013) total += try rules.shop.sellPrice(owned.role_id, owned.star);
    }
    return total;
}

// Publish native equipment identity/modifiers as before. The client owns their
// authored stat arithmetic and effect triggers, including temporary Day items.
pub fn appendEquipmentUIDs(current: *const Game.Active, uid: u32, items: *std.ArrayList(u32)) !void {
    for (current.equipment.items) |equipment| {
        if (equipment.role_uid == uid) try items.append(equipment.info.uid);
    }
}
pub fn appendBattleEquipment(a: std.mem.Allocator, current: *const Game.Active, uid: u32, items: *std.ArrayList(Protocol.grid_fight_battle.EquipmentData)) !void {
    for (current.equipment.items) |equipment| {
        if (equipment.role_uid != uid) continue;
        _ = try current.equipment_rules.equipment(equipment.info.item_id);
        var item = Protocol.grid_fight_battle.EquipmentData.init(a);
        errdefer item.deinit();
        item.item_id = equipment.info.item_id;
        item.uid = equipment.info.uid;
        item.source_type = @enumFromInt(0);
        try items.append(item);
    }
}

pub fn synchronize(game: *Game, a: std.mem.Allocator, module_id: u32, notify: *Wire.SyncUpdateResultScNotify) !bool {
    if (game.active == null or game.hasLiveBattle()) return false;
    var source = Wire.UpdateSource.init(a);
    errdefer source.deinit();
    const projected = try preparation(a, &game.active.?, module_id);
    if (projected.traveler_random != game.preparation_properties.traveler_random) {
        try source.updates.append(.{ .payload = .{ .modifier = @import("GridFightPreparationModifiers.zig").traveler(&game.active.?) } });
    }
    for (projected.values[0..projected.count]) |values| {
        if (values.same(game.preparation_properties.get(values.uid))) continue;
        // A move/craft/merge may already carry this role. Keep one update and
        // refresh its map rather than triggering a second role animation.
        var present = false;
        for (notify.sources.items) |*existing_source| for (existing_source.updates.items) |*member_delta| {
            const role = if (member_delta.get_payload_ptr(.update_role)) |v| v else if (member_delta.get_payload_ptr(.add_role)) |v| v else continue;
            if (role.uid != values.uid) continue;
            role.properties.clearRetainingCapacity();
            try values.append(&role.properties);
            present = true;
        };
        if (!present) {
            const role = for (game.active.?.roles[0..game.active.?.role_count]) |owned| {
                if (owned.uid == values.uid) break owned;
            } else unreachable;
            try source.updates.append(.{ .payload = .{ .update_role = try game.makeRole(a, role) } });
        }
    }
    game.preparation_properties = projected;
    if (source.updates.items.len == 0) {
        source.deinit();
        return false;
    }
    try notify.sources.append(source);
    return true;
}

pub const Bonuses = struct {
    uid: u32 = 0,
    attack: u32 = 0,
    defense: u32 = 0,
    crit_chance: u32 = 0,
    crit_damage: u32 = 0,
    break_effect: u32 = 0,
    resist: u32 = 0,
    front: u32 = 0,
    back: u32 = 0,
    damage: u32 = 0,
    damage_reduce: u32 = 0,
    speed: u32 = 0,
    luck: u32 = 0,
    hp: u32 = 0,
    luck_damage: u32 = 0,
    heal: u32 = 0,
    shield: u32 = 0,
    init_sp: u32 = 0,
    quantum: u32 = 0,
    fn same(self: @This(), other: @This()) bool {
        return std.meta.eql(self, other);
    }
    fn append(self: @This(), properties: anytype) !void {
        inline for (bindings) |binding| {
            try add(properties, binding.id, @field(self, binding.field));
        }
    }
};
/// Last projected values are transient session state, not saved stat gains.
pub const Projection = struct {
    traveler_random: ?usize = null,
    values: [22]Bonuses = [_]Bonuses{.{}} ** 22,
    count: usize = 0,
    pub fn get(self: *const @This(), uid: u32) Bonuses {
        for (self.values[0..self.count]) |value| if (value.uid == uid) return value;
        return .{ .uid = uid };
    }
};
const Formula = struct {
    team: AugmentProperties.Team = .{},
    subtype: u32 = 0,
    value: u32 = 0,
    black_speed: u32 = 0,
    black_back: u32 = 0,
    cyrene_damage: u32 = 0,
    cyrene_damage_reduce: u32 = 0,
    cyrene_speed: u32 = 0,
    memory_front: u32 = 0,
    gemi_luck: u32 = 0,
    gilgamesh: Config.RoleRules.LuckDamage = .{},
    herta_power: u32 = 0,
    reserve_rules: ?*const Config.RoleRules = null,
    fn forRole(self: @This(), role: Game.Role) Bonuses {
        var result = Bonuses{ .uid = role.uid, .damage = role.permanent_damage, .damage_reduce = role.portal_growth.damage_reduce, .front = role.portal_growth.front, .back = role.portal_growth.back, .speed = role.portal_growth.speed, .hp = role.portal_growth.hp };
        if (role.role_id == 1013 or role.role_id == 1401) {
            result.front += self.herta_power;
            result.back += self.herta_power;
        }
        // Portal144 text maps the four authored parameters to two/three-star
        // three-cost roles. These follow the current RoleID and star after
        // merges, including bench previews; no separate saved bonus counter.
        if (self.reserve_rules) |rules| {
            if (rules.get(role.role_id)) |entry| {
                if (entry.rarity == 3 and role.star >= 2) {
                    result.speed += if (role.star == 2) @as(u32, 110) else 330;
                    result.damage += if (role.star == 2) @as(u32, 220) else 660;
                }
            }
        }
        if (role.pos_index < 1 or role.pos_index > 13) return result;
        switch (self.subtype) {
            2503 => {
                if (role.pos_index == 1) result.front += self.value;
                if (role.pos_index == 5) result.back += self.value;
            },
            2505 => result.damage += self.value,
            2506 => {
                result.front += self.value;
                result.back += self.value;
            },
            else => {},
        }
        result.luck = self.gemi_luck;
        result.luck_damage += if (role.role_id == 1509) self.gilgamesh.own else self.gilgamesh.team;
        result.damage += self.cyrene_damage;
        result.damage_reduce += self.cyrene_damage_reduce;
        result.speed += self.black_speed + self.cyrene_speed;
        if (role.role_id == 8007) result.front += self.memory_front;
        // Native StarConfig's property source already reads RoleStar's
        // GeneralPropertyModifyList (including1021). Its separate backend
        // modifier reads BackSpeedRewrite/BackSpeedAddedRatio. This map carries
        // server-granted extras only; no fixed backend speed is added here.
        if (role.role_id == 1307) result.back += self.black_back;
        return result;
    }
};
/// Server-owned conditional gains shared by preparation and battle.
/// Authored TraitLayer properties and installed ability math stay native.
fn formula(current: *const Game.Active, traits: []const Protocol.grid_fight_battle.TeamTrait, herta_value: u32) !Formula {
    const Enhance = @import("GridFightEnhance.zig");
    var result = Formula{
        .black_speed = @intFromFloat(@round(Enhance.blackSwanParameter(current, 4) * 1000)),
        .black_back = @intFromFloat(@round(Enhance.blackSwanParameter(current, 6) * 1000)),
        .cyrene_damage = current.cyrene_state.damage + current.cyrene_state.poem_damage,
        .cyrene_damage_reduce = current.cyrene_state.damage_reduce + current.cyrene_state.poem_damage_reduce,
        .cyrene_speed = current.cyrene_state.poem_speed,
        .memory_front = current.cyrene_state.memory_front,
        .gemi_luck = current.npc_effects.gemi_purchases * 10,
        .gilgamesh = try RolePassives.gilgamesh(current),
        .reserve_rules = if (current.selected_portal_id == 144) &current.role_rules else null,
    };
    if (current.property_rules) |rules| {
        result.herta_power = @intFromFloat(@round(@as(f64, @floatFromInt(herta_value)) * rules.herta_epoch_power_ratio * 1000));
        if (rules.combat_bindings) |*bindings_for_team| result.team = try AugmentProperties.collect(current, traits, bindings_for_team);
    }
    const trait = for (traits) |value| {
        if (value.team_trait_id == 1010 and value.active_layer != 0 and value.sub_trait_id != 0) break value;
    } else return result;
    if (trait.sub_trait_id != 2503 and trait.sub_trait_id != 2505 and trait.sub_trait_id != 2506) return result;
    const effects = current.battle_trait_rules.subTraitEffectIds(1010, trait.sub_trait_id);
    if (effects.len == 0) return error.MissingGridFightCoreRoleParameters;
    const ratio = current.battle_trait_rules.effectParameter(effects[0], trait.active_layer, 0) orelse return error.MissingGridFightCoreRoleParameters;
    var count: u32 = 1;
    if (trait.sub_trait_id == 2505) {
        count = 0;
        for (current.roles[0..current.role_count]) |role| {
            if (role.pos_index < 1 or role.pos_index > 13) continue;
            if (try current.battle_trait_rules.roleCost(role.role_id) == 5) count += 1;
        }
    } else if (trait.sub_trait_id == 2506) {
        count = 0;
        for (current.equipment.items) |item| {
            const deployed = for (current.roles[0..current.role_count]) |role| {
                if (role.uid == item.role_uid and role.pos_index >= 1 and role.pos_index <= 13) break true;
            } else false;
            if (!deployed and !@import("GridFightNpc.zig").isActiveOwner(current, item.role_uid)) continue;
            const row = try current.equipment_rules.equipment(item.info.item_id);
            if (std.mem.eql(u8, row.EquipCategory, "Emblem")) count += 1;
        }
    }
    result.subtype = trait.sub_trait_id;
    result.value = @intFromFloat(@round(ratio * @as(f64, @floatFromInt(count)) * 1000));
    return result;
}
fn roleBonuses(current: *const Game.Active, traits: []const Protocol.grid_fight_battle.TeamTrait, effect: Formula, role: Game.Role) !Bonuses {
    var result = effect.forRole(role);
    // Talent rows are server-owned deltas. Reuse the same absolute property
    // projection for preparation and battle; native role/equipment/trait sources
    // keep their existing values and are not included in this talent sum.
    inline for (.{ "attack", "hp", "defense", "crit_chance", "crit_damage", "break_effect", "resist", "damage", "damage_reduce", "heal", "shield", "luck_damage" }) |field| {
        @field(result, field) += @intFromFloat(@round(@field(current.talents.bonuses, field) * 1000));
    }
    if (current.property_rules) |rules| if (rules.combat_bindings) |combat_rules| {
        try AugmentProperties.append(current, traits, &combat_rules, effect.team, role, &result);
        result.damage_reduce += @intFromFloat(@round(combat_rules.damageReduction(current.augments.items) * 1000));
        if (std.mem.indexOfScalar(u32, current.augments.items, 250201) != null) {
            const steps = @import("GridFightNodeEffects.zig").combatGrowthSteps(current, 250201);
            result.speed += @intFromFloat(@round((combat_rules.speed_growth.base + combat_rules.speed_growth.per_node * @as(f64, @floatFromInt(steps))) * 1000));
        }
        if (std.mem.indexOfScalar(u32, current.augments.items, 351301) != null) {
            const steps = @import("GridFightNodeEffects.zig").combatGrowthSteps(current, 351301);
            const power: u32 = @intFromFloat(@round((combat_rules.power_growth.base + combat_rules.power_growth.per_node * @as(f64, @floatFromInt(steps))) * 1000));
            result.front += power;
            result.back += power;
        }
    };
    try @import("GridFightEquipmentEffects.zig").appendProperties(current, role, &result);
    try @import("GridFightTraitProperties.zig").append(current, traits, role, effect.team.traveler_bonus, &result);
    return result;
}
pub fn appendBattle(current: *const Game.Active, traits: []const Protocol.grid_fight_battle.TeamTrait, roles: []Protocol.grid_fight_battle.RoleData, herta_value: u32) !void {
    const effect = try formula(current, traits, herta_value);
    for (roles) |*role| {
        var actor = Game.Role{ .uid = role.uid, .role_id = role.role_id, .pos_index = role.pos_index, .star = role.star };
        for (current.roles[0..current.role_count]) |owned| {
            if (owned.uid != role.uid) continue;
            actor.permanent_damage = owned.permanent_damage;
            actor.portal_growth = owned.portal_growth;
            break;
        }
        const bonuses = try roleBonuses(current, traits, effect, actor);
        try bonuses.append(&role.properties);
    }
}
pub fn preparation(a: std.mem.Allocator, current: *const Game.Active, module_id: u32) !Projection {
    var result = Projection{ .traveler_random = @import("GridFightTraitProperties.zig").travelerRandom(current) };
    result.count = current.role_count;
    for (current.roles[0..current.role_count], 0..) |role, i| result.values[i].uid = role.uid;
    var traits = try current.battle_trait_rules.fromBoard(a, current, module_id);
    defer Traits.deinitTraits(&traits);
    try Core.appendBattle(a, current, traits.items);
    const effect = try formula(current, traits.items, try hertaValue(current));
    for (current.roles[0..current.role_count], 0..) |role, i| result.values[i] = try roleBonuses(current, traits.items, effect, role);
    return result;
}
pub fn appendRoleProperties(a: std.mem.Allocator, current: *const Game.Active, role: Game.Role, properties: anytype) !void {
    // CoreRoleChoose overrides its subtype itself. ModuleSubTrait's fallback
    // does not affect1010 membership/activation or the selected core subtype.
    const projected = try preparation(a, current, 0);
    try projected.get(role.uid).append(properties);
}
