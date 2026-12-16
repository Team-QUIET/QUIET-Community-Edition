-- QCE optimization hook for /lua/victory.lua
-- Uses O(1)-alloc GetCurrentUnits fast-path before falling back to GetListOfUnits only when 0 built units exist.
do
    local QCE_GetCurrentUnits = moho.aibrain_methods.GetCurrentUnits
    local QCE_GetListOfUnits = moho.aibrain_methods.GetListOfUnits

    local function HasValidVictoryUnits(brain, categoryCheck)
        if QCE_GetCurrentUnits(brain, categoryCheck) > 0 then
            return true
        end
        local validunits = QCE_GetListOfUnits(brain, categoryCheck, false)
        return validunits[1] ~= nil
    end

    function CheckVictory(ScenarioInfo)
        local categoryCheck = false
        local victoryTime = false

        if ScenarioInfo.Options.Victory == 'demoralization' then
            categoryCheck = categories.COMMAND
        elseif ScenarioInfo.Options.Victory == 'decapitation' then
            categoryCheck = categories.COMMAND + categories.SUBCOMMANDER
        elseif ScenarioInfo.Options.Victory == 'team_assassination' then
            categoryCheck = categories.COMMAND
        elseif ScenarioInfo.Options.Victory == 'domination' then
            categoryCheck = categories.ENGINEER + categories.FACTORY + categories.MOBILEBUILDERONLY + categories.SUPREMACY - categories.CARRIER - categories.HEAVYWALLGATE - categories.RESEARCHCENTRE - categories.NONSUPREMACY
        elseif ScenarioInfo.Options.Victory == 'eradication' then
            categoryCheck = categories.ALLUNITS - categories.WALL
        else
            categoryCheck = false
        end

        if categoryCheck and ScenarioInfo.Options.TimeLimitSetting ~= "0" then
            victoryTime = tonumber(ScenarioInfo.Options.TimeLimitSetting) * 60
            ScenarioInfo.VictoryTime = victoryTime
            LOG("*AI DEBUG Launching CheckVictory for " .. repr(ScenarioInfo.Options.Victory) .. " and " .. repr(victoryTime) .. " Seconds Time Limit")
        else
            ScenarioInfo.VictoryTime = false
            LOG("*AI DEBUG Launching CheckVictory for " .. repr(ScenarioInfo.Options.Victory))
        end

        local potentialWinners = {}
        local WaitTicks = coroutine.yield
        local IsAlly = IsAlly
        local BRAINS = ArmyBrains

        while categoryCheck do
            WaitTicks(200)

            local stillAlive = {}
            local counter = 0

            if ScenarioInfo.Options.Victory == 'team_assassination' then
                local teamStatus = {}

                for index, brain in BRAINS do
                    if not ArmyIsOutOfGame(brain.ArmyIndex) and not ArmyIsCivilian(brain.ArmyIndex) then
                        if HasValidVictoryUnits(brain, categoryCheck) then
                            for _, otherBrain in BRAINS do
                                if IsAlly(brain.ArmyIndex, otherBrain.ArmyIndex) then
                                    teamStatus[otherBrain.ArmyIndex] = (teamStatus[otherBrain.ArmyIndex] or 0) + 1
                                end
                            end
                        end
                    end
                end

                for index, brain in BRAINS do
                    if not ArmyIsOutOfGame(brain.ArmyIndex) and not ArmyIsCivilian(brain.ArmyIndex) then
                        if teamStatus[brain.ArmyIndex] and teamStatus[brain.ArmyIndex] > 0 then
                            counter = counter + 1
                            stillAlive[counter] = brain
                        else
                            local killUnits = brain:GetListOfUnits(categories.ALLUNITS, false)
                            for _, unit in killUnits do
                                unit:Kill()
                            end
                            brain:OnDefeat()
                            CallEndGame(false, true)
                            ArmyBrains[index] = nil
                        end
                    end
                end
            else
                for index, brain in BRAINS do
                    if not ArmyIsOutOfGame(brain.ArmyIndex) and not ArmyIsCivilian(brain.ArmyIndex) then
                        if not HasValidVictoryUnits(brain, categoryCheck) then
                            local killacu = brain:GetListOfUnits(categories.ALLUNITS, false)
                            for _, unit in killacu do
                                unit:Kill()
                            end
                            brain:OnDefeat()
                            CallEndGame(false, true)
                            ArmyBrains[index] = nil
                        else
                            counter = counter + 1
                            stillAlive[counter] = brain
                        end
                    end
                end
            end

            if table.empty(stillAlive) then
                CallEndGame(true, false)
                return
            end

            local win = true
            local draw = true

            for index, brain in stillAlive do
                for index2, other in stillAlive do
                    if index ~= index2 then
                        if not brain.RequestingAlliedVictory or not IsAlly(brain.ArmyIndex, other.ArmyIndex) then
                            win = false
                            break
                        end
                    end
                end
                if not brain.OfferingDraw then
                    draw = false
                end
                if not win then
                    break
                end
            end

            if win then
                if table.equal(stillAlive, potentialWinners) then
                    if GetGameTimeSeconds() > victoryTime then
                        for index, brain in stillAlive do
                            brain:OnVictory()
                        end
                        CallEndGame(true, true)
                        return
                    end
                else
                    victoryTime = GetGameTimeSeconds() + 15
                    potentialWinners = stillAlive
                end
            elseif draw or (victoryTime and GetGameTimeSeconds() > victoryTime) then
                for index, brain in stillAlive do
                    brain:OnDraw()
                end
                CallEndGame(true, true)
                return
            else
                potentialWinners = {}
                if victoryTime and (GetGameTimeSeconds() + 300) > victoryTime then
                    PrintText('The game will end in ' .. repr(math.floor(victoryTime - GetGameTimeSeconds())) .. ' seconds', 18, 'ffffffff', 4, 'center')
                end
            end
        end
    end
end
