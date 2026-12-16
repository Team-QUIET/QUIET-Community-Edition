-- ****************************************************************************
-- **
-- **  File     :  /lua/sim/collisionbeam.lua
-- **  Author(s):
-- **
-- **  Summary  :
-- **
-- **  Copyright © 2005 Gas Powered Games, Inc.  All rights reserved.
-- ****************************************************************************
--
-- CollisionBeam is the simulation (gameplay-relevant) portion of a beam. It wraps a special effect
-- that may or may not exist depending on how the simulation is executing.

do
local DefaultDamage = import("/lua/sim/defaultdamage.lua")
local ScenarioFramework = import("/lua/scenarioframework.lua")

-- terrain interaction
local GetTerrainType = GetTerrainType
local DefaultTerrainType = GetTerrainType(-1, -1)

-- localize hot engine / Lua helpers (kept compact to stay well under LuaPlus 32-upvalue limit)
local CreateBeamEmitter = CreateBeamEmitter
local AttachBeamToEntity = AttachBeamToEntity
local GetUnitsInRect = GetUnitsInRect
local IsUnit = IsUnit
local IsAlly = IsAlly
local TableRandom = table.random
local EntityGetPosition = moho.entity_methods.GetPosition
local ALLBPS = __blueprints
local CAT_MISSILE = categories.MISSILE
local CAT_ALLUNITS = categories.ALLUNITS

-- Cache parsed buff categories so DoUnitImpactBuffs does not allocate C++ categories on every beam tick.
local ParsedCategoryCache = {}
local function GetParsedCategory(str)
    if not str or str == '' then
        return false
    end
    local cat = ParsedCategoryCache[str]
    if cat == nil then
        cat = LOUDPARSE(str) or false
        ParsedCategoryCache[str] = cat
    end
    return cat
end

