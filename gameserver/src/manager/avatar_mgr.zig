const std = @import("std");
const protocol = @import("protocol");
const Config = @import("../data/game_config.zig");
const Session = @import("../Session.zig");
const Data = @import("../data.zig");
const ConfigManager = @import("../manager/config_mgr.zig");
const Uid = @import("../utils/uid.zig");

const ArrayList = std.ArrayList;
const Allocator = std.mem.Allocator;
const CmdID = protocol.CmdID;

const skill_config = &ConfigManager.global_game_config_cache.avatar_skill_config;

pub fn createAvatar(
    allocator: Allocator,
    avatarConf: Config.Avatar,
) !protocol.Avatar {
    var avatar = protocol.Avatar.init(allocator);
    errdefer avatar.deinit();
    avatar.base_avatar_id = @import("../AvatarProfile.zig").baseAvatarId(avatarConf.id);
    avatar.level = avatarConf.level;
    avatar.promotion = avatarConf.promotion;
    avatar.has_taken_promotion_reward_list = ArrayList(u32).init(allocator);
    for (1..6) |i| {
        try avatar.has_taken_promotion_reward_list.append(@intCast(i));
    }
    avatar.cur_multi_path_avatar_type = profile().resolveAvatarId(avatarConf.id);
    return avatar;
}
pub fn createAllAvatar(
    allocator: Allocator,
    Avatar_id: u32,
) !protocol.Avatar {
    var avatar = protocol.Avatar.init(allocator);
    errdefer avatar.deinit();
    avatar.base_avatar_id = Avatar_id;
    avatar.level = 80;
    avatar.promotion = 6;
    avatar.has_taken_promotion_reward_list = ArrayList(u32).init(allocator);
    for (1..6) |i| {
        try avatar.has_taken_promotion_reward_list.append(@intCast(i));
    }
    avatar.cur_multi_path_avatar_type = profile().resolveAvatarId(Avatar_id);
    return avatar;
}
pub fn createAvatarPathData(
    allocator: Allocator,
    avatarConf: Config.Avatar,
) !protocol.AvatarPathData {
    var avatar = protocol.AvatarPathData.init(allocator);
    errdefer avatar.deinit();
    avatar.avatar_id = avatarConf.id;
    avatar.rank = avatarConf.rank;
    avatar.dressed_skin_id = profile().skinFor(avatar.avatar_id);
    if (profile().enhancedFor(avatar.avatar_id)) {
        avatar.unk_enhanced_id = 1;
    }
    avatar.path_equipment_id = try Uid.configuredEquipmentUid(avatarConf.id);
    var used_slots = [_]bool{false} ** 7;
    for (avatarConf.relics.items) |relic| {
        const slot = try Uid.configuredRelicType(relic.id);
        if (used_slots[slot]) return error.DuplicateConfiguredRelicType;
        used_slots[slot] = true;
        try avatar.equip_relic_list.append(.{
            .relic_unique_id = try Uid.configuredRelicUid(avatarConf.id, relic.id),
            .type = slot,
        });
    }
    try createSkillTree(avatar.avatar_id, &avatar.avatar_path_skill_tree);
    return avatar;
}
pub fn createAllAvatarPathData(
    allocator: Allocator,
    Avatar_id: u32,
) !protocol.AvatarPathData {
    var avatar = protocol.AvatarPathData.init(allocator);
    errdefer avatar.deinit();
    avatar.avatar_id = Avatar_id;
    avatar.rank = 6;
    avatar.dressed_skin_id = profile().skinFor(avatar.avatar_id);
    if (profile().enhancedFor(avatar.avatar_id)) {
        avatar.unk_enhanced_id = 1;
    }
    try createSkillTree(avatar.avatar_id, &avatar.avatar_path_skill_tree);
    return avatar;
}
fn createSkillTree(
    base_avatar_id: u32,
    skilltree_list: *std.ArrayList(protocol.AvatarPathSkillTree),
) !void {
    for (skill_config.avatar_skill_tree_config.items) |skill| {
        if (skill.avatar_id == base_avatar_id) {
            if (skill.level == skill.max_level) {
                try skilltree_list.append(.{
                    .point_id = skill.anchor_type,
                    .level = skill.max_level,
                });
            }
        }
    }
}

