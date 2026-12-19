const std = @import("std");
const httpz = @import("httpz");
const protocol = @import("protocol");
const tls = @import("tls");
const hotfixInfo = @import("hotfix.zig");
const Base64Encoder = @import("std").base64.standard.Encoder;
const Base64Decoder = @import("std").base64.standard.Decoder;

pub const HotfixInfo = struct {
    asset_bundle_url: []const u8,
    ex_resource_url: []const u8,
    lua_url: []const u8,
    ifix_url: []const u8,

    pub fn init() HotfixInfo {
        return HotfixInfo{
            .asset_bundle_url = "",
            .ex_resource_url = "",
            .lua_url = "",
            .ifix_url = "",
        };
    }
};

pub fn onQueryDispatch(_: *httpz.Request, res: *httpz.Response) !void {
    var proto = protocol.Dispatch.init(res.arena);
    proto.retcode = 0;

    try proto.region_list.append(.{
        .name = .{ .Const = "Himeko•NovaSR" },
        .display_name = .{ .Const = "Himeko•NovaSR" },
        .env_type = .{ .Const = "9" },
        .title = .{ .Const = "Himeko•NovaSR" },
        .dispatch_url = .{ .Const = "http://127.0.0.1:21000/query_gateway" },
    });

    const data = try proto.encode(res.arena);
    const size = Base64Encoder.calcSize(data.len);
    const output = try res.arena.alloc(u8, size);
    _ = Base64Encoder.encode(output, data);
    res.body = output;
}

pub fn onQueryGateway(req: *httpz.Request, res: *httpz.Response) !void {
    const query = try req.query();
    const version = query.get("version") orelse "";
    var info = HotfixInfo.init();

    const local_hotfix = hotfixInfo.Parser(res.arena, "hotfix.json", version) catch null;
    if (local_hotfix) |hotfix| {
        if (hotfix.assetBundleUrl.len > 0) {
            info = .{
                .asset_bundle_url = hotfix.assetBundleUrl,
                .ex_resource_url = hotfix.exResourceUrl,
                .lua_url = hotfix.luaUrl,
                .ifix_url = hotfix.iFixUrl,
            };
        }
    }

    if (info.asset_bundle_url.len == 0) {
        std.log.info("No local hotfix for version: {s}; using installed resource caches with empty update URLs.", .{version});
    } else {
        std.log.info("Hotfix for {s}:", .{version});
        std.log.info("  Asset Bundle: {s}", .{info.asset_bundle_url});
        std.log.info("  Ex Resource: {s}", .{info.ex_resource_url});
        std.log.info("  Lua: {s}", .{info.lua_url});
    }

    res.body = try encodeGatewayResponse(res.arena, info);
    std.log.info("Gateway reply queued: version={s}, ip=127.0.0.1, port=23301, layout=4.5.51", .{version});
}

/// Encode the actual HTTP response without network or configuration-file access.
pub fn encodeGatewayResponse(allocator: std.mem.Allocator, info: HotfixInfo) ![]u8 {
    var proto = protocol.client.GateServer.init(allocator);
    proto.ip = .{ .Const = "127.0.0.1" };
    proto.port = 23301;
    proto.retcode = 0;

    const has_hotfix = info.asset_bundle_url.len > 0;
    if (has_hotfix) {
        proto.asset_bundle_url = .{ .Const = info.asset_bundle_url };
        proto.ex_resource_url = .{ .Const = info.ex_resource_url };
        proto.lua_url = .{ .Const = info.lua_url };
        proto.ifix_url = .{ .Const = info.ifix_url };
    }
    // These flags also permit reading Persistent caches. Empty URLs separately
    // disable online downloads in the 4.5.51 client.
    proto.enable_design_data_bundle_version_update = true;
    // The client shares this wire flag with Lua, audio and video updates.
    proto.enable_asset_bundle_version_update = true;
    proto.watermark_enable = true;
    proto.enable_upload_battle_log = true;
    proto.ftc_switch = true;
    proto.enable_save_replay_file = true;
    proto.android_middle_package_enable = true;
    proto.close_redeem_code = true;
    proto.ios_exam = true;
    proto.mtp_switch = true;
    proto.event_tracking_open = true;
    proto.use_tcp = false;
    proto.forbid_recharge = true;
    proto.network_diagnostic = true;

    const data = try proto.encode(allocator);
    defer allocator.free(data);
    const output = try allocator.alloc(u8, Base64Encoder.calcSize(data.len));
    _ = Base64Encoder.encode(output, data);
    return output;
}

