// EJJNPDFPIAP/1433 -> DKFNBJOGFME -> IBFCLKMPMAL.
// Same-version grouped refresh type 3 applies individual updates; oneof #14 deletes.
const std = @import("std");
const protobuf = @import("protobuf");
const fd = protobuf.fd;
pub const EntityRefresh = @import("../generated/client.pb.zig").scene_cleanup__EntityRefresh;
pub const GroupRefresh = @import("../generated/client.pb.zig").scene_cleanup__GroupRefresh;
pub const SceneGroupRefreshScNotify = @import("../generated/client.pb.zig").scene_cleanup__SceneGroupRefreshScNotify;
pub fn removal(allocator: std.mem.Allocator, targets: anytype) !SceneGroupRefreshScNotify {
    if (targets.len == 0) return error.MissingSceneMonsterTarget;
    var result = SceneGroupRefreshScNotify.init(allocator);
    errdefer result.deinit();
    result.dimension_id = targets[0].dimension_id;
    result.floor_id = targets[0].floor_id;
    for (targets) |target| {
        if (target.dimension_id != result.dimension_id or target.floor_id != result.floor_id or target.entity_id == 0) return error.InvalidSceneRemoval;
        var group_index: ?usize = null;
        for (result.group_refresh_list.items, 0..) |group, index| {
            if (group.group_id == target.group_id) {
                group_index = index;
                break;
            }
        }
        if (group_index == null) {
            var group = GroupRefresh.init(allocator);
            errdefer group.deinit();
            group.group_id = target.group_id;
            try result.group_refresh_list.append(group);
            group_index = result.group_refresh_list.items.len - 1;
        }
        try result.group_refresh_list.items[group_index.?].refresh_entity.append(.{ .payload = .{ .delete_entity_id = target.entity_id } });
    }
    return result;
}
