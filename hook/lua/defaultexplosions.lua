-- QCE optimization hook for /lua/defaultexplosions.lua
-- 1. Runs _CreateScalableUnitExplosion synchronously (it has zero WaitTicks; eliminates 1 ForkThread per unit death).
-- 2. Removes per-sub-explosion `{GetRandomOffset(...)}` + `unpack` allocation in CreateTimedStuctureUnitExplosion.
-- 3. Fixes undeclared global `proj` in CreateExplosionMesh and hoists constant emitter tables.
do
    local QCE_DEBRIS_EFFECTS = { '/effects/emitters/destruction_explosion_smoke_09_emit.bp' }
    local QCE_SMOKE_EFFECTS = {
        '/effects/emitters/destruction_explosion_smoke_03_emit.bp',
        '/effects/emitters/destruction_explosion_smoke_07_emit.bp',
    }
    local QCE_OLD_WRECKAGE_EFFECTS = { '/effects/emitters/destruction_explosion_smoke_08_emit.bp' }

    function CreateScalableUnitExplosion(unit, overKillRatio)
        if not BeenDestroyed(unit) and IsUnit(unit) then
            _CreateScalableUnitExplosion(CreateUnitExplosionEntity(unit, overKillRatio, unit.Army, GetPosition(unit)))
        end
    end

    function CreateTimedStuctureUnitExplosion(obj)
        local numExplosions = LOUDFLOOR(GetAverageBoundingXYZRadius(obj) * (Random() * 4 + 2))
        local x, y, z = GetUnitSizes(obj)

        obj:ShakeCamera(30, 1, 0, 0.45 * numExplosions)

        for i = 0, numExplosions do
            local ox, oy, oz = GetRandomOffset(x, y, z, 1.2)
            CreateDefaultHitExplosionOffset(obj, 1.0, ox, oy, oz)
            obj:PlayUnitSound('DeathExplosion')
            WaitTicks(2 + (Random() * 4))
        end
    end

    function CreateUnitDebrisEffects(object, bone)
        local army = GetArmy(object)
        for _, v in QCE_DEBRIS_EFFECTS do
            CreateAttachedEmitter(object, bone, army, v)
        end
    end

    function CreateExplosionMesh(object, projBP, posX, posY, posZ, scale, scaleVelocity, Lifetime, velX, velY, VelZ, orientRot, orientX, orientY, orientZ)
        local proj = CreateProjectile(object, projBP, posX, posY, posZ, nil, nil, nil)
        proj:SetScale(scale, scale, scale):SetScaleVelocity(scaleVelocity):SetLifetime(Lifetime):SetVelocity(velX, velY, VelZ)

        local orient = { 0, 0, 0, 0 }
        orient[1], orient[2], orient[3], orient[4] = QuatFromRotation(orientRot, orientX, orientY, orientZ)

        proj:SetOrientation(orient, true)
        CreateEmitterAtEntity(proj, GetArmy(proj), '/effects/emitters/destruction_explosion_smoke_10_emit.bp')
        return proj
    end

    function CreateSmoke(object, scale)
        local army = GetArmy(object)
        for _, v in QCE_SMOKE_EFFECTS do
            CreateEmitterAtEntity(object, army, v):ScaleEmitter(scale)
        end
    end

    function OldCreateWreckageEffects(object)
        local army = GetArmy(object)
        for _, v in QCE_OLD_WRECKAGE_EFFECTS do
            CreateEmitterAtEntity(object, army, v):SetEmitterParam('LIFETIME', 60 + (Random() * 90))
        end
    end
end
