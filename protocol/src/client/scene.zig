// Complete generated scene messages. Static prop IDs come from client level configuration.
// Business builders populate known scene state; all formal fields remain available.
// Native MapDef derives game mode from client plane/floor config; no outer mode tag is invented.
const std = @import("std");
const protobuf = @import("protobuf");
const identity = @import("root.zig");
const lineup = @import("lineup.zig");
const fd = protobuf.fd;
const ManagedString = protobuf.ManagedString;
pub const Vector = @import("../generated/client.pb.zig").compat__Vector__Vector;

pub const MotionInfo = @import("../generated/client.pb.zig").scene__MotionInfo;

pub const SceneActorInfo = @import("../generated/client.pb.zig").scene__SceneActorInfo;

pub const ScenePropInfo = @import("../generated/client.pb.zig").scene__ScenePropInfo;

pub const SceneNpcMonsterInfo = @import("../generated/client.pb.zig").scene__SceneNpcMonsterInfo;

pub const SceneEntityInfo = @import("../generated/client.pb.zig").scene__SceneEntityInfo;

pub const SceneEntityGroupInfo = @import("../generated/client.pb.zig").scene__SceneEntityGroupInfo;

pub const CustomSaveData = @import("../generated/client.pb.zig").scene__CustomSaveData;

pub const SceneInfo = @import("../generated/client.pb.zig").scene__SceneInfo;

pub const GetCurSceneInfoScRsp = @import("../generated/client.pb.zig").scene__GetCurSceneInfoScRsp;

pub const EnterSceneByServerScNotify = @import("../generated/client.pb.zig").scene__EnterSceneByServerScNotify;

/// Owns all copied groups, map keys and custom-save strings. Source aliases remain borrowed.
pub fn query(allocator: std.mem.Allocator, source: SceneInfo) !GetCurSceneInfoScRsp {
    return .{ .scene = try source.dupe(allocator) };
}

pub fn notify(allocator: std.mem.Allocator, source: SceneInfo, source_lineup: lineup.LineupInfo) !EnterSceneByServerScNotify {
    var result = EnterSceneByServerScNotify.init(allocator);
    errdefer result.deinit();
    result.scene = try source.dupe(allocator);
    result.lineup = try source_lineup.dupe(allocator);
    return result;
}

// Scene module handler570863 reads entry, motion and position version only.
// Raw AMOPIFLCGOO#8 is unconsumed on this local player relocation path.
pub const SceneEntityMoveScNotify = @import("../generated/client.pb.zig").scene__SceneEntityMoveScNotify;

pub const GetCurSceneInfoCsReq = @import("../generated/client.pb.zig").scene__GetCurSceneInfoCsReq;