---@class CollisionBeam : moho.CollisionBeamEntity
CollisionBeam = Class(moho.CollisionBeamEntity) {

    FxBeam = { },
    FxBeamStartPoint = { },
    FxBeamStartPointScale = 1,
    FxBeamEndPoint = { },
    FxBeamEndPointScale = 1,

    FxImpactProp = { },
    FxImpactShield = { },
    FxImpactNone = { },

    FxUnitHitScale = 1,
    FxLandHitScale = 1,
    FxWaterHitScale = 1,
    FxUnderWaterHitScale = 0.25,
    FxAirUnitHitScale = 1,
    FxPropHitScale = 1,
    FxShieldHitScale = 1,
    FxNoneHitScale = 1,

    TerrainImpactType = 'Default',
    TerrainImpactScale = 1,

    ---@param self CollisionBeam
    OnCreate = function(self)
        self.LastTerrainType = nil
        self.BeamEffectsBag = {}
        self.BeamEffectsBagCount = 0
        self.TerrainEffectsBag = {}
        self.TerrainEffectsBagCount = 0
        self.Army = GetArmy(self)
        self.Trash = TrashBag()
    end,

    ---@param self CollisionBeam
    OnDestroy = function(self)
        self:DestroyBeamEffects()
        self:DestroyTerrainEffects()
        if self.Trash then
            TrashDestroy(self.Trash)
        end
    end,

    ---@param self CollisionBeam
    OnEnable = function(self)
        self:CreateBeamEffects()
    end,

    ---@param self CollisionBeam
    OnDisable = function(self)
        self:DestroyBeamEffects()
        self:DestroyTerrainEffects()
        self.LastTerrainType = nil
        self:HideBeamSource()
    end,

    ---@param unit Unit
    ---@param detectingArmy number
    OnOwningUnitDetected = function(unit, detectingArmy)
        if unit.ignoreDetectionFrom and unit.ignoreDetectionFrom[detectingArmy] then
            return
        end

        if unit.reallyDetectedBy then
            unit.reallyDetectedBy[detectingArmy] = true
        end
    end,

    ---@param self CollisionBeam
    ---@param weapon Weapon
    SetParentWeapon = function(self, weapon)
        self.Weapon = weapon
        local unit = weapon.unit
        self.unit = unit

        -- Register detected-by hook once per owning unit (multi-beam units share the unit callbacks).
        if unit and not unit.QCEBeamDetectedHookAdded then
            unit.QCEBeamDetectedHookAdded = true
            unit.reallyDetectedBy = {}
            unit.ignoreDetectionFrom = {}
            unit:AddDetectedByHook(self.OnOwningUnitDetected)
        end
    end,

    ---@param self CollisionBeam
    ---@param instigator Unit
    ---@param damageData table
    ---@param targetEntity Unit | Projectile | Prop | nil
    DoDamage = function(self, instigator, damageData, targetEntity)
        local damage = damageData.DamageAmount or 0
        if damage <= 0 then return end

        local dmgmod = 1
        if self.Weapon.DamageModifiers then
            for _, v in self.Weapon.DamageModifiers do
                dmgmod = v * dmgmod
            end
        end
        damage = damage * dmgmod

        if instigator then
            local radius = damageData.DamageRadius or 0
            if radius > 0 then
                if not damageData.DoTTime or damageData.DoTTime <= 0 then
                    LOUDDAMAGEAREA(instigator, self:GetPosition(1), radius, damage, damageData.DamageType or 'Normal', damageData.DamageFriendly or false)
                    -- If a missile is impacted, damage it directly because projectile entities are not
                    -- affected by DamageArea
                    if targetEntity and LOUDENTITY(CAT_MISSILE, targetEntity) then
                        LOUDDAMAGE(instigator, self:GetPosition(), targetEntity, damage, damageData.DamageType)
                    end
                else
                    ForkThread(DefaultDamage.AreaDoTThread, instigator, self:GetPosition(1), damageData.DoTPulses or 1, (damageData.DoTTime / (damageData.DoTPulses or 1)), radius, damage, damageData.DamageType, damageData.DamageFriendly)
                end
            elseif targetEntity then
                if not damageData.DoTTime or damageData.DoTTime <= 0 then
                    LOUDDAMAGE(instigator, self:GetPosition(), targetEntity, damage, damageData.DamageType)
                else
                    ForkThread(DefaultDamage.UnitDoTThread, instigator, targetEntity, damageData.DoTPulses or 1, (damageData.DoTTime / (damageData.DoTPulses or 1)), damage, damageData.DamageType, damageData.DamageFriendly)
                end
            else
                LOUDDAMAGEAREA(instigator, self:GetPosition(1), 0.25, damage, damageData.DamageType, damageData.DamageFriendly)
            end
        else
            LOG('*ERROR: THERE IS NO INSTIGATOR FOR DAMAGE ON THIS COLLISIONBEAM = ', repr(damageData))
        end
    end,

    ---@param self CollisionBeam
    CreateBeamEffects = function(self)
        local bag = self.BeamEffectsBag
        local count = self.BeamEffectsBagCount or 0
        local army = self.Army

        -- Emitters are destroyed in DestroyBeamEffects (and OnDestroy), so do not also leak them into self.Trash.
        if self.FxBeamStartPoint then
            local scale = self.FxBeamStartPointScale
            for _, y in self.FxBeamStartPoint do
                local fx = LOUDATTACHEMITTER(self, 0, army, y):ScaleEmitter(scale)
                count = count + 1
                bag[count] = fx
            end
        end
        if self.FxBeamEndPoint then
            local scale = self.FxBeamEndPointScale
            for _, y in self.FxBeamEndPoint do
                local fx = LOUDATTACHEMITTER(self, 1, army, y):ScaleEmitter(scale)
                count = count + 1
                bag[count] = fx
            end
        end
        if self.FxBeam and self.FxBeam[1] then
            local fxBeam = CreateBeamEmitter(TableRandom(self.FxBeam), army)
            AttachBeamToEntity(fxBeam, self, 0, army)

            -- collide on start if it's a continuous beam (non-continuous beams don't need to detect collisions immediately)
            local weaponBlueprint = self.Weapon.bp
            local bCollideOnStart = weaponBlueprint.BeamLifetime <= 0
            self:SetBeamFx(fxBeam, bCollideOnStart)

            count = count + 1
            bag[count] = fxBeam
        else
            -- Special case: skip error for TargetPainter and similar fake weapons
            if self.Weapon and self.Weapon.bp and self.Weapon.bp.Label ~= 'TargetPainter' then
                LOG('*ERROR: THERE IS NO BEAM EMITTER DEFINED FOR THIS COLLISION BEAM ', repr(self.FxBeam))
            end
        end
        self.BeamEffectsBagCount = count
    end,

    ---@param self CollisionBeam
    DestroyBeamEffects = function(self)
        local bag = self.BeamEffectsBag
        if bag then
            for k, v in bag do
                v:Destroy()
                bag[k] = nil
            end
        end
        self.BeamEffectsBagCount = 0
    end,

    ---@param self CollisionBeam
    ---@param army Army
    ---@param EffectTable FileName[]?
    ---@param EffectScale number?
    CreateImpactEffects = function(self, army, EffectTable, EffectScale)
        if not EffectTable or not EffectTable[1] then return end
        local scale = EffectScale or 1
        if scale ~= 1 then
            for _, v in EffectTable do
                local emit = LOUDEMITATBONE(self, 1, army, v)
                if emit then
                    emit:ScaleEmitter(scale)
                end
            end
        else
            for _, v in EffectTable do
                LOUDEMITATBONE(self, 1, army, v)
            end
        end
    end,

    ---@param self CollisionBeam
    ---@param army Army
    ---@param EffectTable FileName[]
    ---@param EffectScale number
    CreateTerrainEffects = function(self, army, EffectTable, EffectScale)
        if not EffectTable or not EffectTable[1] then return end
        local bag = self.TerrainEffectsBag
        local count = self.TerrainEffectsBagCount or 0
        local scale = EffectScale or 1
        for _, v in EffectTable do
            local emit = LOUDATTACHEMITTER(self, 1, army, v)
            if emit then
                if scale ~= 1 then
                    emit:ScaleEmitter(scale)
                end
                count = count + 1
                bag[count] = emit
            end
        end
        self.TerrainEffectsBagCount = count
    end,

    ---@param self CollisionBeam
    DestroyTerrainEffects = function(self)
        local bag = self.TerrainEffectsBag
        if bag then
            for k, v in bag do
                v:Destroy()
                bag[k] = nil
            end
        end
        self.TerrainEffectsBagCount = 0
    end,

    ---@param self CollisionBeam
    ---@param TargetType ImpactType
    UpdateTerrainCollisionEffects = function(self, TargetType)
        local TerrainType
        local TerrainImpactType = self.TerrainImpactType

        if TerrainImpactType ~= 'Default' then
            local pos = self:GetPosition(1)
            TerrainType = GetTerrainType(pos[1], pos[3])
        else
            TerrainType = DefaultTerrainType
        end

        local fxByType = TerrainType.FXImpact[TargetType]
        local TerrainEffects = (fxByType and fxByType[TerrainImpactType])
            or (DefaultTerrainType.FXImpact[TargetType] and DefaultTerrainType.FXImpact[TargetType][TerrainImpactType])
            or nil

        if TerrainEffects and (self.LastTerrainType ~= TerrainType) then
            self:DestroyTerrainEffects()
            self:CreateTerrainEffects(self.Army, TerrainEffects, self.TerrainImpactScale)
            self.LastTerrainType = TerrainType
        end
    end,

    --- Show the origin of this beam weapon to the target army for the duration of the firing.
    ---@param self CollisionBeam
    ---@param target Unit
    ShowBeamSource = function(self, target)
        -- Only show beam source if we haven't already shown it
        if not self.exposingShooter and target then
            local targetArmy = target.Army or GetArmy(target)
            self.unit.ignoreDetectionFrom[targetArmy] = true
            self.needIntelClear = not self.unit.reallyDetectedBy[targetArmy]
            self.exposingToArmy = targetArmy
            self.exposingShooter = true
            self:InitIntel(targetArmy, 'Vision', 2)
            self:EnableIntel('Vision')
        end
    end,

    ---@param self CollisionBeam
    HideBeamSource = function(self)
        -- Only hide beam source if we were actually showing it
        if self.exposingShooter then
            local exposingToArmy = self.exposingToArmy
            if self.unit and self.unit.ignoreDetectionFrom and exposingToArmy then
                self.unit.ignoreDetectionFrom[exposingToArmy] = nil
            end
            self:DisableIntel('Vision')

            if self.needIntelClear then
                local unitPos = self:GetPosition()
                local ownerUnit = self.unit
                local ownerBp = ownerUnit and ((ownerUnit.BlueprintID and ALLBPS[ownerUnit.BlueprintID]) or ownerUnit:GetBlueprint())
                local searchRadius = (ownerBp and ownerBp.Intel and ownerBp.Intel.VisionRadius) or 20

                local vx, vy, vz = unitPos[1], unitPos[2], unitPos[3]
                local unitsInRect = GetUnitsInRect(vx - searchRadius, vz - searchRadius, vx + searchRadius, vz + searchRadius)
                local shouldClear = true

                if unitsInRect and exposingToArmy then
                    -- Check whether any unit allied to the exposed target army has real vision of the beam origin.
                    for _, u in unitsInRect do
                        if not u.Dead and u ~= ownerUnit then
                            local uArmy = u.Army or GetArmy(u)
                            if uArmy == exposingToArmy or IsAlly(uArmy, exposingToArmy) then
                                local uBp = (u.BlueprintID and ALLBPS[u.BlueprintID]) or u:GetBlueprint()
                                local uVision = (uBp and uBp.Intel and uBp.Intel.VisionRadius) or 0
                                if uVision > 0 then
                                    local uPos = EntityGetPosition(u)
                                    local dx = uPos[1] - vx
                                    local dz = uPos[3] - vz
                                    if (dx * dx + dz * dz) <= (uVision * uVision) then
                                        shouldClear = false
                                        break
                                    end
                                end
                            end
                        end
                    end
                end

                if shouldClear then
                    ScenarioFramework.ClearIntel(unitPos, 2)
                end

                self.needIntelClear = nil
            end

            self.exposingToArmy = nil
            self.exposingShooter = nil
        end
    end,

    --- Called by the engine while the beam is active every `CollisionCheckInterval + 1` ticks
    --- or when `SetBeamFx(beamEmitter, checkCollision)` is called with `checkCollision = true`.
    ---@param self CollisionBeam
    ---@param impactType ImpactType
    ---@param targetEntity Unit | Projectile | Prop | nil
    OnImpact = function(self, impactType, targetEntity)
        local launcher = GetLauncher(self)
        if impactType == 'Unit' or impactType == 'UnitAir' or impactType == 'UnitUnderwater' then
            if not launcher then
                return
            end
            self:ShowBeamSource(targetEntity --[[@as Unit]])
        else
            self:HideBeamSource()
        end

        if not self.DamageTable then
            self:SetDamageTable()
        end

        local damageData = self.DamageTable

        -- Buffs (Stun, etc)
        if damageData.Buffs and targetEntity and IsUnit(targetEntity) then
            self:DoUnitImpactBuffs(targetEntity --[[@as Unit]])
        end

        -- Do Damage
        self:DoDamage(launcher, damageData, targetEntity)

        -- Suppress visual impact/terrain effects when sim speed drops low
        if Sync.SimData.SimSpeed > -1 then
            local ImpactEffects = false
            local ImpactEffectScale = 1

            if impactType == 'Unit' then
                ImpactEffects = self.FxImpactUnit
                ImpactEffectScale = self.FxUnitHitScale
            elseif impactType == 'Terrain' then
                ImpactEffects = self.FxImpactLand
                ImpactEffectScale = self.FxLandHitScale
            elseif impactType == 'Shield' then
                ImpactEffects = self.FxImpactShield
                ImpactEffectScale = self.FxShieldHitScale
            elseif impactType == 'UnitAir' then
                ImpactEffects = self.FxImpactAirUnit
                ImpactEffectScale = self.FxAirUnitHitScale
            elseif impactType == 'Water' then
                ImpactEffects = self.FxImpactWater
                ImpactEffectScale = self.FxWaterHitScale
            elseif impactType == 'Underwater' or impactType == 'UnitUnderwater' then
                ImpactEffects = self.FxImpactUnderWater
                ImpactEffectScale = self.FxUnderWaterHitScale
            elseif impactType == 'Air' or impactType == 'Projectile' then
                ImpactEffects = self.FxImpactNone
                ImpactEffectScale = self.FxNoneHitScale
            elseif impactType == 'Prop' then
                ImpactEffects = self.FxImpactProp
                ImpactEffectScale = self.FxPropHitScale
            else
                LOG('*ERROR: CollisionBeam:OnImpact(): UNKNOWN TARGET TYPE ', repr(impactType))
            end

            if ImpactEffects then
                self:CreateImpactEffects(self.Army, ImpactEffects, ImpactEffectScale)
            end
            self:UpdateTerrainCollisionEffects(impactType)
        end
    end,

    ---@param self CollisionBeam
    ---@return boolean
    GetCollideFriendly = function(self)
        return self.CollideFriendly
    end,

    --- Creates a new `WeaponDamageTable` in `self.DamageTable` using the weapon blueprint
    ---@param self CollisionBeam
    SetDamageTable = function(self)
        local bp = self.Weapon.bp or self.Weapon:GetBlueprint()
        local collideFriendly = bp.CollideFriendly
        self.DamageTable = {
            DamageRadius = bp.DamageRadius,
            DamageAmount = bp.Damage,
            DamageType = bp.DamageType,
            DamageFriendly = bp.DamageFriendly,
            CollideFriendly = collideFriendly,
            DoTTime = bp.DoTTime,
            DoTPulses = bp.DoTPulses,
            Buffs = bp.Buffs,
        }
        -- Cache the table access for collision checks later
        self.CollideFriendly = collideFriendly
    end,

    -- When this beam impacts with the target, do any buffs that have been passed to it.
    ---@param self CollisionBeam
    ---@param target Unit
    DoUnitImpactBuffs = function(self, target)
        local data = self.DamageTable
        if data.Buffs then
            for _, v in data.Buffs do
                if v.Add and v.Add.OnImpact == true then
                    local disallow = GetParsedCategory(v.TargetDisallow)
                    if not (disallow and LOUDENTITY(disallow, target)) then
                        local allow = GetParsedCategory(v.TargetAllow) or CAT_ALLUNITS
                        if LOUDENTITY(allow, target) then
                            target:AddBuff(v)
                        end
                    end
                end
            end
        end
    end,

    ---@param self CollisionBeam
    ---@param fn function
    ---@param ... any
    ---@return thread|nil
    ForkThread = function(self, fn, ...)
        if fn then
            local thread = ForkThread(fn, self, unpack(arg))
            TrashAdd(self.Trash, thread)
            return thread
        else
            return nil
        end
    end,
}
end