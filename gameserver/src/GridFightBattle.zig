//! 4.5.51 GridFight front/back deployment; no lobby-lineup dependency.
const std = @import("std");
const protocol = @import("protocol");
const Scene = protocol.client.cur_battle;
const Grid = protocol.client.grid_fight_battle;
const State = @import("GridFightState.zig");
const Config = @import("GridFightConfig.zig");
const TrialState = @import("TrialState.zig");
const BattleAugments = @import("GridFightBattleAugments.zig");
const SkillPointRewards = @import("GridFightSkillPointRewards.zig");
const Properties = @import("GridFightProperties.zig");

pub const Profiles = struct {
    trials: *const TrialState,
    configured: []const @import("data/game_config.zig").Avatar = &.{},
};

// A retry uses the edited board, but keeps this node's issued enemies and drops.
pub fn rebuild(a: std.mem.Allocator, saved: *const State.Active, config: *const Config, profiles: Profiles, battle_id: u32, previous: Scene.SceneBattleInfo) !Scene.SceneBattleInfo {
    var result = try build(a, saved, config, profiles, battle_id, previous.logic_random_seed);
    errdefer result.deinit();
    // Reuse the boss's frozen drops without restoring adds from an earlier attempt.
    const node = saved.initial.node;
    if ((try config.battle_config.?.stage(node.route_id, node.chapter_id, node.section_id)).is_boss) {
        const monster = &result.monster_wave_list.items[0].monster_list.items[0];
        const frozen = previous.monster_wave_list.getLast().monster_list.items[0];
        if (frozen.monster_id == monster.monster_id) {
            const copy = try frozen.dupe(a);
            monster.deinit();
            monster.* = copy;
        }
        return result;
    }
    for (result.monster_wave_list.items) |*wave| wave.deinit();
    result.monster_wave_list.clearRetainingCapacity();
    for (previous.monster_wave_list.items) |old| {
        var wave = try old.dupe(a);
        errdefer wave.deinit();
        try result.monster_wave_list.append(wave);
    }
    return result;
}

