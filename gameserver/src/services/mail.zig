const std = @import("std");
const protocol = @import("protocol");
const Session = @import("../Session.zig");
const Packet = @import("../Packet.zig");

const ArrayList = std.ArrayList;
const Allocator = std.mem.Allocator;
const CmdID = protocol.CmdID;
const wire = protocol.client;

pub fn onGetMail(session: *Session, _: *const Packet, allocator: Allocator) !void {
    var rsp = wire.GetMailScRsp.init(allocator);
    defer rsp.deinit();
    try rsp.mail_list.append(wire.ClientMail.init(allocator));
    const mail = &rsp.mail_list.items[0];
    mail.sender = .{ .Const = "March 7th" };
    mail.title = .{ .Const = "Readme" };
    mail.id = 1;
    mail.content = .{ .Const = "SparxieSR is a free and open-source sofware\nJoin our discord: https://discord.gg/reversedrooms\nUse https://relic-builder.vercel.app to setup relic :Đ" };
    mail.time = 1723334400;
    mail.expire_time = 17186330890;
    // Keep the simulator numeric mail category 1; its target business name is unconfirmed.
    mail.mail_type = @enumFromInt(1);
    mail.attachment = wire.ItemList.init(allocator);
    try mail.attachment.?.item_list.append(.{ .item_id = 1510, .num = 1 });
    rsp.total_num = 1;
    rsp.is_end = true;
    try session.send(CmdID.CmdGetMailScRsp, rsp);
}

pub fn onTakeMailAttachment(session: *Session, packet: *const Packet, allocator: Allocator) !void {
    // The protobuf dependency does not free partial messages on decode failure.
    var request_arena = std.heap.ArenaAllocator.init(allocator);
    defer request_arena.deinit();
    const req = try packet.getProto(wire.TakeMailAttachmentCsReq, request_arena.allocator());
    defer req.deinit();

    // Named client helper copies its List<uint> argument into the recovered #2 list slot.
    var rsp = try wire.response.takeMailResponse(allocator, req.JKNCBLDCIGP.items);
    defer rsp.deinit();
    try session.send(CmdID.CmdTakeMailAttachmentScRsp, rsp);
}
