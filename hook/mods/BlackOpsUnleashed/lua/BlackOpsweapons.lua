-- QCE optimization hook for /mods/BlackOpsUnleashed/lua/BlackOpsweapons.lua
-- 1. Replaces BasiliskAAMissile01's O(N^2) rejection sampling loop with O(k) partial Fisher-Yates shuffle.
-- 2. Eliminates BasiliskAAMissile01's unused PointedThread coroutine leak into enemy units' Trash.
do
    local QCE_CAT_AIR = categories.AIR

    if BasiliskAAMissile01 then
        local QCEBasiliskAA01 = BasiliskAAMissile01
        BasiliskAAMissile01 = ClassWeapon(QCEBasiliskAA01) {
            CreateProjectileForWeapon = function(self, bone)
                local bp = self.bp or self:GetBlueprint()
                local f_count = LOUDGETN(bp.RackBones[1].MuzzleBones)
                if not self.FireCounter or self.FireCounter == f_count then
                    self.FireCounter = 0
                end

                local targetTable = self.TargetTable
                if not targetTable then
                    targetTable = {}
                    self.TargetTable = targetTable
                end

                if self.FireCounter == 0 then
                    for i = LOUDGETN(targetTable), 1, -1 do
                        targetTable[i] = nil
                    end

                    if self:GetCurrentTarget() then
                        local aiBrain = self.unit:GetAIBrain()
                        local possible = aiBrain:GetUnitsAroundPoint(QCE_CAT_AIR, self.unit:GetPosition(), bp.MaxRadius, 'ENEMY')
                        local targetcount = possible and LOUDGETN(possible) or 0

                        if targetcount >= f_count then
                            -- Partial Fisher-Yates: O(f_count), zero auxiliary tables.
                            for i = 1, f_count do
                                local j = Random(i, targetcount)
                                local picked = possible[j]
                                possible[j] = possible[i]
                                possible[i] = picked
                                targetTable[i] = picked
                            end
                        else
                            for i = 1, targetcount do
                                targetTable[i] = possible[i]
                            end
                        end
                    end
                end

                self.FireCounter = self.FireCounter + 1
                local tableSize = LOUDGETN(targetTable)
                if tableSize >= 1 then
                    local tar
                    if tableSize == f_count then
                        tar = targetTable[self.FireCounter]
                    else
                        tar = targetTable[Random(1, tableSize)]
                    end
                    if tar and not tar:BeenDestroyed() and not tar:IsDead() then
                        self:SetTargetEntity(tar)
                    end
                end

                return BasiliskAAMissile02.CreateProjectileForWeapon(self, bone)
            end,
        }
    end
end
