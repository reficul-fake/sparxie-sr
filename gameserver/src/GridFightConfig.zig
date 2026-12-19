const std = @import("std");
const Self = @This();

pub const Bootstrap = @import("GridFightBootstrap.zig");
pub const Rewards = @import("GridFightRewards.zig");
pub const Forge = @import("GridFightForge.zig");
pub const Catalog = @import("GridFightCatalog.zig");
pub const Difficulty = @import("GridFightDifficulty.zig");
pub const Effects = @import("GridFightEffects.zig");
pub const Progression = @import("GridFightProgression.zig");
pub const Lifecycle = @import("GridFightLifecycle.zig");
pub const Consumables = @import("GridFightConsumables.zig");
pub const Shop = @import("GridFightShop.zig");
pub const RoleRules = @import("GridFightRoleRules.zig");
pub const EquipmentRules = @import("GridFightEquipmentRules.zig");
pub const BattleConfig = @import("GridFightBattleConfig.zig");
pub const CombatBindings = @import("GridFightCombatBindings.zig");
pub const BattleTraits = @import("GridFightBattleTraits.zig");
pub const MonsterWaves = @import("GridFightMonsterWaves.zig");
pub const MonsterLoot = @import("GridFightMonsterLoot.zig");
pub const Encounters = @import("GridFightEncounters.zig");
pub const Supply = @import("GridFightSupply.zig");
pub const Cyrene = @import("GridFightCyrene.zig");
pub const IdolGift = @import("GridFightIdolGift.zig");
const Season = struct { SeasonID: u32, SubSeasonID: u32, ActivityModuleID: u32 = 0 };
const Division = struct { ID: u32, SeasonID: u32, DivisionLevel: u32 };

season_id: u32,
sub_season_id: u32,
division_id: u32,
activity_module_id: u32 = 0,
bootstrap: ?Bootstrap.Modes = null,
rewards: ?Rewards = null,
forge: ?Forge = null,
catalog: ?Catalog = null,
difficulty: ?Difficulty = null,
effects: ?Effects = null,
progression: ?Progression = null,
lifecycle: ?Lifecycle = null,
consumables: ?Consumables = null,
shop: ?Shop = null,
role_rules: ?RoleRules = null,
equipment_rules: ?EquipmentRules = null,
battle_config: ?BattleConfig = null,
combat_bindings: ?CombatBindings = null,
battle_traits: ?BattleTraits = null,
monster_waves: ?MonsterWaves = null,
monster_loot: ?MonsterLoot = null,
encounters: ?Encounters = null,
supply: Supply.Settings = .{},
cyrene: ?Cyrene = null,
idol_gift: ?IdolGift = null,
surprise_gift: ?IdolGift = null,
sampo_gift: ?IdolGift = null,
portal_growth: ?@import("GridFightPortalGrowth.zig").Config = null,
reincarnator_preset: @import("GridFightReincarnator.zig").EquipmentSet = .{},

// Select the latest authored phase and its highest ordinary division. Level 0 is
// the tutorial division; reporting an ordinary division skips the rookie flow.
// ID0 is not a client configuration and breaks later reward checks.
pub fn parse(a: std.mem.Allocator, season_bytes: []const u8, division_bytes: []const u8) !Self {
    const seasons = try std.json.parseFromSlice([]const Season, a, season_bytes, .{ .ignore_unknown_fields = true });
    defer seasons.deinit();
    const divisions = try std.json.parseFromSlice([]const Division, a, division_bytes, .{ .ignore_unknown_fields = true });
    defer divisions.deinit();
    return fromRows(seasons.value, divisions.value);
}

fn fromRows(seasons: []const Season, divisions: []const Division) !Self {
    var selected: ?Season = null;
    for (seasons) |row| {
        if (row.SeasonID == 0 or row.SubSeasonID == 0) return error.InvalidGridFightSeason;
        if (selected == null or row.SeasonID > selected.?.SeasonID or
            (row.SeasonID == selected.?.SeasonID and row.SubSeasonID > selected.?.SubSeasonID)) selected = row;
    }
    const season = selected orelse return error.MissingGridFightSeason;
    var division_id: ?u32 = null;
    for (divisions) |row| {
        if (row.SeasonID != season.SeasonID) continue;
        if (row.ID == 0) return error.InvalidGridFightDivision;
        if (row.DivisionLevel == 0) continue;
        if (division_id == null or row.ID > division_id.?) division_id = row.ID;
    }
    return .{
        .season_id = season.SeasonID,
        .sub_season_id = season.SubSeasonID,
        .division_id = division_id orelse return error.MissingGridFightDivision,
        .activity_module_id = season.ActivityModuleID,
    };
}

