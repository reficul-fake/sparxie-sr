-- Opt-in: observe up to three real fights; never changes probabilities or grants.
local pb=server.pb
local dir=server.capture_dir()
local output=dir.."/grid_fight_crystal_followup.json"
local client_output=string.format("local output = %q\n",dir.."/grid_fight_crystal_client_result.txt")
local report={format="GridFightKillCrystalFollowup/v1",samples=server.array()}
local prior=io.open(output,"rb")
if prior then
    local ok,saved=pcall(server.json.decode,prior:read("*a"));prior:close()
    if ok and saved.format=="GridFightKillCrystalFollowup/v1" and type(saved.samples)=="table" then report=saved end
end
local function number(fields,tag)
    local f=pb.find(fields,tag);return f and f.value or 0
end
local function child(fields,tag)
    local f=pb.find(fields,tag);return f and pb.decode(f.value) or {}
end
local function hex(bytes)return (bytes:gsub(".",function(c)return string.format("%02x",c:byte())end))end
local function client(script)
    local data=pb.encode({{tag=1,wire=0,value=81},{tag=2,wire=0,value=os.time()*1000},{tag=3,wire=2,value=client_output..script}})
    server.send_raw(70,pb.encode({{tag=6,wire=2,value=data}}))
end
local bind=[==[
local ok,err=pcall(function()
 local page=CS.UnityEngine.GameObject.Find("UIRoot").transform:Find("Page/GridFightTeamEditPage(Clone)")
 local c=page:GetComponent(typeof(CS.RPG.Client.MonoInControlEvent))
 local controller=c:GetType():GetField("_Controller",54):GetValue(c)
 _G.HSR_CrystalObserveSession=controller.LuaTable._cur_session
end)
CS.System.IO.File.WriteAllText(output,ok and "BOUND before battle" or "BIND_ERROR "..tostring(err):sub(1,250))
]==]
local snapshot=[==[
local lines={}
local ok,err=pcall(function()
 local session=_G.HSR_CrystalObserveSession
 local context=session:GetType():GetField("_GridFightBattleGameContext",54):GetValue(session)
 local manager=context:GetType():GetField("_Manager",54):GetValue(context)
 local augments=manager:GetTeamAugments()
 for i=0,augments.Count-1 do lines[#lines+1]="augment="..augments[i].PHFMCACHFIJ end
 lines[#lines+1]="kills="..manager:GetType():GetField("_KillMonsterRuntimeIDSet",54):GetValue(manager).Count
 lines[#lines+1]="native_drops="..manager.BattleDropList.Count
 lines[#lines+1]="progress="..tostring(manager.CurrentBattleProgress)
 local iter=manager:GetAugmentStt():GetEnumerator()
 while iter:MoveNext()do
  local stat=iter.Current.Value
  lines[#lines+1]="stat="..tostring(iter.Current.Key)
  local fields=stat:GetType():GetFields(54)
  for i=0,fields.Length-1 do local f=fields[i];lines[#lines+1]=f.Name.."="..tostring(f:GetValue(stat))end
 end
end)
if not ok then lines[#lines+1]="SNAPSHOT_ERROR "..tostring(err):sub(1,250)end
CS.System.IO.File.WriteAllText(output,table.concat(lines,"\n"))
]==]
server.on_request("CmdGridFightEnterBattleStageCsReq",function(ctx)
    client(bind)
    return ctx:next()
end,"crystal-observe:bind")
server.on_request("CmdPVEBattleResultCsReq",function(ctx)
    local active=server.state.get("grid.active")
    if type(active)~="table" then return ctx:next()end
    local request=pb.decode(ctx.body)
    local stats=child(child(request,8),43)
    if #stats==0 then return ctx:next()end
    local sample={run=active.session_uid,augments=active.augments,end_status=number(request,9),progress=number(stats,1),drops=server.array(),orbs_before=active.orbs,request_hex=hex(ctx.body)}
    for _,f in ipairs(stats)do if f.tag==5 and f.wire==2 then
        local d=pb.decode(f.value)
        sample.drops[#sample.drops+1]={kind=number(d,1),id=number(d,2),amount=number(d,3)}
    end end
    client(snapshot)
    local result=table.pack(pcall(ctx.next,ctx))
    sample.handler_ok=result[1]
    if not result[1]then sample.handler_error=tostring(result[2])end
    local after=server.state.get("grid.active")
    sample.orbs_after=type(after)=="table" and after.orbs or server.null
    report.samples[#report.samples+1]=sample
    local f=assert(io.open(output,"wb"));f:write(server.json.encode(report));f:close()
    server.log("crystal observation: progress="..sample.progress.." uploaded_drops="..#sample.drops.." handler_ok="..tostring(result[1]))
    if #report.samples>=3 then
        server.unhook("receive","crystal-observe:bind")
        server.unhook("receive","crystal-observe:result")
        server.log("crystal observation complete: three samples")
    end
    if not result[1]then error(result[2],0)end
    return table.unpack(result,2,result.n)
end,"crystal-observe:result")
server.log("crystal observation ready; next battle binds the client session")
