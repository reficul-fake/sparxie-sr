const std = @import("std");
const protobuf = @import("protobuf");
const fd = protobuf.fd;
const ManagedString = protobuf.ManagedString;

// JPDFANKBJNO: native Bar.Day/SequenceId getters and same-version Day1 -> Sequence11.
// Lists stay empty and the optional custom drink is absent; chat0 has a null-safe branch.
pub const GetDrinkMakerDataScRsp = @import("../generated/client.pb.zig").post_login__GetDrinkMakerDataScRsp;

// Native OMCGJJCJIKB: ID#3 and bytes#13. ManagedString preserves arbitrary bytes.
pub const ServerPrefs = @import("../generated/client.pb.zig").post_login__ServerPrefs;
// NOPOBDIIFIA: repeated OMCGJJCJIKB at #11. Values remain opaque bytes.
pub const GetAllServerPrefsDataScRsp = @import("../generated/client.pb.zig").post_login__GetAllServerPrefsDataScRsp;
pub const UpdateServerPrefsDataCsReq = @import("../generated/client.pb.zig").post_login__UpdateServerPrefsDataCsReq;
pub const UpdateServerPrefsDataScRsp = @import("../generated/client.pb.zig").post_login__UpdateServerPrefsDataScRsp;

// Complete JCDNAGMDELF layout; raw field names retained until independently named.
pub const TextJoinValue = @import("../generated/client.pb.zig").post_login__TextJoinValue;
pub const TextJoinBatchSaveCsReq = @import("../generated/client.pb.zig").post_login__TextJoinBatchSaveCsReq;
pub const TextJoinBatchSaveScRsp = @import("../generated/client.pb.zig").post_login__TextJoinBatchSaveScRsp;
pub const GetShopListCsReq = @import("../generated/client.pb.zig").post_login__GetShopListCsReq;
// Simulator has no configured shop stock; only the native type echo is emitted.
pub const GetShopListScRsp = @import("../generated/client.pb.zig").post_login__GetShopListScRsp;
