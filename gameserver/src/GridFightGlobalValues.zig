//! Preserve the client GlobalValueMap across battle results and later entries.
const std = @import("std");
const ManagedString = @import("protocol").ManagedString;
const Grid = @import("protocol").client.grid_fight_battle;
const Preparation = @import("protocol").client.grid_fight;
const Pve = @import("protocol").client.pve_battle_result;

pub const Entry = struct {
    key: []const u8,
    value: u32,
};

fn appendOwned(values: *std.ArrayList(Entry), key: []const u8, value: u32) !void {
    const owned_key = try values.allocator.dupe(u8, key);
    errdefer values.allocator.free(owned_key);
    try values.append(.{ .key = owned_key, .value = value });
}

pub fn deinit(values: *std.ArrayList(Entry)) void {
    for (values.items) |entry| values.allocator.free(entry.key);
    values.deinit();
}

pub fn clone(a: std.mem.Allocator, values: []const Entry) !std.ArrayList(Entry) {
    var result = std.ArrayList(Entry).init(a);
    errdefer deinit(&result);
    for (values) |entry| try appendOwned(&result, entry.key, entry.value);
    return result;
}

// C961BB4 calls HMPDCLHIPHI(..., true): its output contains the complete
// current dictionary. Replacing it also preserves explicit zeroes and clears.
pub fn replaceUploaded(values: *std.ArrayList(Entry), uploaded: []const Pve.MGMJOPHJCNL.ABHLIFEAGIGEntry) !void {
    var replacement = std.ArrayList(Entry).init(values.allocator);
    errdefer deinit(&replacement);
    for (uploaded) |entry| try appendOwned(&replacement, entry.key.getSlice(), entry.value);
    deinit(values);
    values.* = replacement;
}

pub fn getValue(values: []const Entry, key: []const u8) u32 {
    for (values) |entry| if (std.mem.eql(u8, entry.key, key)) return entry.value;
    return 0;
}

pub fn setValue(values: *std.ArrayList(Entry), key: []const u8, new_value: u32) !void {
    for (values.items) |*entry| {
        if (!std.mem.eql(u8, entry.key, key)) continue;
        entry.value = new_value;
        return;
    }
    try appendOwned(values, key, new_value);
}

// Both preparation and battle protobuf maps own their copies of the saved keys.
fn appendProperties(values: []const Entry, properties: anytype) !void {
    const Property = std.meta.Child(@TypeOf(properties.items));
    for (values) |entry| {
        const row = Property{
            .key = try ManagedString.copy(entry.key, properties.allocator),
            .value = entry.value,
        };
        properties.append(row) catch |err| {
            row.deinit();
            return err;
        };
    }
}

// Native156FD5DE loads OJCBOMCCPDB#20 into the battle GlobalValueMap.
pub fn appendBattle(values: []const Entry, grid: *Grid.GridFightInfo) !void {
    try appendProperties(values, &grid.ABHLIFEAGIG);
}

// Server-owned entry values replace stale uploaded copies without changing
// unrelated client-maintained counters. The outgoing map owns new keys.
pub fn setBattleProperty(grid: *Grid.GridFightInfo, key: []const u8, value: u32) !void {
    for (grid.ABHLIFEAGIG.items) |*entry| {
        if (!std.mem.eql(u8, entry.key.getSlice(), key)) continue;
        entry.value = value;
        return;
    }
    const owned_key = try ManagedString.copy(key, grid.ABHLIFEAGIG.allocator);
    errdefer owned_key.deinit();
    try grid.ABHLIFEAGIG.append(.{ .key = owned_key, .value = value });
}

// Component#4 -> FIIJNPBFJBG#5 restores the preparation ContextValue.
pub fn appendContext(values: []const Entry, context: *Preparation.ContextValue) !void {
    try appendProperties(values, &context.global_values);
}

// BAC95A0 merges Update#899 values into the preparation context. Keep the
// latest value per key in each source; this notification never awards stars.
pub fn appendUpdate(source: *Preparation.UpdateSource, key: []const u8, value: u32) !void {
    var target: ?*Preparation.GlobalValueUpdate = null;
    for (source.updates.items) |*update| {
        if (update.get_payload_ptr(.global_values)) |current| {
            target = current;
            break;
        }
    }
    if (target == null) {
        try source.updates.append(.{ .payload = .{ .global_values = Preparation.GlobalValueUpdate.init(source.updates.allocator) } });
        target = source.updates.items[source.updates.items.len - 1].get_payload_ptr(.global_values).?;
    }
    const values = &target.?.values;
    for (values.items) |*entry| {
        if (std.mem.eql(u8, entry.key.getSlice(), key)) {
            entry.value = value;
            return;
        }
    }
    const owned_key = try ManagedString.copy(key, values.allocator);
    errdefer owned_key.deinit();
    try values.append(.{ .key = owned_key, .value = value });
}

pub fn appendChanges(source: *Preparation.UpdateSource, before: []const Entry, after: []const Entry) !void {
    for (after) |entry| {
        if (entry.value != getValue(before, entry.key)) try appendUpdate(source, entry.key, entry.value);
    }
    // Uploads are complete dictionaries; a removed nonzero value must also
    // clear its old preparation value through the incremental protocol.
    for (before) |entry| {
        if (entry.value != 0 and getValue(after, entry.key) == 0) try appendUpdate(source, entry.key, 0);
    }
}
