const std = @import("std");
const protocol = @import("protocol");
const wire = protocol.client.trial;
const Self = @This();
const Key = struct { id: u32, world: u32 };
const Selector = struct { special_avatar_id: u32, use_world_level: bool };
pub const Equipment = struct { id: u32, level: u32, promotion: u32, rank: u32 };
pub const CustomRelic = struct {
    enabled: bool,
    config_keys: []const u32,
    properties: []const wire.CustomRelicData.PropertyEntry,
    CMJAFMEHNGG: u32,
    JPDDPPMKMNO: u32,
};
pub const Profile = struct {
    special_avatar_id: u32,
    table_world_level: u32,
    use_world_level: bool,
    avatar_id: u32,
    role_id: u32,
    enhanced_id: u32,
    level: u32,
    promotion: u32,
    rank: u32,
    skin_id: u32,
    skilltree: []const protocol.AvatarSkillTree,
    equipment: ?Equipment,
    custom_relic: CustomRelic,
};
const Unsupported = struct { special_avatar_id: u32, table_world_level: u32, reason: []const u8 };
const Resource = struct {
    format: []const u8,
    selectors: []const Selector,
    profiles: []const Profile,
    unsupported: []const Unsupported,
};
parsed: std.json.Parsed(Resource),
selectors: std.AutoHashMap(u32, bool),
profiles: std.AutoHashMap(Key, *const Profile),

pub fn load(a: std.mem.Allocator, path: []const u8) !Self {
    return fromParsed(a, try @import("data/json_resource.zig").load(Resource, a, path));
}

pub fn parse(a: std.mem.Allocator, bytes: []const u8) !Self {
    const parsed = try std.json.parseFromSlice(Resource, a, bytes, .{ .allocate = .alloc_always });
    return fromParsed(a, parsed);
}

fn fromParsed(a: std.mem.Allocator, parsed: std.json.Parsed(Resource)) !Self {
    errdefer parsed.deinit();
    if (!std.mem.eql(u8, parsed.value.format, "TrialAvatarConfig/4.5.51/v1")) return error.InvalidTrialResource;
    var selectors = std.AutoHashMap(u32, bool).init(a);
    errdefer selectors.deinit();
    for (parsed.value.selectors) |item| {
        if (item.special_avatar_id == 0) return error.InvalidTrialResource;
        const entry = try selectors.getOrPut(item.special_avatar_id);
        if (entry.found_existing) return error.InvalidTrialResource;
        entry.value_ptr.* = item.use_world_level;
    }
    var profiles = std.AutoHashMap(Key, *const Profile).init(a);
    errdefer profiles.deinit();
    for (parsed.value.profiles) |*item| {
        const uses_world = selectors.get(item.special_avatar_id) orelse return error.InvalidTrialResource;
        if (uses_world != item.use_world_level or item.avatar_id == 0 or item.role_id == 0 or item.level == 0)
            return error.InvalidTrialResource;
        if (!item.custom_relic.enabled or item.custom_relic.CMJAFMEHNGG != 0 or item.custom_relic.JPDDPPMKMNO != 0)
            return error.UnsupportedTrialResource;
        for (item.custom_relic.properties, 0..) |prop, index| {
            // Only exact, nonnegative standard raw was generated; sorted unique keys.
            if (prop.value & 1 != 0 or prop.value > std.math.maxInt(i64) or
                (index != 0 and item.custom_relic.properties[index - 1].key >= prop.key))
                return error.UnsupportedTrialResource;
        }
        const entry = try profiles.getOrPut(.{ .id = item.special_avatar_id, .world = item.table_world_level });
        if (entry.found_existing) return error.InvalidTrialResource;
        entry.value_ptr.* = item;
    }
    return .{ .parsed = parsed, .selectors = selectors, .profiles = profiles };
}

pub fn deinit(self: *Self) void {
    self.profiles.deinit();
    self.selectors.deinit();
    self.parsed.deinit();
    self.* = undefined;
}

pub fn effectiveWorld(requested_world: u32, player_world: u32) u32 {
    return if (requested_world == 0) player_world else requested_world;
}

/// Public world0 means current player world; the baseline table is still key0.
pub fn resolve(self: *const Self, id: u32, requested_world: u32, player_world: u32) !*const Profile {
    const use_world = self.selectors.get(id) orelse return error.UnadaptedRequest;
    const world = if (use_world) effectiveWorld(requested_world, player_world) else 0;
    return self.profiles.get(.{ .id = id, .world = world }) orelse error.UnadaptedRequest;
}

/// The result owns its copied children and can outlive the parsed resource.
pub fn toBattle(a: std.mem.Allocator, profile: *const Profile, avatar_type: u32, index: u32, world: u32) !wire.BattleAvatar {
    if (avatar_type != 1 and avatar_type != 9) return error.UnadaptedRequest;
    var result = wire.BattleAvatar.init(a);
    errdefer result.deinit();
    result.avatar_type = @enumFromInt(avatar_type);
    result.id = profile.special_avatar_id;
    result.level = profile.level;
    result.promotion = profile.promotion;
    result.rank = profile.rank;
    result.index = index;
    result.world_level = world;
    result.enhanced_id = profile.enhanced_id;
    result.hp = 10000;
    result.sp_bar = .{ .cur_sp = 10000, .max_sp = 10000 };
    for (profile.skilltree) |skill| try result.skilltree_list.append(.{ .point_id = skill.point_id, .level = skill.level });
    if (profile.equipment) |equipment| {
        try result.equipment_list.append(.{
            .id = equipment.id,
            .level = equipment.level,
            .promotion = equipment.promotion,
            .rank = equipment.rank,
        });
    }
    var custom = wire.CustomRelicData.init(a);
    errdefer custom.deinit();
    custom.enabled = profile.custom_relic.enabled;
    try custom.config_keys.appendSlice(profile.custom_relic.config_keys);
    try custom.properties.appendSlice(profile.custom_relic.properties);
    result.ALNJENINBPN = custom;
    return result;
}

pub fn produce(self: *const Self, a: std.mem.Allocator, id: u32, avatar_type: u32, index: u32, requested_world: u32, player_world: u32) !wire.BattleAvatar {
    const profile = try self.resolve(id, requested_world, player_world);
    return toBattle(a, profile, avatar_type, index, effectiveWorld(requested_world, player_world));
}
