// Same-version PetModule sender, response consumers and native PetConfig evidence.
const std = @import("std");
const protobuf = @import("protobuf");
const fd = protobuf.fd;
pub const SummonMode = @import("../generated/client.pb.zig").pet__SummonMode;
pub const SelectionCase = SummonPetCsReq._selection_case;
pub const RequestSelection = SummonPetCsReq.selection_union;
pub const StateSelection = SummonState.selection_union;
pub const SummonPetCsReq = @import("../generated/client.pb.zig").pet__SummonPetCsReq;
pub const SummonState = @import("../generated/client.pb.zig").pet__SummonState;
pub const SummonPetScRsp = @import("../generated/client.pb.zig").pet__SummonPetScRsp;
pub const RecallPetCsReq = @import("../generated/client.pb.zig").pet__RecallPetCsReq;
pub const RecallPetScRsp = @import("../generated/client.pb.zig").pet__RecallPetScRsp;
// Wire declarations are complete; unconsumed instance/lineup member names stay raw.
pub const JGDOHOFOFOF = @import("../generated/client.pb.zig").pet__JGDOHOFOFOF;
pub const HENPKNCKGGI = @import("../generated/client.pb.zig").pet__HENPKNCKGGI;
pub const EPFJLNKPEPK = @import("../generated/client.pb.zig").pet__EPFJLNKPEPK;
pub const CMBGLKEMOGF = @import("../generated/client.pb.zig").pet__CMBGLKEMOGF;
pub const GetPetDataScRsp = @import("../generated/client.pb.zig").pet__GetPetDataScRsp;
