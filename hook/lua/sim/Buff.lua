-- QCE optimization hook for /lua/sim/Buff.lua
-- 1. Lazily allocates data.Trash only when def.Effects exists (avoids TrashBag alloc on AI/vet/adjacency buffs).
-- 2. Tracks duration BuffWorkThread per buff data table to prevent zombie timers removing refreshed buffs.
-- 3. Hoists BuffCalculate out of weapon loops, fixes undeclared global `val` in RegenPercent, calls FloatingEntityText
--    synchronously, and restarts ShieldHealth regen without leaking dead threads into Owner.Trash.

function ApplyBuff(unit, buffName, instigator)
    if not unit or unit.Dead or not unit.Buffs.BuffTable or not buffName then
        return
    end

    local BuffDialog = ScenarioInfo.BuffDialog
    local bp = __blueprints[unit.BlueprintID]
    local def = Buffs[buffName]

    if not def then
        error("*ERROR: Tried to add a buff that doesn't exist! Name: " .. buffName, 2)
        return
    end

    if def.EntityCategory and not def.ParsedEntityCategory then
        def.ParsedEntityCategory = LOUDPARSE(def.EntityCategory)
    end

    if def.ParsedEntityCategory then
        if not LOUDENTITY(def.ParsedEntityCategory, unit) then
            return
        end
    end

    if def.BuffCheckFunction then
        if not def:BuffCheckFunction(unit, bp, nil) then
            return
        end
    end

    local BuffType = def.BuffType
    local ubt = unit.Buffs.BuffTable

    if def.Stacks == 'REPLACE' and ubt[BuffType] then
        for key, _ in ubt[BuffType] do
            RemoveBuff(unit, key, true)
        end
    end

    if def.Stacks == 'IGNORE' and ubt[BuffType] and not LOUDEMPTY(ubt[BuffType]) then
        return
    end

    local newbuff = false
    local typeTbl = ubt[BuffType]
    local data = typeTbl and typeTbl[buffName]

    if not data then
        -- Lazily allocate TrashBag only if visual effects are attached.
        data = { Count = 0 }
        newbuff = true
    end

    local uaffects = unit.Buffs.Affects

    if BuffDialog then
        LOG("*AI DEBUG Applying " .. buffName .. " to " .. repr(bp.Description) .. " " .. unit.EntityID)
    end

    if def.Affects then
        local buffcheck = true
        for k, v in def.Affects do
            buffcheck = true
            if v.BuffCheckFunction then
                if not v:BuffCheckFunction(unit, bp, nil) then
                    buffcheck = false
                    continue
                end
            end

            if buffcheck and k ~= 'Health' and k ~= 'Energy' and k ~= 'FuelRatio' then
                data.Count = data.Count + 1

                if not uaffects[k] then
                    uaffects[k] = {}
                end

                if not uaffects[k][buffName] then
                    local affectdata = { Count = 1 }
                    for buffkey, buffval in v do
                        if buffkey ~= 'BuffCheckFunction' then
                            affectdata[buffkey] = buffval
                        end
                    end
                    uaffects[k][buffName] = affectdata
                else
                    uaffects[k][buffName].Count = uaffects[k][buffName].Count + 1
                end
            end
        end
    end

    if newbuff and def.Effects then
        local CreateAttachedEmitter = CreateAttachedEmitter
        if not data.Trash then
            data.Trash = TrashBag()
        end
        local dataTrash = data.Trash
        local fxScale = def.EffectsScale
        local unitArmy = unit.Army
        for _, fx in def.Effects do
            local bufffx = CreateAttachedEmitter(unit, 0, unitArmy, fx)
            if fxScale then
                bufffx:ScaleEmitter(fxScale)
            end
            if data.Count < 1 then
                data.Count = 1
            end
            TrashAdd(dataTrash, bufffx)
        end
    end

    instigator = instigator or unit

    if data.Count > 0 then
        if not ubt[BuffType] then
            ubt[BuffType] = {}
        end
        ubt[BuffType][buffName] = data

        if def.OnApplyBuff then
            def:OnApplyBuff(unit, instigator)
        end
    end

    if def.Duration and def.Duration > 0 then
        local durationTicks = (def.Duration * 10) + 1
        BuffAffectUnit(unit, buffName, instigator, false)

        if data.Count > 0 then
            if def.Stacks == 'STACKS' and not newbuff then
                -- Independent per-stack timer for stacking duration buffs; guards against stale buff table.
                unit:ForkThread(BuffWorkThread, buffName, instigator, data, durationTicks, false)
            else
                data.ExpireTick = GetGameTick() + durationTicks
                if not data.WorkThread then
                    data.WorkThread = unit:ForkThread(BuffWorkThread, buffName, instigator, data, durationTicks, true)
                end
            end
        end
    else
        BuffAffectUnit(unit, buffName, instigator, false)
    end

    if BuffDialog then
        LOG("*AI DEBUG BUFF Unit " .. unit:GetBlueprint().Description .. " after applying buffs is " .. repr(unit.Buffs))
    end
