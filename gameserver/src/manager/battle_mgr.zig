const std = @import("std");
const protocol = @import("protocol");
const Config = @import("../data/game_config.zig");
const Data = @import("../data.zig");
const Lineup = @import("lineup_mgr.zig");
const ConfigManager = @import("config_mgr.zig");
const CurrentBattle = protocol.client.cur_battle;
const Logic = @import("../utils/logic.zig");
const AvatarConfig = @import("../data/avatar_config.zig");

const ArrayList = std.ArrayList;
const Allocator = std.mem.Allocator;
const CmdID = protocol.CmdID;

const skill_config = &ConfigManager.global_game_config_cache.avatar_skill_config;
const config = &ConfigManager.global_game_config_cache.game_config;

pub const Selection = struct {
    entry: *const @import("../LineupState.zig").Entry,
    assist: *const @import("../AssistState.zig"),
    trial: ?*const @import("../TrialState.zig") = null,
    world_level: u32 = @import("../Session.zig").DefaultWorldLevel,
};

fn getAvatarElement(avatar_id: u32, runtime: ?*const @import("../SceneBattleConfig.zig")) AvatarConfig.Element {
    if (runtime) |value| if (value.elements.get(avatar_id)) |element| return element;
    const avatars = &ConfigManager.global_game_config_cache.avatar_config;
    for (avatars.avatar_config.items) |avatar| {
        if (avatar.avatar_id == avatar_id) {
            return avatar.damage_type;
        }
    }
    return .None;
}

const SelectedLeader = struct { id: u32, index: u32 };

fn getAttackerBuffId(selected: ?SelectedLeader, runtime: ?*const @import("../SceneBattleConfig.zig")) u32 {
    const leader = selected orelse return 0;
    const avatar_id = leader.id;
    const element = getAvatarElement(avatar_id, runtime);
    return switch (element) {
        .Physical => 1000111,
        .Fire => 1000112,
        .Ice => 1000113,
        .Thunder => 1000114,
        .Wind => 1000115,
        .Quantum => 1000116,
        .Imaginary => 1000117,
        .None => 0,
    };
}

fn createBattleRelic(comptime RelicType: type, allocator: Allocator, id: u32, level: u32, main_affix_id: u32, stat1: u32, cnt1: u32, step1: u32, stat2: u32, cnt2: u32, step2: u32, stat3: u32, cnt3: u32, step3: u32, stat4: u32, cnt4: u32, step4: u32) !RelicType {
    var relic = RelicType.init(allocator);
    relic.id = id;
    relic.main_affix_id = main_affix_id;
    relic.level = level;
    errdefer relic.deinit();
    if (stat1 != 0) try relic.sub_affix_list.append(.{ .affix_id = stat1, .cnt = cnt1, .step = step1 });
    if (stat2 != 0) try relic.sub_affix_list.append(.{ .affix_id = stat2, .cnt = cnt2, .step = step2 });
    if (stat3 != 0) try relic.sub_affix_list.append(.{ .affix_id = stat3, .cnt = cnt3, .step = step3 });
    if (stat4 != 0) try relic.sub_affix_list.append(.{ .affix_id = stat4, .cnt = cnt4, .step = step4 });
    return relic;
}

pub fn battleAvatarConfig(allocator: Allocator, id: u32, configured: []const Config.Avatar) ?Config.Avatar {
    for (configured) |avatar| if (avatar.id == id) return avatar;
    if (!Config.isOwnedAvatar(id, configured, Data.AllAvatars)) return null;
    return Config.Avatar.initDefault(allocator, id, configured);
}

