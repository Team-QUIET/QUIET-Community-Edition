-- QCE optimization & fix hook for /mods/BrewLAN_LOUD/lua/RemoteViewing.lua
-- 1. Preserves QCE's OnKilled BeenDestroyed guard on Satellite.
-- 2. Strips unconditional LOG("*AI DEBUG ... " .. repr(self.RemoteViewingData)) spam.
-- 3. Uses KillThread on ResourceThread (avoiding :Destroy() leaks) and checks self.Dead in DisableResourceMonitor.
do
    local QuietPreviousRemoteViewing = RemoteViewing
    local EntityBeenDestroyed = moho.entity_methods.BeenDestroyed

    function RemoteViewing(SuperClass)
        local Previous = QuietPreviousRemoteViewing(SuperClass)
        return Class(Previous) {
            OnKilled = function(self, instigator, damageType, overkillRatio)
                SuperClass.OnKilled(self, instigator, damageType, overkillRatio)
                local data = self.RemoteViewingData
                if data then
                    if data.ResourceThread then
                        KillThread(data.ResourceThread)
                        data.ResourceThread = nil
                    end
                    local satellite = data.Satellite
                    data.Satellite = nil
                    if satellite and not EntityBeenDestroyed(satellite) then
                        satellite:DisableIntel('Vision')
                        satellite:Destroy()
                    end
                end
                self:SetMaintenanceConsumptionInactive()
            end,

            CreateVisibleEntity = function(self)
                local bp = self:GetBlueprint()
                local data = self.RemoteViewingData

                if not data.Satellite then
                    self:SetMaintenanceConsumptionInactive()
                end

                if not data.TargetUnit then
                    return
                end

                if data.DisableCounter == 0 and data.IntelButton then
                    if not data.Satellite or EntityBeenDestroyed(data.Satellite) then
                        self:SetMaintenanceConsumptionActive()

                        local spec = {
                            X = data.VisibleLocation[1],
                            Z = data.VisibleLocation[3],
                            Radius = bp.Intel.RemoteViewingRadius or 26,
                            LifeTime = bp.Intel.RemoteViewingLifetime or 90,
                            Omni = false,
                            Radar = false,
                            Vision = true,
                            Army = self:GetAIBrain():GetArmyIndex(),
                        }

                        data.Satellite = VizMarker(spec)
                        data.Satellite:AttachTo(data.TargetUnit, -1)
                        self.Trash:Add(data.Satellite)
                    else
                        self:SetMaintenanceConsumptionActive()
                        Warp(data.Satellite, data.VisibleLocation)
                        data.Satellite:DetachFrom()
                        data.Satellite:AttachTo(data.TargetUnit, -1)
                        data.Satellite:EnableIntel('Vision')
                    end

                    if data.ResourceThread then
                        KillThread(data.ResourceThread)
                        data.ResourceThread = nil
                    end

                    data.ResourceThread = ForkThread(self.DisableResourceMonitor, self)

                    if bp.Intel.Cooldown and bp.Intel.Cooldown > 0 then
                        if self.CooldownThread then
                            KillThread(self.CooldownThread)
                        end
                        self.CooldownThread = ForkThread(self.Cooldown, self, bp.Intel.Cooldown)
                    end
                end
            end,

            DisableResourceMonitor = function(self)
                local aiBrain = self:GetAIBrain()
                local data = self.RemoteViewingData

                WaitTicks(5)
                if self.Dead then
                    data.ResourceThread = nil
                    return
                end

                local fraction = self:GetResourceConsumed()
                while not self.Dead and fraction == 1 and data.Satellite and not EntityBeenDestroyed(data.Satellite) do
                    if self:AntiTeleportCheck(aiBrain, data.Satellite:GetPosition()) then
                        break
                    end
                    WaitTicks(5)
                    if self.Dead then
                        data.ResourceThread = nil
                        return
                    end
                    fraction = self:GetResourceConsumed()
                end

                if data.Satellite and not EntityBeenDestroyed(data.Satellite) then
                    data.Satellite:Destroy()
                    data.Satellite = nil
                    data.TargetUnit = nil
                    data.VisibleLocation = nil
                end

                if not self.Dead then
                    self:SetMaintenanceConsumptionInactive()
                end

                data.ResourceThread = nil
            end,

            OnDestroy = function(self)
                local data = self.RemoteViewingData
                if data and data.ResourceThread then
                    KillThread(data.ResourceThread)
                    data.ResourceThread = nil
                end
                if self.CooldownThread then
                    KillThread(self.CooldownThread)
                    self.CooldownThread = nil
                end
                Previous.OnDestroy(self)
            end,
        }
    end
end
