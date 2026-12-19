//! Conditional trait stat gains; basic TraitLayer properties remain native.
//! These values are shared by preparation projection and battle entry.
const std = @import("std");
const Trait = @import("protocol").client.grid_fight_battle.TeamTrait;

fn active(traits: []const Trait, id: u32) ?*const Trait {
    for (traits) |*trait| if (trait.team_trait_id == id and trait.active_layer != 0) return trait;
    return null;
}
fn ranger(current: anytype, traits: []const Trait, role: anytype, out: anytype) !void {
    if (role.pos_index < 1 or role.pos_index > 13) return;
    if (role.pos_index > 4 and role.role_id != 1504) return;
    const trait = active(traits, 1009) orelse return;
    if (!current.battle_trait_rules.isEffectRecipient(current, traits, trait, role.role_id)) return;
    var star_weight: f64 = 0;
    for (current.roles[0..current.role_count]) |donor| {
        if (donor.pos_index < 1 or donor.pos_index > 13) continue;
        // 千万流星，汇聚一心: the leader contributes once from either row.
        // Ordinary BackStrengthenFront requires tier 2 and a rear member.
        if (donor.role_id != 1504 and (donor.pos_index < 5 or trait.active_layer < 2)) continue;
        if (!current.battle_trait_rules.isEffectRecipient(current, traits, trait, donor.role_id)) continue;
        star_weight += current.battle_trait_rules.effectParameter(10091, trait.active_layer, @min(donor.star, 4)) orelse return error.MissingGridFightRangerParameters;
    }
    const damage = current.battle_trait_rules.effectParameter(10091, trait.active_layer, 0) orelse return error.MissingGridFightRangerParameters;
    const speed = current.battle_trait_rules.effectParameter(10091, trait.active_layer, 5) orelse return error.MissingGridFightRangerParameters;
    out.damage += @intFromFloat(@round(damage * star_weight * 1000));
    out.speed += @intFromFloat(@round(speed * star_weight * 1000));
}
// Effect10061: each deployed donor supplies one team gain; Travelers receive
// twice that gain. Tier parameter0 scales contributions, not activation counts.
// The same-version StageAbility_GridFight_Origin_1006 has no tasks/modifiers.
pub const traveler_random_sources = [_]u32{ 1108, 1302, 1305, 1014, 1203, 1004, 35051006, 1505 };
/// One node-stable choice drives both the numeric contribution and its native
/// remark modifier. This is derived from saved run identity, not another save.
pub fn travelerRandom(current: anytype) ?usize {
    for (current.roles[0..current.role_count]) |role| {
        if (role.role_id != 1501 or role.pos_index < 1 or role.pos_index > 13) continue;
        const node = current.initial.node;
        const identity = [_]u32{ current.session_uid, node.chapter_id, node.section_id };
        var rng = std.Random.DefaultPrng.init(std.hash.Wyhash.hash(10061, std.mem.asBytes(&identity)));
        return rng.random().uintLessThan(usize, traveler_random_sources.len);
    }
    return null;
}

fn traveler(current: anytype, traits: []const Trait, role: anytype, extra: f64, out: anytype) !void {
    if (role.pos_index < 1 or role.pos_index > 13) return;
    const trait = active(traits, 1006) orelse return;
    // Travelers boosts the deployed donors (including Sparkle's random stat).
    // The separate emblem contribution is independent of those role donors.
    var contributions = [_]f64{0} ** 8;
    const donors = [_]struct { role_id: u32, parameter: usize }{
        .{ .role_id = 1108, .parameter = 1 }, // Sampo: damage reduction.
        .{ .role_id = 1302, .parameter = 2 }, // Argenti: front power.
        .{ .role_id = 1305, .parameter = 3 }, // Ratio: speed.
        .{ .role_id = 1203, .parameter = 5 }, // Luocha: back power.
        .{ .role_id = 1004, .parameter = 6 }, // Welt: lucky-hit chance.
        .{ .role_id = 1505, .parameter = 8 }, // Feiying: initial energy.
    };
    for (donors) |donor| for (current.roles[0..current.role_count]) |provider| {
        if (provider.pos_index < 1 or provider.pos_index > 13 or provider.role_id != donor.role_id) continue;
        contributions[donor.parameter - 1] += 1 + extra;
        break;
    };
    // EquipActivate is a team presence condition, not one additional award
    // per copy of the same emblem. The wearer still gets Traveler double gain.
    for (current.equipment.items) |item| {
        if (item.info.item_id != 35051006) continue;
        const deployed = for (current.roles[0..current.role_count]) |provider| {
            if (provider.uid == item.role_uid and provider.pos_index >= 1 and provider.pos_index <= 13) break true;
        } else false;
        if (deployed or @import("GridFightNpc.zig").isActiveOwner(current, item.role_uid)) {
            contributions[6] = 1;
            break;
        }
    }
    if (travelerRandom(current)) |choice| contributions[choice] += 1 + extra;
    const tier = current.battle_trait_rules.effectParameter(10061, trait.active_layer, 0) orelse return error.MissingGridFightTravelerParameters;
    const multiplier = tier * @as(f64, if (current.battle_trait_rules.isEffectRecipient(current, traits, trait, role.role_id)) 2 else 1);
    inline for (.{ "damage_reduce", "front", "speed", "damage", "back", "luck", "luck_damage", "init_sp" }, 0..) |field, index| {
        if (contributions[index] != 0) {
            const value = current.battle_trait_rules.effectParameter(10061, trait.active_layer, index + 1) orelse return error.MissingGridFightTravelerParameters;
            @field(out.*, field) += @intFromFloat(@round(value * multiplier * contributions[index] * 1000));
        }
    }
}

pub fn append(current: anytype, traits: []const Trait, role: anytype, traveler_extra: f64, out: anytype) !void {
    try ranger(current, traits, role, out);
    try traveler(current, traits, role, traveler_extra, out);
}