fn createBattleAvatar(comptime AvatarType: type, allocator: Allocator, avatarConf: Config.Avatar) !AvatarType {
    var avatar = AvatarType.init(allocator);
    errdefer avatar.deinit();
    avatar.id = avatarConf.id;
    avatar.hp = avatarConf.hp * 100;
    avatar.sp_bar = .{ .cur_sp = avatarConf.sp * 100, .max_sp = 10000 };
    avatar.level = avatarConf.level;
    avatar.rank = avatarConf.rank;
    avatar.promotion = avatarConf.promotion;
    avatar.avatar_type = @enumFromInt(3);
    if (ConfigManager.global_game_config_cache.game_config.avatarProfile().enhancedFor(avatar.id)) avatar.enhanced_id = 1;

    for (avatarConf.relics.items) |relic| {
        const r = try createBattleRelic(std.meta.Child(@TypeOf(avatar.relic_list.items)), allocator, relic.id, relic.level, relic.main_affix_id, relic.stat1, relic.cnt1, relic.step1, relic.stat2, relic.cnt2, relic.step2, relic.stat3, relic.cnt3, relic.step3, relic.stat4, relic.cnt4, relic.step4);
        avatar.relic_list.append(r) catch |err| {
            r.deinit();
            return err;
        };
    }

    const LightconeType = std.meta.Child(@TypeOf(avatar.equipment_list.items));
    const lc = LightconeType{
        .id = avatarConf.lightcone.id,
        .rank = avatarConf.lightcone.rank,
        .level = avatarConf.lightcone.level,
        .promotion = avatarConf.lightcone.promotion,
    };
    if (lc.id != 0) try avatar.equipment_list.append(lc);

    for (skill_config.avatar_skill_tree_config.items) |skill| {
        if (skill.avatar_id == avatar.id) {
            if (skill.level == skill.max_level) {
                try avatar.skilltree_list.append(.{
                    .point_id = skill.point_id,
                    .level = skill.max_level,
                });
            }
        }
    }
    return avatar;
}

fn addTechniqueBuffs(allocator: Allocator, battle: anytype, avatar: anytype, avatarConf: Config.Avatar, avatar_index: u32, leader_index: u32) !void {
    if (!avatarConf.use_technique) return;
    try @import("../BattleTechniqueBuffs.zig").append(allocator, battle, avatar.id, avatar_index, leader_index);
}

fn addGlobalPassive(allocator: Allocator, battle: anytype) !void {
    const BuffType = std.meta.Child(@TypeOf(battle.buff_list.items));
    // Both retained passive definitions require the existing owner index1.
    if (battle.battle_avatar_list.items.len < 2) return;
    if (Logic.inlist(1407, Data.AllAvatars)) {
        var targetIndexList = ArrayList(u32).init(allocator);
        errdefer targetIndexList.deinit();
        try targetIndexList.append(0);
        var mazebuff_data = BuffType{
            .id = 140703,
            .level = 1,
            .owner_index = 1,
            .wave_flag = 0xFFFFFFFF,
            .target_index_list = try targetIndexList.clone(),
            .dynamic_values = ArrayList(BuffType.DynamicValuesEntry).init(allocator),
        };
        errdefer mazebuff_data.deinit();
        try mazebuff_data.dynamic_values.append(.{ .key = .{ .Const = "SkillIndex" }, .value = 0 });
        try battle.buff_list.append(mazebuff_data);
        targetIndexList.deinit();
    }
    if (Logic.inlist(1506, Data.AllAvatars)) {
        var targetIndexList = ArrayList(u32).init(allocator);
        errdefer targetIndexList.deinit();
        try targetIndexList.append(0);
        var mazebuff_data = BuffType{
            .id = 150602,
            .level = 1,
            .owner_index = 1,
            .wave_flag = 0xFFFFFFFF,
            .target_index_list = try targetIndexList.clone(),
            .dynamic_values = ArrayList(BuffType.DynamicValuesEntry).init(allocator),
        };
        errdefer mazebuff_data.deinit();
        try mazebuff_data.dynamic_values.append(.{ .key = .{ .Const = "SkillIndex" }, .value = 0 });
        try battle.buff_list.append(mazebuff_data);
        targetIndexList.deinit();
    }
}

fn addTriggerAttack(allocator: Allocator, battle: anytype, selected: ?SelectedLeader, runtime: ?*const @import("../SceneBattleConfig.zig")) !void {
    const BuffType = std.meta.Child(@TypeOf(battle.buff_list.items));
    const leader = selected orelse return;
    const attack_id = getAttackerBuffId(selected, runtime);
    if (attack_id == 0) return; // Never send an unknown element as MazeBuff ID0.
    var targetIndexList = ArrayList(u32).init(allocator);
    errdefer targetIndexList.deinit();
    try targetIndexList.append(0);
    var attack = BuffType{
        .id = attack_id,
        .level = 1,
        .owner_index = leader.index,
        .wave_flag = 0xFFFFFFFF,
        .target_index_list = try targetIndexList.clone(),
        .dynamic_values = ArrayList(BuffType.DynamicValuesEntry).init(allocator),
    };
    errdefer attack.deinit();
    try attack.dynamic_values.append(.{ .key = .{ .Const = "SkillIndex" }, .value = 1 });
    try battle.buff_list.append(attack);
    targetIndexList.deinit();
}

