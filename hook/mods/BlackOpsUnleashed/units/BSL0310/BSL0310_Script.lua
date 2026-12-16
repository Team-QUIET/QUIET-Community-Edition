-- QCE optimization hook for /mods/BlackOpsUnleashed/units/BSL0310/BSL0310_Script.lua
-- 1. Replaces 11-tick emitter create/destroy churn with persistent emitters kept alive while Lambda is active.
-- 2. Fixes nil MaintenanceConsumptionPerSecondEnergy (missing `.Economy.`) that crashed on energy recovery.
-- 3. Cleans up emitters on disable/destroy and guards loop with `not self.Dead`.
do
    local GetEconomyStored = moho.aibrain_methods.GetEconomyStored
    local GetResourceConsumed = moho.unit_methods.GetResourceConsumed
    local WaitTicks = coroutine.yield

    local function StartLambdaFx(self)
        if self.Effects and self.Effects[1] then
            return
        end
        local fx = {}
        local army = self.Army
        local count = 0
        for _, v in self.LambdaEffects do
            count = count + 1
            fx[count] = CreateEmitterOnEntity(self, army, v):ScaleEmitter(0.9)
        end
        self.Effects = fx
    end

    local function StopLambdaFx(self)
        if self.Effects then
            for k, v in self.Effects do
                v:Destroy()
                self.Effects[k] = nil
            end
        end
    end

    local QCEBSL0310 = BSL0310
    BSL0310 = ClassUnit(QCEBSL0310) {
        OnScriptBitClear = function(self, bit)
            StopLambdaFx(self)
            QCEBSL0310.OnScriptBitClear(self, bit)
        end,

        OnDestroy = function(self)
            StopLambdaFx(self)
            QCEBSL0310.OnDestroy(self)
        end,

        WatchConsumption = function(self)
            local bp = __blueprints[self.BlueprintID]
            local MaintenanceConsumption = (bp and bp.Economy and bp.Economy.MaintenanceConsumptionPerSecondEnergy) or 0
            local aiBrain = self:GetAIBrain()
            local on = true

            StartLambdaFx(self)

            while not self.Dead do
                WaitTicks(11)
                if self.Dead then
                    break
                end

                if on and GetResourceConsumed(self) ~= 1 and GetEconomyStored(aiBrain, 'Energy') < 1 then
                    self.Lambda1:Disable()
                    self:SetMaintenanceConsumptionInactive()
                    self:RemoveToggleCap('RULEUTC_SpecialToggle')
                    StopLambdaFx(self)
                    on = false
                elseif not on and GetEconomyStored(aiBrain, 'Energy') > MaintenanceConsumption then
                    self.Lambda1:Enable()
                    self:SetMaintenanceConsumptionActive()
                    self:AddToggleCap('RULEUTC_SpecialToggle')
                    StartLambdaFx(self)
                    on = true
                end
            end

            StopLambdaFx(self)
            self.ConsumptionThread = nil
        end,
    }
    TypeClass = BSL0310
end
