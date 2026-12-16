-- QCE optimization & memory-leak fix hook for /lua/spreadattack.lua
-- 1. Clears ShadowOrders[id] = nil on command.Clear instead of leaking empty `{}` tables forever.
-- 2. Tracks UserUnit refs and prunes dead units via unit:IsDead() when active count exceeds threshold.
-- 3. Fixes `not(unitorders) and not(unitorders[1])` typo -> `not unitorders or not unitorders[1]`.
do
    local QCE_ShadowCount = 0
    local QCE_PRUNE_LIMIT = 512
    local QCE_ShadowUnitRefs = {}

    local function PruneDeadShadowOrders()
        local alive = 0
        for id, _ in ShadowOrders do
            local unit = QCE_ShadowUnitRefs[id]
            if not unit or unit:IsDead() then
                ShadowOrders[id] = nil
                QCE_ShadowUnitRefs[id] = nil
            else
                alive = alive + 1
            end
        end
        QCE_ShadowCount = alive
    end

    function MakeShadowCopyOrders(command)
        if command.Clear == true then
            for _, unit in ipairs(command.Units) do
                local id = unit:GetEntityId()
                if ShadowOrders[id] ~= nil then
                    ShadowOrders[id] = nil
                    QCE_ShadowUnitRefs[id] = nil
                    QCE_ShadowCount = QCE_ShadowCount - 1
                end
            end
        end

        local translated = TranslatedOrder[command.CommandType]
        if not translated then
            return
        end

        local Order = {
            CommandType = translated,
            Position = command.Target.Position,
            Target = command.Target.EntityId,
        }

        for _, unit in ipairs(command.Units) do
            local id = unit:GetEntityId()
            local list = ShadowOrders[id]
            if not list then
                list = {}
                ShadowOrders[id] = list
                QCE_ShadowCount = QCE_ShadowCount + 1
            end
            QCE_ShadowUnitRefs[id] = unit
            table.insert(list, Order)
        end

        if QCE_ShadowCount > QCE_PRUNE_LIMIT then
            PruneDeadShadowOrders()
        end
    end

    function SpreadAttack()
        local curSelection = GetSelectedUnits()
        if not curSelection then
            return
        end

        for _, unit in ipairs(curSelection) do
            local id = unit:GetEntityId()
            local unitorders = ShadowOrders[id]

            if not unitorders or not unitorders[1] then
                continue
            end

            local beginAttack, endAttack, counter = nil, nil, 1

            while unitorders[counter] ~= nil do
                beginAttack = nil

                while beginAttack == nil and unitorders[counter] ~= nil do
                    if unitorders[counter].CommandType == "Attack" then
                        beginAttack = counter
                    end
                    counter = counter + 1
                end

                endAttack = beginAttack

                while unitorders[counter] ~= nil do
                    if unitorders[counter].CommandType == "Attack" then
                        endAttack = counter
                        counter = counter + 1
                    else
                        break
                    end
                end

                if beginAttack == nil or endAttack == beginAttack then
                    break
                end

                for i = beginAttack, endAttack do
                    local randomorder = math.random(beginAttack, endAttack)
                    if randomorder ~= i then
                        unitorders[i], unitorders[randomorder] = unitorders[randomorder], unitorders[i]
                    end
                end
            end

            SimCallback({ Func = "GiveOrders", Args = { unit_orders = unitorders, unit_id = id } }, false)
        end
    end
end
