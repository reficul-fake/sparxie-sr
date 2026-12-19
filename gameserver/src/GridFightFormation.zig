const std = @import("std");
const Self = @This();

pub const slot_count = 10;

// GridFightGameFormation.Serialize produces a versioned client byte stream.
// The server owns and returns it unchanged; this is a saved recommendation,
// not the current game's owned roles or board positions.
pub const Entry = struct {
    slot: u32,
    title: []const u8 = "",
    description: []const u8 = "",
    data: []const u8 = "",
    from_ref_id: []const u8 = "",

    fn clone(self: Entry, a: std.mem.Allocator) !Entry {
        const title = try a.dupe(u8, self.title);
        errdefer a.free(title);
        const description = try a.dupe(u8, self.description);
        errdefer a.free(description);
        const data = try a.dupe(u8, self.data);
        errdefer a.free(data);
        const from_ref_id = try a.dupe(u8, self.from_ref_id);
        errdefer a.free(from_ref_id);
        return .{ .slot = self.slot, .title = title, .description = description, .data = data, .from_ref_id = from_ref_id };
    }

    fn deinit(self: Entry, a: std.mem.Allocator) void {
        a.free(self.title);
        a.free(self.description);
        a.free(self.data);
        a.free(self.from_ref_id);
    }
};

allocator: ?std.mem.Allocator = null,
slots: [slot_count]?Entry = [_]?Entry{null} ** slot_count,
applied_slot: u32 = 0,

fn slotIndex(slot: u32) !usize {
    if (slot < 1 or slot > slot_count) return error.InvalidGridFightFormationSlot;
    return slot - 1;
}

// The first save must pass Session.allocator, not the handler's request arena.
// Every request field is duplicated before replacing the previous saved entry.
pub fn save(self: *Self, a: std.mem.Allocator, entry: Entry) !*const Entry {
    const index = try slotIndex(entry.slot);
    const owned_allocator = self.allocator orelse a;
    const copy = try entry.clone(owned_allocator);
    if (self.slots[index]) |previous| previous.deinit(owned_allocator);
    self.allocator = owned_allocator;
    self.slots[index] = copy;
    return &self.slots[index].?;
}

pub fn get(self: *const Self, slot: u32) !?*const Entry {
    const index = try slotIndex(slot);
    if (self.slots[index]) |*entry| return entry;
    return null;
}

pub fn delete(self: *Self, slot: u32) !void {
    const index = try slotIndex(slot);
    if (self.slots[index]) |previous| previous.deinit(self.allocator.?);
    self.slots[index] = null;
    if (self.applied_slot == slot) self.applied_slot = 0;
}

// Native ApplyFormation/UnApplyFormation use enum values1/2 in CCGJDDBKIDE.
// This only changes the saved recommendation; it does not grant team members.
pub fn setApplied(self: *Self, operation: u32, slot: u32) !void {
    _ = try slotIndex(slot);
    switch (operation) {
        1 => {
            if (try self.get(slot) == null) return error.MissingGridFightFormation;
            self.applied_slot = slot;
        },
        2 => {
            if (self.applied_slot == slot) self.applied_slot = 0;
        },
        else => return error.InvalidGridFightFormationOperation,
    }
}

pub fn deinit(self: *Self) void {
    if (self.allocator) |a| {
        for (self.slots) |entry| if (entry) |owned| owned.deinit(a);
    }
    self.* = .{};
}
