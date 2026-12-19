// Same-version native sender704 and named TeamModule response719.
const std = @import("std");
const protobuf = @import("protobuf");
const lineup = @import("lineup.zig");
const fd = protobuf.fd;
pub const LineupSlotData = @import("../generated/client.pb.zig").replace_lineup__LineupSlotData;
pub const ReplaceLineupCsReq = @import("../generated/client.pb.zig").replace_lineup__ReplaceLineupCsReq;
pub const ReplaceLineupScRsp = @import("../generated/client.pb.zig").replace_lineup__ReplaceLineupScRsp;
