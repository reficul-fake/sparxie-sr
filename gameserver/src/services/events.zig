const std = @import("std");
const protocol = @import("protocol");
const Session = @import("../Session.zig");
const Packet = @import("../Packet.zig");

const Allocator = std.mem.Allocator;
const CmdID = protocol.CmdID;

pub fn onGetActivity(session: *Session, packet: *const Packet, allocator: Allocator) !void {
    const wire = protocol.client.activity_schedule;
    const req = try packet.getProto(wire.GetActivityScheduleConfigCsReq, allocator);
    defer req.deinit();
    var rsp = wire.GetActivityScheduleConfigScRsp.init(allocator);
    defer rsp.deinit();
    if (!session.game_config_cache.game_config.activity_schedule_enabled) {
        try session.send(.CmdGetActivityScheduleConfigScRsp, rsp);
        return;
    }
    const schedules = @import("../ActivitySchedule.zig");
    const config = &session.game_config_cache.game_config;
    if (config.activity_schedules) |selected| {
        for (selected) |selection| {
            const activity = schedules.find(&session.game_config_cache.activity_config, selection.activity_id) orelse return error.UnknownActivitySchedule;
            if (config.activity_schedule_id_range) |range| {
                if (activity.activity_id < range.min or activity.activity_id > range.max) continue;
            }
            try schedules.append(&rsp, activity, selection);
        }
        std.log.scoped(.activity_schedule).info("replying with {d} rows from {d} configured activities", .{ rsp.schedule_data.items.len, selected.len });
    } else {
        for (session.game_config_cache.activity_config.activity_config.items) |*activity| {
            // Preserve the legacy PunkLord exclusion only in automatic mode.
            // An explicit activity_schedules entry can select30002.
            if (activity.panel_id == 30002) continue;
            if (config.activity_schedule_id_range) |range| {
                if (activity.activity_id < range.min or activity.activity_id > range.max) continue;
            }
            try schedules.append(&rsp, activity, .{ .activity_id = activity.activity_id });
        }
    }
    if (session.game_config_cache.game_config.activity_schedule_id_range) |range| {
        std.log.scoped(.activity_schedule).info("replying with {d} rows, ActivityID range {d}..{d}", .{ rsp.schedule_data.items.len, range.min, range.max });
    }
    try session.send(.CmdGetActivityScheduleConfigScRsp, rsp);
}

// Mark activity opening/unlock announcements as seen, plus the configured
// GridFight division and weekly reminder. Actual unlock/reward state is separate.
pub fn onGetAllServerPrefsData(session: *Session, _: *const Packet, allocator: Allocator) !void {
    const config = session.game_config_cache.grid_fight_config orelse return error.MissingGridFightConfig;
    const wire = protocol.client.post_login;
    var rsp = wire.GetAllServerPrefsDataScRsp.init(allocator);
    defer rsp.deinit();
    // Native bool serialization writes exactly one byte (true = 01).
    const seen_flags = [_]u32{
        124, // RogueTournIsDivisionAreaUnlockAnimPlayed
        3403, // FateActivityOpeningToastSeen
        3801, // ChimeraDuelGameShopRarityUnlockHintSeen
        3803, // ChimeraDuelGameMasterUnlockHintSeen
        3804, // ChimeraDuelGameRandomUnlockHintSeen
        3806, // ChimeraDuelGameShopRefreshUnlockHintSeen
        4405, // FateRinActivityOpeningToastSeen
        4409, // TeamTowersHiddenLevelUnlockedAnimSeen
        4410, // TeamTowersEndlessStageUnlockAnimSeen
    };
    for (seen_flags) |id| {
        try rsp.server_prefs_list.append(.{
            .server_prefs_id = id,
            .data = .{ .Const = "\x01" },
        });
    }
    // UInt32 preferences use unsigned LEB128 (division 10950 = c655).
    // ActivityStartHintModule's category gate handles all hint IDs; its scalar
    // LastSeenActivityStartHintID preference cannot represent all seen hints.
    const values = [_]struct { id: u32, value: u32 }{
        .{ .id = 3710, .value = config.season_id },
        .{ .id = 3716, .value = config.division_id },
        .{ .id = 3717, .value = config.division_id },
        .{ .id = 4211, .value = @intCast(@import("login_init.zig").cycleScoreData().begin_time) },
    };
    var encoded: [values.len][5]u8 = undefined;
    for (values, 0..) |value, i| {
        var stream = std.io.fixedBufferStream(&encoded[i]);
        try std.leb.writeUleb128(stream.writer(), value.value);
        try rsp.server_prefs_list.append(.{
            .server_prefs_id = value.id,
            .data = .{ .Const = stream.getWritten() },
        });
    }
    try session.send(.CmdGetAllServerPrefsDataScRsp, rsp);
}

pub fn onUpdateServerPrefsData(session: *Session, packet: *const Packet, allocator: Allocator) !void {
    var req = try packet.getProto(protocol.client.post_login.UpdateServerPrefsDataCsReq, allocator);
    defer req.deinit();
    const prefs = req.server_prefs orelse return error.UnadaptedRequest;
    try session.send(CmdID.CmdUpdateServerPrefsDataScRsp, protocol.client.post_login.UpdateServerPrefsDataScRsp{
        .retcode = 0,
        .server_prefs_id = prefs.server_prefs_id,
    });
}

// Echo the client's complete native value layout; local TextJoin storage is unchanged.
pub fn onTextJoinBatchSave(session: *Session, packet: *const Packet, allocator: Allocator) !void {
    var req = try packet.getProto(protocol.client.post_login.TextJoinBatchSaveCsReq, allocator);
    defer req.deinit();
    try session.send(.CmdTextJoinBatchSaveScRsp, protocol.client.post_login.TextJoinBatchSaveScRsp{
        .values = req.values,
    });
}

pub fn onGetShopList(session: *Session, packet: *const Packet, allocator: Allocator) !void {
    var req = try packet.getProto(protocol.client.post_login.GetShopListCsReq, allocator);
    defer req.deinit();
    try session.send(.CmdGetShopListScRsp, protocol.client.post_login.GetShopListScRsp{
        .shop_type = req.shop_type,
    });
}
