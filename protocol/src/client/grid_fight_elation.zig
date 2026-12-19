//! Confirmed4.5.51 Elation trait state and operation layouts.
const std = @import("std");
const protobuf = @import("protobuf");
const fd = protobuf.fd;

pub const Property = @import("../generated/client.pb.zig").grid_fight_elation__PreparationState.DFFEGIMOJGBEntry;
pub const DoubleProperty = @import("../generated/client.pb.zig").grid_fight_battle__EquipmentData.DCHECCANBICEntry;
// FHCEIOHLADG: index/UID/config confirmed by D04AFD0/AEA0/AFF0.
// Tag4 has no recovered independent consumer; do not invent its meaning.
pub const Slot = @import("../generated/client.pb.zig").grid_fight_elation__Slot;
// CHKCPJLBOGE. TemplateID12 feeds InitConfig, not the Star property.
pub const PreparationState = @import("../generated/client.pb.zig").grid_fight_elation__PreparationState;
// ACFLKPFDHIM. Only actual effective equipment belongs in this list.
pub const BattleEquipment = @import("../generated/client.pb.zig").grid_fight_elation__BattleEquipment;
// KFMKBMJPEIC. Tag2 semantics remain unconfirmed; initial state leaves it empty.
pub const BattleState = @import("../generated/client.pb.zig").grid_fight_elation__BattleState;
// D8E3410 sends PHIFCNHKOAI at wire0x223a; Elation composite branch1194.
pub const Composite = @import("../generated/client.pb.zig").grid_fight_elation__Composite;
// GPCFHMLMDHC. XLua SendGridFightUpdateTraitPinacony -> D8E3250.
// CoreRoleChooseEffect.SelectMember D1F39A0 tail-calls it with a role UID.
pub const PinaconyUpdate = @import("../generated/client.pb.zig").grid_fight_elation__PinaconyUpdate;
pub const TraitUpdateCsReq = @import("../generated/client.pb.zig").grid_fight_elation__TraitUpdateCsReq;

// IEKGANLHMHM, typed callback D0F9CF0 and module registration D0F7624.
pub const TraitUpdateScRsp = @import("../generated/client.pb.zig").grid_fight_elation__TraitUpdateScRsp;

// GEIBJKJDOHO, CHCHAJIANIM pending-action245.
pub const TemplateSelection = @import("../generated/client.pb.zig").grid_fight_elation__TemplateSelection;
// EJEFKJGAKOO, D8E4020 submits template ID, not the visible option index.
pub const SelectTemplate = @import("../generated/client.pb.zig").grid_fight_elation__SelectTemplate;
