//! Installed 4.5.51 GridFight battle inputs; no dependency on the lobby lineup.
//! TrialState owns decoded skill/equipment/relic profiles. This loader selects
//! the authored SpecialAvatar at GridFight's fixed world level and joins stage,
//! monster-star and direct affix-buff data.
const std = @import("std");
const Json = @import("data/json_resource.zig");
const TrialState = @import("TrialState.zig");
const CombatPower = @import("GridFightCombatPower.zig");
const Self = @This();

pub const RoleRow = struct {
    ID: u32,
    AvatarID: u32,
    SpecialAvatarID: u32,
    FrontBackType: []const u8 = "", //20 authored rows omit it; do not infer placement.
    power_from_equipment: bool = false,
};
const AutoWeightRow = struct { RoleID: u32, IsDamageEnhancedByEquip: bool = false };
pub const Placement = enum { front, back, unknown };

const RouteRow = struct { ID: u32, ChapterID: u32, SectionID: u32, NodeTemplateID: u32 };
const NodeRow = struct { NodeTemplateID: u32, StageID: u32, NodeType: []const u8, PenaltyBonusRuleID: u32 = 0, BasicGoldRewardNum: u32 = 0 };
const StageRow = struct { StageID: u32, StageType: []const u8, Level: u32 };
const StageDocument = struct { stage_config: []const StageRow };
const MonsterRow = struct {
    MonsterID: u32,
    Star1EliteGroup3: u32,
    Star2EliteGroup3: u32,
    Star3EliteGroup3: u32,
    Star4EliteGroup3: u32,
};
const AffixRow = struct { ID: u32 };
const PenaltyRow = struct { ID: u32, ThresholdPassBasicPlayerHPPenalty: u32 };
const BuffRow = struct { ID: u32, Lv: u32 };
pub const StageInfo = struct { stage_id: u32, level: u32, node_template_id: u32 = 0, node_type: []const u8 = "Monster", penalty_rule_id: u32 = 0, is_boss: bool = false, is_encounter: bool = false, basic_gold: u32 = 0 };
// Same-version GameCore.GridFightNodeType; the battle manager uses Boss4.
pub fn nativeNodeType(kind: []const u8) u32 {
    if (std.mem.eql(u8, kind, "Monster")) return 1;
    if (std.mem.eql(u8, kind, "CampMonster")) return 2;
    if (std.mem.eql(u8, kind, "EliteBranch")) return 3;
    if (std.mem.eql(u8, kind, "Boss")) return 4;
    if (std.mem.eql(u8, kind, "Supply")) return 5;
    return 0;
}
pub const MonsterInfo = struct { monster_id: u32, level: u32, elite_group: u32 };
pub const Buff = struct { id: u32, level: u32 };

roles: std.json.Parsed([]RoleRow),
routes: std.json.Parsed([]const RouteRow),
nodes: std.json.Parsed([]const NodeRow),
stages: std.json.Parsed(StageDocument),
monsters: std.json.Parsed([]const MonsterRow),
affixes: std.json.Parsed([]const AffixRow),
affix_buffs: std.json.Parsed([]const BuffRow),
penalties: std.json.Parsed([]const PenaltyRow),
special_avatar_world_level: u32,
constants: BattleConstants,
herta_epoch_power_ratio: f64 = 0,
elation_damage_ratio: f64 = 0,
elation_template_count: u32 = 0,

