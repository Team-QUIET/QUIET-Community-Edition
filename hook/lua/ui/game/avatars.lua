-- QCE optimization hook for /lua/ui/game/avatars.lua
-- 1. Caches DiskGetFileInfo lookups for idle factory/engineer textures (eliminates 10-Hz VFS disk stats).
-- 2. Hoists categories and module imports out of AvatarUpdate(); filters idle factories once instead of 3x;
--    reuses GetIdleEngineers() result instead of calling it twice.
-- 3. Anchors SCU Manager buttons once instead of allocating 2 LazyVar closures every 0.1s beat.
do
    local QCE_SCUManager = nil
    local QCE_CAT_FACTORIES_FILTER = nil
    local QCE_CAT_SUBCOMMANDER = nil
    local QCE_CAT_ENG_T3F = nil
    local QCE_CAT_ENG_T3 = nil
    local QCE_CAT_ENG_T2F = nil
    local QCE_CAT_ENG_T2 = nil
    local QCE_CAT_ENG_T1F = nil
    local QCE_CAT_ENG_T1 = nil
    local QCE_ENG_KEYS = { 'T1', 'T1F', 'T2', 'T2F', 'T3', 'T3F', 'SCU' }
    local QCE_FAC_CATS = { 'LAND', 'AIR', 'NAVAL', 'GATE' }
    local QCE_FAC_FILTERS = nil

    local function EnsureAvatarCategories()
        if QCE_FAC_FILTERS then
            return true
        end
        if not categories then
            return false
        end
        QCE_CAT_FACTORIES_FILTER = categories.ALLUNITS - categories.SIZE4
        QCE_CAT_SUBCOMMANDER = categories.SUBCOMMANDER
        QCE_CAT_ENG_T3F = categories.TECH3 * categories.FIELDENGINEER
        QCE_CAT_ENG_T3 = categories.TECH3 - categories.FIELDENGINEER - categories.SUBCOMMANDER
        QCE_CAT_ENG_T2F = categories.TECH2 * categories.FIELDENGINEER
        QCE_CAT_ENG_T2 = categories.TECH2 - categories.FIELDENGINEER
        QCE_CAT_ENG_T1F = categories.TECH1 * categories.FIELDENGINEER
        QCE_CAT_ENG_T1 = categories.TECH1 - categories.FIELDENGINEER
        QCE_FAC_FILTERS = {}
        for i, cat in QCE_FAC_CATS do
            QCE_FAC_FILTERS[i] = {
                categories.TECH1 * categories[cat],
                categories.TECH2 * categories[cat] + categories.GANTRY,
                categories.TECH3 * categories[cat] - categories.SIZE4,
            }
        end
        return true
    end

    local QCE_DiskExistsCache = {}
    local function CachedDiskExists(path)
        local cached = QCE_DiskExistsCache[path]
        if cached ~= nil then
            return cached
        end
        local exists = DiskGetFileInfo(path) ~= nil
        QCE_DiskExistsCache[path] = exists
        return exists
    end

    local function ResolveIdleTexture(tex)
        if not tex then
            return UIUtil.UIFile('/icons/units/default_icon.dds')
        end
        if string.lower(string.sub(tex, 1, 7)) == '/icons/' then
            local commonPath = '/textures/ui/common' .. tex
            if CachedDiskExists(commonPath) then
                return commonPath
            end
        end
        if CachedDiskExists(tex) then
            return tex
        end
        return UIUtil.UIFile('/icons/units/default_icon.dds')
    end

    local QCE_OldCreateIdleTab = CreateIdleTab
    function CreateIdleTab(unitData, id, expandFunc)
        local bg = QCE_OldCreateIdleTab(unitData, id, expandFunc)

        bg.Update = function(self, units)
            if not EnsureAvatarCategories() then
                return
            end
            self.allunits = units
            self.units = {}

            if self.id == 'engineer' then
                local sortedUnits = {
                    EntityCategoryFilterDown(QCE_CAT_ENG_T1, units),
                    EntityCategoryFilterDown(QCE_CAT_ENG_T1F, units),
                    EntityCategoryFilterDown(QCE_CAT_ENG_T2, units),
                    EntityCategoryFilterDown(QCE_CAT_ENG_T2F, units),
                    EntityCategoryFilterDown(QCE_CAT_ENG_T3, units),
                    EntityCategoryFilterDown(QCE_CAT_ENG_T3F, units),
                    EntityCategoryFilterDown(QCE_CAT_SUBCOMMANDER, units),
                }

                local needIcon = true
                local engTextures = Factions[currentFaction].IdleEngTextures
                for i = 7, 1, -1 do
                    local bucket = sortedUnits[i]
                    if bucket[1] then
                        if needIcon and engTextures[QCE_ENG_KEYS[i]] then
                            local tex = engTextures[QCE_ENG_KEYS[i]]
                            if string.lower(string.sub(tex, 1, 7)) == '/icons/' then
                                self.icon:SetTexture('/textures/ui/common' .. tex)
                            else
                                self.icon:SetTexture(tex)
                            end
                            needIcon = false
                        end
                        for _, unit in bucket do
                            LOUDINSERT(self.units, unit)
                        end
                    end
                end
            elseif self.id == 'factory' then
                local sortedFactories = {}
                for i = 1, 4 do
                    local f = QCE_FAC_FILTERS[i]
                    sortedFactories[i] = {
                        EntityCategoryFilterDown(f[1], units),
                        EntityCategoryFilterDown(f[2], units),
                        EntityCategoryFilterDown(f[3], units),
                    }
                end

                local needIcon = true
                local facTextures = Factions[currentFaction].IdleFactoryTextures
                for tier = 3, 1, -1 do
                    for curCat = 1, 4 do
                        local bucket = sortedFactories[curCat][tier]
                        if bucket[1] then
                            if needIcon then
                                self.icon:SetTexture(ResolveIdleTexture(facTextures[QCE_FAC_CATS[curCat]][tier]))
                                needIcon = false
                            end
                            for _, unit in bucket do
                                LOUDINSERT(self.units, unit)
                            end
                        end
                    end
                end
            end

            self.count:SetText(LOUDGETN(units))

            if self.expandCheck.expandList then
                self.expandCheck.expandList:Update(units)
            end
        end

        return bg
    end

    local scuButtonsAnchored = false

    function AvatarUpdate()
        if GameMain.IsNISMode() or not EnsureAvatarCategories() then
            return
        end

        local avatars = GetArmyAvatars()
        local engineers = GetIdleEngineers()
        local factories = GetIdleFactories()
        local needsAvatarLayout = false
        local validAvatars = {}

        local focusArmy = GetFocusArmy()
        local armiesInfo = GetArmiesTable()
        if armiesInfo and armiesInfo.armiesTable and armiesInfo.armiesTable[focusArmy] then
            currentFaction = armiesInfo.armiesTable[focusArmy].faction + 1
        end

        if avatars then
            for _, unit in avatars do
                local entId = unit:GetEntityId()
                if controls.avatars[entId] then
                    controls.avatars[entId]:Update()
                else
                    controls.avatars[entId] = CreateAvatar(unit)
                    needsAvatarLayout = true
                end
                validAvatars[entId] = true
            end

            for entID, _ in controls.avatars do
                if not validAvatars[entID] then
                    controls.avatars[entID]:Destroy()
                    controls.avatars[entID] = nil
                    needsAvatarLayout = true
                end
            end
        elseif controls.avatars then
            for entID, _ in controls.avatars do
                controls.avatars[entID]:Destroy()
                controls.avatars[entID] = nil
                needsAvatarLayout = true
            end
        end

        if engineers then
            if controls.idleEngineers then
                controls.idleEngineers:Update(engineers)
            else
                controls.idleEngineers = CreateIdleTab(engineers, 'engineer', CreateIdleEngineerList)
                if expandedCheck == 'engineer' then
                    controls.idleEngineers.expandCheck:SetCheck(true)
                end
                needsAvatarLayout = true
            end
        elseif controls.idleEngineers then
            controls.idleEngineers:Destroy()
            controls.idleEngineers = nil
            needsAvatarLayout = true
        end

        local filteredFactories = factories and EntityCategoryFilterDown(QCE_CAT_FACTORIES_FILTER, factories)
        if filteredFactories and filteredFactories[1] then
            if controls.idleFactories then
                controls.idleFactories:Update(filteredFactories)
            else
                controls.idleFactories = CreateIdleTab(filteredFactories, 'factory', CreateIdleFactoryList)
                if expandedCheck == 'factory' then
                    controls.idleFactories.expandCheck:SetCheck(true)
                end
                needsAvatarLayout = true
            end
        elseif controls.idleFactories then
            controls.idleFactories:Destroy()
            controls.idleFactories = nil
            needsAvatarLayout = true
        end

        if needsAvatarLayout then
            import(UIUtil.GetLayoutFilename('avatars')).LayoutAvatars()
        end

        if not QCE_SCUManager then
            QCE_SCUManager = import('/lua/gaz_ui/modules/scumanager.lua')
        end
        local buttons = QCE_SCUManager.buttonGroup
        if buttons then
            local showing = false
            if controls.idleEngineers and engineers then
                local subCommanders = EntityCategoryFilterDown(QCE_CAT_SUBCOMMANDER, engineers)
                if subCommanders and subCommanders[1] then
                    for _, unit in subCommanders do
                        if not unit.SCUType then
                            showing = true
                            break
                        end
                    end
                end
            end

            if showing then
                if not scuButtonsAnchored then
                    buttons.Right:Set(function() return controls.collapseArrow.Right() - 2 end)
                    buttons.Top:Set(function() return controls.collapseArrow.Bottom() end)
                    scuButtonsAnchored = true
                end
                buttons:Show()
            else
                buttons:Hide()
            end
        end
    end
end
