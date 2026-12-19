//! Session-owned Lua hooks. All calls run under the existing network session lock.
const std = @import("std");
const protocol = @import("protocol");
const Session = @import("Session.zig");
const Packet = @import("Packet.zig");
const commands = protocol.client.commands;
const State = @import("ScriptState.zig");
const Events = @import("ServerLuaEvents.zig");
const c = @cImport({
    @cInclude("lua.h");
    @cInclude("lauxlib.h");
    @cInclude("lualib.h");
});
const L = *c.lua_State;
const log = std.log.scoped(.server_lua);
const A = std.mem.Allocator;

pub const Event = struct {
    kind: enum { receive, send, tick, command, custom },
    wire: u16 = 0,
    body: []const u8 = "",
    head: []const u8 = "",
    text: []const u8 = "",
    now_ms: i64 = 0,
    native_error: ?anyerror = null,
};

pub const ControlResult = struct { ok: bool = true, value: std.json.Value = .null, message: ?[]const u8 = null };

pub const Runtime = struct {
    vm: ?L = null,
    enabled: bool = true,
    pending_reload: bool = false,
    depth: usize = 0,
    checked_at: i64 = 0,
    attempted_mtime: ?i128 = null,
    frame: ?*Event = null,

    pub fn deinit(self: *Runtime) void {
        if (self.vm) |vm| c.lua_close(vm);
        self.vm = null;
    }

    pub fn reload(self: *Runtime, session: *Session) !void {
        if (self.depth != 0) {
            self.pending_reload = true;
            return;
        }
        const vm = c.luaL_newstate() orelse return error.OutOfMemory;
        errdefer c.lua_close(vm);
        c.luaL_openlibs(vm);
        c.lua_pushlightuserdata(vm, session);
        c.lua_setfield(vm, c.LUA_REGISTRYINDEX, "himeko.session");
        c.lua_createtable(vm, 0, 3);
        c.lua_pushcclosure(vm, host, 0);
        c.lua_setfield(vm, -2, "call");
        c.lua_pushcclosure(vm, native, 0);
        c.lua_setfield(vm, -2, "native");
        c.lua_pushlightuserdata(vm, null);
        c.lua_setfield(vm, -2, "null");
        c.lua_setglobal(vm, "_server");
        if (c.luaL_loadfilex(vm, "ServerLua/init.lua", null) != c.LUA_OK or c.lua_pcallk(vm, 0, 0, 0, 0, null) != c.LUA_OK) {
            Events.add(session.address, .@"error", string(vm, -1));
            log.err("reload: {s}", .{string(vm, -1)});
            return error.LuaScriptError;
        }
        _ = c.lua_getglobal(vm, "__server_dispatch");
        if (c.lua_type(vm, -1) != c.LUA_TFUNCTION) return error.MissingLuaDispatcher;
        c.lua_settop(vm, 0);
        const mtime = (try std.fs.cwd().statFile("ServerLua/hooks.lua")).mtime;
        self.deinit();
        self.vm = vm;
        self.pending_reload = false;
        self.attempted_mtime = mtime;
        Events.add(session.address, .reload, "loaded ServerLua/hooks.lua");
        log.info("loaded ServerLua/hooks.lua", .{});
    }

    fn ready(self: *Runtime, session: *Session) bool {
        if (!self.enabled) return false;
        if (self.depth != 0) return self.vm != null;
        const now = std.time.milliTimestamp();
        if (self.pending_reload or now - self.checked_at >= 1000) {
            self.checked_at = now;
            const stat = std.fs.cwd().statFile("ServerLua/hooks.lua") catch return self.vm != null;
            if (self.pending_reload or self.attempted_mtime == null or self.attempted_mtime.? != stat.mtime) {
                self.attempted_mtime = stat.mtime;
                self.pending_reload = false;
                self.reload(session) catch |err| log.err("reload failed: {}; previous hooks retained", .{err});
            }
        }
        return self.vm != null;
    }

    pub fn dispatch(self: *Runtime, session: *Session, name: []const u8, event: *Event) anyerror!void {
        if (!self.ready(session)) return callNative(session, event, event.wire, event.head, event.body, event.text, event.now_ms);
        const vm = self.vm.?;
        const top = c.lua_gettop(vm);
        const previous = self.frame;
        self.frame = event;
        self.depth += 1;
        defer {
            c.lua_settop(vm, top);
            self.frame = previous;
            self.depth -= 1;
        }
        c.lua_pushlightuserdata(vm, session);
        c.lua_setfield(vm, c.LUA_REGISTRYINDEX, "himeko.session");
        _ = c.lua_getglobal(vm, "__server_dispatch");
        pushString(vm, name);
        c.lua_createtable(vm, 0, 7);
        putString(vm, "body", event.body);
        putString(vm, "head", event.head);
        putString(vm, "text", event.text);
        c.lua_pushinteger(vm, event.wire);
        c.lua_setfield(vm, -2, "wire");
        c.lua_pushinteger(vm, event.now_ms);
        c.lua_setfield(vm, -2, "now_ms");
        const command_id = if (event.kind == .send) outgoingCommand(event.wire) else commands.fromWire(event.wire);
        if (command_id) |cmd| putString(vm, "command", @tagName(cmd));
        c.lua_pushcclosure(vm, native, 0);
        if (c.lua_pcallk(vm, 3, 0, 0, 0, null) != c.LUA_OK) {
            Events.add(session.address, .@"error", string(vm, -1));
            log.err("hook {s}: {s}", .{ name, string(vm, -1) });
            return event.native_error orelse error.LuaScriptError;
        }
    }

    /// Called by the local control service while holding the network session lock.
    pub fn manage(self: *Runtime, session: *Session, operation: []const u8, argument: []const u8, a: A) anyerror!ControlResult {
        var action = operation;
        if (std.mem.eql(u8, action, "reload")) {
            try self.reload(session);
            action = "list";
        } else if (std.mem.eql(u8, action, "enable")) {
            self.enabled = true;
            if (self.vm == null) try self.reload(session);
            action = "list";
        } else if (std.mem.eql(u8, action, "disable")) {
            self.enabled = false;
            action = "list";
        }
        if (self.vm == null) {
            if (std.mem.eql(u8, action, "list")) return .{};
            try self.reload(session);
        }
        const vm = self.vm.?;
        const top = c.lua_gettop(vm);
        self.depth += 1;
        defer {
            c.lua_settop(vm, top);
            self.depth -= 1;
        }
        c.lua_pushlightuserdata(vm, session);
        c.lua_setfield(vm, c.LUA_REGISTRYINDEX, "himeko.session");
        _ = c.lua_getglobal(vm, "__server_control");
        pushString(vm, action);
        pushString(vm, argument);
        if (c.lua_pcallk(vm, 2, 1, 0, 0, null) != c.LUA_OK) {
            const message = string(vm, -1);
            Events.add(session.address, .@"error", message);
            log.err("control {s}: {s}", .{ action, message });
            return .{ .ok = false, .message = try a.dupe(u8, message) };
        }
        return .{ .value = try toValue(vm, -1, a) };
    }
};

