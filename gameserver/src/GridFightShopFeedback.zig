//! Real shop actions and opportunity checks. Queries and forced replacements
//! never reject a family; the pure preference model lives in ShopIntent.
const std = @import("std");
const Stock = @import("GridFightShopStock.zig");
const Stages = @import("GridFightRoleStages.zig");

pub const State = struct {
    eligible_slots: u8 = 0,
    purchased_families: [5]u32 = [_]u32{0} ** 5,
    purchased_count: usize = 0,
};

pub fn family(current: anytype, role_id: u32) u32 {
    for (current.role_rules.switchRows()) |row| {
        if (role_id == row.BaseRoleID or role_id == row.RoleID) return Stages.canonicalFamily(row.BaseRoleID);
    }
    return Stages.canonicalFamily(role_id);
}

fn bit(slot: usize) u8 {
    return @as(u8, 1) << @as(u3, @intCast(slot));
}

fn bought(current: anytype, id: u32) bool {
    return std.mem.indexOfScalar(u32, current.shop_feedback.purchased_families[0..current.shop_feedback.purchased_count], id) != null;
}

// Newly rolled cells start a shelf opportunity. Retained locked cells keep
// their eligibility; authored forced cells and poems are never rejection data.
pub fn replaced(current: anytype, offers: anytype, preserve: u8, ordinary: bool) void {
    var eligible = current.shop_feedback.eligible_slots & preserve;
    var changed = false;
    for (offers, 0..) |offer, slot| {
        if (preserve & bit(slot) != 0) continue;
        changed = true;
        if (ordinary and offer.special_goods_id == 0) eligible |= bit(slot);
    }
    current.shop_feedback.eligible_slots = eligible;
    if (changed) {
        current.shop_feedback.purchased_count = 0;
        current.shop_feedback.purchased_families = .{0} ** 5;
    }
}

pub fn neutralReplacement(current: anytype, mask: u8) void {
    current.shop_feedback.eligible_slots &= ~mask;
    if (mask == 31) {
        current.shop_feedback.purchased_count = 0;
        current.shop_feedback.purchased_families = .{0} ** 5;
    }
}

pub fn purchased(current: anytype, offers: anytype) void {
    for (offers) |offer| {
        if (offer.special_goods_id != 0) continue;
        const id = family(current, offer.role_id);
        if (bought(current, id)) continue;
        current.shop_random.intent.purchased(id);
        current.shop_feedback.purchased_families[current.shop_feedback.purchased_count] = id;
        current.shop_feedback.purchased_count += 1;
    }
}

pub fn sold(current: anytype, role_id: u32) void {
    const id = family(current, role_id);
    for (current.roles[0..current.role_count]) |role| if (family(current, role.role_id) == id) return;
    current.shop_random.intent.soldOut(id);
}

// Mirror the purchase's actual price, promotion and full-bench pair admission,
// using the same side-effect-free merge planner as addRole. Do not trial-buy:
// role obtaining can consume random effects even if a snapshot is restored.
fn canBuy(state: anytype, slot: usize) bool {
    const current = &state.active.?;
    const offer = current.shop_offers[slot];
    if (!@TypeOf(state.*).shopRoleAllowed(current, offer.role_id)) return false;
    const stock = Stock.fromCurrent(current);
    if (!stock.available(offer.role_id, offer.star)) return false;
    const economy = @import("GridFightEconomyEffects.zig");
    const terms = economy.rolePurchase(current, offer) catch return false;
    const price = terms.price;
    if (current.gold < price) return false;
    const star = terms.star;
    const Role = @TypeOf(current.roles[0]);
    const incoming = Role{
        .uid = current.next_role_uid,
        .role_id = Stages.resolve(current, offer.role_id),
        .star = star,
        .pos_index = state.freeBenchPosition() catch 0,
    };
    if (state.planRole(incoming, null)) |_| return true else |err| {
        if (err != error.GridFightBenchFull) return false;
    }
    // buyGoods selects the first matching companion, and charges for both.
    for (current.shop_offers, 0..) |peer, other| {
        if (other == slot or current.shop_sold & bit(other) != 0 or peer.special_goods_id != 0) continue;
        if (Stages.resolve(current, peer.role_id) != incoming.role_id or peer.star != star or !@TypeOf(state.*).shopRoleAllowed(current, peer.role_id)) continue;
        if (Stock.copies(offer.star) + Stock.copies(peer.star) > stock.remaining(offer.role_id)) return false;
        const second_price = economy.purchasePrice(current, peer, 1);
        if (current.gold < price + second_price) return false;
        var second = incoming;
        second.uid += 1;
        second.pos_index = 0;
        var first = incoming;
        first.pos_index = 0;
        if (state.planRole(second, first)) |_| return true else |_| return false;
    }
    return false;
}

// Only a successful user-requested refresh rejects remaining affordable cards.
// Natural node rolls, forced effects, reconnects and snapshots never call this.
pub fn beforeManualRefresh(state: anytype) void {
    const current = &state.active.?;
    if (@import("GridFightTemporaryEffects.zig").shopLocked(current)) return;
    var rejected: [5]u32 = undefined;
    var count: usize = 0;
    for (current.shop_offers, 0..) |offer, slot| {
        if (current.shop_feedback.eligible_slots & bit(slot) == 0 or current.shop_sold & bit(slot) != 0 or offer.special_goods_id != 0) continue;
        const id = family(current, offer.role_id);
        if (bought(current, id) or std.mem.indexOfScalar(u32, rejected[0..count], id) != null or !canBuy(state, slot)) continue;
        current.shop_random.intent.skipped(id);
        rejected[count] = id;
        count += 1;
    }
}
