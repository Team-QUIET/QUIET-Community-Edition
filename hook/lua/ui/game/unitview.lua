-- QCE optimization hook for /lua/ui/game/unitview.lua
-- 1. Caches strategic icon DiskGetFileInfo lookups (eliminates 60-FPS VFS disk stats).
-- 2. Calls each statFuncs[i] once per update instead of twice (and avoids double GetAttachedUnitsList).
-- 3. Hoists constant tables and OnFrame module imports; updates name layout / abilities / enhancement dimensions
--    only when the hovered unit changes (replacing per-frame LazyVar closure allocation on abilities.Height).
-- 4. Throttles GetCommandQueue() to ~6.7 Hz when hovering the same unit.
do
    local QCE_TECH_LEVELS = { TECH1 = 1, TECH2 = 2, TECH3 = 3 }
    local QCE_VET_KEYS = { 'Level1', 'Level2', 'Level3', 'Level4', 'Level5' }
    local QCE_StratIconCache = {}
    local QCE_SelectedInfo = nil
    local QCE_UnitViewDetail = nil

    local lastStaticKey = nil
    local lastAbilitiesBpId = nil
    local lastAbilitiesFormat = nil
    local lastQueueUnitId = nil
    local lastQueueCheckTime = -1
    local cachedUnitQueue = false

    local function GetStratIconPath(iconName)
        if not iconName then
            return false
        end
        local cached = QCE_StratIconCache[iconName]
        if cached ~= nil then
            return cached
        end
        local path = '/textures/ui/common/game/strategicicons/' .. iconName .. '_selected.dds'
        if DiskGetFileInfo(path) then
            QCE_StratIconCache[iconName] = path
            return path
        else
            QCE_StratIconCache[iconName] = false
            return false
        end
    end

    -- Fix statFuncs[5] calling GetAttachedUnitsList twice on the same unit.
    if statFuncs and statFuncs[5] then
        statFuncs[5] = function(info)
            if info.tacticalSiloMaxStorageCount > 0 or info.nukeSiloMaxStorageCount > 0 then
                if info.userUnit and info.userUnit:IsInCategory('VERIFYMISSILEUI') then
                    local curEnh = GetEnhancements(info.userUnit:GetEntityId())
                    if curEnh then
                        if curEnh.Back == 'TacticalMissile' or curEnh.Back == 'Missile' then
                            return LOUDFORMAT('%d / %d', info.tacticalSiloStorageCount, info.tacticalSiloMaxStorageCount), 'tactical'
                        elseif curEnh.Back == 'TacticalNukeMissile' then
                            return LOUDFORMAT('%d / %d', info.nukeSiloStorageCount, info.nukeSiloMaxStorageCount), 'strategic'
                        end
                    end
                    return false
                end

                if info.nukeSiloMaxStorageCount > 0 then
                    return LOUDFORMAT('%d / %d', info.nukeSiloStorageCount, info.nukeSiloMaxStorageCount), 'strategic'
                else
                    return LOUDFORMAT('%d / %d', info.tacticalSiloStorageCount, info.tacticalSiloMaxStorageCount), 'tactical'
                end
            elseif info.userUnit then
                local attached = GetAttachedUnitsList({ info.userUnit })
                if attached and attached[1] then
                    return LOUDFORMAT('%d', LOUDGETN(attached)), 'attached'
                end
            end
            return false
        end
    end

    function UpdateWindow(info)
        if info.blueprintId == 'unknown' then
            lastStaticKey = 'unknown'
            lastAbilitiesBpId = nil
            lastQueueUnitId = nil
            cachedUnitQueue = false

            controls.name:SetText(LOC('<LOC rollover_0000>Unknown Unit'))
            controls.icon:SetTexture('/textures/ui/common/game/unit_view_icons/unidentified.dds')
            controls.stratIcon:SetTexture('/textures/ui/common/game/strategicicons/icon_structure_generic_selected.dds')

            for i = 1, LOUDGETN(controls.statGroups) do
                controls.statGroups[i].icon:Hide()
                if controls.statGroups[i].color then
                    controls.statGroups[i].color:SetSolidColor('00000000')
                end
                if controls.vetIcons[i] then
                    controls.vetIcons[i]:Hide()
                end
            end
            controls.healthBar:Hide()
            controls.shieldBar:Hide()
            controls.fuelBar:Hide()
            controls.vetBar:Hide()
            controls.actionIcon:Hide()
            controls.actionText:Hide()
            controls.abilities:Hide()
        else
            local bpId = info.blueprintId
            local bp = __blueprints[bpId]
            local staticKey = bpId .. '|' .. (info.customName or '')

            if staticKey ~= lastStaticKey then
                lastStaticKey = staticKey

                local path = GetUnitIconPath(bp)
                controls.icon:SetTexture(path)

                local stratPath = GetStratIconPath(bp.StrategicIconName)
                if stratPath then
                    controls.stratIcon:SetTexture(stratPath)
                else
                    controls.stratIcon:SetSolidColor('00000000')
                end

                local techLevel = false
                if bp.Categories then
                    for _, v in bp.Categories do
                        local lvl = QCE_TECH_LEVELS[v]
                        if lvl then
                            techLevel = lvl
                            break
                        end
                    end
                end

                local description = LOC(bp.Description)
                if techLevel then
                    description = LOCF("Tech %d %s", techLevel, bp.Description)
                end

                LayoutHelpers.AtTopIn(controls.name, controls.bg, 10)
                controls.name:SetFont(UIUtil.bodyFont, 14)

                local name = ''
                if info.customName then
                    name = LOC(info.customName)
                elseif bp.General.UnitName then
                    name = LOC(bp.General.UnitName)
                end
                if name ~= '' then
                    name = name .. ': '
                end

                controls.name:SetText(name .. description)

                local advance = controls.name.TextAdvance()
                if advance and advance > 0 then
                    local scale = controls.name.Width() / advance
                    if scale < 1 then
                        LayoutHelpers.AtTopIn(controls.name, controls.bg, 10 / scale)
                        controls.name:SetFont(UIUtil.bodyFont, 14 * scale)
                    end
                end
            end

            local factionInfo = Factions.Factions[Factions.FactionIndexMap[LOUDLOWER(bp.General.FactionName)]]
            local vetIconFile = factionInfo and UIUtil.UIFile(factionInfo.VeteranIcon)

            for i = 1, LOUDGETN(statFuncs) do
                local val1, val2, val3 = statFuncs[i](info, bp)
                local sg = controls.statGroups[i]
                if val1 then
                    if i == 1 then
                        sg.color:SetSolidColor(val3)
                        sg.icon:SetTexture(val2)
                        sg.value:SetText(val1)
                    elseif i == 3 then
                        sg.value:SetText(val1)
                        if vetIconFile then
                            sg.icon:SetTexture(vetIconFile)
                        end
                    elseif i == 5 then
                        sg.value:SetText(val1)
                        if val2 == 'strategic' then
                            sg.icon:SetTexture(UIUtil.UIFile('/game/unit_view_icons/missiles.dds'))
                        elseif val2 == 'attached' then
                            sg.icon:SetTexture(UIUtil.UIFile('/game/unit_view_icons/attached.dds'))
                        else
                            sg.icon:SetTexture(UIUtil.UIFile('/game/unit_view_icons/tactical.dds'))
                        end
                    else
                        sg.value:SetText(val1)
                    end
                    sg.icon:Show()
                else
                    sg.icon:Hide()
                    if sg.color then
                        sg.color:SetSolidColor('00000000')
                    end
                end
            end

            if info.shieldRatio > 0 then
                controls.shieldBar:Show()
                controls.shieldBar:SetValue(info.shieldRatio)
            else
                controls.shieldBar:Hide()
            end

            if info.fuelRatio > 0 then
                controls.fuelBar:Show()
                controls.fuelBar:SetValue(info.fuelRatio)
            else
                controls.fuelBar:Hide()
            end

            if info.shieldRatio > 0 and info.fuelRatio > 0 then
                controls.store = 1
            else
                controls.store = 0
            end

            if info.health then
                controls.healthBar:Show()
                local ratio = info.health / info.maxHealth
                controls.healthBar:SetValue(ratio)
                if ratio > 0.75 then
                    controls.healthBar._bar:SetTexture(UIUtil.UIFile('/game/unit-build-over-panel/healthbar_green.dds'))
                elseif ratio > 0.25 then
                    controls.healthBar._bar:SetTexture(UIUtil.UIFile('/game/unit-build-over-panel/healthbar_yellow.dds'))
                else
                    controls.healthBar._bar:SetTexture(UIUtil.UIFile('/game/unit-build-over-panel/healthbar_red.dds'))
                end
                controls.health:SetText(LOUDFORMAT("%d / %d", info.health, info.maxHealth))
            else
                controls.healthBar:Hide()
            end

            for i = 1, 5 do
                controls.vetIcons[i]:Hide()
            end
            controls.vetBar:Hide()

            if info.entityId and bp.Veteran and info.kills then
                local experience = info.kills
                local lowerThreshold = 0
                local upperThreshold

                for i = 1, 5 do
                    local threshold = bp.Veteran[QCE_VET_KEYS[i]]
                    if threshold then
                        if experience >= threshold then
                            controls.vetIcons[i]:Show()
                            if vetIconFile then
                                controls.vetIcons[i]:SetTexture(vetIconFile)
                            end
                            lowerThreshold = threshold
                        elseif not upperThreshold then
                            upperThreshold = threshold
                        end
                    end
                end

                if upperThreshold then
                    controls.vetTitle:SetText('Veterancy')
                    controls.vetBar:SetValue((experience - lowerThreshold) / (upperThreshold - lowerThreshold))
                    controls.nextVet:SetText(experience .. '/' .. LOUDFORMAT('%d', upperThreshold))
                    controls.vetBar:Show()
                end
            end

            local unitQueue = false
            if info.userUnit then
                local now = GetSystemTimeSeconds()
                local entId = info.entityId
                if entId ~= lastQueueUnitId or (now - lastQueueCheckTime) >= 0.15 then
                    lastQueueUnitId = entId
                    lastQueueCheckTime = now
                    cachedUnitQueue = info.userUnit:GetCommandQueue()
                end
                unitQueue = cachedUnitQueue
            else
                lastQueueUnitId = nil
                cachedUnitQueue = false
            end

            local firstOrderType = unitQueue and unitQueue[1] and unitQueue[1].type
            local firstOrderTex = firstOrderType and queueTextures[firstOrderType]

            if info.focus then
                local path, valid = GetUnitIconPath(__blueprints[info.focus.blueprintId])
                if valid then
                    controls.actionIcon:SetTexture(path)
                else
                    controls.actionIcon:SetTexture('/textures/ui/common/game/unit_view_icons/unidentified.dds')
                end

                if info.focus.health and info.focus.maxHealth then
                    controls.actionText:SetFont(UIUtil.bodyFont, 14)
                    controls.actionText:SetText(LOUDFORMAT('%d%%', (info.focus.health / info.focus.maxHealth) * 100))
                elseif firstOrderTex then
                    controls.actionText:SetFont(UIUtil.bodyFont, 10)
                    controls.actionText:SetText(LOC(firstOrderTex.text))
                else
                    controls.actionText:SetText('')
                end

                controls.actionIcon:Show()
                controls.actionText:Show()
            elseif info.focusUpgrade then
                controls.actionIcon:SetTexture(queueTextures.Upgrade.texture)
                controls.actionText:SetFont(UIUtil.bodyFont, 14)
                controls.actionText:SetText(LOUDFORMAT('%d%%', info.workProgress * 100))
                controls.actionIcon:Show()
                controls.actionText:Show()
            elseif info.userUnit and firstOrderTex and not info.userUnit:IsInCategory('FACTORY') then
                controls.actionText:SetFont(UIUtil.bodyFont, 10)
                controls.actionText:SetText(LOC(firstOrderTex.text))
                controls.actionIcon:SetTexture(firstOrderTex.texture)
                controls.actionIcon:Show()
                controls.actionText:Show()
            elseif info.userUnit and info.userUnit:IsIdle() then
                controls.actionIcon:SetTexture(UIUtil.UIFile('/game/unit_view_icons/idle.dds'))
                controls.actionText:SetFont(UIUtil.bodyFont, 10)
                controls.actionText:SetText(LOC('<LOC _Idle>'))
                controls.actionIcon:Show()
                controls.actionText:Show()
            else
                controls.actionIcon:Hide()
                controls.actionText:Hide()
            end

            local uvdFormat = Prefs.GetOption('uvd_format')
            if uvdFormat == 'full' and bp.Display.Abilities then
                if bpId ~= lastAbilitiesBpId or uvdFormat ~= lastAbilitiesFormat then
                    lastAbilitiesBpId = bpId
                    lastAbilitiesFormat = uvdFormat

                    local i = 1
                    local maxWidth = 0
                    local index = LOUDGETN(bp.Display.Abilities)

                    while bp.Display.Abilities[index] do
                        if not controls.abilityText[i] then
                            controls.abilityText[i] = UIUtil.CreateText(controls.abilities, LOC(bp.Display.Abilities[index]), 12, UIUtil.bodyFont)
                            controls.abilityText[i]:DisableHitTest()
                            if i == 1 then
                                LayoutHelpers.AtLeftIn(controls.abilityText[i], controls.abilities)
                                LayoutHelpers.AtBottomIn(controls.abilityText[i], controls.abilities)
                            else
                                LayoutHelpers.Above(controls.abilityText[i], controls.abilityText[i - 1])
                            end
                        else
                            controls.abilityText[i]:SetText(LOC(bp.Display.Abilities[index]))
                        end

                        maxWidth = LOUDMAX(maxWidth, controls.abilityText[i].Width())
                        index = index - 1
                        i = i + 1
                    end

                    local lineCount = i - 1
                    while controls.abilityText[i] do
                        controls.abilityText[i]:Destroy()
                        controls.abilityText[i] = nil
                        i = i + 1
                    end

                    controls.abilities.Width:Set(maxWidth)
                    if controls.abilityText[1] then
                        controls.abilities.Height:Set(controls.abilityText[1].Height() * lineCount)
                    end
                end

                if controls.abilities:IsHidden() then
                    controls.abilities:Show()
                end
            elseif not controls.abilities:IsHidden() then
                controls.abilities:Hide()
            end

            controls.fuelBar:Hide()
            if info.workProgress > 0 then
                controls.fuelBar:Show()
                controls.fuelBar:SetValue(info.workProgress)
            end

            if options.gui_detailed_unitview ~= 0 then
                controls.shieldText:Hide()

                if info.userUnit ~= nil then
                    info.regenrate = info.userUnit:GetStat('REGEN').Value
                    info.shieldHP = info.userUnit:GetStat('SHIELDHP').Value
                    info.shieldRegen = info.userUnit:GetStat('SHIELDREGEN').Value
                    if info.health and info.regenrate > 0 then
                        controls.health:SetText(LOUDFORMAT("%d / %d +%d/s", info.health, info.maxHealth, LOUDFLOOR(info.regenrate)))
                    end
                end

                if info.shieldRatio > 0 and info.shieldHP and info.shieldHP > 0 then
                    controls.shieldText:Show()
                    if info.shieldRegen then
                        controls.shieldText:SetText(LOUDFORMAT("%d / %d +%d/s", LOUDFLOOR(info.shieldHP * info.shieldRatio), info.shieldHP, info.shieldRegen))
                    else
                        controls.shieldText:SetText(LOUDFORMAT("%d / %d", LOUDFLOOR(info.shieldHP * info.shieldRatio), info.shieldHP))
                    end
                end
            end

            controls.SCUType:Hide()
            if info.userUnit and info.userUnit.SCUType then
                controls.SCUType:SetTexture('/lua/gaz_ui/textures/scumanager/' .. info.userUnit.SCUType .. '_icon.dds')
                controls.SCUType:Show()
            end
        end

        UpdateEnhancementIcons(info)
    end

    function UpdateEnhancementIcons(info)
        local unit = info.userUnit
        local existingEnhancements
        if unit then
            existingEnhancements = GetEnhancements(unit:GetEntityId())
        end

        local isCmdOrScu = unit ~= nil and (unit:IsInCategory('COMMAND') or unit:IsInCategory('SUBCOMMANDER'))
        local bp = isCmdOrScu and existingEnhancements and unit:GetBlueprint()
        local bpId = bp and bp.BlueprintId

        for slot, enhancement in controls.enhancements do
            if not isCmdOrScu or not existingEnhancements or not existingEnhancements[slot] then
                enhancement:Hide()
                continue
            end

            local enhancementBp = bp.Enhancements and bp.Enhancements[existingEnhancements[slot]]
            if not enhancementBp then
                enhancement:Hide()
                continue
            end
            local texture = GetEnhancementPrefix(bpId, enhancementBp.Icon) .. '_btn_up.dds'
            enhancement:Show()
            enhancement:SetTexture(UIUtil.UIFile(texture, true))
            if not enhancement._qceDimSet then
                LayoutHelpers.SetDimensions(enhancement, 30, 30)
                enhancement._qceDimSet = true
            end
        end
    end

    local QCE_OldCreateUI = CreateUI
    function CreateUI()
        lastStaticKey = nil
        lastAbilitiesBpId = nil
        lastAbilitiesFormat = nil
        lastQueueUnitId = nil
        cachedUnitQueue = false

        QCE_OldCreateUI()

        QCE_SelectedInfo = import("/lua/gaz_ui/modules/selectedinfo.lua")
        QCE_UnitViewDetail = import('/lua/ui/game/unitviewDetail.lua')

        controls.bg.OnFrame = function(self, delta)
            local info = GetRolloverInfo()

            if not info and QCE_SelectedInfo.SelectedInfoOn then
                local selUnits = GetSelectedUnits()
                if selUnits and LOUDGETN(selUnits) == 1 and QCE_UnitViewDetail.View.Hiding then
                    info = QCE_SelectedInfo.GetUnitRolloverInfo(selUnits[1])
                end
            end

            if info then
                UpdateWindow(info)

                if self:GetAlpha() < 1 then
                    self:SetAlpha(math.min(self:GetAlpha() + (delta * 3), 1), true)
                end

                unitViewLayout.PositionWindow()
                unitViewLayout.UpdateStatusBars(controls)
            elseif self:GetAlpha() > 0 then
                self:SetAlpha(LOUDMAX(self:GetAlpha() - (delta * 3), 0), true)
            end
        end
    end
end
