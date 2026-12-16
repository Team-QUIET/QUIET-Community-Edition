-- WARN('['..string.gsub(debug.getinfo(1).source, ".*\\(.*.lua)", "%1")..', line:'..debug.getinfo(1).currentline..'] * QUIET Hook for Unit.lua' )
-- This warning allows us to see exactly where our Hook Line starts so we can debug the exact line thats causing an error easier

do
local QCE_ALLBPS = __blueprints
local QCE_CAT_COMMAND = categories.COMMAND
local QCE_CAT_PROJECTILE = categories.PROJECTILE
local QCE_CAT_STRUCTURE = categories.STRUCTURE
local QCE_CAT_ALLUNITS = categories.ALLUNITS
local QCE_TECH_STRINGS = { [2] = 'TECH2', [3] = 'TECH3' }
local QCE_INTEL_TYPES = {
    'Radar', 'Sonar', 'Omni', 'RadarStealthField', 'SonarStealthField',
    'CloakField', 'Jammer', 'Cloak', 'Spoof', 'RadarStealth', 'SonarStealth',
}
local QCE_ParsedCategoryCache = {}

local function GetParsedCategory(str)
    local cat = QCE_ParsedCategoryCache[str]
    if cat == nil then
        cat = LOUDPARSE(str) or false
        QCE_ParsedCategoryCache[str] = cat
    end
    return cat
end

local function ShouldWatchIntel(self, consumption)
    if not self.Dead and consumption > 0 then
        local IsIntelEnabled = EntityMethods.IsIntelEnabled
        for _, v in QCE_INTEL_TYPES do
            if IsIntelEnabled(self, v) then
                return true
            end
        end
    end
    return false
end

-- Fallback helper if a unit blueprint lacks pre-computed QCEHQFactoryType/CategoriesHash
local function GetHQFactoryInfo(cats)
    if not cats then
        return false, nil, nil
    end

    local hasFactory = false
    local hasStructure = false
    local hasBuiltByT1 = false
    local hasBuiltByT2 = false
    local hasResearch = false
    local hasTech2 = false
    local hasTech3 = false
    local hasLand = false
    local hasAir = false
    local hasNaval = false

    for _, category in cats do
        if category == 'FACTORY' then
            hasFactory = true
        elseif category == 'STRUCTURE' then
            hasStructure = true
        elseif category == 'BUILTBYTIER1FACTORY' then
            hasBuiltByT1 = true
        elseif category == 'BUILTBYTIER2FACTORY' then
            hasBuiltByT2 = true
        elseif category == 'RESEARCH' then
            hasResearch = true
        elseif category == 'TECH2' then
            hasTech2 = true
        elseif category == 'TECH3' then
            hasTech3 = true
        elseif category == 'LAND' then
            hasLand = true
        elseif category == 'AIR' then
            hasAir = true
        elseif category == 'NAVAL' then
            hasNaval = true
        end
    end

    local isT2HQ = hasFactory and hasStructure and hasBuiltByT1 and hasResearch and hasTech2
    local isT3HQ = hasFactory and hasStructure and hasBuiltByT2 and hasResearch and hasTech3
    if not (isT2HQ or isT3HQ) then
        return false, nil, nil
    end

    local factoryType = (hasLand and 'LAND') or (hasAir and 'AIR') or (hasNaval and 'NAVAL') or nil
    local techLevel = (hasTech2 and 2) or (hasTech3 and 3) or nil
    return true, factoryType, techLevel
end

local function RemoveHQFactoryTracking(self)
    if self.IsHQFactory and self.HQFactoryType and self.HQTechLevel then
        local techStr = QCE_TECH_STRINGS[self.HQTechLevel] or ('TECH' .. self.HQTechLevel)
        local factoryType = self.HQFactoryType
        self.IsHQFactory = false
        local brain = GetAIBrain(self)
        if brain and brain.RemoveHQFactory then
            brain:RemoveHQFactory(factoryType, techStr)
        end
    end
end

