const std = @import("std");
const protocol = @import("protocol");
const Packet = @import("Packet.zig");
const Session = @import("Session.zig");
const Kcp = @import("Kcp.zig");
const test_allocator = std.testing.allocator;
fn output(ctx: *anyopaque, _: []const u8) void {
    const called: *bool = @ptrCast(@alignCast(ctx));
    called.* = true;
}
fn makeSession(kcp: *Kcp) Session {
    var s: Session = undefined;
    s.address = std.net.Address.initIp4(.{ 127, 0, 0, 1 }, 0);
    s.kcp = kcp;
    s.allocator = test_allocator;
    return s;
}
fn append(message: *std.ArrayList(u8), wire: u16, body: []const u8) !void {
    const frame = try Packet.encode(wire, &.{}, @constCast(body), test_allocator);
    defer test_allocator.free(frame);
    try message.appendSlice(frame);
}
const text_input: []const u8 = &.{ 0x0a, 0x02, 0xd0, 0x0f, 0x32, 0xe6, 0x01, 0x08, 0x01, 0x12, 0xe1, 0x01, 0xba, 0x06, 0xdd, 0x01, 0xe5, 0x90, 0x8d, 0xe5, 0xad, 0x97, 0xf0, 0x9f, 0x99, 0x82, 0x20, 0x68, 0x65, 0x6c, 0x6c, 0x6f, 0x20, 0x68, 0x65, 0x6c, 0x6c, 0x6f, 0x20, 0x68, 0x65, 0x6c, 0x6c, 0x6f, 0x20, 0x68, 0x65, 0x6c, 0x6c, 0x6f, 0x20, 0x68, 0x65, 0x6c, 0x6c, 0x6f, 0x20, 0x68, 0x65, 0x6c, 0x6c, 0x6f, 0x20, 0x68, 0x65, 0x6c, 0x6c, 0x6f, 0x20, 0x68, 0x65, 0x6c, 0x6c, 0x6f, 0x20, 0x68, 0x65, 0x6c, 0x6c, 0x6f, 0x20, 0x68, 0x65, 0x6c, 0x6c, 0x6f, 0x20, 0x68, 0x65, 0x6c, 0x6c, 0x6f, 0x20, 0x68, 0x65, 0x6c, 0x6c, 0x6f, 0x20, 0x68, 0x65, 0x6c, 0x6c, 0x6f, 0x20, 0x68, 0x65, 0x6c, 0x6c, 0x6f, 0x20, 0x68, 0x65, 0x6c, 0x6c, 0x6f, 0x20, 0x68, 0x65, 0x6c, 0x6c, 0x6f, 0x20, 0x68, 0x65, 0x6c, 0x6c, 0x6f, 0x20, 0x68, 0x65, 0x6c, 0x6c, 0x6f, 0x20, 0x68, 0x65, 0x6c, 0x6c, 0x6f, 0x20, 0x68, 0x65, 0x6c, 0x6c, 0x6f, 0x20, 0x68, 0x65, 0x6c, 0x6c, 0x6f, 0x20, 0x68, 0x65, 0x6c, 0x6c, 0x6f, 0x20, 0x68, 0x65, 0x6c, 0x6c, 0x6f, 0x20, 0x68, 0x65, 0x6c, 0x6c, 0x6f, 0x20, 0x68, 0x65, 0x6c, 0x6c, 0x6f, 0x20, 0x68, 0x65, 0x6c, 0x6c, 0x6f, 0x20, 0x68, 0x65, 0x6c, 0x6c, 0x6f, 0x20, 0x68, 0x65, 0x6c, 0x6c, 0x6f, 0x20, 0x68, 0x65, 0x6c, 0x6c, 0x6f, 0x20, 0x68, 0x65, 0x6c, 0x6c, 0x6f, 0x20, 0x68, 0x65, 0x6c, 0x6c, 0x6f, 0x20, 0x68, 0x65, 0x6c, 0x6c, 0x6f, 0x20, 0x68, 0x65, 0x6c, 0x6c, 0x6f, 0x20, 0x68, 0x65, 0x6c, 0x6c, 0x6f, 0x20, 0x68, 0x65, 0x6c, 0x6c, 0x6f, 0x20, 0x60, 0x01 };
const text_output: []const u8 = &.{ 0x42, 0xf0, 0x01, 0x4a, 0xe6, 0x01, 0x08, 0x01, 0x12, 0xe1, 0x01, 0xba, 0x06, 0xdd, 0x01, 0xe5, 0x90, 0x8d, 0xe5, 0xad, 0x97, 0xf0, 0x9f, 0x99, 0x82, 0x20, 0x68, 0x65, 0x6c, 0x6c, 0x6f, 0x20, 0x68, 0x65, 0x6c, 0x6c, 0x6f, 0x20, 0x68, 0x65, 0x6c, 0x6c, 0x6f, 0x20, 0x68, 0x65, 0x6c, 0x6c, 0x6f, 0x20, 0x68, 0x65, 0x6c, 0x6c, 0x6f, 0x20, 0x68, 0x65, 0x6c, 0x6c, 0x6f, 0x20, 0x68, 0x65, 0x6c, 0x6c, 0x6f, 0x20, 0x68, 0x65, 0x6c, 0x6c, 0x6f, 0x20, 0x68, 0x65, 0x6c, 0x6c, 0x6f, 0x20, 0x68, 0x65, 0x6c, 0x6c, 0x6f, 0x20, 0x68, 0x65, 0x6c, 0x6c, 0x6f, 0x20, 0x68, 0x65, 0x6c, 0x6c, 0x6f, 0x20, 0x68, 0x65, 0x6c, 0x6c, 0x6f, 0x20, 0x68, 0x65, 0x6c, 0x6c, 0x6f, 0x20, 0x68, 0x65, 0x6c, 0x6c, 0x6f, 0x20, 0x68, 0x65, 0x6c, 0x6c, 0x6f, 0x20, 0x68, 0x65, 0x6c, 0x6c, 0x6f, 0x20, 0x68, 0x65, 0x6c, 0x6c, 0x6f, 0x20, 0x68, 0x65, 0x6c, 0x6c, 0x6f, 0x20, 0x68, 0x65, 0x6c, 0x6c, 0x6f, 0x20, 0x68, 0x65, 0x6c, 0x6c, 0x6f, 0x20, 0x68, 0x65, 0x6c, 0x6c, 0x6f, 0x20, 0x68, 0x65, 0x6c, 0x6c, 0x6f, 0x20, 0x68, 0x65, 0x6c, 0x6c, 0x6f, 0x20, 0x68, 0x65, 0x6c, 0x6c, 0x6f, 0x20, 0x68, 0x65, 0x6c, 0x6c, 0x6f, 0x20, 0x68, 0x65, 0x6c, 0x6c, 0x6f, 0x20, 0x68, 0x65, 0x6c, 0x6c, 0x6f, 0x20, 0x68, 0x65, 0x6c, 0x6c, 0x6f, 0x20, 0x68, 0x65, 0x6c, 0x6c, 0x6f, 0x20, 0x68, 0x65, 0x6c, 0x6c, 0x6f, 0x20, 0x68, 0x65, 0x6c, 0x6c, 0x6f, 0x20, 0x68, 0x65, 0x6c, 0x6c, 0x6f, 0x20, 0x68, 0x65, 0x6c, 0x6c, 0x6f, 0x20, 0x68, 0x65, 0x6c, 0x6c, 0x6f, 0x20, 0x52, 0x05, 0x08, 0x01, 0x10, 0xd0, 0x0f, 0x48, 0x01, 0x78, 0x01 };
const unknown_input: []const u8 = &.{ 0x0a, 0x02, 0xd0, 0x0f, 0x32, 0x17, 0x08, 0x01, 0x12, 0x13, 0xba, 0x06, 0x10, 0x2f, 0x6d, 0x69, 0x73, 0x73, 0x69, 0x6e, 0x67, 0x5f, 0x63, 0x6f, 0x6d, 0x6d, 0x61, 0x6e, 0x64, 0x60, 0x01 };
const unknown_output: []const u8 = &.{ 0x42, 0x1f, 0x4a, 0x16, 0x08, 0x01, 0x12, 0x12, 0xba, 0x06, 0x0f, 0x49, 0x6e, 0x76, 0x61, 0x6c, 0x69, 0x64, 0x20, 0x63, 0x6f, 0x6d, 0x6d, 0x61, 0x6e, 0x64, 0x52, 0x05, 0x08, 0x01, 0x10, 0xd0, 0x0f, 0x48, 0x01, 0x78, 0x01 };
test "ExistingBusinessChat long Unicode text and command reach actual Session and notify" {
    var called = false;
    var kcp = try Kcp.init(test_allocator, 1, 2, &called, output);
    defer kcp.deinit();
    var s = makeSession(&kcp);
    var message = std.ArrayList(u8).init(test_allocator);
    defer message.deinit();
    try append(&message, 3934, text_input);
    try append(&message, 3934, unknown_input);
    try append(&message, 3934, &.{});
    try s.onMessage(message.items);
    try std.testing.expectEqual(@as(usize, 5), kcp.snd_queue.items.len);
    const expected_ids = [_]u16{ 3905, 3925, 3905, 3925, 3925 };
    const expected_bodies = [_][]const u8{ text_output, &.{}, unknown_output, &.{}, &.{} };
    for (expected_ids, expected_bodies, kcp.snd_queue.items) |id, body, q| {
        var p = (try Packet.parse(q.data, test_allocator)).?;
        defer p.packet.deinit();
        try std.testing.expectEqual(id, p.packet.cmd_id);
        try std.testing.expectEqualSlices(u8, body, p.packet.body);
    }
}
test "ExistingBusinessChat malformed text and unsupported branch do not queue success" {
    var arena = std.heap.ArenaAllocator.init(test_allocator);
    defer arena.deinit();
    var called = false;
    var kcp = try Kcp.init(test_allocator, 1, 2, &called, output);
    defer kcp.deinit();
    var s = makeSession(&kcp);
    const packet = Packet{ .allocator = test_allocator, .cmd_id = 3934, .head = @constCast(@as([]const u8, &.{})), .body = @constCast(text_input[0 .. text_input.len - 3]) };
    if (@import("services/chat.zig").onSendMsg(&s, &packet, arena.allocator())) |_| return error.TruncatedTextAccepted else |_| {}
    try std.testing.expectEqual(@as(usize, 0), kcp.snd_queue.items.len);
}

