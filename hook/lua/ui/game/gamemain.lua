-- QCE optimization & bugfix hook for /lua/ui/game/gamemain.lua
-- 1. Removes duplicate Economy.SetLayout() call in SetLayout().
-- 2. Fixes OnFirstUpdate crash (`Sync.Cheaters = false; Sync.Cheaters.CheatsEnabled = true`) that previously aborted
--    client graphics/LOD/autosave ConExecutes, while preserving M28AI's M28RunVeryFast hook if enabled.
-- 3. Nil-guards UnitEventAlerts on UnitData.VOs.
do
    function SetLayout(layout)
        UnitViewDetail.Hide()

        import('/lua/ui/game/construction.lua').SetLayout(layout)
        import('/lua/ui/game/borders.lua').SetLayout(layout)
        import('/lua/ui/game/multifunction.lua').SetLayout(layout)

        if not isReplay then
            import('/lua/ui/game/orders.lua').SetLayout(layout)
        end

        import('/lua/ui/game/unitview.lua').SetLayout(layout)
        import('/lua/ui/game/objectives2.lua').SetLayout(layout)

        UnitViewDetail.SetLayout(layout, mapGroup)
        Economy.SetLayout(layout)
        MissionText.SetLayout()

        import('/lua/ui/game/helptext.lua').SetLayout()
        import('/lua/ui/game/avatars.lua').SetLayout()
        import('/lua/ui/game/score.lua').SetLayout()
        import('/lua/ui/game/tabs.lua').SetLayout()
        import('/lua/ui/game/controlgroups.lua').SetLayout()
        import('/lua/ui/game/chat.lua').SetLayout()
        import('/lua/ui/game/minimap.lua').SetLayout()
    end

    function OnFirstUpdate()
        LOG("*AI DEBUG OnFirstUpdate")

        import("/lua/ui/override/SessionIsMultiplayer.lua")
        EnableWorldSounds()

        local avatars = GetArmyAvatars()
        if avatars and avatars[1] and avatars[1]:IsInCategory("COMMAND") then
            local armiesInfo = GetArmiesTable()
            local focusArmy = armiesInfo and armiesInfo.focusArmy
            if focusArmy and focusArmy >= 1 and armiesInfo.armiesTable and armiesInfo.armiesTable[focusArmy] then
                avatars[1]:SetCustomName(armiesInfo.armiesTable[focusArmy].nickname)
            end
        end

        import('/lua/UserMusic.lua').StartPeaceMusic()
        import('/lua/ui/game/score.lua').CreateScoreUI()

        ForkThread(
            function()
                WaitSeconds(1.5)
                if avatars and avatars[1] then
                    UIZoomTo(avatars, 1)
                end
                WaitSeconds(1.5)
                if avatars and avatars[1] then
                    SelectUnits(avatars)
                end
                FlushEvents()

                if not IsNISMode() then
                    import('/lua/ui/game/worldview.lua').UnlockInput()
                end

                ConExecute('ren_ViewError 0.004')
                ConExecute('ren_ClipDecalLevel 4')
                ConExecute('ren_DecalFadeFraction 0.25')
                ConExecute('fog_DistanceFog')
                ConExecute('d3d_WindowsCursor true')
                ConExecute('cam_SetLOD WorldCamera 0.5')

                OriginalFocusArmy = GetFocusArmy()
                InitAutoSaveGame()
            end
        )

        if Prefs.GetOption('skin_change_on_start') ~= 'no' then
            local focusarmy = GetFocusArmy()
            local armyInfo = GetArmiesTable()
            if focusarmy >= 1 then
                local factions = import('/lua/factions.lua').Factions
                if factions[armyInfo.armiesTable[focusarmy].faction + 1].DefaultSkin then
                    UIUtil.SetCurrentSkin(factions[armyInfo.armiesTable[focusarmy].faction + 1].DefaultSkin)
                end
            end
        end

        import('/lua/hotbuild/hotbuild.lua').init()
        IN_AddKeyMapTable(import('/lua/keymap/keymapper.lua').GetKeyMappings())

        -- Preserve M28AI's optional M28RunVeryFast mode if M28AI is active.
        local ok, m28Config = pcall(import, '/mods/M28AI/lua/M28Config.lua')
        if ok and m28Config and m28Config.M28RunVeryFast == true then
            ConExecute("WLD_GameSpeed 15")
            ForkThread(
                function()
                    WaitSeconds(1.5)
                    WaitSeconds(1.5)
                    ConExecute('path_armybudget = 6500')
                    ConExecute('path_backgroundbudget = 3000')
                    ConExecute('path_maxinstantworkunits = 1250')
                end
            )
        end
    end

    UnitEventAlerts = function()
        local PlayVoice = PlayVoice
        local FogOfWar = SessionGetScenarioInfo().Options.FogOfWar

        while true do
            local vos = UnitData and UnitData.VOs
            if vos and vos[1] then
                for _, vo in pairs(vos) do
                    local Text = vo.Text or false
                    if Text ~= "EnemyUnitDetected" or (Text == "EnemyUnitDetected" and FogOfWar ~= 'none') then
                        if vo.Marker and GetOption('vo_VisualAlertsMode') ~= 0 then
                            Ping(vo.Marker.type, vo.Marker.position)
                            LastAlertPos = vo.Marker.position
                        end
                        if Text and GetOption('vo_' .. Text) ~= false then
                            PlayVoice(Sound { Bank = vo.Bank, Cue = vo.Cue }, true)
                        end
                    end
                end
                UnitData.VOs = {}
            end
            WaitTicks(11)
        end
    end
end
