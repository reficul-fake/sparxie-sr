const std = @import("std");
const Self = @This();

pub const Player = struct {
    hp: u32,
    max_hp: u32,
    begin_injury_hp_cost: u32 = 20,
    level: u32,
    level_limit: u32,
    role_max_num: u32,
    max_back_role_num: u32,
    max_bench_role_num: u32,
    buy_exp_cost: u32,
    gold: u32,
};
// monster_id is the chapter's ordinary monster for Supply previews and
// single-monster saves. Combat nodes use their frozen wave plans.
pub const Camp = struct { camp_id: u32, monster_id: u32 = 0 };
pub const Node = struct {
    route_id: u32,
    chapter_id: u32,
    section_id: u32,
    stage_id: u32,
    chapter_camps: [3]Camp,
    normal_option_id: u32,
    star: u32,
    invasion_level: u32,

    pub fn camp(self: Node) Camp {
        return self.chapter_camps[self.chapter_id - 1];
    }
};
pub const Orb = struct { count_min: u32, count_max: u32, all_colors: bool = false };
pub const TestMode = struct {
    const bonus_gold = 1500;

    enabled: bool = false,
    opening_equipment: []const u32 = &.{},
    portal_choices: [3]u32 = .{ 101, 102, 103 },
    augment_choices: [3]u32 = .{ 103701, 103901, 130801 },
    chapter_id: u32 = 1,
    continuous_chapters: bool = false,
};
pub const Modes = struct {
    normal: Node,
    over_charge: Node,
    player: Player,
    augment_choices: [3]u32,
    augment_quality_weights: [3]u32 = .{ 5, 3, 2 },
    augment_max_roll_times: u32 = 3,
    encounter_max_roll_times: u32 = 3,
    portal_max_roll_times: u32 = 3,
    orb: Orb,
    test_mode: TestMode = .{},

    pub fn select(self: Modes, over_charge: bool) Self {
        const testing = self.test_mode.enabled;
        var player = self.player;
        var orb = self.orb;
        if (testing) {
            player.gold += TestMode.bonus_gold;
            orb.all_colors = true;
        }
        return .{
            .node = if (over_charge) self.over_charge else self.normal,
            .player = player,
            .augment_choices = if (testing) self.test_mode.augment_choices else self.augment_choices,
            .augment_max_roll_times = if (testing) 0 else self.augment_max_roll_times,
            .encounter_max_roll_times = self.encounter_max_roll_times,
            .portal_choices = if (testing) self.test_mode.portal_choices else .{ 0, 0, 0 },
            .portal_choice_count = 3,
            .portal_max_roll_times = if (testing) 0 else self.portal_max_roll_times,
            .orb = orb,
            .test_mode = testing,
            .test_continuous_chapters = testing and self.test_mode.continuous_chapters,
        };
    }
};
node: Node,
player: Player,
augment_choices: [3]u32,
augment_max_roll_times: u32 = 3,
encounter_max_roll_times: u32 = 3,
portal_choices: [3]u32,
portal_max_roll_times: u32 = 3,
portal_choice_count: usize = 3,
test_mode: bool = false,
test_continuous_chapters: bool = false,
orb: Orb,

// Scalar-only derived resource: joins and provenance are retained with the JSON.
// json_resource includes it in the shared resource.bin, with no per-request reads.
pub fn load(a: std.mem.Allocator, path: []const u8) !Modes {
    const Document = struct { format: []const u8, initial: Modes };
    const parsed = try @import("data/json_resource.zig").load(Document, a, path);
    defer parsed.deinit();
    if (!std.mem.eql(u8, parsed.value.format, "GridFightBootstrap/4.5.51/v2")) return error.InvalidGridFightBootstrap;
    const value = parsed.value.initial;
    for ([_]Node{ value.normal, value.over_charge }) |node| {
        if (node.route_id == 0 or node.chapter_id == 0 or node.section_id == 0 or
            node.chapter_id > node.chapter_camps.len) return error.InvalidGridFightBootstrap;
        for (node.chapter_camps) |profile| if (profile.camp_id == 0) return error.InvalidGridFightBootstrap;
    }
    if (value.player.level == 0 or value.player.max_hp == 0) return error.InvalidGridFightBootstrap;
    if (value.orb.count_min == 0 or value.orb.count_max < value.orb.count_min or value.orb.count_max > 3) return error.InvalidGridFightBootstrap;
    return value;
}
