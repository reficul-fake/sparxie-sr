-- Only the mapped GridFight detail uses the mode's SpecialAvatar loadout.
-- The account view and the shared trial avatar keep their native profiles.
local key="HSR_GridFightMapping"
local previous=rawget(_G,key)
if previous then return previous end

local panel=require("Ui.Avatar.AvatarSubMenuPanel")
local show,dispose=panel._get_show_avatar,panel._on_dispose
local state={views={}}

local function field(obj,name)
    local f=obj:GetType():GetField(name,52)
    if f then return f:GetValue(obj) end
end

local function get(obj,name)
    return field(obj,"<"..name..">k__BackingField")
end

local function providers(avatar)
    local it=field(avatar,"_Components"):GetEnumerator()
    while it:MoveNext() do
        local ctx=get(it.Current.Value,"PropertyContext")
        if ctx then return field(ctx,"_ModifierProviders") end
    end
end

-- Trial relics have aggregate stats, without the individual sub-affixes
-- expected by the default preview. Only the trial relic modifier specializes
-- its normal counterpart. Leave level, traces and light cone on the preview.
local function bindRelics(entry,trial)
    local src=providers(trial)
    local dst=providers(field(entry.view,"_Origin"))
    if not src or not dst or src.Length~=dst.Length then return false end
    for i=0,src.Length-1 do
        local fields=src[i]:GetType():GetFields(52)
        if fields.Length==1 and dst[i]:GetType()==src[i]:GetType() then
            local trialMod=fields[0]:GetValue(src[i])
            local previewMod=fields[0]:GetValue(dst[i])
            if trialMod:GetType().BaseType==previewMod:GetType() then
                entry.providers,entry.index,entry.original=dst,i,dst[i]
                dst[i]=src[i]
                return true
            end
        end
    end
    return false
end

local function release(entry)
    -- PreviewAvatarProxy returns its backing avatar to a pool on Dispose.
    if entry.providers then entry.providers[entry.index]=entry.original end
    entry.view:Dispose()
end

local function makeView(trial,rank)
    local source=get(trial,"Profile")
    local id=get(get(trial,"Identifier"),"PrototypeIdentifier")
    local profile=CS.System.Activator.CreateInstance(source:GetType())
    for _,name in ipairs({"Level","PromotionLevel","CurrentExp","DressedSkinID",
            "EquippedRelics","EquippedLightCone","TraceNodes"}) do
        profile[name]=source[name]
    end
    profile.EidolonLevel=rank
    local avatarId=get(get(id,"SpecificPathIdentifier"),"AvatarID")
    local view=CS.RPG.Client.AvatarHelper.GetPreviewAvatarWithProfile(avatarId,profile,get(id,"EnhancedID"))
    if not view then return end
    local entry={view=view,rank=rank}
    local ok,bound=pcall(bindRelics,entry,trial)
    if ok and bound then return entry end
    release(entry)
    if not ok then state.error=tostring(bound) end
end

local function mapped(owner)
    local module=CS.RPG.Client.GridFightModule.Instance
    local session=module and module.CurGameSession
    if not session or not owner._origin_avatar then return end
    local roles=session.Team:GetAllRoles()
    for i=0,roles.Count-1 do
        local role=roles[i]
        if role.AvatarData==owner._origin_avatar then
            local rank=0
            if not role.IsTrailAvatar then
                if not owner:_is_show_upgraded_avatar() then return end
                local owned=owner:_get_origin_avatar()
                local profile=owned and get(owned,"Profile")
                if not profile then return end
                rank=profile.EidolonLevel
            end
            local id=role.RoleConfig.SpecialAvatarID
            local cache=state.views[owner]
            if not cache then cache={};state.views[owner]=cache end
            local entry=cache[id]
            if not entry or entry.rank~=rank then
                local trial=module:GetTrialAvatarData(id)
                if not trial then return end
                local nextEntry=makeView(trial,rank)
                if not nextEntry then return end
                if entry then release(entry) end
                entry=nextEntry
                cache[id]=entry
            end
            return entry.view
        end
    end
end

local function getView(self,...)
    local ok,view=pcall(mapped,self)
    if ok and view then return view end
    if not ok then state.error=tostring(view) end
    return show(self,...)
end

local function clear(owner)
    local cache=state.views[owner]
    if not cache then return end
    for _,entry in pairs(cache) do release(entry) end
    state.views[owner]=nil
end

local function close(self,...)
    dispose(self,...)
    clear(self)
end

function state.stop()
    if panel._get_show_avatar==getView then panel._get_show_avatar=show end
    if panel._on_dispose==close then panel._on_dispose=dispose end
    for owner in pairs(state.views) do clear(owner) end
    if rawget(_G,key)==state then rawset(_G,key,nil) end
end

panel._get_show_avatar=getView
panel._on_dispose=close
rawset(_G,key,state)
return state
