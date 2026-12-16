-- QCE optimization hook for /mods/BlackOpsUnleashed/units/BSL0010/BSL0010_Script.lua
-- 1. Replaces 11-tick emitter create/destroy churn with persistent emitters kept alive while Lambda is active.
-- 2. Cleans up emitters on disable/destroy and guards loop with `not self.Dead`.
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

    local QCEBSL0010 = BSL0010
    BSL0010 = ClassUnit(QCEBSL0010) {
        OnScriptBitClear = function(self, bit)
            StopLambdaFx(self)
            QCEBSL0010.OnScriptBitClear(self, bit)
        end,

        OnDestroy = function(self)
            StopLambdaFx(self)
            QCEBSL0010.OnDestroy(self)
        end,

        WatchConsumption = function(self)
            local aiBrain = self:GetAIBrain()

            StartLambdaFx(self)

            while not self.Dead do
                WaitTicks(11)
                if self.Dead then
                    break
                end

                if GetResourceConsumed(self) ~= 1 and GetEconomyStored(aiBrain, 'Energy') < 1 then
                    self.Lambda1:Disable()
                    self:SetMaintenanceConsumptionInactive()
                    StopLambdaFx(self)
                    self.ConsumptionThread = nil
                    self:OnScriptBitClear(7)
                    return
                end
            end

            StopLambdaFx(self)
            self.ConsumptionThread = nil
        end,
    }
    TypeClass = BSL0010
end
