//! PartnerRoleChoose30071, recovered from the4.5.51 native request/state consumers.
const std = @import("std");
const protobuf = @import("protobuf");
const fd = protobuf.fd;
// BJALEHOMFKH / pending1378. D10F240 resolves each candidate in Team._Roles.
pub const Selection = @import("../generated/client.pb.zig").grid_fight_partner__Selection;
// FKILNIGOKBF /8477 branch1925. SelectPartner reads Role._ID, not UID.
pub const Select = @import("../generated/client.pb.zig").grid_fight_partner__Select;
// MHKNPBJDFIC /8762 branch871, D8E3330.
pub const Edit = @import("../generated/client.pb.zig").grid_fight_partner__Edit;
// BJFLPMNPFFK /MGB branch1936; D110A27 stores ChooseRoleUID.
pub const PreparationState = @import("../generated/client.pb.zig").grid_fight_partner__PreparationState;
// CPMNHNHKLBK /IHID branch105; BF4E530 compares BattleAvatar.ID.
pub const BattleState = @import("../generated/client.pb.zig").grid_fight_partner__BattleState;