pub fn receive(session: *Session, packet: *const Packet) anyerror!void {
    var event = Event{ .kind = .receive, .wire = packet.cmd_id, .body = packet.body, .head = packet.head };
    try session.script_hooks.dispatch(session, "receive", &event);
}
pub fn send(session: *Session, wire: u16, head: []const u8, body: []const u8) anyerror!void {
    var event = Event{ .kind = .send, .wire = wire, .head = head, .body = body };
    try session.script_hooks.dispatch(session, "send", &event);
}
pub fn tick(session: *Session, now: i64) anyerror!void {
    var event = Event{ .kind = .tick, .now_ms = now };
    try session.script_hooks.dispatch(session, "tick", &event);
}
pub fn command(session: *Session, text: []const u8) anyerror!void {
    var event = Event{ .kind = .command, .text = text };
    try session.script_hooks.dispatch(session, "command", &event);
}
pub fn emit(session: *Session, name: []const u8, body: []const u8) anyerror!void {
    var event = Event{ .kind = .custom, .body = body };
    try session.script_hooks.dispatch(session, name, &event);
}

fn callNative(session: *Session, event: *Event, wire: u16, head: []const u8, body: []const u8, text: []const u8, now: i64) anyerror!void {
    switch (event.kind) {
        .receive => {
            const packet = Packet{ .cmd_id = wire, .head = @constCast(head), .body = @constCast(body), .allocator = session.allocator };
            try @import("handlers.zig").handle(session, &packet);
        },
        .send => try session.sendRaw(wire, head, body),
        .tick => try @import("services/grid_fight.zig").onTick(session, now),
        .command => try @import("command.zig").handleNative(session, text, session.allocator),
        .custom => {},
    }
}

