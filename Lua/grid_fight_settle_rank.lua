-- Both labels already contain the grade. Reveal the one animated on failure.
local page = require("Ui.GridFight.Settle.GridFightSettlePage")
local original = page._setup_rank
page._setup_rank = function(self)
    page._setup_rank = original
    original(self)
    if self._settle_result.IsLose then
        self.panel_rank._binder.prefab_switcher:SwitchState("Lose")
    end
end
