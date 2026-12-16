-- QCE optimization hook for /lua/EffectUtilities.lua
-- 1. Preserves dead-entity guard on UEF build slice beams and eliminates table.sort + closure + repeated GetPosition(builder).
-- 2. Tracks CreateDefaultBuildBeams MoveThread in BuildEffectsBag (preventing orphaned threads) and fixes BuildEffectsBag typo.
-- 3. Fixes undeclared global `beamEffect` in CreateSeraphimUnitEngineerBuildingEffects.
do
    local EntityBeenDestroyed = moho.entity_methods.BeenDestroyed

    -- Returns the two corners of the top build-cube face closest to builderPos with zero allocations.
    -- All 4 corners share the same Y (y + oy), so 2D XZ squared distance matches VDist3Sq ordering exactly.
    local function FindTwoClosestCorners(x, y, z, ox, oy, oz, bx, bz)
        local cy = y + oy
        local x1, z1 = x + ox, z + oz
        local x2, z2 = x + ox, z - oz
        local x3, z3 = x - ox, z + oz
        local x4, z4 = x - ox, z - oz

        local dx = x1 - bx
        local dz = z1 - bz
        local d1 = dx * dx + dz * dz

        dx = x2 - bx
        dz = z2 - bz
        local d2 = dx * dx + dz * dz

        dx = x3 - bx
        dz = z3 - bz
        local d3 = dx * dx + dz * dz

        dx = x4 - bx
        dz = z4 - bz
        local d4 = dx * dx + dz * dz

        local bx1, bz1, bd1, bx2, bz2, bd2
        if d1 <= d2 then
            bx1, bz1, bd1 = x1, z1, d1
            bx2, bz2, bd2 = x2, z2, d2
        else
            bx1, bz1, bd1 = x2, z2, d2
            bx2, bz2, bd2 = x1, z1, d1
        end

        if d3 < bd1 then
            bx2, bz2, bd2 = bx1, bz1, bd1
            bx1, bz1, bd1 = x3, z3, d3
        elseif d3 < bd2 then
            bx2, bz2, bd2 = x3, z3, d3
        end

        if d4 < bd1 then
            bx2, bz2 = bx1, bz1
            bx1, bz1 = x4, z4
        elseif d4 < bd2 then
            bx2, bz2 = x4, z4
        end

        return bx1, cy, bz1, bx2, cy, bz2
    end

    function CreateUEFBuildSliceBeams(builder, unitBeingBuilt, BuildEffectBones, BuildEffectsBag)
        if not builder or builder.Dead or EntityBeenDestroyed(builder)
                or not unitBeingBuilt or unitBeingBuilt.Dead or EntityBeenDestroyed(unitBeingBuilt) then
            return
        end

        local army = builder.Army
        local buildbp = ALLBPS[unitBeingBuilt.BlueprintID]

        local pos = GetPosition(unitBeingBuilt)
        local x = pos[1]
        local y = pos[2] + (buildbp.Physics.MeshExtentsOffsetY or 0)
        local z = pos[3]

        local BeamEndEntity = CreateProjectile(unitBeingBuilt, '/effects/entities/UEFBuild/UEFBuild01_proj.bp', 0, 0, 0, nil, nil, nil)
        TrashAdd(BuildEffectsBag, BeamEndEntity)

        if BuildEffectBones ~= nil then
            for _, BuildBone in BuildEffectBones do
                TrashAdd(BuildEffectsBag, LOUDATTACHBEAMENTITY(builder, BuildBone, BeamEndEntity, -1, army, '/effects/emitters/build_beam_01_emit.bp'))
                TrashAdd(BuildEffectsBag, LOUDATTACHEMITTER(builder, BuildBone, army, '/effects/emitters/flashing_blue_glow_01_emit.bp'))
            end
        end

        local ox = buildbp.SizeX or buildbp.Physics.MeshExtentsX or (buildbp.Footprint.SizeX * 1.02)
        local oz = buildbp.SizeZ or buildbp.Physics.MeshExtentsZ or (buildbp.Footprint.SizeZ * 1.02)
        local oy = buildbp.SizeY or buildbp.Physics.MeshExtentsY or (0.5 + (ox + oz) * 0.1)

        ox = ox * 0.5
        oz = oz * 0.5

        local bpos = GetPosition(builder)
        local cx1, cy1, cz1, cx2, cy2, cz2 = FindTwoClosestCorners(x, y, z, ox, oy, oz, bpos[1], bpos[3])

        local velX = 2 * (cx2 - cx1)
        local velY = 2 * (cy2 - cy1)
        local velZ = 2 * (cz2 - cz1)
        local vec = VectorCached

        if GetFractionComplete(unitBeingBuilt) == 0 then
            vec[1] = (cx1 + cx2) * 0.5
            vec[2] = (cy1 + cy2) * 0.5
            vec[3] = (cz1 + cz2) * 0.5
            LOUDWARP(BeamEndEntity, vec)
            WaitTicks(6)
        end

        local flipDirection = true
        while not builder.Dead and not unitBeingBuilt.Dead do
            if flipDirection then
                vec[1] = cx1
                vec[2] = cy1 - (oy * GetFractionComplete(unitBeingBuilt))
                vec[3] = cz1
                LOUDWARP(BeamEndEntity, vec)
                SetVelocity(BeamEndEntity, velX, velY, velZ)
                flipDirection = false
            else
                vec[1] = cx2
                vec[2] = cy2 - (oy * GetFractionComplete(unitBeingBuilt))
                vec[3] = cz2
                LOUDWARP(BeamEndEntity, vec)
                SetVelocity(BeamEndEntity, -velX, -velY, -velZ)
                flipDirection = true
            end
            WaitTicks(6)
        end
    end

    function CreateUEFCommanderBuildSliceBeams(builder, unitBeingBuilt, BuildEffectBones, BuildEffectsBag)
        if not builder or builder.Dead or EntityBeenDestroyed(builder)
                or not unitBeingBuilt or unitBeingBuilt.Dead or EntityBeenDestroyed(unitBeingBuilt) then
            return
        end

        local army = builder.Army
        local buildbp = ALLBPS[unitBeingBuilt.BlueprintID]
        local vec = VectorCached

        local pos = GetPosition(unitBeingBuilt)
        local x = pos[1]
        local y = pos[2] + (buildbp.Physics.MeshExtentsOffsetY or 0)
        local z = pos[3]

        local BeamEndEntity = CreateProjectile(unitBeingBuilt, '/effects/entities/UEFBuild/UEFBuild01_proj.bp', 0, 0, 0, nil, nil, nil)
        local BeamEndEntity2 = CreateProjectile(unitBeingBuilt, '/effects/entities/UEFBuild/UEFBuild01_proj.bp', 0, 0, 0, nil, nil, nil)

        TrashAdd(BuildEffectsBag, BeamEndEntity)
        TrashAdd(BuildEffectsBag, BeamEndEntity2)

        if BuildEffectBones ~= nil then
            for _, BuildBone in BuildEffectBones do
                TrashAdd(BuildEffectsBag, LOUDATTACHBEAMENTITY(builder, BuildBone, BeamEndEntity, -1, army, '/effects/emitters/build_beam_01_emit.bp'))
                TrashAdd(BuildEffectsBag, LOUDATTACHBEAMENTITY(builder, BuildBone, BeamEndEntity2, -1, army, '/effects/emitters/build_beam_01_emit.bp'))
                TrashAdd(BuildEffectsBag, LOUDATTACHEMITTER(builder, BuildBone, army, '/effects/emitters/flashing_blue_glow_01_emit.bp'))
            end
        end

        local ox = buildbp.SizeX or buildbp.Physics.MeshExtentsX or (buildbp.Footprint.SizeX * 1.02)
        local oz = buildbp.SizeZ or buildbp.Physics.MeshExtentsZ or (buildbp.Footprint.SizeZ * 1.02)
        local oy = buildbp.SizeY or buildbp.Physics.MeshExtentsY or (0.5 + (ox + oz) * 0.1)

        ox = ox * 0.5
        oz = oz * 0.5

        local bpos = GetPosition(builder)
        local cx1, cy1, cz1, cx2, cy2, cz2 = FindTwoClosestCorners(x, y, z, ox, oy, oz, bpos[1], bpos[3])

        local velX = 2 * (cx2 - cx1)
        local velY = 2 * (cy2 - cy1)
        local velZ = 2 * (cz2 - cz1)

        if GetFractionComplete(unitBeingBuilt) == 0 then
            vec[1] = cx1
            vec[2] = cy1 - oy
            vec[3] = cz1
            LOUDWARP(BeamEndEntity, vec)

            vec[1] = cx2
            vec[2] = cy2 - oy
            vec[3] = cz2
            LOUDWARP(BeamEndEntity2, vec)
            WaitTicks(6)
        end

        local flipDirection = true
        while not builder.Dead and not unitBeingBuilt.Dead do
            local frac = GetFractionComplete(unitBeingBuilt)
            if flipDirection then
                vec[1] = cx1
                vec[2] = cy1 - (oy * frac)
                vec[3] = cz1
                LOUDWARP(BeamEndEntity, vec)
                SetVelocity(BeamEndEntity, velX, velY, velZ)

                vec[1] = cx2
                vec[2] = cy2 - (oy * frac)
                vec[3] = cz2
                LOUDWARP(BeamEndEntity2, vec)
                SetVelocity(BeamEndEntity2, -velX, -velY, -velZ)
                flipDirection = false
            else
                vec[1] = cx2
                vec[2] = cy2 - (oy * frac)
                vec[3] = cz2
                LOUDWARP(BeamEndEntity2, vec)
                SetVelocity(BeamEndEntity2, -velX, -velY, -velZ)

                vec[1] = cx1
                vec[2] = cy1 - (oy * frac)
                vec[3] = cz1
                LOUDWARP(BeamEndEntity, vec)
                SetVelocity(BeamEndEntity, velX, velY, velZ)
                flipDirection = true
            end
            WaitTicks(6)
        end
    end

    function CreateDefaultBuildBeams(builder, unitBeingBuilt, BuildEffectBones, BuildEffectsBag)
        local RandomOffset = builder.GetRandomOffset
        local army = builder.Army

        local function Ungowa(projectile)
            WaitTicks(1)
            if builder.Dead or unitBeingBuilt.Dead or EntityBeenDestroyed(projectile) then
                return
            end

            local x, y, z
            local vec = VectorCached
            local pos = LOUDCOPY(GetPosition(unitBeingBuilt))

            while not builder.Dead and not unitBeingBuilt.Dead and IsBeingBuilt(unitBeingBuilt) and not EntityBeenDestroyed(projectile) do
                x, y, z = RandomOffset(unitBeingBuilt, 1.02)
                vec[1] = pos[1] + x
                vec[2] = pos[2] + y
                vec[3] = pos[3] + z
                LOUDWARP(projectile, vec)
                WaitTicks(Random(5, 11))
            end
            projectile.MoveThread = nil
        end

        if BuildEffectBones[1] and builder.CachePosition then
            for _, BuildBone in BuildEffectBones do
                local projectile
                if not builder.BuildProjectile or not builder.BuildProjectile[BuildBone] then
                    if not builder.BuildProjectile then
                        builder.BuildProjectile = {}
                    end

                    local BuilderTrash = builder.Trash
                    projectile = Entity()
                    builder.BuildProjectile[BuildBone] = projectile
                    projectile.Name = BuildBone
                    LOUDWARP(projectile, builder.CachePosition)

                    projectile.Trash = TrashBag()
                    projectile.BuildEffectsBag = TrashBag()

                    TrashAdd(BuilderTrash, projectile)
                    projectile.Emitter = LOUDEMITONENTITY(projectile, army, '/effects/emitters/sparks_08_emit.bp')
                    TrashAdd(BuilderTrash, projectile.Emitter)
                    projectile.Sparker = CreateAttachedEmitter(builder, BuildBone, army, '/effects/emitters/flashing_blue_glow_01_emit.bp')
                    TrashAdd(BuilderTrash, projectile.Sparker)
                else
                    projectile = builder.BuildProjectile[BuildBone]
                end

                ScaleEmitter(projectile.Emitter, 1)
                ScaleEmitter(projectile.Sparker, 1)

                TrashAdd(BuildEffectsBag, LOUDATTACHBEAMENTITY(builder, BuildBone, projectile, -1, army, '/effects/emitters/build_beam_01_emit.bp'))

                if projectile.MoveThread then
                    KillThread(projectile.MoveThread)
                end
                projectile.MoveThread = ForkThread(Ungowa, projectile)
                TrashAdd(BuildEffectsBag, projectile.MoveThread)
            end
        end
    end

    function CreateSeraphimUnitEngineerBuildingEffects(builder, unitBeingBuilt, BuildEffectBones, BuildEffectsBag)
        local army = builder.Army

        if not builder.BuildEmitters then
            builder.BuildEmitters = {}
            local beamEffect
            local counter = 0

            for _, vBone in BuildEffectBones do
                beamEffect = LOUDATTACHEMITTER(builder, vBone, army, '/effects/emitters/seraphim_build_01_emit.bp')
                counter = counter + 1
                builder.BuildEmitters[counter] = beamEffect
                TrashAdd(builder.Trash, beamEffect)
            end
        end

        for _, emit in builder.BuildEmitters do
            ScaleEmitter(emit, 1)
        end

        for _, vBone in BuildEffectBones do
            for _, v in SeraphimBuildBeams01 do
                local beamEffect = LOUDATTACHBEAMENTITY(builder, vBone, unitBeingBuilt, -1, army, v)
                TrashAdd(BuildEffectsBag, beamEffect)
            end
        end
    end
end
