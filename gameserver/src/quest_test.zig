const std = @import("std");
const protocol = @import("protocol");
const TestWire = protocol.client;
const command_ids = @import("protocol").client.commands;
const RESPONSE = &.{ 0x52, 0x20, 0x08, 0x02, 0x18, 0xfe, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0x01, 0x52, 0x09, 0x00, 0x7f, 0x80, 0x01, 0xff, 0xff, 0xff, 0xff, 0x0f, 0x60, 0xb7, 0xa7, 0x86, 0x01, 0x70, 0xc8, 0x01 };

fn sourceQuest(a: std.mem.Allocator) !protocol.Quest {
    var result = protocol.Quest.init(a);
    errdefer result.deinit();
    result.id = 2200503;
    result.progress = 200;
    result.status = @enumFromInt(2);
    result.finish_time = -2;
    try result._records.appendSlice(&.{ 0, 127, 128, 0xffffffff });
    return result;
}

test "quest response and nested data match independent descriptor bytes" {
    const a = std.testing.allocator;
    var source = try sourceQuest(a);
    defer source.deinit();
    var rsp = try TestWire.quest.reply(a, &.{source});
    defer rsp.deinit();
    const encoded = try rsp.encode(a);
    defer a.free(encoded);
    try std.testing.expectEqualSlices(u8, RESPONSE, encoded);
    var decoded = try TestWire.GetQuestDataScRsp.decode(RESPONSE, a);
    defer decoded.deinit();
    const q = decoded.quest_list.items[0];
    try std.testing.expectEqual(@as(u32, 2200503), q.id);
    try std.testing.expectEqual(@as(u32, 200), q.progress);
    try std.testing.expectEqual(@as(i64, -2), q.finish_time);
    try std.testing.expectEqual(@as(i32, 2), @intFromEnum(q.status));
    try std.testing.expectEqualSlices(u32, &.{ 0, 127, 128, 0xffffffff }, q.records.items);
}

test "quest response owns nested record lists after its source is freed" {
    const a = std.testing.allocator;
    var source = try sourceQuest(a);
    const converted = TestWire.quest.reply(a, &.{source}) catch |err| {
        source.deinit();
        return err;
    };
    var rsp = converted;
    defer rsp.deinit();
    source._records.items[0] = 99;
    source.deinit();
    try std.testing.expectEqualSlices(u32, &.{ 0, 127, 128, 0xffffffff }, rsp.quest_list.items[0].records.items);
    const encoded = try rsp.encode(a);
    defer a.free(encoded);
    try std.testing.expectEqualSlices(u8, RESPONSE, encoded);
}

test "quest routes preserve request identity and simulator numeric status policy" {
    const a = std.testing.allocator;
    try std.testing.expectEqual(@as(?protocol.CmdID, .CmdGetQuestDataCsReq), command_ids.fromWire(934));
    try std.testing.expectEqual(@as(u16, 925), try command_ids.toWire(.CmdGetQuestDataScRsp));
    try std.testing.expectEqual(@as(?protocol.CmdID, null), command_ids.fromWire(925));
    var completed = protocol.Quest.init(a);
    defer completed.deinit();
    completed.id = 2200503;
    completed.progress = 200;
    completed.status = @enumFromInt(2);
    var closed = protocol.Quest.init(a);
    defer closed.deinit();
    closed.id = 99;
    closed.progress = 200;
    closed.status = @enumFromInt(3);
    var rsp = try TestWire.quest.reply(a, &.{ completed, closed });
    defer rsp.deinit();
    const encoded = try rsp.encode(a);
    defer a.free(encoded);
    try std.testing.expectEqualSlices(u8, &.{ 0x52, 0x0a, 0x08, 0x02, 0x60, 0xb7, 0xa7, 0x86, 0x01, 0x70, 0xc8, 0x01, 0x52, 0x07, 0x08, 0x03, 0x60, 0x63, 0x70, 0xc8, 0x01 }, encoded);
}
