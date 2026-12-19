// Same-version named senders and native response consumers; policy matches the existing server.
const std = @import("std");
const protobuf = @import("protobuf");
const scene = @import("scene.zig");
const fd = protobuf.fd;

// MKCBFFIOBAB, built by NetworkManager.CNLGBNMPJFD (0xD911A40).
// RequestGroupStateChange matches all four scalars before completing its task.
pub const GroupStateInfo = @import("../generated/client.pb.zig").scene_requests__GroupStateInfo;

// MJFFBOKIDND/1466 -> JOGKBLIDLOC/1486; native wait-table pair.
pub const GroupStateChangeCsReq = @import("../generated/client.pb.zig").scene_requests__GroupStateChangeCsReq;
pub const GroupStateChangeScRsp = @import("../generated/client.pb.zig").scene_requests__GroupStateChangeScRsp;

pub const EntityMotion = @import("../generated/client.pb.zig").scene_requests__EntityMotion;

pub const SceneEntityMoveCsReq = @import("../generated/client.pb.zig").scene_requests__SceneEntityMoveCsReq;

pub const SceneEntityMoveScRsp = @import("../generated/client.pb.zig").scene_requests__SceneEntityMoveScRsp;

// Sender1481 is confirmed; response identity and argument semantics remain unconfirmed.
pub const EnterSectionCsReq = @import("../generated/client.pb.zig").scene_requests__EnterSectionCsReq;

pub const GetFirstTalkByPerformanceNpcCsReq = @import("../generated/client.pb.zig").scene_requests__GetFirstTalkByPerformanceNpcCsReq;

pub const NpcMeetByPerformanceStatus = @import("../generated/client.pb.zig").scene_requests__NpcMeetByPerformanceStatus;

pub const GetFirstTalkByPerformanceNpcScRsp = @import("../generated/client.pb.zig").scene_requests__GetFirstTalkByPerformanceNpcScRsp;

pub fn performanceReply(a: std.mem.Allocator, ids: []const u32) !GetFirstTalkByPerformanceNpcScRsp {
    var rsp = GetFirstTalkByPerformanceNpcScRsp.init(a);
    errdefer rsp.deinit();
    try rsp.npc_meet_status_list.ensureTotalCapacity(ids.len);
    for (ids) |id| rsp.npc_meet_status_list.appendAssumeCapacity(.{ .performance_id = id, .is_meet = true });
    return rsp;
}

// Client-to-server notification: accept the reported version, with no invented response.
pub const SceneUpdatePositionVersionNotify = @import("../generated/client.pb.zig").scene_requests__SceneUpdatePositionVersionNotify;

pub const SetClientPausedCsReq = @import("../generated/client.pb.zig").scene_requests__SetClientPausedCsReq;
pub const SetClientPausedScRsp = @import("../generated/client.pb.zig").scene_requests__SetClientPausedScRsp;

pub const GetMazeInfoCsReq = @import("../generated/client.pb.zig").scene_requests__GetMazeInfoCsReq;
pub const MazePropState = @import("../generated/client.pb.zig").scene_requests__MazePropState;
pub const MazeGroup = @import("../generated/client.pb.zig").scene_requests__MazeGroup;
pub const SceneMapInfo = @import("../generated/client.pb.zig").scene_requests__SceneMapInfo;
pub const GetSceneMapInfoScRsp = @import("../generated/client.pb.zig").scene_requests__GetSceneMapInfoScRsp;

pub fn mapReply(a: std.mem.Allocator, identifiers: []const @import("root.zig").SceneIdentifier, scenes: anytype) !GetSceneMapInfoScRsp {
    var rsp = GetSceneMapInfoScRsp.init(a);
    errdefer rsp.deinit();
    for (identifiers) |identity| {
        var row = SceneMapInfo.init(a);
        errdefer row.deinit();
        row.floor_id = identity.floor_id;
        row.entry_id = identity.floor_id;
        row.cur_map_entry_id = identity.floor_id;
        row.scene_identifier = identity;
        // Preserve the existing simulator's resource selection and reveal policy.
        for (scenes) |config| {
            if (config.planeID != identity.floor_id / 1000) continue;
            const ranges = [_][2]u32{ .{ 0, 101 }, .{ 10000, 10051 }, .{ 20000, 20001 }, .{ 30000, 30020 } };
            if (row.lighten_section_list.items.len == 0) {
                for (ranges) |range| for (range[0]..range[1]) |i| try row.lighten_section_list.append(@intCast(i));
            }
            for (config.teleports.items) |tp| {
                if (std.mem.indexOfScalar(u32, row.unlock_teleport_list.items, tp.teleportId) == null) try row.unlock_teleport_list.append(tp.teleportId);
            }
            for (config.props.items) |prop| {
                var prop_seen = false;
                for (row.maze_prop_list.items) |existing| {
                    if (existing.group_id == prop.groupId and existing.config_id == prop.instId) {
                        prop_seen = true;
                        break;
                    }
                }
                if (!prop_seen) try row.maze_prop_list.append(.{ .group_id = prop.groupId, .config_id = prop.instId, .state = prop.propState });
                var group_seen = false;
                for (row.maze_group_list.items) |group| {
                    if (group.group_id == prop.groupId) {
                        group_seen = true;
                        break;
                    }
                }
                if (!group_seen) try row.maze_group_list.append(.{ .group_id = prop.groupId });
            }
        }
        try rsp.scene_map_info.append(row);
    }
    return rsp;
}

pub const GetUnlockTeleportCsReq = @import("../generated/client.pb.zig").scene_requests__GetUnlockTeleportCsReq;
pub const GetUnlockTeleportScRsp = @import("../generated/client.pb.zig").scene_requests__GetUnlockTeleportScRsp;
pub fn unlockReply(a: std.mem.Allocator, scenes: anytype) !GetUnlockTeleportScRsp {
    var rsp = GetUnlockTeleportScRsp.init(a);
    errdefer rsp.deinit();
    // Keep the simulator's all-unlocked policy, independent of the queried entry subset.
    for (scenes) |config| for (config.teleports.items) |tp| {
        if (std.mem.indexOfScalar(u32, rsp.unlocked_teleport_list.items, tp.teleportId) == null)
            try rsp.unlocked_teleport_list.append(tp.teleportId);
    };
    return rsp;
}
pub const SceneEntityTeleportCsReq = @import("../generated/client.pb.zig").scene_requests__SceneEntityTeleportCsReq;
pub const SceneEntityTeleportScRsp = @import("../generated/client.pb.zig").scene_requests__SceneEntityTeleportScRsp;
pub const UpdateTrackMainMissionCsReq = @import("../generated/client.pb.zig").scene_requests__UpdateTrackMainMissionCsReq;
