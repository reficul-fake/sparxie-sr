//! Persisted equipment identity. Protocol containers belong to each outgoing message.
const std = @import("std");
const Wire = @import("protocol").client.grid_fight;
const Self = @This();

uid: u32 = 0,
is_temporary: bool = false,
item_id: u32 = 0,
source_type: u32 = 0,

// Persistence keeps the established keys independently of generated wire names.
const Saved = struct {
    uid: u32 = 0,
    isTemporary: bool = false,
    itemId: u32 = 0,
    sourceType: u32 = 0,
};

pub fn jsonParse(a: std.mem.Allocator, source: anytype, options: std.json.ParseOptions) std.json.ParseError(@TypeOf(source.*))!Self {
    const saved = try std.json.innerParse(Saved, a, source, options);
    return .{ .uid = saved.uid, .is_temporary = saved.isTemporary, .item_id = saved.itemId, .source_type = saved.sourceType };
}

pub fn jsonStringify(self: Self, writer: anytype) !void {
    try writer.write(Saved{ .uid = self.uid, .isTemporary = self.is_temporary, .itemId = self.item_id, .sourceType = self.source_type });
}

pub fn toWire(self: Self, allocator: std.mem.Allocator) Wire.EquipmentInfo {
    var result = Wire.EquipmentInfo.init(allocator);
    result.uid = self.uid;
    result.is_temporary = self.is_temporary;
    result.item_id = self.item_id;
    result.source_type = self.source_type;
    return result;
}
