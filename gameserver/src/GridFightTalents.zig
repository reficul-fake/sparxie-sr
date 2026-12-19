//! Permanent and seasonal advantage-layout rules share the installed table rows.
//! Publishing unlocked IDs is separate from applying individual talent effects.
const std = @import("std");
const Json = @import("data/json_resource.zig");
const Self = @This();

pub const Tree = enum { permanent, season };
pub const Param = struct { Value: f64 };
pub const Row = struct {
    ID: u32,
    SeasonID: u32 = 0,
    IsOCEffective: u32 = 0,
    EffectParamList: []const Param = &.{},
};

pub const Bonuses = struct {
    attack: f64 = 0,
    hp: f64 = 0,
    defense: f64 = 0,
    crit_chance: f64 = 0,
    crit_damage: f64 = 0,
    break_effect: f64 = 0,
    resist: f64 = 0,
    damage: f64 = 0,
    damage_reduce: f64 = 0,
    heal: f64 = 0,
    shield: f64 = 0,
    luck_damage: f64 = 0,
};

// Derived once from the unlocked trees; event owners apply these scalar rules.
pub const Active = struct {
    bonuses: Bonuses = .{},
    node_battle_heal: u32 = 0,
    opening_basic_equipment: u32 = 0,
    chapter_gold: u32 = 0,
    boss_basic_equipment: bool = false,
    extra_supply_choice: bool = false,
    augment_individual_refreshes: u32 = 0,
    chapter_experience: u32 = 0,
    portal_refreshes: u32 = 0,
    encounter_refreshes: u32 = 0,
    supply_refreshes: u32 = 0,
    diamond_supply: bool = false,
    zero_streak_gold: u32 = 0,
    encounter_max_quality: u32 = 0,
    trotter_chance: f64 = 0,
    lethal_av_reduction: u32 = 0,
    chapter_two_items: bool = false,
    health_loss_step: u32 = 0,
    health_loss_gold: u32 = 0,
    first_lethal_protection: bool = false,
    streak_threshold: u32 = 0,
    streak_gold: u32 = 0,
    reward_enemy_hp_damage: f64 = 0,
    battle_start_sp: u32 = 0,
    final_boss_remaining_turns: u32 = 0,
    final_boss_heal: u32 = 0,
    front_techniques: bool = false,
};

permanent: std.json.Parsed([]const Row),
season: std.json.Parsed([]const Row),
season_id: u32,

pub fn load(a: std.mem.Allocator, directory: []const u8, season_id: u32) !Self {
    const permanent_path = try std.fs.path.join(a, &.{ directory, "GridFightTalent.json" });
    defer a.free(permanent_path);
    const season_path = try std.fs.path.join(a, &.{ directory, "GridFightSeasonTalent.json" });
    defer a.free(season_path);
    const permanent = try Json.load([]const Row, a, permanent_path);
    errdefer permanent.deinit();
    const season = try Json.load([]const Row, a, season_path);
    return .{ .permanent = permanent, .season = season, .season_id = season_id };
}

pub fn deinit(self: *Self) void {
    self.permanent.deinit();
    self.season.deinit();
}

fn rows(self: *const Self, tree: Tree) []const Row {
    return switch (tree) {
        .permanent => self.permanent.value,
        .season => self.season.value,
    };
}

fn inSeason(self: *const Self, row: Row) bool {
    return row.SeasonID == 0 or row.SeasonID == self.season_id;
}

// Default-max policy uses exactly the same retained rows as effect lookup.
// OC restrictions affect execution, not the UI's unlocked talent list.
pub fn appendUnlocked(self: *const Self, tree: Tree, out: *std.ArrayList(u32)) !void {
    for (self.rows(tree)) |row| {
        if (!self.inSeason(row)) continue;
        if (std.mem.indexOfScalar(u32, out.items, row.ID) == null) try out.append(row.ID);
    }
}

fn value(row: Row, index: usize) f64 {
    if (index >= row.EffectParamList.len) return 0;
    return row.EffectParamList[index].Value;
}

