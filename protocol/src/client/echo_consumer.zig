const protobuf = @import("protobuf");
const fd = protobuf.fd;

// Preserve signed int32 enum wire numbers, including unknown values.

pub const GetChallengeGroupStatisticsCsReq = @import("../generated/client.pb.zig").echo_consumer__GetChallengeGroupStatisticsCsReq;

pub const GetChallengeGroupStatisticsScRsp = @import("../generated/client.pb.zig").echo_consumer__GetChallengeGroupStatisticsScRsp;

pub const TriggerAiPamSpeakCsReq = @import("../generated/client.pb.zig").echo_consumer__TriggerAiPamSpeakCsReq;

pub const TriggerAiPamSpeakScRsp = @import("../generated/client.pb.zig").echo_consumer__TriggerAiPamSpeakScRsp;

pub const GetBigDataRecommendCsReq = @import("../generated/client.pb.zig").echo_consumer__GetBigDataRecommendCsReq;

pub const GetBigDataRecommendScRsp = @import("../generated/client.pb.zig").echo_consumer__GetBigDataRecommendScRsp;

pub const SyncClientResVersionCsReq = @import("../generated/client.pb.zig").echo_consumer__SyncClientResVersionCsReq;

// KHENECNMFPI/Cmd156: local typed ack alias; original response-name pairing is inferred.
pub const SyncClientResVersionScRsp = @import("../generated/client.pb.zig").echo_consumer__SyncClientResVersionScRsp;
