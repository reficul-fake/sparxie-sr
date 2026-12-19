const std = @import("std");
const Rules = @import("GridFightRoleRules.zig");
const Merge = @import("GridFightRoleMerge.zig");
const Role = Merge.Role;

fn role(uid: u32, id: u32, star: u32, pos: u32) Role {
    return .{ .uid = uid, .role_id = id, .star = star, .pos_index = pos };
}

test "GridFight merge preserves deployed UID and emits a complete three-to-one step" {
    const a = std.testing.allocator;
    var rules = try Rules.load(a, "../resources", 1);
    defer rules.deinit();
    const result = try Merge.plan(&rules, &.{
        role(100, 1001, 1, 14),
        role(101, 1001, 1, 1),
    }, role(102, 1001, 1, 15), .{ .equipment_counts = &.{.{ .uid = 100, .count = 3 }} });
    try std.testing.expectEqual(@as(usize, 1), result.count);
    try std.testing.expectEqual(@as(usize, 1), result.step_count);
    try std.testing.expectEqual(@as(u32, 101), result.result.uid);
    try std.testing.expectEqual(@as(u32, 1), result.result.pos_index);
    try std.testing.expectEqual(@as(u32, 2), result.result.star);
    try std.testing.expect(!result.incoming_added);
    try std.testing.expectEqualSlices(u32, &.{ 102, 100 }, &result.steps[0].removed);
}

test "GridFight merge cascades a virtual full-bench arrival through every available star" {
    const a = std.testing.allocator;
    var rules = try Rules.load(a, "../resources", 1);
    defer rules.deinit();
    const result = try Merge.plan(&rules, &.{
        role(100, 1001, 1, 14), role(101, 1001, 1, 15),
        role(102, 1001, 2, 16), role(103, 1001, 2, 17),
        role(104, 1001, 3, 18), role(105, 1001, 3, 2),
    }, role(106, 1001, 1, 0), .{});
    try std.testing.expectEqual(@as(usize, 3), result.step_count);
    try std.testing.expectEqual(@as(usize, 1), result.count);
    try std.testing.expectEqual(@as(u32, 105), result.result.uid);
    try std.testing.expectEqual(@as(u32, 4), result.result.star);
    try std.testing.expectEqual(@as(u32, 2), result.result.pos_index);
    try std.testing.expect(!result.incoming_added);
    // Every intermediate survivor becomes an actual input to the next step.
    try std.testing.expectEqual(result.steps[0].survivor.uid, result.steps[1].inputs[0].uid);
    try std.testing.expectEqual(result.steps[1].survivor.uid, result.steps[2].inputs[0].uid);
    try std.testing.expectError(error.GridFightBenchFull, Merge.plan(&rules, &.{role(100, 1001, 1, 14)}, role(101, 1001, 1, 0), .{}));
}

test "GridFight merge keeps complete role identity and authored star exceptions" {
    const a = std.testing.allocator;
    var rules = try Rules.load(a, "../resources", 1);
    defer rules.deinit();
    try std.testing.expectEqual(@as(u32, 4), rules.get(1001).?.max_star);
    try std.testing.expectEqual(@as(u32, 3), rules.get(12041).?.max_star);
    try std.testing.expectEqual(@as(u32, 1), rules.get(12041).?.rarity);
    try std.testing.expectEqual(rules.get(11011).?.avatar_id, rules.get(11012).?.avatar_id);
    const variants = try Merge.plan(&rules, &.{
        role(100, 11011, 1, 1), role(101, 11012, 1, 14),
    }, role(102, 11011, 1, 15), .{});
    try std.testing.expectEqual(@as(usize, 0), variants.step_count);
    try std.testing.expectEqual(@as(usize, 3), variants.count);
    const capped = try Merge.plan(&rules, &.{
        role(100, 12041, 3, 1), role(101, 12041, 3, 14),
    }, role(102, 12041, 3, 15), .{});
    try std.testing.expectEqual(@as(usize, 0), capped.step_count);
    try std.testing.expect(capped.incoming_added);
}

test "GridFight merge prefers an equipped bench copy and plans attachment transfers without mutation" {
    const a = std.testing.allocator;
    var rules = try Rules.load(a, "../resources", 1);
    defer rules.deinit();
    const owned = [_]Role{ role(100, 1001, 1, 14), role(101, 1001, 1, 15) };
    const result = try Merge.plan(&rules, &owned, role(102, 1001, 1, 16), .{
        .equipment_counts = &.{ .{ .uid = 100, .count = 1 }, .{ .uid = 101, .count = 2 } },
    });
    try std.testing.expectEqual(@as(u32, 101), result.result.uid);
    try std.testing.expectEqual(@as(u32, 1), owned[1].star);
    try std.testing.expectEqualSlices(u32, &.{ 102, 100 }, &result.steps[0].removed);
    try std.testing.expect(rules.get(1003).?.expert);
    const expert_gate = rules.unlockPoint(1003, false).?;
    try std.testing.expectEqual(@as(u32, 1), expert_gate.chapter_id);
    try std.testing.expectEqual(@as(u32, 1), expert_gate.section_id);
    try std.testing.expect(!expert_gate.reached(1, 0));
    try std.testing.expect(expert_gate.reached(1, 1));
    try std.testing.expect(rules.unlockPoint(1001, false) == null);
    try std.testing.expect(!rules.get(1003).?.ordinary_pool);
}
