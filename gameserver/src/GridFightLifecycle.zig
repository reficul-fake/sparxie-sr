const std = @import("std");
const Json = @import("data/json_resource.zig");
const Self = @This();

pub const Route = struct { ID: u32, ChapterID: u32, SectionID: u32, NodeTemplateID: u32 };
pub const Node = struct { NodeTemplateID: u32, StageID: u32, NodeType: []const u8, IsAugment: u32 };
const Division = struct { DivisionID: u32, ScoreRule: u32, OCScoreRule: u32, WeeklyScoreModify: u32, ExpModify: u32 };
const Score = struct { DivisionID: u32, ScoreRuleID: u32, ChapterID: u32, SectionID: u32, WeeklyScore: u32, Exp: u32 };
const Ratios = struct {
    exp: u32,
    score: u32,
    pub fn jsonParse(a: std.mem.Allocator, source: anytype, options: std.json.ParseOptions) std.json.ParseError(@TypeOf(source.*))!@This() {
        const values = try std.json.innerParse(std.json.Value, a, source, options);
        var exp: ?u32 = null;
        var score: ?u32 = null;
        for (values.array.items) |row| {
            const name = row.object.get("ConstValueName").?.string;
            if (std.mem.eql(u8, name, "GridFight_OCSeasonExpRatio")) exp = @intCast(row.object.get("Value").?.object.get("Value").?.integer);
            if (std.mem.eql(u8, name, "GridFight_OCSeasonWeeklyScoreRatio")) score = @intCast(row.object.get("Value").?.object.get("Value").?.integer);
        }
        return .{ .exp = exp orelse return error.MissingField, .score = score orelse return error.MissingField };
    }
};
const Offering = struct { TypeID: u32, Level: u32, ItemCost: u32 };
pub const Reward = struct { exp: u32 = 0, weekly_score: u32 = 0 };
routes: std.json.Parsed([]const Route),
nodes: std.json.Parsed([]const Node),
divisions: std.json.Parsed([]const Division),
scores: std.json.Parsed([]const Score),
offering: std.json.Parsed([]const Offering),
oc_ratios: Ratios,

fn rows(comptime T: type, a: std.mem.Allocator, dir: []const u8, name: []const u8) !std.json.Parsed([]const T) {
    const path = try std.fs.path.join(a, &.{ dir, name });
    defer a.free(path);
    return Json.load([]const T, a, path);
}
pub fn load(a: std.mem.Allocator, dir: []const u8) !Self {
    const r = try rows(Route, a, dir, "GridFightStageRoute.json");
    errdefer r.deinit();
    const n = try rows(Node, a, dir, "GridFightNodeTemplate.json");
    errdefer n.deinit();
    const d = try rows(Division, a, dir, "GridFightDivisionStage.json");
    errdefer d.deinit();
    const s = try rows(Score, a, dir, "GridFightSeasonExpScore.json");
    errdefer s.deinit();
    const o = try rows(Offering, a, dir, "OfferingLevelConfig.json");
    errdefer o.deinit();
    const path = try std.fs.path.join(a, &.{ dir, "GridFightConstCommon.json" });
    defer a.free(path);
    const ratios = try Json.load(Ratios, a, path);
    defer ratios.deinit();
    return .{ .routes = r, .nodes = n, .divisions = d, .scores = s, .offering = o, .oc_ratios = ratios.value };
}
pub fn deinit(self: *Self) void {
    self.routes.deinit();
    self.nodes.deinit();
    self.divisions.deinit();
    self.scores.deinit();
    self.offering.deinit();
}
pub fn node(self: *const Self, route: Route) !Node {
    for (self.nodes.value) |n| if (n.NodeTemplateID == route.NodeTemplateID) return n;
    return error.MissingGridFightNode;
}
// Test entry keeps the real route/node contract used by the strategy UI.
pub fn firstAugment(self: *const Self, id: u32, chapter: u32) !Route {
    var result: ?Route = null;
    for (self.routes.value) |row| {
        if (row.ID != id or row.ChapterID != chapter) continue;
        if ((try self.node(row)).IsAugment == 0) continue;
        if (result == null or row.SectionID < result.?.SectionID) result = row;
    }
    return result orelse error.MissingGridFightNode;
}
pub fn next(self: *const Self, id: u32, chapter: u32, section: u32) ?Route {
    var result: ?Route = null;
    for (self.routes.value) |row| {
        if (row.ID != id or row.ChapterID < chapter or (row.ChapterID == chapter and row.SectionID <= section)) continue;
        if (result == null or row.ChapterID < result.?.ChapterID or (row.ChapterID == result.?.ChapterID and row.SectionID < result.?.SectionID)) result = row;
    }
    return result;
}
pub fn reward(self: *const Self, division_id: u32, oc: bool, chapter: u32, section: u32) !Reward {
    if (section == 0) return .{};
    const div = for (self.divisions.value) |row| {
        if (row.DivisionID == division_id) break row;
    } else return error.MissingGridFightDivision;
    const rule = if (oc) div.OCScoreRule else div.ScoreRule;
    for (self.scores.value) |row| {
        if (row.ScoreRuleID != rule or row.ChapterID != chapter or row.SectionID != section) continue;
        return .{
            .exp = @intCast(@as(u64, row.Exp) * div.ExpModify * (if (oc) self.oc_ratios.exp else @as(u32, 100)) / 10000),
            .weekly_score = @intCast(@as(u64, row.WeeklyScore) * div.WeeklyScoreModify * (if (oc) self.oc_ratios.score else @as(u32, 100)) / 10000),
        };
    }
    return error.MissingGridFightSettlementScore;
}

pub fn seasonLevel(self: *const Self, total_exp: u32) u32 {
    var level: u32 = 0;
    var exp = total_exp;
    while (true) {
        const row = for (self.offering.value) |row| {
            if (row.TypeID == 11 and row.Level == level + 1) break row;
        } else return level;
        if (row.ItemCost == 0 or row.ItemCost > exp) return level;
        exp -= row.ItemCost;
        level += 1;
    }
}