test "ExistingBusinessPhoneCase actual Session echoes native current case tag11" {
    var called = false;
    var kcp = try Kcp.init(test_allocator, 1, 2, &called, output);
    defer kcp.deinit();
    var s = makeSession(&kcp);
    var message = std.ArrayList(u8).init(test_allocator);
    defer message.deinit();
    try append(&message, 5183, &.{ 0x20, 0xb1, 0xc0, 0x0f });
    try s.onMessage(message.items);
    try std.testing.expectEqual(@as(usize, 1), kcp.snd_queue.items.len);
    var p = (try Packet.parse(kcp.snd_queue.items[0].data, test_allocator)).?;
    defer p.packet.deinit();
    try std.testing.expectEqual(@as(u16, 5115), p.packet.cmd_id);
    try std.testing.expectEqualSlices(u8, &.{ 0x58, 0xb1, 0xc0, 0x0f }, p.packet.body);
}
test "ExistingBusinessAiPam restored handler returns existing populated text history" {
    var called = false;
    var kcp = try Kcp.init(test_allocator, 1, 2, &called, output);
    defer kcp.deinit();
    var s = makeSession(&kcp);
    var message = std.ArrayList(u8).init(test_allocator);
    defer message.deinit();
    try append(&message, 9531, &.{});
    try s.onMessage(message.items);
    try std.testing.expectEqual(@as(usize, 1), kcp.snd_queue.items.len);
    var p = (try Packet.parse(kcp.snd_queue.items[0].data, test_allocator)).?;
    defer p.packet.deinit();
    try std.testing.expectEqual(@as(u16, 9529), p.packet.cmd_id);
    var rsp = try protocol.client.business_chat.GetAiPamChatHistoryScRsp.decode(p.packet.body, test_allocator);
    defer rsp.deinit();
    try std.testing.expectEqual(@as(u32, 1), rsp.target_side);
    try std.testing.expectEqual(@as(usize, 1), rsp.JPCMGNGNONJ.items.len);
    const msg = rsp.JPCMGNGNONJ.items[0];
    try std.testing.expectEqual(@as(u32, 2000), msg.CKHPFFENOBE.?.role_id);
    try std.testing.expectEqual(@as(usize, 1), msg.message_datas.items.len);
    try std.testing.expect(msg.message_datas.items[0].chat_data.?.extend_type.?.message_text.getSlice().len > 0);
}
const enum_fixtures = [_]struct { input: []const u8, expected: []const u8 }{
    .{ .input = &.{}, .expected = &.{} },
    .{ .input = &.{ 0x48, 0x03 }, .expected = &.{ 0x28, 0x03 } },
    .{ .input = &.{ 0x48, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0x01 }, .expected = &.{ 0x28, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0x01 } },
    .{ .input = &.{ 0x48, 0xff, 0xff, 0xff, 0xff, 0x07 }, .expected = &.{ 0x28, 0xff, 0xff, 0xff, 0xff, 0x07 } },
};
test "ExistingBusinessBigDataAll signed and unknown enums reach actual Session" {
    var called = false;
    var kcp = try Kcp.init(test_allocator, 1, 2, &called, output);
    defer kcp.deinit();
    var s = makeSession(&kcp);
    var message = std.ArrayList(u8).init(test_allocator);
    defer message.deinit();
    for (enum_fixtures) |f| try append(&message, 2426, f.input);
    try s.onMessage(message.items);
    try std.testing.expectEqual(enum_fixtures.len, kcp.snd_queue.items.len);
    for (enum_fixtures, kcp.snd_queue.items) |f, q| {
        var p = (try Packet.parse(q.data, test_allocator)).?;
        defer p.packet.deinit();
        try std.testing.expectEqual(@as(u16, 2404), p.packet.cmd_id);
        try std.testing.expectEqualSlices(u8, f.expected, p.packet.body);
    }
}

