const SessionTest = @import("SessionTestSupport.zig");
const std = @import("std");
const Effects = @import("GridFightEquipmentEffects.zig");
const TestWire = @import("protocol").client.grid_fight;

const Config = @import("GridFightConfig.zig");
const State = @import("GridFightState.zig");
const Basic = @import("GridFightBasicChoiceEffects.zig");

const Save = @import("GridFightSave.zig");
const Formation = @import("GridFightFormation.zig");

fn findBox(state: *const State, uid: u32) !@import("GridFightForge.zig").Box {
    for (state.active.?.forges[0..state.active.?.forge_count]) |entry| if (entry.uid == uid) return entry;
    return error.MissingBasicChoiceBox;
}

fn newestBox(state: *const State) !@import("GridFightForge.zig").Box {
    return findBox(state, state.active.?.next_forge_uid - 1);
}

fn expectBasicBox(state: *const State, entry: @import("GridFightForge.zig").Box) !void {
    try std.testing.expectEqual(@as(u32, 99999), entry.forge_id);
    try std.testing.expect(!entry.opened);
    for (entry.candidates) |id| try std.testing.expectEqualStrings("Basic", (try state.active.?.equipment_rules.equipment(id)).EquipCategory);
}

fn tokenCount(state: *const State) u32 {
    var count: u32 = 0;
    for (state.active.?.consumables.items) |entry| if (entry.item_id == 350107) {
        count += entry.count;
    };
    return count;
}

fn claim(state: *State, a: std.mem.Allocator, cfg: Config, entry: @import("GridFightForge.zig").Box, source: *TestWire.UpdateSource) !@import("GridFightEquipmentInfo.zig") {
    const item = try state.useForge(.{ .forge_uid = entry.uid, .selection_index = 0 });
    try state.publishEquipmentResult(a, cfg, item, source, entry.forge_id);
    try source.updates.append(.{ .payload = .{ .remove_forge_uid = entry.uid } });
    return item;
}

test "GridFight free market replaces Basic gains with terminal choices and retains full-bench boxes across save and interacting conversions" {
    const a = std.testing.allocator;
    var cfg = try Config.load(a, "../resources/GridFightSeasonModule.json", "../resources/GridFightDivisionInfo.json");
    defer cfg.deinit();
    cfg.bootstrap.?.test_mode.enabled = false;
    cfg.bootstrap.?.orb.all_colors = false;
    var state = State{};
    defer state.deinit();
    try state.start(a, cfg, .{ .season_id = cfg.season_id, .division_id = cfg.division_id });
    state.active.?.selected_portal_id = 109;
    const initial_equipment = state.active.?.equipment.items.len;
    const basic = for (state.active.?.equipment_rules.equipment_rows.value) |row| {
        if (std.mem.eql(u8, row.EquipCategory, "Basic")) break row.ID;
    } else return error.MissingBasicChoiceEquipment;
    const advanced = for (state.active.?.equipment_rules.equipment_rows.value) |row| {
        if (std.mem.eql(u8, row.EquipCategory, "Craftable")) break row.ID;
    } else return error.MissingAdvancedChoiceEquipment;
    const current = &state.active.?;
    current.augment_required = true;
    current.augment_choices = .{ 130601, 130601, 130601 };
    current.augment_choice_count = 1;
    try std.testing.expectEqual(@as(u32, 130601), try state.selectAugment(.{
        .action_id = current.action_base + 2,
        .payload = .{ .select_augment = .{ .augment_id = 130601 } },
    }));
    var acquired = TestWire.SyncUpdateResultScNotify.init(a);
    defer acquired.deinit();
    _ = try state.applyAcquisitionEffects(a, cfg, .augment, 130601, &acquired);
    try std.testing.expectEqual(initial_equipment, state.active.?.equipment.items.len);
    const opening = try newestBox(&state);
    try expectBasicBox(&state, opening);
    try std.testing.expectEqual(@as(u32, 10), acquired.sources.items[0].source_kind);
    try std.testing.expectEqualSlices(u32, &.{130601}, acquired.sources.items[0].source_args.items);
    const uid_before_grant = state.active.?.next_equipment_uid;
    var granted = TestWire.UpdateSource.init(a);
    defer granted.deinit();
    try state.applyGrant(a, cfg, .{ .item_id = basic }, &granted);
    const ordinary = try newestBox(&state);
    try expectBasicBox(&state, ordinary);
    try std.testing.expect(ordinary.uid != opening.uid);
    try std.testing.expectEqual(uid_before_grant, state.active.?.next_equipment_uid);
    try std.testing.expectEqual(initial_equipment, state.active.?.equipment.items.len);

    try state.active.?.augments.appendSlice(&.{ 231601, 230801 });
    var chosen = TestWire.UpdateSource.init(a);
    defer chosen.deinit();
    const chosen_item = try claim(&state, a, cfg, opening, &chosen);
    try std.testing.expectEqual(opening.candidates[0], chosen_item.item_id);
    try std.testing.expectEqual(initial_equipment + 1, state.active.?.equipment.items.len);
    try std.testing.expectEqual(ordinary.uid, state.active.?.next_forge_uid - 1);
    try std.testing.expectEqual(@as(u32, 0), tokenCount(&state));
    try std.testing.expectError(error.InvalidGridFightForgeSelection, state.useForge(.{ .forge_uid = opening.uid, .selection_index = 0 }));
    try std.testing.expectEqual(initial_equipment + 1, state.active.?.equipment.items.len);

    // Advanced gains retain231601;230801's Basic reforge becomes advanced and
    // then a token, never a Basic box. Its one consumed Roll cannot run twice.
    try state.applyGrant(a, cfg, .{ .item_id = advanced }, &granted);
    try std.testing.expectEqual(@as(u32, 1), tokenCount(&state));
    const roll = try state.addConsumable(cfg, 350103);
    const roll_req = TestWire.UseConsumableCsReq{ .item_id = roll.item_id, .group_id = roll.group_id, .target = .{ .payload = .{ .roll = .{ .equipment_uid = chosen_item.uid, .role_uid = 0 } } } };
    try cfg.consumables.?.apply(&state, a, cfg, roll_req, &granted);
    try std.testing.expectEqual(@as(u32, 2), tokenCount(&state));
    try std.testing.expectEqual(initial_equipment, state.active.?.equipment.items.len);
    try std.testing.expectEqual(ordinary.uid, state.active.?.next_forge_uid - 1);
    try std.testing.expectError(error.InvalidGridFightConsumable, cfg.consumables.?.apply(&state, a, cfg, roll_req, &granted));
    const recommended_role = for (cfg.consumables.?.recommend.value) |entry| {
        if (cfg.role_rules.?.get(entry.RoleID) == null) continue;
        const front = cfg.battle_config.?.role(entry.RoleID) catch continue;
        if (std.mem.eql(u8, front.FrontBackType, entry.FrontBackType) and entry.FirstRecommendEquipList.len + entry.SecondRecommendEquipList.len >= 4) break entry.RoleID;
    } else return error.MissingBasicChoiceRecommendedRole;
    const actor = try state.addRole(recommended_role, 1);
    const token = for (state.active.?.consumables.items) |entry| {
        if (entry.item_id == 350107) break entry;
    } else return error.MissingBasicChoiceToken;
    try cfg.consumables.?.apply(&state, a, cfg, .{ .item_id = token.item_id, .group_id = token.group_id, .target = .{ .recommend = .{ .role_uid = actor.role.uid } } }, &granted);
    try std.testing.expectEqual(@as(u32, 1), tokenCount(&state));
    try std.testing.expectEqual(initial_equipment + 4, state.active.?.equipment.items.len);
    try std.testing.expectEqual(ordinary.uid, state.active.?.next_forge_uid - 1);

    // A full bench stores the authored205 -> Item99999 reward without a cell.
    // Failed pickup retains that same UID/reward; save/reload and retry do not
    // recreate the original equipment or drop the selected box reward.
    try state.start(a, cfg, .{ .season_id = cfg.season_id, .division_id = cfg.division_id });
    try state.active.?.augments.append(130601);
    const filler = for (state.active.?.role_rules.entries.items) |entry| {
        if (entry.ordinary_pool and entry.rarity == 1) break entry;
    } else return error.MissingBasicChoiceRole;
    for (0..9) |index| state.active.?.roles[index] = .{
        .uid = @intCast(100 + index),
        .role_id = filler.role_id,
        .star = filler.max_star,
        .pos_index = @intCast(14 + index),
    };
    state.active.?.role_count = 9;
    const full_equipment = state.active.?.equipment.items.len;
    const before_orbs = state.active.?.orbs.items.len;
    var full = TestWire.UpdateSource.init(a);
    defer full.deinit();
    try state.applyGrant(a, cfg, .{ .item_id = basic }, &full);
    try std.testing.expectEqual(before_orbs + 1, state.active.?.orbs.items.len);
    const pending = state.active.?.orbs.items[state.active.?.orbs.items.len - 1];
    try std.testing.expectEqual(@as(u32, 205), pending.reward.orb_id);
    try std.testing.expectEqual(@as(u32, 99999), pending.reward.item_id);
    try std.testing.expectEqual(@as(usize, 0), state.active.?.forge_count);
    try std.testing.expectEqual(full_equipment, state.active.?.equipment.items.len);
    var formations = Formation{};
    defer formations.deinit();
    const saved = try Save.encode(a, &state, &formations, cfg);
    defer a.free(saved);
    try Save.decode(a, saved, &state, &formations, cfg);
    try std.testing.expectError(error.GridFightBenchFull, state.collectOrb(a, cfg, pending.uid));
    try std.testing.expectEqual(before_orbs + 1, state.active.?.orbs.items.len);
    state.active.?.roles[0].pos_index = 1;
    var pickup = (try state.collectOrb(a, cfg, pending.uid)).?;
    defer pickup.deinit();
    try std.testing.expectEqual(before_orbs, state.active.?.orbs.items.len);
    try std.testing.expect((try state.collectOrb(a, cfg, pending.uid)) == null);
    const recovered = try newestBox(&state);
    try expectBasicBox(&state, recovered);
    var final = TestWire.UpdateSource.init(a);
    defer final.deinit();
    _ = try claim(&state, a, cfg, recovered, &final);
    try std.testing.expectEqual(full_equipment + 1, state.active.?.equipment.items.len);
    try std.testing.expectEqual(recovered.uid, state.active.?.next_forge_uid - 1);

    // The second API handles a created but unpublished ordinary Basic item.
    const unpublished = try state.addEquipment(basic, 1);
    try std.testing.expect(try Basic.onEquipmentGranted(&state, a, cfg, unpublished, &full, null));
    try std.testing.expectEqual(full_equipment + 1, state.active.?.equipment.items.len);
    try expectBasicBox(&state, try newestBox(&state));

    // Selling a worn Craftable returns two actual Basic recipe materials. The
    // shared grant path must convert both, including when all bench cells stay
    // occupied after selling a deployed role.
    try state.active.?.augments.append(230701);
    const recipe = for (state.active.?.equipment_rules.craft_rows.value) |entry| {
        if (entry.CostEquipList.len != 2) continue;
        if (!std.mem.eql(u8, (try state.active.?.equipment_rules.equipment(entry.CostEquipList[0])).EquipCategory, "Basic")) continue;
        if (!std.mem.eql(u8, (try state.active.?.equipment_rules.equipment(entry.CostEquipList[1])).EquipCategory, "Basic")) continue;
        break entry;
    } else return error.MissingBasicChoiceSplitRecipe;
    const worn = try state.addEquipment(recipe.CraftEquipID, 1);
    state.active.?.equipment.items[state.active.?.equipment.items.len - 1].role_uid = 100;
    const previous_equipment = try a.dupe(State.Equipment, state.active.?.equipment.items);
    defer a.free(previous_equipment);
    const before_split_orbs = state.active.?.orbs.items.len;
    const before_split_forge_uid = state.active.?.next_forge_uid;
    const sold = try state.recycleRole(cfg, 100);
    var split = TestWire.UpdateSource.init(a);
    defer split.deinit();
    try std.testing.expectEqual(@as(usize, 1), try Effects.onRoleSold(&state, a, cfg, sold.uid, previous_equipment, &split));
    try std.testing.expectEqual(before_split_orbs + 2, state.active.?.orbs.items.len);
    try std.testing.expectEqual(before_split_forge_uid, state.active.?.next_forge_uid);
    for (state.active.?.orbs.items[before_split_orbs..]) |orb| {
        try std.testing.expectEqual(@as(u32, 205), orb.reward.orb_id);
        try std.testing.expectEqual(@as(u32, 99999), orb.reward.item_id);
    }
    for (state.active.?.equipment.items) |item| try std.testing.expect(item.info.uid != worn.uid);
}

const protocol = @import("protocol");
const decomposerWire = protocol.client.grid_fight;

const Session = @import("Session.zig");
const Cache = @import("manager/config_mgr.zig").GameConfigCache;
const Kcp = @import("Kcp.zig");
const Packet = @import("Packet.zig");
const target = Effects.decomposer_item_id;

fn output(_: *anyopaque, _: []const u8) void {
    @panic("unexpected KCP flush");
}

fn send(a: std.mem.Allocator, session: *Session, id: u16, value: anytype) !void {
    const body = try value.encode(a);
    defer a.free(body);
    const frame = try Packet.encode(id, &.{}, body, a);
    defer a.free(frame);
    try session.onMessage(frame);
}
fn owned(state: *const State, uid: u32) !State.Equipment {
    for (state.active.?.equipment.items) |item| if (item.info.uid == uid) return item;
    return error.MissingDecomposerEquipment;
}

fn equipItem(state: *State, id: u32, uid: u32) !@import("GridFightEquipmentInfo.zig") {
    const item = try state.addEquipment(id, 9);
    _ = try state.dressEquipment(.{ .equipment_uid = item.uid, .role_uid = uid });
    return item;
}