const BattleConstants = struct {
    power: CombatPower = .{},
    world_level: u32 = 0,
    wave_exp: u32 = 0,
    boss_exp: u32 = 0,
    oc_wave_exp: [3]u32 = .{ 0, 0, 0 },
    oc_boss_exp: [3]u32 = .{ 0, 0, 0 },

    pub fn jsonParse(a: std.mem.Allocator, source: anytype, options: std.json.ParseOptions) std.json.ParseError(@TypeOf(source.*))!@This() {
        const rows = try std.json.innerParse(std.json.Value, a, source, options);
        var result = @This(){};
        for (rows.array.items) |row| {
            const name = row.object.get("ConstValueName").?.string;
            const value = row.object.get("Value").?.object.get("Value").?;
            if (std.mem.startsWith(u8, name, "GridFight_CombatPower_")) {
                try result.power.read(name, value);
            } else if (std.mem.eql(u8, name, "GridFight_SpecialAvatarWorldLevel")) {
                result.world_level = @intCast(value.integer);
            } else if (std.mem.eql(u8, name, "GridFight_GainExpWhenWaveEnd")) {
                result.wave_exp = @intCast(value.integer);
            } else if (std.mem.eql(u8, name, "GridFight_GainExpWhenBossWaveEnd")) {
                result.boss_exp = @intCast(value.integer);
            } else if (std.mem.eql(u8, name, "GridFight_OCGainExpWhenWaveEndList") or
                std.mem.eql(u8, name, "GridFight_OCGainExpWhenBossWaveEndList"))
            {
                const target = if (std.mem.eql(u8, name, "GridFight_OCGainExpWhenWaveEndList")) &result.oc_wave_exp else &result.oc_boss_exp;
                if (value.array.items.len != target.len) return error.UnexpectedToken;
                for (value.array.items, target) |element, *slot| slot.* = @intCast(element.object.get("Value").?.integer);
            }
        }
        if (result.world_level == 0 or result.wave_exp == 0 or result.boss_exp == 0) return error.MissingField;
        return result;
    }
};

fn loadResource(comptime T: type, a: std.mem.Allocator, directory: []const u8, name: []const u8) !std.json.Parsed(T) {
    const path = try std.fs.path.join(a, &.{ directory, name });
    defer a.free(path);
    return Json.load(T, a, path);
}

pub fn load(a: std.mem.Allocator, directory: []const u8) !Self {
    const roles = try loadResource([]RoleRow, a, directory, "GridFightRoleBasicInfo.json");
    errdefer roles.deinit();
    const weights = try loadResource([]const AutoWeightRow, a, directory, "GridFightRoleAutoWeight.json");
    defer weights.deinit();
    for (roles.value) |*row| {
        for (weights.value) |weight| {
            if (weight.RoleID != row.ID) continue;
            row.power_from_equipment = weight.IsDamageEnhancedByEquip;
            break;
        }
    }
    const routes = try loadResource([]const RouteRow, a, directory, "GridFightStageRoute.json");
    errdefer routes.deinit();
    const nodes = try loadResource([]const NodeRow, a, directory, "GridFightNodeTemplate.json");
    errdefer nodes.deinit();
    const stages = try loadResource(StageDocument, a, directory, "StageConfig.json");
    errdefer stages.deinit();
    const monsters = try loadResource([]const MonsterRow, a, directory, "GridFightMonster.json");
    errdefer monsters.deinit();
    const affixes = try loadResource([]const AffixRow, a, directory, "GridFightAffixConfig.json");
    errdefer affixes.deinit();
    const affix_buffs = try loadResource([]const BuffRow, a, directory, "GridFightAffixMazebuff.json");
    errdefer affix_buffs.deinit();
    const penalties = try loadResource([]const PenaltyRow, a, directory, "GridFightPenaltyRule.json");
    errdefer penalties.deinit();
    const AugmentRow = struct {
        ID: u32,
        EffectParamList: []const struct { Value: f64 = 0 } = &.{},
    };
    const augments = try loadResource([]const AugmentRow, a, directory, "GridFightAugment.json");
    defer augments.deinit();
    const herta_power_ratio = for (augments.value) |row| {
        if (row.ID != 352601) continue;
        if (row.EffectParamList.len != 2) return error.InvalidHertaEpochParameters;
        break row.EffectParamList[1].Value;
    } else return error.MissingHertaEpochParameters;
    const elation_params = for (augments.value) |row| {
        if (row.ID == 211301) break row.EffectParamList;
    } else return error.MissingElationAugmentParameters;
    const world = try loadResource(BattleConstants, a, directory, "GridFightConstCommon.json");
    defer world.deinit();
    return .{
        .roles = roles,
        .routes = routes,
        .nodes = nodes,
        .stages = stages,
        .monsters = monsters,
        .affixes = affixes,
        .affix_buffs = affix_buffs,
        .penalties = penalties,
        .special_avatar_world_level = world.value.world_level,
        .constants = world.value,
        .herta_epoch_power_ratio = herta_power_ratio,
        .elation_damage_ratio = elation_params[0].Value,
        .elation_template_count = @intFromFloat(elation_params[1].Value),
    };
}

pub fn deinit(self: *Self) void {
    self.roles.deinit();
    self.routes.deinit();
    self.nodes.deinit();
    self.stages.deinit();
    self.monsters.deinit();
    self.affixes.deinit();
    self.affix_buffs.deinit();
    self.penalties.deinit();
}

