const std = @import("std");
const wire = @import("protocol").client.grid_fight;
const Json = @import("data/json_resource.zig");
const Self = @This();
const NodeKey = struct { route_id: u32, chapter_id: u32, section_id: u32 };
const PortalCandidate = struct { id: u32, oc_effective: bool };
const PortalBan = struct { BanPortalId: u32, ModuleId: u32 };
const Effects = @import("GridFightEffects.zig");
const AugmentQuality = Effects.Quality;
pub const NodeQuality = struct { chapter_id: u32, section_id: u32, quality: AugmentQuality };
const AugmentCandidate = struct { id: u32, quality: AugmentQuality, chapter_limits: []const u32, oc_effective: bool };
const AugmentBan = struct { BanAugmentId: u32, ModuleId: u32 };

roles: std.ArrayList(u32),
equipment: std.ArrayList(u32),
augments: std.ArrayList(u32),
portals: std.ArrayList(u32),
monsters: std.ArrayList(u32),
permanent_talents: std.ArrayList(u32),
season_talents: std.ArrayList(u32),
talent_rules: ?@import("GridFightTalents.zig") = null,
augment_nodes: std.ArrayList(NodeKey),
portal_pool: std.ArrayList(PortalCandidate),
portal_bans: std.ArrayList(PortalBan),
augment_pool: std.ArrayList(AugmentCandidate),
augment_bans: std.ArrayList(AugmentBan),
augment_quality_weights: [3]u32 = .{ 5, 3, 2 },

fn appendIds(out: *std.ArrayList(u32), directory: []const u8, name: []const u8, season_id: u32) !void {
    const Row = struct { ID: u32, SeasonID: u32 = 0, IsInBook: bool = true, IfInBook: bool = true };
    const path = try std.fs.path.join(out.allocator, &.{ directory, name });
    defer out.allocator.free(path);
    const rows = try Json.load([]const Row, out.allocator, path);
    defer rows.deinit();
    for (rows.value) |row| {
        if (!row.IsInBook or !row.IfInBook or (row.SeasonID != 0 and row.SeasonID != season_id)) continue;
        if (std.mem.indexOfScalar(u32, out.items, row.ID) == null) try out.append(row.ID);
    }
}

pub fn load(a: std.mem.Allocator, directory: []const u8, season_id: u32) !Self {
    var result = Self{ .roles = std.ArrayList(u32).init(a), .equipment = std.ArrayList(u32).init(a), .augments = std.ArrayList(u32).init(a), .portals = std.ArrayList(u32).init(a), .monsters = std.ArrayList(u32).init(a), .permanent_talents = std.ArrayList(u32).init(a), .season_talents = std.ArrayList(u32).init(a), .augment_nodes = std.ArrayList(NodeKey).init(a), .portal_pool = std.ArrayList(PortalCandidate).init(a), .portal_bans = std.ArrayList(PortalBan).init(a), .augment_pool = std.ArrayList(AugmentCandidate).init(a), .augment_bans = std.ArrayList(AugmentBan).init(a) };
    errdefer result.deinit();
    try appendIds(&result.roles, directory, "GridFightRoleBasicInfo.json", season_id);
    try appendIds(&result.equipment, directory, "GridFightEquipment.json", season_id);
    try appendIds(&result.equipment, directory, "GridFightConsumables.json", season_id);
    try appendIds(&result.augments, directory, "GridFightAugment.json", season_id);
    try appendIds(&result.portals, directory, "GridFightPortalBuff.json", season_id);
    try appendIds(&result.monsters, directory, "GridFightCamp.json", season_id);
    result.talent_rules = try @import("GridFightTalents.zig").load(a, directory, season_id);
    try result.talent_rules.?.appendUnlocked(.permanent, &result.permanent_talents);
    try result.talent_rules.?.appendUnlocked(.season, &result.season_talents);
    try result.loadPortalPool(directory, season_id);
    try result.loadAugmentPool(directory, season_id);
    const Route = struct { ID: u32, ChapterID: u32, SectionID: u32, NodeTemplateID: u32 };
    const Node = struct { NodeTemplateID: u32, IsAugment: u32 = 0 };
    const route_path = try std.fs.path.join(a, &.{ directory, "GridFightStageRoute.json" });
    defer a.free(route_path);
    const node_path = try std.fs.path.join(a, &.{ directory, "GridFightNodeTemplate.json" });
    defer a.free(node_path);
    const routes = try Json.load([]const Route, a, route_path);
    defer routes.deinit();
    const nodes = try Json.load([]const Node, a, node_path);
    defer nodes.deinit();
    for (routes.value) |route| {
        for (nodes.value) |node| {
            if (node.NodeTemplateID != route.NodeTemplateID) continue;
            if (node.IsAugment != 0) try result.augment_nodes.append(.{ .route_id = route.ID, .chapter_id = route.ChapterID, .section_id = route.SectionID });
            break;
        }
    }
    return result;
}