fn createBattleInfo(comptime SceneType: type, allocator: Allocator, game_config: *const Config.GameConfig, stage_monster_wave_len: u32, stage_id: u32, rounds_limit: u32) SceneType {
    var battle = SceneType.init(allocator);
    battle.battle_id = game_config.battle_config.battle_id;
    battle.stage_id = stage_id;
    battle.logic_random_seed = @intCast(@mod(std.time.timestamp(), 0xFFFFFFFF));
    battle.rounds_limit = rounds_limit;
    battle.monster_wave_length = @intCast(stage_monster_wave_len);
    battle.world_level = @import("../Session.zig").DefaultWorldLevel;
    return battle;
}

fn addMonsterWaves(allocator: Allocator, battle: anytype, monster_wave_configs: std.ArrayList(std.ArrayList(u32)), monster_level: u32) !void {
    for (monster_wave_configs.items) |wave| {
        const WaveType = std.meta.Child(@TypeOf(battle.monster_wave_list.items));
        var monster_wave = WaveType.init(allocator);
        errdefer monster_wave.deinit();
        monster_wave.monster_param = .{ .level = monster_level };
        for (wave.items) |mob_id| {
            try monster_wave.monster_list.append(.{ .monster_id = mob_id, .max_hp = Logic.FunMode().GetHp() });
        }
        try battle.monster_wave_list.append(monster_wave);
    }
}

fn addStageBlessings(allocator: Allocator, battle: anytype, blessings: []const u32) !void {
    const BuffType = std.meta.Child(@TypeOf(battle.buff_list.items));
    for (blessings) |blessing| {
        var targetIndexList = ArrayList(u32).init(allocator);
        errdefer targetIndexList.deinit();
        try targetIndexList.append(0);
        var buff = BuffType{
            .id = blessing,
            .level = 1,
            .owner_index = 0xffffffff,
            .wave_flag = 0xffffffff,
            .target_index_list = try targetIndexList.clone(),
            .dynamic_values = ArrayList(BuffType.DynamicValuesEntry).init(allocator),
        };
        errdefer buff.deinit();
        try buff.dynamic_values.append(.{ .key = .{ .Const = "SkillIndex" }, .value = 0 });
        try battle.buff_list.append(buff);
        targetIndexList.deinit();
    }
}

