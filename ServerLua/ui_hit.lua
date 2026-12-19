-- Send immediately. The client observes one left-button press and release.
local probe = string.format("local output = %q\n", server.capture_dir() .. "/ui_hit.txt") .. [==[
local UE = CS.UnityEngine
local key = "HSR_UIHit"
local prior = rawget(_G, key)
if prior then prior.stop() end

local function leftPointer()
    local es = UE.EventSystems.EventSystem.current
    local module = es and es.currentInputModule
    local typ = module and module:GetType()
    while typ do
        local field = typ:GetField("m_PointerData", 54)
        if field then
            local entries = field:GetValue(module):GetEnumerator()
            while entries:MoveNext() do
                local data = entries.Current.Value
                if data.pointerId == -1 then return data end
            end
            return
        end
        typ = typ.BaseType
    end
end

local function hit(label)
    local pointer = leftPointer()
    local pos = pointer and pointer.position or UE.Input.mousePosition
    local go = pointer and pointer.pointerCurrentRaycast.gameObject
    local path, node = {}, go and go.transform
    while node do
        table.insert(path, 1, node.name)
        node = node.parent
    end
    local target = #path > 0 and table.concat(path, "/") or "<none>"
    return string.format("%s (%.0f, %.0f) %s", label, pos.x, pos.y, target)
end

local state = {}
local callback
function state.stop()
    if callback then UE.Application.onBeforeRender("-", callback) end
    callback = nil
    rawset(_G, key, nil)
end
local function observe()
    if not UE.Application.isFocused then
        if state.press then state.stop() end
        return
    end
    if not state.press and UE.Input.GetMouseButtonDown(0) then
        state.press = hit("press")
        CS.System.IO.File.WriteAllText(output, state.press)
    end
    if state.press and UE.Input.GetMouseButtonUp(0) then
        local release = hit("release")
        state.stop()
        CS.System.IO.File.WriteAllText(output, state.press .. "\n" .. release)
    end
end
callback = function()
    local ok, err = pcall(observe)
    if not ok then
        state.stop()
        CS.System.IO.File.WriteAllText(output, "ERROR " .. tostring(err))
    end
end
CS.System.IO.File.WriteAllText(output, "Waiting for one left click or drag")
rawset(_G, key, state)
UE.Application.onBeforeRender("+", callback)
]==]

local pb = server.pb
local data = pb.encode({
    { tag = 1, wire = 0, value = 81 },
    { tag = 2, wire = 0, value = os.time() * 1000 },
    { tag = 3, wire = 2, value = probe },
})
server.send_raw(70, pb.encode({ { tag = 6, wire = 2, value = data } }))
