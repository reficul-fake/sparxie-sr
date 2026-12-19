const std = @import("std");

// Configured equipment is identified by its path/role and physical slot, not
// the order of bag/avatar queries or a process-wide allocation counter.
// Three low bits reserve slot 0 for the LightCone and slots 1..6 for relics.
pub fn configuredEquipmentUid(avatar_id: u32) !u32 {
    if (avatar_id == 0 or avatar_id > (std.math.maxInt(u32) >> 3))
        return error.InvalidConfiguredAvatarId;
    return avatar_id << 3;
}

pub fn configuredRelicType(relic_id: u32) !u32 {
    // Same-version RelicConfig: BASIC IDs encode Type in their last digit.
    // These six CUSTOM rows use separate IDs; preserve their actual Type.
    const slot: u32 = switch (relic_id) {
        55001, 55003, 55004, 55006 => 3,
        55002, 55005 => 4,
        else => relic_id % 10,
    };
    if (slot < 1 or slot > 6) return error.InvalidConfiguredRelicType;
    return slot;
}

pub fn configuredRelicUid(avatar_id: u32, relic_id: u32) !u32 {
    return (try configuredEquipmentUid(avatar_id)) | (try configuredRelicType(relic_id));
}

var global_uid_gen = UidGenerator().init(0);
var initial_uid: u32 = 0;

pub fn UidGenerator() type {
    return struct {
        current_id: u32,
        const Self = @This();
        pub fn init(start_id: u32) Self {
            return Self{ .current_id = start_id };
        }
        pub fn nextId(self: *Self) u32 {
            self.current_id +%= 1;
            return self.current_id;
        }
        pub fn getCurrentId(self: *const Self) u32 {
            return self.current_id;
        }
        pub fn setCurrentId(self: *Self, new_id: u32) void {
            self.current_id = new_id;
        }
    };
}

pub fn BaseUidGen() type {
    return struct {
        current_id: u32,

        const Self = @This();

        pub fn init() Self {
            return Self{ .current_id = 0 };
        }
        pub fn nextId(self: *Self) u32 {
            self.current_id +%= 1;
            return self.current_id;
        }
    };
}

pub fn nextGlobalId() u32 {
    return global_uid_gen.nextId();
}
pub fn resetGlobalUidGen(start_id: u32) void {
    global_uid_gen = UidGenerator().init(start_id);
}
pub fn getCurrentGlobalId() u32 {
    return global_uid_gen.getCurrentId();
}
pub fn getCurrentUid() u32 {
    return global_uid_gen.getCurrentId();
}
pub fn setCurrentUid(new_id: u32) void {
    global_uid_gen.setCurrentId(new_id);
}
pub fn resetGlobalUidGens() void {
    global_uid_gen = UidGenerator().init(initial_uid);
}
pub fn updateInitialUid() void {
    initial_uid = getCurrentUid();
}
