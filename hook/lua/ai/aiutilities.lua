-- QCE optimization hook for /lua/ai/aiutilities.lua
-- Hoists categories, buff imports, and per-army cheat buff name strings in ApplyCheatBuffs.
do
    local QCE_CAT_INSIGNIFICANT = categories.INSIGNIFICANTUNIT
    local QCE_CAT_SILO_EXCLUDE = (categories.NUKE + categories.ANTIMISSILE) * categories.SILO
    local QCE_CAT_ENGINEER = categories.ENGINEER
    local QCE_CAT_COMMAND = categories.COMMAND
    local QCE_BuffModule = import('/lua/sim/buff.lua')
    local QCE_ApplyBuff = QCE_BuffModule.ApplyBuff
    local QCE_RemoveBuff = QCE_BuffModule.RemoveBuff
    local QCE_CheatBuffNames = {}

    local function GetCheatBuffNames(armyIndex)
        local names = QCE_CheatBuffNames[armyIndex]
        if not names then
            names = {
                buildRate = 'CheatBuildRate' .. armyIndex,
                income = 'CheatIncome' .. armyIndex,
                intel = 'CheatIntel' .. armyIndex,
                all = 'CheatALL' .. armyIndex,
                cdrEnergy = 'CheatCDREnergyStorage' .. armyIndex,
                cdrMass = 'CheatCDRMassStorage' .. armyIndex,
                cdrOmni = 'CheatCDROmni' .. armyIndex,
            }
            QCE_CheatBuffNames[armyIndex] = names
        end
        return names
    end

    function ApplyCheatBuffs(unit)
        local LOUDENTITY = EntityCategoryContains

        -- Cheatbuffs are NOT applied to Insignificant units or NUKE/ANTI-NUKE silo units
        if not LOUDENTITY(QCE_CAT_INSIGNIFICANT, unit) and not LOUDENTITY(QCE_CAT_SILO_EXCLUDE, unit) then
            local aiBrain = GetAIBrain(unit)
            local armyIndex = aiBrain.ArmyIndex
            local names = GetCheatBuffNames(armyIndex)

            QCE_ApplyBuff(unit, names.buildRate)
            QCE_ApplyBuff(unit, names.income)

            if aiBrain.Personality == 'loud' then
                QCE_ApplyBuff(unit, names.intel)
                QCE_ApplyBuff(unit, names.all)
                QCE_ApplyBuff(unit, 'CheatMOBILE')

                if LOUDENTITY(QCE_CAT_ENGINEER, unit) then
                    QCE_ApplyBuff(unit, 'CheatENG')

                    if LOUDENTITY(QCE_CAT_COMMAND, unit) then
                        local outnumberratio = aiBrain.OutnumberedRatio
                        if outnumberratio and outnumberratio > 1 then
                            local storageMult = LOUDMAX(aiBrain.CheatValue - 1, 0) + (outnumberratio - 1)
                            Buffs[names.cdrEnergy].Affects.EnergyStorage.Mult = storageMult
                            Buffs[names.cdrMass].Affects.MassStorage.Mult = storageMult

                            QCE_ApplyBuff(unit, names.income)
                            QCE_ApplyBuff(unit, names.cdrEnergy)
                        end

                        QCE_ApplyBuff(unit, names.cdrOmni)

                        if outnumberratio and outnumberratio > 1 then
                            WaitTicks(450)
                            if not unit.Dead then
                                QCE_RemoveBuff(unit, names.cdrEnergy)
                                QCE_ApplyBuff(unit, names.cdrMass)
                            end
                        end
                    end
                end
            end
        end
    end
end
