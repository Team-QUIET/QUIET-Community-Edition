-- QCE optimization hook for /lua/SimSync.lua
-- 1. Hoists EnhancementCommon import and skips SyncUnitEnhancements when a dying unit had no enhancements.
-- 2. Removes unconditional debug LOG spam from SetSimData / GetSimData / SendSimData.
do
    local QCE_EnhancementCommon = import('/lua/enhancementcommon.lua')

    function SetSimData(name, param)
        SimData[name] = param
        SendSimData()
    end

    function GetSimData(name)
        return SimData[name]
    end

    function SendSimData()
        Sync.SimData = SimData
    end

    function RemoveAllUnitEnhancements(unit)
        local id = unit:GetEntityId()
        if SimUnitEnhancements[id] then
            SimUnitEnhancements[id] = nil
            SyncUnitEnhancements()
        end
    end

    function SyncUnitEnhancements()
        QCE_EnhancementCommon.SetEnhancementTable(SimUnitEnhancements)
        Sync.UserUnitEnhancements = SimUnitEnhancements
    end
end
