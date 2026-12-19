// Same-version NetworkManager heartbeat consumer projection.
const std = @import("std");
const protobuf = @import("protobuf");
const fd = protobuf.fd;
const ManagedString = protobuf.ManagedString;

// The two string meanings are unresolved; preserve same-version raw names.
pub const HeartBeatScData = @import("../generated/client.pb.zig").heartbeat__HeartBeatScData;

pub const PlayerHeartBeatCsReq = @import("../generated/client.pb.zig").heartbeat__PlayerHeartBeatCsReq;

pub const ClientDownloadData = @import("../generated/client.pb.zig").heartbeat__ClientDownloadData;

// NPGNDMDNPEM /70; current standalone download notification.
pub const ClientDownloadDataScNotify = @import("../generated/client.pb.zig").heartbeat__ClientDownloadDataScNotify;

pub const PlayerHeartBeatScRsp = @import("../generated/client.pb.zig").heartbeat__PlayerHeartBeatScRsp;

/// The reply owns its bytes until the sender calls deinit, including send errors.
pub fn reply(allocator: std.mem.Allocator, client_ms: u64, server_ms: u64, download_ms: i64, version: u32, bytes: []const u8) !PlayerHeartBeatScRsp {
    return .{
        .client_time_ms = client_ms,
        .server_time_ms = server_ms,
        .download_data = .{
            .version = version,
            .time = download_ms,
            .data = try protobuf.ManagedString.copy(bytes, allocator),
        },
    };
}