QCEUnit = Unit
Unit = ClassUnit(QCEUnit) {

    DisableRestrictedWeapons = function(self)
        if not (ScenarioInfo.Options and ScenarioInfo.Options.RestrictedCategories) then
            return
        end

        local noNukes = Game.NukesRestricted()
        local noTacMsl = Game.TacticalMissilesRestricted()
        if not noNukes and not noTacMsl then
            return
        end

        for i = 1, GetWeaponCount(self) do
            local wep = self:GetWeapon(i)
            local bp = wep.bp
            if bp.CountedProjectile then
                if noNukes and bp.NukeWeapon then
                    wep:SetWeaponEnabled(false)
                    self:RemoveCommandCap('RULEUCC_Nuke')
                    self:RemoveCommandCap('RULEUCC_SiloBuildNuke')
                elseif noTacMsl then
                    wep:SetWeaponEnabled(false)
                    self:RemoveCommandCap('RULEUCC_Tactical')
                    self:RemoveCommandCap('RULEUCC_SiloBuildTactical')
                end
            end
        end
    end,

    -- Prevents duplicate forever-threads from OnCreate's missing `break` and exits immediately when no enemy Humans exist.
    WatchIntelFromOthers = function(self, bp, mybrain)
        if self._qceWatchingIntel then
            return
        end
        self._qceWatchingIntel = true

        local enemy_index = {}
        local enemy_count = 0
        local myArmy = mybrain.ArmyIndex

        for _, brain in ArmyBrains do
            if brain and brain.BrainType == 'Human' and IsEnemy(brain.ArmyIndex, myArmy) then
                enemy_count = enemy_count + 1
                enemy_index[enemy_count] = brain.ArmyIndex
            end
        end

        if enemy_count == 0 then
            return
        end

        local GetBlip = UnitMethods.GetBlip
        local IsSeenEver = moho.blip_methods.IsSeenEver
        local audioCue = bp.Audio and bp.Audio['EnemyUnitDetectedUEF']

        while not self.Dead do
            for i = 1, enemy_count do
                local index = enemy_index[i]
                local blip = GetBlip(self, index)

                if blip ~= nil then
                    if IsSeenEver(blip, index) and self.SeenEver[index] == false and self.SeenEverDelay[index] == 0 then
                        local enemyBrain = GetArmyBrain(index)
                        if enemyBrain then
                            enemyBrain:EnemyUnitDetected(audioCue, self:GetPosition())
                        end
                        self.SeenEverDelay[index] = 30
                        self.SeenEver[index] = true
                    end
                else
                    self.SeenEver[index] = false
                end

                local delay = self.SeenEverDelay[index]
                if delay and delay > 0 then
                    delay = delay - 6.0
                    self.SeenEverDelay[index] = delay > 0 and delay or 0
                else
                    self.SeenEverDelay[index] = 0
                end

                WaitTicks(6)
                if self.Dead then
                    return
                end
            end

            WaitTicks(61)
        end
    end,

    -- OnRebuildBonusIsIllegal is already a commented-out no-op in base Unit.lua; avoid forking per-structure watcher threads.
    CheckFractionComplete = function(self, unitBeingBuilt, threadCount) end,
    CheckRebuildBonus = function(self, builder) end,

    DoTakeDamage = function(self, instigator, amount, vector, damageType)
        local preAdjHealth = GetHealth(self)
        AdjustHealth(self, instigator, -amount)

        if GetHealth(self) < 1 then
            if damageType == 'Reclaimed' then
                self:Destroy()
            else
                local excessDamageRatio = 0.0
                local excess = preAdjHealth - amount
                local maxHealth = GetMaxHealth(self)

                if excess < 0 and maxHealth > 0 then
                    excessDamageRatio = -excess / maxHealth
                end
                Kill(self, instigator, damageType, excessDamageRatio)
            end
            return
        end

        if not self.Dead then
            local bp = self.BlueprintID and QCE_ALLBPS[self.BlueprintID]
            local catsHash = bp and bp.CategoriesHash
            local isCmd
            if catsHash then
                isCmd = catsHash.COMMAND
            else
                isCmd = LOUDENTITY(QCE_CAT_COMMAND, self)
            end
            if isCmd then
                GetAIBrain(self):OnPlayCommanderUnderAttackVO()
            end
        end
    end,

    OnCollisionCheck = function(self, other, firingWeapon)
        if self.DisallowCollisions then
            return false
        end

        -- For rail guns from 4DC (credit Resin_Smoker)
        if other.LastImpact and other.LastImpact == self.EntityID then
            return false
        end

        local isProjectile = LOUDENTITY(QCE_CAT_PROJECTILE, other)
        if isProjectile then
            local army1 = self.Army or GetArmy(self)
            local army2 = other.Army or GetArmy(other)
            if army1 == army2 or IsAllied(army1, army2) then
                if not other.DamageData.CollideFriendly then
                    return false
                end
            end
        end

        local otherBp = other.BlueprintID and QCE_ALLBPS[other.BlueprintID]
        local otherDnc = otherBp and otherBp.DoNotCollideList
        if otherDnc then
            for _, v in otherDnc do
                local cat = GetParsedCategory(v)
                if cat and LOUDENTITY(cat, self) then
                    return false
                end
            end
        end

        local selfBp = self.BlueprintID and QCE_ALLBPS[self.BlueprintID]
        local selfDnc = selfBp and selfBp.DoNotCollideList
        if selfDnc then
            for _, v in selfDnc do
                local cat = GetParsedCategory(v)
                if cat and LOUDENTITY(cat, other) then
                    return false
                end
            end
        end

        if not self.Dead and self.EXPhaseEnabled and isProjectile then
            if Random(1, 100) <= self.EXPhaseShieldPercentage then
                return false
            end
        end

        if other.DamageData and other.DamageData.DamageType == 'Railgun' then
            other.LastImpact = self.EntityID
        end

        return true
    end,

    OnCollisionCheckWeapon = function(self, firingWeapon)
        if self.DisallowCollisions then
            return false
        end

        local bp = firingWeapon.bp
        if not bp.CollideFriendly then
            local army1 = self.Army or GetArmy(self)
            local army2 = firingWeapon.unit.Army or GetArmy(firingWeapon.unit)
            if army1 == army2 or IsAllied(army1, army2) then
                return false
            end
        end

        local DNCList = bp.DoNotCollideList
        if DNCList then
            for _, v in DNCList do
                local cat = GetParsedCategory(v)
                if cat and LOUDENTITY(cat, self) then
                    return false
                end
            end
        end

        return true
    end,

    EnableUnitIntel = function(self, intel)
        if not self.Dead then
            local EnableIntel = EntityMethods.EnableIntel
            local CacheLayer = self.CacheLayer

            if CacheLayer == 'Seabed' or CacheLayer == 'Sub' or CacheLayer == 'Water' then
                EnableIntel(self, 'WaterVision')
                if CacheLayer == 'Seabed' then
                    self:DisableIntel('Vision')
                end
            end

            if self.IntelDisables then
                if intel then
                    if self.IntelDisables[intel] == 1 then
                        EnableIntel(self, intel)
                        self.IntelDisables[intel] = 0
                        self:OnIntelEnabled(intel)
                    end
                else
                    for k, v in self.IntelDisables do
                        if v == 1 then
                            EnableIntel(self, k)
                            if self:IsIntelEnabled(k) then
                                self.IntelDisables[k] = 0
                                self:OnIntelEnabled(k)
                            end
                        end
                    end
                end
            end

            local bp = self.BlueprintID and QCE_ALLBPS[self.BlueprintID]
            if bp and not bp.Intel.FreeIntel then
                local bpMaint = bp.Economy and bp.Economy.MaintenanceConsumptionPerSecondEnergy or 0
                if bpMaint > 0 or self:GetConsumptionPerSecondEnergy() > 0 then
                    if self.IntelThread then
                        KillThread(self.IntelThread)
                        self.IntelThread = nil
                    end
                    self.IntelThread = self:ForkThread(self.IntelWatchThread)
                end
            end
        end
    end,

    IntelWatchThread = function(self)
        local aiBrain = GetAIBrain(self)
        local bp = QCE_ALLBPS[self.BlueprintID]
        local GetEconomyStored = moho.aibrain_methods.GetEconomyStored
        local GetScriptBit = UnitMethods.GetScriptBit
        local TestToggleCaps = UnitMethods.TestToggleCaps

        WaitTicks(2)
        if self.Dead then
            self.IntelThread = nil
            return
        end

        local bpVal = self:GetConsumptionPerSecondEnergy()
        local recharge = 1 + ((bp.Intel.ReactivateTime or 20) * 10)

        while ShouldWatchIntel(self, bpVal) and not self.Dead do
            WaitTicks(21)

            if not self.Dead and GetEconomyStored(aiBrain, 'ENERGY') < bpVal then
                local a, b, c

                if TestToggleCaps(self, 'RULEUTC_StealthToggle') and not GetScriptBit(self, 'RULEUTC_StealthToggle') then
                    a = true
                    self:SetScriptBit('RULEUTC_StealthToggle', true)
                end

                if TestToggleCaps(self, 'RULEUTC_CloakToggle') and not GetScriptBit(self, 'RULEUTC_CloakToggle') then
                    b = true
                    self:SetScriptBit('RULEUTC_CloakToggle', true)
                end

                if TestToggleCaps(self, 'RULEUTC_IntelToggle') and not GetScriptBit(self, 'RULEUTC_IntelToggle') then
                    c = true
                    self:SetScriptBit('RULEUTC_IntelToggle', true)
                end

                while GetEconomyStored(aiBrain, 'ENERGY') < bpVal and not self.Dead do
                    WaitTicks(recharge + 1)
                end

                if not self.Dead then
                    if a then
                        self:SetScriptBit('RULEUTC_StealthToggle', false)
                    end
                    if b then
                        self:SetScriptBit('RULEUTC_CloakToggle', false)
                    end
                    if c then
                        self:SetScriptBit('RULEUTC_IntelToggle', false)
                    end
                end
            end

            if not self.Dead then
                bpVal = self:GetConsumptionPerSecondEnergy()
            end
        end
        self.IntelThread = nil
    end,

    -- Exits immediately before WaitTicks(61) for the 99% of units without cloaking or a cloak field.
    -- Renews InCloakFieldWatchThread via timestamp instead of KillThread + ForkThread leaking into unit.Trash every 79 ticks.
    CloakEffectControlThread = function(self, blueprint)
        local bp = blueprint or QCE_ALLBPS[self.BlueprintID]
        local bpIntel = bp and bp.Intel
        if not bpIntel or bpIntel.CustomCloak then
            return
        end

        local cloakFieldRadius = bpIntel.CloakFieldRadius or 0
        if cloakFieldRadius <= 0 and bpIntel.Cloak ~= true then
            return
        end

        WaitTicks(61)
        if self.Dead then
            return
        end

        local brain = GetAIBrain(self)
        local GetUnitsAroundPoint = moho.aibrain_methods.GetUnitsAroundPoint
        local IsIntelEnabled = EntityMethods.IsIntelEnabled
        local isStructure = LOUDENTITY(QCE_CAT_STRUCTURE, self)
        local flushpass = 0
        local cloakrange = cloakFieldRadius - 3

        while not self.Dead and (cloakFieldRadius > 0 or bpIntel.Cloak == true) do
            self:UpdateCloakEffect(bp)

            if cloakFieldRadius > 3 and IsIntelEnabled(self, 'CloakField') then
                local position = self:GetPosition()
                if isStructure and flushpass > 3 then
                    FlushIntelInRect(position[1] - cloakrange, position[3] - cloakrange, position[1] + cloakrange, position[3] + cloakrange)
                    flushpass = 0
                else
                    flushpass = flushpass + 1
                end

                local UnitsInRange = GetUnitsAroundPoint(brain, QCE_CAT_ALLUNITS, position, cloakrange, 'Ally')
                if UnitsInRange then
                    local expireTick = GetGameTick() + 80
                    for _, unit in UnitsInRange do
                        if not unit.Dead then
                            unit.InCloakField = true
                            unit.QCECloakFieldExpireTick = expireTick
                            if not unit.InCloakFieldThread then
                                unit.InCloakFieldThread = ForkThread(unit.InCloakFieldWatchThread, unit, QCE_ALLBPS[unit.BlueprintID])
                            end
                        end
                    end
                end
            end

            WaitTicks(79)
        end
    end,

    -- Fixed self-kill bug (base code killed itself before calling UpdateCloakEffect) and uses timestamp renewal.
    InCloakFieldWatchThread = function(self, bp)
        self:UpdateCloakEffect(bp)

        while not self.Dead do
            local wait = (self.QCECloakFieldExpireTick or 0) - GetGameTick()
            if wait >= 1 then
                WaitTicks(math.floor(wait))
            else
                break
            end
        end

        self.InCloakField = false
        self.InCloakFieldThread = nil
        if not self.Dead then
            self:UpdateCloakEffect(bp)
        end
    end,

    DeathThread = function(self, overkillRatio, instigator)
        if self.DeathAnimManip then
            WaitFor(self.DeathAnimManip)
        end

        self.PlayUnitSound(self, 'Destroyed')
        WaitTicks(2)

        if self.DamageEffectsBag then
            self:DestroyAllDamageEffects()
        end

        if Sync.SimData.SimSpeed > -1 then
            if self.PlayDestructionEffects then
                self:CreateDestructionEffects(overkillRatio)
            end

            if self.ShowUnitDestructionDebris and overkillRatio then
                self:CreateUnitDestructionDebris(true, true, false)
            end
        end

        self:CreateWreckage(overkillRatio)

        WaitTicks((self.DeathThreadDestructionWaitTime or 0.1) * 10)
        self:Destroy()
    end,

    -- Called by the weapon class, these are expensive!
    OnGotTarget = function(self, Weapon) end,

    -- Called by the weapon class, these are expensive!
    OnLostTarget = function(self, Weapon) end,

    -- Hook OnStartBuild to detect when an HQ factory is upgrading
    OnStartBuild = function(self, unitBeingBuilt, order)
        if order == 'Upgrade' and self.IsHQFactory and self.HQFactoryType and self.HQTechLevel then
            unitBeingBuilt.UpgradedFromHQ = self
        end
        return QCEUnit.OnStartBuild(self, unitBeingBuilt, order)
    end,

    -- Hook OnStopBeingBuilt to track HQ factory completion
    OnStopBeingBuilt = function(self, builder, layer)
        local bp = (self.BlueprintID and QCE_ALLBPS[self.BlueprintID]) or GetBlueprint(self)
        local factoryType = bp and bp.QCEHQFactoryType
        local techLevel = bp and bp.QCEHQTechLevel

        if factoryType == nil and bp and not bp.CategoriesHash and bp.Categories then
            local isHQ
            isHQ, factoryType, techLevel = GetHQFactoryInfo(bp.Categories)
            if not isHQ then
                factoryType = nil
                techLevel = nil
            end
        end

        if factoryType and techLevel then
            local brain = GetAIBrain(self)
            if brain then
                self.IsHQFactory = true
                self.HQFactoryType = factoryType
                self.HQTechLevel = techLevel

                local oldHQ = self.UpgradedFromHQ
                if oldHQ and oldHQ.IsHQFactory then
                    if brain.RemoveHQFactory then
                        local oldTechStr = QCE_TECH_STRINGS[oldHQ.HQTechLevel] or ('TECH' .. oldHQ.HQTechLevel)
                        brain:RemoveHQFactory(oldHQ.HQFactoryType, oldTechStr)
                    end
                    oldHQ.IsHQFactory = false
                    self.UpgradedFromHQ = nil
                end

                if brain.AddHQFactory then
                    brain:AddHQFactory(factoryType, QCE_TECH_STRINGS[techLevel] or ('TECH' .. techLevel))
                else
                    LOG("*QUIET* ERROR: brain.AddHQFactory method not found!")
                end
            end
        end

        return QCEUnit.OnStopBeingBuilt(self, builder, layer)
    end,

    -- Hook OnKilled to track HQ factory destruction
    OnKilled = function(self, instigator, type, overkillRatio)
        RemoveHQFactoryTracking(self)
        return QCEUnit.OnKilled(self, instigator, type, overkillRatio)
    end,

    -- Hook OnDestroy to clear Sim UnitData leak and raw cloak watch thread
    OnDestroy = function(self)
        if self.InCloakFieldThread then
            local t = self.InCloakFieldThread
            self.InCloakFieldThread = nil
            KillThread(t)
        end
        local id = self.EntityID
        QCEUnit.OnDestroy(self)
        if id and UnitData then
            UnitData[id] = nil
        end
    end,

    -- Hook OnReclaimed to track HQ factory reclamation (same as destruction for restrictions)
    OnReclaimed = function(self, entity)
        RemoveHQFactoryTracking(self)
        if QCEUnit.OnReclaimed then
            return QCEUnit.OnReclaimed(self, entity)
        end
    end,

    -- Hook OnCaptured to handle HQ factory capture (transfer ownership)
    OnCaptured = function(self, captor)
        RemoveHQFactoryTracking(self)
        if QCEUnit.OnCaptured then
            return QCEUnit.OnCaptured(self, captor)
        end
    end,

    -- Hook OnGiven to handle HQ factory being given to another player
    OnGiven = function(self, newUnit)
        RemoveHQFactoryTracking(self)
        if QCEUnit.OnGiven then
            return QCEUnit.OnGiven(self, newUnit)
        end
    end,
}
end
