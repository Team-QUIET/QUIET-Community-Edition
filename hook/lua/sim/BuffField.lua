-- QCE optimization hook for /lua/sim/BuffField.lua
-- NOTE: /lua/sim/BuffField.lua is imported from UI state via /lua/game.lua -> /lua/bufffielddefinitions.lua,
-- so all Sim-only imports (aiutilities.lua) and moho.* bindings MUST stay lazy inside runtime methods.
-- 1. Replaces per-affected-unit UnitBuffFieldThread coroutines with owner-side AffectedUnits tracking in FieldThread.
-- 2. Fixes `local Buffs = bp.Buffs` shadowing global `Buffs` (which forced ApplyBuff every 3.8s on every unit).
-- 3. Fixes `KillThread(switch)` self-kill bug on multi-buff removal.
-- 4. Fixes `WatchPowerThread` indexing nil `__blueprints[self.BlueprintID]` and adds Owner.Dead exit guard.
do
    local QCE_WaitTicks = coroutine.yield
    local QCE_TableSort = table.sort

    local function CompareUnitsByEntityId(a, b)
        local aid = a.EntityID or (a.GetEntityId and a:GetEntityId()) or ''
        local bid = b.EntityID or (b.GetEntityId and b:GetEntityId()) or ''
        return aid < bid
    end

    local function RemoveUnitFromField(Field, unit, cbData, fieldBuffs)
        if unit and not unit.Dead and fieldBuffs then
            local preData = type(cbData) == 'table' and cbData[1] or nil
            local enterData = type(cbData) == 'table' and cbData[2] or nil
            local preLeaveData = Field:OnPreUnitLeavesField(unit, preData, enterData)
            for _, buffName in fieldBuffs do
                RemoveBuff(unit, buffName)
            end
            Field:OnUnitLeavesField(unit, preData, enterData, preLeaveData)
        end
    end

    local function ClearAffectedUnits(Field, bp)
        local affected = Field.AffectedUnits
        if not affected then
            return
        end
        local fieldBuffs = bp and bp.Buffs
        local order = Field.AffectedOrder
        local count = Field.AffectedCount or 0
        if order and count > 0 then
            for i = 1, count do
                local unit = order[i]
                order[i] = nil
                if unit then
                    local cbData = affected[unit]
                    affected[unit] = nil
                    if cbData ~= nil then
                        RemoveUnitFromField(Field, unit, cbData, fieldBuffs)
                    end
                end
            end
            Field.AffectedCount = 0
        end
        -- Fallback for any entries inserted directly into AffectedUnits outside FieldThread:
        -- sort by EntityID so RemoveBuff / MarkDirty order stays 100% deterministic across peers.
        if next(affected) ~= nil then
            local extra = {}
            local extraCount = 0
            for unit, _ in affected do
                extraCount = extraCount + 1
                extra[extraCount] = unit
            end
            if extraCount > 1 then
                QCE_TableSort(extra, CompareUnitsByEntityId)
            end
            for i = 1, extraCount do
                local unit = extra[i]
                local cbData = affected[unit]
                affected[unit] = nil
                RemoveUnitFromField(Field, unit, cbData, fieldBuffs)
            end
        end
    end

    local QCEBuffField = BuffField
    BuffField = Class(QCEBuffField) {
        WatchPowerThread = function(Owner, self)
            local GetEconomyStored = moho.aibrain_methods.GetEconomyStored
            local GetResourceConsumed = moho.unit_methods.GetResourceConsumed
            local aiBrain = Owner:GetAIBrain()
            local bp = self:GetBlueprint()
            local MaintenanceConsumption = (bp and bp.MaintenanceConsumptionPerSecondEnergy) or 0
            local on = true

            while not Owner.Dead do
                QCE_WaitTicks(10)
                if Owner.Dead then
                    break
                end

                if on and (GetResourceConsumed(Owner) ~= 1 and GetEconomyStored(aiBrain, 'ENERGY') < 1) then
                    Owner:SetScriptBit('RULEUTC_SpecialToggle', false)
                    Owner:RemoveToggleCap('RULEUTC_SpecialToggle')
                    on = false
                elseif not on and (GetEconomyStored(aiBrain, 'ENERGY') > MaintenanceConsumption) then
                    Owner:AddToggleCap('RULEUTC_SpecialToggle')
                    Owner:SetScriptBit('RULEUTC_SpecialToggle', true)
                    on = true
                end
            end
            self.WatchPower = nil
        end,

        Disable = function(self)
            if self:IsEnabled() then
                local bp = self:GetBlueprint()
                ClearAffectedUnits(self, bp)
                QCEBuffField.Disable(self)
            end
        end,

        FieldThread = function(Owner, Field, bp)
            local aiUtils = import('/lua/ai/aiutilities.lua')
            local GetAlliedUnitsAroundPoint = aiUtils.GetAlliedUnitsAroundPoint
            local GetOwnUnitsAroundPoint = aiUtils.GetOwnUnitsAroundPoint
            local GetUnitsAroundPoint = moho.aibrain_methods.GetUnitsAroundPoint
            local GetPosition = moho.entity_methods.GetPosition

            local aiBrain = Owner:GetAIBrain()
            local AffectsAllies = bp.AffectsAllies
            local AffectsOwnUnits = bp.AffectsOwnUnits
            local AffectsUnitCategories = bp.AffectsUnitCategories
            local AffectsVisibleEnemies = bp.AffectsVisibleEnemies
            local Radius = bp.Radius
            local RadiusOffsetY = bp.RadiusOffsetY
            local fieldBuffs = bp.Buffs

            local affected = Field.AffectedUnits
            if not affected then
                affected = {}
                Field.AffectedUnits = affected
            end
            local affectedOrder = Field.AffectedOrder
            if not affectedOrder then
                affectedOrder = {}
                Field.AffectedOrder = affectedOrder
                Field.AffectedCount = 0
            end
            local inRange = {}
            local pos = { 0, 0, 0 }

            while Field.Enabled and not Owner.Dead do
                local affectedCount = Field.AffectedCount or 0
                local ownerPos = GetPosition(Owner)
                local units = nil
                if ownerPos then
                    pos[1] = ownerPos[1]
                    pos[2] = ownerPos[2] + (RadiusOffsetY or 0)
                    pos[3] = ownerPos[3]

                    if AffectsOwnUnits and not AffectsAllies then
                        units = GetOwnUnitsAroundPoint(aiBrain, AffectsUnitCategories, pos, Radius)
                    end
                    if AffectsAllies then
                        units = GetAlliedUnitsAroundPoint(aiBrain, AffectsUnitCategories, pos, Radius)
                    end
                    if AffectsVisibleEnemies then
                        units = GetUnitsAroundPoint(aiBrain, AffectsUnitCategories, pos, Radius, 'Enemy')
                    end
                end

                if units and fieldBuffs then
                    for _, unit in units do
                        if unit and not unit.Dead and unit ~= Owner and IsUnit(unit) then
                            inRange[unit] = true
                            if not affected[unit] then
                                local preData = Field:OnPreUnitEntersField(unit)
                                for _, buffName in fieldBuffs do
                                    local bdef = Buffs[buffName]
                                    local ubt = bdef and unit.Buffs and unit.Buffs.BuffTable
                                    local typeTbl = ubt and ubt[bdef.BuffType]
                                    if not (typeTbl and typeTbl[buffName]) then
                                        ApplyBuff(unit, buffName)
                                    end
                                end
                                local enterData = Field:OnUnitEntersField(unit, preData)
                                if preData ~= nil or enterData ~= nil then
                                    affected[unit] = { preData, enterData }
                                else
                                    affected[unit] = true
                                end
                                affectedCount = affectedCount + 1
                                affectedOrder[affectedCount] = unit
                            else
                                for _, buffName in fieldBuffs do
                                    local bdef = Buffs[buffName]
                                    local ubt = bdef and unit.Buffs and unit.Buffs.BuffTable
                                    local typeTbl = ubt and ubt[bdef.BuffType]
                                    if not (typeTbl and typeTbl[buffName]) then
                                        ApplyBuff(unit, buffName)
                                    end
                                end
                            end
                        end
                    end
                end

                local write = 0
                for i = 1, affectedCount do
                    local unit = affectedOrder[i]
                    affectedOrder[i] = nil
                    local kept = inRange[unit]
                    inRange[unit] = nil
                    if kept and not unit.Dead then
                        write = write + 1
                        affectedOrder[write] = unit
                    else
                        local cbData = affected[unit]
                        affected[unit] = nil
                        if cbData ~= nil then
                            RemoveUnitFromField(Field, unit, cbData, fieldBuffs)
                        end
                    end
                end
                Field.AffectedCount = write

                Field:OnNewUnitsInFieldCheck()
                QCE_WaitTicks(38)
            end

            ClearAffectedUnits(Field, bp)
        end,
    }
end
