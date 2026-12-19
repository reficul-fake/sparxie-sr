// Same-version MissionModule request sources and SubMissionData consumers.
const std = @import("std");
const protobuf = @import("protobuf");
const fd = protobuf.fd;

pub const MissionStatus = @import("../generated/client.pb.zig").mission_status__MissionStatus;

pub const Mission = @import("../generated/client.pb.zig").mission_status__Mission;

pub const GetMissionStatusCsReq = @import("../generated/client.pb.zig").mission_status__GetMissionStatusCsReq;

pub const GetMissionStatusScRsp = @import("../generated/client.pb.zig").mission_status__GetMissionStatusScRsp;

pub fn reply(allocator: std.mem.Allocator, sub_ids: []const u32, completed_main_ids: []const u32) !GetMissionStatusScRsp {
    var result = GetMissionStatusScRsp.init(allocator);
    errdefer result.deinit();
    try result.sub_mission_status_list.ensureTotalCapacity(sub_ids.len);
    // Same-version SubMissionData copies status 2 into SubMissionState.Finish.
    for (sub_ids) |id| result.sub_mission_status_list.appendAssumeCapacity(.{
        .id = id,
        .status = @enumFromInt(2),
        .progress = 1,
    });
    try result.curversion_finished_main_mission_id_list.appendSlice(completed_main_ids);
    try result.finished_main_mission_id_list.appendSlice(completed_main_ids);
    return result;
}

// KHKJONMCECE/1225: login completion caches consumed before scene initialization.
// Story review IDs#2 and custom-data#11 remain omitted by the simulator policy.
pub const GetMissionDataScRsp = @import("../generated/client.pb.zig").mission_status__GetMissionDataScRsp;

pub fn dataReply(allocator: std.mem.Allocator, main_ids: []const u32, sub_ids: []const u32) !GetMissionDataScRsp {
    var result = GetMissionDataScRsp.init(allocator);
    errdefer result.deinit();
    try result.finished_main_mission_id_list.appendSlice(main_ids);
    try result.finished_sub_mission_id_list.appendSlice(sub_ids);
    return result;
}