const TestWire = protocol.client.heartbeat;
const Windy = @import("commands/windy.zig");

const Cache = @import("manager/config_mgr.zig").GameConfigCache;

fn unusedOutput(_: *anyopaque, _: []const u8) void {
    @panic("unexpected KCP flush");
}

test "Windy current notification matches independent wire70 field6 fixture" {
    const a = std.testing.allocator;
    // Formal 4.5.51 descriptor: notify.child#6, version1/time2/bytes3.
    const fixture = [_]u8{ 0x32, 0x0a, 0x08, 0x51, 0x10, 0x01, 0x1a, 0x04, 0x00, 0x4c, 0x75, 0x61 };
    var notify = try TestWire.ClientDownloadDataScNotify.decode(&fixture, a);
    defer notify.deinit();
    try std.testing.expectEqual(@as(u16, 70), try protocol.client.commands.toWire(.CmdClientDownloadDataScNotify));
    try std.testing.expectEqual(@as(u32, 81), notify.download_data.?.version);
    try std.testing.expectEqual(@as(i64, 1), notify.download_data.?.time);
    try std.testing.expectEqualSlices(u8, &.{ 0, 'L', 'u', 'a' }, notify.download_data.?.data.getSlice());
    const encoded = try notify.encode(a);
    defer a.free(encoded);
    try std.testing.expectEqualSlices(u8, &fixture, encoded);
}

