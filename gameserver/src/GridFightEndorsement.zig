//!331401: choose one crafted equipment, then replace gains of its Basic
//!recipe ingredients. Selection uses the existing Forge/Orb/save protocols.
const std = @import("std");
const wire = @import("protocol").client.grid_fight;

pub const State = struct {
    acquired: bool = false,
    forge_uid: u32 = 0,
    orb_uid: u32 = 0,
    selected_item_id: u32 = 0,
};

pub fn onAcquire(game: anytype, a: std.mem.Allocator, config: anytype, notify: *wire.SyncUpdateResultScNotify) !usize {
    const current = &game.active.?;
    if (current.endorsement_state.acquired) return 0;
    var source = wire.UpdateSource.init(a);
    errdefer source.deinit();
    source.source_kind = @enumFromInt(10);
    try source.source_args.append(331401);
    game.applyGrant(a, config, .{ .item_id = 99998 }, &source) catch |err| {
        if (err != error.GridFightBenchFull) return err;
        // Authored Orb302 -> Bonus208 -> Craftable Forge99998. Keep its exact
        //UID so another box picked up first cannot consume this choice.
        const orb = try game.addOrbReward(.{ .orb_id = 302, .item_id = 99998 });
        current.endorsement_state.orb_uid = orb.uid;
        try source.updates.append(.{ .payload = .{ .add_orb = .{ .uid = orb.uid, .orb_id = orb.orb_id } } });
    };
    bindForge(current, &source);
    try notify.sources.append(source);
    current.endorsement_state.acquired = true;
    return 1;
}

// ForgeInfo has an explicit award list; the new count defaults to four for
//ordinary boxes and old saves. This one authored selection offers three.
fn bindForge(current: anytype, source: *wire.UpdateSource) void {
    for (source.updates.items) |*update| {
        if (update.get_payload_ptr(.add_forge)) |info| {
            for (current.forges[0..current.forge_count]) |*box| {
                if (box.uid != info.uid) continue;
                box.candidate_count = 3;
                for (info.awards.items[3..]) |*award| award.deinit();
                info.awards.shrinkRetainingCapacity(3);
                current.endorsement_state.forge_uid = box.uid;
                return;
            }
        }
    }
}

pub fn onCollectedOrb(current: anytype, uid: u32, source: *wire.UpdateSource) void {
    if (uid == 0 or uid != current.endorsement_state.orb_uid) return;
    bindForge(current, source);
    current.endorsement_state.orb_uid = 0;
}

pub fn onSelected(current: anytype, forge_uid: u32, item_id: u32) void {
    const effect = &current.endorsement_state;
    if (effect.forge_uid != forge_uid or effect.selected_item_id != 0) return;
    effect.selected_item_id = item_id;
    effect.forge_uid = 0;
}

pub fn transformItemId(current: anytype, item_id: u32) !u32 {
    const selected = current.endorsement_state.selected_item_id;
    if (selected == 0 or std.mem.indexOfScalar(u32, current.augments.items, 331401) == null) return item_id;
    if (!std.mem.eql(u8, (try current.equipment_rules.equipment(item_id)).EquipCategory, "Basic")) return item_id;
    return if (current.equipment_rules.containsIngredient(selected, item_id)) selected else item_id;
}
