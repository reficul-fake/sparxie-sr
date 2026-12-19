-- GridFight 14140401..14140404, ParamList[8]: cleanse one debuff per front member.
-- The lazy ability cache can be released/reloaded between battles.
local key="HSR_GridFightBattleCompat"
local previous=rawget(_G,key)
if previous then previous.stop()end
local state={status="waiting",patches=0}
local callback
local function update()
    local phase=CS.RPG.Client.GlobalVars.s_GamePhaseManager:GetCurrentPhase()
    if not phase or phase:GetType().FullName~="RPG.Client.BattleGamePhase" then
        state.ability=nil
        return
    end
    local battle=phase.BattleInstanceRef
    if not battle or not battle.TurnBasedGameModeRef.GridFightManager then return end
    local ability=CS.RPG.GameCore.AbilityJsonTable.GetTurnBasedAbility("Avatar_DanHengPT_00_BE_InsertShield_Phase02")
    if not ability then return end
    local found,changed=0,0
    for i=0,ability.OnStart.Length-1 do
        local task=ability.OnStart[i]
        if task:GetType().Name=="DispelStatus" then
            found=found+1
            if task.Numbers~=CS.RPG.GameCore.DynamicFloat.ONE then
                task.Numbers=CS.RPG.GameCore.DynamicFloat.ONE
                changed=changed+1
            end
        end
    end
    assert(found==1,"GridFight shield dispel task changed")
    state.ability=ability
    state.patches=state.patches+changed
    state.status="ready"
end
function state.stop()
    if callback then CS.UnityEngine.Application.onBeforeRender("-",callback);callback=nil end
    state.ability=nil
    if rawget(_G,key)==state then rawset(_G,key,nil)end
end
callback=function()
    local ok,err=pcall(update)
    if not ok then
        state.stop()
        state.status="failed";state.error=tostring(err)
        rawset(_G,key,state)
    end
end
rawset(_G,key,state)
CS.UnityEngine.Application.onBeforeRender("+",callback)
return state