end

function BuffWorkThread(unit, buffName, instigator, data, durationTicks, removeAll)
    local WaitTicks = WaitTicks
    local BeenDestroyed = BeenDestroyed

    if data then
        if removeAll then
            while not BeenDestroyed(unit) do
                local wait = (data.ExpireTick or 0) - GetGameTick()
                if wait >= 1 then
                    WaitTicks(math.floor(wait))
                else
                    break
                end
            end
            data.WorkThread = nil
            local def = Buffs[buffName]
            if not BeenDestroyed(unit) and def then
                local typeTbl = unit.Buffs and unit.Buffs.BuffTable and unit.Buffs.BuffTable[def.BuffType]
                if typeTbl and typeTbl[buffName] == data then
                    RemoveBuff(unit, buffName, true)
                end
            end
        else
            WaitTicks(durationTicks or ((Buffs[buffName].Duration * 10) + 1))
            local def = Buffs[buffName]
            if not BeenDestroyed(unit) and def then
                local typeTbl = unit.Buffs and unit.Buffs.BuffTable and unit.Buffs.BuffTable[def.BuffType]
                if typeTbl and typeTbl[buffName] == data then
                    RemoveBuff(unit, buffName)
                end
            end
        end
    else
        -- Legacy direct caller fallback (3-arg signature)
        local buffTable = Buffs[buffName]
        local Duration = (buffTable.Duration * 10) + 1
        if not BeenDestroyed(unit) then
            BuffAffectUnit(unit, buffName, instigator, false)
            WaitTicks(Duration)
        end
        if not BeenDestroyed(unit) and unit.Buffs.BuffTable[buffTable.BuffType] and unit.Buffs.BuffTable[buffTable.BuffType][buffName] then
            RemoveBuff(unit, buffName)
        end
    end
end