test "Windy reads the current file and sends unchanged bytes through Session KCP" {
    const a = std.testing.allocator;
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    var file = try tmp.dir.createFile("script.lua", .{});
    const bytes = [_]u8{ 0, 'L', 'u', 'a', 0xff };
    try file.writeAll(&bytes);
    file.close();
    var context: u8 = 0;
    var kcp = try Kcp.init(a, 1, 2, &context, unusedOutput);
    defer kcp.deinit();
    // Sending this notification does not read gameplay configuration.
    var cache: Cache = undefined;
    var session = Session.init(std.net.Address.initIp4(.{ 127, 0, 0, 1 }, 0), &kcp, a, a, &cache);
    defer session.deinit();
    try std.testing.expectEqual(bytes.len, try Windy.sendFile(&session, tmp.dir, "script.lua", a));
    var data = std.ArrayList(u8).init(a);
    defer data.deinit();
    for (kcp.snd_queue.items) |segment| try data.appendSlice(segment.data);
    var parsed = (try Packet.parse(data.items, a)).?;
    defer parsed.packet.deinit();
    try std.testing.expectEqual(@as(u16, 70), parsed.packet.cmd_id);
    var notify = try parsed.packet.getProto(TestWire.ClientDownloadDataScNotify, a);
    defer notify.deinit();
    try std.testing.expectEqual(@as(u32, 81), notify.download_data.?.version);
    try std.testing.expect(notify.download_data.?.time > 0);
    try std.testing.expectEqualSlices(u8, &bytes, notify.download_data.?.data.getSlice());
}

const C = @import("manager/config_mgr.zig");
const profile = @import("services/profile.zig");
const PlayerSettingWire = protocol.client.player_setting;