test "GridFight decomposer converts owned and future Craftable identities preserving worn UIDs terminal grants crafting and Radiant fusion" {
    const a = std.testing.allocator;
    var cache: Cache = undefined;
    cache.grid_fight_config = try Config.load(a, "../resources/GridFightSeasonModule.json", "../resources/GridFightDivisionInfo.json");
    defer cache.grid_fight_config.?.deinit();
    const cfg = &cache.grid_fight_config.?;
    cfg.bootstrap.?.test_mode.enabled = false;
    cfg.bootstrap.?.orb.all_colors = false;
    const start = try cfg.lifecycle.?.firstAugment(cfg.bootstrap.?.normal.route_id, 2);
    cfg.bootstrap.?.normal.chapter_id = start.ChapterID;
    cfg.bootstrap.?.normal.section_id = start.SectionID;
    cfg.bootstrap.?.normal.stage_id = (try cfg.lifecycle.?.node(start)).StageID;
    var context: u8 = 0;
    var kcp = try Kcp.init(a, 1, 2, &context, output);
    defer kcp.deinit();
    var session = Session.init(std.net.Address.initIp4(.{ 127, 0, 0, 1 }, 0), &kcp, a, a, &cache);
    defer session.deinit();
    const state = &session.grid_fight_state;
    try state.start(a, cfg.*, .{ .season_id = cfg.season_id, .division_id = cfg.division_id });
    state.active.?.selected_portal_id = 109;
    const role_id = for (cfg.consumables.?.recommend.value) |entry| {
        const rule = cfg.role_rules.?.get(entry.RoleID) orelse continue;
        if (!rule.ordinary_pool) continue;
        const front = cfg.battle_config.?.role(entry.RoleID) catch continue;
        if (std.mem.eql(u8, front.FrontBackType, entry.FrontBackType) and entry.FirstRecommendEquipList.len + entry.SecondRecommendEquipList.len >= 4) break entry.RoleID;
    } else return error.MissingDecomposerRecommendedRole;
    const actor = try state.addRole(role_id, 1);
    const second_id = for (cfg.role_rules.?.entries.items) |entry| {
        if (entry.ordinary_pool and entry.role_id != role_id) break entry.role_id;
    } else return error.MissingDecomposerSecondRole;
    const crafter = try state.addRole(second_id, 1);
    const plain = for (cfg.equipment_rules.?.equipment_rows.value) |row| {
        if (row.ID != target and std.mem.eql(u8, row.EquipCategory, "Craftable") and row.DressRule.len == 0) break row.ID;
    } else return error.MissingDecomposerPlainEquipment;
    const unique = for (cfg.equipment_rules.?.equipment_rows.value) |row| {
        if (std.mem.eql(u8, row.EquipCategory, "Craftable") and std.mem.eql(u8, row.DressRule, "DressRuleUnique")) break row.ID;
    } else return error.MissingDecomposerUniqueEquipment;
    const gloves = for (cfg.equipment_rules.?.craft_rows.value) |recipe| {
        if (recipe.CostEquipList.len == 2 and std.mem.eql(u8, (try cfg.equipment_rules.?.equipment(recipe.CraftEquipID)).DressRule, "DressRuleAllSlotEmpty")) break recipe;
    } else return error.MissingDecomposerGloveRecipe;
    const worn_plain = try equipItem(state, plain, actor.role.uid);
    const worn_unique = try equipItem(state, unique, actor.role.uid);
    const existing_target = try equipItem(state, target, actor.role.uid);
    const bag_plain = try state.addEquipment(plain, 5);
    const basic = try state.addEquipment(350201, 9);
    const radiant = try state.addEquipment(35040101, 9);
    const emblem = try state.addEquipment(35051001, 9);
    const ingredient1 = try equipItem(state, gloves.CostEquipList[0], crafter.role.uid);
    const ingredient2 = try equipItem(state, gloves.CostEquipList[1], crafter.role.uid);
    const keeper = try equipItem(state, 350201, crafter.role.uid);
    const before_count = state.active.?.equipment.items.len;
    const before_uid = state.active.?.next_equipment_uid;
    state.active.?.augment_choices[0] = 331801;
    const acquire = decomposerWire.HandlePendingActionCsReq{ .action_id = 2, .payload = .{ .select_augment = .{ .augment_id = 331801 } } };
    const acquire_at = SessionTest.messageCount(&kcp);
    try send(a, &session, 8477, acquire);
    try std.testing.expectEqual(before_count + 1, state.active.?.equipment.items.len);
    try std.testing.expectEqual(before_uid + 1, state.active.?.next_equipment_uid);
    for ([_]@import("GridFightEquipmentInfo.zig"){ worn_plain, worn_unique, bag_plain }) |old| {
        const item = try owned(state, old.uid);
        try std.testing.expectEqual(target, item.info.item_id);
        try std.testing.expectEqual(old.source_type, item.info.source_type);
    }
    try std.testing.expectEqual(actor.role.uid, (try owned(state, worn_plain.uid)).role_uid);
    try std.testing.expectEqual(actor.role.uid, (try owned(state, worn_unique.uid)).role_uid);
    try std.testing.expectEqual(actor.role.uid, (try owned(state, existing_target.uid)).role_uid);
    for ([_]@import("GridFightEquipmentInfo.zig"){ basic, radiant, emblem, keeper }) |item| try std.testing.expectEqual(item.item_id, (try owned(state, item.uid)).info.item_id);
    var acquisition = try SessionTest.response(decomposerWire.SyncUpdateResultScNotify, &kcp, acquire_at + 1, 8711, a);
    defer acquisition.deinit();
    var removed: usize = 0;
    var role_updates: usize = 0;
    for (acquisition.sources.items) |source| for (source.updates.items) |update| {
        if (update.get_payload_ptr(.remove_items)) |items| removed += items.equipment.items.len;
        if (update.get_payload_ptr(.update_role)) |role| if (role.uid == actor.role.uid) {
            role_updates += 1;
            try std.testing.expectEqual(@as(usize, 3), role.equipment_uids.items.len);
        };
    };
    try std.testing.expectEqual(@as(usize, 3), removed);
    try std.testing.expectEqual(@as(usize, 1), role_updates);
    const duplicate_at = SessionTest.messageCount(&kcp);
    try send(a, &session, 8477, acquire);
    try std.testing.expectEqual(duplicate_at + 1, SessionTest.messageCount(&kcp));
    try std.testing.expectEqual(before_count + 1, state.active.?.equipment.items.len);

    // The same snapshot used by handlers restores newly allocated equipment
    // and its UID counter.331801 dominates231601 without minting a token.
    try state.active.?.augments.appendSlice(&.{ 231601, 130601 });
    var saved_active = try state.snapshotActive();
    defer State.discardActive(&saved_active);
    var source = decomposerWire.UpdateSource.init(a);
    defer source.deinit();
    const after_acquire_count = state.active.?.equipment.items.len;
    try state.applyGrant(a, cfg.*, .{ .item_id = unique }, &source);
    try std.testing.expectEqual(target, state.active.?.equipment.items[state.active.?.equipment.items.len - 1].info.item_id);
    state.restoreActive(&saved_active);
    try std.testing.expectEqual(after_acquire_count, state.active.?.equipment.items.len);
    try state.applyGrant(a, cfg.*, .{ .item_id = unique }, &source);
    const fusion_input = state.active.?.equipment.items[state.active.?.equipment.items.len - 1].info;
    try std.testing.expectEqual(target, fusion_input.item_id);
    try state.applyGrant(a, cfg.*, .{ .item_id = target }, &source);
    try std.testing.expectEqual(@as(u32, 0), tokenCount(state));

    // Crafting thief gloves while another item stays worn is legal because the
    // actual created result is ordinary35030507, not an AllSlotEmpty item.
    var craft = decomposerWire.EquipCraftCsReq.init(a);
    defer craft.deinit();
    craft.target_item_id = gloves.CraftEquipID;
    craft.role_uid = crafter.role.uid;
    craft.mode = @enumFromInt(1);
    try craft.cost_equipment_uids.appendSlice(&.{ ingredient1.uid, ingredient2.uid });
    const craft_at = SessionTest.messageCount(&kcp);
    const crafted_uid = state.active.?.next_equipment_uid;
    try send(a, &session, 8748, craft);
    var craft_reply = try SessionTest.response(decomposerWire.EquipCraftScRsp, &kcp, craft_at + 1, 8550, a);
    defer craft_reply.deinit();
    try std.testing.expectEqual(@as(u32, 0), craft_reply.retcode);
    try std.testing.expectEqual(target, (try owned(state, crafted_uid)).info.item_id);
    try std.testing.expectEqual(crafter.role.uid, (try owned(state, crafted_uid)).role_uid);
    try std.testing.expectEqual(crafter.role.uid, (try owned(state, keeper.uid)).role_uid);
    try std.testing.expectEqual(@as(u32, 0), tokenCount(state));

    // Advanced box choices still unify. Basic99999 choices stay terminal Basic.
    const advanced_forge = for (cfg.forge.?.tiers.items) |tier| {
        if (std.mem.eql(u8, tier.category, "Craftable")) break tier.forge_id;
    } else return error.MissingDecomposerAdvancedForge;
    try state.applyGrant(a, cfg.*, .{ .item_id = advanced_forge }, &source);
    const advanced_box = try newestBox(state);
    const box_uid = state.active.?.next_equipment_uid;
    try send(a, &session, try protocol.client.commands.toWire(.CmdGridFightUseForgeCsReq), decomposerWire.UseForgeCsReq{ .forge_uid = advanced_box.uid, .selection_index = 0 });
    try std.testing.expectEqual(target, (try owned(state, box_uid)).info.item_id);
    try state.applyGrant(a, cfg.*, .{ .item_id = 350201 }, &source);
    const basic_box = try newestBox(state);
    const basic_uid = state.active.?.next_equipment_uid;
    const last_forge_uid = state.active.?.next_forge_uid;
    try send(a, &session, try protocol.client.commands.toWire(.CmdGridFightUseForgeCsReq), decomposerWire.UseForgeCsReq{ .forge_uid = basic_box.uid, .selection_index = 0 });
    try std.testing.expectEqualStrings("Basic", (try cfg.equipment_rules.?.equipment((try owned(state, basic_uid)).info.item_id)).EquipCategory);
    try std.testing.expectEqual(last_forge_uid, state.active.?.next_forge_uid);

    // A previously owned token's real8672 terminal redemption becomes four
    // target items, without returning to231601 or130601 conversion loops.
    const token = try state.addConsumable(cfg.*, 350107);
    const recommendation_at = state.active.?.equipment.items.len;
    const request = decomposerWire.UseConsumableCsReq{ .item_id = 350107, .group_id = token.group_id, .target = .{ .recommend = .{ .role_uid = actor.role.uid } } };
    try send(a, &session, 8672, request);
    try std.testing.expectEqual(recommendation_at + 4, state.active.?.equipment.items.len);
    for (state.active.?.equipment.items[recommendation_at..]) |item| try std.testing.expectEqual(target, item.info.item_id);
    try std.testing.expectEqual(@as(u32, 0), tokenCount(state));
    try std.testing.expectEqual(last_forge_uid, state.active.?.next_forge_uid);
    try send(a, &session, 8672, request);
    try std.testing.expectEqual(recommendation_at + 4, state.active.?.equipment.items.len);

    //230801 converts a worn Basic reforge into the target and retains its role.
    try state.active.?.augments.append(230801);
    const roll = try state.addConsumable(cfg.*, 350103);
    const rolled_uid = state.active.?.next_equipment_uid;
    try send(a, &session, 8672, decomposerWire.UseConsumableCsReq{ .item_id = roll.item_id, .group_id = roll.group_id, .target = .{ .payload = .{ .roll = .{ .equipment_uid = keeper.uid, .role_uid = crafter.role.uid } } } });
    try std.testing.expectEqual(target, (try owned(state, rolled_uid)).info.item_id);
    try std.testing.expectEqual(crafter.role.uid, (try owned(state, rolled_uid)).role_uid);
    try std.testing.expectEqual(@as(u32, 0), tokenCount(state));

    //332301's Radiant fusion remains outside Craftable identity conversion.
    try state.active.?.augments.append(332301);
    const fused_uid = state.active.?.next_equipment_uid;
    try std.testing.expect(try Effects.fuseDress(state, a, .{ .equipment_uid = fusion_input.uid, .role_uid = actor.role.uid }, &source));
    try std.testing.expectEqual(try cfg.equipment_rules.?.upgradeResult(target), (try owned(state, fused_uid)).info.item_id);
    try std.testing.expectEqual(actor.role.uid, (try owned(state, fused_uid)).role_uid);
    try std.testing.expectEqualStrings("Radiant", (try cfg.equipment_rules.?.equipment((try owned(state, fused_uid)).info.item_id)).EquipCategory);
    try std.testing.expectEqual(@as(usize, 0), try Effects.convertOwnedAdvanced(state, a, &source));
    const equipment = try a.dupe(State.Equipment, state.active.?.equipment.items);
    defer a.free(equipment);
    const saved = try Save.encode(a, state, &session.grid_fight_formations, cfg.*);
    defer a.free(saved);
    try Save.decode(a, saved, state, &session.grid_fight_formations, cfg.*);
    try std.testing.expectEqualDeep(equipment, state.active.?.equipment.items);

    // Without331801, the existing231601 token behavior remains unchanged.
    try state.start(a, cfg.*, .{ .season_id = cfg.season_id, .division_id = cfg.division_id });
    try state.active.?.augments.append(231601);
    const ordinary_count = state.active.?.equipment.items.len;
    try state.applyGrant(a, cfg.*, .{ .item_id = plain }, &source);
    try std.testing.expectEqual(ordinary_count, state.active.?.equipment.items.len);
    try std.testing.expectEqual(@as(u32, 1), tokenCount(state));
}

