-- QCE bugfix hook for /lua/aeonunits.lua
-- Guards AConstructionUnit.OnStopBuild against nil self.BuildEmitters (matching AeonFactoryUnit.OnStopBuild).
do
    local QCEAConstructionUnit = AConstructionUnit
    AConstructionUnit = ClassUnit(QCEAConstructionUnit) {
        OnStopBuild = function(self, unitBeingBuilt)
            if self.BuildEmitters then
                for _, emit in self.BuildEmitters do
                    emit:ScaleEmitter(0.01)
                end
            end

            if self.BuildProjectile then
                if self.BuildProjectile.Detached then
                    self.BuildProjectile:AttachTo(self, 0)
                end
                self.BuildProjectile.Detached = false
            end

            ConstructionUnitOnStopBuild(self, unitBeingBuilt)
        end,
    }
end
