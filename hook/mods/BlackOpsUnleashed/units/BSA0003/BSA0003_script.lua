-- QCE optimization hook for /mods/BlackOpsUnleashed/units/BSA0003/BSA0003_script.lua
-- Replaces ResourceThread <-> EconomyWaitUnit ForkThread ping-pong with a single loop and fixes self.Brain nil race.
do
    local GetEconomyStored = moho.aibrain_methods.GetEconomyStored
    local WaitTicks = coroutine.yield

    BSA0003.ResourceThread = function(self)
        local aiBrain = self.Brain or self:GetAIBrain()
        while not self.Dead do
            if GetEconomyStored(aiBrain, 'Energy') <= 10 then
                self:Kill()
                return
            end
            WaitTicks(50)
        end
    end
end
