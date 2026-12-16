--******************************************************************************************************
--** Copyright (c) 2022  Willem 'Jip' Wijnia
--**
--** Permission is hereby granted, free of charge, to any person obtaining a copy
--** of this software and associated documentation files (the "Software"), to deal
--** in the Software without restriction, including without limitation the rights
--** to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
--** copies of the Software, and to permit persons to whom the Software is
--** furnished to do so, subject to the following conditions:
--**
--** The above copyright notice and this permission notice shall be included in all
--** copies or substantial portions of the Software.
--**
--** THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
--** IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
--** FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
--** AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
--** LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
--** OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
--** SOFTWARE.
--******************************************************************************************************


local UnitsInSphere = import("/lua/utilities.lua").GetTrueEnemyUnitsInSphere
local GetDistanceBetweenTwoEntities = import("/lua/utilities.lua").GetDistanceBetweenTwoEntities

-- shared between sim and ui
local OverchargeShared = import("/mods/QUIET-Community-Edition/lua/shared/overcharge.lua")

local OCProjectiles = {}

local CAT_MOBILE_NO_CMD = categories.MOBILE - categories.COMMAND
local CAT_EXP_LAND_MOBILE = categories.EXPERIMENTAL * categories.LAND * categories.MOBILE
local CAT_UEF = categories.UEF
local CAT_EXPERIMENTAL = categories.EXPERIMENTAL

local function ReleaseOCProjectile(self)
    if self._qceOCTracked then
        self._qceOCTracked = false
        local army = self.Army
        if army and OCProjectiles[army] then
            local count = OCProjectiles[army] - 1
            OCProjectiles[army] = count > 0 and count or 0
        end
    end
end

local function ReleaseOCProjectileOnDestroy(self)
    -- Release counter if projectile timed out, was intercepted, or missed without draining.
    if not self._qceOCDrainPending then
        ReleaseOCProjectile(self)
    end
end

