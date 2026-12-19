//! 130601 replaces ordinary Basic gains with a four-choice Basic forge.
//! A selected 99999 result is final; advanced equipment replacement stays separate.
const std = @import("std");
const wire = @import("protocol").client.grid_fight;

pub const forge_id: u32 = 99999;
// Authored GridFightOrb205 -> BasicBonus207 -> Item99999. A fixed box reward
// can stay in the ordinary saved Orb list until a bench position becomes free.
pub const pending_orb_id: u32 = 205;

fn replaces(current: anytype, item_id: u32) !bool {
    if (std.mem.indexOfScalar(u32, current.augments.items, 130601) == null) return false;
    return std.mem.eql(u8, (try current.equipment_rules.equipment(item_id)).EquipCategory, "Basic");
}

fn grantBox(state: anytype, a: std.mem.Allocator, config: anytype, source: *wire.UpdateSource) anyerror!void {
    state.applyGrant(a, config, .{ .item_id = forge_id }, source) catch |err| switch (err) {
        error.GridFightBenchFull => {
            const orb = try state.spawnOrb(config, pending_orb_id);
            try source.updates.append(.{ .payload = .{ .add_orb = .{ .uid = orb.uid, .orb_id = orb.orb_id } } });
        },
        else => return err,
    };
}

/// Call before creating ordinary equipment. A true result replaces the gain
/// without creating an equipment UID. The caller owns the Active transaction.
pub fn replaceBasicGrant(state: anytype, a: std.mem.Allocator, config: anytype, item_id: u32, source: *wire.UpdateSource) !bool {
    const current = if (state.active) |*value| value else return error.MissingGridFightSession;
    if (!try replaces(current, item_id)) return false;
    try grantBox(state, a, config, source);
    return true;
}

/// For APIs which create the item before building its equipment/role delta.
/// The item MUST still be unpublished; true omits its equipment and dress steps.
/// A confirmed 99999 selection is the terminal reward and bypasses 130601 only.
pub fn onEquipmentGranted(state: anytype, a: std.mem.Allocator, config: anytype, item: @import("GridFightEquipmentInfo.zig"), source: *wire.UpdateSource, from_forge_id: ?u32) !bool {
    if (from_forge_id == forge_id) return false;
    const current = if (state.active) |*value| value else return error.MissingGridFightSession;
    if (!try replaces(current, item.item_id)) return false;
    const index = for (current.equipment.items, 0..) |entry, i| {
        if (entry.info.uid == item.uid) break i;
    } else return error.InvalidGridFightEquipment;
    try grantBox(state, a, config, source);
    _ = current.equipment.orderedRemove(index);
    return true;
}
