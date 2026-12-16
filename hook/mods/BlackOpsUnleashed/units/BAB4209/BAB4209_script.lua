-- QCE optimization hook for /mods/BlackOpsUnleashed/units/BAB4209/BAB4209_script.lua
-- Replaces ResourceThread <-> EconomyWaitUnit ForkThread ping-pong (which leaked into self.Trash every 2s) with a single loop.
do
    local GetEconomyStored = moho.aibrain_methods.GetEconomyStored
    local WaitTicks = coroutine.yield

    BAB4209.ResourceThread = function(self)
        local aiBrain = self:GetAIBrain()
        local active = true
        while not self.Dead do
            local energy = GetEconomyStored(aiBrain, 'Energy')
            if active then
                if energy <= 10 then
                    self:SetScriptBit('RULEUTC_ShieldToggle', false)
                    active = false
                end
            else
                if energy >= 3000 then
                    self:SetScriptBit('RULEUTC_ShieldToggle', true)
                    active = true
                end
            end
            WaitTicks(20)
        end
    end
end
