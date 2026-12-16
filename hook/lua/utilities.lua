function GetTrueEnemyUnitsInSphere(unit, position, radius, category)
    local px = position[1] or position.x
    local py = position[2] or position.y
    local pz = position[3] or position.z
    local UnitsinRec = GetUnitsInRect(px - radius, pz - radius, px + radius, pz + radius)

    -- Check for empty rectangle
    if not UnitsinRec then
        return UnitsinRec
    end

    local unitArmy = unit and (unit.Army or unit:GetArmy())
    local filterCat = category or categories.ALLUNITS
    local radiusSq = radius * radius
    local RadEntities = {}
    local count = 0

    for _, v in UnitsinRec do
        local vArmy = v.Army or v:GetArmy()
        if unitArmy and vArmy and unitArmy ~= vArmy and IsEnemy(unitArmy, vArmy) then
            local vPos = v:GetPosition()
            local dx = vPos[1] - px
            local dy = vPos[2] - py
            local dz = vPos[3] - pz
            if (dx * dx + dy * dy + dz * dz) <= radiusSq and EntityCategoryContains(filterCat, v) then
                count = count + 1
                RadEntities[count] = v
            end
        end
    end

    return RadEntities
end

function GetDistanceBetweenTwoEntities(entity1, entity2)
    return VDist3(entity1:GetPosition(), entity2:GetPosition())
end