pub fn createEquipment(
    lightconeConf: Config.Lightcone,
    dress_avatar_id: u32,
) !protocol.Equipment {
    return protocol.Equipment{
        .unique_id = try Uid.configuredEquipmentUid(dress_avatar_id),
        .tid = lightconeConf.id,
        .is_protected = true,
        .level = lightconeConf.level,
        .rank = lightconeConf.rank,
        .promotion = lightconeConf.promotion,
        .dress_avatar_id = dress_avatar_id,
    };
}

pub fn createRelic(
    allocator: Allocator,
    relicConf: Config.Relic,
    dress_avatar_id: u32,
) !protocol.Relic {
    var r = protocol.Relic{
        .tid = relicConf.id,
        .main_affix_id = relicConf.main_affix_id,
        .unique_id = try Uid.configuredRelicUid(dress_avatar_id, relicConf.id),
        .exp = 0,
        .dress_avatar_id = dress_avatar_id,
        .is_protected = true,
        .level = relicConf.level,
        .sub_affix_list = ArrayList(protocol.RelicAffix).init(allocator),
        .reforge_sub_affix_list = ArrayList(protocol.RelicAffix).init(allocator),
        .preview_sub_affix_list = ArrayList(protocol.RelicAffix).init(allocator),
    };
    errdefer r.deinit();
    try r.sub_affix_list.append(protocol.RelicAffix{ .affix_id = relicConf.stat1, .cnt = relicConf.cnt1, .step = relicConf.step1 });
    try r.sub_affix_list.append(protocol.RelicAffix{ .affix_id = relicConf.stat2, .cnt = relicConf.cnt2, .step = relicConf.step2 });
    try r.sub_affix_list.append(protocol.RelicAffix{ .affix_id = relicConf.stat3, .cnt = relicConf.cnt3, .step = relicConf.step3 });
    try r.sub_affix_list.append(protocol.RelicAffix{ .affix_id = relicConf.stat4, .cnt = relicConf.cnt4, .step = relicConf.step4 });
    return r;
}
fn profile() @import("../AvatarProfile.zig").Document {
    return ConfigManager.global_game_config_cache.game_config.avatarProfile();
}

// Query and full sync share one roster. Configured entries replace defaults;
// path identities remain separate, while Avatar uses its native base identity.
pub fn appendSnapshot(session: *Session, allocator: Allocator, avatars: *ArrayList(protocol.Avatar), paths: *ArrayList(protocol.AvatarPathData)) !void {
    try session.ensureInventory();
    for (Data.AllAvatars) |id| {
        var avatar = try createAllAvatar(allocator, id);
        errdefer avatar.deinit();
        try avatars.append(avatar);
    }
    for (session.game_config_cache.game_config.avatar_config.items) |cfg| {
        var avatar = try createAvatar(allocator, cfg);
        errdefer avatar.deinit();
        for (avatars.items) |*existing| {
            if (existing.base_avatar_id != avatar.base_avatar_id) continue;
            existing.deinit();
            existing.* = avatar;
            break;
        } else try avatars.append(avatar);
    }
    for (Data.AllAvatars) |id| {
        var path = try createAllAvatarPathData(allocator, id);
        errdefer path.deinit();
        try session.inventory.applyPath(allocator, id, &path);
        try paths.append(path);
    }
    for (session.game_config_cache.game_config.avatar_config.items) |cfg| {
        var path = try createAvatarPathData(allocator, cfg);
        errdefer path.deinit();
        try session.inventory.applyPath(allocator, cfg.id, &path);
        for (paths.items) |*existing| {
            if (existing.avatar_id != path.avatar_id) continue;
            existing.deinit();
            existing.* = path;
            break;
        } else try paths.append(path);
    }
    // The default roster lists base identities, not every selectable path.
    // Publish a selected path even before it has a configured loadout.
    for (avatars.items) |avatar| {
        const selected = avatar.cur_multi_path_avatar_type;
        if (selected == 0) continue;
        for (paths.items) |path| {
            if (path.avatar_id == selected) break;
        } else {
            var path = try createAllAvatarPathData(allocator, selected);
            errdefer path.deinit();
            try session.inventory.applyPath(allocator, selected, &path);
            try paths.append(path);
        }
    }
}

pub fn syncAvatarData(session: *Session, allocator: Allocator) !void {
    var notify = protocol.client.PlayerSyncScNotify.init(allocator);
    defer notify.deinit();
    notify.avatar_sync = protocol.AvatarSync.init(allocator);
    const roster = &notify.avatar_sync.?;
    try appendSnapshot(session, allocator, &roster.avatar_list, &roster.avatar_path_data_info_list);
    try session.send(CmdID.CmdPlayerSyncScNotify, notify);
}