fn getSession(vm: L) *Session {
    _ = c.lua_getfield(vm, c.LUA_REGISTRYINDEX, "himeko.session");
    const session: *Session = @ptrCast(@alignCast(c.lua_touserdata(vm, -1).?));
    c.lua_settop(vm, c.lua_gettop(vm) - 1);
    return session;
}
fn string(vm: L, index: c_int) []const u8 {
    var length: usize = 0;
    const bytes = c.lua_tolstring(vm, index, &length) orelse return "";
    return bytes[0..length];
}
fn pushString(vm: L, text: []const u8) void {
    _ = c.lua_pushlstring(vm, text.ptr, text.len);
}
fn putString(vm: L, key: [:0]const u8, text: []const u8) void {
    pushString(vm, text);
    c.lua_setfield(vm, -2, key);
}
fn fieldString(vm: L, key: [:0]const u8) []const u8 {
    _ = c.lua_getfield(vm, 1, key);
    const value = string(vm, -1);
    c.lua_settop(vm, c.lua_gettop(vm) - 1);
    return value;
}
// Incoming routing intentionally ignores replies; send hooks need outgoing names too.
fn outgoingCommand(wire: u16) ?protocol.CmdID {
    for (commands.mappings) |entry| {
        if (!entry.request and entry.wire == wire) return entry.semantic;
    }
    return null;
}

fn wireId(vm: L, index: c_int) !u16 {
    if (c.lua_type(vm, index) == c.LUA_TNUMBER) return std.math.cast(u16, c.lua_tointegerx(vm, index, null)) orelse error.InvalidWireId;
    const name = string(vm, index);
    // Script names only need confirmed transport mappings. Runtime lookup avoids
    // expanding the entire business CmdID enum through stringToEnum's inline loop.
    for (commands.mappings) |mapping| {
        if (std.mem.eql(u8, name, @tagName(mapping.semantic))) return mapping.wire;
    }
    return error.UnknownCommand;
}
fn failure(vm: L, err: anyerror) c_int {
    c.lua_pushnil(vm);
    pushString(vm, @errorName(err));
    return 2;
}
fn native(vm_optional: ?*c.lua_State) callconv(.c) c_int {
    const vm = vm_optional.?;
    const session = getSession(vm);
    const event = session.script_hooks.frame orelse return failure(vm, error.NoNativeHook);
    _ = c.lua_getfield(vm, 1, "wire");
    const wire = wireId(vm, -1) catch |err| return failure(vm, err);
    c.lua_settop(vm, c.lua_gettop(vm) - 1);
    _ = c.lua_getfield(vm, 1, "now_ms");
    const now = c.lua_tointegerx(vm, -1, null);
    c.lua_settop(vm, c.lua_gettop(vm) - 1);
    callNative(session, event, wire, fieldString(vm, "head"), fieldString(vm, "body"), fieldString(vm, "text"), now) catch |err| {
        event.native_error = err;
        return failure(vm, err);
    };
    c.lua_pushboolean(vm, 1);
    return 1;
}