pub fn deinit(self: *Self) void {
    self.roles.deinit();
    self.equipment.deinit();
    self.augments.deinit();
    self.portals.deinit();
    self.monsters.deinit();
    self.permanent_talents.deinit();
    self.season_talents.deinit();
    if (self.talent_rules) |*rules| rules.deinit();
    self.augment_nodes.deinit();
    self.portal_pool.deinit();
    self.portal_bans.deinit();
    for (self.augment_pool.items) |entry| self.augment_pool.allocator.free(entry.chapter_limits);
    self.augment_pool.deinit();
    self.augment_bans.deinit();
}

fn loadPortalPool(self: *Self, directory: []const u8, season_id: u32) !void {
    const a = self.portal_pool.allocator;
    const SeasonPortal = struct { PortalID: u32, SeasonID: u32 };
    const Portal = struct { ID: u32, IsOCEffective: u32 = 0 };
    const season_path = try std.fs.path.join(a, &.{ directory, "GridFightSeasonPortal.json" });
    defer a.free(season_path);
    const portal_path = try std.fs.path.join(a, &.{ directory, "GridFightPortalBuff.json" });
    defer a.free(portal_path);
    const ban_path = try std.fs.path.join(a, &.{ directory, "GridFightModuleBanPortal.json" });
    defer a.free(ban_path);
    const seasons = try Json.load([]const SeasonPortal, a, season_path);
    defer seasons.deinit();
    const portals = try Json.load([]const Portal, a, portal_path);
    defer portals.deinit();
    const bans = try Json.load([]const PortalBan, a, ban_path);
    defer bans.deinit();
    try self.portal_bans.appendSlice(bans.value);
    for (seasons.value) |entry| {
        if (entry.SeasonID != season_id) continue;
        for (portals.value) |row| {
            if (row.ID != entry.PortalID) continue;
            try self.portal_pool.append(.{ .id = row.ID, .oc_effective = row.IsOCEffective != 0 });
            break;
        }
    }
}

fn loadAugmentPool(self: *Self, directory: []const u8, season_id: u32) !void {
    const a = self.augment_pool.allocator;
    const SeasonAugment = struct { AugmentID: u32, SeasonID: u32 };
    const Augment = struct { ID: u32, Quality: AugmentQuality, ChapterLimitList: []const u32, IsOCEffective: u32 = 0 };
    const season_path = try std.fs.path.join(a, &.{ directory, "GridFightSeasonAugment.json" });
    defer a.free(season_path);
    const augment_path = try std.fs.path.join(a, &.{ directory, "GridFightAugment.json" });
    defer a.free(augment_path);
    const ban_path = try std.fs.path.join(a, &.{ directory, "GridFightModuleBanAugment.json" });
    defer a.free(ban_path);
    const seasons = try Json.load([]const SeasonAugment, a, season_path);
    defer seasons.deinit();
    const augments = try Json.load([]const Augment, a, augment_path);
    defer augments.deinit();
    const bans = try Json.load([]const AugmentBan, a, ban_path);
    defer bans.deinit();
    try self.augment_bans.appendSlice(bans.value);
    for (seasons.value) |entry| {
        if (entry.SeasonID != season_id) continue;
        for (augments.value) |row| {
            if (row.ID != entry.AugmentID) continue;
            const chapters = try a.dupe(u32, row.ChapterLimitList);
            errdefer a.free(chapters);
            try self.augment_pool.append(.{ .id = row.ID, .quality = row.Quality, .chapter_limits = chapters, .oc_effective = row.IsOCEffective != 0 });
            break;
        }
    }
}

