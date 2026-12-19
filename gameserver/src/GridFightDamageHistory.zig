//! One frozen 8429 statistics message per finished battle. The history belongs
//! to the session, outside the board snapshots cloned for shop and role edits.
const std = @import("std");
const client = @import("protocol").client;
const Battle = client.grid_fight_battle;
const Record = client.grid_fight.SettleRecord;
const Self = @This();
const Allocator = std.mem.Allocator;

pub const Entry = struct {
    battle_id: u32,
    chapter_id: u32,
    section_id: u32,
    statistics: []const u8,
};

entries: std.ArrayListUnmanaged(Entry) = .{},

pub fn deinit(self: *Self, a: Allocator) void {
    self.truncate(a, 0);
    self.entries.deinit(a);
    self.* = .{};
}

pub fn truncate(self: *Self, a: Allocator, count: usize) void {
    for (self.entries.items[count..]) |entry| a.free(entry.statistics);
    self.entries.shrinkRetainingCapacity(count);
}

pub fn restore(self: *Self, a: Allocator, saved: []const Entry) !void {
    try self.entries.ensureUnusedCapacity(a, saved.len);
    for (saved) |entry| {
        var copy = entry;
        copy.statistics = try a.dupe(u8, entry.statistics);
        self.entries.appendAssumeCapacity(copy);
    }
}

pub fn capture(self: *Self, a: Allocator, battle_id: u32, result: *const Battle.EndBattleStageNotify) !void {
    const stats = result.statistics orelse return;
    if (self.entries.getLastOrNull()) |last| if (last.battle_id == battle_id) return;
    try self.entries.ensureUnusedCapacity(a, 1);
    self.entries.appendAssumeCapacity(.{
        .battle_id = battle_id,
        .chapter_id = result.chapter_id,
        .section_id = result.section_id,
        .statistics = try stats.encode(a),
    });
}

// Keep the strongest appearance of each role, including its equipment from
// that fight. A later sale or change of lineup must not erase earlier damage.
fn mergeRoles(a: Allocator, record: *Record, rows: []const Battle.ResultRoleDamage) !void {
    try record.role_damage.ensureUnusedCapacity(rows.len);
    for (rows) |row| {
        for (record.role_damage.items) |*total| {
            if (total.role_id != row.role_id) continue;
            const sum = total.damage + row.damage;
            if (row.star >= total.star) {
                const replacement = try row.dupe(a);
                total.deinit();
                total.* = replacement;
            }
            total.damage = sum;
            break;
        } else record.role_damage.appendAssumeCapacity(try row.dupe(a));
    }
}

fn sortByDamage(comptime T: type, rows: []T) void {
    std.mem.sort(T, rows, {}, struct {
        fn more(_: void, left: T, right: T) bool {
            return left.damage > right.damage;
        }
    }.more);
}

pub fn fillRecord(self: *const Self, a: Allocator, record: *Record) !void {
    for (self.entries.items) |entry| {
        const stats = try Battle.ResultStatistics.decode(entry.statistics, a);
        defer stats.deinit();
        try mergeRoles(a, record, stats.roles.items);
        for (stats.traits.items) |row| {
            for (record.trait_damage.items) |*total| {
                if (total.trait_id != row.trait_id) continue;
                total.damage += row.damage;
                total.layer = @max(total.layer, row.layer);
                break;
            } else try record.trait_damage.append(row);
        }
        for (stats.augments.items) |row| {
            for (record.augment_damage.items) |*total| {
                if (total.augment_id != row.augment_id) continue;
                total.damage += row.damage;
                total.LEOIDKJCJML += row.LEOIDKJCJML;
                break;
            } else try record.augment_damage.append(row);
        }
    }
    sortByDamage(Battle.ResultRoleDamage, record.role_damage.items);
    sortByDamage(Battle.ResultTraitDamage, record.trait_damage.items);
    sortByDamage(Battle.ResultAugmentDamage, record.augment_damage.items);
}
