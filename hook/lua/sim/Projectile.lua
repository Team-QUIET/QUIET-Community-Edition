do
local QCE_IMPACT_AUDIO_KEYS = {
    Shield = 'ImpactShield',
    Unit = 'ImpactUnit',
    UnitAir = 'ImpactUnitAir',
    Terrain = 'ImpactTerrain',
    Prop = 'ImpactProp',
    Water = 'ImpactWater',
    Underwater = 'ImpactUnderwater',
    UnitUnderwater = 'ImpactUnitUnderwater',
    Air = 'ImpactAir',
    Projectile = 'ImpactProjectile',
    ProjectileUnderwater = 'ImpactProjectileUnderwater',
}
local QCE_TRACK_GROUND_POS = { 0, 0, 0 }
local QCE_UNPACK = unpack
local QCE_RANDOM = Random
local QCE_GET_SURFACE_HEIGHT = GetSurfaceHeight
local QCE_IS_UNIT = IsUnit

QCEProjectile = Projectile
Projectile = ClassProjectile(QCEProjectile) {
    M28QCEOnImpactChainsM28 = true,

    OnCreate = function(self, InWater)
        local launcher = self:GetLauncher()
        self.Launcher = launcher
        QCEProjectile.OnCreate(self, InWater)
        local bp = GetBlueprint(self)
        if bp and bp.Physics and bp.Physics.TrackTargetGround == true then
            if launcher and launcher._qceCreatingProj then
                self._qcePendingTrackTargetGround = true
            else
                ForkThread(self.OnTrackTargetGround, self)
            end
        end
    end,

    OnDestroy = function(self)
        local onDestroy = self._qceOnDestroy
        if onDestroy then
            self._qceOnDestroy = nil
            onDestroy(self)
        end
        if QCEProjectile.OnDestroy then
            QCEProjectile.OnDestroy(self)
        end
    end,

    --- Credits to FAF
    OnTrackTargetGround = function(self)
        if BeenDestroyed(self) then
            return
        end
        if QCEProjectile.OnTrackTargetGround then
            QCEProjectile.OnTrackTargetGround(self)
            if BeenDestroyed(self) then
                return
            end
        end
        local bp = GetBlueprint(self)
        local physics = bp.Physics
        local fuzziness = physics.TrackTargetGroundFuzziness or 0.8
        local offset = physics.TrackTargetGroundOffset or 0

        local target = self.OriginalTarget or self:GetTrackingTarget() or (self.Launcher and self.Launcher:GetTargetEntity())
        if target and QCE_IS_UNIT(target) then
            local unitBlueprint = (target.BlueprintID and ALLBPS[target.BlueprintID]) or GetBlueprint(target)

            -- X-offset units often have displaced center bones, so they're not accounted for.
            local cy, cz = (unitBlueprint and unitBlueprint.CollisionOffsetY) or 0, (unitBlueprint and unitBlueprint.CollisionOffsetZ) or 0
            local sx, sy, sz = (unitBlueprint and unitBlueprint.SizeX) or 1, (unitBlueprint and unitBlueprint.SizeY) or 1, (unitBlueprint and unitBlueprint.SizeZ) or 1
            local px, py, pz = target:GetPositionXYZ()

            -- don't target the part of the hitbox below the surface
            if cy < 0 then
                sy = sy + cy
                cy = 0
            end

            sx = sx + offset
            sz = sz + offset

            local dx = sx * (QCE_RANDOM() - 0.5) * fuzziness
            local dy = (sy + offset) * (QCE_RANDOM() - 0.5) * fuzziness + sy * 0.5 + cy
            local dz = sz * (QCE_RANDOM() - 0.5) * fuzziness + cz
            local dw

            -- Rotate a vector by a quaternion: q * v * conjugate(q)
            -- Supreme Commander quaternions use y,z,x,w!
            local ty, tz, tx, tw = QCE_UNPACK(target:GetOrientation())

            -- compute the product in a single assignment to not have to use temporary, single-use variables.
            dw, dx, dy, dz =
            -tx * dx - tz * dy - ty * dz,
             tw * dx + tz * dz - ty * dy,
             tw * dy + ty * dx - tx * dz,
             tw * dz + tx * dy - tz * dx

            tx, tz, ty = -tx, -tz, -ty

            -- compute the product in a single assignment to not have to use temporary, single-use variables.
            dx, dy, dz =
            dw * tx + dx * tw + dy * ty - dz * tz,
            dw * tz + dy * tw + dz * tx - dx * ty,
            dw * ty + dz * tw + dx * tz - dy * tx

            local pos = QCE_TRACK_GROUND_POS
            pos[1] = px + dx
            pos[2] = py + dy
            pos[3] = pz + dz
            self:SetNewTargetGround(pos)
        else
            local pos = self:GetCurrentTargetPosition()
            local dx = (QCE_RANDOM() - 0.5) * fuzziness * (1 + offset)
            local dz = (QCE_RANDOM() - 0.5) * fuzziness * (1 + offset)

            pos[1] = pos[1] + dx
            pos[3] = pos[3] + dz
            pos[2] = QCE_GET_SURFACE_HEIGHT(pos[1], pos[3])
            self:SetNewTargetGround(pos)
        end
    end,

    OnImpact = function(self, targetType, targetEntity)
        if self.OnM28Impact then
            self:OnM28Impact(targetType, targetEntity)
        end

        local ProjectileDialog = ScenarioInfo.ProjectileDialog
        local DD            = self.DamageData
        local DamageType    = DD and DD.DamageType

        if DD and DD.DamageAmount then

            if DD.Buffs then
                self:DoUnitImpactBuffs( GetPosition(self), targetEntity )
            end

            -- LOUD ShieldMult effect (self.DamageData is already a per-projectile table from PassDamageData)
            if targetType == 'Shield' and DamageType and STRINGSUB(DamageType, 1, 10) == 'ShieldMult' then
                local mult = TONUMBER( STRINGSUB(DamageType, 11) ) or 1
                DD.DamageAmount = DD.DamageAmount * mult
            end

            if ProjectileDialog then
                LOG("*AI DEBUG Projectile OnImpact targetType is "..repr(targetType).." damage data is "..repr(DD.DamageAmount).." at "..GetGameTick() )
                if targetEntity then
                    LOG("*AI DEBUG Projectile OnImpact Target entity is "..repr(targetEntity.BlueprintID)..repr(targetEntity))
                end
            end

            self:DoDamage( GetLauncher(self) or self, DD, targetEntity)
        end

        local bp = ALLBPS[self.BlueprintID]

        -- when simspeed drops too low turn off visual impact effects
        if Sync.SimData.SimSpeed > -1 then

            local ImpactEffects = false
            local ImpactEffectScale = 0.8     -- default scaling
            local army = self.Army

            --ImpactEffects
            if targetType == 'Shield' then
                ImpactEffects = self.FxImpactShield
                ImpactEffectScale = self.FxShieldHitScale
            elseif targetType == 'Unit' then
                ImpactEffects = self.FxImpactUnit
                ImpactEffectScale = self.FxUnitHitScale
            elseif targetType == 'UnitAir' then
                ImpactEffects = self.FxImpactAirUnit
                ImpactEffectScale = self.FxAirUnitHitScale
            elseif targetType == 'Terrain' then
                ImpactEffects = self.FxImpactLand
                ImpactEffectScale = self.FxLandHitScale
                if self.FxImpactLandScorch then
                    CreateRandomScorchSplatAtObject(self, self.FxImpactLandScorchScale, 110, 20, army)
                end
            elseif targetType == 'Prop' then
                ImpactEffects = self.FxImpactProp
                ImpactEffectScale = self.FxPropHitScale
            elseif targetType == 'Water' then
                ImpactEffects = self.FxImpactWater
                ImpactEffectScale = self.FxWaterHitScale
            elseif targetType == 'Underwater' then
                ImpactEffects = self.FxImpactUnderWater
                ImpactEffectScale = self.FxUnderWaterHitScale
            elseif targetType == 'UnitUnderwater' then
                ImpactEffects = self.FxImpactUnitUnderWater or self.FxImpactUnderWater
                ImpactEffectScale = self.FxUnderWaterHitScale
            elseif targetType == 'Air' then
                ImpactEffects = self.FxImpactNone
                ImpactEffectScale = self.FxNoneHitScale
            elseif targetType == 'Projectile' then
                ImpactEffects = self.FxImpactProjectile
                ImpactEffectScale = self.FxProjectileHitScale
            elseif targetType == 'ProjectileUnderwater' then
                ImpactEffects = self.FxImpactProjectileUnderWater or self.FxImpactProjectile
                ImpactEffectScale = self.FxUnderWaterHitScale
            end

            if ImpactEffects and targetType != 'Shield' then
                self:CreateImpactEffects( army, ImpactEffects, ImpactEffectScale )
            end

            local ImpactEffectsType = bp.Display.ImpactEffects.Type

            if ImpactEffectsType then
                local TerrainEffect = DefaultTerrainType.FXImpact[targetType][ImpactEffectsType] or false
                if TerrainEffect and TerrainEffect[1] then
                    if ProjectileDialog then
                        LOG("*AI DEBUG CollisionBeam UpdateTerrainCollisionEffects is "..repr(DefaultTerrainType.Description).." impact type "..repr(self.TerrainImpactType).." table data is "..repr(TerrainEffect) )
                    end
                    if not BeenDestroyed(self) then
                        -- CreateTerrainEffects is synchronous (zero WaitTicks); avoid per-impact coroutine churn.
                        self:CreateTerrainEffects( army, TerrainEffect, bp.Display.ImpactEffects.Scale or 1 )
                    end
                end
            end
        end

        local ImpactTimeout = bp.Physics.ImpactTimeout

        -- Railgun damage drops by 20% per target it collides with (without mutating shared blueprint)
        if DamageType == 'Railgun' then
            if DD and DD.DamageAmount then
                DD.DamageAmount = DD.DamageAmount * 0.8
            end
            ImpactTimeout = 0.1
        else
            self:SetCollisionShape( 'none' )
        end

        local audioKey = QCE_IMPACT_AUDIO_KEYS[targetType]
        local Audio = (audioKey and bp.Audio[audioKey]) or bp.Audio.Impact or false

        if Audio then
            PlaySound( self, Audio )
        end

        if ImpactTimeout and (targetType == 'Terrain' or targetType == 'Air' or targetType == 'Underwater') then
            ForkTo( self.ImpactTimeoutThread, self, ImpactTimeout )
        else
            if DamageType != 'Railgun' then
                self:OnImpactDestroy( targetType, targetEntity)
            end
        end

    end,
}
end