// IDs and scalar startup values are copied; no parsed JSON storage is retained.
pub fn load(a: std.mem.Allocator, season_path: []const u8, division_path: []const u8) !Self {
    const Json = @import("data/json_resource.zig");
    const seasons = try Json.load([]const Season, a, season_path);
    defer seasons.deinit();
    const divisions = try Json.load([]const Division, a, division_path);
    defer divisions.deinit();
    var result = try fromRows(seasons.value, divisions.value);
    const bootstrap_path = try std.fs.path.join(a, &.{ std.fs.path.dirname(season_path) orelse ".", "GridFightBootstrapConfig.json" });
    defer a.free(bootstrap_path);
    result.bootstrap = try Bootstrap.load(a, bootstrap_path);
    const rewards_path = try std.fs.path.join(a, &.{ std.fs.path.dirname(season_path) orelse ".", "GridFightRewardConfig.json" });
    defer a.free(rewards_path);
    result.rewards = try Rewards.load(a, rewards_path);
    errdefer result.deinit();
    result.forge = try Forge.load(a, std.fs.path.dirname(season_path) orelse ".");
    result.catalog = try Catalog.load(a, std.fs.path.dirname(season_path) orelse ".", result.season_id);
    result.catalog.?.augment_quality_weights = result.bootstrap.?.augment_quality_weights;
    result.difficulty = try Difficulty.load(a, std.fs.path.dirname(season_path) orelse ".", result.season_id);
    const effects_path = try std.fs.path.join(a, &.{ std.fs.path.dirname(season_path) orelse ".", "GridFightEffectsConfig.json" });
    defer a.free(effects_path);
    result.effects = try Effects.load(a, effects_path);
    result.progression = try Progression.load(a, std.fs.path.dirname(season_path) orelse ".");
    result.lifecycle = try Lifecycle.load(a, std.fs.path.dirname(season_path) orelse ".");
    result.consumables = try Consumables.load(a, std.fs.path.dirname(season_path) orelse ".");
    result.shop = try Shop.load(a, std.fs.path.dirname(season_path) orelse ".", result.season_id);
    // Reward identity pool keeps its existing membership; traits borrow the
    // season-filtered Shop catalog for trait-specific crystal rewards.
    for (result.rewards.?.roles.items) |*definition| {
        for (result.shop.?.roles.items) |role| {
            if (role.role_id != definition.role_id) continue;
            definition.traits = role.traits;
            break;
        }
    }
    result.role_rules = try RoleRules.load(a, std.fs.path.dirname(season_path) orelse ".", result.season_id);
    result.equipment_rules = try EquipmentRules.load(a, std.fs.path.dirname(season_path) orelse ".");
    result.battle_config = try BattleConfig.load(a, std.fs.path.dirname(season_path) orelse ".");
    result.combat_bindings = try CombatBindings.load(a, std.fs.path.dirname(season_path) orelse ".");
    result.battle_traits = try BattleTraits.load(a, std.fs.path.dirname(season_path) orelse ".");
    result.monster_waves = try MonsterWaves.load(a, std.fs.path.dirname(season_path) orelse ".");
    result.monster_loot = try MonsterLoot.load(a, std.fs.path.dirname(season_path) orelse ".");
    result.encounters = try Encounters.load(a, std.fs.path.dirname(season_path) orelse ".");
    result.cyrene = try Cyrene.load(a, std.fs.path.dirname(season_path) orelse ".");
    result.idol_gift = try IdolGift.load(a, std.fs.path.dirname(season_path) orelse ".");
    result.surprise_gift = try IdolGift.loadSurprise(a, std.fs.path.dirname(season_path) orelse ".");
    result.sampo_gift = try IdolGift.loadSampo(a, std.fs.path.dirname(season_path) orelse ".");
    result.portal_growth = try @import("GridFightPortalGrowth.zig").Config.load(a, std.fs.path.dirname(season_path) orelse ".");
    result.reincarnator_preset = try @import("GridFightReincarnator.zig").loadPreset(a, std.fs.path.dirname(season_path) orelse ".");
    return result;
}

pub fn deinit(self: *Self) void {
    if (self.sampo_gift) |*value| value.deinit();
    self.sampo_gift = null;
    if (self.portal_growth) |*value| value.deinit();
    self.portal_growth = null;
    if (self.surprise_gift) |*value| value.deinit();
    self.surprise_gift = null;
    if (self.idol_gift) |*value| value.deinit();
    self.idol_gift = null;
    if (self.cyrene) |*value| value.deinit();
    self.cyrene = null;
    if (self.encounters) |*value| value.deinit();
    self.encounters = null;
    if (self.monster_loot) |*value| value.deinit();
    self.monster_loot = null;
    if (self.monster_waves) |*value| value.deinit();
    self.monster_waves = null;
    if (self.rewards) |*rewards| rewards.deinit();
    self.rewards = null;
    if (self.forge) |*forge| forge.deinit();
    self.forge = null;
    if (self.catalog) |*catalog| catalog.deinit();
    self.catalog = null;
    if (self.difficulty) |*difficulty| difficulty.deinit();
    self.difficulty = null;
    if (self.effects) |*effects| effects.deinit();
    self.effects = null;
    if (self.consumables) |*value| value.deinit();
    self.consumables = null;
    if (self.lifecycle) |*value| value.deinit();
    self.lifecycle = null;
    if (self.progression) |*progression| progression.deinit();
    self.progression = null;
    if (self.shop) |*shop| shop.deinit();
    self.shop = null;
    if (self.role_rules) |*rules| rules.deinit();
    self.role_rules = null;
    if (self.equipment_rules) |*rules| rules.deinit();
    self.equipment_rules = null;
    if (self.combat_bindings) |*value| value.deinit();
    self.combat_bindings = null;
    if (self.battle_config) |*value| value.deinit();
    self.battle_config = null;
    if (self.battle_traits) |*value| value.deinit();
    self.battle_traits = null;
}
