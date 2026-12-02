local component = require('lib.gui.badr')
local icon      = require("lib.gui.icon")
local configs   = require('helpers.config')
local utils     = require('helpers.utils')

return function(props)
  local theme = configs.theme
  local font = props.font or love.graphics.getFont()
  local padding = {
    horizontal = ((props.leftPadding or 4) + (props.rightPadding or 4)) * (_G.scale or 1),
    vertical = ((props.topPadding or 8) + (props.bottomPadding or 8)) * (_G.scale or 1)
  }
  local iconSize = props.icon and (22 * (_G.scale or 1)) or 0
  local text = props.text or ""

  local itemHeight = (theme:read_number("listitem", "ITEM_HEIGHT", 16)) * (_G.scale or 1)
  local height = math.max(props.height or 0, itemHeight + padding.vertical)

  -- Scroll-related variables
  local scrollSpeed = 50
  local scrollPause = 1.5 -- 1.5s pause before marquee scroll
  local spacer = " • " -- Spacer between wrapped text
  local spacerWidth = font:getWidth(spacer) -- Width of the spacer

  local indicators = {
    theme:read_color("listitem", "ITEM_INDICATOR_DEFAULT", "#dfe6e9"),
    theme:read_color("listitem", "ITEM_INDICATOR_SUCCESS", "#2ecc71"),
    theme:read_color("listitem", "ITEM_INDICATOR_ERROR", "#e74c3c"),
    theme:read_color("listitem", "ITEM_INDICATOR_WARNING", "#f39c12"),
  }

  return component {
    text = text,
    checked = props.checked or false,
    id = props.id,
    scrollOffset = 0,
    scrollTimer = 0,
    -- Positioning and layout properties
    x = props.x or 0,
    y = props.y or 0,
    width = props.width or 0,
    height = height,
    focusable = props.focusable ~= false,
    disabled = props.disabled or false,
    dimmed = props.dimmed or false,
    active = props.active or false,
    icon = props.icon or nil,
    -- Apply color overrides
    backgroundColor = props.backgroundColor,
    focusColor = props.focusColor,
    indicatorColor = nil, -- Resolved in draw
    textColor = props.textColor,
    -- Focus state
    last_focused = false,
    -- Events
    onFocus = props.onFocus,
    onClick = function(self)
      if not self.focusable or self.disabled then return end
      self.ripple_r = 0
      self.ripple_a = 0.25
      if props.onClick then props.onClick() end
    end,
    -- Key press handling for toggling checkbox with Enter/Return key
    onKeyPress = function(self, key)
      if key == "return" and self.focused and self.focusable and not self.disabled then
        if self.onClick then self:onClick() end
      end
    end,
    onUpdate = function(self, dt)
      -- Resolve visible if it's a function
      if type(props.visible) == "function" then
        self.visible = props.visible()
      end

      -- Update width if necessary
      if self.width == 0 and self.parent then
        self.width = self.parent.width
      end
      -- Update focus state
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
      local target_sx = is_pressed and 1.05 or 1
      local target_sy = is_pressed and 0.92 or 1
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

      -- Resolve text if it's a function
      if type(self.text) == "function" then
        self.displayText = utils.sanitize_utf8(self.text())
      else
        self.displayText = utils.sanitize_utf8(self.text or "")
      end

      local contentWidth = self.width - iconSize - padding.horizontal

      -- Update scroll offset if text is wider than the button
      local textWidth = font:getWidth(self.displayText or "")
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
    draw = function(self)
      if not self.visible then return end
      love.graphics.push()
      
      -- Apply scale bump on focus + Liquid Squish
      local cx, cy = self.x + self.width/2, self.y + self.height/2
      local scale = 1.0 + (self.anim_p or 0) * 0.01
      love.graphics.translate(cx, cy)
      love.graphics.scale(scale * (self.squish_x or 1), scale * (self.squish_y or 1))
      love.graphics.translate(-cx, -cy)
      
      love.graphics.setFont(font)

      -- Resolve display text fallback
      local displayText = self.displayText
      if not displayText then
        if type(self.text) == "function" then
            displayText = utils.sanitize_utf8(self.text())
        else
            displayText = utils.sanitize_utf8(self.text or "")
        end
      end

      local labelHeight = font:getHeight(displayText)
      local topPadding = self.height * 0.5 - labelHeight * 0.5
      local leftPadding = (props.leftPadding or 4) * (_G.scale or 1)

      -- Resolve colors dynamically
      local backgroundColor = self.backgroundColor or theme:read_color("listitem", "ITEM_BACKGROUND", "#000000")
      local focusColor = self.focusColor or theme:read_color("listitem", "ITEM_FOCUS", "#2d3436")
      local textColor = self.textColor or theme:read_color("listitem", "ITEM_TEXT", "#dfe6e9")
      if self.dimmed then
        textColor = { textColor[1], textColor[2], textColor[3], 0.35 }
      end
      
      local indicators = {
        theme:read_color("listitem", "ITEM_INDICATOR_DEFAULT", "#dfe6e9"),
        theme:read_color("listitem", "ITEM_INDICATOR_SUCCESS", "#2ecc71"),
        theme:read_color("listitem", "ITEM_INDICATOR_ERROR", "#e74c3c"),
        theme:read_color("listitem", "ITEM_INDICATOR_WARNING", "#f39c12"),
      }
      local indicatorColor = indicators[props.indicator or 1]

      -- Background and focus styling
      -- Draw background
      love.graphics.setColor(backgroundColor)
      love.graphics.rectangle('fill', self.x, self.y, self.width, self.height, props.cornerRadius or 4)

      -- Focus styling
      if (self.anim_p or 0) > 0.01 then
        love.graphics.setColor(focusColor[1], focusColor[2], focusColor[3], (focusColor[4] or 1) * self.anim_p)
        love.graphics.rectangle("fill", self.x, self.y, self.width, self.height, props.cornerRadius or 4)
      end

      -- Draw focus ripple
      if self.ripple_a and self.ripple_a > 0 then
          love.graphics.setColor(textColor[1], textColor[2], textColor[3], self.ripple_a)
          love.graphics.setLineWidth(1)
          
          local textX = self.x + 2 * leftPadding + iconSize
          local tw = font:getWidth(displayText)
          local content_cx = textX + math.min(tw, self.width - padding.horizontal) / 2
          love.graphics.circle("line", content_cx, cy, self.ripple_r)
      end
    -- Draw status indicator pill
      if props.indicator and props.indicator > 1 then
        love.graphics.setColor(indicatorColor)
        local pillWidth = 4 * (_G.scale or 1)
        local pillHeight = self.height * 0.6
        love.graphics.rectangle("fill", self.x + (2 * (_G.scale or 1)), self.y + (self.height - pillHeight) * 0.5, pillWidth, pillHeight, 2 * (_G.scale or 1), 2 * (_G.scale or 1))
      end
      if self.icon then
        local leftIcon = icon {
          name = self.icon,
          x = self.x + leftPadding,
          y = self.y + (self.height - iconSize) * 0.5,
          size = iconSize
        }
        leftIcon:draw()
      end

      -- Hardware scissor clipping without stencil buffer
      local sx, sy, sw, sh = love.graphics.getScissor()
      
      local available_width = self.width - padding.horizontal
      local tx1, ty1 = love.graphics.transformPoint(self.x + padding.horizontal, self.y)
      local tx2, ty2 = love.graphics.transformPoint(self.x + padding.horizontal + available_width, self.y + self.height)
      local nx, ny = math.min(tx1, tx2), math.min(ty1, ty2)
      local nw, nh = math.abs(tx2 - tx1), math.abs(ty2 - ty1)
      
      if sx then
          local ix = math.max(sx, nx)
          local iy = math.max(sy, ny)
          local ir = math.min(sx + sw, nx + nw)
          local ib = math.min(sy + sh, ny + nh)
          if ir > ix and ib > iy then
              love.graphics.setScissor(ix, iy, ir - ix, ib - iy)
          else
              love.graphics.setScissor(nx, ny, 0, 0)
          end
      else
          love.graphics.setScissor(nx, ny, nw, nh)
      end
      
      love.graphics.setColor(textColor)

      local textX = self.x + 2 * leftPadding + iconSize
      local textWidth = font:getWidth(displayText)

      if textWidth <= available_width then
        -- Center the text if it fits within the button
        love.graphics.printf(displayText, textX, self.y + topPadding, self.width, 'left')
      else
        -- Scroll the text if it's longer than the button width
        local offset = self.scrollOffset or 0
        textX = textX - offset
        love.graphics.print(displayText, textX, self.y + topPadding)

        -- Draw the wrapped text with a spacer to the right of the first text
        if offset > textWidth - available_width then
          love.graphics.print(spacer .. displayText, textX + textWidth, self.y + topPadding)
        end
      end

      if sx then
          love.graphics.setScissor(sx, sy, sw, sh)
      else
          love.graphics.setScissor()
      end
      love.graphics.pop()
    end
  }
end