fn count(row: Row, index: usize) u32 {
    return @intFromFloat(value(row, index));
}

pub fn activate(self: *const Self, permanent_ids: []const u32, season_ids: []const u32, over_charge: bool) Active {
    var active = Active{};
    inline for (.{ Tree.permanent, Tree.season }) |tree| {
        const unlocked_ids = switch (tree) {
            .permanent => permanent_ids,
            .season => season_ids,
        };
        for (self.rows(tree)) |row| {
            if (!self.inSeason(row) or (over_charge and row.IsOCEffective == 0)) continue;
            if (std.mem.indexOfScalar(u32, unlocked_ids, row.ID) == null) continue;
            switch (tree) {
                .permanent => switch (row.ID) {
                    1011 => active.front_techniques = true,
                    1021 => active.bonuses.attack += value(row, 0),
                    1022 => active.bonuses.hp += value(row, 0),
                    1031 => active.chapter_gold += count(row, 0),
                    1041 => active.bonuses.crit_chance += value(row, 0),
                    1042 => active.bonuses.defense += value(row, 0),
                    1051 => active.bonuses.crit_damage += value(row, 0),
                    1061 => active.boss_basic_equipment = true,
                    1062 => active.extra_supply_choice = true,
                    1071 => active.bonuses.break_effect += value(row, 0),
                    1072 => active.augment_individual_refreshes += 1,
                    1073 => active.bonuses.resist += value(row, 0),
                    1081 => {
                        active.opening_basic_equipment += count(row, 1);
                        active.node_battle_heal += count(row, 2);
                    },
                    else => {},
                },
                .season => switch (row.ID) {
                    2011 => {
                        active.battle_start_sp += count(row, 0);
                        active.final_boss_remaining_turns = count(row, 1);
                        active.final_boss_heal += count(row, 2);
                    },
                    2021, 3041, 4042 => active.bonuses.attack += value(row, 0),
                    2022, 2043, 3032, 3062, 4022 => active.bonuses.damage_reduce += value(row, 0),
                    2031, 3033, 4051 => active.bonuses.defense += value(row, 0),
                    2032, 3044, 4043 => active.bonuses.hp += value(row, 0),
                    2033, 3042, 4053 => active.bonuses.crit_chance += value(row, 0),
                    2041, 3043 => active.bonuses.break_effect += value(row, 0),
                    2042, 3022, 4021 => active.bonuses.crit_damage += value(row, 0),
                    2044, 3021 => active.bonuses.resist += value(row, 0),
                    // 2051 applies at chapter two/three start, not per battle.
                    2051 => active.chapter_experience += count(row, 0),
                    2061 => active.reward_enemy_hp_damage += value(row, 0),
                    2062, 3031, 4041 => active.bonuses.damage += value(row, 0),
                    2063 => active.diamond_supply = true,
                    3011 => {
                        active.zero_streak_gold = @max(active.zero_streak_gold, count(row, 0));
                        active.encounter_max_quality = @max(active.encounter_max_quality, count(row, 1));
                        active.bonuses.heal += value(row, 2);
                        active.bonuses.shield += value(row, 2);
                    },
                    3051 => active.portal_refreshes += count(row, 0),
                    3061 => active.encounter_refreshes += count(row, 0),
                    3063 => active.supply_refreshes += count(row, 0),
                    4011 => {
                        active.trotter_chance += value(row, 0);
                        active.bonuses.damage_reduce += value(row, 1);
                        active.bonuses.luck_damage += value(row, 2);
                    },
                    4031 => active.lethal_av_reduction += count(row, 0),
                    4032 => active.chapter_two_items = true,
                    4052 => {
                        active.health_loss_step = count(row, 0);
                        active.health_loss_gold += count(row, 1);
                    },
                    4061 => {
                        active.first_lethal_protection = true;
                        // Damage amplification and increased dealt damage share
                        // the server's damage projection in this integration.
                        active.bonuses.damage += value(row, 0);
                        active.streak_threshold = count(row, 1);
                        active.streak_gold = count(row, 2);
                    },
                    else => {},
                },
            }
        }
    }
    return active;
}
