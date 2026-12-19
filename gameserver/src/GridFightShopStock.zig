// Ordinary shop purchases share nine one-star copies per gameplay RoleID;
// staged and conditional identities share those copies across their families.
// Explicit effect grants bypass this admission rule. Deriving stock from held
// roles also returns sold copies and survives saves without a second ledger.
const std = @import("std");
const RoleStages = @import("GridFightRoleStages.zig");
pub const limit: u32 = 9;
const Entry = struct { role_id: u32 = 0, copies: u32 = 0 };
entries: [22]Entry = [_]Entry{.{}} ** 22,
bonus_role_id: u32 = 0,
bonus_copies: u32 = 0,
jingyuan_role_id: ?u32 = null,
role_options: @import("GridFightRoleSwitch.zig").State = .{},

pub fn copies(star: u32) u32 {
    return switch (star) {
        1 => 1,
        2 => 3,
        3 => 9,
        4 => 27,
        else => 0,
    };
}

pub fn fromRoles(roles: anytype) @This() {
    var result = @This(){};
    for (roles, 0..) |role, i| result.entries[i] = .{ .role_id = role.role_id, .copies = copies(role.star) };
    return result;
}

// The authored Herta extension is read from its ordinary effect rule. Every
// admission/projection path builds the same stock view from the active game.
pub fn fromCurrent(current: anytype) @This() {
    var result = fromRoles(current.roles[0..current.role_count]);
    result.jingyuan_role_id = RoleStages.currentJingYuanRoleId(current);
    result.role_options = current.role_options;
    if (std.mem.indexOfScalar(u32, current.augments.items, 352601) == null) return result;
    const effects = current.effect_rules orelse return result;
    for (effects.rules.items) |rule| {
        if (rule.source != .augment or rule.id != 352601) continue;
        for (rule.rewards.items) |reward| {
            if (reward.kind != .shop_stock) continue;
            result.bonus_role_id = reward.id;
            result.bonus_copies = reward.amount;
            return result;
        }
    }
    return result;
}

pub fn ownedCopies(self: @This(), role_id: u32) u32 {
    var held: u32 = 0;
    const jingyuan_family = self.jingyuan_role_id != null and RoleStages.isJingYuanFamily(role_id);
    for (self.entries) |entry| if (self.role_options.resolve(entry.role_id) == self.role_options.resolve(role_id) or (jingyuan_family and RoleStages.isJingYuanFamily(entry.role_id))) {
        held += entry.copies;
    };
    return held;
}

pub fn remaining(self: @This(), role_id: u32) u32 {
    const capacity = limit + (if (role_id == self.bonus_role_id) self.bonus_copies else 0);
    return capacity - @min(capacity, self.ownedCopies(role_id));
}

pub fn available(self: @This(), role_id: u32, star: u32) bool {
    return copies(star) <= self.remaining(role_id);
}
