-- QCE optimization hook for /mods/BrewLAN_LOUD/units/SRB2391/SRB2391_Script.lua (Cybran Tesla Coil)
-- 1. Fixes math.random(1.5) typo -> math.random(1, 5) and removes broken self.Trash:Add(table.insert(...)).
-- 2. Exits charge effect loop cleanly when self.Dead and cleans up TeslaEffectsBag on OnDestroy.
do
    local QCESRB2391 = SRB2391
    SRB2391 = ClassUnit(QCESRB2391) {
        CreateTeslaChargeEffects = function(self)
            self.TeslaEffectsBag = {}

            self:ForkThread(function()
                local gun = self:GetWeaponByLabel('MainGun')
                local gunbp = gun:GetBlueprint()
                local interval = (gunbp.Effects and gunbp.Effects.ParticalStackIntervalTicks) or 30
                local maxStacks = (gunbp.Effects and gunbp.Effects.ParticalStacksMax) or 30
                local maxWindow = interval * maxStacks
                local army = self:GetArmy()

                while not self.Dead do
                    if self.WeaponsActive and (self.LastFiredTime + maxWindow) > GetGameTick() then
                        local fx = CreateAttachedEmitter(self, 'Effect_00' .. math.random(1, 5), army, '/effects/emitters/cybran_t2power_ambient_01_emit.bp')
                            :OffsetEmitter(0, 0.75, -0.5)
                            :ScaleEmitter(math.random(10, 15) * 0.1)
                        table.insert(self.TeslaEffectsBag, fx)
                    end
                    WaitTicks(interval + 1)
                end
            end)
        end,

        OnDestroy = function(self)
            CleanupEffectBag(self, 'TeslaEffectsBag')
            QCESRB2391.OnDestroy(self)
        end,
    }
    TypeClass = SRB2391
end
