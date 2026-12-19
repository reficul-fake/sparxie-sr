const std = @import("std");
const protocol = @import("protocol");
const Session = @import("Session.zig");
const Packet = @import("Packet.zig");
const Kcp = @import("Kcp.zig");
const C = @import("manager/config_mgr.zig");
const service = @import("services/pet.zig");
const State = @import("PetState.zig");
const command_ids = @import("protocol").client.commands;
const guard = @import("RequestGuard.zig");
const PetWire = protocol.client.pet;
const test_allocator = std.testing.allocator;
// Include the one existing Pet login/heartbeat check in this focused run.

const initial: []const u8 = &.{ 0x52, 0x08, 0xe9, 0x07, 0xea, 0x07, 0xeb, 0x07, 0xec, 0x07, 0x5a, 0x05, 0x48, 0x01, 0x68, 0xec, 0x07 };
const cleared: []const u8 = &.{ 0x52, 0x08, 0xe9, 0x07, 0xea, 0x07, 0xeb, 0x07, 0xec, 0x07, 0x5a, 0x00 };
const clear_ack: []const u8 = &.{ 0x5a, 0x00 };
const Fixture = struct { id: u32, request: []const u8, response: []const u8 };
// Independent Google protobuf fixtures using the recovered PetConfig IDs.
const fixtures = [_]Fixture{
    .{ .id = 1001, .request = &.{ 0x08, 0xe9, 0x07, 0x68, 0x01 }, .response = &.{ 0x2a, 0x05, 0x48, 0x01, 0x68, 0xe9, 0x07 } },
    .{ .id = 1002, .request = &.{ 0x08, 0xea, 0x07, 0x68, 0x01 }, .response = &.{ 0x2a, 0x05, 0x48, 0x01, 0x68, 0xea, 0x07 } },
    .{ .id = 1003, .request = &.{ 0x08, 0xeb, 0x07, 0x68, 0x01 }, .response = &.{ 0x2a, 0x05, 0x48, 0x01, 0x68, 0xeb, 0x07 } },
    .{ .id = 1004, .request = &.{ 0x08, 0xec, 0x07, 0x68, 0x01 }, .response = &.{ 0x2a, 0x05, 0x48, 0x01, 0x68, 0xec, 0x07 } },
};
fn output(_: *anyopaque, _: []const u8) void {}
fn sessionFor(kcp: *Kcp, allocator: std.mem.Allocator) Session {
    return Session.init(std.net.Address.initIp4(.{ 127, 0, 0, 1 }, 0), kcp, allocator, allocator, &C.global_game_config_cache);
}
fn dispatch(session: *Session, wire_id: u16, body: []const u8) !void {
    const frame = try Packet.encode(wire_id, &.{}, @constCast(body), test_allocator);
    defer test_allocator.free(frame);
    try session.onMessage(frame);
}
fn queued(session: *Session, index: usize, command: u16) !Packet {
    var parsed = (try Packet.parse(session.kcp.snd_queue.items[index].data, test_allocator)).?;
    errdefer parsed.packet.deinit();
    try std.testing.expectEqual(command, parsed.packet.cmd_id);
    return parsed.packet;
}
test "ExistingBusinessPet actual dispatch restores ownership summon query recall and session isolation" {
    var ctx: u8 = 0;
    var kcp = try Kcp.init(test_allocator, 1, 2, &ctx, output);
    defer kcp.deinit();
    var session = sessionFor(&kcp, test_allocator);
    defer session.deinit();
    var other = sessionFor(&kcp, test_allocator);
    defer other.deinit();
    try std.testing.expectEqual(protocol.CmdID.CmdSummonPetCsReq, try guard.resolve(7616));
    try std.testing.expectEqual(protocol.CmdID.CmdRecallPetCsReq, try guard.resolve(7604));
    for ([_]u16{ 7608, 7617, 7621 }) |id| try std.testing.expectError(error.UnadaptedRequest, guard.resolve(id));
    try std.testing.expectError(error.UnconfirmedCommand, command_ids.toWire(.CmdCurPetChangedScNotify));
    try dispatch(&session, 7625, &.{});
    var get = try queued(&session, 0, 7617);
    defer get.deinit();
    try std.testing.expectEqualSlices(u8, initial, get.body);
    for (fixtures) |fixture| {
        const index = kcp.snd_queue.items.len;
        try dispatch(&session, 7616, fixture.request);
        try std.testing.expectEqual(index + 1, kcp.snd_queue.items.len); // No legacy notify.
        var ack = try queued(&session, index, 7608);
        defer ack.deinit();
        try std.testing.expectEqualSlices(u8, fixture.response, ack.body);
        try std.testing.expectEqual(fixture.id, session.pet_state.current.selection.?.normal_pet_id);
        try std.testing.expectEqual(@as(u32, 1004), other.pet_state.current.selection.?.normal_pet_id);
        try dispatch(&session, 7625, &.{});
        var query = try queued(&session, index + 1, 7617);
        defer query.deinit();
        const rsp = try PetWire.GetPetDataScRsp.decode(query.body, test_allocator);
        defer rsp.deinit();
        try std.testing.expectEqualSlices(u32, &State.owned_pet_ids, rsp.normal_pet_id_list.items);
        try std.testing.expectEqual(fixture.id, rsp.summon_state.?.selection.?.normal_pet_id);
        try std.testing.expectEqual(@as(usize, 0), rsp.blind_box_pet_list.items.len);
        try std.testing.expect(rsp.pet_lineup == null);
    }
    const index = kcp.snd_queue.items.len;
    try dispatch(&session, 7604, &.{});
    var recall = try queued(&session, index, 7621);
    defer recall.deinit();
    try std.testing.expectEqualSlices(u8, clear_ack, recall.body);
    try std.testing.expectEqual(PetWire.SummonMode.none, session.pet_state.current.mode);
    try std.testing.expect(session.pet_state.current.selection == null);
    try dispatch(&session, 7625, &.{});
    var after = try queued(&session, index + 1, 7617);
    defer after.deinit();
    try std.testing.expectEqualSlices(u8, cleared, after.body);
    // A later GetData must not reset a recalled pet back to the initial selection.
    try std.testing.expectEqual(PetWire.SummonMode.none, session.pet_state.current.mode);
    try std.testing.expectEqual(@as(u32, 1004), other.pet_state.current.selection.?.normal_pet_id);
}
test "ExistingBusinessPet complete mode oneof preserves uint64 zero presence and last wins" {
    const blind = try PetWire.SummonPetCsReq.decode(&.{ 0x68, 0x02, 0x70, 0x81, 0x80, 0x80, 0x80, 0x10 }, test_allocator);
    defer blind.deinit();
    try std.testing.expectEqual(PetWire.SummonMode.blind_box, blind.mode);
    try std.testing.expectEqual(@as(u64, 4294967297), blind.selection.?.blind_box_instance_id);
    const rsp = try PetWire.SummonPetScRsp.decode(&.{ 0x2a, 0x08, 0x18, 0x81, 0x80, 0x80, 0x80, 0x10, 0x48, 0x02 }, test_allocator);
    defer rsp.deinit();
    try std.testing.expectEqual(@as(u64, 4294967297), rsp.summon_state.?.selection.?.blind_box_instance_id);
    const raw = try rsp.encode(test_allocator);
    defer test_allocator.free(raw);
    const roundtrip = try PetWire.SummonPetScRsp.decode(raw, test_allocator);
    defer roundtrip.deinit();
    try std.testing.expectEqualDeep(rsp.summon_state, roundtrip.summon_state);
    const zero = try PetWire.SummonPetCsReq.decode(&.{ 0x08, 0x00, 0x68, 0x01 }, test_allocator);
    defer zero.deinit();
    try std.testing.expect(zero.selection != null);
    try std.testing.expectEqual(@as(u32, 0), zero.selection.?.normal_pet_id);
    const absent = try PetWire.SummonPetCsReq.decode(&.{ 0x68, 0x01 }, test_allocator);
    defer absent.deinit();
    try std.testing.expect(absent.selection == null);
    const last = try PetWire.SummonPetCsReq.decode(&.{ 0x08, 0x07, 0x70, 0x09 }, test_allocator);
    defer last.deinit();
    try std.testing.expectEqual(@as(u64, 9), last.selection.?.blind_box_instance_id);
    const lineup = try PetWire.SummonPetCsReq.decode(&.{ 0x68, 0x03 }, test_allocator);
    defer lineup.deinit();
    try std.testing.expectEqual(PetWire.SummonMode.lineup, lineup.mode);
    try std.testing.expect(lineup.selection == null);
}