---@class OverchargeProjectile
OverchargeProjectile = ClassSimple {

    ---@param self OverchargeProjectile | moho.projectile_methods
    OnCreate = function(self)
        self.Army = self:GetArmy()

        if not OCProjectiles[self.Army] then
            OCProjectiles[self.Army] = 0
        end

        OCProjectiles[self.Army] = OCProjectiles[self.Army] + 1
        self._qceOCTracked = true
        self._qceOnDestroy = ReleaseOCProjectileOnDestroy
    end,

    ---@param self OverchargeProjectile | moho.projectile_methods
    ---@param targetType string
    ---@param targetEntity? TargetObject
    OnImpact = function(self, targetType, targetEntity)
        -- Stop us doing blueprint damage in the other OnImpact call if we ditch this one without resetting self.DamageData
        self.DamageData.DamageAmount = 0

        local launcher = self:GetLauncher()
        if not launcher then
            ReleaseOCProjectile(self)
            return
        end

        local wep = launcher:GetWeaponByLabel('OverCharge')
        if not wep or IsDestroyed(wep) then
            ReleaseOCProjectile(self)
            return
        end

        --  Table layout for Overcharge data section
        --  Overcharge = {
        --      energyMult = _, -- What proportion of current storage are we allowed to spend?
        --      commandDamage = _, -- Takes effect in ACUUnit DoTakeDamage()
        --      structureDamage = _, -- Takes effect in StructureUnit DoTakeDamage() & Shield  ApplyDamage()
        --      maxDamage = _,
        --      minDamage = _,
        --  },

        local data = wep:GetBlueprint().Overcharge
        if not data then
            ReleaseOCProjectile(self)
            return
        end

        -- Set the damage dealt by the projectile for hitting the floor or an ACUUnit
        -- Energy drained is calculated by the relationship equations
        local damage = data.minDamage

        local killShieldUnit = false
        if targetEntity then
            -- Handle hitting shields. We want the unit underneath, not the shield itself
            if not IsUnit(targetEntity) then
                if not targetEntity.Owner then -- We hit something odd, not a shield
                    WARN('Overcharge hit something that was not the ground, a shield, or a unit')
                    LOG(targetType)
                    ReleaseOCProjectile(self)
                    return
                end

                targetEntity = targetEntity.Owner
            end

            -- Get max energy available to drain according to how much we have
            local energyAvailable = launcher:GetAIBrain():GetEconomyStored('ENERGY')
            local energyLimit = energyAvailable * data.energyMult
            local activeOC = OCProjectiles[self.Army] or 1
            if activeOC > 1 then
                energyLimit = energyLimit / activeOC
            end
            local energyLimitDamage = self:EnergyAsDamage(energyLimit)
            -- Find max available damage
            damage = math.min(data.maxDamage, energyLimitDamage)
            -- How much damage do we actually need to kill the unit?
            local maxHP = self:UnitsDetection(targetType, targetEntity)
            local idealDamage = maxHP or data.minDamage

            local targetCats = targetEntity:GetBlueprint().CategoriesHash

            -----SHIELDS------
            local targetShield = targetEntity.MyShield
            if targetShield and (targetShield.MyShieldType == 'Shield' or targetShield.ShieldType == 'Bubble') then
                if targetCats and targetCats.DIESTOOCDEPLETINGSHIELD then
                    killShieldUnit = true
                end

                if targetCats and targetCats.STRUCTURE then
                    idealDamage = data.minDamage
                else
                    idealDamage = targetShield:GetMaxHealth()
                end
                --MaxHealth instead of GetHealth because with getHealth OC won't kill bubble shield which is in AoE range but has more hp than targetEntity.MyShield.
                --good against group of mobile shields
            end
            ------ ACU -------
            if targetCats and targetCats.COMMAND and not maxHP then -- no units around ACU - min.damage
                idealDamage = data.minDamage
            end
            damage = math.min(damage, idealDamage)
            damage = math.max(data.minDamage, damage)
            -- prevents radars blinks if there is less than 5k e in storage when OC hits the target
            if energyAvailable < 7500 then
                damage = energyLimitDamage
            end
        end
        -- Turn the final damage into energy
        local drain = self:DamageAsEnergy(damage)

        self.DamageData.DamageAmount = damage

        if drain > 0 then
            self._qceOCDrainPending = true
            local econDrain = CreateEconomyEvent(launcher, drain, 0, 0)
            ForkThread(function()
                WaitFor(econDrain)
                if not launcher.Dead and not IsDestroyed(launcher) then
                    RemoveEconomyEvent(launcher, econDrain)
                end
                self._qceOCDrainPending = false
                ReleaseOCProjectile(self)
                -- if oc depletes a mobile shield it kills the generator, vet counted, no wreck left
                if killShieldUnit and targetEntity and not IsDestroyed(targetEntity) and
                    (IsDestroyed(targetEntity.MyShield) or (not targetEntity.MyShield:IsUp())) then
                    targetEntity:Kill(launcher, 'Overcharge', 2)
                    if not launcher.Dead and not IsDestroyed(launcher) then
                        launcher:OnKilledUnit(targetEntity, targetEntity:GetVeterancyValue())
                    end
                end
            end)
        else
            ReleaseOCProjectile(self)
        end
    end,

    ---@param self OverchargeProjectile | moho.projectile_methods
    ---@param damage number
    ---@return integer
    DamageAsEnergy = function(self, damage)
        return OverchargeShared.DamageAsEnergy(damage)
    end,

    ---@param self OverchargeProjectile | moho.projectile_methods
    ---@param energy number
    ---@return number
    EnergyAsDamage = function(self, energy)
        return OverchargeShared.EnergyAsDamage(energy)
    end,

    ---@param self OverchargeProjectile | moho.projectile_methods
    ---@param targetType string
    ---@param targetEntity Unit
    ---@return number?
    UnitsDetection = function(self, targetType, targetEntity)
        -- looking for units around target which are in splash range
        local launcher = self.Launcher
        local maxHP = 0
        local selfPos = self:GetPosition()

        local nearbyMobile = UnitsInSphere(launcher, selfPos, 2.7, CAT_MOBILE_NO_CMD)
        if nearbyMobile then
            for _, unit in nearbyMobile do
                local hp = unit:GetHealth()
                if unit.MyShield then
                    local totalHp = hp + unit.MyShield:GetHealth()
                    if totalHp > maxHP then
                        maxHP = totalHp
                    end
                elseif hp > maxHP then
                    maxHP = hp
                end
            end
        end

        local nearbyExp = UnitsInSphere(launcher, selfPos, 13.2, CAT_EXP_LAND_MOBILE)
        if nearbyExp then
            for _, unit in nearbyExp do
                -- Special for fatty's shield
                if EntityCategoryContains(CAT_UEF, unit) and unit.MyShield and unit.MyShield._IsUp and
                    unit.MyShield:GetMaxHealth() > maxHP then
                    maxHP = unit.MyShield:GetMaxHealth()
                else
                    local hp = unit:GetHealth()
                    if hp > maxHP then
                        local bp = unit:GetBlueprint()
                        local distance = math.min(bp.SizeX, bp.SizeZ)
                        if GetDistanceBetweenTwoEntities(unit, self) < distance + self.DamageData.DamageRadius then
                            maxHP = hp
                        end
                    end
                end
            end
        end

        if EntityCategoryContains(CAT_EXPERIMENTAL, targetEntity) and targetEntity:GetHealth() > maxHP then
            maxHP = targetEntity:GetHealth()
            --[[ we need this because if OC shell hitted top part of GC model its health won't be in our table
            Bug appeared since we use shell.pos in getUnitsInSphere instead of target.pos.
            Shell is too far from actual target.pos(target pos is somewhere near land and shell is near GC's head)
            and getUnits returns nothing. Same to GetDistance. Distance between shell and GC pos > than math.min (x,z) size]]
        end

        if maxHP ~= 0 then
            return maxHP
        end
    end,
}
