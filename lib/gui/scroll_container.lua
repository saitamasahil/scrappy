local component = require('lib.gui.badr')
local configs   = require('helpers.config')

return function(props)
  local theme = configs.theme
  local height = props.height or
      200                                                                  -- Height of the scroll container viewport
  local width = props.width or 200
  -- Visual properties moved to component
  local scrollbarWidth = theme:read_number("scroll", "SCROLLBAR_WIDTH", 6) -- Width of the scroll bar

  -- No per-node offsets needed when children don't use absolute scissor.

  return component {
    x = props.x or 0,
    y = props.y or 0,
    width = width,
    height = height,
    children = props.children or {},
    focusable = false,

    barColor = props.barColor,
    scrollY = 0,
    targetScrollY = 0,
    scrollVelocity = 0,
    scrollbarBulge = 0,

    -- Scroll control methods
    scrollTo = function(self, position)
      -- Clamp the scroll position to be within the content bounds
      self.targetScrollY = math.max(0, math.min(position, self:getContentHeight() - height))
    end,

    scrollToFocused = function(self)
      local focusedChild = self:getRoot().focusedElement
      if not focusedChild then return end

      -- Check if the focused element is within the scope of this scroll container
      local function isDescendantOf(component, parent)
        while component do
          if component == parent then return true end
          component = component.parent
        end
        return false
      end

      if not isDescendantOf(focusedChild, self) then
        -- Reset scroll to top when focus moves directly above this container
        if focusedChild.x and focusedChild.y and focusedChild.width and focusedChild.height
          and focusedChild.x < self.x + self.width
          and focusedChild.x + focusedChild.width > self.x
          and focusedChild.y + focusedChild.height <= self.y
        then
          self:scrollTo(0)
        end
        return
      end

      local firstFocusable, lastFocusable
      local function findEdgeFocusables(node)
        for _, child in ipairs(node.children or {}) do
          if child.visible ~= false then
            if child.focusable and not child.disabled then
              if not firstFocusable then firstFocusable = child end
              lastFocusable = child
            end
            findEdgeFocusables(child)
          end
        end
      end
      findEdgeFocusables(self)

      local relY = focusedChild.y - self.y
      local childY = relY - self.targetScrollY
      local margin = math.max(24, math.min(80, math.floor(height * 0.12)))
      local maxScroll = math.max(0, self:getContentHeight() - height)

      if focusedChild == firstFocusable then
        self:scrollTo(math.max(0, relY + focusedChild.height - height))
      elseif focusedChild == lastFocusable and focusedChild.height <= height and relY >= maxScroll then
        self:scrollTo(maxScroll)
      elseif childY < margin then
        -- Scroll up slightly more to reveal any header above the focused control
        self:scrollTo(relY - margin)
      elseif childY + focusedChild.height > height - margin then
        if focusedChild.height <= height - 2 * margin then
          self:scrollTo(relY + focusedChild.height - height + margin)
        else
          self:scrollTo(relY - margin)
        end
      end
    end,

    getContentHeight = function(self)
      -- Calculate the combined height of all children to determine content bounds
      local totalHeight = 0
      for _, child in ipairs(self.children) do
        totalHeight = totalHeight + child.height
      end
      return totalHeight
    end,

    drawScrollbar = function(self)
      -- Calculate scroll bar height and position based on the scroll position
      local contentHeight = self:getContentHeight()
      if contentHeight <= self.height then return end -- No scrollbar if content fits

      local scrollbarHeight = (self.height / contentHeight) * self.height
      local scrollbarY = (self.scrollY / contentHeight) * self.height

      -- Resolve colors dynamically
      local barColor = self.barColor or theme:read_color("scroll", "SCROLLBAR_COLOR", "#636e72")

      -- Animate scrollbar size on movement
      local bulge = (self.scrollbarBulge or 0) * 4
      local bw = scrollbarWidth + bulge
      
      -- Draw the scroll bar on the left of the container
      love.graphics.setColor(barColor)
      love.graphics.rectangle("fill", self.x - bw - 2, self.y + scrollbarY - bulge/2, bw, scrollbarHeight + bulge, 4, 4)
    end,

    draw = function(self)
      -- Transform-aware scissor: setScissor uses screen coordinates, so we convert
      -- the container bounds using the current transform.
      local prevx, prevy, prevw, prevh = love.graphics.getScissor()
      local x1, y1 = love.graphics.transformPoint(self.x, self.y)
      local x2, y2 = love.graphics.transformPoint(self.x + self.width, self.y + self.height)
      local sx, sy = math.min(x1, x2), math.min(y1, y2)
      local sw, sh = math.max(0, math.abs(x2 - x1)), math.max(0, math.abs(y2 - y1))
      if prevx then
        local ix = math.max(prevx, sx)
        local iy = math.max(prevy, sy)
        local ir = math.min(prevx + prevw, sx + sw)
        local ib = math.min(prevy + prevh, sy + sh)
        if ir > ix and ib > iy then
          love.graphics.setScissor(ix, iy, ir - ix, ib - iy)
        else
          love.graphics.setScissor(sx, sy, 0, 0)
        end
      else
        love.graphics.setScissor(sx, sy, sw, sh)
      end

      -- Draw each child with adjusted position for scrolling
      love.graphics.push()
      love.graphics.translate(0, -self.scrollY)
      for _, child in ipairs(self.children) do
        child:draw()
      end
      love.graphics.pop()

      if prevx then
        love.graphics.setScissor(prevx, prevy, prevw, prevh)
      else
        love.graphics.setScissor()
      end

      -- Draw the scroll bar
      love.graphics.push()
      self:drawScrollbar()
      love.graphics.pop()
    end,

    update = function(self, dt)
      -- Smoothly interpolate scroll position toward target
      local prevY = self.scrollY
      self.scrollY = self.scrollY + (self.targetScrollY - self.scrollY) * 15 * dt
      self.scrollVelocity = (dt and dt > 0) and ((self.scrollY - prevY) / dt) or 0
      
      local targetBulge = math.min(1.0, math.abs(self.scrollVelocity) / 1000)
      self.scrollbarBulge = (self.scrollbarBulge or 0) + (targetBulge - (self.scrollbarBulge or 0)) * 10 * dt
      
      -- Update children with the current scroll offset
      for _, child in ipairs(self.children) do
        child:update(dt)
      end
      self:scrollToFocused() -- Ensure focused element is within view
    end,
  }
end
