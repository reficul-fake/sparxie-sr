const std = @import("std");
const Session = @import("Session.zig");
const Kcp = @import("Kcp.zig");
const RequestGuard = @import("RequestGuard.zig");
const ConfigManager = @import("../src/manager/config_mgr.zig");
const LuaControl = @import("ServerLuaControl.zig");
const LuaEvents = @import("ServerLuaEvents.zig");
const ScriptHooks = @import("ServerHooks.zig");
const Allocator = std.mem.Allocator;
const posix = std.posix;

const log = std.log.scoped(.network);

const PORT: u16 = 23301;
const HANDSHAKE_SIZE: usize = 20;
const IDLE_TIMEOUT_MS: i64 = 60_000;
const UPDATE_INTERVAL_NS: u64 = 10 * std.time.ns_per_ms;

// enet-style handshake magic pairs (big-endian on the wire).
const MAGIC_CONNECT: u32 = 0x000000FF;
const MAGIC_CONNECT_TAIL: u32 = 0xFFFFFFFF;
const MAGIC_ESTABLISH: u32 = 0x00000145;
const MAGIC_ESTABLISH_TAIL: u32 = 0x14514545;
const MAGIC_DISCONNECT: u32 = RequestGuard.disconnect_magic;
const MAGIC_DISCONNECT_TAIL: u32 = RequestGuard.disconnect_tail;

/// One KCP conversation: its protocol state, the owning game session, and the
/// remote address we send datagrams back to.
const SessionEntry = struct {
    server: *Server,
    address: std.net.Address,
    kcp: Kcp,
    session: Session,
    last_recv_ms: i64,
};

