const std = @import("std");
const q = @import("protocol").client.pet;
const Self = @This();
// Original four item grants, translated through current native PetConfig.
pub const owned_pet_ids = [_]u32{ 1001, 1002, 1003, 1004 };
current: q.SummonState = .{ .mode = .normal, .selection = .{ .normal_pet_id = 1004 } },

pub fn fromRequest(req: q.SummonPetCsReq) error{UnadaptedRequest}!q.SummonState {
    switch (req.mode) {
        .normal => {
            const id = switch (req.selection orelse return error.UnadaptedRequest) {
                .normal_pet_id => |id| id,
                .blind_box_instance_id => return error.UnadaptedRequest,
            };
            if (std.mem.indexOfScalar(u32, &owned_pet_ids, id) == null) return error.UnadaptedRequest;
            return .{ .mode = .normal, .selection = .{ .normal_pet_id = id } };
        },
        // No blind-box instances or configured Pet lineup exist in this simulator.
        // Retain their complete wire types; never fabricate ownership/summon success.
        .blind_box, .lineup, .none => return error.UnadaptedRequest,
        else => return error.UnadaptedRequest,
    }
}
