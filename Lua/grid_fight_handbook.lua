-- Build all handbook tabs without the unnamed implant. Keep it available in combat.
local panel = require("Ui.GridFight.Common.HandBook.Equip.GridFightHandBookEquipTabItem")
if rawget(panel, "_hsrHandbookFilter") then return end
local init = panel._init_tab_control

function panel:_init_tab_control()
    local rows = CS.FCKDAJOBMFK.FBDDLMHEAEG
    local it = rows:GetEnumerator()
    while it:MoveNext() do
        local entry = it.Current
        if entry.Value.ID == 353003 then
            local key, row = entry.Key, entry.Value
            rows:Remove(key)
            local ok, err = pcall(init, self)
            rows:Add(key, row)
            if not ok then error(err, 0) end
            return
        end
    end
    init(self)
end

panel._hsrHandbookFilter = true