const Server = struct {
    socket: posix.socket_t,
    allocator: Allocator,
    game_config_cache: *ConfigManager.GameConfigCache,
    sessions: std.AutoHashMap(u64, *SessionEntry),
    mutex: std.Thread.Mutex = .{},
    next_conv: u32 = 0,

    // Lua administration shares the same mutex as receive and tick.
    fn control(context: *anyopaque, request: LuaControl.Request, a: Allocator) anyerror![]const u8 {
        const self: *Server = @ptrCast(@alignCast(context));
        self.mutex.lock();
        defer self.mutex.unlock();
        const before = LuaEvents.latest();
        const Result = struct {
            peer: []const u8,
            enabled: bool,
            loaded: bool,
            result: ScriptHooks.ControlResult,
        };
        var results = std.ArrayList(Result).init(a);
        var success = true;
        var it = self.sessions.valueIterator();
        while (it.next()) |entry_ptr| {
            const entry = entry_ptr.*;
            const address = try std.fmt.allocPrint(a, "{}", .{entry.address});
            if (request.peer) |peer| if (!std.mem.eql(u8, peer, address)) continue;
            const action = if (request.action == .status) "list" else @tagName(request.action);
            const argument = if (request.action == .eval) request.code else request.file;
            const result = entry.session.script_hooks.manage(&entry.session, action, argument, a) catch |err| failed: {
                LuaEvents.add(entry.address, .@"error", @errorName(err));
                break :failed ScriptHooks.ControlResult{ .ok = false, .message = @errorName(err) };
            };
            if (!result.ok) success = false;
            if (result.ok) if (std.meta.stringToEnum(LuaEvents.Kind, @tagName(request.action))) |kind| {
                const message = if (request.action == .load or request.action == .unload)
                    try std.fmt.allocPrint(a, "{s} {s}", .{ action, request.file })
                else
                    try std.fmt.allocPrint(a, "{s} completed", .{action});
                LuaEvents.add(entry.address, kind, message);
            };
            try results.append(.{
                .peer = address,
                .enabled = entry.session.script_hooks.enabled,
                .loaded = entry.session.script_hooks.vm != null,
                .result = result,
            });
        }
        const missing = request.action != .status and results.items.len == 0;
        // Serialize before releasing the lock: VM/session-owned data cannot escape it.
        return std.json.stringifyAlloc(a, .{
            .ok = success and !missing,
            .error_name = if (missing) @as(?[]const u8, "NoActiveSession") else null,
            .sessions = results.items,
            .events = try LuaEvents.snapshot(a, before),
        }, .{});
    }

    fn sessionId(conv: u32, token: u32) u64 {
        return (@as(u64, conv) << 32) | token;
    }

    fn allocConv(self: *Server) u32 {
        self.next_conv +%= 1;
        if (self.next_conv == 0) self.next_conv = 1;
        return self.next_conv;
    }

    fn createSession(self: *Server, address: std.net.Address, conv: u32, token: u32) !*SessionEntry {
        // The server mutex protects both reload and request handling. Large resources stay cached.
        try ConfigManager.UpdateGameConfig();
        const entry = try self.allocator.create(SessionEntry);
        errdefer self.allocator.destroy(entry);

        entry.server = self;
        entry.address = address;
        entry.last_recv_ms = std.time.milliTimestamp();
        entry.kcp = try Kcp.init(self.allocator, conv, token, entry, kcpOutput);
        errdefer entry.kcp.deinit();
        // turbo mode: nodelay=1, interval=10ms, fast resend=2, no congestion window
        entry.kcp.setNodelay(1, 10, 2, true);
        entry.kcp.setWndsize(256, 256);
        entry.session = Session.init(address, &entry.kcp, self.allocator, self.allocator, self.game_config_cache);
        errdefer entry.session.deinit();
        try entry.session.restoreSceneSpawn("config.json");
        try entry.session.restorePlayerConfig("config.json");
        // This server uses one local player. Hand the save to the newest KCP
        // connection; a later timeout of the old one must not overwrite it.
        var older = self.sessions.valueIterator();
        while (older.next()) |previous| try previous.*.session.saveGridFight();
        try entry.session.restoreGridFight("grid_fight_save.json");
        older = self.sessions.valueIterator();
        while (older.next()) |previous| previous.*.session.grid_fight_save_path = null;

        try self.sessions.put(sessionId(conv, token), entry);
        return entry;
    }

    fn removeSession(self: *Server, session_id: u64) void {
        if (self.sessions.fetchRemove(session_id)) |kv| {
            kv.value.session.saveSceneSpawn() catch |err| {
                log.err("failed to save scene spawn on disconnect: {}", .{err});
            };
            kv.value.session.saveGridFight() catch |err| {
                log.err("failed to save GridFight on disconnect: {}", .{err});
            };
            kv.value.session.deinit();
            kv.value.kcp.deinit();
            self.allocator.destroy(kv.value);
        }
    }

    fn onDatagram(self: *Server, address: std.net.Address, data: []const u8) void {
        self.mutex.lock();
        defer self.mutex.unlock();

        if (data.len == HANDSHAKE_SIZE) {
            self.handleHandshake(address, data);
            return;
        }
        if (data.len < Kcp.IKCP_OVERHEAD) return;

        const conv = std.mem.readInt(u32, data[0..4], .little);
        const token = std.mem.readInt(u32, data[4..8], .little);

        const entry = self.sessions.get(sessionId(conv, token)) orelse {
            // Ignore unknown-session datagrams without per-packet console noise.
            // log.warn("kcp datagram for unknown session conv={d} token={d}", .{ conv, token });
            return;
        };

        entry.kcp.input(data) catch |err| {
            log.debug("kcp input error: {}", .{err});
            return;
        };

        while (true) {
            const msg = (entry.kcp.recv() catch break) orelse break;
            defer self.allocator.free(msg);
            entry.session.onMessage(msg) catch |err| {
                log.err("session handler error: {}", .{err});
                // Temporarily disabled for the unadapted-request inventory run.
                // if (RequestGuard.shouldDisconnect(err)) {
                //     const reply = RequestGuard.disconnectFrame(conv, token);
                //     _ = posix.sendto(self.socket, &reply, 0, &entry.address.any, entry.address.getOsSockLen()) catch |send_err| {
                //         log.warn("disconnect notification failed: {}", .{send_err});
                //     };
                //     log.warn("disconnecting {} after unadapted protocol operation: {}", .{ entry.address, err });
                //     self.removeSession(sessionId(conv, token));
                //     // The entry is freed. Stop before another receive, update or flush.
                //     return;
                // }
            };
        }

        // push acks and any responses the handlers queued
        entry.kcp.update(nowMs());
        entry.kcp.flush();
        entry.last_recv_ms = std.time.milliTimestamp();
    }

    fn handleHandshake(self: *Server, address: std.net.Address, data: []const u8) void {
        const magic1 = std.mem.readInt(u32, data[0..4], .big);
        const conv = std.mem.readInt(u32, data[4..8], .big);
        const token = std.mem.readInt(u32, data[8..12], .big);
        const content = std.mem.readInt(u32, data[12..16], .big);
        const magic2 = std.mem.readInt(u32, data[16..20], .big);

        if (magic1 == MAGIC_CONNECT and magic2 == MAGIC_CONNECT_TAIL) {
            const new_conv = self.allocConv();
            var new_token = std.crypto.random.int(u32);
            if (new_token == 0) new_token = 1;

            _ = self.createSession(address, new_conv, new_token) catch |err| {
                log.err("failed to create kcp session: {}", .{err});
                return;
            };

            var reply: [HANDSHAKE_SIZE]u8 = undefined;
            std.mem.writeInt(u32, reply[0..4], MAGIC_ESTABLISH, .big);
            std.mem.writeInt(u32, reply[4..8], new_conv, .big);
            std.mem.writeInt(u32, reply[8..12], new_token, .big);
            std.mem.writeInt(u32, reply[12..16], content, .big);
            std.mem.writeInt(u32, reply[16..20], MAGIC_ESTABLISH_TAIL, .big);
            _ = posix.sendto(self.socket, &reply, 0, &address.any, address.getOsSockLen()) catch {};

            log.info("kcp handshake from {}: assigned conv={d} token={d}", .{ address, new_conv, new_token });
        } else if (magic1 == MAGIC_DISCONNECT and magic2 == MAGIC_DISCONNECT_TAIL) {
            self.removeSession(sessionId(conv, token));
            log.info("kcp disconnect conv={d} token={d}", .{ conv, token });
        } else {
            log.debug("unknown handshake magic 0x{x:0>8}/0x{x:0>8}", .{ magic1, magic2 });
        }
    }
};

