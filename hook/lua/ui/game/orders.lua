-- QCE optimization hook for /lua/ui/game/orders.lua
-- Preserves M28AI's GetOrderBitmapNames, CreateAltOrders, and M28Toggle hooks.
-- 1. Throttles OverChargeFrame to ~6.7 Hz and caches FindOCWeapon(bp) per blueprint.
-- 2. Fixes TacticalBtnText color bug (`info.nukeSiloStorageCount` -> `info.tacticalSiloStorageCount`).
-- 3. Replaces EnableEffect.OnFrame per-frame LazyVar closure allocations with numeric Height/Width updates.
-- 4. Throttles buttonText.OnFrame (Nuke/Tactical missile counts) to ~6.7 Hz instead of 60 FPS.
do
    local QCE_OCWeaponCache = {}
    local QCE_OCSound = nil

    local function FindOCWeaponCached(bp)
        local bpId = bp and bp.BlueprintId
        if not bpId then
            return FindOCWeapon(bp)
        end
        local cached = QCE_OCWeaponCache[bpId]
        if cached ~= nil then
            return cached ~= false and cached or nil
        end
        local found = FindOCWeapon(bp)
        QCE_OCWeaponCache[bpId] = found or false
        return found
    end

    local function QCE_TacticalBtnText(button)
        if not currentSelection or not currentSelection[1] or currentSelection[1]:IsDead() then
            return ''
        end
        if table.getsize(currentSelection) > 1 then
            button.buttonText:SetColor('fffff600')
            return '?'
        else
            local info = currentSelection[1]:GetMissileInfo()
            if info.tacticalSiloStorageCount == 0 then
                button.buttonText:SetColor('ffff7f00')
            else
                button.buttonText:SetColor('ffffffff')
            end
            return string.format('%d/%d', info.tacticalSiloStorageCount, info.tacticalSiloMaxStorageCount)
        end
    end

    local function QCE_OverChargeFrame(self, deltaTime)
        local acc = (self._qceOcAccum or 0.15) + deltaTime
        if acc < 0.15 then
            self._qceOcAccum = acc
            return
        end
        self._qceOcAccum = 0

        local unit = currentSelection and currentSelection[1]
        if not unit or unit.Dead or unit:IsDead() then
            return
        end

        local weapon = FindOCWeaponCached(unit:GetBlueprint())
        if not weapon then
            self:SetNeedsFrameUpdate(false)
            return
        end

        local econData = GetEconomyTotals()
        if econData["stored"]["ENERGY"] >= weapon.EnergyRequired and not unit:IsOverchargePaused() then
            if self:IsDisabled() then
                self:Enable()
                local army = unit:GetArmy()
                local now = GetGameTimeSeconds()
                if not lastOCTime[army] then
                    lastOCTime[army] = now - 2
                end
                if (now - lastOCTime[army]) > 1 then
                    if not QCE_OCSound then
                        QCE_OCSound = Sound({ Bank = 'XGG', Cue = 'Computer_Computer_Basic_Orders_01173' })
                    end
                    PlayVoice(QCE_OCSound)
                    lastOCTime[army] = now
                end
            end
        else
            if not self:IsDisabled() then
                self:Disable()
            end
        end
    end

    if defaultOrdersTable then
        if defaultOrdersTable.RULEUCC_Overcharge then
            defaultOrdersTable.RULEUCC_Overcharge.onframe = QCE_OverChargeFrame
        end
        if defaultOrdersTable.RULEUCC_Tactical then
            defaultOrdersTable.RULEUCC_Tactical.ButtonTextFunc = QCE_TacticalBtnText
        end
    end

    local QCE_OldAddOrder = AddOrder
    AddOrder = function(orderInfo, slot, batchMode)
        local checkbox = QCE_OldAddOrder(orderInfo, slot, batchMode)
        if not checkbox then
            return nil
        end

        if checkbox.EnableEffect then
            checkbox.EnableEffect.OnFrame = function(self, deltatime)
                local alpha
                if self.Incrimenting then
                    alpha = self.Alpha + (deltatime * 2)
                    if alpha > 1 then
                        alpha = 1
                        self.Incrimenting = false
                    end
                else
                    alpha = self.Alpha - (deltatime * 2)
                    if alpha < 0 then
                        alpha = 0
                        self.Incrimenting = true
                    end
                end
                local cbH = checkbox.Height()
                local dim = cbH + (cbH * alpha * 0.5)
                self.Height:Set(dim)
                self.Width:Set(dim)
                self.Alpha = alpha
                self:SetAlpha(alpha * 0.45)
            end
        end

        if checkbox.buttonText and orderInfo.ButtonTextFunc then
            local btnFunc = orderInfo.ButtonTextFunc
            checkbox.buttonText._qceAccum = 0
            checkbox.buttonText.OnFrame = function(self, delta)
                local acc = (self._qceAccum or 0) + delta
                if acc < 0.15 then
                    self._qceAccum = acc
                    return
                end
                self._qceAccum = 0
                self:SetText(btnFunc(checkbox))
            end
        end

        return checkbox
    end
end
