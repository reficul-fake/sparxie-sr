const std = @import("std");
const Json = @import("data/json_resource.zig");
const Self = @This();

// Same-version GridFightConstants .cctor 0xD03351C -> global0x92D3F30.
pub const merge_count: usize = 3;
pub const Entry = struct {
    role_id: u32,
    avatar_id: u32,
    rarity: u32,
    expert: bool,
    ordinary_pool: bool,
    max_star: u32 = 0,
    battle_event_ids: [4]u32 = .{ 0, 0, 0, 0 },
};
pub const UnlockPoint = struct {
    chapter_id: u32,
    section_id: u32,

    pub fn reached(self: @This(), chapter_id: u32, section_id: u32) bool {
        return chapter_id > self.chapter_id or
            (chapter_id == self.chapter_id and section_id >= self.section_id);
    }
};
pub const SwitchRow = struct { RoleID: u32, BaseRoleID: u32, Condition: []const u8, ParamList: []const u32 = &.{} };
const ExpertRestriction = struct { Cost: u32, Chapter: u32, Section: u32, OCChapter: u32, OCSection: u32 };
const SkillRow = struct {
    SkillID: u32,
    ParamList: []const struct { Value: f64 } = &.{},

    fn units(self: @This(), index: usize) u32 {
        return @intFromFloat(@round(self.ParamList[index].Value));
    }
};
pub const LuckDamage = struct { team: u32 = 0, own: u32 = 0 };
pub const Passives = struct {
    orb_traffic: [4]u32 = @splat(0),
    star_traffic: [2]u32 = @splat(0),
    sparxie_drop_limit: [3]u32 = @splat(0),
    topaz_coin_limit: [3]u32 = @splat(0),
    gilgamesh: [4]LuckDamage = [_]LuckDamage{.{}} ** 4,
};
passives: Passives = .{},
entries: std.ArrayList(Entry),
expert_restrictions: std.ArrayList(ExpertRestriction),
switches: ?std.json.Parsed([]const SwitchRow) = null,

fn loadRows(comptime Row: type, a: std.mem.Allocator, directory: []const u8, name: []const u8) !std.json.Parsed([]const Row) {
    const path = try std.fs.path.join(a, &.{ directory, name });
    defer a.free(path);
    return Json.load([]const Row, a, path);
}

fn loadPassives(a: std.mem.Allocator, directory: []const u8) !Passives {
    var result = Passives{};
    const front = try loadRows(SkillRow, a, directory, "GridFightFrontSkill.json");
    defer front.deinit();
    for (front.value) |row| switch (row.SkillID) {
        15019901 => {
            for (&result.orb_traffic, 0..) |*gain, color| gain.* = row.units(color);
            result.star_traffic = .{ row.units(7), row.units(8) };
        },
        15012101...15012103 => result.sparxie_drop_limit[row.SkillID - 15012101] = row.units(7),
        15099901...15099904 => {
            const team: u32 = @intFromFloat(@round(row.ParamList[1].Value * 1000));
            result.gilgamesh[row.SkillID - 15099901] = .{ .team = team, .own = team * row.units(2) };
        },
        else => {},
    };
    const back = try loadRows(SkillRow, a, directory, "GridFightBackBESkillConfig.json");
    defer back.deinit();
    for (back.value) |row| switch (row.SkillID) {
        11120201...11120203 => result.topaz_coin_limit[row.SkillID - 11120201] = row.units(4),
        else => {},
    };
    return result;
}

pub fn load(a: std.mem.Allocator, directory: []const u8, season_id: u32) !Self {
    const BasicRow = struct {
        ID: u32,
        AvatarID: u32,
        Rarity: u32,
        IsExpert: u32 = 0,
        IsInPool: bool = false,
        SeasonID: u32 = 0,
        SeasonIDList: []const u32 = &.{},
    };
    const StarRow = struct { ID: u32, Star: u32, BEID: u32 = 0 };
    const basics = try loadRows(BasicRow, a, directory, "GridFightRoleBasicInfo.json");
    defer basics.deinit();
    const stars = try loadRows(StarRow, a, directory, "GridFightRoleStar.json");
    defer stars.deinit();
    const restrictions = try loadRows(ExpertRestriction, a, directory, "GridFightExpertRestrict.json");
    defer restrictions.deinit();
    var result = Self{
        .passives = try loadPassives(a, directory),
        .entries = std.ArrayList(Entry).init(a),
        .expert_restrictions = std.ArrayList(ExpertRestriction).init(a),
    };
    errdefer result.deinit();
    result.switches = try loadRows(SwitchRow, a, directory, "GridFightRoleSwitchConfig.json");
    try result.expert_restrictions.appendSlice(restrictions.value);
    for (basics.value) |row| {
        if (row.SeasonIDList.len != 0) {
            if (std.mem.indexOfScalar(u32, row.SeasonIDList, season_id) == null) continue;
        } else if (row.SeasonID != 0 and row.SeasonID != season_id) continue;
        var max_star: u32 = 0;
        var battle_event_ids: [4]u32 = .{ 0, 0, 0, 0 };
        // RoleConfig.MaxStar reads its list count. The authored per-ID rows are
        // contiguous stars1..N. Do not infer N from rarity:12041 is a real exception.
        for (stars.value) |star| {
            if (star.ID != row.ID) continue;
            if (star.Star < 1 or star.Star > 4) return error.InvalidGridFightRoleStar;
            max_star += 1;
            battle_event_ids[star.Star - 1] = star.BEID;
        }
        if (max_star == 0 or max_star > 4) return error.MissingGridFightRoleStars;
        try result.entries.append(.{
            .role_id = row.ID,
            .avatar_id = row.AvatarID,
            .rarity = row.Rarity,
            .expert = row.IsExpert != 0,
            .ordinary_pool = row.IsInPool and row.IsExpert == 0,
            .max_star = max_star,
            .battle_event_ids = battle_event_ids,
        });
    }
    return result;
}

pub fn get(self: *const Self, role_id: u32) ?Entry {
    for (self.entries.items) |entry| if (entry.role_id == role_id) return entry;
    return null;
}

// Native GetExpertUnlockChapterID/GetExpertUnlockSectionID use the current
// RoleID's rarity and normal/OC columns. Passing this point does NOT unlock the
// expert; Team._UnlockedExpertRoleIDs is a separate explicit membership list.
pub fn unlockPoint(self: *const Self, role_id: u32, over_charge: bool) ?UnlockPoint {
    const entry = self.get(role_id) orelse return null;
    if (!entry.expert) return null;
    for (self.expert_restrictions.items) |row| {
        if (row.Cost != entry.rarity) continue;
        return .{
            .chapter_id = if (over_charge) row.OCChapter else row.Chapter,
            .section_id = if (over_charge) row.OCSection else row.Section,
        };
    }
    return null;
}

pub fn switchRows(self: *const Self) []const SwitchRow {
    return if (self.switches) |rows| rows.value else &.{};
}

pub fn deinit(self: *Self) void {
    if (self.switches) |rows| rows.deinit();
    self.entries.deinit();
    self.expert_restrictions.deinit();
}