fn smithCraft(a: std.mem.Allocator, session: *Session, role_uid: u32, materials: [2]u32, recipe_id: u32) !decomposerWire.SyncUpdateResultScNotify {
    var req = decomposerWire.EquipCraftCsReq.init(a);
    defer req.deinit();
    try req.cost_equipment_uids.appendSlice(&materials);
    req.role_uid = role_uid;
    req.target_item_id = recipe_id;
    const first = SessionTest.messageCount(session.kcp);
    try send(a, session, 8748, req);
    var reply = try SessionTest.response(decomposerWire.EquipCraftScRsp, session.kcp, first + 1, 8550, a);
    defer reply.deinit();
    try std.testing.expectEqual(@as(u32, 0), reply.retcode);
    return SessionTest.response(decomposerWire.SyncUpdateResultScNotify, session.kcp, first, 8711, a);
}
fn smithActivations(notify: decomposerWire.SyncUpdateResultScNotify) usize {
    var result: usize = 0;
    for (notify.sources.items) |source| {
        if (source.source_kind == 10 and std.mem.eql(u32, source.source_args.items, &.{360601})) result += 1;
    }
    return result;
}

test "GridFight Smith Blade craft charges count new equipment only and retain Radiant output across conversion save and replay" {
    const a = std.testing.allocator;
    var cache: Cache = undefined;
    cache.grid_fight_config = try Config.load(a, "../resources/GridFightSeasonModule.json", "../resources/GridFightDivisionInfo.json");
    defer cache.grid_fight_config.?.deinit();
    const cfg = &cache.grid_fight_config.?;
    cfg.bootstrap.?.test_mode.enabled = false;
    cfg.bootstrap.?.orb.all_colors = false;
    const start = try cfg.lifecycle.?.firstAugment(cfg.bootstrap.?.normal.route_id, 1);
    cfg.bootstrap.?.normal.chapter_id = start.ChapterID;
    cfg.bootstrap.?.normal.section_id = start.SectionID;
    cfg.bootstrap.?.normal.stage_id = (try cfg.lifecycle.?.node(start)).StageID;
    var context: u8 = 0;
    var kcp = try Kcp.init(a, 1, 2, &context, output);
    defer kcp.deinit();
    var session = Session.init(std.net.Address.initIp4(.{ 127, 0, 0, 1 }, 0), &kcp, a, a, &cache);
    defer session.deinit();
    const state = &session.grid_fight_state;
    try state.start(a, cfg.*, .{ .season_id = cfg.season_id, .division_id = cfg.division_id });
    state.active.?.selected_portal_id = 109;
    const recipe = for (cfg.equipment_rules.?.craft_rows.value) |row| {
        if (row.CostEquipList.len != 2) continue;
        const first = try cfg.equipment_rules.?.equipment(row.CostEquipList[0]);
        const second = try cfg.equipment_rules.?.equipment(row.CostEquipList[1]);
        if (!std.mem.eql(u8, first.EquipCategory, "Basic") or !std.mem.eql(u8, second.EquipCategory, "Basic")) continue;
        const radiant_id = cfg.equipment_rules.?.upgradeResult(row.CraftEquipID) catch continue;
        const radiant = try cfg.equipment_rules.?.equipment(radiant_id);
        if (std.mem.eql(u8, radiant.EquipCategory, "Radiant") and radiant.DressRule.len == 0) break row;
    } else return error.MissingSmithRecipe;
    const radiant_id = try cfg.equipment_rules.?.upgradeResult(recipe.CraftEquipID);
    var materials: [3][2]u32 = undefined;
    // Existing inventory must not retroactively recharge a newly acquired rule.
    for (&materials) |*pair| {
        pair[0] = (try state.addEquipment(recipe.CostEquipList[0], 9)).uid;
        pair[1] = (try state.addEquipment(recipe.CostEquipList[1], 9)).uid;
    }
    state.active.?.augment_choices[0] = 360601;
    try send(a, &session, 8477, decomposerWire.HandlePendingActionCsReq{
        .action_id = state.active.?.action_base + 2,
        .payload = .{ .select_augment = .{ .augment_id = 360601 } },
    });
    const blade = for (state.active.?.roles[0..state.active.?.role_count]) |role| {
        if (role.role_id == 1205) break role;
    } else return error.MissingSmithBlade;
    try std.testing.expectEqual(@as(u32, 1), state.active.?.smith_effects.charges);
    try std.testing.expectEqual(@as(u32, 0), state.active.?.smith_effects.equipment_progress);
    for (0..2) |index| {
        for (materials[index]) |uid| _ = try state.dressEquipment(.{ .equipment_uid = uid, .role_uid = blade.uid });
        var sync = try smithCraft(a, &session, blade.uid, materials[index], recipe.CraftEquipID);
        defer sync.deinit();
        const created = try owned(state, state.active.?.next_equipment_uid - 1);
        try std.testing.expectEqual(if (index == 0) radiant_id else recipe.CraftEquipID, created.info.item_id);
        try std.testing.expectEqual(blade.uid, created.role_uid);
        try std.testing.expectEqual(@as(usize, if (index == 0) 1 else 0), smithActivations(sync));
        try std.testing.expectEqual(@as(u32, 0), state.active.?.smith_effects.charges);
        try std.testing.expectEqual(@as(u32, @intCast(index + 1)), state.active.?.smith_effects.equipment_progress);
    }
    _ = try state.recycleRole(cfg.*, blade.uid);
    _ = try state.addEquipment(recipe.CostEquipList[0], 1);
    try std.testing.expectEqual(@as(u32, 2), state.active.?.smith_effects.equipment_progress);
    const returning = try state.addRole(1205, 1);
    var grant = decomposerWire.UpdateSource.init(a);
    defer grant.deinit();
    for (0..8) |_| try state.applyGrant(a, cfg.*, .{ .item_id = recipe.CostEquipList[0] }, &grant);
    try std.testing.expectEqual(@as(u32, 1), state.active.?.smith_effects.charges);
    try std.testing.expectEqual(@as(u32, 0), state.active.?.smith_effects.equipment_progress);
    var formations = @import("GridFightFormation.zig"){};
    defer formations.deinit();
    const saved = try Save.encode(a, state, &formations, cfg.*);
    defer a.free(saved);
    try Save.decode(a, saved, state, &formations, cfg.*);
    try std.testing.expectEqual(@as(u32, 1), state.active.?.smith_effects.charges);
    // Upgrade the authored Craftable first; final Radiant is neither331801's
    // Craftable replacement nor231601's recommendation-token conversion.
    try state.active.?.augments.appendSlice(&.{ 331801, 231601 });
    for (materials[2]) |uid| _ = try state.dressEquipment(.{ .equipment_uid = uid, .role_uid = returning.role.uid });
    var final = try smithCraft(a, &session, returning.role.uid, materials[2], recipe.CraftEquipID);
    defer final.deinit();
    const created = try owned(state, state.active.?.next_equipment_uid - 1);
    try std.testing.expectEqual(radiant_id, created.info.item_id);
    try std.testing.expectEqual(returning.role.uid, created.role_uid);
    try std.testing.expectEqual(@as(usize, 1), smithActivations(final));
    try std.testing.expectEqual(@as(u32, 0), tokenCount(state));
    try std.testing.expectEqual(@as(u32, 0), state.active.?.smith_effects.charges);
    try std.testing.expectEqual(@as(u32, 1), state.active.?.smith_effects.equipment_progress);
    var repeat = decomposerWire.EquipCraftCsReq.init(a);
    defer repeat.deinit();
    try repeat.cost_equipment_uids.appendSlice(&materials[2]);
    repeat.role_uid = returning.role.uid;
    repeat.target_item_id = recipe.CraftEquipID;
    const first = SessionTest.messageCount(&kcp);
    try send(a, &session, 8748, repeat);
    var rejected = try SessionTest.response(decomposerWire.EquipCraftScRsp, &kcp, first, 8550, a);
    defer rejected.deinit();
    try std.testing.expect(rejected.retcode != 0);
    try std.testing.expectEqual(@as(u32, 0), state.active.?.smith_effects.charges);
    try std.testing.expectEqual(@as(u32, 1), state.active.?.smith_effects.equipment_progress);
    // With no smith charge, a Craftable result becomes a231601token. Its
    // unpublished equipment UID must not recharge the ten-equipment counter.
    for (state.active.?.augments.items, 0..) |id, index| {
        if (id == 331801) {
            _ = state.active.?.augments.orderedRemove(index);
            break;
        }
    }
    const first_cost = try equipItem(state, recipe.CostEquipList[0], returning.role.uid);
    const second_cost = try equipItem(state, recipe.CostEquipList[1], returning.role.uid);
    try std.testing.expectEqual(@as(u32, 3), state.active.?.smith_effects.equipment_progress);
    var converted = try smithCraft(a, &session, returning.role.uid, .{ first_cost.uid, second_cost.uid }, recipe.CraftEquipID);
    defer converted.deinit();
    try std.testing.expectEqual(@as(usize, 0), smithActivations(converted));
    try std.testing.expectEqual(@as(u32, 1), tokenCount(state));
    try std.testing.expectEqual(@as(u32, 0), state.active.?.smith_effects.charges);
    try std.testing.expectEqual(@as(u32, 3), state.active.?.smith_effects.equipment_progress);
}

const expertGearEffects = @import("GridFightExpertGearEffects.zig");

fn action(a: std.mem.Allocator, session: *Session, req: TestWire.HandlePendingActionCsReq) !void {
    const body = try req.encode(a);
    defer a.free(body);
    const frame = try Packet.encode(8477, &.{}, body, a);
    defer a.free(frame);
    try session.onMessage(frame);
}
fn acquireExpertGear(a: std.mem.Allocator, session: *Session, cfg: Config, id: u32) !TestWire.SyncUpdateResultScNotify {
    const state = &session.grid_fight_state;
    while (!state.active.?.augment_required or state.active.?.selected_augment_id != null) {
        if (!try state.advanceNode(a, cfg)) return error.MissingExpertGearChoice;
    }
    state.active.?.augment_choices[0] = id;
    const first = SessionTest.messageCount(session.kcp);
    try action(a, session, .{ .action_id = state.active.?.action_base + 2, .payload = .{ .select_augment = .{ .augment_id = id } } });
    var ack = try SessionTest.response(TestWire.HandlePendingActionScRsp, session.kcp, first, 8757, a);
    defer ack.deinit();
    try std.testing.expectEqual(@as(u32, 0), ack.retcode);
    return SessionTest.response(TestWire.SyncUpdateResultScNotify, session.kcp, first + 1, 8711, a);
}
fn findRole(state: *const State, id: u32) !State.Role {
    for (state.active.?.roles[0..state.active.?.role_count]) |entry| if (entry.role_id == id) return entry;
    return error.MissingExpertGearRole;
}
fn pendingRoleOrb(state: *const State, id: u32) !State.Orb {
    for (state.active.?.orbs.items) |entry| if (entry.reward.role_id == id) return entry;
    return error.MissingExpertGearOrb;
}

fn expectLegalGear(state: *const State, role_id: u32) !usize {
    const actor = try findRole(state, role_id);
    var worn_count: usize = 0;
    for (state.active.?.equipment.items) |item| {
        if (item.role_uid != actor.uid) continue;
        var ids: [4]u32 = undefined;
        var length: usize = 0;
        for (state.active.?.equipment.items) |other| {
            if (other.role_uid != actor.uid or other.info.uid == item.info.uid) continue;
            ids[length] = other.info.item_id;
            length += 1;
        }
        try state.active.?.equipment_rules.validateDress(item.info.item_id, role_id, ids[0..length]);
        worn_count += 1;
    }
    return worn_count;
}
fn expectUnlocked(state: *const State, cfg: Config, id: u32) !void {
    try std.testing.expect(std.mem.indexOfScalar(u32, state.active.?.unlocked_experts.items, id) != null);
    const row = for (cfg.shop.?.roles.items) |entry| {
        if (entry.role_id == id) break entry;
    } else return error.MissingExpertGearShopRow;
    try std.testing.expect(cfg.shop.?.eligible(row, cfg.activity_module_id, state.active.?.unlocked_experts.items));
}

