//! Execute configured Portal/Augment rules and emit their source updates.
//! State owns the run and transactions; Effects owns decoded rule definitions.
const std = @import("std");
const wire = @import("protocol").client.grid_fight;
const State = @import("GridFightState.zig");
const Config = @import("GridFightConfig.zig");
const Equipment = State.Equipment;
const Rewards = @import("GridFightRewards.zig");
const RoleEffects = @import("GridFightRoleEffects.zig");
const RoleStages = @import("GridFightRoleStages.zig");
const EquipmentEffects = @import("GridFightEquipmentEffects.zig");
const BenchEffects = @import("GridFightBenchEffects.zig");
const FixedRoleEffects = @import("GridFightFixedRoleEffects.zig");
const ChapterShopEffects = @import("GridFightChapterShopEffects.zig");
const AugmentChoices = @import("GridFightAugmentChoices.zig");
const AffixEffects = @import("GridFightAffixEffects.zig");

pub fn apply(self: *State, a: std.mem.Allocator, config: Config, event: Config.Effects.Event, only: ?Config.Effects.Source, acquired_id: ?u32, notify: *wire.SyncUpdateResultScNotify) anyerror!usize {
    const effects = config.effects orelse return 0;
    const current = if (self.active) |*value| value else return error.MissingGridFightSession;
    if (event == .level_reached) try self.flushLethalProtection(a, config, notify);
    if (event == .acquire) for (effects.rules.items) |rule| {
        if (only != null and rule.source != only.?) continue;
        const matches = if (rule.source == .portal) (acquired_id orelse current.selected_portal_id) == rule.id else (acquired_id orelse current.selected_augment_id) == rule.id;
        if (matches) try Config.Effects.scheduleDelayed(current, rule);
    };
    var applied: usize = 0;
    rules: for (effects.rules.items) |rule| {
        if (rule.event != event or (only != null and rule.source != only.?)) continue;
        if (rule.minimum_level) |level| if (current.level < level) continue;
        if (rule.global_value) |condition| {
            if (@import("GridFightGlobalValues.zig").getValue(current.global_values.items, condition.key) < condition.minimum) continue;
        }
        if (rule.chapter_id) |chapter| if (current.initial.node.chapter_id != chapter) continue;
        if (rule.node_type) |kind| {
            const lifecycle = config.lifecycle orelse return error.MissingGridFightLifecycle;
            const matches_node = for (lifecycle.routes.value) |route| {
                if (route.ID != current.initial.node.route_id or route.ChapterID != current.initial.node.chapter_id or route.SectionID != current.initial.node.section_id) continue;
                break std.mem.eql(u8, (try lifecycle.node(route)).NodeType, @tagName(kind));
            } else false;
            if (!matches_node) continue;
        }
        const matches = if (rule.source == .portal)
            (if (event == .acquire) acquired_id orelse current.selected_portal_id else current.selected_portal_id) == rule.id
        else if (event == .acquire)
            (acquired_id orelse current.selected_augment_id) == rule.id
        else
            std.mem.indexOfScalar(u32, current.augments.items, rule.id) != null;
        if (!matches) continue;
        if (!Config.Effects.delayedReady(current, rule)) continue;
        if (rule.once) for (current.once_effects.items) |done| {
            if (done.source == rule.source and done.id == rule.id and !done.pending) continue :rules;
        };
        const choices_before = current.forge_choices.items.len;
        var source = wire.UpdateSource.init(a);
        errdefer source.deinit();
        source.source_kind = @enumFromInt(@intFromEnum(rule.source));
        try source.source_args.append(rule.id);
        for (rule.rewards.items) |reward| switch (reward.kind) {
            .shop_stock => try source.updates.append(.{ .payload = .{ .shop = try self.makeShopUpdate(a) } }),
            .gold => {
                if (reward.amount == 0) continue;
                current.gold += reward.amount;
                try source.updates.append(.{ .payload = .{ .gold_total = current.gold } });
            },
            .bench_limit => try BenchEffects.onAcquire(self, &source),
            .exchange_health_gold => {
                const before_hp = current.hp;
                const before_gold = current.gold;
                current.hp = @min(current.initial.player.max_hp, before_gold);
                current.gold = before_hp;
                self.recordHealthLoss(before_hp -| current.hp);
                try source.updates.append(.{ .payload = .{ .gold_total = current.gold } });
                try source.updates.append(.{ .payload = .{ .health = .{ .hp = current.hp, .max_hp = current.initial.player.max_hp } } });
            },
            .fixed_role_investment => try FixedRoleEffects.onAcquire(self, a, config, rule.id, &source),
            .chapter_shop => try ChapterShopEffects.acquire(self, a, config, &source),
            .promote_deployed => {
                _ = try RoleEffects.promoteDeployed(self, a, config, std.crypto.random, &source);
            },
            .role, .expert_role => {
                if (reward.kind == .expert_role and std.mem.indexOfScalar(u32, current.unlocked_experts.items, reward.id) == null) try current.unlocked_experts.append(reward.id);
                for (0..reward.amount) |_| {
                    if (reward.kind == .expert_role and try @import("GridFightExpertGearEffects.zig").grantExpertRole(self, a, config, rule.id, reward.id, reward.star, &source)) continue;
                    try self.grantRoleOrOrb(a, config, reward.id, reward.star, &source);
                }
            },
            .sell_all_roles => {
                var sold_gold: u32 = 0;
                while (current.role_count != 0) {
                    const gold_before_sale = current.gold;
                    const role = current.roles[current.role_count - 1];
                    const price = try config.shop.?.sellPrice(role.role_id, role.star);
                    const equipment_before = try a.dupe(Equipment, current.equipment.items);
                    defer a.free(equipment_before);
                    _ = try self.recycleRole(config, role.uid);
                    _ = try EquipmentEffects.onRoleSold(self, a, config, role.uid, equipment_before, &source);
                    current.gold += price * (reward.amount - 1);
                    sold_gold += current.gold - gold_before_sale;
                    try source.updates.append(.{ .payload = .{ .remove_role_uid = role.uid } });
                }
                if (rule.source == .augment and rule.id == 250301) {
                    // Ability35402011 reads the frozen proceeds, not the
                    // player's later balance or the replacement roster value.
                    try @import("GridFightGlobalValues.zig").setValue(&current.global_values, "Augment250301_SavedValue01", sold_gold);
                }
                try source.updates.append(.{ .payload = .{ .gold_total = current.gold } });
            },
            .free_purchases => {
                current.economy_effects.free_role_purchases += reward.amount;
                try source.updates.append(.{ .payload = .{ .shop = try self.makeShopUpdate(a) } });
            },
            .recruit_roles => {
                const count = @min(current.gold, reward.amount) / reward.unit_cost;
                const spent = count * reward.unit_cost;
                current.gold -= spent;
                if (spent != 0) current.economy_effects.gold_spent_this_node = true;
                try source.updates.append(.{ .payload = .{ .gold_total = current.gold } });
                for (0..count) |_| {
                    const id = try config.shop.?.chooseRoleWithOptions(std.crypto.random, reward.id, config.activity_module_id, current.unlocked_experts.items, RoleStages.currentJingYuanRoleId(current), current.role_options);
                    try self.grantRoleOrOrb(a, config, id, reward.star, &source);
                }
            },
            .spend_all_gold => {
                current.gold = 0;
                try source.updates.append(.{ .payload = .{ .gold_total = 0 } });
            },
            .acquisition_gold => {
                const frozen = for (current.once_effects.items) |entry| {
                    if (entry.source == rule.source and entry.id == rule.id) break entry.gold_at_acquire;
                } else return error.InvalidGridFightChoice;
                current.gold += frozen + reward.amount;
                try source.updates.append(.{ .payload = .{ .gold_total = current.gold } });
            },
            .gold_missing_health => {
                current.gold += (current.initial.player.max_hp -| current.hp) * reward.amount;
                try source.updates.append(.{ .payload = .{ .gold_total = current.gold } });
            },
            .health_loss => {
                if (self.tryLethalProtection(current.hp, reward.amount)) {
                    current.hp = @min(current.initial.player.max_hp, 40);
                } else {
                    const loss = @import("GridFightTalentEffects.zig").healthLoss(current, current.hp, reward.amount);
                    self.recordHealthLoss(loss);
                    current.hp -= loss;
                }
                try source.updates.append(.{ .payload = .{ .health = .{ .hp = current.hp, .max_hp = current.initial.player.max_hp } } });
            },
            .level_limit => {
                current.initial.player.level_limit = reward.amount;
                current.level = @min(current.level, reward.amount);
                try self.addExperience(config, 0);
                try source.updates.append(.{ .payload = .{ .experience = .{ .exp = current.exp, .level = current.level, .level_limit = reward.amount } } });
                try self.publishPopulation(&source);
                try source.updates.append(.{ .payload = .{ .shop = try self.makeShopUpdate(a) } });
            },
            .idol_gift => try config.idol_gift.?.grant(self, a, config, &source),
            .surprise_gift => try config.surprise_gift.?.grant(self, a, config, &source),
            .sampo_gift => try config.sampo_gift.?.grantSampo(self, a, config, &source),
            .reincarnator_equipment => try @import("GridFightReincarnator.zig").grant(self, a, config, reward.amount, &source),
            .npc_reroll_emblems => try @import("GridFightNpc.zig").rerollRaccoonEmblems(self, a, reward.amount, std.crypto.random, &source),
            .npc_copy => for (0..reward.amount) |_| try @import("GridFightNpc.zig").copyPeppy(self, a, std.crypto.random, &source),
            .npc_with_emblems => try @import("GridFightNpc.zig").addWithEmblems(self, a, reward.id, reward.amount, std.crypto.random, &source),
            .npc => for (0..reward.amount) |_| {
                if (reward.second_id != 0) {
                    try @import("GridFightNpc.zig").addEquipped(self, a, reward.id, reward.second_id, &source);
                } else try @import("GridFightNpc.zig").add(self, a, reward.id, &source);
            },
            .npc_random_equipment => for (0..reward.amount) |_| {
                const item_id = try config.rewards.?.chooseEquipment(std.crypto.random, reward.second_id, false);
                try @import("GridFightNpc.zig").addEquipped(self, a, reward.id, item_id, &source);
            },
            .role_growth_per_ingredient => {
                for (current.roles[0..current.role_count]) |*role| {
                    var count: u32 = 0;
                    for (current.equipment.items) |item| {
                        if (item.role_uid == role.uid and current.equipment_rules.containsIngredient(item.info.item_id, reward.id)) count += 1;
                    }
                    if (count == 0) continue;
                    role.permanent_damage += reward.amount * count;
                    try source.updates.append(.{ .payload = .{ .update_role = try self.makeRole(a, role.*) } });
                }
            },
            .random_implant => for (0..reward.amount) |_| {
                const enhance = @import("GridFightEnhance.zig");
                const id = try enhance.chooseImplant(current, std.crypto.random, reward.id);
                try enhance.grantImplant(self, a, config, id, &source);
            },
            .random_item => for (0..reward.amount) |_| try self.applyGrant(a, config, .{ .item_id = if (std.crypto.random.boolean()) reward.id else reward.second_id }, &source),
            .gold_per_owned_augment => {
                const amount = reward.amount * @as(u32, @intCast(current.augments.items.len));
                if (amount != 0) {
                    current.gold += amount;
                    try source.updates.append(.{ .payload = .{ .gold_total = current.gold } });
                }
            },
            .forge => for (0..reward.amount) |_| try self.grantForge(a, config, reward.id, &source),
            .orb => for (0..reward.amount) |_| {
                const orb = try self.spawnOrb(config, reward.id);
                try source.updates.append(.{ .payload = .{ .add_orb = .{ .uid = orb.uid, .orb_id = orb.orb_id } } });
            },
            .gold_orb => {
                // One pickup with a frozen chapter reward, not N one-coin orbs.
                const orb = try self.addOrbReward(.{ .orb_id = reward.id, .gold = reward.amount });
                try source.updates.append(.{ .payload = .{ .add_orb = .{ .uid = orb.uid, .orb_id = orb.orb_id } } });
            },
            .health => {
                current.initial.player.max_hp += reward.max_hp_gain;
                current.hp = @min(current.initial.player.max_hp, current.hp + reward.amount);
                try source.updates.append(.{ .payload = .{ .health = .{ .hp = current.hp, .max_hp = current.initial.player.max_hp } } });
            },
            .bonus => for (0..reward.amount) |_| try self.applyBonus(a, config, reward.id, &source),
            .experience => try self.applyGrant(a, config, .{ .experience = reward.amount }, &source),
            .refreshes => try self.applyGrant(a, config, .{ .refreshes = reward.amount }, &source),
            .item => for (0..reward.amount) |_| try self.applyGrant(a, config, .{ .item_id = reward.id }, &source),
            .random_role => for (0..reward.amount) |_| {
                const id = try config.shop.?.chooseRoleWithOptions(std.crypto.random, reward.id, config.activity_module_id, current.unlocked_experts.items, RoleStages.currentJingYuanRoleId(current), current.role_options);
                try self.grantRoleOrOrb(a, config, id, reward.star, &source);
            },
            .all_roles => try grantAllRoles(self, a, config, reward, &source),
            .copy_emblem => try copyOwnedEmblem(self, a, config, reward.amount, &source),
            .all_equipment => {
                const category = try Rewards.equipmentCategoryName(reward.id);
                for (current.equipment_rules.equipment_rows.value) |item| {
                    if (!std.mem.eql(u8, item.EquipCategory, category)) continue;
                    for (0..reward.amount) |_| try self.applyGrant(a, config, .{ .item_id = item.ID }, &source);
                }
            },
            .random_equipment => for (0..reward.amount) |_| {
                const id = try config.rewards.?.chooseEquipment(std.crypto.random, reward.id, false);
                try self.applyGrant(a, config, .{ .item_id = id }, &source);
            },
        };
        if (event == .acquire) {
            @import("GridFightNpc.zig").onAcquire(current, rule.source, rule.id);
            if (rule.source == .augment and rule.id == 331801) _ = try EquipmentEffects.convertOwnedAdvanced(self, a, &source);
            if (rule.augment_investment) |investment| try AugmentChoices.schedule(current, rule.id, investment);
            if (rule.invalidate_affix) {
                if (rule.source == .augment and rule.id == 260601) {
                    _ = try AffixEffects.applyRightmost(current, &source);
                } else _ = try AffixEffects.applyRandom(current, std.crypto.random, &source);
            }
            if (rule.interest_cap != null or rule.disable_interest) try source.updates.append(.{ .payload = .{ .max_interest_num = self.interestLimit() } });
            if (rule.keep_win_count) |count| {
                current.keep_win_count = count;
                try source.updates.append(.{ .payload = .{ .keep_win_count = count } });
            }
        }
        if (source.updates.items.len == 0 and current.forge_choices.items.len == choices_before) {
            source.deinit();
            continue;
        }
        if (rule.once) try Config.Effects.markOnce(current, rule);
        try notify.sources.append(source);
        applied += 1;
    }
    if (event == .level_reached) try self.flushRoleEffects(a, config, notify);
    if (event != .acquire and event != .level_reached) _ = try apply(self, a, config, .level_reached, null, null, notify);
    return applied;
}

