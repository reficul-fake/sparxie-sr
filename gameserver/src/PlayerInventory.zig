//! Ordinary gear instances: stable identity is independent of the current owner.
const std = @import("std");
const ConfigFile = @import("PlayerConfigFile.zig");
const protocol = @import("protocol");
const Config = @import("data/game_config.zig");
const Uid = @import("utils/uid.zig");
const Self = @This();
pub const Cone = struct { uid: u32, owner: u32, data: Config.Lightcone };
pub const Relic = struct { uid: u32, owner: u32, type: u32, data: Config.Relic };
pub const Document = struct { equipment: []const Cone, relics: []const Relic };
initialized: bool = false,
equipment: std.ArrayListUnmanaged(Cone) = .{},
relics: std.ArrayListUnmanaged(Relic) = .{},
pub fn deinit(self: *Self, a: std.mem.Allocator) void {
    self.equipment.deinit(a);
    self.relics.deinit(a);
    self.* = .{};
}
pub fn ensure(self: *Self, a: std.mem.Allocator, avatars: []const Config.Avatar) !void {
    if (self.initialized) return;
    var next = Self{};
    errdefer next.deinit(a);
    for (avatars) |avatar| {
        if (avatar.lightcone.id != 0) try next.equipment.append(a, .{ .uid = try Uid.configuredEquipmentUid(avatar.id), .owner = avatar.id, .data = avatar.lightcone });
        var slots = [_]bool{false} ** 7;
        for (avatar.relics.items) |item| {
            const slot = try Uid.configuredRelicType(item.id);
            if (slots[slot]) return error.DuplicateConfiguredRelicType;
            slots[slot] = true;
            try next.relics.append(a, .{ .uid = try Uid.configuredRelicUid(avatar.id, item.id), .owner = avatar.id, .type = slot, .data = item });
        }
    }
    next.initialized = true;
    self.* = next;
}
pub fn clone(self: *const Self, a: std.mem.Allocator) !Self {
    var result = Self{ .initialized = self.initialized };
    errdefer result.deinit(a);
    try result.equipment.appendSlice(a, self.equipment.items);
    try result.relics.appendSlice(a, self.relics.items);
    return result;
}
pub fn restore(self: *Self, a: std.mem.Allocator, value: std.json.Value) !void {
    const parsed = try std.json.parseFromValue(Document, a, value, .{});
    defer parsed.deinit();
    var next = Self{ .initialized = true };
    errdefer next.deinit(a);
    try next.equipment.appendSlice(a, parsed.value.equipment);
    try next.relics.appendSlice(a, parsed.value.relics);
    self.deinit(a);
    self.* = next;
}
pub fn equipCone(self: *Self, owner: u32, uid: u32) !void {
    const selected = for (self.equipment.items, 0..) |item, i| {
        if (item.uid == uid) break i;
    } else return error.UnknownEquipment;
    for (self.equipment.items) |*item| if (item.owner == owner) {
        item.owner = 0;
    };
    self.equipment.items[selected].owner = owner;
}
pub fn takeOffCone(self: *Self, owner: u32) void {
    for (self.equipment.items) |*item| if (item.owner == owner) {
        item.owner = 0;
    };
}
pub fn equipRelic(self: *Self, owner: u32, uid: u32, slot: u32) !void {
    const selected = for (self.relics.items, 0..) |item, i| {
        if (item.uid == uid) break i;
    } else return error.UnknownRelic;
    if (self.relics.items[selected].type != slot) return error.InvalidRelicSlot;
    self.takeOffRelic(owner, slot);
    self.relics.items[selected].owner = owner;
}
pub fn takeOffRelic(self: *Self, owner: u32, slot: u32) void {
    for (self.relics.items) |*item| if (item.owner == owner and item.type == slot) {
        item.owner = 0;
    };
}
pub fn lightcone(self: *const Self, owner: u32) Config.Lightcone {
    for (self.equipment.items) |item| if (item.owner == owner) return item.data;
    return .{ .id = 0, .rank = 0, .level = 0, .promotion = 0 };
}
pub fn applyPath(self: *const Self, a: std.mem.Allocator, owner: u32, path: *protocol.AvatarPathData) !void {
    _ = a;
    path.path_equipment_id = 0;
    for (self.equipment.items) |item| if (item.owner == owner) {
        path.path_equipment_id = item.uid;
        break;
    };
    path.equip_relic_list.clearRetainingCapacity();
    for (self.relics.items) |item| if (item.owner == owner) try path.equip_relic_list.append(.{ .type = item.type, .relic_unique_id = item.uid });
}
pub fn appendBag(self: *const Self, a: std.mem.Allocator, bag: anytype) !void {
    for (self.equipment.items) |item| try bag.equipment_list.append(.{ .unique_id = item.uid, .dress_avatar_id = item.owner, .tid = item.data.id, .level = item.data.level, .promotion = item.data.promotion, .rank = item.data.rank, .is_protected = true });
    for (self.relics.items) |item| {
        var relic = protocol.Relic.init(a);
        errdefer relic.deinit();
        relic.unique_id = item.uid;
        relic.dress_avatar_id = item.owner;
        relic.tid = item.data.id;
        relic.level = item.data.level;
        relic.main_affix_id = item.data.main_affix_id;
        relic.is_protected = true;
        const d = item.data;
        for ([_]protocol.RelicAffix{
            .{ .affix_id = d.stat1, .cnt = d.cnt1, .step = d.step1 }, .{ .affix_id = d.stat2, .cnt = d.cnt2, .step = d.step2 },
            .{ .affix_id = d.stat3, .cnt = d.cnt3, .step = d.step3 }, .{ .affix_id = d.stat4, .cnt = d.cnt4, .step = d.step4 },
        }) |affix| if (affix.affix_id != 0) try relic.sub_affix_list.append(affix);
        try bag.relic_list.append(relic);
    }
}
// Mirror worn gear into the existing runtime config used by ordinary battles.
pub fn syncConfig(self: *const Self, cfg: *Config.GameConfig) !void {
    const a = cfg.avatar_config.allocator;
    for (self.equipment.items) |item| if (item.owner != 0) try ensureAvatar(cfg, item.owner);
    for (self.relics.items) |item| if (item.owner != 0) try ensureAvatar(cfg, item.owner);
    for (cfg.avatar_config.items) |*avatar| {
        var relics = std.ArrayList(Config.Relic).init(a);
        errdefer relics.deinit();
        for (self.relics.items) |item| if (item.owner == avatar.id) try relics.append(item.data);
        avatar.relics.deinit();
        avatar.relics = relics;
        avatar.lightcone = self.lightcone(avatar.id);
    }
}
fn ensureAvatar(cfg: *Config.GameConfig, id: u32) !void {
    for (cfg.avatar_config.items) |avatar| if (avatar.id == id) return;
    try cfg.avatar_config.append(Config.Avatar.initDefault(cfg.avatar_config.allocator, id, cfg.avatar_config.items));
}
fn relicText(a: std.mem.Allocator, d: Config.Relic) ![]const u8 {
    return std.fmt.allocPrint(a, "{d},{d},{d},{d},{d}:{d}:{d},{d}:{d}:{d},{d}:{d}:{d},{d}:{d}:{d}", .{ d.id, d.level, d.main_affix_id, d.sub_count, d.stat1, d.cnt1, d.step1, d.stat2, d.cnt2, d.step2, d.stat3, d.cnt3, d.step3, d.stat4, d.cnt4, d.step4 });
}
// Patch the latest document, preserving scene/activity/unknown settings. Full
// inventory retains unequipped items and stable UIDs; avatar_config is a worn view.
pub fn save(self: *const Self, allocator: std.mem.Allocator, dir: std.fs.Dir, path: []const u8) !void {
    var arena = std.heap.ArenaAllocator.init(allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var root = try ConfigFile.read(a, dir, path);
    try root.object.put("inventory", try ConfigFile.toJsonValue(a, Document{ .equipment = self.equipment.items, .relics = self.relics.items }));
    var avatars = root.object.get("avatar_config").?;
    var configured = std.ArrayList(Config.Avatar).init(a);
    for (avatars.array.items) |avatar| {
        var source = Config.Avatar.initDefault(a, @intCast(avatar.object.get("id").?.integer), &.{});
        source.hp = @intCast(avatar.object.get("hp").?.integer);
        source.sp = @intCast(avatar.object.get("sp").?.integer);
        source.level = @intCast(avatar.object.get("level").?.integer);
        source.promotion = @intCast(avatar.object.get("promotion").?.integer);
        try configured.append(source);
    }
    for (self.equipment.items) |item| if (item.owner != 0) try ensureDocumentAvatar(a, &avatars, item.owner, configured.items);
    for (self.relics.items) |item| if (item.owner != 0) try ensureDocumentAvatar(a, &avatars, item.owner, configured.items);
    for (avatars.array.items) |*avatar| {
        const id: u32 = @intCast(avatar.object.get("id").?.integer);
        try avatar.object.put("lightcone", try ConfigFile.toJsonValue(a, self.lightcone(id)));
        var relics = std.json.Array.init(a);
        for (self.relics.items) |item| if (item.owner == id) try relics.append(.{ .string = try relicText(a, item.data) });
        try avatar.object.put("relics", .{ .array = relics });
    }
    try root.object.put("avatar_config", avatars);
    try ConfigFile.write(dir, path, root);
}
fn ensureDocumentAvatar(a: std.mem.Allocator, avatars: *std.json.Value, id: u32, configured: []const Config.Avatar) !void {
    for (avatars.array.items) |avatar| if (avatar.object.get("id").?.integer == id) return;
    const seed = Config.Avatar.initDefault(a, id, configured);
    try avatars.array.append(try ConfigFile.toJsonValue(a, .{ .name = "", .id = seed.id, .hp = seed.hp, .sp = seed.sp, .level = seed.level, .promotion = seed.promotion, .rank = seed.rank, .lightcone = seed.lightcone, .relics = @as([]const []const u8, &.{}), .use_technique = seed.use_technique }));
}
