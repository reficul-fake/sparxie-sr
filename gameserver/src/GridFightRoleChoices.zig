//! Role recruitment and Expert invitations use PendingAction, not equipment ForgeInfo.
const std = @import("std");
const wire = @import("protocol").client.grid_fight;
const Forge = @import("GridFightForge.zig");
const Roles = @import("GridFightRoleRules.zig");
const Shop = @import("GridFightShop.zig");

pub const Candidate = struct { role_id: u32 = 0, star: u32 = 1, gold: u32 = 0 };
pub const Choice = struct {
    action_id: u32,
    forge_id: u32,
    expert: bool,
    candidates: [4]Candidate = [_]Candidate{.{}} ** 4,
    count: usize = 0,
    selected: ?u32 = null,
};

pub fn create(random: std.Random, template: Forge.Selection, roles: *const Roles, shop: *const Shop, module_id: u32, chapter: u32, section: u32, over_charge: bool, unlocked: []const u32, action_id: u32) !Choice {
    return createWithStage(random, template, roles, shop, module_id, chapter, section, over_charge, unlocked, action_id, null);
}

pub fn createWithStage(random: std.Random, template: Forge.Selection, roles: *const Roles, shop: *const Shop, module_id: u32, chapter: u32, section: u32, over_charge: bool, unlocked: []const u32, action_id: u32, stage: ?u32) !Choice {
    return createWithOptions(random, template, roles, shop, module_id, chapter, section, over_charge, unlocked, action_id, stage, .{});
}

pub fn createWithOptions(random: std.Random, template: Forge.Selection, roles: *const Roles, shop: *const Shop, module_id: u32, chapter: u32, section: u32, over_charge: bool, unlocked: []const u32, action_id: u32, stage: ?u32, role_options: @import("GridFightRoleSwitch.zig").State) !Choice {
    var result = Choice{ .action_id = action_id, .forge_id = template.forge_id, .expert = template.expert };
    // Invitation offers reserve the last slot for the authored coin alternative.
    // Uniform distinct candidates and this offer split are simulator policy.
    const limit: usize = if (template.expert) 3 else 4;
    var seen: usize = 0;
    for (roles.entries.items) |role| {
        var candidate_role_id = role.role_id;
        if (template.expert) {
            if (!role.expert or role.rarity > template.params[0] or std.mem.indexOfScalar(u32, unlocked, role.role_id) != null) continue;
            const point = roles.unlockPoint(role.role_id, over_charge) orelse continue;
            if (!point.reached(chapter, section) or shop.isBanned(role.role_id, module_id)) continue;
        } else {
            const base = for (shop.roles.items) |entry| {
                if (entry.role_id == role.role_id) break entry;
            } else continue;
            const shop_role = shop.resolveRoleOptions(base, stage, role_options) orelse continue;
            if (shop_role.rarity != template.params[0] or shop.isBanned(base.role_id, module_id)) continue;
            if (!shop.eligible(shop_role, module_id, unlocked)) continue;
            const target = roles.get(shop_role.role_id) orelse return error.InvalidGridFightRole;
            if (template.params[1] > target.max_star) continue;
            candidate_role_id = shop_role.role_id;
        }
        const candidate = Candidate{ .role_id = candidate_role_id, .star = if (template.expert) 1 else template.params[1] };
        seen += 1;
        if (result.count < limit) {
            result.candidates[result.count] = candidate;
            result.count += 1;
        } else {
            const index = random.uintLessThan(usize, seen);
            if (index < limit) result.candidates[index] = candidate;
        }
    }
    random.shuffle(Candidate, result.candidates[0..result.count]);
    if (template.expert) {
        result.candidates[result.count] = .{ .gold = template.params[1] };
        result.count += 1;
    }
    if (result.count == 0) return error.MissingGridFightShopCandidates;
    return result;
}

pub fn pending(a: std.mem.Allocator, choice: Choice) !wire.PendingAction {
    var result = wire.PendingAction{ .action_id = choice.action_id };
    errdefer result.deinit();
    if (choice.expert) {
        result.payload = .{ .forge_expert_selection = wire.ForgeExpertSelection.init(a) };
        const selection = result.get_payload_ptr(.forge_expert_selection).?;
        selection.forge_id = choice.forge_id;
        for (choice.candidates[0..choice.count]) |candidate| try selection.candidates.append(if (candidate.role_id != 0)
            .{ .payload = .{ .role = .{ .role_id = candidate.role_id, .star = candidate.star } } }
        else
            .{ .payload = .{ .gold = candidate.gold } });
    } else {
        result.payload = .{ .forge_role_selection = wire.ForgeRoleSelection.init(a) };
        const selection = result.get_payload_ptr(.forge_role_selection).?;
        selection.forge_id = choice.forge_id;
        for (choice.candidates[0..choice.count]) |candidate| try selection.candidates.append(.{ .role_id = candidate.role_id, .star = candidate.star });
    }
    return result;
}
