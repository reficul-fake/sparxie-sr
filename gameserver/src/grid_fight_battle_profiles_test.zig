const std = @import("std");
const BattleConfig = @import("GridFightBattleConfig.zig");
const TrialState = @import("TrialState.zig");

test "GridFight authored Front Back unknown classifications resolve independently and LD Fate profiles are included" {
    const a = std.testing.allocator;
    var config = try BattleConfig.load(a, "../resources");
    defer config.deinit();
    var trials = try TrialState.load(a, "../resources/TrialAvatarConfig.json");
    defer trials.deinit();

    // Representative same-version rows: Welt is Front, Moze is Back, and
    // Herta omits FrontBackType. All three have an authored SpecialAvatar.
    try std.testing.expectEqual(BattleConfig.Placement.front, try config.rolePlacement(1004));
    try std.testing.expectEqual(BattleConfig.Placement.back, try config.rolePlacement(1223));
    try std.testing.expectEqual(BattleConfig.Placement.unknown, try config.rolePlacement(1013));
    const front = try config.profile(&trials, 1004);
    const back = try config.profile(&trials, 1223);
    const unknown = try config.profile(&trials, 1013);
    try std.testing.expectEqual(@as(u32, 1004), front.avatar_id);
    try std.testing.expectEqual(@as(u32, 3701004), front.special_avatar_id);
    try std.testing.expectEqual(@as(u32, 1223), back.avatar_id);
    try std.testing.expectEqual(@as(u32, 3701223), back.special_avatar_id);
    try std.testing.expectEqual(@as(u32, 1013), unknown.avatar_id);
    try std.testing.expectEqual(@as(u32, 3701013), unknown.special_avatar_id);
    try std.testing.expectEqual(config.special_avatar_world_level, back.table_world_level);
    // The compatibility name never imposed a Front-only resolution contract.
    try std.testing.expect(back == try config.frontProfile(&trials, 1223));
    try std.testing.expect(unknown == try config.frontProfile(&trials, 1013));

    // Fate profiles come from AvatarConfigLD and AvatarSkillTreeConfigLD, with
    // the same GridFight SpecialAvatar selectors and current runtime schema.
    try std.testing.expectEqual(BattleConfig.Placement.front, try config.rolePlacement(1015));
    for ([_]u32{ 1014, 1015, 1508, 1509 }) |avatar_id| {
        const fate = try config.profile(&trials, avatar_id);
        try std.testing.expectEqual(avatar_id, fate.avatar_id);
        try std.testing.expectEqual((try config.role(avatar_id)).SpecialAvatarID, fate.special_avatar_id);
        try std.testing.expectEqual(config.special_avatar_world_level, fate.table_world_level);
        try std.testing.expectEqual(@as(usize, 16), fate.skilltree.len);
        try std.testing.expect(fate.equipment != null);
    }
    try std.testing.expect(back == try config.profile(&trials, 1223));
}
