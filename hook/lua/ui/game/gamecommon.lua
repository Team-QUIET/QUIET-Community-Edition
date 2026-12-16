-- QCE optimization hook for /lua/ui/game/gamecommon.lua
-- Caches resolved icon path + validity on the blueprint to eliminate per-frame DiskGetFileInfo calls.
do
    local QCE_DEFAULT_ICON = '/textures/ui/common/icons/units/default_icon.dds'
    local QCE_OldGetUnitIconPath = GetUnitIconPath

    function GetUnitIconPath(blueprint, bpID)
        if not blueprint then
            if bpID then
                blueprint = __blueprints[bpID]
            end
            if not blueprint then
                return QCE_DEFAULT_ICON, false
            end
        end

        local cachedPath = blueprint._qceIconPath
        if cachedPath ~= nil then
            return cachedPath, blueprint._qceIconValid
        end

        local path, valid = QCE_OldGetUnitIconPath(blueprint, bpID)
        blueprint._qceIconPath = path
        blueprint._qceIconValid = valid
        return path, valid
    end
end
