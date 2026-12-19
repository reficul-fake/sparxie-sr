// GetGachaInfo consumer projection proven through same-version GachaModule models.
const std = @import("std");
const protobuf = @import("protobuf");
const fd = protobuf.fd;

pub const GachaCeilingAvatar = @import("../generated/client.pb.zig").gacha_info__GachaCeilingAvatar;

pub const GachaCeiling = @import("../generated/client.pb.zig").gacha_info__GachaCeiling;

pub const GachaInfo = @import("../generated/client.pb.zig").gacha_info__GachaInfo;

pub const GetGachaInfoScRsp = @import("../generated/client.pb.zig").gacha_info__GetGachaInfoScRsp;

/// Preserve the existing standard-banner policy in a single owned response.
pub fn standardBanner(allocator: std.mem.Allocator, avatars: []const u32) !GetGachaInfoScRsp {
    var result = GetGachaInfoScRsp.init(allocator);
    errdefer result.deinit();
    try result.gacha_info_list.ensureTotalCapacity(1);
    result.gacha_info_list.appendAssumeCapacity(GachaInfo.init(allocator));
    const info = &result.gacha_info_list.items[0];
    info.gacha_id = 1001;
    info.end_time = 2524608000;
    info.gacha_ceiling = GachaCeiling.init(allocator);
    const ceiling = &info.gacha_ceiling.?;
    ceiling.ceiling_num = 200;
    ceiling.closed = false;
    try ceiling.avatar_list.ensureTotalCapacity(avatars.len);
    for (avatars) |id| ceiling.avatar_list.appendAssumeCapacity(.{ .avatar_id = id, .repeated_cnt = 300 });
    return result;
}
