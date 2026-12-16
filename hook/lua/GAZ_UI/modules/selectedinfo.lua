-- QCE optimization & safety hook for /lua/GAZ_UI/modules/selectedinfo.lua
-- Guards GetUnitRolloverInfo recursion on unit:GetFocus() against mutual-assist cycles and deep recursive queries.
do
    function GetUnitRolloverInfo(unit, depth)
        local info = {}
        local bp = unit:GetBlueprint()

        info.blueprintId = bp.BlueprintId

        local econData = unit:GetEconData()
        info.energyConsumed = econData["energyConsumed"]
        info.energyProduced = econData["energyProduced"]
        info.energyRequested = econData["energyRequested"]
        info.massConsumed = econData["massConsumed"]
        info.massProduced = econData["massProduced"]
        info.massRequested = econData["massRequested"]

        info.entityId = unit:GetEntityId()
        info.maxHealth = unit:GetMaxHealth()
        info.health = unit:GetHealth()
        info.fuelRatio = unit:GetFuelRatio()
        info.shieldRatio = unit:GetShieldRatio()
        info.workProgress = unit:GetWorkProgress()

        depth = depth or 0
        if depth < 1 then
            local focus = unit:GetFocus()
            if focus and focus ~= unit then
                info.focus = GetUnitRolloverInfo(focus, depth + 1)
            end
        end

        info.kills = unit:GetStat('KILLS').Value

        local missileInfo = unit:GetMissileInfo()
        info.nukeSiloBuildCount = missileInfo.nukeSiloBuildCount
        info.nukeSiloMaxStorageCount = missileInfo.nukeSiloMaxStorageCount
        info.nukeSiloStorageCount = missileInfo.nukeSiloStorageCount
        info.tacticalSiloBuildCount = missileInfo.tacticalSiloBuildCount
        info.tacticalSiloMaxStorageCount = missileInfo.tacticalSiloMaxStorageCount
        info.tacticalSiloStorageCount = missileInfo.tacticalSiloStorageCount

        info.customName = unit:GetCustomName(unit)
        info.userUnit = unit
        info.armyIndex = unit:GetArmy() - 1

        return info
    end
end
