const std = @import("std");
const protocol = @import("protocol");
const Session = @import("../Session.zig");
const Packet = @import("../Packet.zig");
const PetState = @import("../PetState.zig");
const Allocator = std.mem.Allocator;
const q = protocol.client.pet;

pub fn onGetPetData(session: *Session, _: *const Packet, allocator: Allocator) !void {
    var rsp = q.GetPetDataScRsp.init(allocator);
    defer rsp.deinit();
    try rsp.normal_pet_id_list.appendSlice(&PetState.owned_pet_ids);
    rsp.summon_state = session.pet_state.current;
    try session.send(.CmdGetPetDataScRsp, rsp);
}
pub fn onRecallPet(session: *Session, packet: *const Packet, allocator: Allocator) !void {
    const req = try packet.getProto(q.RecallPetCsReq, allocator);
    defer req.deinit();
    try session.send(.CmdRecallPetScRsp, q.RecallPetScRsp{ .summon_state = .{} });
    session.pet_state.current = .{};
}
pub fn onSummonPet(session: *Session, packet: *const Packet, allocator: Allocator) !void {
    const req = try packet.getProto(q.SummonPetCsReq, allocator);
    defer req.deinit();
    const state = try PetState.fromRequest(req);
    // Current response callback updates the Pet state; no guessed legacy notify.
    try session.send(.CmdSummonPetScRsp, q.SummonPetScRsp{ .summon_state = state });
    session.pet_state.current = state;
}
