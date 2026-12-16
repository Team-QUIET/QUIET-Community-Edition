-- QCE optimization & bugfix hook for /lua/ui/game/economy.lua
-- 1. Fetches GetEconomyTotals() and GetSimTicksPerSecond() once per beat and shares them across Mass and Energy updates.
-- 2. Fixes ShowUIWarnings scale bug (base passed percentage `effVal` 0..100+ to thresholds expecting ratio 0.25..2.0).
do
    function ConfigureBeatFunction()
        local function fmtnum(n)
            return math.round(math.clamp(n, 0, 99999999))
        end

        local function getGetRateColour(warnFull, blink)
            local blinkyFlag = true
            local blinkyCounter = 0

            if warnFull then
                return function(rateVal, storedVal, maxStorageVal)
                    local fractionFull = maxStorageVal > 0 and (storedVal / maxStorageVal) or 0
                    if rateVal < 0 then
                        if storedVal > 0 then
                            return 'yellow'
                        else
                            return 'red'
                        end
                    end
                    if fractionFull >= 1 and blink then
                        blinkyCounter = blinkyCounter + 1
                        if blinkyCounter > 100 then
                            return 'ffffffff'
                        end
                        blinkyFlag = not blinkyFlag
                        return blinkyFlag and 'ff404040' or 'ffffffff'
                    else
                        blinkyCounter = 0
                    end
                    return 'ffb7e75f'
                end
            else
                return function(rateVal, storedVal, maxStorageVal)
                    local fractionFull = maxStorageVal > 0 and (storedVal / maxStorageVal) or 0
                    if rateVal < 0 then
                        if storedVal <= 0 then
                            return 'red'
                        end
                        if fractionFull < 0.2 and blink then
                            blinkyFlag = not blinkyFlag
                            return blinkyFlag and 'ff404040' or 'ffffffff'
                        end
                        return 'yellow'
                    end
                    return 'ffb7e75f'
                end
            end
        end

        local function getResourceUpdateFunction(rType, vState, resGUI)
            local resourceType = rType
            local viewState = vState

            local storageBar = resGUI.storageBar
            local curStorage = resGUI.curStorage
            local maxStorage = resGUI.maxStorage
            local incomeTxt = resGUI.income
            local expenseTxt = resGUI.expense
            local rateTxt = resGUI.rate
            local warningBG = resGUI.warningBG
            local reclaimDelta = resGUI.reclaimDelta
            local reclaimTotal = resGUI.reclaimTotal

            local econ_warnings = Prefs.GetOption('econ_warnings')
            local warnOnResourceFull = resourceType == "MASS" and econ_warnings
            local getRateColour = getGetRateColour(warnOnResourceFull, econ_warnings)

            local ShowUIWarnings
            if not econ_warnings then
                ShowUIWarnings = function() end
            elseif warnOnResourceFull then
                ShowUIWarnings = function(effRatio, storedVal, maxStorageVal)
                    if maxStorageVal > 0 and (storedVal / maxStorageVal) > 0.8 then
                        if effRatio > 2.0 then
                            warningBG:SetToState('red')
                        elseif effRatio > 1.0 then
                            warningBG:SetToState('yellow')
                        elseif effRatio < 1.0 then
                            warningBG:SetToState('hide')
                        end
                    else
                        warningBG:SetToState('hide')
                    end
                end
            else
                ShowUIWarnings = function(effRatio, storedVal, maxStorageVal)
                    if maxStorageVal > 0 and (storedVal / maxStorageVal) < 0.2 then
                        if effRatio < 0.25 then
                            warningBG:SetToState('red')
                        elseif effRatio < 0.75 then
                            warningBG:SetToState('yellow')
                        elseif effRatio > 1.0 then
                            warningBG:SetToState('hide')
                        end
                    else
                        warningBG:SetToState('hide')
                    end
                end
            end

            local lastReclaimTotal = 0
            local lastReclaimRate = 0

            return function(econData, simFrequency)
                local totalReclaimed = econData.reclaimed[resourceType]
                local thisTick = totalReclaimed - lastReclaimTotal
                lastReclaimTotal = totalReclaimed

                local reclaimRate = thisTick * simFrequency
                reclaimDelta:SetText('+' .. fmtnum(reclaimRate))
                reclaimTotal:SetText(fmtnum(totalReclaimed))

                local maxStorageVal = econData.maxStorage[resourceType]
                local storedVal = econData.stored[resourceType]

                storageBar:SetRange(0, maxStorageVal)
                storageBar:SetValue(storedVal)

                curStorage:SetText(math.round(storedVal))
                maxStorage:SetText(math.round(maxStorageVal))

                local incomeVal = econData.income[resourceType]
                local incomeSec = math.max(0, incomeVal * simFrequency)
                local generatedIncome = incomeSec - lastReclaimRate

                local expense
                if storedVal > 0.5 then
                    expense = econData.lastUseActual[resourceType] * simFrequency
                else
                    expense = econData.lastUseRequested[resourceType] * simFrequency
                end

                incomeTxt:SetText(string.format("+%d", fmtnum(generatedIncome)))
                expenseTxt:SetText(string.format("-%d", fmtnum(expense)))

                lastReclaimRate = reclaimRate

                local rateVal = incomeSec - expense
                local effRatio
                local effVal
                if expense == 0 then
                    effRatio = incomeSec
                    effVal = incomeSec * 100
                else
                    effRatio = incomeSec / expense
                    effVal = math.round(effRatio * 100)
                end

                if States[viewState] == 2 then
                    rateTxt:SetText(string.format("%d%%", math.min(effVal, 100)))
                else
                    rateTxt:SetText(string.format("%+d", rateVal))
                end

                rateTxt:SetColor(getRateColour(rateVal, storedVal, maxStorageVal))

                if not UIState then
                    return
                end

                ShowUIWarnings(effRatio, storedVal, maxStorageVal)
            end
        end

        local massUpdateFunction = getResourceUpdateFunction('MASS', 'massViewState', GUI.mass)
        local energyUpdateFunction = getResourceUpdateFunction('ENERGY', 'energyViewState', GUI.energy)

        _BeatFunction = function()
            local econData = GetEconomyTotals()
            local simFrequency = GetSimTicksPerSecond()
            massUpdateFunction(econData, simFrequency)
            energyUpdateFunction(econData, simFrequency)
        end
    end
end