// Uniform draws without repeats across the pre-drawn rounds are simulator policy.
// Season membership, OC eligibility and module bans come from installed Excel.
pub fn rollPortals(self: *const Self, random: std.Random, over_charge: bool, module_id: u32, previous: []const u32) ![3]u32 {
    var offers: [3]u32 = undefined;
    var count: usize = 0;
    next: for (self.portal_pool.items) |entry| {
        if ((over_charge and !entry.oc_effective) or std.mem.indexOfScalar(u32, previous, entry.id) != null) continue;
        for (self.portal_bans.items) |ban| {
            if (ban.BanPortalId == entry.id and ban.ModuleId == module_id) continue :next;
        }
        count += 1;
        const slot = if (count <= offers.len) count - 1 else random.uintLessThan(usize, count);
        if (slot < offers.len) offers[slot] = entry.id;
    }
    if (count < offers.len) return error.MissingGridFightPortalCandidates;
    random.shuffle(u32, &offers);
    return offers;
}

// Prepare all rounds once. Refreshing only advances the saved round index.
pub fn planPortals(self: *const Self, random: std.Random, over_charge: bool, module_id: u32, rerolls: u32) !std.ArrayList([3]u32) {
    const a = self.portal_pool.allocator;
    var rounds = std.ArrayList([3]u32).init(a);
    errdefer rounds.deinit();
    var used = std.ArrayList(u32).init(a);
    defer used.deinit();
    for (0..@as(usize, rerolls) + 1) |_| {
        const offers = try self.rollPortals(random, over_charge, module_id, used.items);
        try rounds.append(offers);
        try used.appendSlice(&offers);
    }
    return rounds;
}

fn eligibleAugment(self: *const Self, entry: AugmentCandidate, over_charge: bool, module_id: u32, chapter_id: u32) bool {
    if (over_charge and !entry.oc_effective) return false;
    if (entry.chapter_limits.len != 0 and std.mem.indexOfScalar(u32, entry.chapter_limits, chapter_id) == null) return false;
    for (self.augment_bans.items) |ban| {
        if (ban.BanAugmentId == entry.id and ban.ModuleId == module_id) return false;
    }
    return true;
}

pub fn rollAugment(self: *const Self, random: std.Random, over_charge: bool, module_id: u32, chapter_id: u32, quality: AugmentQuality, previous: []const u32) !u32 {
    var offer: u32 = undefined;
    var count: usize = 0;
    for (self.augment_pool.items) |entry| {
        if (entry.quality != quality or !self.eligibleAugment(entry, over_charge, module_id, chapter_id) or
            std.mem.indexOfScalar(u32, previous, entry.id) != null) continue;
        count += 1;
        if (random.uintLessThan(usize, count) == 0) offer = entry.id;
    }
    if (count == 0) return error.MissingGridFightAugmentCandidates;
    return offer;
}

// One weighted draw per node. Pool size must not bias the tier.
fn rollQuality(self: *const Self, random: std.Random, over_charge: bool, module_id: u32, chapter_id: u32) !AugmentQuality {
    var weights = [_]u32{0} ** 3;
    for (self.augment_pool.items) |entry| {
        const index = @intFromEnum(entry.quality);
        if (weights[index] == 0 and self.eligibleAugment(entry, over_charge, module_id, chapter_id)) {
            weights[index] = self.augment_quality_weights[index];
        }
    }
    const total = @as(u64, weights[0]) + weights[1] + weights[2];
    if (total == 0) return error.MissingGridFightAugmentCandidates;
    var ticket = random.uintLessThan(u64, total);
    for (weights, 0..) |weight, index| {
        if (ticket < weight) return @enumFromInt(index);
        ticket -= weight;
    }
    unreachable;
}

