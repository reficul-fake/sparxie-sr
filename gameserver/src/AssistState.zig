const std = @import("std");
const protocol = @import("protocol");
const wire = protocol.client.assist;
const C = @import("manager/config_mgr.zig");
const Entry = @import("LineupState.zig").Entry;
const Self = @This();
pub const OwnerUid: u32 = 2000;
pub const InitialAvatar: u32 = 1510;
selected: ?wire.AssistInfo = null,
own_support_ids: [3]u32 = .{ InitialAvatar, 0, 0 },
own_support_count: usize = 1,

pub fn current(self: *const Self) ?*const wire.AssistInfo {
    if (self.selected) |*value| return value;
    return null;
}
pub fn replace(self: *Self, next: ?wire.AssistInfo) void {
    if (self.selected) |value| value.deinit();
    self.selected = next;
}
pub fn deinit(self: *Self) void {
    self.replace(null);
}

pub fn configured(cache: *const C.GameConfigCache, id: u32) !C.GameConfig.Avatar {
    for (cache.game_config.avatar_config.items) |value| if (value.id == id) return value;
    return error.UnadaptedRequest;
}
pub fn validateSupport(cache: *const C.GameConfigCache, id: u32) !void {
    _ = try configured(cache, id);
    for (cache.avatar_config.avatar_config.items) |row| {
        if (row.avatar_id == id) return;
    }
    return error.UnadaptedRequest;
}
pub fn makeSnapshot(a: std.mem.Allocator, cache: *const C.GameConfigCache, owner: u32, id: u32) !wire.AssistInfo {
    // The sole published roster is independently verified against the current resource inputs.
    if (owner != OwnerUid or id != InitialAvatar) return error.UnadaptedRequest;
    try validateSupport(cache, id);
    const cfg = try configured(cache, id);
    var result = wire.AssistInfo.init(a);
    errdefer result.deinit();
    result.player_info = .{ .uid = owner, .nickname = .{ .Const = "Himeko•NovaSR" }, .level = 70, .head_icon = 200140, .personal_card = 253001, .chat_bubble_id = 220008, .platform = @enumFromInt(2), .online_status = @enumFromInt(1) };
    result.display_avatar = wire.DisplayAvatarDetailInfo.init(a);
    const display = &result.display_avatar.?;
    display.avatar_id = cfg.id;
    display.level = cfg.level;
    display.rank = cfg.rank;
    display.promotion = cfg.promotion;
    if (cfg.lightcone.id != 0) display.equipment = .{
        .id = cfg.lightcone.id,
        .level = cfg.lightcone.level,
        .rank = cfg.lightcone.rank,
        .promotion = cfg.lightcone.promotion,
    };
    for (cache.avatar_skill_config.avatar_skill_tree_config.items) |skill| {
        if (skill.avatar_id == id and skill.level == skill.max_level)
            try display.skilltree_list.append(.{ .point_id = skill.point_id, .level = skill.level });
    }
    for (cfg.relics.items) |source| {
        var relic = wire.DisplayRelic.init(a);
        relic.id = source.id;
        relic.level = source.level;
        relic.main_affix_id = source.main_affix_id;
        for ([_]u32{ source.stat1, source.stat2, source.stat3, source.stat4 }, [_]u32{ source.cnt1, source.cnt2, source.cnt3, source.cnt4 }, [_]u32{ source.step1, source.step2, source.step3, source.step4 }) |stat, count, step| {
            if (stat != 0) relic.sub_affix_list.append(.{ .affix_id = stat, .cnt = count, .step = step }) catch |err| {
                relic.deinit();
                return err;
            };
        }
        display.relic_list.append(relic) catch |err| {
            relic.deinit();
            return err;
        };
    }
    return result;
}
pub fn requireSelected(self: *const Self, owner: u32, id: u32) !*const wire.AssistInfo {
    const snapshot = self.current() orelse return error.UnadaptedRequest;
    const info = snapshot.player_info orelse return error.UnadaptedRequest;
    const avatar = snapshot.display_avatar orelse return error.UnadaptedRequest;
    if (owner == 0 or info.uid != owner or avatar.avatar_id != id) return error.UnadaptedRequest;
    return snapshot;
}
pub fn validateLineup(self: *const Self, entry: *const Entry) !void {
    for (entry.slots[0..entry.count]) |slot| {
        if (@intFromEnum(slot.avatar_type) != 4) continue;
        _ = try self.requireSelected(slot.assist_uid, slot.id);
        for (entry.slots[0..entry.count]) |other| {
            if (slot.slot != other.slot and entry.actorId(slot) == entry.actorId(other)) return error.InvalidLineupAvatar;
        }
    }
}
pub fn toBattle(a: std.mem.Allocator, snapshot: *const wire.AssistInfo, index: u32) !protocol.BattleAvatar {
    const info = snapshot.player_info orelse return error.UnadaptedRequest;
    const source = snapshot.display_avatar orelse return error.UnadaptedRequest;
    if (info.uid == 0 or source.avatar_id == 0) return error.UnadaptedRequest;
    var result = protocol.BattleAvatar.init(a);
    errdefer result.deinit();
    result.id = source.avatar_id;
    result.avatar_type = @enumFromInt(4);
    result.assist_uid = info.uid;
    result.level = source.level;
    result.rank = source.rank;
    result.promotion = source.promotion;
    result.enhanced_id = source.enhanced_id;
    result.index = index;
    // Retain the simulator's current full-HP/SP lineup policy.
    result.hp = 10000;
    result.sp_bar = .{ .cur_sp = 10000, .max_sp = 10000 };
    for (source.skilltree_list.items) |skill| try result.skilltree_list.append(.{ .point_id = skill.point_id, .level = skill.level });
    if (source.equipment) |equipment| if (equipment.id != 0) {
        try result.equipment_list.append(.{ .id = equipment.id, .level = equipment.level, .rank = equipment.rank, .promotion = equipment.promotion });
    };
    for (source.relic_list.items) |source_relic| {
        var relic = protocol.BattleRelic.init(a);
        relic.id = source_relic.id;
        relic.level = source_relic.level;
        relic.main_affix_id = source_relic.main_affix_id;
        for (source_relic.sub_affix_list.items) |affix| relic.sub_affix_list.append(.{ .affix_id = affix.affix_id, .cnt = affix.cnt, .step = affix.step }) catch |err| {
            relic.deinit();
            return err;
        };
        result.relic_list.append(relic) catch |err| {
            relic.deinit();
            return err;
        };
    }
    return result;
}
