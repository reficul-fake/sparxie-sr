// Bag consumer projection proven through same-version InventoryModule/item models.
const std = @import("std");
const protobuf = @import("protobuf");
const fd = protobuf.fd;

pub const Material = @import("../generated/client.pb.zig").bag__Material;

pub const Equipment = @import("../generated/client.pb.zig").bag__Equipment;

pub const RelicAffix = @import("../generated/client.pb.zig").bag__RelicAffix;

pub const Relic = @import("../generated/client.pb.zig").bag__Relic;

pub const GetBagScRsp = @import("../generated/client.pb.zig").bag__GetBagScRsp;
