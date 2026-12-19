//! Owned per-run equipment watch list, shared by deltas, snapshots and saves.
const std = @import("std");
const wire = @import("protocol").client.grid_fight;
const A = std.mem.Allocator;
const Self = @This();

pub const Entry = struct {
    source: u32 = 0,
    member_id: u32 = 0,
    priority: u32 = 0,
    equipment_ids: []const u32 = &.{},
    finished_ids: []const u32 = &.{},

    fn clone(self: Entry, a: A) !Entry {
        const equipment_ids = try a.dupe(u32, self.equipment_ids);
        errdefer a.free(equipment_ids);
        return .{ .source = self.source, .member_id = self.member_id, .priority = self.priority, .equipment_ids = equipment_ids, .finished_ids = try a.dupe(u32, self.finished_ids) };
    }
    fn deinit(self: Entry, a: A) void {
        a.free(self.equipment_ids);
        a.free(self.finished_ids);
    }
};

allocator: ?A = null,
entries: std.ArrayListUnmanaged(Entry) = .{},

pub fn deinit(self: *Self) void {
    if (self.allocator) |a| {
        for (self.entries.items) |entry| entry.deinit(a);
        self.entries.deinit(a);
    }
    self.* = .{};
}
pub fn restore(a: A, rows: []const Entry) !Self {
    var result = Self{ .allocator = a };
    errdefer result.deinit();
    for (rows) |row| {
        const owned = try row.clone(a);
        result.entries.append(a, owned) catch |err| {
            owned.deinit(a);
            return err;
        };
    }
    return result;
}
pub fn clone(self: *const Self) !Self {
    return restore(self.allocator orelse return .{}, self.entries.items);
}

pub fn apply(self: *Self, a: A, request: wire.UpdateEquipTrackCsReq) !void {
    if (self.allocator == null) self.allocator = a;
    const owner = self.allocator.?;
    // A nonzero source replaces that source's batch; source0 edits keyed rows.
    if (@intFromEnum(request.source) != 0) {
        var index: usize = 0;
        while (index < self.entries.items.len) {
            if (self.entries.items[index].source == @intFromEnum(request.source)) self.entries.orderedRemove(index).deinit(owner) else index += 1;
        }
    }
    for (request.tracks.items) |row| {
        var found: ?usize = null;
        for (self.entries.items, 0..) |entry, index| {
            if (entry.source == @intFromEnum(row.source) and entry.member_id == row.member_id) {
                found = index;
                break;
            }
        }
        if (!row.enabled) {
            if (found) |index| self.entries.orderedRemove(index).deinit(owner);
            continue;
        }
        const entry = try (Entry{ .source = @intCast(@intFromEnum(row.source)), .member_id = row.member_id, .priority = row.priority, .equipment_ids = row.equipment_ids.items, .finished_ids = row.finished_ids.items }).clone(owner);
        if (found) |index| {
            self.entries.items[index].deinit(owner);
            self.entries.items[index] = entry;
        } else self.entries.append(owner, entry) catch |err| {
            entry.deinit(owner);
            return err;
        };
    }
}

// A delta must explicitly clear removed keys; omitting them only works in a snapshot.
pub fn appendUpdate(self: *const Self, a: A, previous: *const Self, target: *std.ArrayList(wire.EquipTrack)) !void {
    for (previous.entries.items) |row| {
        const retained = for (self.entries.items) |current| {
            if (current.source == row.source and current.member_id == row.member_id) break true;
        } else false;
        if (retained) continue;
        var cleared = wire.EquipTrack.init(a);
        errdefer cleared.deinit();
        cleared.source = @enumFromInt(row.source);
        cleared.member_id = row.member_id;
        try target.append(cleared);
    }
    try self.appendSnapshot(a, target);
}

pub fn appendSnapshot(self: *const Self, a: A, target: *std.ArrayList(wire.EquipTrack)) !void {
    for (self.entries.items) |row| {
        var entry = wire.EquipTrack.init(a);
        errdefer entry.deinit();
        entry.source = @enumFromInt(row.source);
        entry.member_id = row.member_id;
        entry.priority = row.priority;
        try entry.equipment_ids.appendSlice(row.equipment_ids);
        try entry.finished_ids.appendSlice(row.finished_ids);
        try target.append(entry);
    }
}