pub fn role(self: *const Self, role_id: u32) !*const RoleRow {
    for (self.roles.value) |*row| if (row.ID == role_id) return row;
    return error.InvalidGridFightRole;
}

/// Authored role classification, independent of the physical grid cell and
/// native message carrier. Missing classification stays local to that role.
pub fn rolePlacement(self: *const Self, role_id: u32) !Placement {
    const row = try self.role(role_id);
    if (std.mem.eql(u8, row.FrontBackType, "Front")) return .front;
    if (std.mem.eql(u8, row.FrontBackType, "Back")) return .back;
    return .unknown;
}

/// Both Front and Back roles resolve through the authored SpecialAvatarID.
/// A missing FrontBackType does not make an otherwise valid profile unusable;
/// callers choose the native carrier separately from this borrowed profile.
pub fn profile(self: *const Self, trials: *const TrialState, role_id: u32) !*const TrialState.Profile {
    const row = try self.role(role_id);
    const resolved = try trials.resolve(row.SpecialAvatarID, self.special_avatar_world_level, self.special_avatar_world_level);
    if (resolved.avatar_id != row.AvatarID) return error.GridFightTrialAvatarMismatch;
    return resolved;
}

/// Compatibility alias; the historical name has never enforced Front.
pub fn frontProfile(self: *const Self, trials: *const TrialState, role_id: u32) !*const TrialState.Profile {
    return self.profile(trials, role_id);
}

pub fn stageByID(self: *const Self, stage_id: u32) !StageInfo {
    for (self.stages.value.stage_config) |row| {
        if (row.StageID != stage_id) continue;
        if (!std.mem.eql(u8, row.StageType, "GridFightActivity")) return error.InvalidGridFightStage;
        return .{ .stage_id = row.StageID, .level = row.Level };
    }
    return error.InvalidGridFightStage;
}

/// Exact route/chapter/section -> node-template -> StageConfig join. It does
/// not choose a new node or synthesize a whole official monster wave.
pub fn stage(self: *const Self, route_id: u32, chapter_id: u32, section_id: u32) !StageInfo {
    for (self.routes.value) |route| {
        if (route.ID != route_id or route.ChapterID != chapter_id or route.SectionID != section_id) continue;
        for (self.nodes.value) |node| {
            if (node.NodeTemplateID != route.NodeTemplateID) continue;
            var result = try self.stageByID(node.StageID);
            result.node_template_id = node.NodeTemplateID;
            result.node_type = node.NodeType;
            result.penalty_rule_id = node.PenaltyBonusRuleID;
            result.is_boss = std.mem.eql(u8, node.NodeType, "Boss");
            result.is_encounter = std.mem.eql(u8, node.NodeType, "EliteBranch");
            result.basic_gold = node.BasicGoldRewardNum;
            return result;
        }
        break;
    }
    return error.InvalidGridFightStage;
}

/// Scene monster level comes from the same StageRow used by the client.
/// EliteGroup3 is authored per monster/star; it is not derived from HP ratios.
pub fn monster(self: *const Self, monster_id: u32, star: u32, stage_id: u32) !MonsterInfo {
    const current_stage = try self.stageByID(stage_id);
    for (self.monsters.value) |row| {
        if (row.MonsterID != monster_id) continue;
        const elite_group = switch (star) {
            1 => row.Star1EliteGroup3,
            2 => row.Star2EliteGroup3,
            3 => row.Star3EliteGroup3,
            4 => row.Star4EliteGroup3,
            else => return error.InvalidGridFightMonsterStar,
        };
        return .{ .monster_id = monster_id, .level = current_stage.level, .elite_group = elite_group };
    }
    return error.InvalidGridFightMonster;
}