fn copyOwnedEmblem(self: *State, a: std.mem.Allocator, config: Config, amount: u32, source: *wire.UpdateSource) !void {
    const current = &self.active.?;
    var chosen: ?u32 = null;
    var seen: usize = 0;
    // All owned instances count, including equipment attached to roles.
    // Finish sampling before appending, since granting can resize inventory.
    for (current.equipment.items) |item| {
        const row = try current.equipment_rules.equipment(item.info.item_id);
        if (!std.mem.eql(u8, row.EquipCategory, "Emblem")) continue;
        seen += 1;
        if (std.crypto.random.uintLessThan(usize, seen) == 0) chosen = item.info.item_id;
    }
    if (chosen) |id| for (0..amount) |_| try self.applyGrant(a, config, .{ .item_id = id }, source);
}

fn grantAllRoles(self: *State, a: std.mem.Allocator, config: Config, reward: Config.Effects.Reward, source: *wire.UpdateSource) !void {
    const current = &self.active.?;
    const shop = config.shop orelse return error.MissingGridFightShop;
    for (shop.roles.items) |raw_role| {
        const role = shop.resolveRoleOptions(raw_role, RoleStages.currentJingYuanRoleId(current), current.role_options) orelse continue;
        if (role.rarity != reward.id or shop.isBanned(raw_role.role_id, config.activity_module_id) or !shop.eligible(role, config.activity_module_id, current.unlocked_experts.items)) continue;
        for (0..reward.amount) |_| {
            const grant = self.addRole(role.role_id, reward.star) catch |err| {
                if (err != error.GridFightBenchFull) return err;
                const orb = try self.addOrbReward(.{
                    .orb_id = try config.rewards.?.roleOrbId(role.rarity, reward.star),
                    .role_id = role.role_id,
                    .role_star = reward.star,
                });
                try source.updates.append(.{ .payload = .{ .add_orb = .{ .uid = orb.uid, .orb_id = orb.orb_id } } });
                continue;
            };
            try self.appendRoleGrant(a, source, grant);
        }
    }
}
