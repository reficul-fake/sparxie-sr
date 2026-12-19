// Consumer projection of the independently audited 4.5.51 proto.
// Enum member names are retained; simulator output policy is defined in services.
const std = @import("std");
const protobuf = @import("protobuf");
const ArrayList = std.ArrayList;
const ManagedString = protobuf.ManagedString;
const fd = protobuf.fd;

pub const HHJGMFEALEB = @import("../generated/client.pb.zig").consumer__HHJGMFEALEB;

pub const AOCCEBGNPJA = @import("../generated/client.pb.zig").consumer__AOCCEBGNPJA;

pub const JNLNCKDBOLK = @import("../generated/client.pb.zig").consumer__JNLNCKDBOLK;

// Same-version names retained for the native-required settings child.
pub const PNOLLIAKGDB = @import("../generated/client.pb.zig").consumer__PNOLLIAKGDB;

pub const AFPDIFGDDCN = @import("../generated/client.pb.zig").consumer__AFPDIFGDDCN;

pub const GetBasicInfoScRsp = @import("../generated/client.pb.zig").consumer__GetBasicInfoScRsp;

pub const Tutorial = @import("../generated/client.pb.zig").consumer__Tutorial;

pub const TutorialGuide = @import("../generated/client.pb.zig").consumer__TutorialGuide;

pub const GetTutorialScRsp = @import("../generated/client.pb.zig").consumer__GetTutorialScRsp;

pub const GetTutorialGuideScRsp = @import("../generated/client.pb.zig").consumer__GetTutorialGuideScRsp;

pub const UnlockTutorialScRsp = @import("../generated/client.pb.zig").consumer__UnlockTutorialScRsp;

pub const UnlockTutorialGuideScRsp = @import("../generated/client.pb.zig").consumer__UnlockTutorialGuideScRsp;

pub const Item = @import("../generated/client.pb.zig").consumer__Item;

pub const ItemList = @import("../generated/client.pb.zig").consumer__ItemList;

pub const ClientMail = @import("../generated/client.pb.zig").consumer__ClientMail;

pub const GetMailScRsp = @import("../generated/client.pb.zig").consumer__GetMailScRsp;

pub fn makeGetBasicInfoScRsp(gender: u32) GetBasicInfoScRsp {
    // The client dereferences both objects even when all settings are zero.
    return .{
        .gender = gender,
        .is_gender_set = true,
        .player_setting_info = .{ .DHAIAECOAHF = .{} },
    };
}