/// Recovered from MonsterTag native tasks and UI effect parameters. The installed
/// AffixConfig.RuleParamList contains obsolete bindings (4001 points at an absent
/// MonsterTag_4004, while its actual seven-hit effect is MonsterTag_3002).
/// Keep original Excel intact and resolve these battle inputs at their consumer.
fn affixBuffID(id: u32, chapter: u32, stage_info: StageInfo) ?u32 {
    return switch (id) {
        1001 => 35301001, // 首领强化
        1002 => 35301002, // 随从强化
        1003 => if (chapter == 1) 35301003 else null,
        1004 => if (chapter == 2) 35301004 else null,
        1005 => if (chapter == 3) 35301005 else null,
        1006 => 35301006,
        1007 => if (chapter == 1) 35301007 else null,
        1008 => if (chapter == 2) 35301008 else null,
        1009 => if (chapter == 3) 35301009 else null,
        2002 => 35302002, // 沉重脚步: attacked targets' action delay
        2003 => 35302003, // 额外打击: empty equipment slots
        2004 => 35302004, // 复仇心切: deathrattle damage stacks
        2005 => 35302005, // 一鼓作气: advance after first action
        2006 => 35302006, // 霸凌弱者: damage against one-star roles
        3001 => 35302010, // 前台熄火
        3002 => 35302001, // 后台熄火
        3003 => 35303003, // 软弱无力
        // The native timer abilities add/subtract their own fixed parameters;
        // the node condition belongs here, rather than applying both at once.
        3004 => if (stage_info.is_boss) 35303005 else if (stage_info.is_encounter) 35303004 else null,
        3005 => if (stage_info.is_boss) 35303007 else if (std.mem.eql(u8, stage_info.node_type, "CampMonster")) 35303008 else null,
        3006 => 35302007, // 冷冻冬眠
        3007 => 35302009, // 榜样激励
        3008 => 35302008, // 免死金牌
        4001 => 35303002, // 忍无可忍
        4002 => 35303012, // 正当防卫
        4003 => 35303013, // 能量逃逸
        4005 => 35303015, // 重症难题
        4006 => 35303016, // 净化身心
        4007 => 35303017, // 极速制冷
        4008 => 35303018, // 同步行动
        4009 => 35303019, // 永久创伤
        4010 => 35303011, // 应激反应
        4011 => 35303001, // 丢失幸运
        4012 => 35303006, // 灼热轰炸
        4013 => if (std.mem.eql(u8, stage_info.node_type, "CampMonster")) 35303030 else null, // 时间刺客
        4015 => 35303027, // 忽快忽慢
        4016 => 35303028, // 坠入陷阱
        4017 => 35303029, // 紧急止血
        40140...40146 => 35303020 + (id - 40140), // Wind/Fire/Ice/Thunder/Physical/Quantum/Imaginary
        4021 => 35303031, // 皮糙肉厚
        4022 => 35303032, // 挫其锋芒
        4023 => 35303033, // 以人为本
        4024 => 35303034, // 区别对待
        4025 => 35303035, // 高费审美
        4026 => 35303036, // 库藏生锈
        4027 => 35303037, // 形单影只
        4028 => 35303038, // 低费审美
        // These affect run transactions, not battle StageAbilities.
        4018, 4019, 4020 => null,
        else => null,
    };
}

pub fn affixBuffs(self: *const Self, a: std.mem.Allocator, selected_ids: []const u32, chapter: u32, stage_info: StageInfo) !std.ArrayList(Buff) {
    var result = std.ArrayList(Buff).init(a);
    errdefer result.deinit();
    for (selected_ids) |id| {
        for (self.affixes.value) |affix| {
            if (affix.ID != id) continue;
            if (affixBuffID(id, chapter, stage_info)) |buff_id| {
                for (self.affix_buffs.value) |buff| {
                    if (buff.ID != buff_id) continue;
                    var found = false;
                    for (result.items) |existing| if (existing.id == buff.ID) {
                        found = true;
                        break;
                    };
                    if (!found) try result.append(.{ .id = buff.ID, .level = buff.Lv });
                    break;
                }
            }
            break;
        }
    }
    return result;
}

/// Stage end EXP is separate from the fixed battle monster level. Using this
/// base for both win/loss is simulator policy; no original server is available.
pub fn stageExp(self: *const Self, current: StageInfo, chapter: u32, over_charge: bool) u32 {
    if (!over_charge) return if (current.is_boss) self.constants.boss_exp else self.constants.wave_exp;
    return if (current.is_boss) self.constants.oc_boss_exp[chapter - 1] else self.constants.oc_wave_exp[chapter - 1];
}

pub fn basicHpPenalty(self: *const Self, rule_id: u32) !u32 {
    for (self.penalties.value) |row| if (row.ID == rule_id) return row.ThresholdPassBasicPlayerHPPenalty;
    return error.MissingGridFightPenaltyRule;
}
