//! Permanent role growth: authored Portal145 and configured Portal136/137 simulation.
const std = @import("std");
const wire = @import("protocol").client.grid_fight;
const Json = @import("data/json_resource.zig");

// Per-role, permanent, uint/1000 ratios. Marker and gains follow the merge result.
pub const Values = struct {
    portal_id: u32 = 0,
    front: u32 = 0,
    back: u32 = 0,
    speed: u32 = 0,
    hp: u32 = 0,
    damage_reduce: u32 = 0,
    pub fn keepStrongest(self: *@This(), other: @This()) void {
        inline for (std.meta.fields(@This())) |field| {
            @field(self, field.name) = @max(@field(self, field.name), @field(other, field.name));
        }
    }
};
const Rule = struct { portal_id: u32, cost: u32, star: u32, require_dps: bool, increase: Values };
const Skill = struct { RoleID: u32, CategoryTagList: []const []const u8 = &.{} };
pub const Config = struct {
    rows: std.json.Parsed([]const Rule),
    skills: std.json.Parsed([]const Skill),
    pub fn load(a: std.mem.Allocator, dir: []const u8) !@This() {
        const path = try std.fs.path.join(a, &.{ dir, "GridFightPortalGrowthConfig.json" });
        defer a.free(path);
        const rows = try Json.load([]const Rule, a, path);
        errdefer rows.deinit();
        const skill_path = try std.fs.path.join(a, &.{ dir, "GridFightRoleSkillDisplay.json" });
        defer a.free(skill_path);
        return .{ .rows = rows, .skills = try Json.load([]const Skill, a, skill_path) };
    }
    pub fn deinit(self: *@This()) void {
        self.skills.deinit();
        self.rows.deinit();
    }
    fn rule(self: *const @This(), id: u32) !Rule {
        for (self.rows.value) |row| if (row.portal_id == id) return row;
        return error.MissingGridFightPortalGrowth;
    }
    fn isDps(self: *const @This(), id: u32) bool {
        for (self.skills.value) |skill| {
            if (skill.RoleID != id) continue;
            for (skill.CategoryTagList) |tag| if (std.mem.eql(u8, tag, "DPS")) return true;
        }
        return false;
    }
};

pub fn onAcquire(game: anytype, a: std.mem.Allocator, config: anytype, id: u32, notify: *wire.SyncUpdateResultScNotify) !usize {
    if (id != 136 and id != 137 and id != 145) return 0;
    const current = &game.active.?;
    if (current.portal_effects.growth_acquired) return 0;
    if (id == 145) {
        current.portal_effects.growth_acquired = true;
        current.portal_effects.growth_action_base = current.action_base;
        return 0;
    }
    const settings = &(config.portal_growth orelse return error.MissingGridFightPortalGrowth);
    const rule = try settings.rule(id);
    var roles = try config.rewards.?.stageRolesWithOptions(a, &config.shop.?, @import("GridFightRoleStages.zig").currentJingYuanRoleId(current), current.role_options);
    defer roles.deinit();
    var selected: u32 = 0;
    var count: usize = 0;
    for (roles.items) |candidate| {
        if (candidate.rarity != rule.cost or (rule.require_dps and !settings.isDps(candidate.role_id))) continue;
        const entry = current.role_rules.get(candidate.role_id) orelse continue;
        if (entry.expert) continue;
        if (!config.shop.?.eligible(.{ .role_id = candidate.role_id, .rarity = candidate.rarity, .ordinary_pool = entry.ordinary_pool }, config.activity_module_id, &.{})) continue;
        count += 1;
        if (std.crypto.random.uintLessThan(usize, count) == 0) selected = candidate.role_id;
    }
    if (selected == 0) return error.EmptyGridFightRolePool;
    var source = wire.UpdateSource.init(a);
    errdefer source.deinit();
    source.source_kind = @enumFromInt(11);
    try source.source_args.append(id);
    // These are opening Portal grants, before the starting roster is populated.
    var granted = try game.addRole(selected, rule.star);
    granted.role.portal_growth.portal_id = id;
    for (current.roles[0..current.role_count]) |*role| {
        if (role.uid == granted.role.uid) role.* = granted.role;
    }
    try game.appendRoleGrant(a, &source, granted);
    current.portal_effects.growth_acquired = true;
    current.portal_effects.growth_action_base = current.action_base;
    try notify.sources.append(source);
    return 1;
}

pub fn onNodeStart(game: anytype, a: std.mem.Allocator, config: anytype, notify: *wire.SyncUpdateResultScNotify) !usize {
    const current = &game.active.?;
    if (!current.portal_effects.growth_acquired or current.portal_effects.growth_action_base == current.action_base) return 0;
    const id = current.selected_portal_id orelse return 0;
    if (id == 145) return evolveDeployed(game, a, notify);
    const settings = &(config.portal_growth orelse return error.MissingGridFightPortalGrowth);
    const rule = try settings.rule(id);
    current.portal_effects.growth_action_base = current.action_base;
    var source = wire.UpdateSource.init(a);
    errdefer source.deinit();
    source.source_kind = @enumFromInt(11);
    try source.source_args.append(id);
    for (current.roles[0..current.role_count]) |*role| {
        if (role.portal_growth.portal_id != id) continue;
        switch (std.crypto.random.uintLessThan(u32, 4)) {
            0 => role.portal_growth.front += rule.increase.front,
            1 => role.portal_growth.back += rule.increase.back,
            2 => role.portal_growth.speed += rule.increase.speed,
            3 => role.portal_growth.hp += rule.increase.hp,
            else => unreachable,
        }
        try source.updates.append(.{ .payload = .{ .update_role = try game.makeRole(a, role.*) } });
    }
    if (source.updates.items.len == 0) {
        source.deinit();
        return 0;
    }
    try notify.sources.append(source);
    return 1;
}

// Portal145 EffectParamList=[0.04,0.02]. Snapshot deployment at node entry;
// later placement changes cannot retroactively earn or remove permanent gains.
fn evolveDeployed(game: anytype, a: std.mem.Allocator, notify: *wire.SyncUpdateResultScNotify) !usize {
    const current = &game.active.?;
    current.portal_effects.growth_action_base = current.action_base;
    var source = wire.UpdateSource.init(a);
    errdefer source.deinit();
    source.source_kind = @enumFromInt(11);
    try source.source_args.append(145);
    for (current.roles[0..current.role_count]) |*role| {
        if (role.pos_index < 1 or role.pos_index > 13) continue;
        role.portal_growth.portal_id = 145;
        role.portal_growth.front += 40;
        role.portal_growth.back += 40;
        role.portal_growth.damage_reduce += 20;
        try source.updates.append(.{ .payload = .{ .update_role = try game.makeRole(a, role.*) } });
    }
    if (source.updates.items.len == 0) {
        source.deinit();
        return 0;
    }
    try notify.sources.append(source);
    return 1;
}
