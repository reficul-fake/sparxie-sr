//! GridFight global role choices. UpdateRoleOption replaces its complete map.
const std = @import("std");
const protobuf = @import("protobuf");
const fd = protobuf.fd;
// IGKKILFFNJK: D171624 stores tag2 as the value for each tag3 RoleID key.
pub const Option = @import("../generated/client.pb.zig").grid_fight_role_options__Option;
// HOGJECBMFHD, KFN update452 -> D0C48EB/D0C4910 -> UpdateRoleOption.
pub const Update = @import("../generated/client.pb.zig").grid_fight_role_options__Update;
