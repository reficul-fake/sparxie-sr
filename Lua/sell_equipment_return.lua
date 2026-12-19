-- Reuse the equipment-return action; replace only a manual sale's origin.
-- Bootstrap on activity start/resume; page instances resolve on actual releases.
local UE=CS.UnityEngine
local key="HSR_SellEquipmentReturn"
local prior=rawget(_G,key)
if prior and type(prior.stop)=="function" then prior.stop()end
local module_name="Ui.GridFight.Preparation.Drag.GridFightPreparationDragNodePanel"
local node=package.loaded[module_name]
if type(node)~="table" then
    local ok,loaded=pcall(require,module_name)
    if ok then node=loaded end
end
local method="_get_multi_equip_fly_pack_and_show_active_hint_actions"
local unpack_args=unpack or table.unpack
local state={active=false,status="module_absent",rewritten=0,effects=setmetatable({},{__mode="k"})}
local original_stop,stop_wrapper
local function pack(...)return {n=select("#",...),...}end

function state.reset()
    for _,record in pairs(state.effects)do record.pending=nil end
end
function state.stop()
    state.active=false
    state.status="stopped"
    if node and stop_wrapper and node._stop_drag==stop_wrapper then node._stop_drag=original_stop end
    for effect,record in pairs(state.effects)do
        record.pending=nil
        if rawget(effect,method)==record.wrapper then effect[method]=record.previous end
    end
    if rawget(_G,key)==state then rawset(_G,key,nil)end
end
rawset(_G,key,state)
if type(node)~="table" or type(node._stop_drag)~="function" then return state end
original_stop=node._stop_drag

local function release_sale_root()
    local es=UE.EventSystems.EventSystem.current
    local module=es and es.currentInputModule
    local typ=module and module:GetType()
    local storage
    while typ do
        local field=typ:GetField("m_PointerData",54)
        if field then storage=field:GetValue(module);break end
        typ=typ.BaseType
    end
    if not storage then return end
    local iter=storage:GetEnumerator()
    while iter:MoveNext()do
        local data=iter.Current.Value
        if data.pointerId==-1 then
            local go=data.pointerCurrentRaycast.gameObject
            local t=go and go.transform
            while t do
                if t.name=="BtnSellLeft" or t.name=="BtnSellRight" then return t end
                t=t.parent
            end
        end
    end
end

local function install_effect(effect)
    if type(effect)~="table" then return end
    local record=state.effects[effect]
    if record then return record end
    local original_fly=effect[method]
    if type(original_fly)~="function" then return end
    record={previous=rawget(effect,method)}
    record.wrapper=function(self,...)
        local args=pack(...)
        local sale=record.pending
        if state.active and sale then
            if UE.Time.unscaledTime<=sale.deadline then
                args[1]=sale.root.position
                state.rewritten=state.rewritten+1
            else
                record.pending=nil
            end
        end
        return original_fly(self,unpack_args(args,1,args.n))
    end
    state.effects[effect]=record
    effect[method]=record.wrapper
    return record
end

stop_wrapper=function(self,...)
    if state.active and not UE.Input.GetMouseButton(0) then
        local drag=self._drag_panel
        local event=drag and drag._drag_event
        if event and event.hover_sell_node_panel then
            local ok,root=pcall(release_sale_root)
            if ok and root then
                local owner=drag._owner
                local record=install_effect(owner and owner._panel_effect)
                if record then record.pending={root=root,deadline=UE.Time.unscaledTime+2}end
            end
        end
    end
    return original_stop(self,...)
end
node._stop_drag=stop_wrapper
state.active=true
state.status="ready"
return state
