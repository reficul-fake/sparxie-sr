//! Augment332201: frozen run equipment pool and the next run's inheritance.
const std = @import("std");
const wire = @import("protocol").client.grid_fight;
const Json = @import("data/json_resource.zig");

// ConstCommon permits three ordinary items and one implant on a role.
// Persist identities, not inventory UIDs or temporary equipment lifetimes.
pub const EquipmentSet = struct {
    item_ids: [4]u32 = @splat(0),
    count: usize = 0,

    pub fn items(self: *const EquipmentSet) []const u32 {
        return self.item_ids[0..self.count];
    }
};

const Preset = struct {
    equipment: EquipmentSet,
    pub fn jsonParse(a: std.mem.Allocator, source: anytype, options: std.json.ParseOptions) std.json.ParseError(@TypeOf(source.*))!@This() {
        const rows = try std.json.innerParse(std.json.Value, a, source, options);
        for (rows.array.items) |row| {
            if (!std.mem.eql(u8, row.object.get("ConstValueName").?.string, "GridFight_PhainonEquipPreset")) continue;
            var result = EquipmentSet{};
            for (row.object.get("Value").?.object.get("Value").?.array.items) |entry| {
                result.item_ids[result.count] = @intCast(entry.object.get("Value").?.integer);
                result.count += 1;
            }
            return .{ .equipment = result };
        }
        return error.MissingField;
    }
};

pub fn loadPreset(a: std.mem.Allocator, directory: []const u8) !EquipmentSet {
    const path = try std.fs.path.join(a, &.{ directory, "GridFightConstCommon.json" });
    defer a.free(path);
    const parsed = try Json.load(Preset, a, path);
    defer parsed.deinit();
    return parsed.value.equipment;
}

pub fn context(a: std.mem.Allocator, equipment: EquipmentSet) !wire.ContextData {
    var result = wire.ContextData.init(a);
    errdefer result.deinit();
    try result.reincarnator_equipment.appendSlice(equipment.items());
    return result;
}

// The UI awards one item each time. Uniform choice from the inherited set is
// simulator policy; the original Level script's choice weights are unavailable.
pub fn grant(state: anytype, a: std.mem.Allocator, config: anytype, count: u32, source: *wire.UpdateSource) !void {
    const pool = state.active.?.reincarnator_equipment orelse config.reincarnator_preset;
    if (pool.count == 0) return;
    for (0..count) |_| {
        const id = pool.item_ids[std.crypto.random.uintLessThan(usize, pool.count)];
        try state.applyGrant(a, config, .{ .item_id = id }, source);
    }
}

// Settlement is already once-only. Keep this value outside Active so ending a
// run or starting another one does not discard the inherited equipment.
pub fn capture(state: anytype) void {
    const current = &state.active.?;
    if (std.mem.indexOfScalar(u32, current.augments.items, 332201) == null) return;
    var selected: ?@TypeOf(current.roles[0]) = null;
    for (current.roles[0..current.role_count]) |role| {
        if (role.role_id != 1408) continue;
        // Multiple owned copies: use the highest star, then board order.
        if (selected == null or role.star > selected.?.star or (role.star == selected.?.star and role.pos_index < selected.?.pos_index)) selected = role;
    }
    const successor = selected orelse {
        state.reincarnator_equipment = null;
        return;
    };
    var inherited = EquipmentSet{};
    for (current.equipment.items) |item| {
        if (item.role_uid != successor.uid or item.info.is_temporary) continue;
        inherited.item_ids[inherited.count] = item.info.item_id;
        inherited.count += 1;
    }
    state.reincarnator_equipment = inherited;
}
