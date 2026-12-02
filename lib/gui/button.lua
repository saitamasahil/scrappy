local component = require("lib.gui.badr")
local icon      = require("lib.gui.icon")
local theme     = require("helpers.config").theme
local utils     = require("helpers.utils")

return function(props)
  local font = props.font or love.graphics.getFont()
  local padding = {
    horizontal = ((props.leftPadding or 4) + (props.rightPadding or 4)) * (_G.scale or 1),
    vertical = ((props.topPadding or 4) + (props.bottomPadding or 4)) * (_G.scale or 1)
  }
  -- local width = math.max(props.width or 0, font:getWidth(props.text) + padding.horizontal)
  local width = props.width or 0
  local iconSize = (props.iconSize or 22) * (_G.scale or 1)
  local iconPadding = props.icon and (iconSize + (8 * (_G.scale or 1))) or 0
  local height = math.max(props.height or 0, font:getHeight() + padding.vertical)

  -- Scroll-related variables
  local scrollSpeed = 50
  local scrollPause = 1.5 -- 1.5s pause before marquee scroll
  local spacer = " • " -- Spacer between wrapped text
  local spacerWidth = font:getWidth(spacer) -- Width of the spacer

  -- Support dynamic button text function
  local get_text = (type(props.text) == "function")
    and function() return utils.sanitize_utf8(props.text()) end
    or function() return utils.sanitize_utf8(props.text or "") end

  return component {
    text = get_text(),
    get_text = get_text,
    icon = props.icon or nil,
    scrollOffset = 0,
    scrollTimer = 0,
    --
    id = props.id or tostring(love.timer.getTime()),
    x = props.x or 0,
    y = props.y or 0,
    width = width,
    height = height,
    font = font,
    focusable = props.focusable ~= false,
    -- styles
    -- Apply style overrides
    backgroundColor = props.backgroundColor,
    focusColor = props.focusColor,
    textColor = props.textColor,
    leftPadding = (props.leftPadding or 8) * (_G.scale or 1),
    rightPadding = (props.rightPadding or 4) * (_G.scale or 1),
    topPadding = (props.topPadding or 4) * (_G.scale or 1),
    bottomPadding = (props.bottomPadding or 4) * (_G.scale or 1),
    -- logic
    onClick = function(self)
      if not self.focusable or self.disabled then return end
      self.ripple_r = 0
      self.ripple_a = 0.25
      if props.onClick then props.onClick() end
    end,
    disabled = props.disabled or false,
    onKeyPress = function(self, key)
      if key == "return" and self.focused and self.focusable and not self.disabled then
        self:onClick()
      end
    end,
    onFocus = props.onFocus,
    last_focused = false,
    onUpdate = function(self, dt)
      if self.focused and not self.last_focused then
        if self.onFocus then self:onFocus() end
        self.scrollOffset = 0
        self.scrollTimer = 0
      end
      self.last_focused = self.focused

      self.anim_p = self.anim_p or (self.focused and 1 or 0)
      local target_p = self.focused and 1 or 0
      self.anim_p = self.anim_p + (target_p - self.anim_p) * 15 * dt

      -- Item compression state
      local input_helper = require("helpers.input")
      local is_pressed = self.focused and input_helper.isEventDown("return")
      
      self.squish_x = self.squish_x or 1
      self.squish_y = self.squish_y or 1
      local target_sx = is_pressed and 1.1 or 1
      local target_sy = is_pressed and 0.85 or 1
      self.squish_x = self.squish_x + (target_sx - self.squish_x) * 20 * dt
      self.squish_y = self.squish_y + (target_sy - self.squish_y) * 20 * dt

      if self.focused and input_helper.isEventJustPressed("return") then
          self.ripple_r = 0
          self.ripple_a = 0.25
      end
      if self.ripple_a and self.ripple_a > 0 then
          self.ripple_r = self.ripple_r + 250 * dt
          self.ripple_a = self.ripple_a - 1.5 * dt
      end

      -- Update scroll offset if text is wider than the button
      local currentText = (self.get_text and self.get_text()) or self.text or ""
      local textWidth = font:getWidth(currentText)
      local contentWidth = self.width - padding.horizontal - iconPadding
      -- Only scroll if the button is focused and the text is longer than the button width
      if self.focused and textWidth > contentWidth then
        self.scrollTimer = (self.scrollTimer or 0) + dt
        if self.scrollTimer > scrollPause then
          self.scrollOffset = (self.scrollOffset or 0) + scrollSpeed * dt
          -- Wrap the scroll offset when it exceeds the text width
          if self.scrollOffset > textWidth + spacerWidth then
            self.scrollOffset = 0 -- Reset to the beginning
            self.scrollTimer = 0
          end
        else
          self.scrollOffset = 0
        end
      else
        self.scrollOffset = 0 -- Reset scroll offset when not focused
        self.scrollTimer = 0
      end
    end,
    --
    draw = function(self)
      if not self.visible then return end

      love.graphics.push()
      -- Modern minimal scale bump on focus + Liquid Squish
      local cx, cy = self.x + self.width/2, self.y + self.height/2
      local scale = 1.0 + (self.anim_p or 0) * 0.02
      love.graphics.translate(cx, cy)
      love.graphics.scale(scale * (self.squish_x or 1), scale * (self.squish_y or 1))
      love.graphics.translate(-cx, -cy)

      love.graphics.setFont(font)

      -- Resolve colors dynamically
      local backgroundColor = self.backgroundColor or theme:read_color("button", "BUTTON_BACKGROUND", "#2d3436")
      local focusColor = self.focusColor or theme:read_color("button", "BUTTON_FOCUS", "#636e72")
      local textColor = self.textColor or theme:read_color("button", "BUTTON_TEXT", "#dfe6e9")

      -- Interpolate colors
      local anim_p = self.anim_p or 0
      local br = backgroundColor[1] + (focusColor[1] - backgroundColor[1]) * anim_p
      local bg = backgroundColor[2] + (focusColor[2] - backgroundColor[2]) * anim_p
      local bb = backgroundColor[3] + (focusColor[3] - backgroundColor[3]) * anim_p
      local ba = (backgroundColor[4] or 1) + ((focusColor[4] or 1) - (backgroundColor[4] or 1)) * anim_p
      love.graphics.setColor(br, bg, bb, ba)

      -- Draw button background
      love.graphics.rectangle('fill', self.x, self.y, self.width, self.height, (self.cornerRadius or 6) * (_G.scale or 1))

      -- Draw focus ripple
      if self.ripple_a and self.ripple_a > 0 then
          love.graphics.setColor(textColor[1], textColor[2], textColor[3], self.ripple_a)
          love.graphics.setLineWidth(2)
          
          local currentText = (self.get_text and self.get_text()) or self.text or ""
          local tw = font:getWidth(currentText)
          local content_cx = self.x + self.width / 2 -- Default to center
          
          -- Handle left aligned text
          -- we could calculate exactly, but buttons are generally designed around their center.
          -- However, to be safe: 
          love.graphics.circle("line", content_cx, cy, self.ripple_r)
      end

      local currentText = (self.get_text and self.get_text()) or self.text or ""
      local textWidth = font:getWidth(currentText)
      local gap = 8 * (_G.scale or 1)
      local totalContentWidth = textWidth
      if self.icon then
        totalContentWidth = iconSize + gap + textWidth
      end
      local maxAllowedWidth = self.width - padding.horizontal
      local contentWidth = self.width - padding.horizontal - iconPadding

      if totalContentWidth <= maxAllowedWidth then
        -- Draw icon and text perfectly centered together as a single block!
        local startX = self.x + (self.width - totalContentWidth) / 2
        
        local textY = self.y + self.height * 0.5 - font:getHeight() * 0.5
        if self.icon then
          local leftIcon = icon {
            name = self.icon,
            x = startX,
            y = self.y + (self.height - iconSize) * 0.5,
            size = iconSize
          }
          leftIcon:draw()
          
          -- Draw text right after the icon
          love.graphics.setColor(textColor)
          love.graphics.print(currentText, startX + iconSize + gap, textY)
        else
          -- No icon, just print centered text
          love.graphics.setColor(textColor)
          love.graphics.printf(currentText, self.x, textY, self.width, 'center')
        end
      else
        -- If the content is too wide, draw the icon pinned to the left and scroll the text
        if self.icon then
          local leftIcon = icon {
            name = self.icon,
            x = self.x + self.leftPadding,
            y = self.y + (self.height - iconSize) * 0.5,
            size = iconSize
          }
          leftIcon:draw()
        end
        
        love.graphics.setColor(textColor)
        local offset = self.scrollOffset or 0
        local textX = self.x + self.leftPadding + iconPadding - offset
        local textY = self.y + self.height * 0.5 - font:getHeight() * 0.5
        love.graphics.print(currentText, textX, textY)

        -- Draw the wrapped text with a spacer to the right of the first text
        if offset > textWidth - contentWidth then
          love.graphics.print(spacer .. currentText, textX + textWidth, textY)
        end
      end

      -- No scissor to reset
      love.graphics.pop()
    end
  }
end
