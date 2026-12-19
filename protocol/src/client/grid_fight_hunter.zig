//! CoreRoleByEquipNum /Stellaron Hunter, exact4.5.51 state carriers.
const std = @import("std");
const protobuf = @import("protobuf");
const fd = protobuf.fd;
// NBPEJFHIKJL; D1F2010 copies tag3 into CoreMemberUIDs.
pub const PreparationState = @import("../generated/client.pb.zig").grid_fight_hunter__PreparationState;
// BABEOGJBCEL; BF4E530 type7/case102 compares tag1 with full RoleID.
// The independent meaning of tag2 is unrecovered and it is left unset.
pub const BattleState = @import("../generated/client.pb.zig").grid_fight_hunter__BattleState;