// Independent Google protobuf fixtures for every current oneof alternative.
const Fixture = struct { request: []const u8, response: []const u8, case: ?[]const u8 };
const fixtures = [_]Fixture{
    .{ .request = &.{ 0x0a, 0x02, 0x10, 0x00 }, .response = &.{ 0x12, 0x02, 0x10, 0x00 }, .case = "aACOEHCFNDB" },
    .{ .request = &.{ 0x0a, 0x02, 0x10, 0x01 }, .response = &.{ 0x12, 0x02, 0x10, 0x01 }, .case = "aACOEHCFNDB" },
    .{ .request = &.{ 0x0a, 0x02, 0x18, 0x00 }, .response = &.{ 0x12, 0x02, 0x18, 0x00 }, .case = "pFBHGAHAFMD" },
    .{ .request = &.{ 0x0a, 0x02, 0x18, 0x01 }, .response = &.{ 0x12, 0x02, 0x18, 0x01 }, .case = "pFBHGAHAFMD" },
    .{ .request = &.{ 0x0a, 0x02, 0x38, 0x00 }, .response = &.{ 0x12, 0x02, 0x38, 0x00 }, .case = "dCJECFMMIBC" },
    .{ .request = &.{ 0x0a, 0x02, 0x38, 0x01 }, .response = &.{ 0x12, 0x02, 0x38, 0x01 }, .case = "dCJECFMMIBC" },
    .{ .request = &.{ 0x0a, 0x02, 0x40, 0x00 }, .response = &.{ 0x12, 0x02, 0x40, 0x00 }, .case = "fDHEPCKLCAM" },
    .{ .request = &.{ 0x0a, 0x02, 0x40, 0x01 }, .response = &.{ 0x12, 0x02, 0x40, 0x01 }, .case = "fDHEPCKLCAM" },
    .{ .request = &.{ 0x0a, 0x02, 0x48, 0x00 }, .response = &.{ 0x12, 0x02, 0x48, 0x00 }, .case = "mAKOLELFLFH" },
    .{ .request = &.{ 0x0a, 0x02, 0x48, 0x01 }, .response = &.{ 0x12, 0x02, 0x48, 0x01 }, .case = "mAKOLELFLFH" },
    .{ .request = &.{ 0x0a, 0x02, 0x52, 0x00 }, .response = &.{ 0x12, 0x02, 0x52, 0x00 }, .case = "oJPAODIHAJE" },
    .{ .request = &.{ 0x0a, 0x08, 0x52, 0x06, 0x10, 0x01, 0x38, 0x01, 0x68, 0x02 }, .response = &.{ 0x12, 0x08, 0x52, 0x06, 0x10, 0x01, 0x38, 0x01, 0x68, 0x02 }, .case = "oJPAODIHAJE" },
    .{ .request = &.{ 0x0a, 0x02, 0x58, 0x00 }, .response = &.{ 0x12, 0x02, 0x58, 0x00 }, .case = "iOJEAOCOBBF" },
    .{ .request = &.{ 0x0a, 0x02, 0x58, 0x01 }, .response = &.{ 0x12, 0x02, 0x58, 0x01 }, .case = "iOJEAOCOBBF" },
    .{ .request = &.{ 0x0a, 0x02, 0x68, 0x00 }, .response = &.{ 0x12, 0x02, 0x68, 0x00 }, .case = "gNFDDPEMMFN" },
    .{ .request = &.{ 0x0a, 0x02, 0x68, 0x01 }, .response = &.{ 0x12, 0x02, 0x68, 0x01 }, .case = "gNFDDPEMMFN" },
    .{ .request = &.{ 0x0a, 0x02, 0x70, 0x00 }, .response = &.{ 0x12, 0x02, 0x70, 0x00 }, .case = "nJAKOMDMFJD" },
    .{ .request = &.{ 0x0a, 0x02, 0x70, 0x01 }, .response = &.{ 0x12, 0x02, 0x70, 0x01 }, .case = "nJAKOMDMFJD" },
    .{ .request = &.{ 0x0a, 0x02, 0x78, 0x00 }, .response = &.{ 0x12, 0x02, 0x78, 0x00 }, .case = "dGCNHMIHFJB" },
    .{ .request = &.{ 0x0a, 0x02, 0x78, 0x01 }, .response = &.{ 0x12, 0x02, 0x78, 0x01 }, .case = "dGCNHMIHFJB" },
    .{ .request = &.{ 0x0a, 0x03, 0xe0, 0x17, 0x00 }, .response = &.{ 0x12, 0x03, 0xe0, 0x17, 0x00 }, .case = "hGPFFGKNPFB" },
    .{ .request = &.{ 0x0a, 0x03, 0xe0, 0x17, 0x01 }, .response = &.{ 0x12, 0x03, 0xe0, 0x17, 0x01 }, .case = "hGPFFGKNPFB" },
    .{ .request = &.{ 0x0a, 0x03, 0x88, 0x1f, 0x00 }, .response = &.{ 0x12, 0x03, 0x88, 0x1f, 0x00 }, .case = "bOMGNMDOGLM" },
    .{ .request = &.{ 0x0a, 0x03, 0x88, 0x1f, 0x01 }, .response = &.{ 0x12, 0x03, 0x88, 0x1f, 0x01 }, .case = "bOMGNMDOGLM" },
    .{ .request = &.{ 0x0a, 0x03, 0xd8, 0x22, 0x00 }, .response = &.{ 0x12, 0x03, 0xd8, 0x22, 0x00 }, .case = "bBEEBBIDJHE" },
    .{ .request = &.{ 0x0a, 0x03, 0xd8, 0x22, 0x01 }, .response = &.{ 0x12, 0x03, 0xd8, 0x22, 0x01 }, .case = "bBEEBBIDJHE" },
    .{ .request = &.{ 0x0a, 0x03, 0xf2, 0x29, 0x00 }, .response = &.{ 0x12, 0x03, 0xf2, 0x29, 0x00 }, .case = "eGLOIFDIDPK" },
    .{ .request = &.{ 0x0a, 0x07, 0xf2, 0x29, 0x04, 0x18, 0x02, 0x48, 0x07 }, .response = &.{ 0x12, 0x07, 0xf2, 0x29, 0x04, 0x18, 0x02, 0x48, 0x07 }, .case = "eGLOIFDIDPK" },
    .{ .request = &.{ 0x0a, 0x03, 0x80, 0x32, 0x00 }, .response = &.{ 0x12, 0x03, 0x80, 0x32, 0x00 }, .case = "gOKFNGFFMOB" },
    .{ .request = &.{ 0x0a, 0x03, 0x80, 0x32, 0x01 }, .response = &.{ 0x12, 0x03, 0x80, 0x32, 0x01 }, .case = "gOKFNGFFMOB" },
    .{ .request = &.{ 0x0a, 0x03, 0xc0, 0x5a, 0x00 }, .response = &.{ 0x12, 0x03, 0xc0, 0x5a, 0x00 }, .case = "lNGHIJGFDKP" },
    .{ .request = &.{ 0x0a, 0x03, 0xc0, 0x5a, 0x01 }, .response = &.{ 0x12, 0x03, 0xc0, 0x5a, 0x01 }, .case = "lNGHIJGFDKP" },
    .{ .request = &.{ 0x0a, 0x03, 0xe2, 0x67, 0x00 }, .response = &.{ 0x12, 0x03, 0xe2, 0x67, 0x00 }, .case = "cMFCOOEEECB" },
    .{ .request = &.{ 0x0a, 0x09, 0xe2, 0x67, 0x06, 0x08, 0x01, 0x10, 0x01, 0x18, 0x01 }, .response = &.{ 0x12, 0x09, 0xe2, 0x67, 0x06, 0x08, 0x01, 0x10, 0x01, 0x18, 0x01 }, .case = "cMFCOOEEECB" },
    .{ .request = &.{ 0x0a, 0x03, 0x82, 0x71, 0x00 }, .response = &.{ 0x12, 0x03, 0x82, 0x71, 0x00 }, .case = "aNKIDJJINEI" },
    .{ .request = &.{ 0x0a, 0x07, 0x82, 0x71, 0x04, 0x10, 0x01, 0x20, 0x01 }, .response = &.{ 0x12, 0x07, 0x82, 0x71, 0x04, 0x10, 0x01, 0x20, 0x01 }, .case = "aNKIDJJINEI" },
    .{ .request = &.{}, .response = &.{}, .case = null },
    .{ .request = &.{ 0x0a, 0x00 }, .response = &.{ 0x12, 0x00 }, .case = null },
    .{ .request = &.{ 0x0a, 0x05, 0x10, 0x00, 0xd8, 0x22, 0x00 }, .response = &.{ 0x12, 0x03, 0xd8, 0x22, 0x00 }, .case = "bBEEBBIDJHE" },
};