test "GridFight Expert starting bundles retain authored gear full-bench frozen rewards saves and ordinary equipment conversions" {
    const a = std.testing.allocator;
    var cache: Cache = undefined;
    cache.grid_fight_config = try Config.load(a, "../resources/GridFightSeasonModule.json", "../resources/GridFightDivisionInfo.json");
    defer cache.grid_fight_config.?.deinit();
    const cfg = &cache.grid_fight_config.?;
    cfg.bootstrap.?.test_mode.enabled = false;
    cfg.bootstrap.?.orb.all_colors = false;
    const start = try cfg.lifecycle.?.firstAugment(cfg.bootstrap.?.normal.route_id, 1);
    cfg.bootstrap.?.normal.chapter_id = start.ChapterID;
    cfg.bootstrap.?.normal.section_id = start.SectionID;
    cfg.bootstrap.?.normal.stage_id = (try cfg.lifecycle.?.node(start)).StageID;
    var context: u8 = 0;
    var kcp = try Kcp.init(a, 1, 2, &context, output);
    defer kcp.deinit();
    var session = Session.init(std.net.Address.initIp4(.{ 127, 0, 0, 1 }, 0), &kcp, a, a, &cache);
    defer session.deinit();
    const state = &session.grid_fight_state;
    try state.start(a, cfg.*, .{ .season_id = cfg.season_id, .division_id = cfg.division_id });
    state.active.?.selected_portal_id = 109;
    const original_equipment = state.active.?.equipment.items.len;
    var qingque = try acquireExpertGear(a, &session, cfg.*, 360301);
    defer qingque.deinit();
    try expectUnlocked(state, cfg.*, 1201);
    try std.testing.expectEqual(@as(u32, 1), (try findRole(state, 1201)).star);
    try std.testing.expectEqual(original_equipment + 3, state.active.?.equipment.items.len);
    for (state.active.?.equipment.items[original_equipment..]) |item| {
        try std.testing.expectEqualStrings("Emblem", (try cfg.equipment_rules.?.equipment(item.info.item_id)).EquipCategory);
        try std.testing.expect(item.role_uid == 0 or item.role_uid == (try findRole(state, 1201)).uid);
    }
    try std.testing.expectEqual(@as(usize, 3), try expectLegalGear(state, 1201));
    var rolls: u32 = 0;
    for (state.active.?.consumables.items) |item| if (item.item_id == 350103) {
        rolls += item.count;
    };
    try std.testing.expectEqual(@as(u32, 2), rolls);
    const old_action = state.active.?.action_base + 2;
    const repeat_at = SessionTest.messageCount(&kcp);
    try action(a, &session, .{ .action_id = old_action, .payload = .{ .select_augment = .{ .augment_id = 360301 } } });
    try std.testing.expectEqual(repeat_at + 1, SessionTest.messageCount(&kcp));
    try std.testing.expectEqual(original_equipment + 3, state.active.?.equipment.items.len);
    var gallagher = try acquireExpertGear(a, &session, cfg.*, 360501);
    defer gallagher.deinit();
    try expectUnlocked(state, cfg.*, 1301);
    try std.testing.expectEqual(original_equipment + 4, state.active.?.equipment.items.len);
    const glass = state.active.?.equipment.items[state.active.?.equipment.items.len - 1];
    try std.testing.expectEqual(@as(u32, 35030508), glass.info.item_id);
    try std.testing.expectEqual((try findRole(state, 1301)).uid, glass.role_uid);
    try std.testing.expectEqual(@as(usize, 1), try expectLegalGear(state, 1301));

    // Both full-bench Expert choices still unlock their shop identities. Their
    // complete role/gear rewards wait in fixed Orbs, with random Emblems frozen.
    try state.start(a, cfg.*, .{ .season_id = cfg.season_id, .division_id = cfg.division_id });
    state.active.?.selected_portal_id = 109;
    const filler = for (cfg.role_rules.?.entries.items) |entry| {
        if (entry.ordinary_pool and entry.rarity == 1) break entry;
    } else return error.MissingExpertGearFiller;
    for (0..9) |index| state.active.?.roles[index] = .{
        .uid = @intCast(100 + index),
        .role_id = filler.role_id,
        .star = filler.max_star,
        .pos_index = @intCast(14 + index),
    };
    state.active.?.role_count = 9;
    state.active.?.next_role_uid = 500;
    const full_equipment = state.active.?.equipment.items.len;
    const before_orbs = state.active.?.orbs.items.len;
    var full_qingque = try acquireExpertGear(a, &session, cfg.*, 360301);
    defer full_qingque.deinit();
    const frozen_qingque = try pendingRoleOrb(state, 1201);
    const emblems = frozen_qingque.reward.role_equipment;
    for (emblems[0..3], 0..) |id, index| {
        try std.testing.expectEqualStrings("Emblem", (try cfg.equipment_rules.?.equipment(id)).EquipCategory);
        try std.testing.expect(std.mem.indexOfScalar(u32, emblems[0..index], id) == null);
    }
    try std.testing.expectEqual(@as(u32, 0), emblems[3]);
    var full_gallagher = try acquireExpertGear(a, &session, cfg.*, 360501);
    defer full_gallagher.deinit();
    const frozen_gallagher = try pendingRoleOrb(state, 1301);
    try std.testing.expectEqualDeep([_]u32{ 35030508, 0, 0, 0 }, frozen_gallagher.reward.role_equipment);
    try std.testing.expectEqual(before_orbs + 2, state.active.?.orbs.items.len);
    try std.testing.expectEqual(full_equipment, state.active.?.equipment.items.len);
    try expectUnlocked(state, cfg.*, 1201);
    try expectUnlocked(state, cfg.*, 1301);
    const saved = try Save.encode(a, state, &session.grid_fight_formations, cfg.*);
    defer a.free(saved);
    try Save.decode(a, saved, state, &session.grid_fight_formations, cfg.*);
    try std.testing.expectEqualDeep(emblems, (try pendingRoleOrb(state, 1201)).reward.role_equipment);
    try std.testing.expectError(error.GridFightBenchFull, state.collectOrb(a, cfg.*, frozen_qingque.uid));
    try std.testing.expectEqualDeep(emblems, (try pendingRoleOrb(state, 1201)).reward.role_equipment);
    try std.testing.expectEqual(before_orbs + 2, state.active.?.orbs.items.len);
    state.active.?.roles[0].pos_index = 1;
    state.active.?.roles[1].pos_index = 2;
    var picked_qingque = (try state.collectOrb(a, cfg.*, frozen_qingque.uid)).?;
    defer picked_qingque.deinit();
    for (state.active.?.equipment.items[full_equipment..], emblems[0..3]) |item, id| try std.testing.expectEqual(id, item.info.item_id);
    var picked_gallagher = (try state.collectOrb(a, cfg.*, frozen_gallagher.uid)).?;
    defer picked_gallagher.deinit();
    try std.testing.expectEqual(full_equipment + 4, state.active.?.equipment.items.len);
    try std.testing.expectEqual(@as(usize, 3), try expectLegalGear(state, 1201));
    try std.testing.expectEqual(@as(usize, 1), try expectLegalGear(state, 1301));
    try std.testing.expect((try state.collectOrb(a, cfg.*, frozen_qingque.uid)) == null);
    try std.testing.expect((try state.collectOrb(a, cfg.*, frozen_gallagher.uid)) == null);
    try std.testing.expectEqual(full_equipment + 4, state.active.?.equipment.items.len);

    // The shared applyGrant path retains231601,130601 and331801 interactions.
    // Gallagher gives one token under231601, or one worn target under331801;
    // Qingque's three Emblems are never changed into Basic boxes or tokens.
    for ([_]bool{ false, true }) |decompose| {
        try state.start(a, cfg.*, .{ .season_id = cfg.season_id, .division_id = cfg.division_id });
        state.active.?.selected_portal_id = 109;
        try state.active.?.augments.appendSlice(&.{ 231601, 130601 });
        if (decompose) try state.active.?.augments.append(331801);
        const before_items = state.active.?.equipment.items.len;
        const before_forge = state.active.?.next_forge_uid;
        var converted = try acquireExpertGear(a, &session, cfg.*, 360501);
        defer converted.deinit();
        try std.testing.expectEqual(@as(u32, if (decompose) 0 else 1), tokenCount(state));
        try std.testing.expectEqual(before_items + @as(usize, if (decompose) 1 else 0), state.active.?.equipment.items.len);
        if (decompose) {
            const item = state.active.?.equipment.items[state.active.?.equipment.items.len - 1];
            try std.testing.expectEqual(@as(u32, 35030507), item.info.item_id);
            try std.testing.expectEqual((try findRole(state, 1301)).uid, item.role_uid);
        }
        const before_emblems = state.active.?.equipment.items.len;
        var emblems_choice = try acquireExpertGear(a, &session, cfg.*, 360301);
        defer emblems_choice.deinit();
        try std.testing.expectEqual(before_emblems + 3, state.active.?.equipment.items.len);
        for (state.active.?.equipment.items[before_emblems..]) |item| try std.testing.expectEqualStrings("Emblem", (try cfg.equipment_rules.?.equipment(item.info.item_id)).EquipCategory);
        try std.testing.expectEqual(@as(usize, 3), try expectLegalGear(state, 1201));
        try std.testing.expectEqual(before_forge, state.active.?.next_forge_uid);
        var unrelated = TestWire.UpdateSource.init(a);
        defer unrelated.deinit();
        try std.testing.expect(!try expertGearEffects.grantExpertRole(state, a, cfg.*, 360201, 1006, 1, &unrelated));
        try std.testing.expectEqual(@as(usize, 0), unrelated.updates.items.len);
    }
    // SilverWolf's expert invitation grants one loose4-cost implant, using
    // the same authored tier as the optional enhancement selector.
    try state.start(a, cfg.*, .{ .season_id = cfg.season_id, .division_id = cfg.division_id });
    state.active.?.selected_portal_id = 109;
    const before_implants = state.active.?.equipment.items.len;
    var silverwolf = try acquireExpertGear(a, &session, cfg.*, 253401);
    defer silverwolf.deinit();
    try expectUnlocked(state, cfg.*, 1006);
    try std.testing.expectEqual(before_implants + 1, state.active.?.equipment.items.len);
    const implant = state.active.?.equipment.items[before_implants];
    try std.testing.expectEqual(@as(u32, 0), implant.role_uid);
    const tier_matches = for (state.active.?.battle_trait_rules.enhancements.value) |entry| {
        if (entry.GroupID == 30062 and entry.SelectCondition.len == 0 and entry.EffectParamList.len != 0 and
            @as(u32, @intFromFloat(entry.EffectParamList[0].Value)) == implant.info.item_id) break true;
    } else false;
    try std.testing.expect(tier_matches);
    const role_count = state.active.?.role_count;
    const next_equipment = state.active.?.next_equipment_uid;
    try action(a, &session, .{ .action_id = state.active.?.action_base + 2, .payload = .{ .select_augment = .{ .augment_id = 253401 } } });
    try std.testing.expectEqual(next_equipment, state.active.?.next_equipment_uid);
    try std.testing.expectEqual(role_count, state.active.?.role_count);
    // The implant that grants another SilverWolf must succeed at full bench:
    // keep the item, unlock the expert and freeze its extra actor in an Orb.
    for (0..9) |index| state.active.?.roles[index] = .{
        .uid = @intCast(100 + index),
        .role_id = filler.role_id,
        .star = filler.max_star,
        .pos_index = @intCast(14 + index),
    };
    state.active.?.role_count = 9;
    state.active.?.next_role_uid = 1000;
    var implant_source = TestWire.UpdateSource.init(a);
    defer implant_source.deinit();
    try @import("GridFightEnhance.zig").grantImplant(state, a, cfg.*, 352405, &implant_source);
    try std.testing.expectEqual(before_implants + 2, state.active.?.equipment.items.len);
    try std.testing.expectEqual(@as(u32, 1), (try pendingRoleOrb(state, 1006)).reward.role_star);
}

fn roundBegin(state: *State, a: std.mem.Allocator, cfg: Config, notify: *TestWire.SyncUpdateResultScNotify) !usize {
    const current = &state.active.?;
    if (current.augment_required and current.selected_augment_id == null) current.selected_augment_id = current.augment_choices[0];
    const request = TestWire.HandlePendingActionCsReq{ .action_id = current.action_base + 3, .payload = .{ .round_begin = .{} } };
    if (state.repeatedAction(request)) return 0;
    try state.handleStage(request);
    return state.applyNodeStartEffects(a, cfg, notify);
}

fn totalExperience(state: *const State, cfg: Config) u32 {
    var total = state.active.?.exp;
    for (1..state.active.?.level) |level| total += cfg.progression.?.level(@intCast(level)).?.exp_to_next;
    return total;
}

