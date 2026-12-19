const std = @import("std");
const wire = @import("protocol").client.grid_fight;

// The plan has at most four entries. Keep its order; removal is a value-only
// flag set copied by Active snapshots and the ordinary reflected save.
pub const State = struct {
    removed_mask: u4 = 0,
    crafted_chapters: u3 = 0,
};

fn slotBit(index: usize) u4 {
    return @as(u4, 1) << @as(u2, @intCast(index));
}

fn effectiveMask(current: anytype) u4 {
    var mask = current.affix_effects.removed_mask;
    if (current.removed_affix_id != 0) {
        for (current.affix_plan.ids[0..current.affix_plan.count], 0..) |id, index| {
            if (id == current.removed_affix_id) mask |= slotBit(index);
        }
    }
    return mask;
}

pub fn isRemovedAt(current: anytype, index: usize) bool {
    if (index >= current.affix_plan.count or index >= 4) return false;
    return effectiveMask(current) & slotBit(index) != 0;
}

pub fn isRemoved(current: anytype, id: u32) bool {
    for (current.affix_plan.ids[0..current.affix_plan.count], 0..) |candidate, index| {
        if (candidate == id and isRemovedAt(current, index)) return true;
    }
    return false;
}

pub fn isActive(current: anytype, id: u32) bool {
    return std.mem.indexOfScalar(u32, current.affix_plan.ids[0..current.affix_plan.count], id) != null and !isRemoved(current, id);
}

// Affix4018 EffectParamList=[8,1]. This penalty is independent of discounts
// or the strategy that replaces the normal purchase price with HP.
pub fn buyExpPenalty(current: anytype) u32 {
    return if (current.level >= 8 and isActive(current, 4018)) 1 else 0;
}

// Affix4020 adds its own20-HP loss on top of the division's BeginInjury rule.
pub fn startingHpPenalty(selected_ids: []const u32) u32 {
    return if (std.mem.indexOfScalar(u32, selected_ids, 4020) != null) 20 else 0;
}

pub const CraftResult = struct { item_id: u32, chapter_bit: u3 = 0 };

// Affix4019: the first successfully crafted advanced item in each chapter
// rolls50% for ordinary Trash352101. Commit chapter_bit only after creation;
// validation failures must not consume the chapter's first craft.
pub fn craftResult(current: anytype, random: std.Random, item_id: u32) !CraftResult {
    if (!isActive(current, 4019) or !std.mem.eql(u8, (try current.equipment_rules.equipment(item_id)).EquipCategory, "Craftable"))
        return .{ .item_id = item_id };
    const bit = @as(u3, 1) << @as(u2, @intCast(current.initial.node.chapter_id - 1));
    if (current.affix_effects.crafted_chapters & bit != 0) return .{ .item_id = item_id };
    return .{ .item_id = if (random.float(f64) < 0.5) 352101 else item_id, .chapter_bit = bit };
}

fn applyIndex(current: anytype, index: usize, source: *wire.UpdateSource) !?u32 {
    if (isRemovedAt(current, index)) return null;
    const id = current.affix_plan.ids[index];
    const mask = effectiveMask(current) | slotBit(index);
    // Allocate the native delta before changing either state representation.
    try source.updates.append(.{ .payload = .{ .affix = .{ .affix_id = id, .removed = true } } });
    current.affix_effects.removed_mask = mask;
    // Preserve the old field as the first removed ID for old saves/consumers.
    if (current.removed_affix_id == 0) current.removed_affix_id = id;
    return id;
}

// Reservoir membership is frozen from the remaining entries, and a uniform
// ticket selects one remaining index. The source kind/args belong to the caller.
pub fn applyRandom(current: anytype, random: std.Random, source: *wire.UpdateSource) !?u32 {
    var candidates: [4]usize = undefined;
    var count: usize = 0;
    for (0..current.affix_plan.count) |index| {
        if (isRemovedAt(current, index)) continue;
        candidates[count] = index;
        count += 1;
    }
    if (count == 0) return null;
    return applyIndex(current, candidates[random.uintLessThan(usize, count)], source);
}

pub fn applyRightmost(current: anytype, source: *wire.UpdateSource) !?u32 {
    var index = current.affix_plan.count;
    while (index != 0) {
        index -= 1;
        if (!isRemovedAt(current, index)) return applyIndex(current, index, source);
    }
    return null;
}