fn sessionFor(kcp: *Kcp) Session {
    return Session.init(std.net.Address.initIp4(.{ 127, 0, 0, 1 }, 0), kcp, test_allocator, test_allocator, &C.global_game_config_cache);
}
fn assertDispatch(fixture: Fixture) !void {
    var ctx: u8 = 0;
    var kcp = try Kcp.init(test_allocator, 1, 2, &ctx, output);
    defer kcp.deinit();
    var session = sessionFor(&kcp);
    const frame = try Packet.encode(45, &.{}, @constCast(fixture.request), test_allocator);
    defer test_allocator.free(frame);
    try session.onMessage(frame);
    try std.testing.expectEqual(@as(usize, 1), kcp.snd_queue.items.len);
    var parsed = (try Packet.parse(kcp.snd_queue.items[0].data, test_allocator)).?;
    defer parsed.packet.deinit();
    try std.testing.expectEqual(@as(u16, 18), parsed.packet.cmd_id);
    try std.testing.expectEqualSlices(u8, fixture.response, parsed.packet.body);
    var rsp = try PlayerSettingWire.UpdatePlayerSettingScRsp.decode(parsed.packet.body, test_allocator);
    defer rsp.deinit();
    try std.testing.expectEqual(@as(u32, 0), rsp.retcode);
    if (fixture.case) |case| {
        try std.testing.expectEqualStrings(case, @tagName(rsp.player_setting.?.value.?));
    }
}
test "ExistingBusinessPlayerSetting dispatch echoes current oneof including false and new children" {
    for (fixtures) |fixture| try assertDispatch(fixture);
    const rsp = PlayerSettingWire.UpdatePlayerSettingScRsp{ .retcode = 7 };
    const encoded = try rsp.encode(test_allocator);
    defer test_allocator.free(encoded);
    try std.testing.expectEqualSlices(u8, &.{ 0x60, 0x07 }, encoded);
}
test "ExistingBusinessPlayerSetting truncated setting queues no success response" {
    const malformed = [_][]const u8{
        &.{ 0x0a, 0x02, 0x10, 0x80 }, // bool value truncated
        &.{ 0x0a, 0x04, 0xf2, 0x29, 0x01, 0x48 }, // nested key value truncated
    };
    for (malformed) |body| {
        var ctx: u8 = 0;
        var kcp = try Kcp.init(test_allocator, 1, 2, &ctx, output);
        defer kcp.deinit();
        var session = sessionFor(&kcp);
        const packet = Packet{ .cmd_id = 45, .head = &.{}, .body = @constCast(body), .allocator = test_allocator };
        if (profile.onUpdatePlayerSetting(&session, &packet, test_allocator)) |_| return error.MalformedRequestAccepted else |_| {}
        try std.testing.expectEqual(@as(usize, 0), kcp.snd_queue.items.len);
    }
}

