const std = @import("std");
const protocol = @import("protocol");
const dispatch = @import("dispatch.zig");

const no_hotfix = &.{ 0x18, 0x01, 0x48, 0x01, 0x68, 0x85, 0xb6, 0x01, 0x72, 0x09, 0x31, 0x32, 0x37, 0x2e, 0x30, 0x2e, 0x30, 0x2e, 0x31, 0x98, 0x06, 0x01, 0x80, 0x1a, 0x01, 0xe8, 0x1d, 0x01, 0x80, 0x2e, 0x01, 0xf0, 0x47, 0x01, 0x98, 0x59, 0x01, 0xb8, 0x5b, 0x01, 0xc8, 0x66, 0x01, 0xe0, 0x67, 0x01, 0x90, 0x69, 0x01, 0xe8, 0x6f, 0x01 };
const with_hotfix = &.{ 0x12, 0x03, 0x6c, 0x75, 0x61, 0x18, 0x01, 0x2a, 0x06, 0x64, 0x65, 0x73, 0x69, 0x67, 0x6e, 0x48, 0x01, 0x68, 0x85, 0xb6, 0x01, 0x72, 0x09, 0x31, 0x32, 0x37, 0x2e, 0x30, 0x2e, 0x30, 0x2e, 0x31, 0x7a, 0x05, 0x61, 0x73, 0x73, 0x65, 0x74, 0x98, 0x06, 0x01, 0xc2, 0x07, 0x04, 0x69, 0x66, 0x69, 0x78, 0x80, 0x1a, 0x01, 0xe8, 0x1d, 0x01, 0x80, 0x2e, 0x01, 0xf0, 0x47, 0x01, 0x98, 0x59, 0x01, 0xb8, 0x5b, 0x01, 0xc8, 0x66, 0x01, 0xe0, 0x67, 0x01, 0x90, 0x69, 0x01, 0xe8, 0x6f, 0x01 };
const hotfix: dispatch.HotfixInfo = .{
    .asset_bundle_url = "asset",
    .ex_resource_url = "design",
    .lua_url = "lua",
    .ifix_url = "ifix",
};

fn checkResponse(info: dispatch.HotfixInfo, fixture: []const u8) !void {
    const a = std.testing.allocator;
    const body = try dispatch.encodeGatewayResponse(a, info);
    defer a.free(body);
    const decoder = std.base64.standard.Decoder;
    const raw = try a.alloc(u8, try decoder.calcSizeForSlice(body));
    defer a.free(raw);
    try decoder.decode(raw, body);
    try std.testing.expectEqualSlices(u8, fixture, raw);

    var parsed = try protocol.client.GateServer.decode(raw, a);
    defer parsed.deinit();
    try std.testing.expectEqualStrings("127.0.0.1", parsed.ip.getSlice());
    try std.testing.expectEqual(@as(u32, 23301), parsed.port);
    try std.testing.expectEqual(@as(u32, 0), parsed.retcode);
    try std.testing.expect(!parsed.use_tcp);
    try std.testing.expect(parsed.enable_asset_bundle_version_update);
    try std.testing.expect(parsed.enable_design_data_bundle_version_update);
}

test "Gateway no hotfix keeps cache flags enabled and download URLs empty" {
    try checkResponse(dispatch.HotfixInfo.init(), no_hotfix);
}

test "Gateway configured hotfix HTTP body preserves all four URLs and shared update flag" {
    try checkResponse(hotfix, with_hotfix);
}

test "Gateway missing asset URL discards partial URLs and preserves cache flags" {
    try checkResponse(.{ .asset_bundle_url = "", .ex_resource_url = "design", .lua_url = "lua", .ifix_url = "ifix" }, no_hotfix);
}

fn allocationCase(a: std.mem.Allocator, info: dispatch.HotfixInfo) !void {
    const body = try dispatch.encodeGatewayResponse(a, info);
    defer a.free(body);
}

test "Gateway no hotfix encoding cleans up each failed allocation" {
    try std.testing.checkAllAllocationFailures(std.testing.allocator, allocationCase, .{dispatch.HotfixInfo.init()});
}

test "Gateway hotfix encoding cleans up each failed allocation" {
    try std.testing.checkAllAllocationFailures(std.testing.allocator, allocationCase, .{hotfix});
}
