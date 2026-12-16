QCEWeapon = Weapon
Weapon = ClassWeapon(QCEWeapon) {
    AddDamageMod = function(self, dmgMod)
        local previous = self.DamageMod or 0
        QCEWeapon.AddDamageMod(self, dmgMod)

        -- Projectiles use cached damage; preserve any buffs already in that cache.
        if self.damageTable then
            self.damageTable.DamageAmount = self.damageTable.DamageAmount + (self.DamageMod or 0) - previous
        end
    end,

    -- this event is triggered at the moment that a weapon fires a shell
    CreateProjectileForWeapon = function(self, bone)
        local unit = self.unit
        if unit then
            unit._qceCreatingProj = true
        end
        local proj = LOUDCREATEPROJECTILE( self, bone )
        if unit then
            unit._qceCreatingProj = nil
        end

        -- used for the retargeting feature
        proj.CreatedByWeapon = self

        proj.OriginalTarget = self:GetCurrentTarget()
        if proj.OriginalTarget and proj.OriginalTarget.GetSource then
            proj.OriginalTarget = proj.OriginalTarget:GetSource()
        end

        if not proj.BlueprintID then

            local target

            while self and proj and not proj.BlueprintID do

                target = self:GetCurrentTarget()

                if target and not target.Dead then

                    WaitTicks(1)

                    if unit then
                        unit._qceCreatingProj = true
                    end
                    proj = LOUDCREATEPROJECTILE( self, bone )
                    if unit then
                        unit._qceCreatingProj = nil
                    end
                else
                    break
                end
            end

            if proj and proj.BlueprintID then
                proj.CreatedByWeapon = self
                proj.OriginalTarget = self:GetCurrentTarget()
                if proj.OriginalTarget and proj.OriginalTarget.GetSource then
                    proj.OriginalTarget = proj.OriginalTarget:GetSource()
                end
            end
        end

        if proj and not BeenDestroyed(proj) then

            if ScenarioInfo.ProjectileDialog then
                LOG("*AI DEBUG Weapon CreateProjectileForWeapon "..repr(self.bp.Label).." at bone "..repr(bone).." on tick "..GetGameTick() )
            end

            PassDamageData( proj, self.damageTable )

            if self.NukeWeapon then

                local bp = self.bp

                proj.Data = {

                    NukeInnerRingDamage = bp.NukeInnerRingDamage or 2000,
                    NukeInnerRingRadius = bp.NukeInnerRingRadius or 30,
                    NukeInnerRingTicks = bp.NukeInnerRingTicks or 5,
                    NukeInnerRingTotalTime = bp.NukeInnerRingTotalTime or 2,

                    NukeOuterRingDamage = bp.NukeOuterRingDamage or 10,
                    NukeOuterRingRadius = bp.NukeOuterRingRadius or 45,
                    NukeOuterRingTicks = bp.NukeOuterRingTicks or 20,
                    NukeOuterRingTotalTime = bp.NukeOuterRingTotalTime or 20,

                }

            end

            if proj._qcePendingTrackTargetGround then
                proj._qcePendingTrackTargetGround = nil
                proj:OnTrackTargetGround()
            end

        end

        return proj
    end,

    ---@param self Weapon
    OnGotTarget = function(self)
        local animator = self.unit.Animator
        if self.DisabledFiringBones and animator then
            for _, value in self.DisabledFiringBones do
                animator:SetBoneEnabled(value, false)
            end
        end
    end,

    ---@param self Weapon
    OnLostTarget = function(self)
        local animator = self.unit.Animator
        if self.DisabledFiringBones and animator then
            for _, value in self.DisabledFiringBones do
                animator:SetBoneEnabled(value, true)
            end
        end
    end,

    -- Use cachedPriorities for string priority tables too (including Weapon.OnCreate's bp.TargetPriorities).
    SetWeaponPriorities = function(self, priorities)
        if priorities then
            if type(priorities[1]) == 'string' then
                local cache = cachedPriorities
                if not cache then
                    cache = ParsePriorities()
                    cachedPriorities = cache
                end
                local count = 0
                local priorityTable = RecycledPriTable
                for _, v in priorities do
                    count = count + 1
                    local parsed = cache[v]
                    if not parsed then
                        if string.find(v, '%(') then
                            parsed = ParseEntityCategoryProperly(v)
                        else
                            parsed = ParseEntityCategory(v)
                        end
                        cache[v] = parsed
                    end
                    priorityTable[count] = parsed
                end
                SetTargetingPriorities(self, priorityTable)
                for i = 1, count do
                    priorityTable[i] = nil
                end
            else
                SetTargetingPriorities(self, priorities)
            end
        else
            local cache = cachedPriorities
            if not cache then
                cache = ParsePriorities()
                cachedPriorities = cache
            end
            local bp = self.bp.TargetPriorities
            if bp then
                local count = 0
                local priorityTable = RecycledPriTable
                for _, v in bp do
                    count = count + 1
                    local parsed = cache[v]
                    if not parsed then
                        if string.find(v, '%(') then
                            parsed = ParseEntityCategoryProperly(v)
                        else
                            parsed = ParseEntityCategory(v)
                        end
                        cache[v] = parsed
                    end
                    priorityTable[count] = parsed
                end
                SetTargetingPriorities(self, priorityTable)
                for i = 1, count do
                    priorityTable[i] = nil
                end
            end
        end
    end,
}