const guard = @import("RequestGuard.zig");

fn businessActionsMakeSession(kcp: *Kcp) Session {
    var session: Session = undefined;
    session.address = std.net.Address.initIp4(.{ 127, 0, 0, 1 }, 0);
    session.kcp = kcp;
    session.allocator = test_allocator;
    return session;
}
// Independent Google protobuf fixtures pinned in existing_business_actions_apply.json.
const businessActionsFixture = struct { request: u16, response: u16, input: []const u8, expected: []const u8 };
const businessActionsFixtures = [_]businessActionsFixture{
    .{ .request = 2839, .response = 2861, .input = &.{ 0x20, 0xe6, 0x0b, 0x72, 0x06, 0xe6, 0x0b, 0xe4, 0x0b, 0xe6, 0x0b }, .expected = &.{ 0x58, 0xe6, 0x0b, 0x72, 0x06, 0xe6, 0x0b, 0xe4, 0x0b, 0xe6, 0x0b } },
    .{ .request = 2860, .response = 2816, .input = &.{ 0x32, 0x05, 0x08, 0x04, 0x30, 0x87, 0x0b, 0x32, 0x05, 0x08, 0x09, 0x30, 0xe9, 0x07 }, .expected = &.{ 0x0a, 0x05, 0x08, 0x04, 0x30, 0x87, 0x0b, 0x0a, 0x05, 0x08, 0x09, 0x30, 0xe9, 0x07 } },
    .{ .request = 2815, .response = 2842, .input = &.{ 0x42, 0x0a, 0xe5, 0x90, 0x8d, 0xe5, 0xad, 0x97, 0xf0, 0x9f, 0x99, 0x82 }, .expected = &.{ 0x62, 0x0a, 0xe5, 0x90, 0x8d, 0xe5, 0xad, 0x97, 0xf0, 0x9f, 0x99, 0x82 } },
    .{ .request = 2808, .response = 2868, .input = &.{ 0x08, 0xc9, 0xb8, 0x0f }, .expected = &.{ 0x48, 0xc9, 0xb8, 0x0f } },
    .{ .request = 578, .response = 504, .input = &.{ 0x68, 0x81, 0x80, 0x80, 0x80, 0x0f }, .expected = &.{ 0x28, 0x81, 0x80, 0x80, 0x80, 0x0f } },
    .{ .request = 1408, .response = 1468, .input = &.{ 0x68, 0xa7, 0x98, 0x06 }, .expected = &.{ 0x38, 0xa7, 0x98, 0x06 } },
    .{ .request = 1489, .response = 1401, .input = &.{ 0x48, 0xd9, 0x04 }, .expected = &.{ 0x48, 0xd9, 0x04 } },
    .{ .request = 712, .response = 711, .input = &.{ 0x42, 0x0a, 0xe9, 0x98, 0x9f, 0xe4, 0xbc, 0x8d, 0xf0, 0x9f, 0x99, 0x82, 0x48, 0x03 }, .expected = &.{ 0x12, 0x0a, 0xe9, 0x98, 0x9f, 0xe4, 0xbc, 0x8d, 0xf0, 0x9f, 0x99, 0x82, 0x18, 0x03 } },
};
test "ExistingBusinessActions populated batch reaches actual Session with target echoes" {
    var called = false;
    var kcp = try Kcp.init(test_allocator, 1, 2, &called, output);
    defer kcp.deinit();
    var session = businessActionsMakeSession(&kcp);
    var message = std.ArrayList(u8).init(test_allocator);
    defer message.deinit();
    for (businessActionsFixtures) |f| {
        const frame = try Packet.encode(f.request, &.{}, @constCast(f.input), test_allocator);
        defer test_allocator.free(frame);
        try message.appendSlice(frame);
    }
    try session.onMessage(message.items);
    try std.testing.expect(!called);
    try std.testing.expectEqual(businessActionsFixtures.len, kcp.snd_queue.items.len);
    for (businessActionsFixtures, kcp.snd_queue.items) |f, queued| {
        var parsed = (try Packet.parse(queued.data, test_allocator)).?;
        defer parsed.packet.deinit();
        try std.testing.expectEqual(f.response, parsed.packet.cmd_id);
        try std.testing.expectEqualSlices(u8, f.expected, parsed.packet.body);
        try std.testing.expectError(error.UnadaptedRequest, guard.resolve(f.response));
    }
}
test "ExistingBusinessActions missing strings and lists echo empty without inventing state" {
    var called = false;
    var kcp = try Kcp.init(test_allocator, 1, 2, &called, output);
    defer kcp.deinit();
    var session = businessActionsMakeSession(&kcp);
    var message = std.ArrayList(u8).init(test_allocator);
    defer message.deinit();
    for (businessActionsFixtures) |f| {
        const frame = try Packet.encode(f.request, &.{}, @constCast(@as([]const u8, &.{})), test_allocator);
        defer test_allocator.free(frame);
        try message.appendSlice(frame);
    }
    try session.onMessage(message.items);
    try std.testing.expectEqual(businessActionsFixtures.len, kcp.snd_queue.items.len);
    for (kcp.snd_queue.items) |queued| {
        var parsed = (try Packet.parse(queued.data, test_allocator)).?;
        defer parsed.packet.deinit();
        try std.testing.expectEqual(@as(usize, 0), parsed.packet.body.len);
    }
}
test "ExistingBusinessActions truncated signature does not queue a success response" {
    var arena = std.heap.ArenaAllocator.init(test_allocator);
    defer arena.deinit();
    var called = false;
    var kcp = try Kcp.init(test_allocator, 1, 2, &called, output);
    defer kcp.deinit();
    var session = businessActionsMakeSession(&kcp);
    const f = businessActionsFixtures[2];
    const packet = Packet{ .allocator = test_allocator, .cmd_id = f.request, .head = @constCast(@as([]const u8, &.{})), .body = @constCast(f.input[0 .. f.input.len - 1]) };
    if (@import("services/profile.zig").onSetSignature(&session, &packet, arena.allocator())) |_| return error.TruncatedSignatureAccepted else |_| {}
    try std.testing.expectEqual(@as(usize, 0), kcp.snd_queue.items.len);
}
