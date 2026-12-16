-- QCE optimization hook for /lua/defaultunits.lua
-- 1. Preserves QCE's disabled AirUnit.OnHealthChanged damage debuffs.
-- 2. Eliminates 3-minute MobileUnit.OnKilled IMAP threat-decay coroutine storms for non-LOUD (Human/M28/civilian) enemy brains
--    and patches in-file MobileUnit subclasses (class.lua flattened methods before hooks run).
-- 3. Removes duplicate CreateReclaimEffects fork in MobileUnit.OnStartReclaim.
-- 4. Removes duplicate Unit.OnKilled callbacks/veterancy/sounds on AirUnit crash path and skips LOUD airpad/transport-pool
--    hooks for M28AI brains (with hoisted callbacks for LOUD AI).
-- 5. Skips LOUD MassFabThread 4.1s polling loop on M28AI brains.
-- 6. Hoists GetTarmacType and fixes multi-decal leak in StructureUnit.CreateTarmac; removes LOUDCOPY in FactoryUnit.CalculateRollOffPoint.
do
    local QCE_ALLBPS = __blueprints
    local QCE_CAT_EXPERIMENTAL = categories.EXPERIMENTAL
    local QCE_GetTarmacType = import('/lua/tarmacs.lua').GetTarmacType
    local QCE_FACTION_TABLE = { e = 1, a = 2, r = 3, s = 4 }
    local QCE_AssignThreatAtPosition = moho.aibrain_methods.AssignThreatAtPosition

    local function QCE_DelayThreat(brain, position, threatamount, threattype)
        local fastamount = threatamount * 0.02
        QCE_AssignThreatAtPosition(brain, position, -threatamount, 0.05, threattype)
        WaitTicks(291)
        for _ = 1, 50 do
            QCE_AssignThreatAtPosition(brain, position, fastamount, 1, threattype)
            WaitTicks(31)
        end
    end

    local function QCE_MobileUnitOnKilled(self, instigator, type, overkillRatio)
        local bp = QCE_ALLBPS[self.BlueprintID].Defense
        local airThreat = bp.AirThreatLevel or 0
        local subThreat = bp.SubThreatLevel or 0

        if airThreat > 0 or subThreat > 0 then
            local myBrain = GetAIBrain(self)
            local armyIndex = myBrain and myBrain.ArmyIndex
            if armyIndex then
                local position = nil
                for _, brain in ArmyBrains do
                    -- IMAP threat decay is only consumed by LOUD AI brains; skip Human, civilian, and M28AI brains.
                    if brain and brain.BrainType == 'AI' and brain.Nickname ~= 'civilian' and not brain.M28AI and IsEnemy(armyIndex, brain.ArmyIndex) then
                        if not position then
                            position = self:GetPosition()
                        end
                        if airThreat > 0 then
                            ForkTo(QCE_DelayThreat, brain, position, airThreat, 'AntiAir')
                        end
                        if subThreat > 0 then
                            ForkTo(QCE_DelayThreat, brain, position, subThreat, 'AntiSub')
                        end
                    end
                end
            end
        end

        UnitOnKilled(self, instigator, type, overkillRatio)
    end

    local function QCE_MobileUnitOnStartReclaim(self, target)
        self:DoUnitCallbacks('OnStartReclaim', target)
        self:StartReclaimEffects(target)
        PlayUnitSound(self, 'StartReclaim')

        if IsUnit(target) and not target.BeingReclaimed then
            target.BeingReclaimed = true
            target:SetRegenRate(0)
        end
    end

    local function QCE_SubOrSeaOnKilled(self, instigator, type, overkillRatio)
        self:DestroyIdleEffects()

        if self.CacheLayer == 'Water' or self.CacheLayer == 'Seabed' or self.CacheLayer == 'Sub' then
            self.SinkExplosionThread = self:ForkThread(self.ExplosionThread)
            TrashAdd(self.Trash, self.SinkExplosionThread)

            self.SinkThread = self:ForkThread(self.SinkingThread)
            TrashAdd(self.Trash, self.SinkThread)
        end

        QCE_MobileUnitOnKilled(self, instigator, type, overkillRatio)
    end

    local function QCE_ProcessDamagedAirUnit(self, newHP, oldHP)
        if not self.InRefit then
            if (newHP < oldHP and newHP < 0.5) and not self.EventCallbacks['OnTransportDetach'] then
                ProcessAirUnits(self, GetAIBrain(self))
            end
        end
    end

    local function QCE_ProcessFuelOutAirUnit(self)
        if not self.InRefit then
            if not self.EventCallbacks['OnTransportDetach'] then
                ProcessAirUnits(self, GetAIBrain(self))
            end
        end
    end

    local function QCE_CreateTarmac(self, albedo, normal, glow, orientation, specTarmac, lifeTime)
        if self.CacheLayer ~= 'Land' then
            return
        end

        local orient, tarmac
        local bp = QCE_ALLBPS[self.BlueprintID].Display.Tarmacs

        if not specTarmac then
            if bp and bp[1] then
                tarmac = bp[Random(1, LOUDGETN(bp))]
            else
                return false
            end
        else
            tarmac = specTarmac
        end

        orient = orientation
        if not orientation then
            if tarmac.Orientations and tarmac.Orientations[1] then
                orient = tarmac.Orientations[Random(1, LOUDGETN(tarmac.Orientations))]
                orient = 0.01745 * orient
                tarmac.Orientations = nil
            else
                orient = 0
            end
        end

        if lifeTime then
            tarmac.LifeTime = lifeTime
        end
        tarmac.DeathLifetime = nil
        tarmac.RemoveWhenDead = nil

        local army = self.Army
        local fadeout = tarmac.FadeOut or 160
        local ttl = tarmac.Lifetime or 480
        local l = tarmac.Length
        local w = tarmac.Width

        local pos = GetPosition(self)
        local terrain = GetTerrainType(pos[1], pos[3])
        local terrainName = terrain and terrain.Name or nil

        local faction = QCE_FACTION_TABLE[LOUDSUB(self.BlueprintID, 2, 2)]
        local tarmacdec = QCE_GetTarmacType(faction, terrainName)

        local bag = self.TarmacBag
        local trash = self.Trash
        local function RecordDecal(hndl)
            if not hndl then
                return
            end
            if not bag then
                bag = { Decals = {}, CurrentBP = tarmac }
                self.TarmacBag = bag
            end
            LOUDINSERT(bag.Decals, hndl)
            TrashAdd(trash, hndl)
        end

        if albedo and tarmac.Albedo then
            local albedo2 = tarmac.Albedo2
            if albedo2 then
                albedo2 = albedo2 .. tarmacdec
            end
            RecordDecal(CreateDecal(pos, orient, tarmac.Albedo .. tarmacdec, albedo2 or '', 'Albedo', w, l, fadeout, ttl, army, 0))
        end

        if normal and tarmac.Normal then
            RecordDecal(CreateDecal(pos, orient, tarmac.Normal .. tarmacdec, '', 'Alpha Normals', w, l, fadeout, ttl, army, 0))
        end

        if glow and tarmac.Glow then
            RecordDecal(CreateDecal(pos, orient, tarmac.Glow .. tarmacdec, '', 'Glow', w, l, fadeout, ttl, army, 0))
        end
    end

    local function QCE_CalculateRollOffPoint(self)
        local bp = QCE_ALLBPS[self.BlueprintID].Physics.RollOffPoints
        local pos = self.CachePosition
        local px = pos[1]
        local py = pos[2]
        local pz = pos[3]

        if not bp then
            return 0, px, py, pz
        end

        local vectorObj = self:GetRallyPoint()
        local rx, rz = vectorObj[1], vectorObj[3]
        local bpKey = 1
        local lowest = nil

        for k, v in bp do
            local dx = rx - (v.X + px)
            local dz = rz - (v.Z + pz)
            local distSq = dx * dx + dz * dz
            if not lowest or distSq < lowest then
                bpKey = k
                lowest = distSq
            end
        end

        local bpP = bp[bpKey]
        local unitBeingBuilt = self.UnitBeingBuilt
        local unitBp = unitBeingBuilt and unitBeingBuilt.BlueprintID and QCE_ALLBPS[unitBeingBuilt.BlueprintID]
        local forcedSpin = unitBp and unitBp.Display and unitBp.Display.ForcedBuildSpin
        local spin = forcedSpin or bpP.UnitSpin

        return spin, bpP.X + px, bpP.Y + py, bpP.Z + pz
    end

    -- Patch MobileUnit and in-file subclasses whose methods were flattened by class.lua before hooks ran.
    MobileUnit.OnKilled = QCE_MobileUnitOnKilled
    MobileUnit.OnStartReclaim = QCE_MobileUnitOnStartReclaim

    local mobileSubclasses = {
        WalkingLandUnit,
        DirectionalWalkingLandUnit,
        ConstructionUnit,
    }
    for _, cls in mobileSubclasses do
        if cls then
            cls.OnKilled = QCE_MobileUnitOnKilled
            cls.OnStartReclaim = QCE_MobileUnitOnStartReclaim
        end
    end

    SubUnit.OnKilled = QCE_SubOrSeaOnKilled
    SubUnit.OnStartReclaim = QCE_MobileUnitOnStartReclaim
    SeaUnit.OnKilled = QCE_SubOrSeaOnKilled
    SeaUnit.OnStartReclaim = QCE_MobileUnitOnStartReclaim

    -- Patch StructureUnit and in-file subclasses for CreateTarmac decal leak fix.
    local structureClasses = {
        StructureUnit,
        FactoryUnit,
        QuantumGateUnit,
        AirStagingPlatformUnit,
        ConcreteStructureUnit,
        WallStructureUnit,
        EnergyCreationUnit,
        EnergyStorageUnit,
        FootprintDummyUnit,
        MassCollectionUnit,
        MassFabricationUnit,
        RadarUnit,
        RadarJammerUnit,
        SonarUnit,
        ShieldStructureUnit,
        TransportBeaconUnit,
        MineStructureUnit,
        NukeMineStructureUnit,
    }
    for _, cls in structureClasses do
        if cls then
            cls.CreateTarmac = QCE_CreateTarmac
        end
    end

    FactoryUnit.CalculateRollOffPoint = QCE_CalculateRollOffPoint
    if QuantumGateUnit then
        QuantumGateUnit.CalculateRollOffPoint = QCE_CalculateRollOffPoint
    end

    -- Skip LOUD MassFabThread polling for M28AI brains (preserves M28's MassFabricationUnit pause overrides).
    MassFabricationUnit.MassFabThread = function(unit)
        local aiBrain = GetAIBrain(unit)
        if aiBrain.BrainType == 'Human' or aiBrain.M28AI or EntityCategoryContains(QCE_CAT_EXPERIMENTAL, unit) then
            return
        end

        local massfabison = true
        local GetEconomyStoredRatio = moho.aibrain_methods.GetEconomyStoredRatio
        local GetEconomyTrend = moho.aibrain_methods.GetEconomyTrend

        WaitTicks(50)

        while not unit.Dead do
            local EnergyStoredRatio = GetEconomyStoredRatio(aiBrain, 'ENERGY') * 100
            local MassStoredRatio = GetEconomyStoredRatio(aiBrain, 'MASS') * 100
            local EnergyTrend = GetEconomyTrend(aiBrain, 'ENERGY') * 10

            if (MassStoredRatio > 95 or (EnergyStoredRatio < 25 and EnergyTrend < 700)) and massfabison then
                massfabison = false
                unit:OnProductionPaused()
            elseif (MassStoredRatio <= 95 and (EnergyStoredRatio > 50 and EnergyTrend > 350)) and not massfabison then
                massfabison = true
                unit:OnProductionUnpaused()
            end

            WaitTicks(41)
        end
    end

    QCEAirUnit = AirUnit
    AirUnit = ClassUnit(QCEAirUnit) {
        OnCreate = function(self)
            UnitOnCreate(self)
            self:AddPingPong()

            self.EventCallbacks.OnStartRefueling = {}
            self.EventCallbacks.OnRunOutOfFuel = {}
            self.EventCallbacks.OnGotFuel = {}

            self.HasFuel = true
            self.RefitThread = nil

            local aiBrain = GetAIBrain(self)
            if aiBrain.BrainType == 'AI' and aiBrain.Nickname ~= 'civilian' and not aiBrain.M28AI then
                if EntityCategoryContains(AIRUNITS, self) then
                    if not EntityCategoryContains(TRANSPORTS, self) then
                        self:AddUnitCallback(QCE_ProcessDamagedAirUnit, 'OnHealthChanged')
                        self:AddUnitCallback(QCE_ProcessFuelOutAirUnit, 'OnRunOutOfFuel')
                    else
                        self:ForkThread(AssignTransportToPool, aiBrain)
                    end
                end
            end
        end,

        OnStartReclaim = QCE_MobileUnitOnStartReclaim,

        -- Removes duplicate OnKilledUnit / DoUnitCallbacks / PlayUnitSound / DisableShield / DisableUnitIntel calls
        -- (all already performed by UnitOnKilled via QCE_MobileUnitOnKilled).
        OnKilled = function(self, instigator, deathtype, overkillRatio)
            if self.CacheLayer == 'Air' and (Random() > 0.65 or EntityCategoryContains(QCE_CAT_EXPERIMENTAL, self)) then
                self.CreateUnitAirDestructionEffects(self, 1.0)
                self.OverKillRatio = overkillRatio
                self.Impact = true
                QCE_MobileUnitOnKilled(self, instigator, deathtype, overkillRatio)
            else
                self.DeathBounce = 1
                self.PlayDeathAnimation = false
                self.DeathWeaponEnabled = false
                QCE_MobileUnitOnKilled(self, instigator, deathtype, overkillRatio)
            end
        end,

        OnHealthChanged = function(self, new, old)
        end,
    }
end