fn appendBattleTargets(allocator: Allocator, battle: anytype, key: u32, targets: []const protocol.BattleTarget) !void {
    var list = CurrentBattle.BattleTargetList.init(allocator);
    errdefer list.deinit();
    try list.battle_target_list.appendSlice(targets);
    try battle.battle_target_info.append(.{ .key = key, .value = list });
}
fn addBattleTargets(allocator: Allocator, battle: anytype) !void {
    switch (battle.stage_id) {
        30019000...30019100, 30021000...30021100, 30301000...30399900 => { // PF
            const challenge = Logic.Challenge().ChallengeMode();
            try appendBattleTargets(allocator, battle, 1, &.{.{
                .id = if (challenge) 10003 else 10002,
                .progress = if (challenge and !Logic.CustomMode().FirstNode()) 40000 else 0,
            }});
            for (2..4) |i| try appendBattleTargets(allocator, battle, @intCast(i), &.{});
            try appendBattleTargets(allocator, battle, 5, &.{
                .{ .id = 2001, .progress = 0 },
                .{ .id = 2002, .progress = 0 },
            });
        },
        420100...420900 => try appendBattleTargets(allocator, battle, 1, &.{.{ .id = 90005, .progress = 2000 }}),
        else => {},
    }
}
fn commonBattleSetup(
    allocator: Allocator,
    battle: anytype,
    selected_avatar_ids: []const u32,
    fallback_leader_index: u32,
    avatar_configs: []const Config.Avatar,
    monster_wave_configs: std.ArrayList(std.ArrayList(u32)),
    monster_level: u32,
    stage_blessings: []const u32,
    selection: ?Selection,
    runtime: ?*const @import("../SceneBattleConfig.zig"),
    attacker_entity_id: u32,
) !void {
    const AvatarType = std.meta.Child(@TypeOf(battle.battle_avatar_list.items));
    const leader_index: u32 = if (selection) |typed| leader: {
        if (typed.entry.find(typed.entry.leader_slot) == null) return error.InvalidLineupLeader;
        var index: u32 = 0;
        for (typed.entry.slots[0..typed.entry.count]) |slot| {
            if (slot.slot < typed.entry.leader_slot) index += 1;
        }
        break :leader index;
    } else fallback_leader_index;
    var avatarIndex: u32 = 0;
    var selected_leader: ?SelectedLeader = null;
    if (selection) |typed| {
        for (0..4) |slot_index| {
            const slot = typed.entry.find(@intCast(slot_index)) orelse continue;
            var avatar: AvatarType = undefined;
            var attack_role: u32 = slot.id;
            switch (@intFromEnum(slot.avatar_type)) {
                1, 9 => {
                    if (AvatarType == CurrentBattle.BattleAvatar) {
                        const trials = typed.trial orelse return error.UnadaptedRequest;
                        const profile = try trials.resolve(slot.id, 0, typed.world_level);
                        if (typed.entry.actorId(slot) != profile.role_id) return error.UnadaptedRequest;
                        avatar = try @import("../TrialState.zig").toBattle(allocator, profile, @intCast(@intFromEnum(slot.avatar_type)), avatarIndex, typed.world_level);
                        attack_role = profile.role_id;
                    } else return error.UnadaptedRequest;
                },
                4 => {
                    avatar = try @import("../AssistState.zig").toBattle(allocator, try typed.assist.requireSelected(slot.assist_uid, slot.id), avatarIndex);
                },
                3 => {
                    const id = Lineup.resolveAvatarId(slot.id);
                    const cfg = battleAvatarConfig(allocator, id, avatar_configs) orelse return error.UnadaptedRequest;
                    avatar = try createBattleAvatar(AvatarType, allocator, cfg);
                    avatar.index = avatarIndex;
                    if (if (attacker_entity_id != 0) typed.entry.actorId(slot) + 100000 == attacker_entity_id else slot.slot == typed.entry.leader_slot) selected_leader = .{ .id = avatar.id, .index = avatarIndex };
                    battle.battle_avatar_list.append(avatar) catch |err| {
                        avatar.deinit();
                        return err;
                    };
                    try addTechniqueBuffs(allocator, battle, avatar, cfg, avatarIndex, leader_index);
                    avatarIndex += 1;
                    continue;
                },
                else => return error.UnadaptedRequest,
            }
            if (if (attacker_entity_id != 0) typed.entry.actorId(slot) + 100000 == attacker_entity_id else slot.slot == typed.entry.leader_slot) selected_leader = .{ .id = attack_role, .index = avatarIndex };
            battle.battle_avatar_list.append(avatar) catch |err| {
                avatar.deinit();
                return err;
            };
            avatarIndex += 1;
        }
    } else for (selected_avatar_ids) |selected_id| {
        const avatarConf = battleAvatarConfig(allocator, Lineup.resolveAvatarId(selected_id), avatar_configs) orelse continue;
        var avatar = try createBattleAvatar(AvatarType, allocator, avatarConf);
        avatar.index = avatarIndex;
        if (if (attacker_entity_id != 0) @import("../SceneState.zig").baseAvatarId(avatar.id) + 100000 == attacker_entity_id else avatarIndex == leader_index)
            selected_leader = .{ .id = avatar.id, .index = avatarIndex };
        battle.battle_avatar_list.append(avatar) catch |err| {
            avatar.deinit();
            return err;
        };
        try addTechniqueBuffs(allocator, battle, avatar, avatarConf, avatarIndex, leader_index);
        avatarIndex += 1;
    }
    if (attacker_entity_id != 0 and selected_leader == null) return error.InvalidSceneBattleAttacker;
    try addMonsterWaves(allocator, battle, monster_wave_configs, monster_level);
    try addTriggerAttack(allocator, battle, selected_leader, runtime);
    try addStageBlessings(allocator, battle, stage_blessings);
    try addGlobalPassive(allocator, battle);
    try addBattleTargets(allocator, battle);
}
pub const BattleManager = struct {
    allocator: Allocator,
    selection: ?Selection = null,
    stage: ?*const ConfigManager.StageConfig.Stage = null,
    runtime: ?*const @import("../SceneBattleConfig.zig") = null,
    attacker_entity_id: u32 = 0,
    world_level: u32 = @import("../Session.zig").DefaultWorldLevel,

    pub fn init(allocator: Allocator) BattleManager {
        return BattleManager{ .allocator = allocator };
    }

    pub fn createBattle(self: *BattleManager) !CurrentBattle.SceneBattleInfo {
        const custom = Logic.FunMode().FunMode();
        const roster = if (!custom and self.selection == null) try Lineup.battleRoster(self.allocator) else Lineup.BattleRoster{};
        var battle = createBattleInfo(
            CurrentBattle.SceneBattleInfo,
            self.allocator,
            config,
            @intCast(if (self.stage) |stage| stage.monster_list.items.len else config.battle_config.monster_wave.items.len),
            if (self.stage) |stage| stage.stage_id else config.battle_config.stage_id,
            config.battle_config.cycle_count,
        );

        battle.world_level = if (self.selection) |selected| selected.world_level else self.world_level;
        errdefer deinitSceneBattleInfo(&battle);
        try commonBattleSetup(
            self.allocator,
            &battle,
            if (custom) Logic.FunMode().GetAvatarIDs() else roster.ids[0..roster.count],
            if (custom) 0 else roster.leader_index,
            config.avatar_config.items,
            if (self.stage) |stage| stage.monster_list else config.battle_config.monster_wave,
            if (self.stage) |stage| stage.level else config.battle_config.monster_level,
            if (self.stage != null) &.{} else config.battle_config.blessings.items,
            if (!custom) self.selection else null,
            self.runtime,
            self.attacker_entity_id,
        );
        if (self.runtime) |runtime| try runtime.validateBattle(battle);

        return battle;
    }
};