pub fn nodeQuality(plan: []const NodeQuality, chapter: u32, section: u32) ?AugmentQuality {
    for (plan) |entry| {
        if (entry.chapter_id == chapter and entry.section_id == section) return entry.quality;
    }
    return null;
}

// Reserve portal-added choices too. Their presence cannot shift later nodes.
pub fn planQualities(self: *const Self, a: std.mem.Allocator, random: std.Random, over_charge: bool, module_id: u32, route_id: u32, effects: ?Effects) !std.ArrayList(NodeQuality) {
    var plan = std.ArrayList(NodeQuality).init(a);
    errdefer plan.deinit();
    for (self.augment_nodes.items) |node| {
        if (node.route_id != route_id) continue;
        try plan.append(.{
            .chapter_id = node.chapter_id,
            .section_id = node.section_id,
            .quality = try self.rollQuality(random, over_charge, module_id, node.chapter_id),
        });
    }
    if (effects) |rules| {
        for (rules.rules.items) |rule| {
            const extra = rule.extra_augment_node orelse continue;
            if (nodeQuality(plan.items, extra.chapter_id, extra.section_id) != null) continue;
            try plan.append(.{
                .chapter_id = extra.chapter_id,
                .section_id = extra.section_id,
                .quality = try self.rollQuality(random, over_charge, module_id, extra.chapter_id),
            });
        }
    }
    return plan;
}

// Draw actual IDs on reaching the node, excluding owned and previously offered
// strategies. Each independent refresh follows the original column's tier.
pub fn planAugments(self: *const Self, random: std.Random, over_charge: bool, module_id: u32, chapter_id: u32, qualities: [3]AugmentQuality, rerolls: u32, owned: []const u32) !std.ArrayList([3]u32) {
    const a = self.augment_pool.allocator;
    var rounds = std.ArrayList([3]u32).init(a);
    errdefer rounds.deinit();
    var used = std.ArrayList(u32).init(a);
    defer used.deinit();
    try used.appendSlice(owned);
    for (0..@as(usize, rerolls) + 1) |_| {
        var offers: [3]u32 = undefined;
        for (qualities, 0..) |quality, slot| {
            offers[slot] = try self.rollAugment(random, over_charge, module_id, chapter_id, quality, used.items);
            try used.append(offers[slot]);
        }
        try rounds.append(offers);
    }
    return rounds;
}

pub fn isAugmentNode(self: *const Self, route: u32, chapter: u32, section: u32) bool {
    for (self.augment_nodes.items) |node| {
        if (node.route_id == route and node.chapter_id == chapter and node.section_id == section) return true;
    }
    return false;
}

pub fn makeHandbook(self: *const Self, a: std.mem.Allocator) !wire.Handbook {
    var book = wire.Handbook.init(a);
    errdefer book.deinit();
    book.roles = wire.HandbookRoles.init(a);
    book.equipment = wire.HandbookEquipment.init(a);
    book.augments = wire.HandbookAugments.init(a);
    book.portals = wire.HandbookPortals.init(a);
    book.monsters = wire.HandbookMonsters.init(a);
    try book.roles.?.completed.appendSlice(self.roles.items);
    for (self.equipment.items) |id| {
        // The client enumerates this unnamed implant with a missing display tag.
        if (id == 353003) continue;
        try book.equipment.?.completed.append(id);
    }
    try book.monsters.?.completed.appendSlice(self.monsters.items);
    try book.augments.?.seen.appendSlice(self.augments.items);
    try book.augments.?.completed.appendSlice(self.augments.items);
    try book.portals.?.seen.appendSlice(self.portals.items);
    try book.portals.?.completed.appendSlice(self.portals.items);
    return book;
}