pub fn selectHost(version: []const u8) []const u8 {
    if (std.mem.startsWith(u8, version, "CNPROD")) {
        return "prod-gf-cn-dp01.bhsr.com";
    } else if (std.mem.startsWith(u8, version, "CNBETA")) {
        return "beta-release01-cn.bhsr.com";
    } else if (std.mem.startsWith(u8, version, "OSPROD")) {
        return "prod-official-asia-dp01.starrails.com";
    } else if (std.mem.startsWith(u8, version, "OSBETA")) {
        return "beta-release01-asia.starrails.com";
    } else {
        return "";
    }
}

pub fn constructUrl(allocator: std.mem.Allocator, host: []const u8, version: []const u8, dispatch_seed: []const u8) ![]const u8 {
    return std.fmt.allocPrint(allocator, "https://{s}/query_gateway?version={s}&dispatch_seed={s}&language_type=1&platform_type=2&channel_id=1&sub_channel_id=1&is_need_url=1&account_type=1", .{ host, version, dispatch_seed });
}

pub fn fetchHotfixInfo(allocator: std.mem.Allocator, version: []const u8, dispatch_seed: []const u8) !HotfixInfo {
    const host = selectHost(version);
    if (host.len == 0) return error.UnknownVersion;

    const gateway_url = try constructUrl(allocator, host, version, dispatch_seed);
    defer allocator.free(gateway_url);

    const uri = std.Uri.parse(gateway_url) catch return error.InvalidUrl;
    const hostname = if (uri.host) |h| h.percent_encoded else return error.NoHost;
    const port: u16 = uri.port orelse 443;
    const path = if (uri.path.percent_encoded.len > 0) uri.path.percent_encoded else "/";
    const query_string = if (uri.query) |q| q.percent_encoded else "";

    const address_list = try std.net.getAddressList(allocator, hostname, port);
    defer address_list.deinit();
    if (address_list.addrs.len == 0) return error.NoAddressFound;

    const socket = try std.net.tcpConnectToAddress(address_list.addrs[0]);
    defer socket.close();

    var tls_conn = tls.client(socket, .{
        .host = hostname,
        .root_ca = .{},
        .insecure_skip_verify = true,
    }) catch return error.TlsHandshakeFailed;

    const full_path = if (query_string.len > 0)
        try std.fmt.allocPrint(allocator, "{s}?{s}", .{ path, query_string })
    else
        try allocator.dupe(u8, path);
    defer allocator.free(full_path);

    const request = try std.fmt.allocPrint(allocator, "GET {s} HTTP/1.1\r\n" ++
        "Host: {s}\r\n" ++
        "User-Agent: UnityPlayer/2021.3.21f1\r\n" ++
        "Accept: */*\r\n" ++
        "Connection: close\r\n" ++
        "\r\n", .{ full_path, hostname });
    defer allocator.free(request);

    try tls_conn.writeAll(request);

    const response_data = try readAllTlsData(&tls_conn, allocator);
    defer allocator.free(response_data);

    const body_start = std.mem.indexOf(u8, response_data, "\r\n\r\n") orelse return error.InvalidResponse;
    const raw_body = response_data[body_start + 4 ..];

    const body = if (std.mem.indexOf(u8, response_data, "Transfer-Encoding: chunked") != null)
        try dechunkHttpBody(allocator, raw_body)
    else
        try allocator.dupe(u8, raw_body);
    defer allocator.free(body);

    if (body.len == 0) return error.EmptyResponse;

    const decoded_len = Base64Decoder.calcSizeForSlice(body) catch return error.InvalidBase64;
    const decoded_data = try allocator.alloc(u8, decoded_len);
    defer allocator.free(decoded_data);
    Base64Decoder.decode(decoded_data, body) catch return error.Base64DecodeError;

    const gateserver_proto = protocol.GateServer.decode(decoded_data, allocator) catch return error.ProtobufDecodeError;
    defer gateserver_proto.deinit();

    var hotfix = HotfixInfo.init();
    try setUrl(allocator, &hotfix.asset_bundle_url, gateserver_proto.asset_bundle_url.getSlice());
    try setUrl(allocator, &hotfix.ex_resource_url, gateserver_proto.ex_resource_url.getSlice());
    try setUrl(allocator, &hotfix.lua_url, gateserver_proto.lua_url.getSlice());
    try setUrl(allocator, &hotfix.ifix_url, gateserver_proto.ifix_url.getSlice());

    if (hotfix.asset_bundle_url.len == 0 or hotfix.ex_resource_url.len == 0 or hotfix.lua_url.len == 0) {
        return error.EmptyUrls;
    }

    return hotfix;
}

