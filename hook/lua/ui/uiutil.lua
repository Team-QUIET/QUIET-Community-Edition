-- QCE optimization hook for /lua/ui/uiutil.lua
-- Memoizes UIFile(filespec) per active skin to eliminate repeated VFS DiskGetFileInfo disk stats at 60 FPS.
do
    local QCE_Skins = nil
    local QCE_UIFileCacheBySkin = {}

    function UIFile(filespec)
        if not filespec then
            return nil
        end

        local skin = currentSkin()
        if skin == nil then
            if DiskGetFileInfo(filespec) then
                return filespec
            end
            return nil
        end

        local skinCache = QCE_UIFileCacheBySkin[skin]
        if not skinCache then
            skinCache = {}
            QCE_UIFileCacheBySkin[skin] = skinCache
        end

        local cached = skinCache[filespec]
        if cached ~= nil then
            return cached ~= false and cached or nil
        end

        if DiskGetFileInfo(filespec) then
            skinCache[filespec] = filespec
            return filespec
        end

        if not QCE_Skins then
            QCE_Skins = import('/lua/skins/skins.lua').skins
        end
        local skins = QCE_Skins
        local visitingSkin = skin
        local skinDef = skins[visitingSkin]
        local currentPath = skinDef and skinDef.texturesPath

        if currentPath == nil then
            skinCache[filespec] = false
            return nil
        end

        if visitingSkin == 'default' then
            local resolved = currentPath .. filespec
            skinCache[filespec] = resolved
            return resolved
        end

        while visitingSkin do
            local curFile = currentPath .. filespec
            if DiskGetFileInfo(curFile) then
                skinCache[filespec] = curFile
                return curFile
            else
                visitingSkin = skins[visitingSkin].default
                if visitingSkin then
                    currentPath = skins[visitingSkin].texturesPath
                end
            end
        end

        LOG("Warning: UIFILE Unable to find file " .. filespec)
        skinCache[filespec] = filespec
        return filespec
    end
end
