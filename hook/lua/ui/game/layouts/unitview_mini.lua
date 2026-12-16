-- QCE optimization hook for /lua/ui/game/layouts/unitview_mini.lua
-- Skips redundant LayoutHelpers LazyVar closure allocations in PositionWindow() and UpdateStatusBars() when layout state is unchanged.
do
    local QCE_OldSetLayout = SetLayout
    local QCE_OldPositionWindow = PositionWindow
    local QCE_OldUpdateStatusBars = UpdateStatusBars

    local lastConsHidden = nil
    local lastHasOrdersBg = nil
    local lastStore = nil

    function SetLayout()
        lastConsHidden = nil
        lastHasOrdersBg = nil
        lastStore = nil
        return QCE_OldSetLayout()
    end

    function PositionWindow()
        local consHidden = consControl:IsHidden()
        local hasOrdersBg = ordersControls.bg ~= nil
        if consHidden == lastConsHidden and hasOrdersBg == lastHasOrdersBg then
            return
        end
        lastConsHidden = consHidden
        lastHasOrdersBg = hasOrdersBg
        return QCE_OldPositionWindow()
    end

    function UpdateStatusBars(ctrls)
        local store = ctrls.store
        if store == lastStore then
            return
        end
        lastStore = store
        return QCE_OldUpdateStatusBars(ctrls)
    end
end
