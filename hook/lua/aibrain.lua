-- WARN('['..string.gsub(debug.getinfo(1).source, ".*\\(.*.lua)", "%1")..', line:'..debug.getinfo(1).currentline..'] * QUIET Hook for AIBrain.lua' )
-- This warning allows us to see exactly where our Hook Line starts so we can debug the exact line thats causing an error easier

do
    local QCE_CAT = categories
    local QCE_AddBuildRestriction = AddBuildRestriction
    local QCE_RemoveBuildRestriction = RemoveBuildRestriction
    local QCE_HQ_LAYERS = { "LAND", "AIR", "NAVAL" }
    local QCE_HQ_TECHS = { "TECH2", "TECH3" }

    local function CreateEmptyScoreTable()
        return {
            general = {
                score = 0, mass = 0, energy = 0,
                kills = { count = 0, mass = 0, energy = 0 },
                built = { count = 0, mass = 0, energy = 0 },
                lost = { count = 0, mass = 0, energy = 0 },
                currentunits = { count = 0 },
                currentcap = { count = 0 },
            },
            units = {
                cdr = { kills = 0, built = 0, lost = 0 },
                land = { kills = 0, built = 0, lost = 0 },
                air = { kills = 0, built = 0, lost = 0 },
                naval = { kills = 0, built = 0, lost = 0 },
                structures = { kills = 0, built = 0, lost = 0 },
                experimental = { kills = 0, built = 0, lost = 0 },
            },
            resources = {
                massin = { total = 0, rate = 0 },
                massout = { total = 0, rate = 0 },
                massover = 0,
                energyin = { total = 0, rate = 0 },
                energyout = { total = 0, rate = 0 },
                energyover = 0,
            },
        }
    end

    local function CopyScoreInPlace(dst, src)
        local dg, sg = dst.general, src.general
        dg.score = sg.score
        dg.mass = sg.mass
        dg.energy = sg.energy
        dg.currentunits.count = sg.currentunits.count
        dg.currentcap.count = sg.currentcap.count
        dg.kills.count = sg.kills.count
        dg.kills.mass = sg.kills.mass
        dg.kills.energy = sg.kills.energy
        dg.built.count = sg.built.count
        dg.built.mass = sg.built.mass
        dg.built.energy = sg.built.energy
        dg.lost.count = sg.lost.count
        dg.lost.mass = sg.lost.mass
        dg.lost.energy = sg.lost.energy

        local du, su = dst.units, src.units
        du.cdr.kills = su.cdr.kills
        du.cdr.built = su.cdr.built
        du.cdr.lost = su.cdr.lost
        du.land.kills = su.land.kills
        du.land.built = su.land.built
        du.land.lost = su.land.lost
        du.air.kills = su.air.kills
        du.air.built = su.air.built
        du.air.lost = su.air.lost
        du.naval.kills = su.naval.kills
        du.naval.built = su.naval.built
        du.naval.lost = su.naval.lost
        du.structures.kills = su.structures.kills
        du.structures.built = su.structures.built
        du.structures.lost = su.structures.lost
        du.experimental.kills = su.experimental.kills
        du.experimental.built = su.experimental.built
        du.experimental.lost = su.experimental.lost

        local dr, sr = dst.resources, src.resources
        dr.massin.total = sr.massin.total
        dr.massin.rate = sr.massin.rate
        dr.massout.total = sr.massout.total
        dr.massout.rate = sr.massout.rate
        dr.massover = sr.massover
        dr.energyin.total = sr.energyin.total
        dr.energyin.rate = sr.energyin.rate
        dr.energyout.total = sr.energyout.total
        dr.energyout.rate = sr.energyout.rate
        dr.energyover = sr.energyover
    end

    -- Eliminates 4 redundant GetArmyStat queries per brain and guards defeated (nil) ArmyBrains entries.
    function CollectCurrentScores()
        local ArmyScore = {}
        local Brains = ArmyBrains
        local LOUDFLOOR = math.floor
        local brainCount = table.getn(Brains)
        local ScoreInterval = 51
        local braindelay = math.max(1, LOUDFLOOR(ScoreInterval / math.max(1, brainCount)))

        local lastmasstotal = {}
        local lastenergytotal = {}
        local lastscore = {}

        for index = 1, brainCount do
            local brain = Brains[index]
            if brain and brain.Nickname ~= 'civilian' then
                ArmyScore[index] = CreateEmptyScoreTable()
            end
            lastmasstotal[index] = 0
            lastenergytotal[index] = 0
            lastscore[index] = 0
        end

        local GetArmyStat = moho.aibrain_methods.GetArmyStat
        local SetArmyStat = moho.aibrain_methods.SetArmyStat
        local GetBlueprintStat = moho.aibrain_methods.GetBlueprintStat
        local WaitTicks = coroutine.yield

        local catLand = QCE_CAT.LAND
        local catAir = QCE_CAT.AIR
        local catNaval = QCE_CAT.NAVAL
        local catCommand = QCE_CAT.COMMAND
        local catExperimental = QCE_CAT.EXPERIMENTAL
        local catStructure = QCE_CAT.STRUCTURE
        local invEnergyCoeff = 1 / 25

        ForkThread(SyncCurrentScores, Brains, ArmyScore, ScoreInterval)

        while true do
            for index, brain in Brains do
                if not brain or brain.Nickname == 'civilian' or not ArmyScore[index] then
                    continue
                end

                local mass_total = GetArmyStat(brain, "Economy_TotalProduced_Mass", 0.0).Value
                local mass_used = GetArmyStat(brain, "Economy_Output_Mass", 0.0).Value
                local mass_total_waste = GetArmyStat(brain, "Economy_AccumExcess_Mass", 0.0).Value

                if mass_total > 1 and lastmasstotal[index] <= mass_total then
                    lastmasstotal[index] = mass_total
                else
                    mass_total = lastmasstotal[index]
                    SetArmyStat(brain, "Economy_TotalProduced_Mass", mass_total)
                end

                local energy_total = GetArmyStat(brain, "Economy_TotalProduced_Energy", 0.0).Value
                local energy_used = GetArmyStat(brain, "Economy_Output_Energy", 0.0).Value
                local energy_total_waste = GetArmyStat(brain, "Economy_AccumExcess_Energy", 0.0).Value

                if energy_total > 1 and lastenergytotal[index] <= energy_total then
                    lastenergytotal[index] = energy_total
                else
                    energy_total = lastenergytotal[index]
                    SetArmyStat(brain, "Economy_TotalProduced_Energy", energy_total)
                end

                local massSpent = GetArmyStat(brain, "Economy_TotalConsumed_Mass", 0.0).Value
                local Unit_massSpent = GetArmyStat(brain, "Units_MassValue_Built", 0.0).Value
                local energySpent = GetArmyStat(brain, "Economy_TotalConsumed_Energy", 0.0).Value
                local Unit_energySpent = GetArmyStat(brain, "Units_EnergyValue_Built", 0.0).Value

                local massValueDestroyed = GetArmyStat(brain, "Enemies_MassValue_Destroyed", 0.0).Value
                local massValueLost = GetArmyStat(brain, "Units_MassValue_Lost", 0.0).Value
                local energyValueDestroyed = GetArmyStat(brain, "Enemies_EnergyValue_Destroyed", 0.0).Value
                local energyValueLost = GetArmyStat(brain, "Units_EnergyValue_Lost", 0.0).Value

                local resourceProduction = (mass_total + (energy_total * invEnergyCoeff)) * 0.20
                local resource_waste = (mass_total_waste + (energy_total_waste * invEnergyCoeff)) * 0.20
                local unitProduction = (Unit_massSpent + (Unit_energySpent * invEnergyCoeff)) * 0.35
                local battle_kills = massValueDestroyed + (energyValueDestroyed * invEnergyCoeff)
                local battle_losses = massValueLost + (energyValueLost * invEnergyCoeff)
                local battleResults = (battle_kills - battle_losses) * 0.35

                local score = resourceProduction - resource_waste + unitProduction + battleResults
                if score > 1 then
                    lastscore[index] = score
                else
                    score = lastscore[index] or 0
                end

                local entry = ArmyScore[index]
                local gen = entry.general
                gen.score = LOUDFLOOR(score)
                gen.mass = mass_total
                gen.energy = energy_total
                gen.currentunits.count = GetArmyStat(brain, "UnitCap_Current", 0.0).Value
                gen.currentcap.count = GetArmyStat(brain, "UnitCap_MaxCap", 0.0).Value
                gen.kills.count = GetArmyStat(brain, "Enemies_Killed", 0.0).Value
                gen.kills.mass = massValueDestroyed
                gen.kills.energy = energyValueDestroyed
                gen.built.count = GetArmyStat(brain, "Units_History", 0.0).Value
                gen.built.mass = Unit_massSpent
                gen.built.energy = Unit_energySpent
                gen.lost.count = GetArmyStat(brain, "Units_Killed", 0.0).Value
                gen.lost.mass = massValueLost
                gen.lost.energy = energyValueLost

                local units = entry.units
                units.land.kills = GetBlueprintStat(brain, "Enemies_Killed", catLand)
                units.land.built = GetBlueprintStat(brain, "Units_History", catLand)
                units.land.lost = GetBlueprintStat(brain, "Units_Killed", catLand)

                units.air.kills = GetBlueprintStat(brain, "Enemies_Killed", catAir)
                units.air.built = GetBlueprintStat(brain, "Units_History", catAir)
                units.air.lost = GetBlueprintStat(brain, "Units_Killed", catAir)

                units.naval.kills = GetBlueprintStat(brain, "Enemies_Killed", catNaval)
                units.naval.built = GetBlueprintStat(brain, "Units_History", catNaval)
                units.naval.lost = GetBlueprintStat(brain, "Units_Killed", catNaval)

                units.cdr.kills = GetBlueprintStat(brain, "Enemies_Killed", catCommand)
                units.cdr.built = GetBlueprintStat(brain, "Units_History", catCommand)
                units.cdr.lost = GetBlueprintStat(brain, "Units_Killed", catCommand)

                units.experimental.kills = GetBlueprintStat(brain, "Enemies_Killed", catExperimental)
                units.experimental.built = GetBlueprintStat(brain, "Units_History", catExperimental)
                units.experimental.lost = GetBlueprintStat(brain, "Units_Killed", catExperimental)

                units.structures.kills = GetBlueprintStat(brain, "Enemies_Killed", catStructure)
                units.structures.built = GetBlueprintStat(brain, "Units_History", catStructure)
                units.structures.lost = GetBlueprintStat(brain, "Units_Killed", catStructure)

                local res = entry.resources
                res.massin.total = mass_total
                res.massin.rate = GetArmyStat(brain, "Economy_Income_Mass", 0.0).Value
                res.massout.total = massSpent
                res.massout.rate = mass_used
                res.massover = mass_total_waste
                res.energyin.total = energy_total
                res.energyin.rate = GetArmyStat(brain, "Economy_Income_Energy", 0.0).Value
                res.energyout.total = energySpent
                res.energyout.rate = energy_used
                res.energyover = energy_total_waste

                WaitTicks(braindelay)
            end
        end
    end

    -- Eliminates 5.1s table.deepcopy + ~152 table allocs/cycle, guards nil defeated brains, and fixes scalar lastA bug.
    function SyncCurrentScores(Brains, ArmyScore, ScoreInterval)
        local braincount = table.getn(Brains)
        for idx, _ in ArmyScore do
            if idx > braincount then
                braincount = idx
            end
        end
        local WaitTicks = coroutine.yield
        local lastValid = {}

        for index = 1, braincount do
            if ArmyScore[index] then
                lastValid[index] = CreateEmptyScoreTable()
            end
        end

        while true do
            WaitTicks(ScoreInterval)

            local syncScore = Sync.Score
            for index = 1, braincount do
                local brain = Brains[index]
                local score = ArmyScore[index]
                if score and (not brain or brain.Nickname ~= 'civilian') then
                    local snap = lastValid[index]
                    if score.resources.massin.total > 0 then
                        CopyScoreInPlace(snap, score)
                    end
                    syncScore[index] = snap
                end
            end

            Sync.FullScoreSync = true
        end
    end

    -- Store original brain class
    QCEAIBrain = AIBrain
    AIBrain = Class(QCEAIBrain) {

        -- Initialize HQ Factory tracking when brain is created
        OnCreateAI = function(self, planName)
            QCEAIBrain.OnCreateAI(self, planName)
            self:InitializeHQFactoryTracking()
        end,

        -- Also initialize on OnCreateHuman for human players
        OnCreateHuman = function(self, planName)
            if QCEAIBrain.OnCreateHuman then
                QCEAIBrain.OnCreateHuman(self, planName)
            end
            self:InitializeHQFactoryTracking()
        end,

        -- Throttle EnemyUnitDetected and gate VO forks on focus army to prevent thread/LOG storms.
        EnemyUnitDetected = function(self, sound, position)
            if GetFocusArmy() == self.ArmyIndex and self.VOTable and not self.VOTable['EnemyUnitDetected'] then
                self.VOTable['EnemyUnitDetected'] = ForkThread(self.PlayVOSound, self, sound, 'EnemyUnitDetected', Marker('alertred', position))
            end
        end,

        UnitUnderAttack = function(self, sound, position)
            if GetFocusArmy() == self.ArmyIndex and self.VOTable and not self.VOTable['UnitUnderAttack'] then
                self.VOTable['UnitUnderAttack'] = ForkThread(self.PlayVOSound, self, sound, 'UnitUnderAttack', Marker('alertred', position))
            end
        end,

        AllyUnitUnderAttack = function(self, sound, position)
            if GetFocusArmy() == self.ArmyIndex and self.VOTable and not self.VOTable['UnitUnderAttack'] then
                self.VOTable['UnitUnderAttack'] = ForkThread(self.PlayVOSound, self, sound, 'UnitUnderAttack', Marker('alertyellow', position))
            end
        end,

        -- Initialize HQ Factory tracking system
        InitializeHQFactoryTracking = function(self)
            self.HQFactoryCounts = {
                LAND = { TECH2 = 0, TECH3 = 0 },
                AIR = { TECH2 = 0, TECH3 = 0 },
                NAVAL = { TECH2 = 0, TECH3 = 0 },
            }

            local army = self:GetArmyIndex()
            QCE_AddBuildRestriction(army,
                (QCE_CAT.TECH3 + QCE_CAT.TECH2) * QCE_CAT.SUPPORTFACTORY)
            QCE_AddBuildRestriction(army,
                QCE_CAT.TECH3 * QCE_CAT.FACTORY * QCE_CAT.STRUCTURE * QCE_CAT.RESEARCH)
        end,

        -- Add HQ factory (called when HQ factory finishes building)
        AddHQFactory = function(self, layer, tech)
            if not self.HQFactoryCounts then
                self:InitializeHQFactoryTracking()
            end

            if self.HQFactoryCounts[layer] and self.HQFactoryCounts[layer][tech] ~= nil then
                self.HQFactoryCounts[layer][tech] = self.HQFactoryCounts[layer][tech] + 1

                if tech == "TECH3" then
                    self.HQFactoryCounts[layer]["TECH2"] = self.HQFactoryCounts[layer]["TECH2"] + 1
                end

                self:UnlockHQCapabilities(layer, tech)
            else
                LOG("*QUIET* ERROR: Failed to add HQ Factory " .. layer .. " " .. tech ..
                    " for player " .. self:GetArmyIndex() .. " - tracking not initialized properly")
            end
        end,

        -- Remove HQ factory (called when HQ factory is destroyed or reclaimed)
        RemoveHQFactory = function(self, layer, tech)
            if not self.HQFactoryCounts then
                return
            end

            if self.HQFactoryCounts[layer] and self.HQFactoryCounts[layer][tech] ~= nil then
                if self.HQFactoryCounts[layer][tech] > 0 then
                    self.HQFactoryCounts[layer][tech] = self.HQFactoryCounts[layer][tech] - 1
                end

                if tech == "TECH3" and self.HQFactoryCounts[layer]["TECH2"] > 0 then
                    self.HQFactoryCounts[layer]["TECH2"] = self.HQFactoryCounts[layer]["TECH2"] - 1
                end

                if self.HQFactoryCounts[layer][tech] == 0 then
                    self:ApplyHQLossRestrictions(layer, tech)
                end

                if tech == "TECH3" and self.HQFactoryCounts[layer]["TECH2"] == 0 then
                    self:ApplyHQLossRestrictions(layer, "TECH2")
                end
            end
        end,

        -- Unlock capabilities when HQ is built
        UnlockHQCapabilities = function(self, layer, tech)
            local army = self:GetArmyIndex()

            if tech == "TECH2" then
                QCE_RemoveBuildRestriction(army,
                    QCE_CAT[layer] * QCE_CAT.TECH2 * QCE_CAT.SUPPORTFACTORY)
                QCE_RemoveBuildRestriction(army,
                    QCE_CAT[layer] * QCE_CAT.TECH3 * QCE_CAT.FACTORY * QCE_CAT.STRUCTURE * QCE_CAT.RESEARCH)
                QCE_RemoveBuildRestriction(army,
                    QCE_CAT.BUILTBYTIER2FACTORY * QCE_CAT[layer] * (QCE_CAT.MOBILE - QCE_CAT.ENGINEER) * QCE_CAT.TECH2)
            end

            if tech == "TECH3" then
                QCE_RemoveBuildRestriction(army,
                    QCE_CAT[layer] * QCE_CAT.TECH3 * QCE_CAT.SUPPORTFACTORY)
                QCE_RemoveBuildRestriction(army,
                    QCE_CAT.BUILTBYTIER3FACTORY * QCE_CAT[layer] * (QCE_CAT.MOBILE - QCE_CAT.ENGINEER) * QCE_CAT.TECH3)
                QCE_RemoveBuildRestriction(army,
                    QCE_CAT[layer] * QCE_CAT.TECH2 * QCE_CAT.SUPPORTFACTORY)
                QCE_RemoveBuildRestriction(army,
                    QCE_CAT.BUILTBYTIER2FACTORY * QCE_CAT[layer] * (QCE_CAT.MOBILE - QCE_CAT.ENGINEER) * QCE_CAT.TECH2)
            end
        end,

        -- Apply restrictions when HQ is lost
        ApplyHQLossRestrictions = function(self, layer, tech)
            local army = self:GetArmyIndex()

            if tech == "TECH2" then
                QCE_AddBuildRestriction(army,
                    QCE_CAT[layer] * QCE_CAT.TECH2 * QCE_CAT.SUPPORTFACTORY)
                QCE_AddBuildRestriction(army,
                    QCE_CAT[layer] * QCE_CAT.TECH3 * QCE_CAT.FACTORY * QCE_CAT.STRUCTURE * QCE_CAT.RESEARCH)
                QCE_AddBuildRestriction(army,
                    QCE_CAT.BUILTBYTIER2FACTORY * QCE_CAT[layer] * (QCE_CAT.MOBILE - QCE_CAT.ENGINEER) * QCE_CAT.TECH2)
                QCE_AddBuildRestriction(army,
                    QCE_CAT[layer] * QCE_CAT.TECH3 * QCE_CAT.SUPPORTFACTORY)
            end

            if tech == "TECH3" then
                QCE_AddBuildRestriction(army,
                    QCE_CAT[layer] * QCE_CAT.TECH3 * QCE_CAT.SUPPORTFACTORY)
                QCE_AddBuildRestriction(army,
                    QCE_CAT.BUILTBYTIER3FACTORY * QCE_CAT[layer] * (QCE_CAT.MOBILE - QCE_CAT.ENGINEER) * QCE_CAT.TECH3)
            end
        end,

        HasHQFactory = function(self, layer, tech)
            if not self.HQFactoryCounts then
                return false
            end
            return self.HQFactoryCounts[layer] and self.HQFactoryCounts[layer][tech] > 0 or false
        end,

        GetHQFactoryCount = function(self, layer, tech)
            if not self.HQFactoryCounts then
                return 0
            end
            return self.HQFactoryCounts[layer] and self.HQFactoryCounts[layer][tech] or 0
        end,

        ReEvaluateHQSupportFactoryRestrictions = function(self)
            if not self.HQFactoryCounts then
                self:InitializeHQFactoryTracking()
                return
            end

            local army = self:GetArmyIndex()

            QCE_AddBuildRestriction(army,
                (QCE_CAT.TECH3 + QCE_CAT.TECH2) * QCE_CAT.SUPPORTFACTORY)
            QCE_AddBuildRestriction(army,
                QCE_CAT.TECH3 * QCE_CAT.FACTORY * QCE_CAT.STRUCTURE * QCE_CAT.RESEARCH)

            for _, layer in QCE_HQ_LAYERS do
                for _, tech in QCE_HQ_TECHS do
                    if self.HQFactoryCounts[layer][tech] > 0 then
                        self:UnlockHQCapabilities(layer, tech)
                    end
                end
            end
        end,
    }
end
