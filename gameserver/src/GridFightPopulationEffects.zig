const std = @import("std");

// The exemption follows the owned strategy and full RoleID, independently of
// Expert shop unlocks. Moze still occupies a physical grid cell and a bench slot.
pub fn countsTowardPopulation(current: anytype, role_id: u32) bool {
    return role_id != 1223 or std.mem.indexOfScalar(u32, current.augments.items, 253501) == null;
}

pub fn deployedCount(current: anytype, roles: anytype) u32 {
    var count: u32 = 0;
    for (roles) |role| {
        if (role.pos_index < 1 or role.pos_index > 13) continue;
        if (countsTowardPopulation(current, role.role_id)) count += 1;
    }
    return count;
}
