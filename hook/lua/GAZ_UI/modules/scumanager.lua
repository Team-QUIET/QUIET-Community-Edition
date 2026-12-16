-- QCE optimization & leak-fix hook for /lua/GAZ_UI/modules/scumanager.lua
-- 1. Makes Init() idempotent so CreateMarker() doesn't leak duplicate ShowMarkers beat functions & buttonGroup controls.
-- 2. Eliminates per-frame LazyVar closure allocations and duplicate worldview:Project() calls in marker OnFrame / drag.OnMove.
do
    local QCE_Initialized = false
    local QCE_OldInit = Init
    local QCE_OldPlaceMarker = PlaceMarker

    function Init()
        if QCE_Initialized and buttonGroup then
            return
        end
        QCE_Initialized = true
        return QCE_OldInit()
    end

    function PlaceMarker(upgradeType, position)
        local createdIndex = index
        QCE_OldPlaceMarker(upgradeType, position)

        local marker = markerTable[createdIndex]
        if not marker then
            return
        end

        local worldview = import('/lua/ui/game/worldview.lua').viewLeft

        marker.OnFrame = function(self)
            local proj = worldview:Project(self.position)
            self.Left:Set(proj[1] - (self.Width() * 0.5) + worldview.Left())
            self.Top:Set(proj[2] - (self.Height() * 0.5) + worldview.Top())
        end

        marker.HandleEvent = function(self, event)
            if event.Type == 'ButtonPress' then
                if event.Modifiers.Right and event.Modifiers.Ctrl then
                    if self.checkThread then
                        KillThread(self.checkThread)
                    end
                    local removeIndex = self.Index
                    self:Destroy()
                    markerTable[removeIndex] = nil
                elseif event.Modifiers.Left then
                    self:SetNeedsFrameUpdate(false)
                    self.drag = Dragger()
                    local moved = false

                    GetCursor():SetTexture(UIUtil.GetCursor('MOVE_WINDOW'))

                    self.drag.OnMove = function(dragself, x, y)
                        self.Left:Set(x - (self.Width() * 0.5))
                        self.Top:Set(y - (self.Height() * 0.5))
                        moved = true
                        dragself.x = x
                        dragself.y = y
                    end

                    self.drag.OnRelease = function(dragself)
                        self:SetNeedsFrameUpdate(true)
                        if moved then
                            self.position = GetMouseWorldPos()
                        end
                    end

                    self.drag.OnCancel = function(dragself)
                        self:SetNeedsFrameUpdate(true)
                        self:EnableHitTest()
                    end

                    PostDragger(self:GetRootFrame(), event.KeyCode, self.drag)
                    return true
                end
            end
        end
    end
end
