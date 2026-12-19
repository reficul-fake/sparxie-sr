//! Per-run shop randomness, copied by transactions and saved with Active.
const std = @import("std");
const Self = @This();
pub const batch_size = 12;
weights: [5]u32 = .{ 0, 0, 0, 0, 0 },
points: [batch_size]f64 = [_]f64{0} ** batch_size,
cursor: usize = batch_size,
intent: @import("GridFightShopIntent.zig") = .{},

pub fn rarity(self: *Self, random: std.Random, weights: [5]u32) u32 {
    if (self.cursor == batch_size or !std.mem.eql(u32, &self.weights, &weights)) {
        self.weights = weights;
        for (&self.points, 0..) |*point, index| {
            point.* = (@as(f64, @floatFromInt(index)) + random.float(f64)) / batch_size;
        }
        random.shuffle(f64, &self.points);
        self.cursor = 0;
    }
    var total: u32 = 0;
    for (weights) |weight| total += weight;
    var ticket = self.points[self.cursor] * @as(f64, @floatFromInt(total));
    self.cursor += 1;
    for (weights, 1..) |weight, cost| {
        if (ticket < @as(f64, @floatFromInt(weight))) return @intCast(cost);
        ticket -= @as(f64, @floatFromInt(weight));
    }
    unreachable; // Caller has already established a nonempty eligible pool.
}