test "GridFight affix random and rightmost removals compose with legacy state without repeat or partial commit" {
    const Fixture = struct {
        affix_effects: State = .{},
        removed_affix_id: u32 = 0,
        affix_plan: struct {
            ids: [4]u32 = .{ 1001, 2001, 3001, 4001 },
            count: usize = 4,
        } = .{},
    };
    const a = std.testing.allocator;
    var prng = std.Random.DefaultPrng.init(146260601);
    for ([_]bool{ true, false }) |random_first| {
        var current = Fixture{};
        const original_ids = current.affix_plan.ids;
        var portal = wire.UpdateSource.init(a);
        defer portal.deinit();
        portal.source_kind = @enumFromInt(11);
        try portal.source_args.append(146);
        var augment = wire.UpdateSource.init(a);
        defer augment.deinit();
        augment.source_kind = @enumFromInt(10);
        try augment.source_args.append(260601);
        var random_id: u32 = undefined;
        var rightmost_id: u32 = undefined;
        if (random_first) {
            random_id = (try applyRandom(&current, prng.random(), &portal)).?;
            rightmost_id = (try applyRightmost(&current, &augment)).?;
            try std.testing.expectEqual(@as(u32, if (random_id == 4001) 3001 else 4001), rightmost_id);
            try std.testing.expectEqual(random_id, current.removed_affix_id);
        } else {
            rightmost_id = (try applyRightmost(&current, &augment)).?;
            random_id = (try applyRandom(&current, prng.random(), &portal)).?;
            try std.testing.expectEqual(@as(u32, 4001), rightmost_id);
            try std.testing.expectEqual(rightmost_id, current.removed_affix_id);
        }
        try std.testing.expect(random_id != rightmost_id);
        try std.testing.expect(isRemoved(&current, random_id));
        try std.testing.expect(isRemoved(&current, rightmost_id));
        try std.testing.expectEqual(@as(usize, 1), portal.updates.items.len);
        try std.testing.expectEqual(@as(usize, 1), augment.updates.items.len);
        try std.testing.expectEqual(random_id, portal.updates.items[0].get_payload(.affix).?.affix_id);
        try std.testing.expectEqual(rightmost_id, augment.updates.items[0].get_payload(.affix).?.affix_id);
        try std.testing.expect(portal.updates.items[0].get_payload(.affix).?.removed);
        try std.testing.expect(augment.updates.items[0].get_payload(.affix).?.removed);
        const first_id = current.removed_affix_id;
        var rest = wire.UpdateSource.init(a);
        defer rest.deinit();
        while (try applyRightmost(&current, &rest)) |_| {}
        try std.testing.expectEqual(@as(usize, 2), rest.updates.items.len);
        try std.testing.expectEqual(@as(u4, 0b1111), current.affix_effects.removed_mask);
        try std.testing.expectEqual(first_id, current.removed_affix_id);
        try std.testing.expectEqual(@as(?u32, null), try applyRandom(&current, prng.random(), &portal));
        try std.testing.expectEqual(@as(?u32, null), try applyRightmost(&current, &augment));
        try std.testing.expectEqual(@as(usize, 1), portal.updates.items.len);
        try std.testing.expectEqual(@as(usize, 1), augment.updates.items.len);
        try std.testing.expectEqualSlices(u32, &original_ids, &current.affix_plan.ids);
    }

    // Old sessions have only the first removed ID. Reads honor it without
    // changing state; a successful later removal migrates its bit into the mask.
    var legacy = Fixture{ .removed_affix_id = 2001 };
    var source = wire.UpdateSource.init(a);
    defer source.deinit();
    try std.testing.expect(isRemovedAt(&legacy, 1));
    try std.testing.expect(isRemoved(&legacy, 2001));
    try std.testing.expectEqual(@as(u4, 0), legacy.affix_effects.removed_mask);
    try std.testing.expectEqual(@as(?u32, 4001), try applyRightmost(&legacy, &source));
    const chosen = (try applyRandom(&legacy, prng.random(), &source)).?;
    try std.testing.expect(chosen != 2001 and chosen != 4001);
    _ = try applyRightmost(&legacy, &source);
    try std.testing.expectEqual(@as(u4, 0b1111), legacy.affix_effects.removed_mask);
    try std.testing.expectEqual(@as(u32, 2001), legacy.removed_affix_id);
    try std.testing.expectEqual(@as(usize, 3), source.updates.items.len);
    try std.testing.expectEqual(@as(?u32, null), try applyRightmost(&legacy, &source));
    try std.testing.expectEqual(@as(?u32, null), try applyRandom(&legacy, prng.random(), &source));
    try std.testing.expect(!isRemovedAt(&legacy, 4));
    try std.testing.expect(!isRemoved(&legacy, 9999));

    // A failed append must not reserve a slot or initialize the old scalar.
    var failure = std.testing.FailingAllocator.init(a, .{ .fail_index = 0 });
    var failed_source = wire.UpdateSource.init(failure.allocator());
    defer failed_source.deinit();
    var fresh = Fixture{};
    try std.testing.expectError(error.OutOfMemory, applyRightmost(&fresh, &failed_source));
    try std.testing.expectEqual(@as(u4, 0), fresh.affix_effects.removed_mask);
    try std.testing.expectEqual(@as(u32, 0), fresh.removed_affix_id);
    try std.testing.expectEqual(@as(usize, 0), failed_source.updates.items.len);

    var empty = Fixture{};
    empty.affix_plan.count = 0;
    try std.testing.expectEqual(@as(?u32, null), try applyRightmost(&empty, &source));
    try std.testing.expectEqual(@as(?u32, null), try applyRandom(&empty, prng.random(), &source));
}
