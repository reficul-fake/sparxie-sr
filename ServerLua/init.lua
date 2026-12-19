-- Recreated on reload; session-owned values belong in server.memory.
package.path = "ServerLua/?.lua;ServerLua/?/init.lua;" .. package.path
local host = _server
local function call(op, ...)
    local value, err = host.call(op, ...)
    if value == nil and err then error(err, 2) end
    return value
end

server = { null = host.null, memory = {}, hooks = {}, scripts = {} }
local hooks = server.hooks
local loading_script

-- A stable id replaces an old hook; ownership also permits unloading a whole script.
function server.hook(event, id, handler, priority)
    assert(type(handler) == "function", "hook handler must be a function")
    local list = hooks[event] or {}
    hooks[event] = list
    for i = #list, 1, -1 do if list[i].id == id then table.remove(list, i) end end
    local owner = loading_script or "@eval"
    server.scripts[owner] = true
    list[#list + 1] = { id = id, handler = handler, priority = priority or 0, owner = owner }
    table.sort(list, function(a, b)
        if a.priority == b.priority then return a.id < b.id end
        return a.priority > b.priority
    end)
end

function server.unhook(event, id)
    local list = hooks[event] or {}
    for i = #list, 1, -1 do if list[i].id == id then table.remove(list, i) end end
end

local function dispatch(event, ctx, native)
    -- Snapshot registration: a hook may load/redefine another hook while running.
    local chain = {}
    for i, hook in ipairs(hooks[event] or {}) do chain[i] = hook end
    local index = 0
    ctx.event = event
    function ctx:route(command)
        self.wire = server.wire(command)
        self.command = server.name(self.wire)
        return self
    end
    function ctx:next()
        index = index + 1
        local hook = chain[index]
        if hook then
            local previous = loading_script
            loading_script = hook.owner
            local ok, result = pcall(hook.handler, self)
            loading_script = previous
            if not ok then error(result, 0) end
            return result
        end
        local ok, err = native(self)
        if not ok then error(err, 2) end
        return ok
    end
    return ctx:next()
end
__server_dispatch = dispatch

function server.on_request(command, handler, id)
    server.hook("receive", id or ("request:" .. tostring(command)), function(ctx)
        if ctx.wire == command or ctx.command == command then return handler(ctx) end
        return ctx:next()
    end)
end
function server.on_send(command, handler, id)
    local wire = type(command) == "string" and server.wire(command) or command
    server.hook("send", id or ("send:" .. tostring(command)), function(ctx)
        if ctx.wire == wire then return handler(ctx) end
        return ctx:next()
    end)
end
function server.emit(event, ctx)
    ctx = ctx or {}
    return dispatch(event, ctx, function() return true end)
end
local function script_key(file)
    return (file:gsub("\\", "/"):gsub("^%./", ""))
end
function server.unload(file)
    file = script_key(file)
    local removed = 0
    for _, list in pairs(hooks) do
        for i = #list, 1, -1 do
            if list[i].owner == file then table.remove(list, i); removed = removed + 1 end
        end
    end
    server.scripts[file] = nil
    return removed
end
function server.load(file)
    assert(type(file) == "string" and #file > 0, "script file is required")
    file = script_key(file)
    -- Compile before replacing registrations: syntax errors leave the old script active.
    local chunk = assert(loadfile("ServerLua/" .. file))
    server.unload(file)
    local previous = loading_script
    loading_script = file
    local ok, result = xpcall(chunk, debug.traceback)
    loading_script = previous
    if not ok then server.unload(file); error(result, 0) end
    server.scripts[file] = true
    return result
end
function server.list()
    local scripts = server.array()
    for file in pairs(server.scripts) do
        local registrations = server.array()
        for event, list in pairs(hooks) do
            for _, hook in ipairs(list) do
                if hook.owner == file then registrations[#registrations + 1] = { event = event, id = hook.id } end
            end
        end
        table.sort(registrations, function(a, b) return a.event .. ":" .. a.id < b.event .. ":" .. b.id end)
        scripts[#scripts + 1] = { file = file, hooks = registrations }
    end
    table.sort(scripts, function(a, b) return a.file < b.file end)
    return scripts
end
function server.wire(command) return call("wire", command) end
function server.name(wire) return call("name", wire) end
function server.log(text) return call("log", tostring(text)) end
function server.reply(text) return call("reply", tostring(text)) end
function server.command(text) return call("command", text) end
function server.send(command, body, head) return call("send", command, body or "", head or "") end
function server.send_raw(command, body, head) return call("send_raw", command, body or "", head or "") end
function server.request(command, body, head) return call("request", command, body or "", head or "") end
function server.request_native(command, body, head) return call("request_native", command, body or "", head or "") end
function server.save() return call("save") end
function server.capture_dir() return call("capture_dir") end
function server.grid_node_type() return call("grid_node_type") end
server.state = {
    get = function(path) return call("state_get", path) end,
    set = function(path, value) return call("state_set", path, value) end,
}
server.config = {
    get = function() return call("config_get") end,
    set = function(value) return call("config_set", value) end,
    update = function(change)
        local config = call("config_get")
        change(config)
        return call("config_set", config)
    end,
}
server.json = {
    decode = function(text) return call("json_decode", text) end,
    encode = function(value) return call("json_encode", value) end,
}
-- Preserve JSON [] versus {} and null when editing configuration documents.
function server.array(values)
    local exemplar = server.json.decode("[]")
    return setmetatable(values or {}, getmetatable(exemplar))
end
server.pb = require("lib.protobuf")
-- Script output is visible in both the server console and GET /lua/events.
function print(...)
    local values = {}
    for i = 1, select("#", ...) do values[i] = tostring(select(i, ...)) end
    server.log(table.concat(values, "\t"))
end
function __server_control(action, argument)
    if action == "load" then
        server.load(argument)
        return server.list()
    elseif action == "unload" then
        assert(#argument > 0, "script file is required")
        local removed = server.unload(argument)
        return { removed = removed, scripts = server.list() }
    elseif action == "list" then
        return server.list()
    elseif action == "eval" then
        return assert(load(argument, "server-control"))()
    end
    error("unknown server control action: " .. action)
end
server.load("hooks.lua")
