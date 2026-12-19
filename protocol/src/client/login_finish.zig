// Same-version LoginModule and EarlyAccessModule consumer projection.
const std = @import("std");
const protobuf = @import("protobuf");
const fd = protobuf.fd;

/// Value 3 is directly accepted by EarlyAccessContent.get_IsFinished.
pub const ContentPackageStatus = @import("../generated/client.pb.zig").login_finish__ContentPackageStatus;

pub const ContentPackageInfo = @import("../generated/client.pb.zig").login_finish__ContentPackageInfo;

pub const ContentPackageData = @import("../generated/client.pb.zig").login_finish__ContentPackageData;

pub const ContentPackageGetDataScRsp = @import("../generated/client.pb.zig").login_finish__ContentPackageGetDataScRsp;

pub const ContentPackageSyncDataScNotify = @import("../generated/client.pb.zig").login_finish__ContentPackageSyncDataScNotify;

pub const PlayerLoginFinishCsReq = @import("../generated/client.pb.zig").login_finish__PlayerLoginFinishCsReq;

pub const PlayerLoginFinishScRsp = @import("../generated/client.pb.zig").login_finish__PlayerLoginFinishScRsp;

/// Own the list while preserving the caller's simulator package policy.
pub fn finishedData(allocator: std.mem.Allocator, ids: []const u32, current_id: u32) !ContentPackageData {
    var result = ContentPackageData.init(allocator);
    errdefer result.deinit();
    result.cur_content_id = current_id;
    try result.content_package_list.ensureTotalCapacity(ids.len);
    for (ids) |id| result.content_package_list.appendAssumeCapacity(.{ .content_id = id, .status = .Finished });
    return result;
}

pub fn query(allocator: std.mem.Allocator, ids: []const u32, current_id: u32) !ContentPackageGetDataScRsp {
    return .{ .data = try finishedData(allocator, ids, current_id) };
}

pub fn notify(allocator: std.mem.Allocator, ids: []const u32, current_id: u32) !ContentPackageSyncDataScNotify {
    return .{ .data = try finishedData(allocator, ids, current_id) };
}
