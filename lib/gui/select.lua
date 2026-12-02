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
  local options = props.options or {}
  local currentIndex = #options > 0 and math.max(1, math.min(#options, props.startIndex or 1)) or 1

  -- Calculate width and height based on the longest option text
  local maxTextWidth = 0
  for _, option in ipairs(options) do
    maxTextWidth = math.max(maxTextWidth, font:getWidth(utils.sanitize_utf8(option)))
  end

  local iconSize = 22 * (_G.scale or 1) -- Define the size of the icons
  local width = props.width or 0
  local height = math.max(props.height or 0, font:getHeight() + padding.vertical)

  -- Scroll-related variables
  local contentWidth = width - 2 * iconSize - padding.horizontal
  local scrollSpeed = 50
  local scrollPause = 1.5 -- 1.5s pause at start of name
  local spacer = " • " -- Spacer between wrapped text
  local spacerWidth = font:getWidth(spacer) -- Width of the spacer

  return component {
    options = options,
    currentIndex = currentIndex,
    scrollOffset = 0,
    scrollTimer = 0,
    last_option_index = nil,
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
    leftPadding = (props.leftPadding or 4) * (_G.scale or 1),
    rightPadding = (props.rightPadding or 4) * (_G.scale or 1),
    topPadding = (props.topPadding or 4) * (_G.scale or 1),
    bottomPadding = (props.bottomPadding or 4) * (_G.scale or 1),
    -- logic
    onKeyPress = function(self, key)
      if not self.focusable or self.disabled then return end
      local oldIndex = self.currentIndex
      if key == "left" then
        self.currentIndex = self.currentIndex > 1 and self.currentIndex - 1 or #self.options
        if props.onChange then props.onChange(key, self.currentIndex) end
      elseif key == "right" then
        self.currentIndex = self.currentIndex < #self.options and self.currentIndex + 1 or 1
        if props.onChange then props.onChange(key, self.currentIndex) end
      end
      if oldIndex ~= self.currentIndex then
        self.scrollOffset = 0
        self.scrollTimer = 0
        local sound = require("lib.sound")
        sound.play("nav_move")
      end
    end,
    onClick = function(self)
      if not self.focusable or self.disabled then return end
      self.ripple_r = 0
      self.ripple_a = 0.25
      -- Determine if we clicked left or right half
      local mx = love.mouse.getX()
      local _, tx = love.graphics.transformPoint(self.x, self.y)
      local relativeX = mx - tx
      if relativeX < self.width / 2 then
        self:onKeyPress("left")
      else
        self:onKeyPress("right")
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

      if self.last_option_index ~= self.currentIndex then
        self.last_option_index = self.currentIndex
        self.scrollOffset = 0
        self.scrollTimer = 0
      end

      self.anim_p = self.anim_p or (self.focused and 1 or 0)
      local target_p = self.focused and 1 or 0
      self.anim_p = self.anim_p + (target_p - self.anim_p) * 15 * dt

      -- Item compression state
      local input_helper = require("helpers.input")
      local is_pressed = self.focused and (input_helper.isEventDown("return") or input_helper.isEventDown("left") or input_helper.isEventDown("right"))
      
      self.squish_x = self.squish_x or 1
      self.squish_y = self.squish_y or 1
      local target_sx = is_pressed and 1.05 or 1
      local target_sy = is_pressed and 0.92 or 1
      self.squish_x = self.squish_x + (target_sx - self.squish_x) * 20 * dt
      self.squish_y = self.squish_y + (target_sy - self.squish_y) * 20 * dt

      -- Draw focus ripple
      if self.focused and (input_helper.isEventJustPressed("return") or input_helper.isEventJustPressed("left") or input_helper.isEventJustPressed("right")) then
          self.ripple_r = 0
          self.ripple_a = 0.25
      end
      if self.ripple_a and self.ripple_a > 0 then
          self.ripple_r = self.ripple_r + 250 * dt
          self.ripple_a = self.ripple_a - 1.5 * dt
      end

      -- Update scroll offset if text is wider than the button
      local textWidth = font:getWidth(utils.sanitize_utf8(self.options[self.currentIndex] or ""))
      -- Only scroll if the button is focused and the text is longer than the button width
      if self.focused and textWidth > contentWidth then
        self.scrollTimer = (self.scrollTimer or 0) + dt
        if self.scrollTimer > scrollPause then
          self.scrollOffset = (self.scrollOffset or 0) + scrollSpeed * dt
          -- Wrap the scroll offset when it exceeds the text width
          if self.scrollOffset > textWidth + spacerWidth then
            self.scrollOffset = 0 -- Reset to the beginning
            self.scrollTimer = 0 -- Pause at start of loop again
          end
        else
          self.scrollOffset = 0
        end
      else
        self.scrollOffset = 0 -- Reset scroll offset when not focused
        self.scrollTimer = 0
      end
    end,
    draw = function(self)
      if not self.visible then return end
      love.graphics.push()

      -- Scale bump on focus + Liquid Squish
      local cx, cy = self.x + self.width/2, self.y + self.height/2
      local scale = 1.0 + (self.anim_p or 0) * 0.02
      love.graphics.translate(cx, cy)
      love.graphics.scale(scale * (self.squish_x or 1), scale * (self.squish_y or 1))
      love.graphics.translate(-cx, -cy)

      love.graphics.setFont(font)

      -- Resolve colors dynamically
      local backgroundColor = self.backgroundColor or theme:read_color("select", "SELECT_BACKGROUND", "#2d3436")
      local focusColor = self.focusColor or theme:read_color("select", "SELECT_FOCUS", "#636e72")
      local textColor = self.textColor or theme:read_color("select", "SELECT_TEXT", "#dfe6e9")

      -- Interpolate colors
      local anim_p = self.anim_p or 0
      local br = backgroundColor[1] + (focusColor[1] - backgroundColor[1]) * anim_p
      local bg = backgroundColor[2] + (focusColor[2] - backgroundColor[2]) * anim_p
      local bb = backgroundColor[3] + (focusColor[3] - backgroundColor[3]) * anim_p
      local ba = (backgroundColor[4] or 1) + ((focusColor[4] or 1) - (backgroundColor[4] or 1)) * anim_p
      love.graphics.setColor(br, bg, bb, ba)

      -- Draw background rectangle
      love.graphics.rectangle('fill', self.x, self.y, self.width, self.height)

      -- Draw focus ripple
      if self.ripple_a and self.ripple_a > 0 then
          love.graphics.setColor(textColor[1], textColor[2], textColor[3], self.ripple_a)
          love.graphics.setLineWidth(1)
          love.graphics.circle("line", cx, cy, self.ripple_r)
      end

      -- Draw caret icons using the icon component
      local leftIcon = icon {
        name = "caret_left",
        x = self.x + self.leftPadding,
        y = self.y + (self.height - iconSize) * 0.5,
        size = iconSize
      }
      local rightIcon = icon {
        name = "caret_right",
        x = self.x + self.width - iconSize - self.rightPadding,
        y = self.y + (self.height - iconSize) * 0.5,
        size = iconSize
      }

      leftIcon:draw()  -- Draw the left caret
      rightIcon:draw() -- Draw the right caret


      local contentX = self.x + iconSize + self.leftPadding * 0.5
      local prevScissorX, prevScissorY, prevScissorW, prevScissorH = love.graphics.getScissor()
      local clipX1, clipY1 = love.graphics.transformPoint(contentX, self.y)
      local clipX2, clipY2 = love.graphics.transformPoint(contentX + contentWidth, self.y + self.height)
      local clipX = math.min(clipX1, clipX2)
      local clipY = math.min(clipY1, clipY2)
      local clipW = math.abs(clipX2 - clipX1)
      local clipH = math.abs(clipY2 - clipY1)
      local targetX, targetY, targetW, targetH = clipX, clipY, clipW, clipH
      if prevScissorX then
        local prevRight = prevScissorX + prevScissorW
        local prevBottom = prevScissorY + prevScissorH
        local clipRight = clipX + clipW
        local clipBottom = clipY + clipH
        targetX = math.max(prevScissorX, clipX)
        targetY = math.max(prevScissorY, clipY)
        targetW = math.min(prevRight, clipRight) - targetX
        targetH = math.min(prevBottom, clipBottom) - targetY
      end
      local appliedScissor = false
      local skipText = false
      if targetW > 0 and targetH > 0 then
        love.graphics.setScissor(targetX, targetY, targetW, targetH)
        appliedScissor = true
      else
        skipText = true
      end

      -- Draw the current option text, centered between the icons
      local currentOption = utils.sanitize_utf8(self.options[self.currentIndex] or "")
      local textY = self.y + self.height * 0.5 - font:getHeight() * 0.5

      love.graphics.setColor(textColor)

      local textWidth = font:getWidth(currentOption)

      if not skipText then
        if textWidth <= contentWidth then
          -- Center the text if it fits within the button
          love.graphics.printf(currentOption, contentX, textY, contentWidth, 'center')
        else
          -- Scroll the text if it's longer than the button width
          local offset = self.scrollOffset or 0
          local textX = contentX - offset
          love.graphics.print(currentOption, textX, textY)

          -- Draw the wrapped text with a spacer to the right of the first text
          if offset > textWidth - contentWidth then
            love.graphics.print(spacer .. currentOption, textX + textWidth, textY)
          end
        end
      end

      if appliedScissor then
        if prevScissorX then
          love.graphics.setScissor(prevScissorX, prevScissorY, prevScissorW, prevScissorH)
        else
          love.graphics.setScissor()
        end
      end
      love.graphics.pop()
    end
  }
end