pub fn build(a: std.mem.Allocator, saved: *const State.Active, config: *const Config, profiles: Profiles, battle_id: u32, seed: u32) !Scene.SceneBattleInfo {
    var view = saved.*;
    view.equipment = try saved.equipment.clone();
    defer view.equipment.deinit();
    var curse_rng = std.Random.DefaultPrng.init(@as(u64, seed) ^ 0xF47E);
    try @import("GridFightFateEquipment.zig").prepareBattle(&view, curse_rng.random());
    if (config.combat_bindings) |*rules| try BattleAugments.prepareEquipment(&view, rules, seed);
    try @import("GridFightRolePassives.zig").prepareBlade(&view, config, seed);
    const current = &view;
    const inputs = if (config.battle_config) |*value| value else return error.MissingGridFightBattleConfig;
    const trait_rules = if (config.battle_traits) |*value| value else return error.MissingGridFightBattleTraits;
    const node = current.initial.node;
    const stage = try @import("GridFightEntertainment.zig").stage(current, inputs);
    const monsters = current.monsterWaves();
    var result = Scene.SceneBattleInfo.init(a);
    errdefer result.deinit();
    result.battle_id = battle_id;
    result.stage_id = stage.stage_id;
    result.world_level = inputs.special_avatar_world_level;
    result.logic_random_seed = seed;
    result.monster_wave_length = @intCast(monsters.wave_count);
    result.grid_fight_data = Grid.GridFightInfo.init(a);
    const grid = &result.grid_fight_data.?;
    grid.battle_wave_id = 1;
    grid.grid_fight_lineup_hp = current.hp;
    grid.is_overlock = current.is_over_charge_mode;
    const global_values = @import("GridFightGlobalValues.zig");
    try global_values.appendBattle(current.global_values.items, grid);
    // Both spin count and strength use owned copies, before temporary stars
    // or curses change their combat profile.
    const herta_value = try Properties.hertaValue(saved);
    if (std.mem.indexOfScalar(u32, current.augments.items, 352601) != null) {
        try global_values.setBattleProperty(grid, "Augment352601_SavedValue01", herta_value);
    }
    // Native OnInitialize reads root#12 and context#2 to select the exact
    // EnemyDifficultyLv row. The client owns its HP/attack/speed multipliers.
    const difficulty = if (config.difficulty) |*value| value else return error.MissingGridFightDifficulty;
    grid.enemy_difficulty_level = try difficulty.enemyLevel(current.division_id, current.augment_enemy_difficulty + current.encounter.difficulty_add, current.augments.items, current.keep_win_count, stage.is_boss or stage.is_encounter) -| current.cyrene_state.difficulty_reduction;
    grid.context = .{ .chapter_id = node.chapter_id, .section_id = node.section_id, .node_type = Config.BattleConfig.nativeNodeType(stage.node_type) };
    // OnBattleInstanceCreated joins the chapter/section base-HP/attack row
    // with this division's multipliers; the server does not duplicate the math.
    grid.division_id = current.division_id;
    // E609685 reads GMMN+0x78;0 skips progress-statistics initialization.
    grid.penalty_rule_id = stage.penalty_rule_id;
    const rank_gain = current.cyrene_state.front_rank + if (config.combat_bindings) |combat_rules| combat_rules.frontRank(current.augments.items) else @as(u32, 0);
    grid.traits = try trait_rules.fromBoard(a, current, config.activity_module_id);
    const promotion = if (config.combat_bindings) |*rules| BattleAugments.promote(&view, grid.traits.items, rules, seed) else null;
    try trait_rules.appendBattleInheritance(current, grid.traits.items);
    for (current.roles[0..current.role_count]) |owned| {
        if (owned.pos_index >= 14) continue;
        if (owned.pos_index < 1) return error.InvalidGridFightRolePlacement;
        const front = owned.pos_index <= 4;
        // FrontBackType controls bonuses; physical placement chooses the carrier.
        const profile = try inputs.profile(profiles.trials, owned.role_id);
        for (grid.roles.items) |existing| {
            if (existing.avatar_id == profile.avatar_id) return error.DuplicateGridFightBattleAvatar;
        }
        var role = Grid.RoleData.init(a);
        errdefer role.deinit();
        role.role_id = owned.role_id;
        role.star = owned.star;
        role.pos_index = owned.pos_index;
        role.avatar_id = profile.avatar_id;
        role.uid = owned.uid;
        try Properties.appendBattleEquipment(a, current, owned.uid, &role.equipment);
        try @import("GridFightPartner.zig").appendBattle(a, current, grid.traits.items, &role);
        if (promotion) |bonus| {
            if (bonus.uid == owned.uid) {
                try Properties.add(&role.properties, .front, bonus.power);
                try Properties.add(&role.properties, .back, bonus.power);
            }
        }
        // Keep holes in the two lineups. Score the exact stars, traits and
        // equipment in this battle, including temporary changes for this node.
        const power = try inputs.constants.power.score(try inputs.role(owned.role_id), trait_rules, grid.traits.items, &role);
        const avatars = if (front) &result.battle_avatar_list else &grid.lineup;
        const local_slot = owned.pos_index - @as(u32, if (front) 1 else 5);
        var avatar = try TrialState.toBattle(a, profile, 1, local_slot, inputs.special_avatar_world_level);
        avatar.total_power = power;
        if (front) avatar.sp_bar.?.cur_sp = avatar.sp_bar.?.max_sp / 2;
        // The account supplies Eidolons only. Keep the mode's gear and traces.
        const account = @import("manager/battle_mgr.zig").battleAvatarConfig(a, profile.avatar_id, profiles.configured);
        const base_rank = if (account) |entry| entry.rank else 0;
        avatar.rank = @min(6, base_rank +| (if (front) rank_gain else 0));
        avatars.append(avatar) catch |err| {
            avatar.deinit();
            return err;
        };
        try grid.roles.append(role);
    }
    if (grid.roles.items.len == 0) return error.InvalidGridFightRole;
    try @import("GridFightRolePassives.zig").bindElationHero(current, grid);
    if (current.talents.front_techniques) {
        // RoleData carries the base AvatarID; BattleAvatar.id is SpecialAvatarID
        // and must not be used to construct ordinary technique buff identities.
        // Emit every front technique by position1..4, retaining native slots.
        // Apply battle effects directly, without filtering scene-domain groups.
        var leader_index: ?u32 = null;
        for (0..4) |slot| {
            for (grid.roles.items) |role| {
                if (role.pos_index != slot + 1) continue;
                const avatar_index: u32 = @intCast(slot);
                if (leader_index == null) leader_index = avatar_index;
                try @import("BattleTechniqueBuffs.zig").append(a, &result, role.avatar_id, avatar_index, leader_index.?);
                break;
            }
        }
    }
    try @import("GridFightCoreRole.zig").appendBattle(a, current, grid.traits.items);
    try @import("GridFightHunter.zig").appendBattle(a, current, grid.traits.items);
    try @import("GridFightNpc.zig").appendBattle(a, current, grid);
    try trait_rules.appendBattleEvents(current, grid.traits.items, &result.battle_event);
    try Properties.appendBattle(current, grid.traits.items, grid.roles.items, herta_value);
    try @import("GridFightTraitBonusState.zig").appendBattle(current.trait_bonus_counters.items, current.trait_bonus_plans.items, trait_rules, grid.traits.items);
    try @import("GridFightElation.zig").appendBattle(a, trait_rules, current.elation_state, current.equipment.items, grid.traits.items);
    for (current.augments.items) |id| try grid.augments.append(.{ .augment_id = id });
    if (current.selected_portal_id) |id| try grid.portals.append(.{ .portal_id = id });
    for (monsters.waves[0..monsters.wave_count], 0..) |planned, wave_index| {
        var wave = Scene.SceneMonsterWave.init(a);
        errdefer wave.deinit();
        wave.battle_wave_id = @intCast(wave_index + 1);
        // A nonzero FormationWave ID creates MonsterWaveGridFightExtra;
        // the installed IDs1..5 match their MaxTeammateCount, not wave size.
        wave.monster_param = .{ .level = stage.level, .formation_wave_id = planned.max_teammate_count };
        for (planned.monsters[0..planned.count]) |chosen| {
            const monster = try inputs.monster(chosen.monster_id, chosen.star, stage.stage_id);
            // Each saved preview entry retains the same current3/475/8 star
            // branch in battle; common wave.elite_group is independent.
            var grid_monster = Grid.GridFightMonsterData.init(a);
            errdefer grid_monster.deinit();
            grid_monster.star = chosen.star;
            try wave.monster_list.append(.{
                .monster_id = monster.monster_id,
                .extra_info = .{ .value = .{ .grid_fight = grid_monster } },
            });
        }
        try result.monster_wave_list.append(wave);
    }
    if (config.monster_loot) |*loot| {
        var targets: [Config.MonsterWaves.max_waves * Config.MonsterWaves.max_monsters]*std.ArrayList(Grid.MonsterDrop) = undefined;
        var target_count: usize = 0;
        for (result.monster_wave_list.items) |*wave| for (wave.monster_list.items) |*monster| {
            targets[target_count] = &monster.extra_info.?.value.?.grid_fight.drops;
            target_count += 1;
        };
        var drop_rng = std.Random.DefaultPrng.init(seed);
        const reward_profile = if (std.mem.eql(u8, stage.node_type, "Monster")) loot.rewardProfile(stage.node_template_id) else null;
        try loot.append(&config.rewards.?, drop_rng.random(), reward_profile, current.augments.items, targets[0..target_count]);
        if (monsters.talent_trotter) {
            for (result.monster_wave_list.items) |*wave| for (wave.monster_list.items) |*monster| {
                if (monster.monster_id == Config.MonsterWaves.talent_trotter_id)
                    try loot.appendTalentTrotter(drop_rng.random(), &monster.extra_info.?.value.?.grid_fight.drops);
            };
        }
    }
    var active_affixes: [4]u32 = undefined;
    var buffs = try inputs.affixBuffs(a, current.activeAffixIds(&active_affixes), node.chapter_id, stage);
    defer buffs.deinit();
    if (config.combat_bindings) |bindings| try bindings.append(&buffs, current.augments.items, current.selected_portal_id);
    // Talent2011/4031 own before-character-born StageAbilities. Their authored
    // params grant initial team skill points and reduce lethal-action penalties;
    // do not duplicate either effect through avatar energy or role properties.
    if (current.talents.battle_start_sp != 0) try buffs.append(.{ .id = 35602011, .level = 1 });
    if (current.talents.lethal_av_reduction != 0) try buffs.append(.{ .id = 35604031, .level = 1 });
    // Special environments replace the reward-node theme. Share that mapping
    // with monster generation; bonus Trotters alone do not change the theme.
    if (current.talents.reward_enemy_hp_damage != 0 and std.mem.eql(u8, stage.node_type, "Monster") and @import("GridFightPortalEffects.zig").rewardTheme(current.selected_portal_id) == null) {
        try buffs.append(.{ .id = 35602061, .level = 1 });
    }
    // GridFightPortalMazebuff35509003 only arms BravePower. The client's
    // WaveTimer grants its front/back damage halo when the last 100 AV begins;
    // adding the halo directly here would incorrectly buff the whole battle.
    if (stage.is_boss and node.chapter_id == 3) try buffs.append(.{ .id = 35509003, .level = 1 });
    for (buffs.items) |source| {
        var buff = Scene.BattleBuff.init(a);
        errdefer buff.deinit();
        buff.id = source.id;
        buff.level = source.level;
        buff.owner_index = 0xffffffff;
        buff.wave_flag = 0xffffffff;
        try buff.target_index_list.append(0);
        try buff.dynamic_values.append(.{ .key = .{ .Const = "SkillIndex" }, .value = 0 });
        if (source.id == SkillPointRewards.buff_id) try SkillPointRewards.appendParameters(&buff, config, grid.traits.items);
        try result.buff_list.append(buff);
    }
    try @import("GridFightWeakening.zig").appendBattleBuff(a, current, config, &result);
    try @import("GridFightEnhance.zig").appendBattle(a, current, &result);
    return result;
}