test "GridFight Daylight authored family counts worn bag duplicate instances after saved acquisition and composes with EXP conversion" {
    const a = std.testing.allocator;
    var cfg = try Config.load(a, "../resources/GridFightSeasonModule.json", "../resources/GridFightDivisionInfo.json");
    defer cfg.deinit();
    cfg.bootstrap.?.test_mode.enabled = false;
    cfg.bootstrap.?.orb.all_colors = false;
    cfg.bootstrap.?.player.level = 8;
    cfg.bootstrap.?.player.role_max_num = cfg.progression.?.level(8).?.role_max_num;
    const family = [_]u32{ 35100001, 35100002, 35100003, 35100011, 35100012, 35100013, 35030107, 35030203, 35030307 };
    for (family) |id| try std.testing.expect(try cfg.equipment_rules.?.isDaylightOrPrototype(id));
    for ([_]u32{ 350201, 35030101, 35040107, 35051001 }) |id| {
        try std.testing.expect(!try cfg.equipment_rules.?.isDaylightOrPrototype(id));
    }

    var state = State{};
    defer state.deinit();
    try state.start(a, cfg, .{ .season_id = cfg.season_id, .division_id = cfg.division_id });
    state.active.?.equipment.clearRetainingCapacity();
    state.active.?.selected_portal_id = 101;
    state.active.?.augment_required = true;
    state.active.?.augment_choices = .{ 252401, 252401, 252401 };
    state.active.?.augment_choice_count = 1;
    _ = try state.selectAugment(.{ .action_id = state.active.?.action_base + 2, .payload = .{ .select_augment = .{ .augment_id = 252401 } } });
    var notify = TestWire.SyncUpdateResultScNotify.init(a);
    defer notify.deinit();
    _ = try state.applyAcquisitionEffects(a, cfg, .augment, 252401, &notify);
    const daylight_role = for (state.active.?.roles[0..state.active.?.role_count]) |role| {
        if (role.role_id == 1405) break role;
    } else return error.MissingOpeningRoleFixture;
    for (family) |id| _ = try state.addEquipment(id, 1);
    const worn_daylight = state.active.?.equipment.items[0].info.uid;
    const worn_prototype = state.active.?.equipment.items[6].info.uid;
    _ = try state.dressEquipment(.{ .role_uid = daylight_role.uid, .equipment_uid = worn_daylight });
    _ = try state.dressEquipment(.{ .role_uid = daylight_role.uid, .equipment_uid = worn_prototype });
    // Two extra copies of one prototype and one extra Daylight copy are each
    // separate equipment UIDs, rather than one reward per distinct identity.
    _ = try state.addEquipment(35030107, 1);
    _ = try state.addEquipment(35030107, 1);
    _ = try state.addEquipment(35100001, 1);
    for ([_]u32{ 350201, 35030101, 35040107, 35051001 }) |id| _ = try state.addEquipment(id, 1);
    const initial_experience = totalExperience(&state, cfg);
    try std.testing.expectEqual(@as(usize, 0), try roundBegin(&state, a, cfg, &notify));
    try std.testing.expectEqual(initial_experience, totalExperience(&state, cfg));

    var formations = Formation{};
    defer formations.deinit();
    const saved = try Save.encode(a, &state, &formations, cfg);
    defer a.free(saved);
    try Save.decode(a, saved, &state, &formations, cfg);
    try std.testing.expect(state.active.?.daylight_effects.acquired);
    try std.testing.expectEqual(@as(usize, 0), try roundBegin(&state, a, cfg, &notify));
    try std.testing.expectEqual(initial_experience, totalExperience(&state, cfg));
    try std.testing.expect(try state.advanceNode(a, cfg));
    const before_reward = notify.sources.items.len;
    _ = try roundBegin(&state, a, cfg, &notify);
    try std.testing.expectEqual(initial_experience + 12, totalExperience(&state, cfg));
    try std.testing.expectEqual(before_reward + 1, notify.sources.items.len);
    const payout = notify.sources.items[before_reward];
    try std.testing.expectEqual(@as(u32, 10), payout.source_kind);
    try std.testing.expectEqual(@as(u32, 252401), payout.source_args.items[0]);
    var worn: usize = 0;
    for (state.active.?.equipment.items) |item| {
        if (item.info.uid == worn_daylight or item.info.uid == worn_prototype) {
            try std.testing.expectEqual(daylight_role.uid, item.role_uid);
            worn += 1;
        }
    }
    try std.testing.expectEqual(@as(usize, 2), worn);
    try std.testing.expectEqual(@as(usize, 0), try roundBegin(&state, a, cfg, &notify));
    try std.testing.expectEqual(initial_experience + 12, totalExperience(&state, cfg));

    // Ownership is recounted on the next real node, and the ordinary reward
    // path lets103601convert this non-purchased EXP into the same coin amount.
    _ = try state.addEquipment(35100002, 1);
    try state.active.?.augments.append(103601);
    const before_conversion_gold = state.active.?.gold;
    const before_conversion_experience = totalExperience(&state, cfg);
    try std.testing.expect(try state.advanceNode(a, cfg));
    _ = try roundBegin(&state, a, cfg, &notify);
    try std.testing.expectEqual(before_conversion_gold + 13, state.active.?.gold);
    try std.testing.expectEqual(before_conversion_experience, totalExperience(&state, cfg));
    const converted = notify.sources.items[notify.sources.items.len - 1];
    try std.testing.expectEqual(@as(u32, 252401), converted.source_args.items[0]);
    try std.testing.expectEqual(@as(?u32, before_conversion_gold + 13), converted.updates.items[0].get_payload(.gold_total));
}

// Seed only the input equipment and three wearers; use production storage and operations.
fn equipmentState(a: std.mem.Allocator, cfg: Config) !State {
    var state = State{};
    errdefer state.deinit();
    try state.start(a, cfg, .{ .season_id = cfg.season_id, .division_id = cfg.division_id });
    const current = &state.active.?;
    current.equipment.clearRetainingCapacity();
    current.consumables.clearRetainingCapacity();
    current.augments.clearRetainingCapacity();
    current.gold = 0;
    current.action_base = 100;
    current.role_count = 3;
    const role_id = current.equipment_rules.role_rows.value[0].ID;
    for (current.roles[0..3], 0..) |*role, index| {
        role.* = .{ .uid = @intCast((index + 1) * 10), .role_id = role_id, .star = 1, .pos_index = @intCast(14 + index) };
    }
    return state;
}

fn addWorn(state: *State, id: u32, role_uid: u32) !@import("GridFightEquipmentInfo.zig") {
    const item = try state.addEquipment(id, 1);
    _ = try state.dressEquipment(.{ .equipment_uid = item.uid, .role_uid = role_uid });
    return item;
}

test "GridFight dice temporary pairs persist per node transfer with parent and expire without permanent rewards" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var cfg = try @import("GridFightConfig.zig").load(std.testing.allocator, "../resources/GridFightSeasonModule.json", "../resources/GridFightDivisionInfo.json");
    defer cfg.deinit();
    var state = try equipmentState(a, cfg);
    defer state.deinit();
    const rules = &state.active.?.equipment_rules;
    var random = std.Random.DefaultPrng.init(417);
    const dice = try addWorn(&state, 35030404, 10);
    const privileged = try addWorn(&state, 35040404, 20);
    var source = TestWire.UpdateSource.init(a);
    try std.testing.expectEqual(@as(usize, 2), try Effects.syncDice(&state, a, cfg, random.random(), &source));
    try std.testing.expectEqual(@as(usize, 6), state.active.?.equipment.items.len);
    const first_uid = state.active.?.next_equipment_uid;
    const before = try a.dupe(State.Equipment, state.active.?.equipment.items);
    for (state.active.?.equipment.items) |child| {
        if (child.dice_parent_uid == 0) continue;
        try std.testing.expect(child.info.is_temporary);
        try std.testing.expectEqual(@as(u32, 2), child.info.source_type);
        const pool = if (child.dice_parent_uid == dice.uid) "Craftable" else "Radiant";
        try std.testing.expectEqualStrings(pool, (try rules.equipment(child.info.item_id)).EquipCategory);
        try std.testing.expect(!std.mem.eql(u8, (try rules.equipment(child.info.item_id)).DressRule, "DressRuleAllSlotEmpty"));
    }
    // JSON is the production save representation for the Equipment slice;
    // restoring it must retain the resolved pair and parent-node relation.
    const saved = try std.json.stringifyAlloc(a, state.active.?.equipment.items, .{});
    const restored = try std.json.parseFromSlice([]State.Equipment, a, saved, .{});
    state.active.?.equipment.clearRetainingCapacity();
    try state.active.?.equipment.appendSlice(restored.value);
    const updates_at = source.updates.items.len;
    try std.testing.expectEqual(@as(usize, 0), try Effects.syncDice(&state, a, cfg, random.random(), &source));
    try std.testing.expectEqual(updates_at, source.updates.items.len);
    try std.testing.expectEqualDeep(before, state.active.?.equipment.items);
    // Identity replacement may detach a child while the parent's recorded
    // owner stays unchanged. Restore that exact saved pair once, without a roll.
    state.active.?.roles[0].role_id = rules.role_rows.value[1].ID;
    for (state.active.?.equipment.items) |*child| if (child.dice_parent_uid == dice.uid) {
        child.role_uid = 0;
        break;
    };
    try std.testing.expectEqual(@as(usize, 1), try Effects.syncDice(&state, a, cfg, random.random(), &source));
    try std.testing.expectEqual(first_uid, state.active.?.next_equipment_uid);
    try std.testing.expectEqualDeep(before, state.active.?.equipment.items);
    const rebound_updates = source.updates.items.len;
    try std.testing.expectEqual(@as(usize, 0), try Effects.syncDice(&state, a, cfg, random.random(), &source));
    try std.testing.expectEqual(rebound_updates, source.updates.items.len);
    // Transfer the parent without rerolling the already resolved identities.
    state.active.?.equipment.items[0].role_uid = 30;
    _ = try Effects.syncDice(&state, a, cfg, random.random(), &source);
    try std.testing.expectEqual(first_uid, state.active.?.next_equipment_uid);
    for (state.active.?.equipment.items) |child| if (child.dice_parent_uid == dice.uid) {
        try std.testing.expectEqual(@as(u32, 30), child.role_uid);
    };
    state.active.?.action_base += 100;
    _ = try Effects.syncDice(&state, a, cfg, random.random(), &source);
    try std.testing.expectEqual(@as(usize, 6), state.active.?.equipment.items.len);
    for (state.active.?.equipment.items) |child| if (child.dice_parent_uid != 0) {
        try std.testing.expect(child.info.uid >= first_uid);
    };
    // Custom service constrains only the ordinary die to this role's
    // authored recommendations. A new role/form checks the entire pair again.
    const old_radiant = try a.dupe(State.Equipment, state.active.?.equipment.items);
    try state.active.?.augments.append(330401);
    for ([_]u32{ 1001, 1003 }) |wearer_id| {
        state.active.?.roles[2].role_id = wearer_id;
        _ = try Effects.syncDice(&state, a, cfg, random.random(), &source);
        const front = try cfg.battle_config.?.role(wearer_id);
        const rec = for (cfg.consumables.?.recommend.value) |entry| {
            if (entry.RoleID == wearer_id and std.mem.eql(u8, entry.FrontBackType, front.FrontBackType)) break entry;
        } else return error.MissingDiceRecommendations;
        var regular_count: usize = 0;
        for (state.active.?.equipment.items) |item| {
            if (item.dice_parent_uid == dice.uid) {
                regular_count += 1;
                try std.testing.expect(std.mem.indexOfScalar(u32, rec.FirstRecommendEquipList, item.info.item_id) != null or
                    std.mem.indexOfScalar(u32, rec.SecondRecommendEquipList, item.info.item_id) != null);
            }
            if (item.dice_parent_uid == privileged.uid) {
                const previous = for (old_radiant) |old| {
                    if (old.info.uid == item.info.uid) break old;
                } else return error.UnexpectedRadiantReroll;
                try std.testing.expectEqual(previous.info.item_id, item.info.item_id);
            }
        }
        try std.testing.expectEqual(@as(usize, 2), regular_count);
        const next_uid = state.active.?.next_equipment_uid;
        try std.testing.expectEqual(@as(usize, 0), try Effects.syncDice(&state, a, cfg, random.random(), &source));
        try std.testing.expectEqual(next_uid, state.active.?.next_equipment_uid);
    }
    // Undressing one die removes only its generated pair. Removing the other
    // parent (craft/sale) removes its pair even if old role UIDs are still live.
    state.active.?.equipment.items[0].role_uid = 0;
    _ = try Effects.syncDice(&state, a, cfg, random.random(), &source);
    try std.testing.expectEqual(@as(usize, 4), state.active.?.equipment.items.len);
    for (state.active.?.equipment.items, 0..) |item, i| if (item.info.uid == privileged.uid) {
        _ = state.active.?.equipment.orderedRemove(i);
        break;
    };
    _ = try Effects.syncDice(&state, a, cfg, random.random(), &source);
    try std.testing.expectEqual(@as(usize, 1), state.active.?.equipment.items.len);
    try std.testing.expectEqual(dice.uid, state.active.?.equipment.items[0].info.uid);
    try std.testing.expectEqual(@as(usize, 0), state.active.?.consumables.items.len);
}

test "GridFight crown ownership capacity and worn phase income persist through pause transfer and replay" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var cfg = try Config.load(a, "../resources/GridFightSeasonModule.json", "../resources/GridFightDivisionInfo.json");
    defer cfg.deinit();
    cfg.bootstrap.?.test_mode.enabled = false;
    var state = try equipmentState(a, cfg);
    defer state.deinit();
    const crown = try state.addEquipment(350701, 1);
    _ = try state.addEquipment(350201, 1);
    var source = TestWire.UpdateSource.init(a);
    // Bag ownership increases capacity, but only a real wearer advances income.
    try std.testing.expectEqual(@as(u32, 1), try Effects.populationBonus(&state.active.?));
    try std.testing.expectEqual(@as(usize, 0), try Effects.onCrownNodeStart(&state, a, &source));
    state.active.?.equipment.items[0].role_uid = 10;
    try std.testing.expectEqual(@as(usize, 0), try Effects.onCrownNodeStart(&state, a, &source));
    state.active.?.action_base += 100;
    _ = try Effects.onCrownNodeStart(&state, a, &source);
    state.active.?.action_base += 100;
    _ = try Effects.onCrownNodeStart(&state, a, &source);
    try std.testing.expectEqual(@as(u32, 0), state.active.?.gold);
    // Use the same JSON representation as the production Equipment save slice.
    const saved = try std.json.stringifyAlloc(a, state.active.?.equipment.items, .{});
    const restored = try std.json.parseFromSlice([]State.Equipment, a, saved, .{});
    state.active.?.equipment.clearRetainingCapacity();
    try state.active.?.equipment.appendSlice(restored.value);
    try std.testing.expectEqual(@as(usize, 0), try Effects.onCrownNodeStart(&state, a, &source));
    state.active.?.equipment.items[0].role_uid = 0;
    state.active.?.action_base += 100;
    _ = try Effects.onCrownNodeStart(&state, a, &source);
    try std.testing.expectEqual(@as(u32, 1), try Effects.populationBonus(&state.active.?));
    // A later wearer retains this crown's two completed phases.
    state.active.?.equipment.items[0].role_uid = 20;
    state.active.?.action_base += 100;
    _ = try Effects.onCrownNodeStart(&state, a, &source);
    try std.testing.expectEqual(@as(u32, 1), state.active.?.gold);
    try std.testing.expectEqual(@as(usize, 1), source.updates.items.len);
    try std.testing.expectEqual(@as(?u32, 1), source.updates.items[0].get_payload(.gold_total));
    try std.testing.expectEqual(@as(usize, 0), try Effects.onCrownNodeStart(&state, a, &source));
    try std.testing.expectEqual(@as(usize, 1), source.updates.items.len);
    try std.testing.expectEqual(crown.uid, state.active.?.equipment.items[0].info.uid);
    _ = state.active.?.equipment.orderedRemove(0);
    try std.testing.expectEqual(@as(u32, 0), try Effects.populationBonus(&state.active.?));
    state.active.?.action_base += 100;
    _ = try Effects.onCrownNodeStart(&state, a, &source);
    try std.testing.expectEqual(@as(u32, 1), state.active.?.gold);

    // Exercise the production population API: a bag crown permits the extra
    // deployed member, survives recalculation/save, then removal closes the slot.
    var live = State{};
    defer live.deinit();
    try live.start(a, cfg, .{ .season_id = cfg.season_id, .division_id = cfg.division_id });
    live.active.?.level = 1;
    live.active.?.exp = 0;
    try live.grantExperience(cfg, 0);
    const base_limit = live.active.?.role_max_num;
    const bag_crown = try live.addEquipment(350701, 1);
    var population = TestWire.UpdateSource.init(a);
    defer population.deinit();
    try live.synchronizePopulation(&population);
    try std.testing.expectEqual(base_limit + 1, live.active.?.role_max_num);
    const synced = population.updates.items.len;
    try live.synchronizePopulation(&population);
    try std.testing.expectEqual(synced, population.updates.items.len);
    const filler = for (live.active.?.role_rules.entries.items) |entry| {
        if (entry.ordinary_pool and entry.rarity == 1) break entry.role_id;
    } else return error.MissingCrownRole;
    live.active.?.forge_count = 0;
    live.active.?.role_count = base_limit + 1;
    var placement = TestWire.UpdatePosCsReq.init(a);
    defer placement.deinit();
    for (live.active.?.roles[0..live.active.?.role_count], 0..) |*role, index| {
        role.* = .{ .uid = @intCast(100 + index), .role_id = filler, .star = 1, .pos_index = @intCast(14 + index) };
        try placement.positions.append(.{ .uid = role.uid, .pos_index = @intCast(1 + index) });
    }
    try live.updatePositions(placement);
    try live.grantExperience(cfg, 4);
    const level_limit = cfg.progression.?.level(live.active.?.level).?.role_max_num;
    try std.testing.expectEqual(level_limit + 1, live.active.?.role_max_num);
    var formations = Formation{};
    defer formations.deinit();
    const live_saved = try Save.encode(a, &live, &formations, cfg);
    try Save.decode(a, live_saved, &live, &formations, cfg);
    try std.testing.expectEqual(level_limit + 1, try State.populationLimit(&live.active.?));
    for (live.active.?.equipment.items, 0..) |item, index| if (item.info.uid == bag_crown.uid) {
        _ = live.active.?.equipment.orderedRemove(index);
        break;
    };
    try live.synchronizePopulation(&population);
    try std.testing.expectEqual(level_limit, live.active.?.role_max_num);
    // Remove any level-up difference before testing the now closed extra slot.
    live.active.?.role_max_num = base_limit;
    try std.testing.expectError(error.GridFightPopulationFull, live.updatePositions(placement));
}

