const std = @import("std");
const protocol = @import("protocol");
const Session = @import("../Session.zig");
const Packet = @import("../Packet.zig");
const Data = @import("../data.zig");
const LineupService = @import("lineup.zig");

const ArrayList = std.ArrayList;
const Allocator = std.mem.Allocator;
const CmdID = protocol.CmdID;

pub fn onGetBag(session: *Session, _: *const Packet, allocator: Allocator) !void {
    var rsp = protocol.GetBagScRsp.init(allocator);
    defer rsp.deinit();
    rsp.equipment_list = ArrayList(protocol.Equipment).init(allocator);
    rsp.relic_list = ArrayList(protocol.Relic).init(allocator);
    for (Data.ItemList) |tid| {
        try rsp.material_list.append(.{ .tid = tid, .num = 100 });
    }
    for (Data.PlayerOutfitList) |tid| {
        try rsp.material_list.append(.{ .tid = tid, .num = 1 });
    }
    try session.ensureInventory();
    try session.inventory.appendBag(allocator, &rsp);
    try session.send(CmdID.CmdGetBagScRsp, rsp);
}
pub fn onUseItem(session: *Session, packet: *const Packet, allocator: Allocator) !void {
    const wire = protocol.client;
    var source_arena = std.heap.ArenaAllocator.init(allocator);
    defer source_arena.deinit();
    const source_allocator = source_arena.allocator();
    const req = try packet.getProto(wire.UseItemCsReq, source_allocator);
    // Keep the recovered second scalar's name and the existing simulator echo policy.
    const rsp = wire.UseItemScRsp{
        .use_item_id = req.use_item_id,
        .ODNHJFEDMJO = req.ODNHJFEDMJO,
        .retcode = 0,
    };
    try LineupService.syncCurrent(session, allocator);
    try session.send(CmdID.CmdUseItemScRsp, rsp);
}