function BuffAffectUnit(unit, buffName, instigator, afterRemove)
    local BuffDialog = ScenarioInfo.BuffDialog
    local buffDef = Buffs[buffName]
    local buffAffects = buffDef.Affects
    local BuffCalculate = BuffCalculate

    if buffDef.OnBuffAffect and not afterRemove then
        buffDef:OnBuffAffect(unit, instigator)
    end

    if not instigator then
        instigator = unit
    end

    if BuffDialog then
        LOG("*AI DEBUG BUFF Affecting unit " .. repr(unit:GetBlueprint().Description) .. " with Buff " .. buffName .. " from " .. repr(instigator:GetBlueprint().Description) .. " Duration " .. repr(buffDef.Duration))
    end

    local GetHealth = GetHealth
    local unitBp = __blueprints[unit.BlueprintID]

    for atype, vals in buffAffects do
        if atype == 'Health' then
            local health = GetHealth(unit)
            local val = ((buffAffects.Health.Add or 0) + health) * (buffAffects.Health.Mult or 1)
            local healthadj = val - health

            if healthadj < 0 then
                unit:DoTakeDamage(instigator, -1 * healthadj, false, 'Normal')
            else
                AdjustHealth(unit, instigator, healthadj)
            end

        elseif atype == 'FuelRatio' then
            local unitfuel = GetFuelRatio(unit)
            if unitfuel > -1 then
                local val = math.min((unitfuel + (buffAffects.FuelRatio.Add or 0)) * (buffAffects.FuelRatio.Mult or 1), 1)
                SetFuelRatio(unit, val)
                RequestRefreshUI(unit)
            end

        elseif atype == 'MaxHealth' then
            local unitbphealth = unitBp.Defense.MaxHealth or 1
            local val = BuffCalculate(unit, buffName, 'MaxHealth', unitbphealth)
            local oldmax = GetMaxHealth(unit)

            SetMaxHealth(unit, val)

            if not vals.DoNoFill then
                if val > oldmax then
                    AdjustHealth(unit, instigator, val - oldmax)
                else
                    SetHealth(unit, instigator, math.min(GetHealth(unit), GetMaxHealth(unit)))
                end
            end

        elseif atype == 'Regen' then
            local bpregn = unitBp.Defense.RegenRate or 0
            local val = BuffCalculate(unit, buffName, 'Regen', bpregn)

            SetRegenRate(unit, val)
            SetStat(unit, 'REGEN', val)
            unit.CurrentRegenRate = val
            RequestRefreshUI(unit)

        elseif atype == 'RegenPercent' then
            local bpregn = unitBp.Defense.RegenRate or 0
            local vetregn = BuffCalculate(unit, nil, 'Regen', bpregn) - bpregn
            local val

            if afterRemove then
                val = BuffCalculate(unit, nil, 'Regen', bpregn)
            else
                val = BuffCalculate(unit, buffName, 'RegenPercent', bpregn + vetregn)
            end

            SetRegenRate(unit, val)
            SetStat(unit, 'REGEN', val)
            unit.CurrentRegenRate = val
            RequestRefreshUI(unit)

        elseif atype == 'MoveMult' then
            local val = BuffCalculate(unit, buffName, 'MoveMult', 1)
            SetSpeedMult(unit, val)
            SetAccMult(unit, val)
            SetTurnMult(unit, val)

        elseif atype == 'SpeedMult' then
            local val = BuffCalculate(unit, buffName, 'SpeedMult', 1)
            SetSpeedMult(unit, val)

        elseif atype == 'AccelMult' then
            local val = BuffCalculate(unit, buffName, 'AccelMult', 1)
            SetAccMult(unit, val)

        elseif atype == 'TurnMult' then
            local val = BuffCalculate(unit, buffName, 'TurnMult', 1)
            SetTurnMult(unit, val)

        elseif atype == 'VisionRadius' then
            local val = BuffCalculate(unit, buffName, 'VisionRadius', unitBp.Intel.VisionRadius or 0)
            if val > 0 then
                SetIntelRadius(unit, 'Vision', val)
                SetStat(unit, 'VISION', val)
            end

        elseif atype == 'WaterVisionRadius' then
            local val = BuffCalculate(unit, buffName, 'WaterVisionRadius', unitBp.Intel.WaterVisionRadius or 0)
            if val > 0 then
                SetIntelRadius(unit, 'WaterVision', val)
                SetStat(unit, 'WATERVISION', val)
                EnableIntel(unit, 'WaterVision')
            end

        elseif atype == 'RadarRadius' then
            local val = BuffCalculate(unit, buffName, 'RadarRadius', unitBp.Intel.RadarRadius or 0)
            if val > 0 then
                if not unit:IsIntelEnabled('Radar') then
                    unit:InitIntel(unit.Army, 'Radar', val)
                    EnableIntel(unit, 'Radar')
                else
                    SetIntelRadius(unit, 'Radar', val)
                    EnableIntel(unit, 'Radar')
                end
            else
                DisableIntel(unit, 'Radar')
            end

        elseif atype == 'SonarRadius' then
            local val = BuffCalculate(unit, buffName, 'SonarRadius', unitBp.Intel.SonarRadius or 0)
            if val > 0 then
                if not unit:IsIntelEnabled('Sonar') then
                    unit:InitIntel(unit.Army, 'Sonar', val)
                    EnableIntel(unit, 'Sonar')
                else
                    SetIntelRadius(unit, 'Sonar', val)
                    EnableIntel(unit, 'Sonar')
                end
            else
                DisableIntel(unit, 'Sonar')
            end

        elseif atype == 'OmniRadius' then
            local val = BuffCalculate(unit, buffName, 'OmniRadius', unitBp.Intel.OmniRadius or 0)
            if val > 0 then
                if not unit:IsIntelEnabled('Omni') then
                    unit:InitIntel(unit.Army, 'Omni', val)
                    EnableIntel(unit, 'Omni')
                else
                    SetIntelRadius(unit, 'Omni', val)
                    EnableIntel(unit, 'Omni')
                end
            else
                DisableIntel(unit, 'Omni')
            end

        elseif atype == 'BuildRate' then
            local val = BuffCalculate(unit, buffName, 'BuildRate', unitBp.Economy.BuildRate or 1)
            SetBuildRate(unit, val)

        elseif atype == 'EnergyStorage' then
            local val = BuffCalculate(unit, buffName, 'EnergyStorage', unitBp.Economy.StorageEnergy or 1)
            local brain = GetAIBrain(unit)
            brain:GiveStorage('ENERGY', val)
            brain:GiveResource('Energy', val)

        elseif atype == 'MassStorage' then
            local val = BuffCalculate(unit, buffName, 'MassStorage', unitBp.Economy.StorageMass or 1)
            local brain = GetAIBrain(unit)
            brain:GiveStorage('MASS', val)
            brain:GiveResource('Mass', val - 1)

        elseif atype == 'EnergyActive' then
            local val = BuffCalculate(unit, buffName, 'EnergyActive', 1)
            if val ~= 1 then
                unit.EnergyBuildAdjMod = val
            else
                unit.EnergyBuildAdjMod = nil
            end
            unit:UpdateConsumptionValues()

        elseif atype == 'MassActive' then
            local val = BuffCalculate(unit, buffName, 'MassActive', 1)
            if val ~= 1 then
                unit.MassBuildAdjMod = val
            else
                unit.MassBuildAdjMod = nil
            end
            unit:UpdateConsumptionValues()

        elseif atype == 'EnergyMaintenance' then
            local val = BuffCalculate(unit, buffName, 'EnergyMaintenance', 1)
            if val ~= 1 then
                unit.EnergyMaintAdjMod = val
            else
                unit.EnergyMaintAdjMod = nil
            end
            unit:UpdateConsumptionValues()

        elseif atype == 'MassMaintenance' then
            local val = BuffCalculate(unit, buffName, 'MassMaintenance', 1)
            if val ~= 1 then
                unit.MassMaintAdjMod = val
            else
                unit.MassMaintAdjMod = nil
            end
            unit:UpdateConsumptionValues()

        elseif atype == 'EnergyProduction' then
            local val = BuffCalculate(unit, buffName, 'EnergyProduction', 1)
            if val ~= 1 then
                unit.EnergyProdAdjMod = val
            else
                unit.EnergyProdAdjMod = nil
            end
            unit:UpdateProductionValues()

        elseif atype == 'MassProduction' then
            local val = BuffCalculate(unit, buffName, 'MassProduction', 1)
            if val ~= 1 then
                unit.MassProdAdjMod = val
            else
                unit.MassProdAdjMod = nil
            end
            unit:UpdateProductionValues()

        elseif atype == 'EnergyWeapon' then
            local val = BuffCalculate(unit, buffName, 'EnergyWeapon', 1)
            local notified = false

            for i = 1, unit:GetWeaponCount() do
                local wep = unit:GetWeapon(i)
                if wep:WeaponUsesEnergy() then
                    if not notified and unit.EntityID then
                        notified = true
                        FloatingEntityText(unit.EntityID, 'Energy Req now ' .. math.floor(val * 100) .. "%")
                    end
                    if val ~= 1 then
                        wep.AdjEnergyMod = val
                    else
                        wep.AdjEnergyMod = nil
                    end
                end
            end

        elseif atype == 'RateOfFire' then
            local val = BuffCalculate(unit, buffName, 'RateOfFire', 1)
            if val > 0 then
                local invVal = 1 / val
                for i = 1, unit:GetWeaponCount() do
                    local wep = unit:GetWeapon(i)
                    local weprof = wep.bp.RateOfFire
                    if weprof and weprof > 0 then
                        wep:ChangeRateOfFire(weprof * invVal)
                    end
                end
            end

        elseif atype == 'ShieldRegeneration' then
            if unit.MyShield then
                local val = BuffCalculate(unit, buffName, 'ShieldRegeneration', 1)
                local regenrate = unitBp.Defense.Shield.ShieldRegenRate or 1
                unit.MyShield:SetShieldRegenRate(val * regenrate)
                SetStat(unit, 'SHIELDREGEN', val * regenrate)
            end

        elseif atype == 'ShieldSize' then
            if unit.MyShield then
                local val = BuffCalculate(unit, buffName, 'ShieldSize', 1)
                local shieldsize = unitBp.Defense.Shield.ShieldSize or 1
                unit.MyShield:SetSize(val * shieldsize)
                if unit.MyShield:IsOn() then
                    unit.MyShield:RemoveShield()
                    unit.MyShield:CreateShieldMesh()
                end
            end

        elseif atype == 'ShieldHealth' then
            if unit.MyShield then
                local val = BuffCalculate(unit, buffName, 'ShieldHealth', 1)
                local shieldhealth = unitBp.Defense.Shield.ShieldMaxHealth or 1
                local shield = unit.MyShield

                SetMaxHealth(shield, val * shieldhealth)
                SetStat(unit, 'SHIELDHP', val * shieldhealth)
                SetShieldRatio(shield.Owner, shield:GetHealth() / shield:GetMaxHealth())

                if unit.EntityID then
                    FloatingEntityText(unit.EntityID, 'Max Health now ' .. math.floor(GetMaxHealth(shield) or 0) .. " Size is " .. math.floor(shield.Size or 0) .. "  Regen is " .. math.floor(shield.RegenRate or 0))
                end

                if not shield.Dead and (shield.RegenRate or 0) > 0 then
                    shield.RegenResumeTick = GetGameTick() + 10 + ((shield.RegenStartTime or 0) * 10)
                    if not shield.RegenThread then
                        shield.RegenThread = ForkThread(shield.RegenStartThread, shield)
                    end
                end
            end

        elseif atype == 'Stun' and not afterRemove then
            unit:SetStunned(buffDef.Duration or 1, instigator)
            if unit.Anims then
                for _, manip in unit.Anims do
                    manip:SetRate(0)
                end
            end

        elseif atype == 'WeaponsEnable' then
            local _, bool = BuffCalculate(unit, buffName, 'WeaponsEnable', 0, true)
            for i = 1, unit:GetWeaponCount() do
                unit:GetWeapon(i):SetWeaponEnabled(bool)
            end

        elseif atype == 'Damage' then
            for i = 1, unit:GetWeaponCount() do
                local wep = unit:GetWeapon(i)
                local wepbp = wep.bp
                if wepbp.Label ~= 'DeathWeapon' and wepbp.Label ~= 'DeathImpact' then
                    local val = BuffCalculate(unit, buffName, 'Damage', wepbp.Damage)
                    if val >= (math.abs(val) + 0.5) then
                        val = math.ceil(val)
                    else
                        val = math.floor(val)
                    end
                    wep:ChangeDamage(val)
                end
            end

        elseif atype == 'DamageRadius' then
            for i = 1, unit:GetWeaponCount() do
                local wep = unit:GetWeapon(i)
                local val = BuffCalculate(unit, buffName, 'DamageRadius', wep.bp.DamageRadius)
                wep:SetDamageRadius(val)
            end

        elseif atype == 'FiringRandomness' then
            local val = BuffCalculate(unit, buffName, 'FiringRandomness', 1)
            for i = 1, unit:GetWeaponCount() do
                local wep = unit:GetWeapon(i)
                wep:SetFiringRandomness(wep.bp.FiringRandomness * val)
            end

        elseif atype == 'MaxRadius' then
            for i = 1, unit:GetWeaponCount() do
                local wep = unit:GetWeapon(i)
                local val = BuffCalculate(unit, buffName, 'MaxRadius', wep.bp.MaxRadius)
                wep:ChangeMaxRadius(val)
            end

        else
            WARN("*WARNING: Tried to apply a buff with an unknown affect type of " .. atype .. " for buff " .. buffName)
        end
    end
