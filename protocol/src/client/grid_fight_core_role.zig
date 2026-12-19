//! CoreRoleChoose / Pinacony selection, independently recovered from4.5.51.
const protobuf = @import("protobuf");
const fd = protobuf.fd;
// NGNKIIOHBAI. D0C1B70 registers the action with trait15 and effect6.
// Its repeated tag14 is not consumed by this path; leave it unset.
pub const Selection = @import("../generated/client.pb.zig").grid_fight_core_role__Selection;
// GKLDOELMEIN /8477 oneof1592; D1F23C0 -> D8E2F10.
pub const Select = @import("../generated/client.pb.zig").grid_fight_core_role__Select;
// GAIHABLAJIO. BF4E530 compares tag1 with BattleGridFightAvatarData.ID.
pub const BattleState = @import("../generated/client.pb.zig").grid_fight_core_role__BattleState;
