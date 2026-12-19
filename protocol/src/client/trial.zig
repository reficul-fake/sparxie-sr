const std = @import("std");
const protobuf = @import("protobuf");
const fd = protobuf.fd;

/// AMEMKFNABGG: only tags1/2/5 have confirmed trial semantics.
pub const CustomRelicData = @import("../generated/client.pb.zig").trial__CustomRelicData;

/// Current BattleAvatar keeps existing confirmed children and a complete tag15.
pub const BattleAvatar = @import("../generated/client.pb.zig").trial__BattleAvatar;