test "GridFight NPC creation movement snapshot save and battle stay separate from hero population" {
    const a = std.testing.allocator;
    var cache: Cache = undefined;
    cache.grid_fight_config = try Config.load(a, "../resources/GridFightSeasonModule.json", "../resources/GridFightDivisionInfo.json");
    defer cache.grid_fight_config.?.deinit();
    cache.trial_config = try @import("TrialState.zig").load(a, "../resources/TrialAvatarConfig.json");
    defer cache.trial_config.?.deinit();
    const cfg = &cache.grid_fight_config.?;
    cfg.bootstrap.?.test_mode.enabled = false;
    cfg.bootstrap.?.orb.all_colors = false;
    const start = try cfg.lifecycle.?.firstAugment(cfg.bootstrap.?.normal.route_id, 1);
    cfg.bootstrap.?.normal.chapter_id = start.ChapterID;
    cfg.bootstrap.?.normal.section_id = start.SectionID;
    cfg.bootstrap.?.normal.stage_id = (try cfg.lifecycle.?.node(start)).StageID;
    var context: u8 = 0;
    var kcp = try Kcp.init(a, 1, 2, &context, output);
    defer kcp.deinit();
    var session = Session.init(std.net.Address.initIp4(.{ 127, 0, 0, 1 }, 0), &kcp, a, a, &cache);
    defer session.deinit();
    const state = &session.grid_fight_state;
    try state.start(a, cfg.*, .{ .season_id = cfg.season_id, .division_id = cfg.division_id });
    state.active.?.selected_portal_id = 109;
    _ = try state.addRole(1004, 1);
    state.active.?.roles[0].pos_index = 1;
    const base_population = try State.populationLimit(&state.active.?);
    var empty_peppy = try acquireExpertGear(a, &session, cfg.*, 103401);
    defer empty_peppy.deinit();
    try std.testing.expectEqual(@as(usize, 1), state.active.?.npc_count);
    try std.testing.expectEqual(base_population, try State.populationLimit(&state.active.?));
    const first = state.active.?.npcs[0];
    try std.testing.expectEqual(@as(u32, 1), first.npc_id);
    var seen_add = false;
    for (empty_peppy.sources.items) |source| for (source.updates.items) |update| {
        if (update.get_payload_ptr(.add_npc)) |npc| {
            seen_add = true;
            try std.testing.expectEqual(first.uid, npc.uid);
        }
    };
    try std.testing.expect(seen_add);
    var diamond_peppy = try acquireExpertGear(a, &session, cfg.*, 231101);
    defer diamond_peppy.deinit();
    try std.testing.expectEqual(@as(usize, 2), state.active.?.npc_count);
    try std.testing.expectEqual(@as(usize, 1), state.active.?.role_count);
    try std.testing.expectEqual(base_population + 1, try State.populationLimit(&state.active.?));
    try std.testing.expectEqual(@as(u32, 2), state.active.?.npcs[1].npc_id);
    var ignored = TestWire.SyncUpdateResultScNotify.init(a);
    defer ignored.deinit();
    _ = try state.acquireOwnedAugment(a, cfg.*, 103401, false, &ignored);
    try std.testing.expectEqual(@as(usize, 2), state.active.?.npc_count);
    const gear_before = state.active.?.equipment.items.len;
    var emblem_peppy = try acquireExpertGear(a, &session, cfg.*, 350601);
    defer emblem_peppy.deinit();
    try std.testing.expectEqual(@as(usize, 3), state.active.?.npc_count);
    const adorned = state.active.?.npcs[2];
    try std.testing.expectEqual(@as(u32, 4), adorned.npc_id);
    try std.testing.expectEqual(gear_before + 3, state.active.?.equipment.items.len);
    var traits = std.ArrayList(u32).init(a);
    defer traits.deinit();
    for (state.active.?.equipment.items[gear_before..]) |item| {
        try std.testing.expectEqual(adorned.uid, item.role_uid);
        try std.testing.expect(!item.info.is_temporary);
        const row = try cfg.equipment_rules.?.equipment(item.info.item_id);
        try std.testing.expectEqualStrings("Emblem", row.EquipCategory);
        const trait_id = row.EquipFuncParamList[0];
        try std.testing.expect(std.mem.indexOfScalar(u32, traits.items, trait_id) == null);
        try traits.append(trait_id);
    }
    var formations = @import("GridFightFormation.zig"){};
    defer formations.deinit();
    const saved = try @import("GridFightSave.zig").encode(a, state, &formations, cfg.*);
    defer a.free(saved);
    try @import("GridFightSave.zig").decode(a, saved, state, &formations, cfg.*);
    var snapshot = (try state.makeInfo(a, cfg.activity_module_id)).?;
    defer snapshot.deinit();
    var seen_snapshot = false;
    for (snapshot.components.items) |component| if (component.get_payload_ptr(.team)) |team| {
        seen_snapshot = true;
        try std.testing.expectEqual(@as(usize, 3), team.npcs.items.len);
        try std.testing.expectEqual(first.uid, team.npcs.items[0].uid);
    };
    try std.testing.expect(seen_snapshot);
    var move = TestWire.UpdatePosCsReq.init(a);
    defer move.deinit();
    try move.positions.append(.{ .uid = first.uid, .pos_index = 8 });
    const body = try move.encode(a);
    defer a.free(body);
    const frame = try Packet.encode(8743, &.{}, body, a);
    defer a.free(frame);
    const at = SessionTest.messageCount(&kcp);
    try session.onMessage(frame);
    var ack = try SessionTest.response(TestWire.UpdatePosScRsp, &kcp, at, 8543, a);
    defer ack.deinit();
    try std.testing.expectEqual(@as(u32, 0), ack.retcode);
    var moved = try SessionTest.response(TestWire.SyncUpdateResultScNotify, &kcp, at + 1, 8711, a);
    defer moved.deinit();
    var seen_move = false;
    for (moved.sources.items) |source| for (source.updates.items) |update| {
        if (update.get_payload_ptr(.update_npc)) |npc| {
            seen_move = true;
            try std.testing.expectEqual(@as(u32, 8), npc.pos_index);
        }
    };
    try std.testing.expect(seen_move);
    var battle = try @import("GridFightBattle.zig").build(a, &state.active.?, cfg, .{ .trials = &cache.trial_config.? }, 501, 17);
    defer battle.deinit();
    try std.testing.expectEqual(@as(usize, 1), battle.grid_fight_data.?.roles.items.len);
    try std.testing.expectEqual(@as(usize, 3), battle.grid_fight_data.?.npcs.items.len);
    try std.testing.expectEqual(first.uid, battle.grid_fight_data.?.npcs.items[0].uid);
    try std.testing.expectEqual(@as(usize, 3), battle.grid_fight_data.?.npcs.items[2].equipment.items.len);
    for (traits.items) |trait_id| {
        const found = search: for (battle.grid_fight_data.?.traits.items) |trait| {
            if (trait.team_trait_id != trait_id) continue;
            for (trait.members.items) |member| if (@intFromEnum(member.member_type) == 2 and @intFromEnum(member.source_type) == 2) break :search true;
        } else false;
        try std.testing.expect(found);
    }
    // Independent native getter evidence: AddNPC1432 and UpdateNPC1082.
    var golden = TestWire.Update{ .payload = .{ .add_npc = TestWire.NpcInfo.init(a) } };
    defer golden.deinit();
    golden.get_payload_ptr(.add_npc).?.pos_index = 5;
    golden.get_payload_ptr(.add_npc).?.uid = 100;
    golden.get_payload_ptr(.add_npc).?.npc_id = 1;
    const encoded = try golden.encode(a);
    defer a.free(encoded);
    try std.testing.expectEqualSlices(u8, &.{ 0xc2, 0x59, 6, 0x10, 5, 0x70, 100, 0x78, 1 }, encoded);

    // Source rewards must create their NPC and its inventory references together.
    try state.start(a, cfg.*, .{ .season_id = cfg.season_id, .division_id = cfg.division_id });
    state.active.?.selected_portal_id = 115;
    var additions = TestWire.SyncUpdateResultScNotify.init(a);
    defer additions.deinit();
    _ = try state.applyAcquisitionEffects(a, cfg.*, .portal, 115, &additions);
    try std.testing.expectEqual(@as(usize, 1), state.active.?.npc_count);
    const emblem_uid = state.active.?.npcs[0].uid;
    var emblems: usize = 0;
    for (state.active.?.equipment.items) |item| if (item.role_uid == emblem_uid) {
        emblems += 1;
    };
    try std.testing.expectEqual(@as(usize, 3), emblems);
    var lucky = try acquireExpertGear(a, &session, cfg.*, 103501);
    defer lucky.deinit();
    const Npcs = @import("GridFightNpc.zig");
    const gold_before = state.active.?.gold;
    var applied_result = @import("protocol").client.grid_fight_battle.EndBattleStageNotify.init(a);
    defer applied_result.deinit();
    _ = try Npcs.onBattleEnd(state, a, cfg.*, true, &applied_result, &additions);
    try std.testing.expectEqual(gold_before + 2, state.active.?.gold);
    // A later heal must not hide an earlier loss in the actual settlement.
    try applied_result.hp_changes.append(.{ .before_hp = 100, .after_hp = 99, .reason = @enumFromInt(1) });
    try applied_result.hp_changes.append(.{ .before_hp = 99, .after_hp = 100, .reason = @enumFromInt(103) });
    _ = try Npcs.onBattleEnd(state, a, cfg.*, true, &applied_result, &additions);
    applied_result.hp_changes.clearRetainingCapacity();
    _ = try Npcs.onBattleEnd(state, a, cfg.*, false, &applied_result, &additions);
    try std.testing.expectEqual(gold_before + 2, state.active.?.gold);
    var raccoon = try acquireExpertGear(a, &session, cfg.*, 203901);
    defer raccoon.deinit();
    const raccoon_uid = state.active.?.npcs[2].uid;
    for (state.active.?.equipment.items) |item| {
        if (item.role_uid == raccoon_uid and item.info.item_id == 35051008) break;
    } else return error.MissingNpcEquipment;
    var brothers = try acquireExpertGear(a, &session, cfg.*, 304101);
    defer brothers.deinit();
    var npc_dice = TestWire.UpdateSource.init(a);
    defer npc_dice.deinit();
    const Dice = @import("GridFightEquipmentEffects.zig");
    _ = try Dice.syncDice(state, a, cfg.*, std.crypto.random, &npc_dice);
    var npc_child_uids = std.ArrayList(u32).init(a);
    defer npc_child_uids.deinit();
    for (state.active.?.npcs[0..state.active.?.npc_count]) |npc| {
        if (npc.npc_id != 108 and npc.npc_id != 109) continue;
        var info = try @import("GridFightNpc.zig").info(a, &state.active.?, npc);
        defer info.deinit();
        try std.testing.expectEqual(@as(usize, 3), info.equipment_uids.items.len);
        for (state.active.?.equipment.items) |item| if (item.role_uid == npc.uid and item.dice_parent_uid != 0) try npc_child_uids.append(item.info.uid);
    }
    try std.testing.expectEqual(@as(usize, 4), npc_child_uids.items.len);
    try std.testing.expectEqual(@as(usize, 0), try Dice.syncDice(state, a, cfg.*, std.crypto.random, &npc_dice));
    const hero = try state.addRole(1004, 1);
    state.active.?.roles[0].pos_index = 1;
    const matching_die = try state.addEquipment(35030404, 1);
    _ = try state.dressEquipment(.{ .equipment_uid = matching_die.uid, .role_uid = hero.role.uid });
    const before_node = state.active.?.gold;
    _ = try Npcs.onNodeStart(state, a, cfg.*, &additions);
    try std.testing.expectEqual(before_node + 4, state.active.?.gold);
    var workers = TestWire.SyncUpdateResultScNotify.init(a);
    defer workers.deinit();
    _ = try state.acquireOwnedAugment(a, cfg.*, 204001, false, &workers);
    var dressed_workers: usize = 0;
    for (state.active.?.npcs[0..state.active.?.npc_count]) |npc| {
        if (npc.npc_id != 102) continue;
        for (state.active.?.equipment.items) |item| {
            if (item.role_uid != npc.uid) continue;
            try std.testing.expectEqualStrings("Basic", (try cfg.equipment_rules.?.equipment(item.info.item_id)).EquipCategory);
            dressed_workers += 1;
        }
    }
    try std.testing.expectEqual(@as(usize, 3), dressed_workers);
    const npc_save = try @import("GridFightSave.zig").encode(a, state, &formations, cfg.*);
    defer a.free(npc_save);
    try @import("GridFightSave.zig").decode(a, npc_save, state, &formations, cfg.*);
    try std.testing.expectEqual(@as(usize, 8), state.active.?.npc_count);
    _ = try Dice.syncDice(state, a, cfg.*, std.crypto.random, &npc_dice);
    for (npc_child_uids.items) |uid| {
        for (state.active.?.equipment.items) |item| {
            if (item.info.uid == uid and item.role_uid != 0) break;
        } else return error.LostNpcTemporaryEquipment;
    }
    var npc_battle = try @import("GridFightBattle.zig").build(a, &state.active.?, cfg, .{ .trials = &cache.trial_config.? }, 502, 18);
    defer npc_battle.deinit();
    for (npc_battle.grid_fight_data.?.npcs.items) |npc| {
        if (npc.npc_id == 108 or npc.npc_id == 109) try std.testing.expectEqual(@as(usize, 3), npc.equipment.items.len);
    }
    try std.testing.expect(try state.advanceNode(a, cfg.*));
    _ = try Dice.syncDice(state, a, cfg.*, std.crypto.random, &npc_dice);
    for (state.active.?.equipment.items) |item| try std.testing.expect(std.mem.indexOfScalar(u32, npc_child_uids.items, item.info.uid) == null);

    // Acquisition anchors, retirement and growth use the same saved run.
    try state.start(a, cfg.*, .{ .season_id = cfg.season_id, .division_id = cfg.division_id });
    var lifecycle = TestWire.SyncUpdateResultScNotify.init(a);
    defer lifecycle.deinit();
    _ = try state.acquireOwnedAugment(a, cfg.*, 204001, false, &lifecycle);
    _ = try state.acquireOwnedAugment(a, cfg.*, 331001, false, &lifecycle);
    try lifecycle.sources.append(TestWire.UpdateSource.init(a));
    try Npcs.add(state, a, 5, &lifecycle.sources.items[lifecycle.sources.items.len - 1]);
    try std.testing.expectEqual(@as(usize, 5), state.active.?.npc_count);
    try std.testing.expectEqual(@as(usize, 0), try Npcs.expireMembers(state, a, &lifecycle));
    applied_result.is_perfect_finish = true;
    _ = try Npcs.onBattleEnd(state, a, cfg.*, true, &applied_result, &lifecycle);
    const cameo_item = state.active.?.equipment.items[state.active.?.equipment.items.len - 1];
    try std.testing.expectEqualStrings("Craftable", (try cfg.equipment_rules.?.equipment(cameo_item.info.item_id)).EquipCategory);
    try std.testing.expect(cameo_item.role_uid != 0);
    try std.testing.expect(try state.advanceNode(a, cfg.*));
    try std.testing.expectEqual(@as(usize, 0), try Npcs.expireMembers(state, a, &lifecycle));
    const aging_save = try @import("GridFightSave.zig").encode(a, state, &formations, cfg.*);
    defer a.free(aging_save);
    try @import("GridFightSave.zig").decode(a, aging_save, state, &formations, cfg.*);
    try std.testing.expectEqual(@as(u32, 1), state.active.?.npc_effects.retirement.?.remaining);
    try std.testing.expectEqual(@as(u32, 4), state.active.?.npc_effects.cameo.?.remaining);
    for (2..6) |node| {
        try std.testing.expect(try state.advanceNode(a, cfg.*));
        const at_expiry = lifecycle.sources.items.len;
        _ = try Npcs.expireMembers(state, a, &lifecycle);
        if (node == 2 or node == 4) {
            const source = &lifecycle.sources.items[at_expiry];
            try std.testing.expectEqual(@as(u32, 204001), source.source_args.items[0]);
            try std.testing.expectEqual(@as(usize, 0), source.updates.items[0].get_payload(.update_npc).?.equipment_uids.items.len);
            const departed_uid = source.updates.items[source.updates.items.len - 1].get_payload(.remove_npc_uid);
            try std.testing.expect(departed_uid != 0);
            for (state.active.?.equipment.items) |item| try std.testing.expect(item.role_uid != departed_uid);
            const bytes = try source.encode(a);
            defer a.free(bytes);
            var decoded = try TestWire.UpdateSource.decode(bytes, a);
            defer decoded.deinit();
            try std.testing.expectEqual(departed_uid, decoded.updates.items[decoded.updates.items.len - 1].get_payload(.remove_npc_uid));
        }
        try std.testing.expectEqual(@as(usize, 0), try Npcs.expireMembers(state, a, &lifecycle));
    }
    // Arlan takes every Peppy, while workers' and Peppy's permanent gear survives.
    try std.testing.expectEqual(@as(usize, 1), state.active.?.npc_count);
    try std.testing.expect(state.active.?.npc_effects.cameo_finished);
    for (state.active.?.equipment.items) |item| {
        if (item.info.uid != cameo_item.info.uid) continue;
        try std.testing.expectEqual(@as(u32, 0), item.role_uid);
        break;
    } else return error.LostRetiredNpcEquipment;

    // Gemi really rolls and buys; constrain the identity pool so this does not
    // depend on a lucky random match. Only one purchase is affordable.
    try state.start(a, cfg.*, .{ .season_id = cfg.season_id, .division_id = cfg.division_id });
    state.active.?.selected_portal_id = 109;
    const selected_id = try cfg.shop.?.chooseRoleWithOptions(std.crypto.random, 1, cfg.activity_module_id, &.{}, null, .{});
    const selected_row = for (cfg.shop.?.roles.items) |row| {
        if (row.role_id == selected_id) break row;
    } else unreachable;
    const catalog = cfg.shop.?.roles.items;
    const first_row = catalog[0];
    defer {
        cfg.shop.?.roles.items = catalog;
        cfg.shop.?.roles.items[0] = first_row;
    }
    cfg.shop.?.roles.items[0] = selected_row;
    cfg.shop.?.roles.items = cfg.shop.?.roles.items[0..1];
    _ = try state.addRole(selected_id, 1);
    state.active.?.roles[0].pos_index = 1;
    var gemi = TestWire.SyncUpdateResultScNotify.init(a);
    defer gemi.deinit();
    _ = try state.acquireOwnedAugment(a, cfg.*, 204101, false, &gemi);
    state.active.?.gold = try cfg.shop.?.buyPrice(selected_id, 1);
    state.active.?.shop_free_refreshes = 3;
    state.active.?.shop_locked = true;
    try std.testing.expectEqual(@as(usize, 0), try Npcs.onNodeStart(state, a, cfg.*, &gemi));
    try std.testing.expect(try state.advanceNode(a, cfg.*));
    const auto_at = gemi.sources.items.len;
    _ = try state.applyNodeStartEffects(a, cfg.*, &gemi);
    try std.testing.expectEqual(@as(u32, 0), state.active.?.gold);
    try std.testing.expectEqual(@as(u32, 3), state.active.?.shop_free_refreshes);
    try std.testing.expect(!state.active.?.shop_locked);
    try std.testing.expectEqual(@as(u32, 1), state.active.?.npc_effects.gemi_purchases);
    try std.testing.expectEqual(@as(i8, 0), state.active.?.shop_random.intent.interest(@import("GridFightShopFeedback.zig").family(&state.active.?, selected_id)));
    var auto_shelves: usize = 0;
    var auto_arrivals: usize = 0;
    for (gemi.sources.items[auto_at..]) |source| {
        for (source.updates.items) |update| {
            if (source.source_kind == 10 and source.source_args.items.len != 0 and source.source_args.items[0] == 204101 and update.get_payload(.shop) != null) auto_shelves += 1;
            if (source.source_kind == 8 and update.get_payload(.add_role) != null) auto_arrivals += 1;
        }
    }
    try std.testing.expectEqual(@as(usize, 2), auto_shelves);
    try std.testing.expectEqual(@as(usize, 1), auto_arrivals);
    try std.testing.expectEqual(@as(usize, 0), try Npcs.onNodeStart(state, a, cfg.*, &gemi));
    const gemi_save = try @import("GridFightSave.zig").encode(a, state, &formations, cfg.*);
    defer a.free(gemi_save);
    try @import("GridFightSave.zig").decode(a, gemi_save, state, &formations, cfg.*);
    const prepared = try @import("GridFightProperties.zig").preparation(a, &state.active.?, cfg.activity_module_id);
    try std.testing.expectEqual(@as(u32, 10), prepared.get(state.active.?.roles[0].uid).luck);
    try std.testing.expectEqual(@as(usize, 0), try Npcs.onNodeStart(state, a, cfg.*, &gemi));
    var gemi_battle = try @import("GridFightBattle.zig").build(a, &state.active.?, cfg, .{ .trials = &cache.trial_config.? }, 503, 19);
    defer gemi_battle.deinit();
    for (gemi_battle.grid_fight_data.?.roles.items[0].properties.items) |property| {
        if (property.key == 1024 and property.value == 10) break;
    } else return error.MissingGemiBattleLuck;

    // A separate deposit funds real spending without becoming normal interest.
    cfg.shop.?.roles.items = catalog;
    cfg.shop.?.roles.items[0] = first_row;
    try state.start(a, cfg.*, .{ .season_id = cfg.season_id, .division_id = cfg.division_id });
    state.active.?.selected_portal_id = 109;
    state.active.?.gold = 25;
    var banking = TestWire.SyncUpdateResultScNotify.init(a);
    defer banking.deinit();
    _ = try state.acquireOwnedAugment(a, cfg.*, 304001, false, &banking);
    const Preparation = @import("GridFightPreparationSync.zig");
    try Preparation.synchronize(state, a, cfg.*, &banking);
    try std.testing.expectEqual(@as(u32, 30), state.active.?.npc_effects.bank.?.balance);
    try std.testing.expect(try state.advanceNode(a, cfg.*));
    _ = try Npcs.onNodeStart(state, a, cfg.*, &banking);
    try std.testing.expectEqual(@as(u32, 32), state.active.?.npc_effects.bank.?.balance);
    _ = try Npcs.onNodeStart(state, a, cfg.*, &banking);
    try std.testing.expectEqual(@as(u32, 32), state.active.?.npc_effects.bank.?.balance);
    state.active.?.gold = 20;
    state.active.?.shop_offers[0] = .{ .role_id = selected_id, .price = 1 };
    state.active.?.shop_sold = 0;
    var bank_buy = TestWire.BuyGoodsCsReq.init(a);
    defer bank_buy.deinit();
    bank_buy.goods_indices.clearRetainingCapacity();
    try bank_buy.goods_indices.append(0);
    const buy_bytes = try bank_buy.encode(a);
    defer a.free(buy_bytes);
    // Actual onBuyGoods -> sendUpdate -> shared preparation synchronization.
    try SessionTest.request(&session, try @import("protocol").client.commands.toWire(.CmdJBOOPAPNFDC), buy_bytes);
    try std.testing.expectEqual(@as(u32, 29), state.active.?.gold);
    try std.testing.expectEqual(@as(u32, 22), state.active.?.npc_effects.bank.?.balance);
    const bank_save = try @import("GridFightSave.zig").encode(a, state, &formations, cfg.*);
    defer a.free(bank_save);
    try @import("GridFightSave.zig").decode(a, bank_save, state, &formations, cfg.*);
    _ = try Npcs.onNodeStart(state, a, cfg.*, &banking);
    try std.testing.expectEqual(@as(u32, 22), state.active.?.npc_effects.bank.?.balance);
    state.active.?.gold = 0;
    try Preparation.synchronize(state, a, cfg.*, &banking);
    try std.testing.expectEqual(@as(u32, 20), state.active.?.gold);
    try std.testing.expectEqual(@as(u32, 2), state.active.?.npc_effects.bank.?.balance);
    state.active.?.gold = 0;
    try Preparation.synchronize(state, a, cfg.*, &banking);
    try std.testing.expectEqual(@as(u32, 2), state.active.?.gold);
    try std.testing.expectEqual(@as(u32, 0), state.active.?.npc_effects.bank.?.balance);
    try Preparation.synchronize(state, a, cfg.*, &banking);
    try std.testing.expectEqual(@as(u32, 2), state.active.?.gold);
    var boss_withdrawn = false;
    while (true) {
        const deposited = state.active.?.npc_effects.bank.?.balance;
        const wallet = state.active.?.gold;
        if (!try state.advanceNode(a, cfg.*)) break;
        const node = state.active.?.initial.node;
        const stage = try cfg.battle_config.?.stage(node.route_id, node.chapter_id, node.section_id);
        _ = try Npcs.onNodeStart(state, a, cfg.*, &banking);
        if (node.chapter_id != 3 or !stage.is_boss) continue;
        try std.testing.expectEqual(wallet + deposited + 2, state.active.?.gold);
        try std.testing.expectEqual(@as(u32, 0), state.active.?.npc_effects.bank.?.balance);
        try std.testing.expect(state.active.?.npc_effects.bank.?.closed);
        const paid = state.active.?.gold;
        _ = try Npcs.onNodeStart(state, a, cfg.*, &banking);
        try std.testing.expectEqual(paid, state.active.?.gold);
        boss_withdrawn = true;
        break;
    }
    try std.testing.expect(boss_withdrawn);

    // 304201 grants seven employees before the following node rolls two emblems.
    try state.start(a, cfg.*, .{ .season_id = cfg.season_id, .division_id = cfg.division_id });
    var employees = TestWire.SyncUpdateResultScNotify.init(a);
    defer employees.deinit();
    const gear_count = state.active.?.equipment.items.len;
    _ = try state.acquireOwnedAugment(a, cfg.*, 304201, false, &employees);
    try std.testing.expectEqual(@as(usize, 7), state.active.?.npc_count);
    _ = try state.applyNodeStartEffects(a, cfg.*, &employees);
    try std.testing.expectEqual(gear_count, state.active.?.equipment.items.len);

    const permanent = try state.addEquipment(35051008, 1);
    const employee_uid = state.active.?.npcs[0].uid;
    state.active.?.equipment.items[state.active.?.equipment.items.len - 1].role_uid = employee_uid;
    try std.testing.expect(try state.advanceNode(a, cfg.*));
    _ = try state.applyNodeStartEffects(a, cfg.*, &employees);
    const initial_emblems = state.active.?.npc_effects.employee_emblem_uids;
    try std.testing.expectEqual(gear_count + 3, state.active.?.equipment.items.len);
    for (initial_emblems) |uid| {
        for (state.active.?.equipment.items) |item| {
            if (item.info.uid != uid) continue;
            try std.testing.expect(item.info.is_temporary);
            try std.testing.expectEqualStrings("OriginEmblem", (try cfg.equipment_rules.?.equipment(item.info.item_id)).EquipFunc);
            for (state.active.?.npcs[0..7]) |npc| {
                if (item.role_uid == npc.uid) break;
            } else return error.EmployeeEmblemWithoutEmployee;
            break;
        } else return error.MissingEmployeeEmblem;
    }
    const employee_save = try Save.encode(a, state, &formations, cfg.*);
    defer a.free(employee_save);
    try Save.decode(a, employee_save, state, &formations, cfg.*);
    _ = try state.applyNodeStartEffects(a, cfg.*, &employees);
    try std.testing.expectEqualDeep(initial_emblems, state.active.?.npc_effects.employee_emblem_uids);

    try std.testing.expect(try state.advanceNode(a, cfg.*));
    _ = try state.applyNodeStartEffects(a, cfg.*, &employees);
    const refreshed_emblems = state.active.?.npc_effects.employee_emblem_uids;
    try std.testing.expectEqual(gear_count + 3, state.active.?.equipment.items.len);
    for (initial_emblems, refreshed_emblems) |old, new| {
        try std.testing.expect(new > permanent.uid);
        for (state.active.?.equipment.items) |item| try std.testing.expect(item.info.uid != old);
    }
    for (state.active.?.equipment.items) |item| {
        if (item.info.uid == permanent.uid and item.role_uid == employee_uid) break;
    } else return error.LostEmployeePermanentEquipment;
    _ = try state.applyNodeStartEffects(a, cfg.*, &employees);
    try std.testing.expectEqualDeep(refreshed_emblems, state.active.?.npc_effects.employee_emblem_uids);

    try state.start(a, cfg.*, .{ .season_id = cfg.season_id, .division_id = cfg.division_id });
    state.active.?.selected_portal_id = 116;
    var careless = TestWire.SyncUpdateResultScNotify.init(a);
    defer careless.deinit();
    _ = try state.applyAcquisitionEffects(a, cfg.*, .portal, 116, &careless);
    const careless_peppy = state.active.?.npcs[0];
    try std.testing.expectEqual(@as(u32, 7), careless_peppy.npc_id);
    var before_drop = try Npcs.info(a, &state.active.?, careless_peppy);
    defer before_drop.deinit();
    try std.testing.expectEqual(@as(usize, 3), before_drop.equipment_uids.items.len);
    for (cfg.effects.?.rules.items) |*rule| {
        if (rule.source != .portal or rule.id != 116) continue;
        try std.testing.expectEqual(@as(?f64, 0.15), rule.npc_emblem_drop_chance);
        rule.npc_emblem_drop_chance = 1;
        break;
    } else return error.MissingCarelessPeppyRule;

    const inventory_count = state.active.?.equipment.items.len;
    try std.testing.expectEqual(@as(usize, 1), try Npcs.onBattleEnd(state, a, cfg.*, false, &applied_result, &careless));
    const drop = careless.sources.items[careless.sources.items.len - 1];
    try std.testing.expectEqual(@as(u32, 11), drop.source_kind);
    try std.testing.expectEqualSlices(u32, &.{116}, drop.source_args.items);
    const after_drop = drop.updates.items[0].get_payload(.update_npc).?;
    try std.testing.expectEqual(careless_peppy.uid, after_drop.uid);
    try std.testing.expectEqual(@as(usize, 2), after_drop.equipment_uids.items.len);
    try std.testing.expectEqual(inventory_count, state.active.?.equipment.items.len);
    for (before_drop.equipment_uids.items) |uid| {
        if (std.mem.indexOfScalar(u32, after_drop.equipment_uids.items, uid) != null) continue;
        for (state.active.?.equipment.items) |item| {
            if (item.info.uid != uid) continue;
            try std.testing.expectEqual(@as(u32, 0), item.role_uid);
            break;
        } else return error.MissingDroppedPeppyEmblem;
    }

    // Clone a real Peppy carrying dice, including the current temporary pair.
    // Its new inventory references must remain independent across save/sync.
    try state.start(a, cfg.*, .{ .season_id = cfg.season_id, .division_id = cfg.division_id });
    state.active.?.selected_portal_id = 109;
    var twins = TestWire.SyncUpdateResultScNotify.init(a);
    defer twins.deinit();
    try twins.sources.append(TestWire.UpdateSource.init(a));
    try Npcs.addEquipped(state, a, 6, 35030404, &twins.sources.items[0]);
    _ = try Dice.syncDice(state, a, cfg.*, std.crypto.random, &twins.sources.items[0]);
    const original_peppy = state.active.?.npcs[0];
    var original_gear = std.ArrayList(State.Equipment).init(a);
    defer original_gear.deinit();
    for (state.active.?.equipment.items) |item| if (item.role_uid == original_peppy.uid) try original_gear.append(item);
    _ = try state.acquireOwnedAugment(a, cfg.*, 302501, false, &twins);
    try std.testing.expectEqual(@as(usize, 2), state.active.?.npc_count);
    const twin_peppy = state.active.?.npcs[1];
    try std.testing.expect(twin_peppy.uid != original_peppy.uid);
    try std.testing.expectEqual(original_peppy.npc_id, twin_peppy.npc_id);
    var twin_gear = std.ArrayList(State.Equipment).init(a);
    defer twin_gear.deinit();
    for (state.active.?.equipment.items) |item| if (item.role_uid == twin_peppy.uid) try twin_gear.append(item);
    try std.testing.expectEqual(original_gear.items.len, twin_gear.items.len);
    for (original_gear.items, twin_gear.items) |original_item, copied| {
        try std.testing.expectEqual(original_item.info.item_id, copied.info.item_id);
        try std.testing.expectEqual(original_item.info.is_temporary, copied.info.is_temporary);
        try std.testing.expect(original_item.info.uid != copied.info.uid);
        if (original_item.dice_parent_uid != 0) {
            for (original_gear.items, twin_gear.items) |old_parent, new_parent| {
                if (old_parent.info.uid != original_item.dice_parent_uid) continue;
                try std.testing.expectEqual(new_parent.info.uid, copied.dice_parent_uid);
                break;
            } else return error.MissingCopiedDiceParent;
        }
        for (state.active.?.equipment.items) |retained| {
            if (retained.info.uid != original_item.info.uid) continue;
            try std.testing.expectEqual(original_peppy.uid, retained.role_uid);
            break;
        } else return error.LostOriginalPeppyEquipment;
    }
    const twin_save = try @import("GridFightSave.zig").encode(a, state, &formations, cfg.*);
    defer a.free(twin_save);
    try @import("GridFightSave.zig").decode(a, twin_save, state, &formations, cfg.*);
    try std.testing.expectEqual(@as(usize, 0), try Dice.syncDice(state, a, cfg.*, std.crypto.random, &twins.sources.items[0]));
    var twin_info = try Npcs.info(a, &state.active.?, state.active.?.npcs[1]);
    defer twin_info.deinit();
    for (twin_gear.items) |item| try std.testing.expect(std.mem.indexOfScalar(u32, twin_info.equipment_uids.items, item.info.uid) != null);

    // The rightmost three include temporary employee emblems and a brother's
    // dice. Only emblems change; the employee UID lifecycle must still expire.
    try state.start(a, cfg.*, .{ .season_id = cfg.season_id, .division_id = cfg.division_id });
    state.active.?.forge_count = 0; // A cleared preparation board.
    state.active.?.selected_portal_id = 109;
    var reshuffle = TestWire.SyncUpdateResultScNotify.init(a);
    defer reshuffle.deinit();
    try reshuffle.sources.append(TestWire.UpdateSource.init(a));
    try Npcs.addEquipped(state, a, 101, 35051008, &reshuffle.sources.items[0]);
    const left_raccoon = state.active.?.npcs[0];
    const left_emblem = state.active.?.equipment.items[state.active.?.equipment.items.len - 1].info;
    try Npcs.addEquipped(state, a, 109, 35030404, &reshuffle.sources.items[0]);
    const brother = state.active.?.npcs[1];
    _ = try state.acquireOwnedAugment(a, cfg.*, 304201, false, &reshuffle);
    try std.testing.expect(try state.advanceNode(a, cfg.*));
    _ = try state.applyNodeStartEffects(a, cfg.*, &reshuffle);
    const staff_pair = state.active.?.npc_effects.employee_emblem_uids;
    var right_owners = [_]u32{ 0, 0, brother.uid };
    var owner_count: usize = 0;
    for (staff_pair) |uid| {
        const owner = for (state.active.?.equipment.items) |item| {
            if (item.info.uid == uid) break item.role_uid;
        } else return error.MissingEmployeeEmblem;
        if (std.mem.indexOfScalar(u32, right_owners[0..owner_count], owner) != null) continue;
        right_owners[owner_count] = owner;
        owner_count += 1;
    }
    for (right_owners, 0..) |uid, slot| {
        if (uid == 0) continue;
        const old_pos = for (state.active.?.npcs[0..state.active.?.npc_count]) |npc| {
            if (npc.uid == uid) break npc.pos_index;
        } else unreachable;
        const new_pos = 13 - @as(u32, @intCast(slot));
        for (state.active.?.npcs[0..state.active.?.npc_count]) |*npc| {
            if (npc.uid == uid) {
                npc.pos_index = new_pos;
            } else if (npc.pos_index == new_pos) npc.pos_index = old_pos;
        }
    }
    var brother_gear = std.ArrayList(State.Equipment).init(a);
    defer brother_gear.deinit();
    for (state.active.?.equipment.items) |item| if (item.role_uid == brother.uid) try brother_gear.append(item);
    const reroll_at = reshuffle.sources.items.len;
    _ = try state.acquireOwnedAugment(a, cfg.*, 304301, false, &reshuffle);
    var changed_uids = std.ArrayList(u32).init(a);
    defer changed_uids.deinit();
    for (reshuffle.sources.items[reroll_at..]) |source| {
        if (source.source_args.items.len == 0 or source.source_args.items[0] != 304301) continue;
        for (source.updates.items) |update| if (update.get_payload_ptr(.remove_items)) |items| {
            for (items.equipment.items) |item| try changed_uids.append(item.uid);
        };
    }
    try std.testing.expectEqual(@as(usize, 2), changed_uids.items.len);
    for (staff_pair) |uid| try std.testing.expect(std.mem.indexOfScalar(u32, changed_uids.items, uid) != null);
    for (state.active.?.equipment.items) |item| {
        if (item.info.uid != left_emblem.uid) continue;
        try std.testing.expectEqual(left_raccoon.uid, item.role_uid);
        try std.testing.expectEqual(left_emblem.item_id, item.info.item_id);
        break;
    } else return error.LostUnselectedRaccoonEmblem;
    for (brother_gear.items) |old_item| {
        for (state.active.?.equipment.items) |item| {
            if (item.info.uid != old_item.info.uid) continue;
            try std.testing.expectEqual(old_item.info.item_id, item.info.item_id);
            try std.testing.expectEqual(old_item.role_uid, item.role_uid);
            break;
        } else return error.LostUnchangedRaccoonEquipment;
    }
    const reroll_save = try @import("GridFightSave.zig").encode(a, state, &formations, cfg.*);
    defer a.free(reroll_save);
    try @import("GridFightSave.zig").decode(a, reroll_save, state, &formations, cfg.*);
    try std.testing.expectEqualSlices(u32, &staff_pair, &state.active.?.npc_effects.employee_emblem_uids);
    try std.testing.expect(try state.advanceNode(a, cfg.*));
    _ = try state.applyNodeStartEffects(a, cfg.*, &reshuffle);
    for (state.active.?.equipment.items) |item| try std.testing.expect(std.mem.indexOfScalar(u32, &staff_pair, item.info.uid) == null);
}