test "ExistingBusinessPet invalid unsupported and failed sends never commit or queue success" {
    var ctx: u8 = 0;
    var kcp = try Kcp.init(test_allocator, 1, 2, &ctx, output);
    defer kcp.deinit();
    var session = sessionFor(&kcp, test_allocator);
    defer session.deinit();
    const before = session.pet_state.current;
    const rejected = [_][]const u8{
        &.{}, &.{ 0x68, 0x01 }, &.{ 0x08, 0x00, 0x68, 0x01 },
        &.{ 0x08, 0xed, 0x07, 0x68, 0x01 }, // Configured1005 has not been granted.
        &.{ 0x08, 0xf9, 0xa8, 0x0f, 0x68, 0x01 }, //251001 is an item ID.
        &.{ 0x70, 0xe9, 0x07, 0x68, 0x01 }, // Wrong oneof for normal mode.
        &.{ 0x08, 0xe9, 0x07, 0x68, 0x02 }, // Wrong oneof for blind-box mode.
        &.{ 0x68, 0x02, 0x70, 0x81, 0x80, 0x80, 0x80, 0x10 }, // No owned blind-box instance.
        &.{ 0x68, 0x03 }, &.{ 0x68, 0x04 }, // No configured pet lineup; unknown mode.
    };
    for (rejected) |body| {
        const packet = Packet{ .cmd_id = 7616, .head = &.{}, .body = @constCast(body), .allocator = test_allocator };
        try std.testing.expectError(error.UnadaptedRequest, service.onSummonPet(&session, &packet, test_allocator));
    }
    for ([_][]const u8{ &.{ 0x08, 0x80 }, &.{ 0x68, 0x01, 0x70, 0x80 } }) |body| {
        const packet = Packet{ .cmd_id = 7616, .head = &.{}, .body = @constCast(body), .allocator = test_allocator };
        if (service.onSummonPet(&session, &packet, test_allocator)) |_| return error.MalformedRequestAccepted else |_| {}
    }
    try std.testing.expectEqualDeep(before, session.pet_state.current);
    try std.testing.expectEqual(@as(usize, 0), kcp.snd_queue.items.len);
}
