-- Keep bench cards hidden through the title; reveal when native role flights start.
local UE=CS.UnityEngine
local key="HSR_GridFightOpening"
local previous=rawget(_G,key)
if previous then previous.stop()end
local page=require("Ui.GridFight.Preparation.GridFightPreparationPage")
local dialog=require("Ui.GridFight.Preparation.GridFightEnterPreparationInitialSupplyDialog")
local effect=require("Ui.GridFight.Preparation.Effect.GridFightPreparationEffectPanel")
local state={active=true,status="ready",hooks={},hidden={},revealed=setmetatable({},{__mode="k"}),waiting=setmetatable({},{__mode="k"})}
local unpack_args=unpack or table.unpack
local function pack(...)return {n=select("#",...),...}end
local function restore(owner)
    local record=state.hidden[owner]
    if record then
        for _,saved in ipairs(record.groups)do
            saved.group.alpha=saved.alpha
            saved.group.interactable=saved.interactable
            saved.group.blocksRaycasts=saved.raycast
        end
        state.hidden[owner]=nil
    end
end
local function hide(owner)
    if state.revealed[owner] or state.hidden[owner] then return end
    if not state.waiting[owner] then return end
    local ui=UE.GameObject.Find("UIRoot")
    local slots=ui and ui.transform:Find("Page/GridFightTeamEditPage(Clone)/Root/PanelContent/AvatarBackpack/SlotList")
    if not slots then state.last_event="card_slots_not_found";return end
    local record={groups={}}
    for i=0,slots.childCount-1 do
        local root=slots:GetChild(i):Find("Root")
        if root then
            for _,name in ipairs({"AvatarLoader","NotReleasedAvatarLoader"})do
                local card=root:Find(name)
                if card then
                    local group=card:GetComponent(typeof(UE.CanvasGroup))
                    if not group then group=card.gameObject:AddComponent(typeof(UE.CanvasGroup))end
                    record.groups[#record.groups+1]={group=group,alpha=group.alpha,interactable=group.interactable,raycast=group.blocksRaycasts}
                    group.alpha=0
                    group.interactable=false
                    group.blocksRaycasts=false
                end
            end
        end
    end
    if #record.groups==0 then state.last_event="card_loaders_not_found";return end
    state.hidden[owner]=record
    state.hide_count=(state.hide_count or 0)+1
    state.hidden_card_loaders=#record.groups
    state.last_event="role_cards_hidden"
end
local function reveal()
    state.last_event="role_supply_started"
    state.role_start_frame=UE.Time.frameCount
    for owner in pairs(state.waiting)do
        if state.hidden[owner] then state.reveal_count=(state.reveal_count or 0)+1 end
        restore(owner)
        state.waiting[owner]=nil
        state.revealed[owner]=true
    end
end
local function wrap(class,name,before,after)
    local original=class[name]
    if type(original)~="function" then return end
    local wrapper=function(self,...)
        if not state.active then return original(self,...)end
        if before then before(self,...)end
        local result=pack(original(self,...))
        if after then after(self,...)end
        return unpack_args(result,1,result.n)
    end
    class[name]=wrapper
    state.hooks[#state.hooks+1]={class=class,name=name,original=original,wrapper=wrapper}
end
wrap(page,"set_from_portal_buff_select",nil,function(self,from_portal)
    if from_portal then state.waiting[self]=true;hide(self)end
end)
wrap(page,"_on_load",nil,hide)
wrap(page,"_on_view_ready",nil,hide)
wrap(page,"_on_dispose",function(self)restore(self);state.waiting[self]=nil;state.revealed[self]=nil end)
-- Observed native order: title(1.5s), then play_initial_supply_anim starts
-- all role actions before returning in that same frame. Restore here so the
-- original moving cards remain visible during their flight, not before it.
wrap(dialog,"play_anim",nil,function()
    state.last_event="supply_title_started"
    state.title_frame=UE.Time.frameCount
end)
wrap(effect,"play_initial_supply_anim",nil,reveal)
function state.reset(reason)
    for owner in pairs(state.hidden)do pcall(restore,owner)end
    state.hidden={}
    state.waiting=setmetatable({},{__mode="k"})
    state.revealed=setmetatable({},{__mode="k"})
    state.hide_count=0;state.reveal_count=0;state.hidden_card_loaders=0
    state.title_frame=nil;state.role_start_frame=nil
    state.last_event="reset:"..(reason or "mode")
end
function state.stop()
    state.active=false
    state.reset("stop")
    for _,hook in ipairs(state.hooks)do
        if hook.class[hook.name]==hook.wrapper then hook.class[hook.name]=hook.original end
    end
    if rawget(_G,key)==state then rawset(_G,key,nil)end
end
rawset(_G,key,state)
return state
