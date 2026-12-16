-- QCE optimization hook for /lua/system/trashbag.lua
-- Fixes TrashBag:Empty() returning false after Destroy() sets self.Counter = 1.
if TrashBag then
    TrashBag.Empty = function(self)
        local c = self.Counter
        if not c or c <= 1 then
            return true
        end
        for i = 1, c - 1 do
            if self[i] then
                return false
            end
        end
        return true
    end
end
