//! Small, saved identity preferences. Callers own canonical families and real
//! purchase opportunities; this module never changes the authored cost odds.
const Self = @This();

pub const capacity = 128;
// Halve the accumulated same-cost target chance, preserving its natural share.
pub const target_chance_scale: f64 = 0.5;
pub const Entry = struct {
    family: u32 = 0,
    cost: u32 = 0,
    interest: i8 = 0,
    assist: u8 = 0,
};
pub const Target = struct { family: u32, cost: u32, held: bool };
pub const Visible = struct { family: u32, cost: u32 };

// Value storage is copied by Active transactions and reflected into the save.
entries: [capacity]Entry = [_]Entry{.{}} ** capacity,

pub fn entry(self: *const Self, family: u32) ?*const Entry {
    if (family == 0) return null;
    for (&self.entries) |*value| if (value.family == family) return value;
    return null;
}

pub fn interest(self: *const Self, family: u32) i8 {
    return if (self.entry(family)) |value| value.interest else 0;
}

fn mutable(self: *Self, family: u32) ?*Entry {
    if (family == 0) return null;
    for (&self.entries) |*value| if (value.family == family) return value;
    return null;
}

fn ensure(self: *Self, family: u32) ?*Entry {
    if (family == 0) return null;
    if (self.mutable(family)) |value| return value;
    for (&self.entries) |*value| if (value.family == 0) {
        value.* = .{ .family = family };
        return value;
    };
    // The current season fits; unfamiliar families retain their neutral prior
    // if a future larger pool fills this bounded record.
    return null;
}

// Quarter units: neutral1x, held-only1.5x, bought2.5x; bounded0.5x..3x.
// A stale assist cannot revive a rejected or no-longer-held neutral family.
pub fn factorQ4(self: *const Self, family: u32, held: bool) u64 {
    const value = self.entry(family);
    const score: i16 = if (value) |item| item.interest else 0;
    const assist: i16 = if (value != null and score >= 0 and (held or score > 0)) value.?.assist else 0;
    const factor = 4 + @as(i16, if (held) 2 else 0) + score + assist;
    return @intCast(@min(12, @max(2, factor)));
}

// The caller deduplicates purchases within one shelf and commits only after
// the real transaction succeeds. Gifts and merge survivors are not purchases.
pub fn purchased(self: *Self, family: u32) void {
    const value = self.ensure(family) orelse return;
    value.interest = @intCast(@min(8, @max(4, @as(i16, value.interest) + 4)));
    value.assist = 0;
}

// Once per distinct family when a manual refresh discards a real opportunity.
pub fn skipped(self: *Self, family: u32) void {
    const value = self.ensure(family) orelse return;
    value.interest = @intCast(@max(-4, @as(i16, value.interest) - 2));
    value.assist = 0;
}

// Selling only one of several held copies does not call this hook.
pub fn soldOut(self: *Self, family: u32) void {
    const value = self.ensure(family) orelse return;
    value.interest = -2;
    value.assist = 0;
}

pub fn resetAssist(self: *Self, family: u32) void {
    if (self.mutable(family)) |value| value.assist = 0;
}

// Exactly once per accepted natural node, never for a reconnect or reroll.
pub fn advanceNode(self: *Self) void {
    for (&self.entries) |*value| {
        if (value.interest > 0) value.interest -= 1 else if (value.interest < 0) value.interest += 1;
        if (value.interest == 0 and value.assist == 0) value.* = .{};
    }
}

// Observe the final ordinary identities as one shelf, after all replacements.
// Locked cells, poems and forced-cost draws are absent from new_visible.
// Seeing a family clears only its own assist. At least one new same-cost cell
// without it adds at most one quarter unit, capped at two; duplicates do not
// multiply either evidence. Rejected targets receive no absence assistance.
pub fn observeShelf(self: *Self, targets: []const Target, new_visible: []const Visible) void {
    for (new_visible) |visible| self.resetAssist(visible.family);
    for (targets, 0..) |target, index| {
        if (target.family == 0 or target.cost == 0 or target.cost > 5) continue;
        var duplicate = false;
        for (targets[0..index]) |previous| if (previous.family == target.family) {
            duplicate = true;
            break;
        };
        if (duplicate) continue;
        if (self.mutable(target.family)) |value| {
            if (value.cost != 0 and value.cost != target.cost) value.assist = 0;
            value.cost = target.cost;
        }
        const score = self.interest(target.family);
        if (score < 0 or (!target.held and score == 0)) {
            self.resetAssist(target.family);
            continue;
        }
        const value = self.ensure(target.family) orelse continue;
        value.cost = target.cost;
        var seen = false;
        var same_cost = false;
        for (new_visible) |visible| {
            seen = seen or visible.family == target.family;
            same_cost = same_cost or visible.cost == target.cost;
        }
        if (seen or !same_cost) continue;
        value.assist = @min(2, value.assist + 1);
    }
}
