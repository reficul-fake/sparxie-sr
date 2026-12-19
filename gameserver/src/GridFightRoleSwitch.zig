//! Table-driven conditional role identity choices, separate from JingYuan stages.
const std = @import("std");
const Protocol = @import("protocol").client;
const Wire = Protocol.grid_fight;
const Game = @import("GridFightState.zig");
const Rules = @import("GridFightBattleTraits.zig");
pub const Choice = struct { base_role_id: u32 = 0, other_role_id: u32 = 0, selected_role_id: u32 = 0 };
pub const State = struct {
    silverwolf_role_id: u32 = 15061,
    guardian_modifiers_enabled: bool = false,
    deployment_order: [22]u32 = [_]u32{0} ** 22,
    deployment_count: usize = 0,
    choices: [22]Choice = [_]Choice{.{}} ** 22,
    count: usize = 0,
    pub fn resolve(self: @This(), role_id: u32) u32 {
        if (role_id == 15061 or role_id == 15062 or role_id == 15063) return self.silverwolf_role_id;
        for (self.choices[0..self.count]) |choice| {
            if (role_id == choice.base_role_id or role_id == choice.other_role_id) return choice.selected_role_id;
        }
        return role_id;
    }
    fn same(self: @This(), other: @This()) bool {
        if (self.silverwolf_role_id != other.silverwolf_role_id or self.guardian_modifiers_enabled != other.guardian_modifiers_enabled) return false;
        if (self.count != other.count) return false;
        for (self.choices[0..self.count], other.choices[0..other.count]) |left, right| if (!std.meta.eql(left, right)) return false;
        return true;
    }
};
fn deployed(role: Game.Role) bool {
    return role.pos_index >= 1 and role.pos_index <= 13;
}
/// Record only actual bench-to-board entry, after the whole move validates.
/// The saved UID order survives identity changes; moving cells is not re-entry.
pub fn recordDeployments(current: *Game.Active, previous: []const Game.Role, request: Wire.UpdatePosCsReq) void {
    const state = &current.role_options;
    var count: usize = 0;
    for (state.deployment_order[0..state.deployment_count]) |uid| {
        for (current.roles[0..current.role_count]) |role| if (role.uid == uid and deployed(role)) {
            state.deployment_order[count] = uid;
            count += 1;
            break;
        };
    }
    state.deployment_count = count;
    for (request.positions.items) |position| {
        for (current.roles[0..current.role_count]) |role| {
            if (role.uid != position.uid or !deployed(role)) continue;
            const was_deployed = for (previous) |old| {
                if (old.uid == role.uid) break deployed(old);
            } else false;
            if (was_deployed or std.mem.indexOfScalar(u32, state.deployment_order[0..state.deployment_count], role.uid) != null) continue;
            state.deployment_order[state.deployment_count] = role.uid;
            state.deployment_count += 1;
        }
    }
}
fn memberOf(traits: []const Protocol.grid_fight_battle.TeamTrait, trait_id: u32, role_id: u32) bool {
    for (traits) |trait| if (trait.team_trait_id == trait_id) {
        for (trait.members.items) |member| if (member.role_id == role_id) return true;
    };
    return false;
}
fn lastEnteredForm(current: *const Game.Active, traits: []const Protocol.grid_fight_battle.TeamTrait, family: @import("GridFightRoleRules.zig").SwitchRow) u32 {
    var index = current.role_options.deployment_count;
    while (index > 0) {
        index -= 1;
        const uid = current.role_options.deployment_order[index];
        for (current.roles[0..current.role_count]) |role| {
            if (role.uid != uid or !deployed(role) or role.role_id == family.BaseRoleID or role.role_id == family.RoleID) continue;
            const first = memberOf(traits, family.ParamList[0], role.role_id);
            const second = memberOf(traits, family.ParamList[1], role.role_id);
            if (first != second) return if (first) family.RoleID else family.BaseRoleID;
        }
    }
    // Old saves have no entry order; retain their selected form until an
    // observed relevant entry resolves a tie, rather than inventing history.
    return current.role_options.resolve(family.BaseRoleID);
}
fn comparisonLayer(traits: []const Protocol.grid_fight_battle.TeamTrait, id: u32, family: @import("GridFightRoleRules.zig").SwitchRow) u32 {
    for (traits) |trait| if (trait.team_trait_id == id) {
        var count: u32 = 0;
        for (trait.members.items) |member| {
            // The current form must not vote for itself. Counting the switch
            // family equally on both sides is equivalent to omitting its native
            // contribution here. Worn emblems/cassettes still count normally.
            if (@intFromEnum(member.source_type) == 1 and (member.role_id == family.BaseRoleID or member.role_id == family.RoleID)) continue;
            count += 1;
        }
        return count;
    };
    return 0;
}
fn plan(a: std.mem.Allocator, current: *const Game.Active, module_id: u32) !State {
    var roles: [22]Rules.Role = undefined;
    for (current.roles[0..current.role_count], 0..) |role, i| roles[i] = @import("GridFightPartner.zig").traitRole(current, role);
    var items = try Rules.equipmentInputs(a, current);
    defer items.deinit();
    var traits = try current.battle_trait_rules.buildWithAugments(a, roles[0..current.role_count], items.items, module_id, current.augments.items);
    defer Rules.deinitTraits(&traits);
    var result = State{
        .silverwolf_role_id = current.role_options.silverwolf_role_id,
        .guardian_modifiers_enabled = @import("GridFightPreparationModifiers.zig").guardianEnabled(current),
        .deployment_order = current.role_options.deployment_order,
        .deployment_count = current.role_options.deployment_count,
    };
    for (current.role_rules.switchRows()) |row| {
        var selected = row.BaseRoleID;
        if (std.mem.eql(u8, row.Condition, "ByMaxTrait")) {
            // Compare raw contributions, not ActivatedLayer. Separate this
            // decision from final membership to avoid current-form self-bias.
            // On equal counts, follow the last related role that entered.
            const first = comparisonLayer(traits.items, row.ParamList[0], row);
            const second = comparisonLayer(traits.items, row.ParamList[1], row);
            if (first > second) selected = row.RoleID else if (first == second) {
                selected = lastEnteredForm(current, traits.items, row);
                // With no related teammates, a deployed GreatGuardian defaults
                // to the blood form instead of retaining an old Belobog form.
                if (first == 0) for (current.roles[0..current.role_count]) |role| {
                    if (deployed(role) and (role.role_id == row.BaseRoleID or role.role_id == row.RoleID)) {
                        selected = row.RoleID;
                        break;
                    }
                };
            }
        } else if (std.mem.eql(u8, row.Condition, "ByPlacedInBackRegion")) {
            // Server producer is unavailable: use the authored condition literally.
            // One deployed family selects its form; no deployed copy falls back to base.
            for (current.roles[0..current.role_count]) |role| {
                if (role.role_id != row.BaseRoleID and role.role_id != row.RoleID) continue;
                if (role.pos_index >= 5 and role.pos_index <= 13) selected = row.RoleID;
            }
        } else return error.UnsupportedGridFightRoleSwitch;
        result.choices[result.count] = .{ .base_role_id = row.BaseRoleID, .other_role_id = row.RoleID, .selected_role_id = selected };
        result.count += 1;
    }
    return result;
}
pub fn appendOptions(a: std.mem.Allocator, current: *const Game.Active, options: *std.ArrayList(Protocol.grid_fight_role_options.Option)) !void {
    if (current.role_options.silverwolf_role_id != 15061) {
        var option = Protocol.grid_fight_role_options.Option.init(a);
        errdefer option.deinit();
        option.selected_role_id = current.role_options.silverwolf_role_id;
        try option.role_ids.appendSlice(&.{ 15061, 15062, 15063 });
        try options.append(option);
    }
    for (current.role_rules.switchRows()) |row| {
        var option = Protocol.grid_fight_role_options.Option.init(a);
        errdefer option.deinit();
        option.selected_role_id = current.role_options.resolve(row.BaseRoleID);
        try option.role_ids.appendSlice(&.{ row.BaseRoleID, row.RoleID });
        try options.append(option);
    }
}
fn coalesceRoles(notify: *Wire.SyncUpdateResultScNotify, source: *Wire.UpdateSource) void {
    var index: usize = 0;
    while (index < source.updates.items.len) {
        const role = source.updates.items[index].get_payload(.update_role) orelse {
            index += 1;
            continue;
        };
        var patched = false;
        existing_sources: for (notify.sources.items) |*existing| for (existing.updates.items) |*update| {
            const previous = if (update.get_payload_ptr(.update_role)) |v| v else if (update.get_payload_ptr(.add_role)) |v| v else continue;
            if (previous.uid != role.uid) continue;
            // Keep the old form in the preceding move group: collapsing it to
            // the new form removes the client's observable identity transition.
            if (previous.role_id != role.role_id) continue;
            previous.deinit();
            previous.* = role;
            patched = true;
            break :existing_sources;
        };
        if (patched) {
            _ = source.updates.orderedRemove(index);
        } else index += 1;
    }
}
pub fn synchronize(game: *Game, a: std.mem.Allocator, config: anytype, notify: *Wire.SyncUpdateResultScNotify) !bool {
    if (game.hasLiveBattle()) return false;
    const current = if (game.active) |*value| value else return false;
    if (current.settlement_pending) return false;
    const next = try plan(a, current, config.activity_module_id);
    const changed = !next.same(current.role_options);
    const install_guardian = next.guardian_modifiers_enabled and !current.role_options.guardian_modifiers_enabled;
    current.role_options = next;
    var source = Wire.UpdateSource.init(a);
    errdefer source.deinit();
    const identities_changed = try @import("GridFightRoleStages.zig").synchronizeIdentities(game, a, config, &source);
    if (!changed and !identities_changed) {
        source.deinit();
        return false;
    }
    if (changed or identities_changed) {
        current.shop_weights = try config.shop.?.configuredWeights(current.level, @import("GridFightEconomyEffects.zig").shopOptions(current, config.activity_module_id, false));
        try source.updates.append(.{ .payload = .{ .shop = try game.makeShopUpdate(a) } });
        // Pending fixed rewards/candidates follow the same current identity.
        if (try game.makePendingAction(a)) |action| try source.updates.append(.{ .payload = .{ .pending_action = action } });
    }
    if (changed) {
        var update = Protocol.grid_fight_role_options.Update.init(a);
        errdefer update.deinit();
        try appendOptions(a, current, &update.options);
        // The new identity map precedes its role snapshots, as in the reference.
        try source.updates.insert(0, .{ .payload = .{ .role_options = update } });
    }
    if (install_guardian) try @import("GridFightPreparationModifiers.zig").appendGuardianUpdate(a, &source);
    coalesceRoles(notify, &source);
    try notify.sources.append(source);
    source = Wire.UpdateSource.init(a); // Ownership moved to notify before reward handling can fail.
    // Reference BuildPositionSync keeps a separate boundary after a form switch.
    if (identities_changed) try notify.sources.append(Wire.UpdateSource.init(a));
    // Identity normalization can merge old mixed copies. Drain their ordinary
    // merge rewards now, as grants and JingYuan stage replacements already do.
    if (identities_changed) try game.flushRoleEffects(a, config, notify);
    return true;
}
