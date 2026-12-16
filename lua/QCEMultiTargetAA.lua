--- Distribute AA fire across eligible targets, including single-shot launchers.
local LOUDGETN = table.getn
local LOUDSORT = table.sort
local MathMax = math.max
local MathMin = math.min
local StringGsub = string.gsub
local EntityCategoryContains = EntityCategoryContains
local ParseEntityCategory = ParseEntityCategory
local IsEnemy = IsEnemy
local GetUnitsAroundPoint = _G.moho.aibrain_methods.GetUnitsAroundPoint
local SetTargetEntity = _G.moho.weapon_methods.SetTargetEntity
local GetBlueprint = _G.moho.weapon_methods.GetBlueprint
local EntityMethods = _G.moho and _G.moho.entity_methods
local GetPosition = (EntityMethods and EntityMethods.GetPosition) or function(e) return e:GetPosition() end
local GetArmy = (EntityMethods and EntityMethods.GetArmy) or function(e) return e:GetArmy() end
local GetEntityId = (EntityMethods and EntityMethods.GetEntityId) or function(e) return e:GetEntityId() end
local BeenDestroyed = (EntityMethods and EntityMethods.BeenDestroyed) or function(e) return e:BeenDestroyed() end
local AIR = categories.AIR

local function CompareByEntityId(a, b)
    return (a.EntityID or GetEntityId(a)) < (b.EntityID or GetEntityId(b))
end

local function IsValidAATargetFast(target, army, allowedCat, ux, uz, minSq, maxSq)
    if not target or target.Dead or BeenDestroyed(target) then
        return false
    end
    local targetArmy = target.Army or GetArmy(target)
    if not IsEnemy(army, targetArmy) or target:GetCurrentLayer() ~= 'Air'
        or not EntityCategoryContains(allowedCat, target) then
        return false
    end
    local blip = target:GetBlip(army)
    if not blip or not (blip:IsSeenNow(army) or blip:IsOnRadar(army)) then
        return false
    end
    local targetPos = GetPosition(target)
    local dx = targetPos[1] - ux
    local dz = targetPos[3] - uz
    local distSq = dx * dx + dz * dz
    return distSq >= minSq and distSq <= maxSq
end

local function GetWeaponAATargetCategory(self, bp)
    local allowed = self.AATargetCategory
    if not allowed then
        allowed = AIR
        if bp.TargetRestrictOnlyAllow and bp.TargetRestrictOnlyAllow ~= '' then
            allowed = allowed * ParseEntityCategory((StringGsub(bp.TargetRestrictOnlyAllow, ',', ' + ')))
        end
        if bp.TargetRestrictDisallow and bp.TargetRestrictDisallow ~= '' then
            allowed = allowed - ParseEntityCategory((StringGsub(bp.TargetRestrictDisallow, ',', ' + ')))
        end
        self.AATargetCategory = allowed
    end
    return allowed
end

---@class MultiTargetAAMixin
--- Enable with MultiTargetAA; MaxAATargets caps candidates per weapon salvo.
MultiTargetAAMixin = {
    BuildAATargetTable = function(self, bp, maxTargets)
        local targetTable = self.AATargetTable
        if targetTable then
            for i = LOUDGETN(targetTable), 1, -1 do
                targetTable[i] = nil
            end
        else
            targetTable = {}
            self.AATargetTable = targetTable
        end

        local unit = self.unit
        if not unit or unit.Dead or BeenDestroyed(unit) then return end
        local brain = self.Brain or unit:GetAIBrain()
        if not brain then return end

        local allowed = GetWeaponAATargetCategory(self, bp)
        local unitPos = GetPosition(unit)
        local maxRadius = bp.MaxRadius
        local airUnits = GetUnitsAroundPoint(brain, allowed, unitPos, maxRadius, 'Enemy')
        if not airUnits then return end

        local army = unit.Army or GetArmy(unit)
        local ux, uz = unitPos[1], unitPos[3]
        local minRadius = bp.MinRadius or 0
        local minSq = minRadius * minRadius
        local maxSq = maxRadius * maxRadius

        local candidates = {}
        local count = 0
        for _, target in airUnits do
            if IsValidAATargetFast(target, army, allowed, ux, uz, minSq, maxSq) then
                count = count + 1
                candidates[count] = target
            end
        end
        if count == 0 then return end
        if count > 1 then
            LOUDSORT(candidates, CompareByEntityId)
        end

        local limit = MathMin(MathMax(1, bp.MaxAATargets or maxTargets), count)
        for i = 1, limit do
            targetTable[i] = candidates[i]
        end
    end,

    GetNextAATarget = function(self)
        local targetTable = self.AATargetTable
        if not targetTable or not targetTable[1] then
            return nil
        end
        local unit = self.unit
        if not unit or unit.Dead or BeenDestroyed(unit) then return nil end

        local bp = self.bp or GetBlueprint(self)
        local allowed = GetWeaponAATargetCategory(self, bp)
        local unitPos = GetPosition(unit)
        local army = unit.Army or GetArmy(unit)
        local ux, uz = unitPos[1], unitPos[3]
        local minRadius = bp.MinRadius or 0
        local minSq = minRadius * minRadius
        local maxSq = bp.MaxRadius * bp.MaxRadius

        -- Share the cursor between launchers so separate single-shot turrets
        -- distribute their fire too. Entity IDs are strings; compare string-to-string.
        local lastId = unit.QCEAALastTargetId
        local first
        local firstId
        for _, target in targetTable do
            if IsValidAATargetFast(target, army, allowed, ux, uz, minSq, maxSq) then
                local targetId = target.EntityID or GetEntityId(target)
                if not first then
                    first = target
                    firstId = targetId
                end
                if not lastId or targetId > lastId then
                    unit.QCEAALastTargetId = targetId
                    return target
                end
            end
        end
        if first then
            unit.QCEAALastTargetId = firstId
        end
        return first
    end,

    HasValidTargets = function(self)
        local targetTable = self.AATargetTable
        if not targetTable or not targetTable[1] then
            return false
        end
        local unit = self.unit
        if not unit or unit.Dead or BeenDestroyed(unit) then return false end

        local bp = self.bp or GetBlueprint(self)
        local allowed = GetWeaponAATargetCategory(self, bp)
        local unitPos = GetPosition(unit)
        local army = unit.Army or GetArmy(unit)
        local ux, uz = unitPos[1], unitPos[3]
        local minRadius = bp.MinRadius or 0
        local minSq = minRadius * minRadius
        local maxSq = bp.MaxRadius * bp.MaxRadius

        for _, target in targetTable do
            if IsValidAATargetFast(target, army, allowed, ux, uz, minSq, maxSq) then
                return true
            end
        end
        return false
    end,

    CreateProjectileForWeaponMultiAA = function(self, bone, baseCreateProjectile)
        local bp = self.bp or GetBlueprint(self)
        if not bp.MultiTargetAA then return baseCreateProjectile(self, bone) end

        -- QCE's firing state sets this for each shot, independently of muzzle
        -- count, and restarts it when a new rack salvo begins after an interrupt.
        if self.CurrentSalvoNumber == 1 or not self:HasValidTargets() then
            local rack = bp.RackBones[self.CurrentRackNumber or 1]
            local shots = bp.MuzzleSalvoSize or 1
            if (bp.MuzzleSalvoDelay or 0) == 0 then shots = LOUDGETN(rack.MuzzleBones) end
            self:BuildAATargetTable(bp, shots)
        end
        local target = self:GetNextAATarget()
        if target then SetTargetEntity(self, target) end
        return baseCreateProjectile(self, bone)
    end,
}