pub const ChallegeStageManager = struct {
    allocator: Allocator,
    game_config_cache: *ConfigManager.GameConfigCache,

    pub fn init(allocator: Allocator, cache: *ConfigManager.GameConfigCache) ChallegeStageManager {
        return ChallegeStageManager{
            .allocator = allocator,
            .game_config_cache = cache,
        };
    }

    pub fn createChallegeStage(self: *ChallegeStageManager) !protocol.SceneBattleInfo {
        if (!Logic.Challenge().FoundStage()) {
            std.log.info("Challenge stage ID is 0, skipping challenge battle creation and returning an empty battle info.", .{});
            return protocol.SceneBattleInfo.init(self.allocator);
        }

        const stage_config = &self.game_config_cache.stage_config;
        var battle: protocol.SceneBattleInfo = undefined;
        var found_stage = false;

        for (stage_config.stage_config.items) |stageConf| {
            if (stageConf.stage_id == Logic.Challenge().GetChallengeStageID()) {
                battle = createBattleInfo(
                    protocol.SceneBattleInfo,
                    self.allocator,
                    config,
                    @intCast(stageConf.monster_list.items.len),
                    stageConf.stage_id,
                    if (Logic.Challenge().GetChallengeMode() != 1) 30 else 4,
                );
                found_stage = true;
                const custom = Logic.FunMode().FunMode();
                const challenge_ids = Logic.Challenge().GetAvatarIDs().items;
                var roster: [4]u32 = .{ 0, 0, 0, 0 };
                for (challenge_ids, 0..) |id, index| roster[index] = Lineup.resolveAvatarId(id);
                try commonBattleSetup(
                    self.allocator,
                    &battle,
                    if (custom) Logic.FunMode().GetAvatarIDs() else roster[0..challenge_ids.len],
                    0,
                    config.avatar_config.items,
                    stageConf.monster_list,
                    stageConf.level,
                    Logic.Challenge().GetChallengeBlessingID(),
                    null, // Retain the original Challenge-owned selection policy.
                    null,
                    0,
                );
                break;
            }
        }
        if (!found_stage) {
            std.log.err("Challenge stage with ID {d} not found in config.", .{Logic.Challenge().GetChallengeStageID()});
            return error.StageNotFound;
        }
        return battle;
    }
};

pub fn deinitSceneBattleInfo(battle: anytype) void {
    battle.deinit();
}
