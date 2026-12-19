//! 360601 Blade crafts one Radiant item, recharging per ten equipment gains.
const std = @import("std");
const wire = @import("protocol").client.grid_fight;

pub const State = struct {
    acquired: bool = false,
    charges: u32 = 0,
    equipment_progress: u32 = 0,
};

pub fn onAcquire(current: anytype, id: u32) void {
    if (id != 360601 or current.smith_effects.acquired) return;
    current.smith_effects = .{ .acquired = true, .charges = 1 };
}

// Only new owned equipment counts. Consuming/copying an inventory snapshot,
// changing an item's identity or having Blade wait inside an Orb does not.
pub fn onEquipmentGained(current: anytype) void {
    if (!current.smith_effects.acquired) return;
    const present = for (current.roles[0..current.role_count]) |role| {
        if (role.role_id == 1205 and role.pos_index >= 1 and role.pos_index <= 22) break true;
    } else false;
    if (!present) return;
    const progress = &current.smith_effects;
    progress.equipment_progress += 1;
    if (progress.equipment_progress == 10) {
        progress.equipment_progress = 0;
        progress.charges += 1;
    }
}

// Resolve before consuming materials. A charge earned by the new result is
// available for a later craft, not retroactively for the current one.
pub fn upgradedCraftResult(current: anytype, role_uid: u32, item_id: u32) !?u32 {
    if (!current.smith_effects.acquired or current.smith_effects.charges == 0 or role_uid == 0) return null;
    const role = for (current.roles[0..current.role_count]) |owned| {
        if (owned.uid == role_uid) break owned;
    } else return error.InvalidGridFightRole;
    if (role.role_id != 1205) return null;
    const item = try current.equipment_rules.equipment(item_id);
    if (!std.mem.eql(u8, item.EquipCategory, "Craftable")) return null;
    return try current.equipment_rules.upgradeResult(item_id);
}

// A post-created item may have become a token or a selection box. Count only
// a retained equipment UID, including identity changes that preserve ownership.
pub fn onEquipmentPublished(current: anytype, uid: u32) void {
    for (current.equipment.items) |item| {
        if (item.info.uid == uid) {
            onEquipmentGained(current);
            return;
        }
    }
}

pub fn appendActivation(a: std.mem.Allocator, notify: *wire.SyncUpdateResultScNotify) !void {
    var source = wire.UpdateSource.init(a);
    errdefer source.deinit();
    source.source_kind = @enumFromInt(10);
    try source.source_args.append(360601);
    try notify.sources.append(source);
}