end

function RemoveBuff(unit, buffName, removeAllCounts, instigator)
    local BuffDialog = ScenarioInfo.BuffDialog
    local def = Buffs[buffName]
    local typeTbl = def and unit.Buffs and unit.Buffs.BuffTable and unit.Buffs.BuffTable[def.BuffType]
    local unitBuff = typeTbl and typeTbl[buffName]

    if unitBuff then
        if BuffDialog then
            LOG("*AI DEBUG BUFF Removing Buff " .. buffName .. " from " .. repr(unit:GetBlueprint().Description))
            LOG("*AI DEBUG BUFF before Removing " .. buffName .. " unit data is " .. repr(unit.Buffs))
        end

        local uaffects = unit.Buffs.Affects
        for atype, _ in def.Affects do
            local affectTbl = uaffects[atype]
            local affectEntry = affectTbl and affectTbl[buffName]
            if affectEntry then
                if removeAllCounts then
                    unitBuff.Count = unitBuff.Count - affectEntry.Count
                    affectEntry.Count = 0
                else
                    affectEntry.Count = affectEntry.Count - 1
                    unitBuff.Count = unitBuff.Count - 1
                end

                if affectEntry.Count <= 0 then
                    affectTbl[buffName] = nil
                end

                if LOUDEMPTY(affectTbl) then
                    uaffects[atype] = nil
                end
            end
        end

        if removeAllCounts or unitBuff.Count < 1 or not uaffects then
            if unitBuff.WorkThread then
                local wt = unitBuff.WorkThread
                unitBuff.WorkThread = nil
                if wt ~= CurrentThread() then
                    KillThread(wt)
                end
            end

            if unitBuff.Trash then
                TrashDestroy(unitBuff.Trash)
            end

            typeTbl[buffName] = nil

            if LOUDEMPTY(typeTbl) then
                unit.Buffs.BuffTable[def.BuffType] = nil
            end
        end

        if def.OnBuffRemove then
            def:OnBuffRemove(unit, instigator)
        end

        if def.Icon then
            local newTable = unit.Sync.Buffs
            table.removeByValue(newTable, buffName)
            unit.Sync.Buffs = LOUDCOPY(newTable)
        end

        BuffAffectUnit(unit, buffName, instigator, true)
    else
        return false
    end

    if BuffDialog then
        LOG("*AI DEBUG BUFF after Removing " .. buffName .. " unit data is " .. repr(unit))
    end

    return true
end

function PlayBuffEffect(unit, buffName, data)
    local def = Buffs[buffName]
    if not def or not def.Effects then
        return
    end

    if not data.Trash then
        data.Trash = TrashBag()
    end

    local CreateAttachedEmitter = CreateAttachedEmitter
    local dataTrash = data.Trash
    local unitTrash = unit.Trash
    local unitArmy = unit.Army
    local fxScale = def.EffectsScale

    for _, fx in def.Effects do
        local bufffx = CreateAttachedEmitter(unit, 0, unitArmy, fx)
        if fxScale then
            bufffx:ScaleEmitter(fxScale)
        end
        TrashAdd(dataTrash, bufffx)
        TrashAdd(unitTrash, bufffx)
    end
end
