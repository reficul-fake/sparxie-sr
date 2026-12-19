const std = @import("std");
const protocol = @import("protocol");
const TestWire = protocol.client.video_version_key;
const Keys = @import("VideoVersionKeys.zig");
const C = @import("manager/config_mgr.zig");
const Session = @import("Session.zig");
const Packet = @import("Packet.zig");
const Kcp = @import("Kcp.zig");
const login_init = @import("services/login_init.zig");
const test_allocator = std.testing.allocator;

// Serialized independently with the formal KAHKFFDIHNN/LGHGDCFAHGM descriptor.
const expected = &.{ 0x72, 0x20, 0x30, 0xe8, 0xb0, 0xca, 0xed, 0xfc, 0x9d, 0xdf, 0xe1, 0x43, 0x40, 0xb0, 0x9b, 0xc7, 0xee, 0xe8, 0x98, 0x92, 0xba, 0x32, 0x68, 0xb2, 0xea, 0xa6, 0xe7, 0xd8, 0xd9, 0x9a, 0xcd, 0x68, 0x70, 0x65, 0x7a, 0x20, 0x30, 0xe8, 0xb0, 0xca, 0xed, 0xfc, 0x9d, 0xdf, 0xe1, 0x43, 0x40, 0xb0, 0x9b, 0xc7, 0xee, 0xe8, 0x98, 0x92, 0xba, 0x32, 0x68, 0xb2, 0xea, 0xa6, 0xe7, 0xd8, 0xd9, 0x9a, 0xcd, 0x68, 0x70, 0x01 };
const sample =
    \\{"format":"VideoVersionKeyConfig/4.5.51/v1","video_keys":[{"id":1,"parameter_6":4882883790389811304,"parameter_13":7537454357422912818,"parameter_8":3635610816814894512}],"loop_cg_keys":[{"id":101,"parameter_6":4882883790389811304,"parameter_13":7537454357422912818,"parameter_8":3635610816814894512}]}
;
fn output(_: *anyopaque, _: []const u8) void {}

test "VideoVersionKey formal descriptor and owned reply preserve all parameter fields" {
    var source = try Keys.parse(test_allocator, sample);
    defer source.deinit();
    var rsp = try source.makeReply(test_allocator);
    const encoded = try rsp.encode(test_allocator);
    defer test_allocator.free(encoded);
    try std.testing.expectEqualSlices(u8, expected, encoded);
    rsp.deinit();
    var again = try source.makeReply(test_allocator);
    defer again.deinit();
    try std.testing.expectEqual(@as(u32, 1), again.video_keys.items[0].id);
    try std.testing.expectEqual(@as(u32, 101), again.loop_cg_keys.items[0].id);
    var decoded = try TestWire.GetVideoVersionKeyScRsp.decode(expected, test_allocator);
    defer decoded.deinit();
    try std.testing.expectEqual(source.data.video_keys.items[0], decoded.video_keys.items[0]);
    try std.testing.expectEqual(source.data.loop_cg_keys.items[0], decoded.loop_cg_keys.items[0]);
}

test "VideoVersionKey actual resource dispatch replies repeatedly and heartbeat continues" {
    var keys = try Keys.load(test_allocator, "../resources/VideoVersionKeyConfig.json");
    defer keys.deinit();
    var cfg: C.GameConfigCache = undefined;
    cfg.video_version_keys = keys;
    var context: u8 = 0;
    var kcp = try Kcp.init(test_allocator, 1, 2, &context, output);
    defer kcp.deinit();
    var session = Session.init(std.net.Address.initIp4(.{ 127, 0, 0, 1 }, 0), &kcp, test_allocator, test_allocator, &cfg);
    defer session.deinit();
    var request = std.ArrayList(u8).init(test_allocator);
    defer request.deinit();
    for ([_]u16{ 9, 9, 44 }) |id| {
        const body: []const u8 = if (id == 44) &.{ 0x40, 0x7b } else &.{};
        const frame = try Packet.encode(id, &.{}, @constCast(body), test_allocator);
        defer test_allocator.free(frame);
        try request.appendSlice(frame);
    }
    try session.onMessage(request.items);
    var joined = std.ArrayList(u8).init(test_allocator);
    defer joined.deinit();
    var messages: usize = 0;
    // The populated reply spans multiple KCP fragments; inspect complete messages.
    for (kcp.snd_queue.items) |segment| {
        try joined.appendSlice(segment.data);
        if (segment.frg != 0) continue;
        var frame = (try Packet.parse(joined.items, test_allocator)).?;
        defer frame.packet.deinit();
        try std.testing.expectEqual(joined.items.len, frame.consumed);
        if (messages < 2) {
            try std.testing.expectEqual(@as(u16, 27), frame.packet.cmd_id);
            try std.testing.expect(frame.packet.body.len > 0);
            var reply = try frame.packet.getProto(TestWire.GetVideoVersionKeyScRsp, test_allocator);
            defer reply.deinit();
            try std.testing.expectEqualSlices(TestWire.VideoVersionKey, keys.data.video_keys.items, reply.video_keys.items);
            try std.testing.expectEqualSlices(TestWire.VideoVersionKey, keys.data.loop_cg_keys.items, reply.loop_cg_keys.items);
        } else {
            try std.testing.expectEqual(@as(u16, 62), frame.packet.cmd_id);
            var hb = try frame.packet.getProto(protocol.client.PlayerHeartBeatScRsp, test_allocator);
            defer hb.deinit();
            try std.testing.expectEqual(@as(u64, 123), hb.client_time_ms);
        }
        messages += 1;
        joined.clearRetainingCapacity();
    }
    try std.testing.expectEqual(@as(usize, 3), messages);
    try std.testing.expectEqual(@as(usize, 0), joined.items.len);
    cfg.video_version_keys = null;
    try std.testing.expectError(error.MissingVideoVersionKeyConfig, login_init.handle(&session, .CmdGetVideoVersionKeyCsReq));
}

