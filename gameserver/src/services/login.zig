const std = @import("std");
const protocol = @import("protocol");
const Session = @import("../Session.zig");
const Packet = @import("../Packet.zig");

const Allocator = std.mem.Allocator;
const ArrayList = std.ArrayList;
const CmdID = protocol.CmdID;

const content = [_]u32{
    200001, 200002, 200003, 200004, 200005, 200006, 200007, 200008,
    150017, 150015, 150021, 150018, 130011, 130012, 130013, 150025,
    140006, 150026, 130014, 150034, 150029, 150035, 150041, 150039,
    150045, 150057, 150042, 150067, 150064, 150063, 150024, 171002,
    150068, 150070, 150071, 150073, 150074, 150075,
};

pub fn onPlayerGetToken(session: *Session, _: *const Packet, allocator: Allocator) !void {
    var rsp = protocol.client.PlayerGetTokenScRsp.init(allocator);

    rsp.retcode = 0;
    rsp.uid = 1;

    try session.send(CmdID.CmdPlayerGetTokenScRsp, rsp);
}

pub fn onPlayerLogin(session: *Session, packet: *const Packet, allocator: Allocator) !void {
    const req = try packet.getProto(protocol.client.PlayerLoginCsReq, allocator);
    defer req.deinit();

    var basic_info = protocol.client.PlayerBasicInfo.init(allocator);
    basic_info.stamina = 300;
    basic_info.level = 70;
    basic_info.nickname = .{ .Const = "ReversedRooms" };
    basic_info.world_level = session.world_level;
    basic_info.mcoin = 99999990;
    basic_info.hcoin = 99999990; //Jade
    basic_info.scoin = 99999990; //Money

    var rsp = protocol.client.PlayerLoginScRsp.init(allocator);
    rsp.retcode = 0;
    rsp.login_random = req.login_random;
    rsp.stamina = 300;
    rsp.basic_info = basic_info;
    rsp.server_timestamp_ms = @intCast(std.time.milliTimestamp());

    try session.send(CmdID.CmdPlayerLoginScRsp, rsp);
}

pub fn onPlayerLoginFinish(session: *Session, _: *const Packet, allocator: Allocator) !void {
    var notify = try protocol.client.login_finish.notify(allocator, &content, 0);
    defer notify.deinit();
    try session.send(CmdID.CmdContentPackageSyncDataScNotify, notify);
    try session.send(CmdID.CmdPlayerLoginFinishScRsp, protocol.client.PlayerLoginFinishScRsp{});
}

pub fn onContentPackageGetData(session: *Session, _: *const Packet, allocator: Allocator) !void {
    var rsp = try protocol.client.login_finish.query(allocator, &content, 0);
    defer rsp.deinit();
    try session.send(CmdID.CmdContentPackageGetDataScRsp, rsp);
}

pub fn onSetClientPaused(session: *Session, packet: *const Packet, allocator: Allocator) !void {
    const req = try packet.getProto(protocol.client.scene_requests.SetClientPausedCsReq, allocator);
    defer req.deinit();

    try session.send(CmdID.CmdSetClientPausedScRsp, protocol.client.scene_requests.SetClientPausedScRsp{
        .retcode = 0,
        .paused = req.paused,
    });
}

pub fn onGetArchiveData(session: *Session, _: *const Packet, allocator: Allocator) !void {
    var rsp = protocol.client.GetArchiveDataScRsp{
        .archive_data = try protocol.client.queries.archiveData(allocator, &.{1510}, &.{23000}),
    };
    defer rsp.deinit();
    try session.send(CmdID.CmdGetArchiveDataScRsp, rsp);
}
pub fn onGetUpdatedArchiveData(session: *Session, _: *const Packet, allocator: Allocator) !void {
    var rsp = protocol.client.GetUpdatedArchiveDataScRsp{
        .archive_data = try protocol.client.queries.archiveData(allocator, &.{1510}, &.{23000}),
    };
    defer rsp.deinit();
    try session.send(CmdID.CmdGetUpdatedArchiveDataScRsp, rsp);
}

// Same-version wire5 is an empty logout request with no ScRsp role.
// Transport session disposal remains owned by the existing network lifecycle.
pub fn onPlayerLogout(session: *Session, _: *const Packet, _: Allocator) !void {
    try session.saveSceneSpawn();
}