fn host(vm_optional: ?*c.lua_State) callconv(.c) c_int {
    const vm = vm_optional.?;
    return hostCall(vm) catch |err| failure(vm, err);
}
fn hostCall(vm: L) anyerror!c_int {
    const session = getSession(vm);
    var arena = std.heap.ArenaAllocator.init(session.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const op = string(vm, 1);
    if (std.mem.eql(u8, op, "wire")) {
        c.lua_pushinteger(vm, try wireId(vm, 2));
        return 1;
    } else if (std.mem.eql(u8, op, "name")) {
        const wire = try wireId(vm, 2);
        if (commands.fromWire(wire)) |id| {
            pushString(vm, @tagName(id));
        } else if (outgoingCommand(wire)) |id| {
            pushString(vm, @tagName(id));
        } else c.lua_pushnil(vm);
        return 1;
    } else if (std.mem.eql(u8, op, "log")) {
        Events.add(session.address, .log, string(vm, 2));
        log.info("{s}", .{string(vm, 2)});
    } else if (std.mem.eql(u8, op, "reply")) {
        try @import("command.zig").sendMessage(session, string(vm, 2), a);
    } else if (std.mem.eql(u8, op, "send") or std.mem.eql(u8, op, "send_raw")) {
        const wire = try wireId(vm, 2);
        const body = string(vm, 3);
        const head = string(vm, 4);
        if (std.mem.eql(u8, op, "send_raw")) try session.sendRaw(wire, head, body) else try send(session, wire, head, body);
    } else if (std.mem.eql(u8, op, "request") or std.mem.eql(u8, op, "request_native")) {
        const packet = Packet{ .cmd_id = try wireId(vm, 2), .body = @constCast(string(vm, 3)), .head = @constCast(string(vm, 4)), .allocator = a };
        if (std.mem.eql(u8, op, "request_native")) try @import("handlers.zig").handle(session, &packet) else try receive(session, &packet);
    } else if (std.mem.eql(u8, op, "command")) {
        try @import("command.zig").handleNative(session, string(vm, 2), a);
    } else if (std.mem.eql(u8, op, "capture_dir")) {
        const dir = ".gpt/cache";
        try std.fs.cwd().makePath(dir);
        pushString(vm, try std.fs.cwd().realpathAlloc(a, dir));
        return 1;
    } else if (std.mem.eql(u8, op, "grid_node_type")) {
        if (session.grid_fight_state.active) |*current| {
            const config = &(session.game_config_cache.grid_fight_config orelse return error.MissingGridFightConfig);
            const stage = try @import("GridFightEntertainment.zig").stage(current, &config.battle_config.?);
            pushString(vm, stage.node_type);
        } else c.lua_pushnil(vm);
        return 1;
    } else if (std.mem.eql(u8, op, "state_get")) {
        try pushValue(vm, try State.get(session, string(vm, 2), a));
        return 1;
    } else if (std.mem.eql(u8, op, "state_set")) {
        try State.set(session, string(vm, 2), try toValue(vm, 3, a), a);
    } else if (std.mem.eql(u8, op, "save")) {
        try session.saveGridFight();
        try session.saveSceneSpawn();
        if (session.player_config_path) |path| {
            if (session.inventory.initialized) {
                try session.inventory.save(session.allocator, std.fs.cwd(), path);
                try session.inventory.syncConfig(&session.game_config_cache.game_config);
            }
            if (session.lineup_state.entries.count() != 0) {
                try session.lineup_state.save(session.allocator, std.fs.cwd(), path);
                session.game_config_cache.game_config.syncLineup(&session.lineup_state);
            }
        }
    } else if (std.mem.eql(u8, op, "config_get")) {
        const path = session.player_config_path orelse "config.json";
        try pushValue(vm, try @import("PlayerConfigFile.zig").read(a, std.fs.cwd(), path));
        return 1;
    } else if (std.mem.eql(u8, op, "config_set")) {
        const value = try toValue(vm, 2, a);
        if (value != .object) return error.InvalidGameConfig;
        const path = session.player_config_path orelse "config.json";
        try @import("PlayerConfigFile.zig").write(std.fs.cwd(), path, value);
        try @import("manager/config_mgr.zig").UpdateGameConfigFrom(path);
        try session.reloadPlayerConfig(path);
    } else if (std.mem.eql(u8, op, "json_decode")) {
        const parsed = try std.json.parseFromSlice(std.json.Value, a, string(vm, 2), .{ .allocate = .alloc_always });
        try pushValue(vm, parsed.value);
        return 1;
    } else if (std.mem.eql(u8, op, "json_encode")) {
        const bytes = try std.json.stringifyAlloc(a, try toValue(vm, 2, a), .{});
        pushString(vm, bytes);
        return 1;
    } else return error.UnknownScriptOperation;
    c.lua_pushboolean(vm, 1);
    return 1;
}

fn pushValue(vm: L, value: std.json.Value) anyerror!void {
    switch (value) {
        .null => c.lua_pushlightuserdata(vm, null),
        .bool => |v| c.lua_pushboolean(vm, @intFromBool(v)),
        .integer => |v| c.lua_pushinteger(vm, v),
        .float => |v| c.lua_pushnumber(vm, v),
        .number_string => |v| {
            if (std.fmt.parseInt(i64, v, 10)) |integer| c.lua_pushinteger(vm, integer) else |_| pushString(vm, v);
        },
        .string => |v| pushString(vm, v),
        .array => |v| {
            c.lua_createtable(vm, @intCast(v.items.len), 0);
            for (v.items, 1..) |item, i| {
                try pushValue(vm, item);
                c.lua_rawseti(vm, -2, @intCast(i));
            }
            _ = c.luaL_newmetatable(vm, "himeko.json.array");
            _ = c.lua_setmetatable(vm, -2);
        },
        .object => |v| {
            c.lua_createtable(vm, 0, @intCast(v.count()));
            var it = v.iterator();
            while (it.next()) |item| {
                pushString(vm, item.key_ptr.*);
                try pushValue(vm, item.value_ptr.*);
                c.lua_settable(vm, -3);
            }
        },
    }
}
fn toValue(vm: L, index_arg: c_int, a: A) anyerror!std.json.Value {
    const index = c.lua_absindex(vm, index_arg);
    switch (c.lua_type(vm, index)) {
        c.LUA_TNIL, c.LUA_TLIGHTUSERDATA => return .null,
        c.LUA_TBOOLEAN => return .{ .bool = c.lua_toboolean(vm, index) != 0 },
        c.LUA_TNUMBER => {
            if (c.lua_isinteger(vm, index) != 0) return .{ .integer = c.lua_tointegerx(vm, index, null) };
            return .{ .float = c.lua_tonumberx(vm, index, null) };
        },
        c.LUA_TSTRING => return .{ .string = try a.dupe(u8, string(vm, index)) },
        c.LUA_TTABLE => {
            const length = c.lua_rawlen(vm, index);
            var is_array = length != 0;
            if (c.lua_getmetatable(vm, index) != 0) {
                _ = c.luaL_newmetatable(vm, "himeko.json.array");
                is_array = is_array or c.lua_rawequal(vm, -1, -2) != 0;
                c.lua_settop(vm, c.lua_gettop(vm) - 2);
            }
            if (is_array) {
                var array = std.json.Array.init(a);
                for (1..length + 1) |i| {
                    _ = c.lua_rawgeti(vm, index, @intCast(i));
                    try array.append(try toValue(vm, -1, a));
                    c.lua_settop(vm, c.lua_gettop(vm) - 1);
                }
                return .{ .array = array };
            }
            var object = std.json.ObjectMap.init(a);
            c.lua_pushnil(vm);
            while (c.lua_next(vm, index) != 0) {
                if (c.lua_type(vm, -2) != c.LUA_TSTRING) return error.JsonObjectKeyMustBeString;
                try object.put(try a.dupe(u8, string(vm, -2)), try toValue(vm, -1, a));
                c.lua_settop(vm, c.lua_gettop(vm) - 1);
            }
            return .{ .object = object };
        },
        else => return error.NotJsonValue,
    }
}
