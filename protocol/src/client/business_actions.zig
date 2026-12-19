const std = @import("std");
const protobuf = @import("protobuf");
const fd = protobuf.fd;

// Existing handler contracts: same-version native send and incoming-root proofs.
// Retain raw field names where business semantics remain unresolved.

pub const SetAssistAvatarCsReq = @import("../generated/client.pb.zig").business_actions__SetAssistAvatarCsReq;

pub const SetAssistAvatarScRsp = @import("../generated/client.pb.zig").business_actions__SetAssistAvatarScRsp;

pub const SetDisplayAvatarCsReq = @import("../generated/client.pb.zig").business_actions__SetDisplayAvatarCsReq;

pub const SetDisplayAvatarScRsp = @import("../generated/client.pb.zig").business_actions__SetDisplayAvatarScRsp;

pub const SetSignatureCsReq = @import("../generated/client.pb.zig").business_actions__SetSignatureCsReq;

pub const SetSignatureScRsp = @import("../generated/client.pb.zig").business_actions__SetSignatureScRsp;

pub const SetPersonalCardCsReq = @import("../generated/client.pb.zig").business_actions__SetPersonalCardCsReq;

pub const SetPersonalCardScRsp = @import("../generated/client.pb.zig").business_actions__SetPersonalCardScRsp;

pub const ExchangeHcoinCsReq = @import("../generated/client.pb.zig").business_actions__ExchangeHcoinCsReq;

pub const ExchangeHcoinScRsp = @import("../generated/client.pb.zig").business_actions__ExchangeHcoinScRsp;

pub const SceneCastSkillCostMpCsReq = @import("../generated/client.pb.zig").business_actions__SceneCastSkillCostMpCsReq;

pub const SceneCastSkillCostMpScRsp = @import("../generated/client.pb.zig").business_actions__SceneCastSkillCostMpScRsp;

pub const SetTrainWorldIdCsReq = @import("../generated/client.pb.zig").business_actions__SetTrainWorldIdCsReq;

pub const SetTrainWorldIdScRsp = @import("../generated/client.pb.zig").business_actions__SetTrainWorldIdScRsp;

pub const SetLineupNameCsReq = @import("../generated/client.pb.zig").business_actions__SetLineupNameCsReq;

pub const SetLineupNameScRsp = @import("../generated/client.pb.zig").business_actions__SetLineupNameScRsp;

pub const DisplayAvatarData = @import("../generated/client.pb.zig").business_actions__DisplayAvatarData;

pub const SelectPhoneCaseCsReq = @import("../generated/client.pb.zig").business_actions__SelectPhoneCaseCsReq;
pub const SelectPhoneCaseScRsp = @import("../generated/client.pb.zig").business_actions__SelectPhoneCaseScRsp;

// Echo signed enum numbers; unknown values are preserved without invented enum names.
pub const GetBigDataAllRecommendCsReq = @import("../generated/client.pb.zig").business_actions__GetBigDataAllRecommendCsReq;
pub const GetBigDataAllRecommendScRsp = @import("../generated/client.pb.zig").business_actions__GetBigDataAllRecommendScRsp;
