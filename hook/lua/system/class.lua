-- QCE optimization hook for /lua/system/class.lua
-- Pre-allocates 1 hash slot (for Counter) + 2 array slots on TrashBag instances to avoid hash rehash on first Add().
if TrashBagFactory then
    TrashBagFactory.__call = function(self)
        local instance = {&1 &2}
        return setmetatable(instance, self)
    end
end
