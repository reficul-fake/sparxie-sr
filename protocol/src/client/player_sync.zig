const std = @import("std");
const protobuf = @import("protobuf");
const avatar = @import("avatar.zig");
const bag = @import("bag.zig");
const outfit = @import("outfit.zig");
const fd = protobuf.fd;

// Local purpose alias for KLAGEDBOCHH, confirmed by the PlayerSync avatar consumer.
pub const AvatarSync = @import("../generated/client.pb.zig").player_sync__AvatarSync;

// Complete NIEBAAFIPDA/Cmd634; item, avatar and outfit producers share this generated type.
pub const PlayerSyncScNotify = @import("../generated/client.pb.zig").player_sync__PlayerSyncScNotify;

/// Copies the avatar branch into independently owned lists, preserving presence.
/// Copies only the confirmed item update lists; other branches are separate inputs.
/// Copies the supplied outfit branch independently, preserving absent and empty.
pub fn fromOutfit(a: std.mem.Allocator, source: ?outfit.PlayerOutfit) !PlayerSyncScNotify {
    var result = PlayerSyncScNotify.init(a);
    errdefer result.deinit();
    if (source) |value| {
        result.player_outfit = try value.dupe(a);
    }
    return result;
}
