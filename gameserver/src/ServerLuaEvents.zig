//! Small server-wide history: Lua output survives individual KCP sessions.
const std = @import("std");
pub const Kind = enum { log, @"error", load, unload, reload, enable, disable, eval };
pub const Event = struct {
    sequence: u64,
    unix_ms: i64,
    peer: ?[]const u8,
    kind: Kind,
    message: []const u8,
};
var mutex: std.Thread.Mutex = .{};
var allocator: ?std.mem.Allocator = null;
var records: std.ArrayListUnmanaged(Event) = .{};
var sequence: u64 = 0;
const capacity = 128;

pub fn init(a: std.mem.Allocator) void {
    allocator = a;
}

pub fn add(peer: ?std.net.Address, kind: Kind, text: []const u8) void {
    mutex.lock();
    defer mutex.unlock();
    const a = allocator orelse return;
    const message = a.dupe(u8, text) catch return;
    const address = if (peer) |value| std.fmt.allocPrint(a, "{}", .{value}) catch {
        a.free(message);
        return;
    } else null;
    if (records.items.len == capacity) {
        const old = records.orderedRemove(0);
        a.free(old.message);
        if (old.peer) |value| a.free(value);
    }
    sequence += 1;
    records.append(a, .{ .sequence = sequence, .unix_ms = std.time.milliTimestamp(), .peer = address, .kind = kind, .message = message }) catch {
        a.free(message);
        if (address) |value| a.free(value);
    };
}

pub fn latest() u64 {
    mutex.lock();
    defer mutex.unlock();
    return sequence;
}

// The request arena owns the returned strings, independent of later ring updates.
pub fn snapshot(a: std.mem.Allocator, after: u64) ![]Event {
    mutex.lock();
    defer mutex.unlock();
    var result = std.ArrayList(Event).init(a);
    for (records.items) |record| {
        if (record.sequence <= after) continue;
        try result.append(.{
            .sequence = record.sequence,
            .unix_ms = record.unix_ms,
            .kind = record.kind,
            .peer = if (record.peer) |peer| try a.dupe(u8, peer) else null,
            .message = try a.dupe(u8, record.message),
        });
    }
    return result.toOwnedSlice();
}