fn readAllTlsData(tls_conn: anytype, allocator: std.mem.Allocator) ![]u8 {
    var response_buffer = std.ArrayList(u8).init(allocator);
    errdefer response_buffer.deinit();

    var buffer: [4096]u8 = undefined;
    var total_attempts: u32 = 0;
    const max_attempts = 1000;
    var consecutive_empty_reads: u32 = 0;
    const max_empty_reads = 10;

    while (total_attempts < max_attempts) {
        total_attempts += 1;

        const bytes_read = tls_conn.read(buffer[0..]) catch |err| {
            if (response_buffer.items.len > 0) break;
            return err;
        };

        if (bytes_read == 0) {
            consecutive_empty_reads += 1;
            if (consecutive_empty_reads >= max_empty_reads) break;
            std.time.sleep(1 * std.time.ns_per_ms);
            continue;
        }

        consecutive_empty_reads = 0;
        try response_buffer.appendSlice(buffer[0..bytes_read]);

        if (std.mem.indexOf(u8, response_buffer.items, "\r\n\r\n")) |headers_end_idx| {
            const headers = response_buffer.items[0..headers_end_idx];
            if (std.mem.indexOf(u8, headers, "Content-Length:")) |cl_pos| {
                const after = headers[cl_pos + "Content-Length:".len ..];
                var it = std.mem.tokenizeScalar(u8, after, '\r');
                if (it.next()) |len_str| {
                    const content_len = try std.fmt.parseInt(usize, std.mem.trim(u8, len_str, " \t"), 10);
                    const body_len = response_buffer.items.len - (headers_end_idx + 4);
                    if (body_len < content_len) {
                        continue;
                    }
                }
            }
        }
    }

    if (response_buffer.items.len == 0) return error.NoDataReceived;
    return response_buffer.toOwnedSlice();
}

fn isChunkedDataComplete(chunked_body: []const u8) bool {
    var pos: usize = 0;

    while (pos < chunked_body.len) {
        const chunk_size_end = std.mem.indexOfScalarPos(u8, chunked_body, pos, '\n') orelse return false;

        var chunk_size_str = chunked_body[pos..chunk_size_end];
        if (chunk_size_str.len > 0 and chunk_size_str[chunk_size_str.len - 1] == '\r') {
            chunk_size_str = chunk_size_str[0 .. chunk_size_str.len - 1];
        }

        const chunk_size = std.fmt.parseInt(usize, chunk_size_str, 16) catch return false;

        if (chunk_size == 0) return true;

        pos = chunk_size_end + 1;

        if (pos + chunk_size > chunked_body.len) return false;

        pos += chunk_size;
        if (pos < chunked_body.len and chunked_body[pos] == '\r') pos += 1;
        if (pos < chunked_body.len and chunked_body[pos] == '\n') pos += 1;
    }

    return false;
}

fn dechunkHttpBody(allocator: std.mem.Allocator, chunked_body: []const u8) ![]u8 {
    var result = std.ArrayList(u8).init(allocator);
    errdefer result.deinit();

    var pos: usize = 0;

    while (pos < chunked_body.len) {
        const chunk_size_end = std.mem.indexOfScalarPos(u8, chunked_body, pos, '\n') orelse break;

        var chunk_size_str = chunked_body[pos..chunk_size_end];
        if (chunk_size_str.len > 0 and chunk_size_str[chunk_size_str.len - 1] == '\r') {
            chunk_size_str = chunk_size_str[0 .. chunk_size_str.len - 1];
        }

        const chunk_size = std.fmt.parseInt(usize, chunk_size_str, 16) catch break;

        if (chunk_size == 0) break;

        pos = chunk_size_end + 1;

        if (pos + chunk_size <= chunked_body.len) {
            try result.appendSlice(chunked_body[pos .. pos + chunk_size]);
            pos += chunk_size;

            if (pos < chunked_body.len and chunked_body[pos] == '\r') pos += 1;
            if (pos < chunked_body.len and chunked_body[pos] == '\n') pos += 1;
        } else {
            break;
        }
    }

    return result.toOwnedSlice();
}
inline fn setUrl(allocator: std.mem.Allocator, field: *[]const u8, proto_url: anytype) !void {
    switch (proto_url) {
        .Const => |url| field.* = try allocator.dupe(u8, url),
        .Owned => |owned| field.* = try allocator.dupe(u8, owned.str),
        .Empty => {},
    }
}
