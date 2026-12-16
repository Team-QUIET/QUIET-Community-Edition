-- QCE optimization hook for /mods/4DC/lua/CustomAbilities/4D_UnitPhasing/4D_UnitPhasing.lua
-- 1. Relaxes PhaseEconomyHeartBeat polling from 2-4 ticks to 10 ticks.
-- 2. Calls PhaseDisable synchronously and tracks PhaseEnable with a single non-leaking raw ForkThread.
do
    local QCEPreviousUnitPhasing = UnitPhasing
    local GetEconomyStored = moho.aibrain_methods.GetEconomyStored
    local WaitTicks = coroutine.yield

    function UnitPhasing(SuperClass)
        local Previous = QCEPreviousUnitPhasing(SuperClass)
        return Class(Previous) {
            PhaseEconomyHeartBeat = function(self)
                local cost = (self.BP and self.BP.Economy and self.BP.Economy.MaintenanceConsumptionPerSecondEnergy) or 0
                local aiBrain = self:GetAIBrain()

                while not self.Dead do
                    local econ = GetEconomyStored(aiBrain, 'Energy')
                    local attachedOrLoading = self:IsUnitState('Attached') or self:IsUnitState('TransportLoading')
                    if self.PhaseEnabled == true and self.PriorStatus == false and (econ < cost or attachedOrLoading) then
                        self.PriorStatus = true
                        self:PhaseDisable()
                    elseif self.PriorStatus == true and self.PhaseEnabled == false and econ > cost
                            and not attachedOrLoading and not self:IsUnitState('TransportUnloading') then
                        self.PriorStatus = false
                        self:StartPhaseEnable()
                    end
                    WaitTicks(10)
                end
            end,

            StartPhaseEnable = function(self)
                if self.QCEPhaseEnableThread then
                    KillThread(self.QCEPhaseEnableThread)
                end
                self.QCEPhaseEnableThread = ForkThread(self.PhaseEnable, self)
            end,

            OnScriptBitSet = function(self, bit)
                if bit == 7 then
                    self:StartPhaseEnable()
                end
                SuperClass.OnScriptBitSet(self, bit)
            end,

            OnScriptBitClear = function(self, bit)
                if bit == 7 then
                    if self.PriorStatus == true then
                        self.PriorStatus = false
                    end
                    self:PhaseDisable()
                end
                SuperClass.OnScriptBitClear(self, bit)
            end,

            PhaseEnable = function(self)
                WaitTicks(10)
                self.QCEPhaseEnableThread = nil
                if not self.Dead and self.PhaseEnabled ~= true and not self:IsUnitState('Attached') then
                    self:SetMesh(self.BP.Defense.Phasing.PhaseMesh, true)
                    self.PhaseEnabled = true
                    self:SetMaintenanceConsumptionActive()
                end
            end,

            PhaseDisable = function(self)
                if self.QCEPhaseEnableThread then
                    KillThread(self.QCEPhaseEnableThread)
                    self.QCEPhaseEnableThread = nil
                end
                if not self.Dead and self.PhaseEnabled ~= false then
                    self.PhaseEnabled = false
                    self:SetMaintenanceConsumptionInactive()
                    self:SetMesh(self.BP.Defense.Phasing.StandardMesh, true)
                end
            end,

            OnDestroy = function(self)
                if self.QCEPhaseEnableThread then
                    KillThread(self.QCEPhaseEnableThread)
                    self.QCEPhaseEnableThread = nil
                end
                if Previous.OnDestroy then
                    Previous.OnDestroy(self)
                end
            end,
        }
    end
end