/// KCP output callback: write one datagram to the session's remote address.
fn kcpOutput(ctx: *anyopaque, data: []const u8) void {
    const entry: *SessionEntry = @ptrCast(@alignCast(ctx));
    _ = posix.sendto(entry.server.socket, data, 0, &entry.address.any, entry.address.getOsSockLen()) catch |err| {
        log.debug("sendto failed: {}", .{err});
    };
}

fn nowMs() u32 {
    return @truncate(@as(u64, @intCast(std.time.milliTimestamp())));
}

/// Periodic tick that drives KCP retransmission/flush for every live session
/// and reaps dead or idle sessions.
fn updateLoop(server: *Server) void {
    var dead = std.ArrayList(u64).init(server.allocator);
    defer dead.deinit();

    while (true) {
        std.time.sleep(UPDATE_INTERVAL_NS);

        const now = nowMs();
        const now64 = std.time.milliTimestamp();

        server.mutex.lock();
        dead.clearRetainingCapacity();

        var it = server.sessions.iterator();
        while (it.next()) |kv| {
            const entry = kv.value_ptr.*;
            entry.kcp.update(now);
            if (entry.kcp.state == -1 or (now64 - entry.last_recv_ms) > IDLE_TIMEOUT_MS) {
                dead.append(kv.key_ptr.*) catch {};
                continue;
            }
            entry.session.onTick(now64) catch |err| {
                log.err("session tick error: {}", .{err});
            };
        }

        for (dead.items) |id| server.removeSession(id);
        server.mutex.unlock();
    }
}

pub fn listen() !void {
    const allocator = ConfigManager.global_main_allocator;

    // On Windows, allow KCP sends while the receive thread waits in recvfrom.
    // A synchronous socket serializes them and stalls timers until a packet arrives.
    const sock = if (@import("builtin").os.tag == .windows)
        try std.os.windows.WSASocketW(
            posix.AF.INET,
            posix.SOCK.DGRAM,
            posix.IPPROTO.UDP,
            null,
            0,
            std.os.windows.ws2_32.WSA_FLAG_OVERLAPPED,
        )
    else
        try posix.socket(posix.AF.INET, posix.SOCK.DGRAM, posix.IPPROTO.UDP);
    errdefer posix.close(sock);

    posix.setsockopt(sock, posix.SOL.SOCKET, posix.SO.REUSEADDR, &std.mem.toBytes(@as(c_int, 1))) catch {};

    const bind_addr = std.net.Address.parseIp4("0.0.0.0", PORT) catch unreachable;
    try posix.bind(sock, &bind_addr.any, bind_addr.getOsSockLen());

    var server = Server{
        .socket = sock,
        .allocator = allocator,
        .game_config_cache = &ConfigManager.global_game_config_cache,
        .sessions = std.AutoHashMap(u64, *SessionEntry).init(allocator),
    };

    LuaEvents.init(allocator);
    const control = server.game_config_cache.game_config.server_lua_control;
    if (control.enabled) {
        LuaControl.start(allocator, control.port, .{ .context = &server, .handle = Server.control }) catch |err| {
            log.err("server Lua control unavailable: {}", .{err});
        };
    }
    log.info("server is listening at udp/{d} (KCP)", .{PORT});

    const tick = try std.Thread.spawn(.{}, updateLoop, .{&server});
    tick.detach();

    var buf: [1500]u8 = undefined;
    while (true) {
        var src_storage: posix.sockaddr.storage = undefined;
        var src_len: posix.socklen_t = @sizeOf(posix.sockaddr.storage);

        const n = posix.recvfrom(sock, &buf, 0, @ptrCast(&src_storage), &src_len) catch |err| {
            log.debug("recvfrom error: {}", .{err});
            continue;
        };

        const address = std.net.Address.initPosix(@ptrCast(@alignCast(&src_storage)));
        server.onDatagram(address, buf[0..n]);
    }
}
