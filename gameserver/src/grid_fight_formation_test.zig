const std = @import("std");
const Formation = @import("GridFightFormation.zig");

test "GridFight formation owns opaque request data across arena disposal and overwrite" {
    const a = std.testing.allocator;
    var state = Formation{};
    defer state.deinit();
    {
        var arena = std.heap.ArenaAllocator.init(a);
        defer arena.deinit();
        const request_allocator = arena.allocator();
        _ = try state.save(a, .{
            .slot = 1,
            .title = try request_allocator.dupe(u8, "saved title"),
            .description = try request_allocator.dupe(u8, "early/mid/final are client serialized"),
            .data = try request_allocator.dupe(u8, &.{ 0x00, 0xff, 0x83, 0x01 }),
            .from_ref_id = try request_allocator.dupe(u8, "local-ref"),
        });
    }
    const first = (try state.get(1)).?;
    try std.testing.expectEqualStrings("saved title", first.title);
    try std.testing.expectEqualSlices(u8, &.{ 0x00, 0xff, 0x83, 0x01 }, first.data);
    try std.testing.expectEqualStrings("local-ref", first.from_ref_id);
    try state.setApplied(1, 1);
    _ = try state.save(a, .{ .slot = 1, .title = "replacement", .data = &.{ 0x03, 0x04 } });
    try std.testing.expectEqualStrings("replacement", (try state.get(1)).?.title);
    try std.testing.expectEqualSlices(u8, &.{ 0x03, 0x04 }, (try state.get(1)).?.data);
    try std.testing.expectEqual(@as(u32, 1), state.applied_slot);
    _ = try state.save(a, .{ .slot = 10, .title = "last slot", .data = &.{0x05} });
    try state.delete(1);
    try std.testing.expect(try state.get(1) == null);
    try std.testing.expectEqual(@as(u32, 0), state.applied_slot);
    try std.testing.expectEqualStrings("last slot", (try state.get(10)).?.title);
}

test "GridFight formation applied recommendation follows save unapply and delete" {
    const a = std.testing.allocator;
    var state = Formation{};
    defer state.deinit();
    try std.testing.expectError(error.MissingGridFightFormation, state.setApplied(1, 2));
    _ = try state.save(a, .{ .slot = 2, .title = "two", .data = &.{ 0x80, 0x02 } });
    _ = try state.save(a, .{ .slot = 3, .title = "three", .data = &.{0x03} });
    try state.setApplied(1, 2);
    try std.testing.expectEqual(@as(u32, 2), state.applied_slot);
    try state.setApplied(2, 2);
    try std.testing.expectEqual(@as(u32, 0), state.applied_slot);
    try state.setApplied(1, 3);
    try state.delete(2);
    try std.testing.expectEqual(@as(u32, 3), state.applied_slot);
    try state.delete(3);
    try std.testing.expectEqual(@as(u32, 0), state.applied_slot);
}
