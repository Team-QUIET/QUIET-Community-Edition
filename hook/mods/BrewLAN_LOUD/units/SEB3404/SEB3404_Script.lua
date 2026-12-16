-- QCE optimization hook for /mods/BrewLAN_LOUD/units/SEB3404/SEB3404_Script.lua (Panopticon)
-- 1. Replaces per-second VizMarker create+thread+destroy churn (1,000-3,000/s late-game) with persistent
--    attached VizMarkers (LifeTime = -1) tracked per enemy unit, destroyed only when target leaves/cloaks/dies/budget-exceeded.
-- 2. Fixes broken string-key distance "sorting" (hash iteration was arbitrary) and stops mutating enemy `unit.cost`.
-- 3. Hoists target category expression and cleans up all VizMarkers on intel loss, enhancement removal, kill, or destroy.
do
    local QCE_ALLBPS = __blueprints
    local QCE_BeenDestroyed = moho.entity_methods.BeenDestroyed
    local QCE_GetPosition = moho.entity_methods.GetPosition
    local QCE_VDist2Sq = VDist2Sq
    local QCE_TableSort = table.sort
    local QCE_PANOPTICON_CAT = categories.SELECTABLE
        - categories.COMMAND
        - categories.SUBCOMMANDER
        - categories.WALL
        - categories.HEAVYWALL
        - categories.MEDIUMWALL
        - categories.MINE

    local function ClearTrackedViz(self)
        local tracked = self.QCETrackedViz
        if not tracked then
            return
        end
        for unit, viz in tracked do
            tracked[unit] = nil
            if viz and not QCE_BeenDestroyed(viz) then
                viz:Destroy()
            end
        end
    end

    local function SortByDistAsc(a, b)
        return a.distSq < b.distSq
    end

    local QCESEB3404 = SEB3404
    SEB3404 = ClassUnit(QCESEB3404) {
        IntelSearch = function(self, bp, army, aiBrain)
            local myPos = self.CachePosition or QCE_GetPosition(self)
            local radarRadius = self:GetIntelRadius('radar')
            local rawUnits = aiBrain:GetUnitsAroundPoint(QCE_PANOPTICON_CAT, myPos, radarRadius, 'Enemy')

            local tracked = self.QCETrackedViz
            if not tracked then
                tracked = {}
                self.QCETrackedViz = tracked
            end

            local candidates = {}
            local candCount = 0
            local restrict = self.ActiveConsumptionRestriction
            local mx, mz = myPos[1], myPos[3]

            if rawUnits then
                for _, unit in rawUnits do
                    if unit and not unit.Dead and not unit:IsIntelEnabled('Cloak') then
                        candCount = candCount + 1
                        if restrict then
                            local upos = unit.CachePosition or QCE_GetPosition(unit)
                            candidates[candCount] = {
                                unit = unit,
                                distSq = QCE_VDist2Sq(upos[1], upos[3], mx, mz),
                            }
                        else
                            candidates[candCount] = unit
                        end
                    end
                end
            end

            if restrict and candCount > 1 then
                QCE_TableSort(candidates, SortByDistAsc)
            end

            local baseUpkeep = bp.Economy.MaintenanceConsumptionPerSecondEnergy
            local NewUpkeep = baseUpkeep
            local Eco = bp.Economy.MaintenanceConcumptionVision
            local SpareEnergy = aiBrain:GetEconomyIncome('ENERGY') - aiBrain:GetEconomyRequested('ENERGY') + (self.PanopticonUpkeep or baseUpkeep)
            local SpyBlipRadius = bp.Intel.SpyBlipRadius or 2

            local keep = self.QCEKeepViz
            if not keep then
                keep = {}
                self.QCEKeepViz = keep
            end

            for i = 1, candCount do
                local v = restrict and candidates[i].unit or candidates[i]
                local ebp = (v.BlueprintID and QCE_ALLBPS[v.BlueprintID]) or v:GetBlueprint()
                local cost

                if ebp.Physics.MotionType == 'RULEUMT_None' then
                    cost = (ebp.Economy.BuildCostEnergy or 10000) / Eco.BuildingFactor
                    if cost > Eco.BuildingMax then
                        cost = Eco.BuildingMax
                    elseif cost < Eco.BuildingMin then
                        cost = Eco.BuildingMin
                    end
                else
                    cost = (ebp.Economy.BuildCostEnergy or 10000) / Eco.MobileFactor
                    if cost > Eco.MobileMax then
                        cost = Eco.MobileMax
                    elseif cost < Eco.MobileMin then
                        cost = Eco.MobileMin
                    end
                end

                if restrict and (NewUpkeep + cost) > SpareEnergy then
                    if i == 1 then
                        NewUpkeep = baseUpkeep
                    end
                    break
                else
                    NewUpkeep = NewUpkeep + cost
                    keep[v] = true
                    local existing = tracked[v]
                    if not existing or QCE_BeenDestroyed(existing) then
                        tracked[v] = self:AttachVisEntityToTargetUnit(v, SpyBlipRadius, army)
                    end
                end
            end

            for unit, viz in tracked do
                if not keep[unit] or unit.Dead then
                    tracked[unit] = nil
                    if viz and not QCE_BeenDestroyed(viz) then
                        viz:Destroy()
                    end
                end
            end

            for unit in keep do
                keep[unit] = nil
            end

            self.PanopticonUpkeep = NewUpkeep
            self:SetEnergyMaintenanceConsumptionOverride(self.PanopticonUpkeep)
            self:UpdateConsumptionValues()
        end,

        AttachVisEntityToTargetUnit = function(self, unit, radius, army)
            local location = unit.CachePosition or QCE_GetPosition(unit)
            local spec = {
                X = location[1],
                Z = location[3],
                Radius = radius,
                LifeTime = -1,
                Omni = false,
                Radar = false,
                Vision = true,
                WaterVision = true,
                Army = army,
            }
            local visentity = VizMarker(spec)
            visentity:AttachTo(unit, -1)
            return visentity
        end,

        CreateEnhancement = function(self, enh)
            QCESEB3404.CreateEnhancement(self, enh)
            if enh == 'Xband_DishRemove' then
                ClearTrackedViz(self)
            end
        end,

        OnIntelDisabled = function(self)
            QCESEB3404.OnIntelDisabled(self)
            ClearTrackedViz(self)
        end,

        OnKilled = function(self, instigator, type, overkillRatio)
            ClearTrackedViz(self)
            QCESEB3404.OnKilled(self, instigator, type, overkillRatio)
        end,

        OnDestroy = function(self)
            ClearTrackedViz(self)
            QCESEB3404.OnDestroy(self)
        end,
    }
    TypeClass = SEB3404
end
