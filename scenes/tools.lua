local log = require("lib.log")
local json = require("lib.json")
local pprint = require("lib.pprint")
local scenes = require("lib.scenes")
local skyscraper = require("lib.skyscraper")
local channels = require("lib.backend.channels")
local configs = require("helpers.config")
local artwork = require("helpers.artwork")
local utils = require("helpers.utils")
local sound = require("lib.sound")

local component = require 'lib.gui.badr'
local popup = require 'lib.gui.popup'
local listitem = require 'lib.gui.listitem'
local scroll_container = require 'lib.gui.scroll_container'
local output_log = require 'lib.gui.output_log'
local label = require 'lib.gui.label'
local icon = require 'lib.gui.icon'
local virtual_keyboard = require 'lib.gui.virtual_keyboard'
local icon_input = require 'helpers.input'

-- Load button icons
local button_a_icon, button_b_icon
pcall(function() button_a_icon = love.graphics.newImage("assets/inputs/switch_button_a.png") end)
pcall(function() button_b_icon = love.graphics.newImage("assets/inputs/switch_button_b.png") end)


local tools = {}
local theme = configs.theme
local scraper_opts = {"screenscraper", "thegamesdb", "igdb"}
local scraper_index = 1
local theme_opts = {"dark", "light"}
local theme_index = 1
local muos_accent = true -- Legacy accent setting

local accent_mode = "muos" -- off | muos | custom
local custom_accent = "cbaa0f"
local initial_accent_mode, initial_custom_accent
local offline_mode = false -- Offline mode setting
local vk = nil

local function make_terminal_progress(progress)
    local width = 30
    local filled_width = math.floor(progress * width)
    local empty_width = width - filled_width
    local bar = ""
    for i = 1, filled_width do
        if i == filled_width and filled_width < width then
            bar = bar .. ">"
        else
            bar = bar .. "="
        end
    end
    for i = 1, empty_width do
        bar = bar .. "-"
    end
    return string.format("[%s] %d%%", bar, math.floor(progress * 100))
end

local menu, info_window, footer
local user_config, skyscraper_config

local dispatch_info

local region_popup, region_menu, region_list
local confirm_popup, confirm_popup_visible = nil, false
local clear_cache_popup_visible = false
local offline_popup_visible = false -- Offline mode confirmation popup
local confirm_fade, clear_cache_fade, offline_fade = 0, 0, 0 -- Zoom animation state
local manual_warning_visible, manual_warning_fade = false, 0
local video_warning_visible, video_warning_fade = false, 0
local accent_popup, accent_menu
local artwork_manager_running = false
local artwork_manager_ip = nil
local artwork_manager_status = ""
local REGEN_FILE = "/tmp/scrappy_regen.json"
local regen_check_timer = 0
local template_maker_running = false
local template_maker_ip = nil
local template_maker_status = ""
local TPL_REGEN_FILE = "/tmp/scrappy_tpl_regen.json"
local tpl_regen_check_timer = 0
local template_popup_visible = false
local template_fade = 0
local preset_popup, preset_menu
local preset_popup_visible = false
local preset_fade = 0

local grid_size_popup, grid_size_menu
local grid_size_popup_visible = false
local open_grid_size_settings

local missing_media_popup_visible = false
local missing_media_list = ""
local missing_media_fade = 0
local pending_capture_data = nil
local manage_presets_view = "main"
local manage_presets_platform = nil
local manage_presets_popup, manage_presets_menu
local platform_editor_popup, platform_editor_menu
local platform_choice_popup, platform_choice_menu
local supported_platforms_popup, supported_platforms_menu

local pending_region_prios = nil
local selected_region_index = 1
local region_prios = {}
local region_hold_dir = nil
local region_hold_time = 0
local region_repeat_acc = 0
local region_icon_scales = { navigate = 1, reorder = 1, confirm = 1 }
local default_region_prios = {"us", "wor", "eu", "jp", "ss", "uk", "au", "ame", "de", "cus", "cn", "kr", "asi", "br",
                              "sp", "fr", "gr", "it", "no", "dk", "nz", "nl", "pl", "ru", "se", "tw", "ca"}
local region_names = {
    ame = "American continent",
    asi = "Asia",
    au = "Australia",
    br = "Brazil",
    ca = "Canada",
    cn = "China",
    cus = "Custom",
    de = "Germany",
    dk = "Denmark",
    eu = "Europe",
    fr = "France",
    gr = "Greece",
    it = "Italy",
    jp = "Japan",
    kr = "Korea",
    nl = "Netherlands",
    no = "Norway",
    nz = "New Zealand",
    pl = "Poland",
    ru = "Russia",
    se = "Sweden",
    sp = "Spain",
    ss = "ScreenScraper",
    tw = "Taiwan",
    uk = "United Kingdom",
    us = "USA",
    wor = "World"
}

local region_action_ids = {"region_reset", "region_save"}

local function set_region_action_active(id)
    if not region_menu then
        return
    end
    for _, aid in ipairs(region_action_ids) do
        local it = region_menu ^ aid
        if it then
            it.active = (aid == id)
        end
    end

    -- Only show one focus indicator at a time. If an action is focused, clear
    -- the region list's active indicator.
    if id and region_list then
        for _, it in ipairs(region_list.children or {}) do
            it.active = false
        end
    end
end

local last_active_mode = "muos"

local function accent_status_text()
    if accent_mode == "off" then
        return "Off"
    end
    return "On"
end

-- Accent color presets
local accent_presets = {{
    name = "muOS Default",
    hex = "cbaa0f",
    is_muos = true
}, {
    name = "Blue",
    hex = "3498db"
}, {
    name = "Green",
    hex = "27ae60"
}, {
    name = "Purple",
    hex = "9b59b6"
}, {
    name = "Red",
    hex = "e74c3c"
}}

local function get_active_accent_hex()
    if accent_mode == "off" then
        return nil
    end
    if accent_mode == "custom" then
        return custom_accent
    end
    return "cbaa0f" -- muOS default
end

local function sanitize_hex(s)
    local raw = tostring(s or "")
    raw = raw:gsub("#", ""):gsub("%s+", "")
    raw = raw:lower()
    return raw
end

local function is_hex6(s)
    return type(s) == "string" and #s == 6 and s:match("^[0-9a-f]+$") ~= nil
end

local function sync_accent_to_config()
    if not user_config then
        return
    end
    user_config:insert("main", "accentMode", accent_mode)
    user_config:insert("main", "customAccent", custom_accent)
    user_config:insert("main", "muosAccent", (accent_mode ~= "off") and "1" or "0")
    user_config:insert("main", "accentSource", (accent_mode == "custom") and "custom" or "muos")
    user_config:save()
end

local function apply_theme_now(restore_id)
    -- Capture current focus if no specific ID was provided
    local last_id = restore_id
    if not last_id and menu and menu:getRoot().focusedElement then
        last_id = menu:getRoot().focusedElement.id
    end

    local theme_name = theme_opts[theme_index] or "dark"
    local muos_on = accent_mode ~= "off"
    configs.reload_theme(theme_name, muos_on)
    theme = configs.theme

    if accent_popup then
        accent_popup.visible = false
    end
    if region_popup then
        region_popup.visible = false
    end
    if vk and vk.visible then
        vk.visible = false
        _G.ui_overlay_active = false
    end
    vk = nil

    tools:load()

    -- Restore focus if we have an ID
    if last_id and menu then
        local element = menu ^ last_id
        if element then
            menu:setFocus(element)
        end
    end
end

local function update_accent_menu_text()
    if not menu then
        return
    end
    local item = menu ^ "accent_settings"
    if item then
        item.text = "Accent (current: " .. accent_status_text() .. ")"
    end
end

local function update_accent_popup_text()
    if not accent_menu then
        return
    end
    local it_mode = accent_menu ^ "accent_mode"
    if it_mode then
        local label = (accent_mode == "off") and "Off" or "On"
        it_mode.text = "Mode (current: " .. label .. ")"
    end
    
    local is_off = (accent_mode == "off")
    
    local it_edit = accent_menu ^ "accent_custom"
    if it_edit then
        it_edit.disabled = is_off
        it_edit.text = "Custom accent (current: #" .. tostring(custom_accent or "") .. ")"
    end
    
    local i = 1
    while true do
        local preset_item = accent_menu ^ ("preset_" .. i)
        if not preset_item then break end
        preset_item.disabled = is_off
        i = i + 1
    end
end

local function cycle_accent_mode()
    if accent_mode == "off" then
        accent_mode = last_active_mode
    else
        last_active_mode = accent_mode
        accent_mode = "off"
    end
    update_accent_popup_text()
    update_accent_menu_text()
end

local function on_edit_custom_accent()
    if not user_config then
        return
    end
    if not vk then
        vk = virtual_keyboard.create({
            title = "Custom Accent",
            placeholder = "RRGGBB",
            on_done = function(text)
                local hex = sanitize_hex(text)
                if not is_hex6(hex) then
                    dispatch_info("Invalid color", "Enter a 6-digit hex color like c29f0c")
                    return
                end
                custom_accent = hex
                sync_accent_to_config()
                update_accent_popup_text()
                update_accent_menu_text()
                if accent_popup then
                    accent_popup.visible = false
                end
                apply_theme_now()
                dispatch_info("Accent", "Changes saved.")
            end,
            on_cancel = function()
            end
        })
    end
    vk:show(custom_accent or "", "custom_accent")
end

local function close_accent_popup()
    if accent_popup and accent_popup.visible then
        accent_popup.visible = false
        sync_accent_to_config()
        update_accent_menu_text()
        apply_theme_now("accent_settings")
        
        -- Only notify if something actually changed
        local changed = (accent_mode ~= initial_accent_mode) or (custom_accent ~= initial_custom_accent)
        if changed then
            dispatch_info("Accent", "Changes saved.")
        end
    end
end

local function open_accent_settings()
    if not menu or not user_config then
        return
    end
    
    -- Capture initial state to detect changes on close
    initial_accent_mode = accent_mode
    initial_custom_accent = custom_accent

    local item_width = math.min(love.graphics.getWidth() - 120 * _G.scale, 560 * _G.scale)

    -- Helper to apply a preset color
    local function apply_preset(hex, is_muos)
        if is_muos then
            accent_mode = "muos"
        else
            custom_accent = hex
            accent_mode = "custom"
        end
        sync_accent_to_config()
        update_accent_popup_text()
        update_accent_menu_text()
        if accent_popup then
            accent_popup.visible = false
        end
        apply_theme_now()
        dispatch_info("Accent", "Changes saved.")
    end

    accent_menu = component:root{
        column = true,
        gap = 8 * _G.scale,
        width = item_width
    }

    -- Accent color swatch display
    local swatch_component = component {
        id = "color_swatch",
        width = item_width,
        height = 40 * _G.scale,
        draw = function(self)
            local active_hex = get_active_accent_hex()
            local swatch_size = 28 * _G.scale
            local padding = 10 * _G.scale
            local swatch_y = self.y + (self.height - swatch_size) / 2

            -- Draw background
            love.graphics.setColor(theme:read_color("button", "BUTTON_BACKGROUND", "#2d3436"))
            love.graphics.rectangle("fill", self.x, self.y, self.width, self.height, 6 * _G.scale, 6 * _G.scale)

            -- Draw color swatch
            if active_hex then
                local r = tonumber(active_hex:sub(1, 2), 16) / 255
                local g = tonumber(active_hex:sub(3, 4), 16) / 255
                local b = tonumber(active_hex:sub(5, 6), 16) / 255
                love.graphics.setColor(r, g, b, 1)
                love.graphics.rectangle("fill", self.x + padding, swatch_y, swatch_size, swatch_size, 4 * _G.scale, 4 * _G.scale)
                -- Border
                love.graphics.setColor(1, 1, 1, 0.5)
                love.graphics.rectangle("line", self.x + padding, swatch_y, swatch_size, swatch_size, 4 * _G.scale, 4 * _G.scale)
            else
                -- Disable accent color
                love.graphics.setColor(0.3, 0.3, 0.3, 1)
                love.graphics.rectangle("fill", self.x + padding, swatch_y, swatch_size, swatch_size, 4 * _G.scale, 4 * _G.scale)
                love.graphics.setColor(1, 1, 1, 0.3)
                love.graphics.line(self.x + padding, swatch_y, self.x + padding + swatch_size, swatch_y + swatch_size)
            end

            -- Draw label - show "muOS accent" for muOS mode, hex for custom
            love.graphics.setColor(theme:read_color("label", "LABEL_TEXT", "#dfe6e9"))
            local label_text
            if accent_mode == "off" then
                label_text = "Accent: Off"
            elseif accent_mode == "muos" then
                label_text = "Current: muOS accent"
            else
                label_text = "Current: #" .. (custom_accent or "cbaa0f")
            end
            local text_y = self.y + (self.height - love.graphics.getFont():getHeight()) / 2
            love.graphics.print(label_text, self.x + padding + swatch_size + 12 * _G.scale, text_y)
        end
    }

    accent_menu = accent_menu + swatch_component

    -- Mode toggle
    accent_menu = accent_menu + listitem {
        id = "accent_mode",
        text = "Mode: " .. ((accent_mode == "off") and "Off" or "On"),
        width = item_width,
        onClick = cycle_accent_mode,
        icon = "mode"
    }

    -- Use scroll container for presets to handle smaller screens or long lists
    local scroll_height = math.min(love.graphics.getHeight() - 280 * _G.scale, 240 * _G.scale)
    local preset_list = component {
        column = true,
        gap = 8 * _G.scale,
        width = item_width,
        height = 0
    }

    -- Presets header
    preset_list = preset_list + listitem {
        id = "accent_presets",
        text = "Presets",
        width = item_width,
        focusable = false,
        icon = "presets"
    }

    -- Preset color buttons
    for i, preset in ipairs(accent_presets) do
        preset_list = preset_list + listitem {
            id = "preset_" .. i,
            text = preset.name,
            width = item_width,
            disabled = (accent_mode == "off"),
            onClick = function()
                apply_preset(preset.hex, preset.is_muos)
            end
        }
    end

    accent_menu = accent_menu + (scroll_container {
        width = item_width,
        height = scroll_height,
        scroll_speed = 30
    } + preset_list)

    -- Custom color editor
    accent_menu = accent_menu + listitem {
        id = "accent_custom",
        text = "Custom accent (current: #" .. tostring(custom_accent or "cbaa0f") .. ")",
        width = item_width,
        onClick = on_edit_custom_accent,
        icon = "custom"
    }

    -- Close button
    accent_menu = accent_menu + listitem {
        id = "accent_close",
        text = "Close",
        width = item_width,
        onClick = close_accent_popup,
        icon = "refresh"
    }

    accent_menu:updatePosition(0, 0)
    accent_menu:focusFirstElement()
    accent_popup = popup {
        visible = true,
        title = "Accent Settings",
        id = "accent_popup"
    }
    accent_popup.children = {accent_menu}
    update_accent_popup_text()
end

user_config, skyscraper_config = configs.user_config, configs.skyscraper_config
local finished_tasks = 0
local command_output = ""

dispatch_info = function(title, content)
    local scraping_log = info_window ^ "scraping_log"
    if title then
        info_window.title = title
        command_output = "" -- Reset command output buffer on new title
        if scraping_log then scraping_log.text = "" end
    end
    if content ~= nil then
        local text = tostring(content)
        if scraping_log then
            if scraping_log.text == "" then
                scraping_log.text = text
            else
                scraping_log.text = scraping_log.text .. "\n" .. text
            end
        end
    end
    info_window.visible = true
    info_window.fade = 0 -- Reset for zoom animation
end

local function update_state()
    local t = channels.SKYSCRAPER_OUTPUT:pop()
    if t then
        if t.log and string.match(t.log, "%[gen%] Finished \"fake%-rom\"") then
            local f = io.open("/tmp/scrappy_preview_done.txt", "w")
            if f then
                f:write(tostring(os.time()))
                f:close()
            end
        end
        if t.data and next(t.data) then
            dispatch_info(string.format("Updating cache for %s, please wait...", t.data.platform))
        end
        if t.success ~= nil and t.title then
            if t.title ~= "fake-rom" and t.original_filename ~= "fake-rom" then
                finished_tasks = finished_tasks + 1
                dispatch_info(nil, string.format("Finished game: %s", t.title))
                if t.success then
                    artwork.copy_to_catalogue(t.platform, t.title)
                end
            end
        end
        if t.command_finished then
            dispatch_info("Updated cache", "Cache has been updated.")
            finished_tasks = 0
            log.write("Cache updated successfully")
            artwork.process_cached_data()
        end
    end
end

local function update_task_state()
    local t = channels.TASK_OUTPUT:pop()
    if t then
        if t.error and t.error ~= "" and not string.match(t.error or "", "fake%-rom") then
            dispatch_info("Error", t.error)
        end
        if t.output and t.output ~= "" and not string.match(t.output or "", "fake%-rom") then
            if t.command ~= "backup" and t.command ~= "backup_sd1" then
                command_output = command_output .. t.output .. "\n"
                local scraping_log = info_window ^ "scraping_log"
                if scraping_log then
                    scraping_log.text = command_output
                end
            end
        end
        if t.progress then
            if t.command == "backup" or t.command == "backup_sd1" then
                local pb_text = make_terminal_progress(t.progress)
                local initial_msg = "Please wait...\n\nThis process may take a considerable amount of time depending on the size of your scraped media cache."
                local scraping_log = info_window ^ "scraping_log"
                if scraping_log then
                    scraping_log.text = initial_msg .. "\n\n" .. pb_text
                end
            end
        end
        if t.command_finished then
            if t.command == "backup" then
                dispatch_info("Backed up cache",
                    "Cache has been backed up to SD2/ARCHIVE.\nYou can restore it using the muOS Archive Manager")
                log.write("Cache backed up successfully")
            elseif t.command == "backup_sd1" then
                dispatch_info("Backed up cache",
                    "Cache has been backed up to SD1/ARCHIVE.\nYou can restore it using the muOS Archive Manager")
                log.write("Cache backed up successfully to SD1")
            elseif t.command == "backup_config_sd1" then
                dispatch_info("Backed up config",
                    "Scraper settings and API credentials (ScreenScraper, TheGamesDB, IGDB) have been backed up to SD1/ARCHIVE.\n\nIMPORTANT: Do not share this configuration backup with anyone, as it contains your private API credentials and personal settings.\n\nYou can restore them using the muOS Archive Manager.")
                log.write("Scraper config backed up successfully to SD1")
            elseif t.command == "migrate" then
                dispatch_info("Migrated cache", "Cache has been migrated to SD2.")
                skyscraper_config:insert("main", "cacheFolder", "\"/mnt/sdcard/scrappy_cache/\"")
                skyscraper_config:save()
                log.write("Cache migrated successfully")
            elseif t.command == "update_app" then
                if t.success ~= false then
                    dispatch_info("Updated Scrappy", "Scrappy has been updated to the latest version.\nPlease restart the app to apply changes.")
                    log.write("Scrappy updated successfully")
                else
                    local err_msg = t.last_line or "Update failed. Check your internet connection or download the release manually."
                    dispatch_info("Update Failed", err_msg)
                    log.write("Scrappy update failed: " .. tostring(err_msg))
                end
            end
        end
    end
end

local function on_refresh_press()
    user_config:load_platforms()
    user_config:save()
    dispatch_info("Refreshed platforms", "Platforms have been refreshed. \nPlease return to Settings to select them.")
end

local function on_update_press()
    log.write("Updating cache")
    local platforms = user_config:get().platforms

    dispatch_info("Updating cache", "Updating cache, please wait...")

    for src, dest in utils.orderedPairs(platforms or {}) do
        if dest ~= "unmapped" then
            local platform_path = user_config:get_platform_path(src)
            if platform_path and platform_path ~= "" then
                skyscraper.fetch_artwork(platform_path, src, dest)
            end
        end
    end
end

local function on_import_press()
    log.write("Importing custom data")
    dispatch_info("Importing custom data", "Running import command...")
    local import_path = WORK_DIR .. "/static/.skyscraper/import"
    local lookup_folders = {}

    for _, item in ipairs(nativefs.getDirectoryItems(import_path) or {}) do
        local file_info = nativefs.getInfo(string.format("%s/%s", import_path, item))
        if file_info and file_info.type == "directory" then
            table.insert(lookup_folders, item)
        end
    end

    if #lookup_folders == 0 then
        log.write("Import Error: No folders to import")
        dispatch_info("Error", "Error: no folders to import.")
        return
    end

    local platforms = user_config:get().platforms

    local any_match = false

    for _, folder in ipairs(lookup_folders) do
        for src, dest in utils.orderedPairs(platforms or {}) do
            if folder == dest then
                local platform_path = user_config:get_platform_path(src)
                if platform_path and platform_path ~= "" then
                    any_match = true
                    skyscraper.custom_import(platform_path, dest)
                end
            end
        end
    end

    if not any_match then
        log.write("No matching platforms found")
        dispatch_info("Error", "Error: No matching platforms found.")
        return
    end
end

local function on_change_scraper()
    local index = scraper_index + 1
    if index > #scraper_opts then
        index = 1
    end
    local item = menu ^ "scraper_module"

    skyscraper.module = scraper_opts[index]
    scraper_index = index
    item.text = "Change Skyscraper Module (current: " .. scraper_opts[scraper_index] .. ")"

    -- Persist the selection to config
    user_config:insert("main", "scraperModule", scraper_opts[index])
    user_config:save()
end

local function on_change_theme()
    local index = theme_index + 1
    if index > #theme_opts then
        index = 1
    end
    local item = menu ^ "theme_toggle"

    theme_index = index
    item.text = "Change Theme (current: " .. theme_opts[theme_index] .. ")"

    -- Persist the selection to config
    user_config:insert("main", "theme", theme_opts[index])
    user_config:save()

    apply_theme_now()
    dispatch_info("Theme Changed", "Theme applied.")
end

local function on_open_accent_settings()
    open_accent_settings()
end

local function on_toggle_offline_mode()
    if offline_mode then
        -- Already ON, disable directly
        offline_mode = false
        local item = menu ^ "offline_toggle"
        if item then
            item.text = "Offline Mode: OFF"
        end
        user_config:insert("main", "offlineMode", "0")
        user_config:save()
        dispatch_info("Offline Mode",
            "Offline mode has been disabled. \nPlease restart the application for the changes to take effect.")
    else
        -- Show confirmation popup before enabling
        offline_popup_visible = true
        offline_fade = 0
    end
end

local function on_confirm_offline_mode()
    sound.play("nav_confirm")
    offline_popup_visible = false
    offline_mode = true
    local item = menu ^ "offline_toggle"
    if item then
        item.text = "Offline Mode: ON"
    end
    user_config:insert("main", "offlineMode", "1")
    user_config:save()
    dispatch_info("Offline Mode",
        "Offline mode has been enabled. \nPlease restart the application for the changes to take effect.")
end

local function on_cancel_offline_mode()
    sound.play("nav_back")
    offline_popup_visible = false
end

local function set_skyscraper_media_toggle(config_key, item_id, label_prefix, enabled)
    skyscraper_config:insert("main", config_key, enabled and '"true"' or '"false"')
    skyscraper_config:save()
    local item = menu and (menu ^ item_id)
    if item then
        item.text = label_prefix .. ": " .. (enabled and "ON" or "OFF")
    end
    if sound.enabled then
        sound.play(enabled and "nav_confirm" or "nav_back")
    end
end

local function on_confirm_manual_warning()
    manual_warning_visible = false
    set_skyscraper_media_toggle("manuals", "manual_toggle", "Scrape Game Manuals", true)
end

local function on_cancel_manual_warning()
    manual_warning_visible = false
    if sound.enabled then
        sound.play("nav_back")
    end
end

local function on_confirm_video_warning()
    video_warning_visible = false
    set_skyscraper_media_toggle("videos", "video_toggle", "Video Preview Scraping", true)
end

local function on_cancel_video_warning()
    video_warning_visible = false
    if sound.enabled then
        sound.play("nav_back")
    end
end

local function trim(s)
    return (tostring(s or ""):gsub("^%s+", ""):gsub("%s+$", ""))
end

local function parse_region_prios(str)
    local raw = utils.strip_quotes(str or "")
    local list = {}
    for part in tostring(raw):gmatch("[^,]+") do
        local p = trim(part)
        if p ~= "" then
            table.insert(list, p)
        end
    end
    if #list == 0 then
        for _, k in ipairs(default_region_prios) do
            table.insert(list, k)
        end
    end
    return list
end

local function rebuild_region_list(focus_index)
    if not region_list then
        return
    end
    region_list.children = {}
    region_list.height = 0

    for i, key in ipairs(region_prios) do
        local name = region_names[key] or ""
        local label = name ~= "" and (key .. " - " .. name) or key
        region_list = region_list + listitem {
            id = "region_" .. tostring(i),
            text = string.format("%02d. %s", i, label),
            width = region_list.width,
            onFocus = function()
                selected_region_index = i
                for _, it in ipairs(region_list.children) do
                    it.active = (it.id == ("region_" .. tostring(i)))
                end

                -- Only show one focus indicator at a time. If a region is focused,
                -- clear action highlights.
                set_region_action_active(nil)
            end,
            active = (i == selected_region_index),
            indicator = 1
        }
    end

    local idx = focus_index or selected_region_index
    idx = math.max(1, math.min(#region_list.children, idx))
    selected_region_index = idx
    local focus_item = region_list % ("region_" .. tostring(idx))
    if focus_item and region_menu then
        region_menu:setFocus(focus_item)
    elseif region_menu then
        region_menu:focusFirstElement()
    end
end

local function move_region(delta)
    if #region_prios < 2 then
        return
    end
    local i = math.max(1, math.min(#region_prios, selected_region_index))
    local j = i + delta
    if j < 1 or j > #region_prios then
        return
    end
    sound.play("option")
    region_prios[i], region_prios[j] = region_prios[j], region_prios[i]
    selected_region_index = j
    rebuild_region_list(selected_region_index)
end

local function reset_region_prios()
    region_prios = {}
    for _, k in ipairs(default_region_prios) do
        table.insert(region_prios, k)
    end
    selected_region_index = 1
    rebuild_region_list(1)
end

-- Recursively delete all contents of a directory
local function clear_directory(path)
    local items = nativefs.getDirectoryItems(path)
    if not items then
        return
    end
    for _, item in ipairs(items) do
        local full_path = path .. "/" .. item
        local info = nativefs.getInfo(full_path)
        if info then
            if info.type == "directory" then
                clear_directory(full_path)
                nativefs.remove(full_path)
            else
                nativefs.remove(full_path)
            end
        end
    end
end

-- Get the cache folder path from config
local function get_cache_path()
    local cache_path = skyscraper_config:read("main", "cacheFolder")
    cache_path = utils.strip_quotes(cache_path or "")
    if cache_path == "" then
        cache_path = WORK_DIR .. "/data/cache"
    end
    return cache_path
end

-- Clear all cache locations on SD1 and SD2
local function clear_all_caches()
    -- 1. Clear the default SD1 cache
    local sd1_cache = WORK_DIR .. "/data/cache"
    log.write("Clearing SD1 cache: " .. sd1_cache)
    clear_directory(sd1_cache)

    -- Clear secondary storage cache
    local sd2_cache = "/mnt/sdcard/scrappy_cache"
    log.write("Clearing SD2 cache: " .. sd2_cache)
    clear_directory(sd2_cache)

    -- Clear custom cache folder
    local config_cache = skyscraper_config:read("main", "cacheFolder")
    config_cache = utils.strip_quotes(config_cache or "")
    if config_cache ~= "" and config_cache ~= sd2_cache then
        log.write("Clearing custom configured cache: " .. config_cache)
        clear_directory(config_cache)
    end
end

-- Called when user confirms cache deletion
local function on_confirm_missing_media()
    if pending_capture_data then
        local p = pending_capture_data
        local ok = skyscraper.create_preset(p.platform, p.hash, p.name)
        if ok then
            if manage_presets_popup then manage_presets_popup.visible = false end
            dispatch_info("Success", "Captured preset: " .. p.name .. "\n(Note: Some media was missing)")
        else
            dispatch_info("Error", "Could not create preset: " .. p.name .. "\n(Folder creation failed)")
        end
        pending_capture_data = nil
    end
    sound.play("nav_confirm")
    missing_media_popup_visible = false
end

local function on_cancel_missing_media()
    sound.play("nav_back")
    pending_capture_data = nil
    missing_media_popup_visible = false
end

local function on_confirm_cache_clear()
    -- Clear all potential caches
    clear_all_caches()

    -- Save the pending region priorities
    if pending_region_prios then
        -- Keep it strictly comma-separated for Skyscraper config parsing.
        local joined = table.concat(pending_region_prios, ",")
        skyscraper_config:insert("main", "regionPrios", string.format('"%s"', joined))
        skyscraper_config:save()
        log.write("Region priorities saved")
    end

    -- Close popups
    sound.play("nav_confirm")
    confirm_popup_visible = false
    pending_region_prios = nil
    if region_popup then
        region_popup.visible = false
    end
    dispatch_info("Region Priorities Saved", "Cache has been cleared and region priorities updated.")
end

-- Called when user cancels cache deletion
local function on_cancel_cache_clear()
    sound.play("nav_back")
    confirm_popup_visible = false
    pending_region_prios = nil
end

-- Show the cache warning confirmation popup
local function show_cache_warning()
    confirm_popup_visible = true
    confirm_fade = 0
end

-- Standalone clear cache functions
local function on_confirm_clear_cache_standalone()
    sound.play("nav_confirm")
    clear_all_caches()
    clear_cache_popup_visible = false
    dispatch_info("Cache Cleared", "Skyscraper cache has been cleared.\nYou will need to re-scrape your ROMs.")
end

local function on_cancel_clear_cache_standalone()
    sound.play("nav_back")
    clear_cache_popup_visible = false
end

local function on_clear_cache_press()
    clear_cache_popup_visible = true
    clear_cache_fade = 0
end

local function save_region_prios()
    -- Store pending changes and show confirmation
    pending_region_prios = {}
    for i, v in ipairs(region_prios) do
        pending_region_prios[i] = v
    end
    show_cache_warning()
end

local function open_region_editor()
    region_prios = parse_region_prios(skyscraper_config:read("main", "regionPrios"))
    selected_region_index = 1

    region_menu = component:root{
        column = true,
        gap = 10 * _G.scale
    }
    local item_width = math.min(love.graphics.getWidth() - 120 * _G.scale, 560 * _G.scale)
    local list_height = math.min(love.graphics.getHeight() - 220 * _G.scale, 360 * _G.scale)

    region_list = component {
        id = "region_list",
        column = true,
        gap = 0,
        width = item_width,
        height = 0
    }
    rebuild_region_list(1)

    region_menu = region_menu + (component {
        row = true,
        gap = 6 * _G.scale
    } + (component {
        width = 22 * _G.scale, height = 32 * _G.scale,
        onUpdate = function(self, dt)
            self.icon_scale = self.icon_scale or 1
            local pressed = icon_input.isEventDown("up") or icon_input.isEventDown("down")
            if pressed then
                self.icon_scale = self.icon_scale + (0.6 - self.icon_scale) * 30 * dt
            else
                if self.icon_scale < 1 then
                    self.icon_scale = self.icon_scale + (1 - self.icon_scale) * 15 * dt
                    if self.icon_scale > 0.99 then self.icon_scale = 1 end
                end
            end
        end,
        draw = function(self)
            love.graphics.push()
            love.graphics.translate(self.x + 11 * _G.scale, self.y + 16 * _G.scale)
            love.graphics.scale(self.icon_scale or 1)
            love.graphics.translate(-(self.x + 11 * _G.scale), -(self.y + 16 * _G.scale))
            local dpad = icon { name = "dpad", size = 22 * _G.scale }
            dpad.x, dpad.y = self.x, self.y + (self.height - 22 * _G.scale) / 2
            dpad:draw()
            love.graphics.pop()
        end
    }) + label {
        text = "Navigate •",
        y = (32 * _G.scale - love.graphics.getFont():getHeight()) / 2
    } + (component {
        width = 22 * _G.scale, height = 32 * _G.scale,
        onUpdate = function(self, dt)
            self.icon_scale = self.icon_scale or 1
            local pressed = icon_input.isEventDown("left") or icon_input.isEventDown("right")
            if pressed then
                self.icon_scale = self.icon_scale + (0.6 - self.icon_scale) * 30 * dt
            else
                if self.icon_scale < 1 then
                    self.icon_scale = self.icon_scale + (1 - self.icon_scale) * 15 * dt
                    if self.icon_scale > 0.99 then self.icon_scale = 1 end
                end
            end
        end,
        draw = function(self)
            love.graphics.push()
            love.graphics.translate(self.x + 11 * _G.scale, self.y + 16 * _G.scale)
            love.graphics.scale(self.icon_scale or 1)
            love.graphics.translate(-(self.x + 11 * _G.scale), -(self.y + 16 * _G.scale))
            local dpad = icon { name = "dpad_horizontal", size = 22 * _G.scale }
            dpad.x, dpad.y = self.x, self.y + (self.height - 22 * _G.scale) / 2
            dpad:draw()
            love.graphics.pop()
        end
    }) + label {
        text = "Reorder •",
        y = (32 * _G.scale - love.graphics.getFont():getHeight()) / 2
    } + (component {
        width = 22 * _G.scale, height = 32 * _G.scale,
        onUpdate = function(self, dt)
            self.icon_scale = self.icon_scale or 1
            local pressed = icon_input.isEventDown("return")
            if pressed then
                self.icon_scale = self.icon_scale + (0.6 - self.icon_scale) * 30 * dt
            else
                if self.icon_scale < 1 then
                    self.icon_scale = self.icon_scale + (1 - self.icon_scale) * 15 * dt
                    if self.icon_scale > 0.99 then self.icon_scale = 1 end
                end
            end
        end,
        draw = function(self)
            love.graphics.push()
            love.graphics.translate(self.x + 11 * _G.scale, self.y + 16 * _G.scale)
            love.graphics.scale(self.icon_scale or 1)
            love.graphics.translate(-(self.x + 11 * _G.scale), -(self.y + 16 * _G.scale))
            local btn = icon { name = "button_a", size = 22 * _G.scale }
            btn.x, btn.y = self.x, self.y + (self.height - 22 * _G.scale) / 2
            btn:draw()
            love.graphics.pop()
        end
    }) + label {
        text = "Confirm",
        y = (32 * _G.scale - love.graphics.getFont():getHeight()) / 2
    }) + (scroll_container {
        width = item_width,
        height = list_height,
        scroll_speed = 30
    } + region_list) + listitem {
        id = "region_reset",
        text = "Reset to default",
        width = item_width,
        onClick = reset_region_prios,
        onFocus = function()
            set_region_action_active("region_reset")
        end,
        icon = "refresh"
    } + listitem {
        id = "region_save",
        text = "Save",
        width = item_width,
        onClick = save_region_prios,
        onFocus = function()
            set_region_action_active("region_save")
        end,
        icon = "save"
    }

    region_menu:updatePosition(0, 0)
    region_menu:focusFirstElement()

    region_popup = popup {
        visible = true,
        title = "Region Priorities",
        id = "region_popup"
    }
    region_popup.children = {region_menu}
end

local function on_reset_configs()
    user_config:start_fresh()
    skyscraper_config:start_fresh()
    dispatch_info("Configs reset", "Configs have been reset.")
end

local function on_clear_logs()
    local count = log.clear_logs()
    dispatch_info("Logs Cleared", string.format("Removed %d log file%s.", count, count == 1 and "" or "s"))
end

local function on_select_preset(name)
    skyscraper.apply_sample_preset(name)
    if user_config then
        user_config:insert("main", "samplePreset", name)
        user_config:save()
    end
    local artwork_xml = skyscraper_config:read("main", "artworkXml")
    artwork_xml = utils.strip_quotes(artwork_xml or "box2d")
    skyscraper.update_sample(artwork_xml)
    preset_popup_visible = false
    dispatch_info("Preview Updated", "Artwork preset changed to: " .. name)
end

local function open_preset_selector()
    local presets = skyscraper.get_sample_presets()
    if #presets == 0 then
        dispatch_info("No Presets", "No presets found in sample/presets folder.")
        return
    end

    local item_width = math.min(love.graphics.getWidth() - 120 * _G.scale, 560 * _G.scale)
    local list_height = math.min(love.graphics.getHeight() - 220 * _G.scale, 380 * _G.scale)

    preset_menu = component:root{
        column = true,
        gap = 8 * _G.scale,
        width = item_width
    }

    local preset_list = component {
        column = true,
        gap = 8 * _G.scale,
        width = item_width,
        height = 0
    }

    for _, name in ipairs(presets) do
        preset_list = preset_list + listitem {
            text = name,
            width = item_width,
            onClick = function()
                on_select_preset(name)
            end
        }
    end

    preset_menu = preset_menu + (scroll_container {
        width = item_width,
        height = list_height,
        scroll_speed = 30
    } + preset_list)

    preset_menu = preset_menu + listitem {
        text = "Cancel",
        width = item_width,
        onClick = function()
            preset_popup_visible = false
        end,
        icon = "refresh"
    }

    preset_menu:updatePosition(0, 0)
    preset_menu:focusFirstElement()
    
    preset_popup = popup {
        visible = true,
        title = "Select Preview Preset",
        id = "preset_popup"
    }
    preset_popup.children = {preset_menu}
    preset_popup_visible = true
    preset_fade = 0
end


local function open_capture_name_input(platform, hash, title)
    if not vk then
        vk = virtual_keyboard.create({
            title = "Preset Name",
            placeholder = "Enter name"
        })
    end

    -- Refresh callbacks to prevent stale closures
    vk.on_done = function(text)
        if text == "" then return end
        
        -- Sanitize the preset name for filesystem compatibility
        local safe_name = utils.sanitize_filename(text)
        
        local missing = skyscraper.get_missing_media(platform, hash)
        if #missing > 0 then
            pending_capture_data = { platform = platform, hash = hash, name = safe_name }
            missing_media_list = table.concat(missing, ", ")
            missing_media_popup_visible = true
            -- VK will automatically hide
        else
            local ok = skyscraper.create_preset(platform, hash, safe_name)
            if ok then
                if manage_presets_popup then manage_presets_popup.visible = false end
                dispatch_info("Success", "Captured preset: " .. safe_name .. "\n(You can now select it in Change Preview Game Artwork)")
            else
                dispatch_info("Error", "Could not create preset: " .. safe_name .. "\n(Folder creation failed)")
            end
        end
    end
    vk.on_cancel = function() end

    vk.title = "Step 3/3: Preset Name"
    vk:show(title or hash, "preset_name")
end

local function open_capture_rom_selector(platform)
    local roms = skyscraper.get_cache_roms(platform)
    if #roms == 0 then
        dispatch_info("No Media", "No artwork found in cache for platform: " .. platform)
        if manage_presets_popup then manage_presets_popup.visible = false end
        return
    end
    
    local item_width = math.min(love.graphics.getWidth() - 120 * _G.scale, 560 * _G.scale)
    local list_height = math.min(love.graphics.getHeight() - 220 * _G.scale, 380 * _G.scale)
    
    local selector_menu = component:root{ column = true, gap = 8 * _G.scale, width = item_width }
    local rom_list = component { column = true, gap = 8 * _G.scale, width = item_width, height = 0 }
    
    for _, r in ipairs(roms) do
        rom_list = rom_list + listitem {
            text = r.title,
            width = item_width,
            onClick = function() open_capture_name_input(platform, r.hash, r.title) end
        }
    end
    
    selector_menu = selector_menu + (scroll_container { width = item_width, height = list_height, scroll_speed = 30 } + rom_list)
    
    selector_menu:updatePosition(0, 0)
    selector_menu:focusFirstElement()
    manage_presets_menu = selector_menu -- Keep reference for update
    manage_presets_view = "capture_roms"
    manage_presets_platform = platform -- Store for back navigation if needed
    manage_presets_popup.title = "Step 2/3: Select Game ROM"
    manage_presets_popup.children = {selector_menu}
end

local function open_capture_platform_selector()
    local platforms = skyscraper.get_cache_platforms()
    if #platforms == 0 then
        dispatch_info("No Data", "No scraped data found in your cache.\n(Scrape some ROMs first!)")
        if manage_presets_popup then manage_presets_popup.visible = false end
        return
    end
    
    local item_width = math.min(love.graphics.getWidth() - 120 * _G.scale, 560 * _G.scale)
    local list_height = math.min(love.graphics.getHeight() - 220 * _G.scale, 380 * _G.scale)
    
    local selector_menu = component:root{ column = true, gap = 8 * _G.scale, width = item_width }
    local platform_list = component { column = true, gap = 8 * _G.scale, width = item_width, height = 0 }
    
    for _, p in ipairs(platforms) do
        platform_list = platform_list + listitem {
            text = p,
            width = item_width,
            onClick = function() open_capture_rom_selector(p) end
        }
    end
    
    selector_menu = selector_menu + (scroll_container { width = item_width, height = list_height, scroll_speed = 30 } + platform_list)
    
    selector_menu:updatePosition(0, 0)
    selector_menu:focusFirstElement()
    manage_presets_menu = selector_menu -- Keep reference for update
    manage_presets_view = "capture_platforms"
    manage_presets_popup.title = "Step 1/3: Select Platform"
    manage_presets_popup.children = {selector_menu}
end

local function open_delete_preset_selector(is_refresh)
    local presets = skyscraper.get_sample_presets()
    local custom_presets = {}
    for _, p in ipairs(presets) do
        if p ~= "Streets of Rage" then table.insert(custom_presets, p) end
    end
    
    if #custom_presets == 0 then
        if not is_refresh then
            dispatch_info("No Custom Presets", "Only default preset found. You can't delete it.")
        end
        if manage_presets_popup then manage_presets_popup.visible = false end
        return
    end
    
    local item_width = math.min(love.graphics.getWidth() - 120 * _G.scale, 560 * _G.scale)
    local list_height = math.min(love.graphics.getHeight() - 220 * _G.scale, 380 * _G.scale)
    
    local selector_menu = component:root{ column = true, gap = 8 * _G.scale, width = item_width }
    local p_list = component { column = true, gap = 8 * _G.scale, width = item_width, height = 0 }
    
    for _, p in ipairs(custom_presets) do
        p_list = p_list + listitem {
            text = p,
            width = item_width,
            onClick = function()
                skyscraper.delete_preset(p)
                dispatch_info("Deleted", "Deleted preset: " .. p)
                open_delete_preset_selector(true) -- Refresh list
            end
        }
    end
    
    selector_menu = selector_menu + (scroll_container { width = item_width, height = list_height, scroll_speed = 30 } + p_list)
    
    selector_menu:updatePosition(0, 0)
    selector_menu:focusFirstElement()
    manage_presets_menu = selector_menu -- Keep reference for update
    manage_presets_view = "delete_presets"
    manage_presets_popup.title = "Select Preset to Remove"
    manage_presets_popup.children = {selector_menu}
end

local function open_manage_presets_menu()
    local item_width = math.min(love.graphics.getWidth() - 120 * _G.scale, 560 * _G.scale)
    local menu_root = component:root{
        column = true,
        gap = 8 * _G.scale,
        width = item_width
    }
    
    menu_root = menu_root + listitem {
        text = "Capture Preset from ROM",
        width = item_width,
        onClick = open_capture_platform_selector,
        icon = "capture"
    } + listitem {
        text = "Remove Existing Preset",
        width = item_width,
        onClick = open_delete_preset_selector,
        icon = "remove"
    } + listitem {
        text = "Close",
        width = item_width,
        onClick = function()
            if manage_presets_popup then
                manage_presets_popup.visible = false
            end
        end,
        icon = "refresh"
    }
    
    menu_root:updatePosition(0, 0)
    menu_root:focusFirstElement()
    manage_presets_menu = menu_root -- Keep reference for update
    manage_presets_view = "main"
    
    if not manage_presets_popup then
        manage_presets_popup = popup {
            visible = true,
            title = "Manage Preview Presets",
            id = "manage_presets_popup"
        }
    end
    manage_presets_popup.title = "Manage Preview Presets"
    manage_presets_popup.children = {menu_root}
    manage_presets_popup.visible = true
end

local function open_platform_editor(is_refresh)
    local item_width = math.min(love.graphics.getWidth() - 120 * _G.scale, 560 * _G.scale)
    local list_height = math.min(love.graphics.getHeight() - 220 * _G.scale, 380 * _G.scale)

    local selector_menu = component:root{ column = true, gap = 8 * _G.scale, width = item_width }
    local p_list = component { column = true, gap = 8 * _G.scale, width = item_width, height = 0 }

    -- 1. Add New Platform Mapping Button
    p_list = p_list + listitem {
        text = "Add New Platform Mapping",
        width = item_width,
        icon = "new",
        onClick = function()
            vk = virtual_keyboard.create({
                title = "1/2: Enter ROM Folder Name",
                placeholder = "ex: Folder name/path from ROMS folder...",
                on_done = function(folder_name)
                    if folder_name == "" then return end
                    -- Now ask for Skyscraper Platform ID
                    vk = virtual_keyboard.create({
                        title = "2/2: Enter Platform ID",
                        placeholder = "Attach a supported Platform ID for '" .. folder_name .. "'...",
                        on_done = function(platform_id)
                            if platform_id == "" then return end
                            
                            -- Save to config.ini
                            user_config:insert("platforms", folder_name, platform_id)
                            user_config:insert("platformsSelected", folder_name, "1")
                            
                            -- Set root if not already present
                            if not user_config:read("platformRoots", folder_name) then
                                local roms_paths = user_config:get_all_rom_paths()
                                local roms_path = roms_paths and roms_paths[1] or ""
                                user_config:insert("platformRoots", folder_name, roms_path)
                            end
                            
                            user_config:save()
                            sound.play("nav_confirm")
                            open_platform_editor(true)
                        end,
                        on_cancel = function()
                            sound.play("nav_back")
                            open_platform_editor(true)
                        end
                    })
                    vk:show("", "")
                end,
                on_cancel = function()
                    sound.play("nav_back")
                    open_platform_editor(true)
                end
            })
            vk:show("", "")
        end
    }

    -- 1.5. View Supported Skyscraper IDs Button
    p_list = p_list + listitem {
        text = "View Supported Platform IDs",
        width = item_width,
        icon = "view",
        onClick = function()
            local list_menu = component:root{ column = true, gap = 8 * _G.scale, width = item_width }
            local list_p = component { column = true, gap = 6 * _G.scale, width = item_width, height = 0 }
            
            local supported = {
                '3do', '3ds', 'actionmax', 'ags', 'amiga', 'amstradcpc', 'apple2', 'apple2gs',
                'arcade', 'arcadia', 'arduboy', 'astrocade', 'atari2600', 'atari5200', 'atari7800',
                'atari800', 'atarijaguar', 'atarijaguarcd', 'atarilynx', 'atarist', 'atomiswave',
                'bbcmicro', 'c128', 'c64', 'cd32', 'cdi', 'cdtv', 'channelf', 'coco', 'coleco',
                'crvision', 'daphne', 'dragon32', 'dreamcast', 'easyrpg', 'fba', 'fds', 'fm7', 'fmtowns',
                'gameandwatch', 'gamecom', 'gamegear', 'gb', 'gba', 'gbc', 'gc', 'gmaster', 'intellivision',
                'j2me', 'love', 'macintosh', 'mame', 'mame-advmame', 'mame-libretro', 'mame-mame4all',
                'mastersystem', 'megadrive', 'megaduck', 'moto', 'msx', 'msx2', 'n64', 'n64dd', 'naomi',
                'naomi2', 'nds', 'neogeo', 'neogeocd', 'nes', 'ngp', 'ngpc', 'openbor', 'oric', 'palm',
                'pc', 'pc88', 'pc98', 'pcengine', 'pcenginecd', 'pcfx', 'pico8', 'plus4', 'pokemini',
                'ports', 'ps2', 'ps3', 'ps4', 'ps5', 'psp', 'psvita', 'psx', 'pv1000', 'samcoupe', 'saturn',
                'scummvm', 'scv', 'sega32x', 'segacd', 'sg-1000', 'snes', 'solarus', 'steam', 'stratagus',
                'supervision', 'switch', 'symbian', 'ti99', 'tic80', 'trs-80', 'vectrex', 'vic20', 'videopac',
                'vircon32', 'virtualboy', 'vsmile', 'wii', 'wiiu', 'wonderswan', 'wonderswancolor', 'x1',
                'x68000', 'xbox', 'xbox360', 'zmachine', 'zx81', 'zxspectrum'
            }
            
            for _, platform in ipairs(supported) do
                list_p = list_p + listitem {
                    text = platform,
                    width = item_width,
                    onClick = function()
                        sound.play("nav_confirm")
                    end
                }
            end
            
            list_menu = list_menu + (scroll_container { width = item_width, height = list_height, scroll_speed = 30 } + list_p)
            list_menu = list_menu + listitem {
                text = "Back",
                width = item_width,
                onClick = function()
                    sound.play("nav_back")
                    supported_platforms_popup.visible = false
                end
            }
            list_menu:updatePosition(0, 0)
            list_menu:focusFirstElement()
            
            supported_platforms_menu = list_menu
            
            if not supported_platforms_popup then
                supported_platforms_popup = popup {
                    visible = true,
                    title = "Supported Platform IDs",
                    id = "supported_platforms_popup"
                }
            end
            supported_platforms_popup.children = { list_menu }
            supported_platforms_popup.visible = true
        end
    }

    -- Current Platform Mappings header
    p_list = p_list + listitem {
        id = "current_platforms_header",
        text = "Current Platform Mappings",
        width = item_width,
        focusable = false,
        icon = "plugin"
    }

    -- 2. List currently mapped platforms from user_config
    local platforms = user_config:get().platforms or {}
    local keys_to_show = {}
    for k, v in pairs(platforms) do
        table.insert(keys_to_show, { folder = k, id = v })
    end

    -- Sort platforms alphabetically by folder name
    table.sort(keys_to_show, function(a, b)
        return a.folder:lower() < b.folder:lower()
    end)

    for _, item in ipairs(keys_to_show) do
        p_list = p_list + listitem {
            text = string.format("%s = %s", item.folder, item.id),
            width = item_width,
            onClick = function()
                local choice_menu = component:root{ column = true, gap = 8 * _G.scale, width = item_width }
                
                choice_menu = choice_menu + listitem {
                    text = "Edit Platform ID",
                    width = item_width,
                    onClick = function()
                        platform_choice_popup.visible = false
                        vk = virtual_keyboard.create({
                            title = string.format("Edit mapping for %s", item.folder),
                            placeholder = "Skyscraper Platform ID...",
                            on_done = function(new_id)
                                if new_id ~= "" then
                                    user_config:insert("platforms", item.folder, new_id)
                                    user_config:save()
                                    sound.play("nav_confirm")
                                end
                                open_platform_editor(true)
                            end,
                            on_cancel = function()
                                sound.play("nav_back")
                                open_platform_editor(true)
                            end
                        })
                        vk:show(tostring(item.id), item.folder)
                    end
                }
                
                choice_menu = choice_menu + listitem {
                    text = "Delete Mapping",
                    width = item_width,
                    onClick = function()
                        platform_choice_popup.visible = false
                        user_config:get().platforms[item.folder] = nil
                        if user_config:get().platformsSelected then
                            user_config:get().platformsSelected[item.folder] = nil
                        end
                        if user_config:get().platformRoots then
                            user_config:get().platformRoots[item.folder] = nil
                        end
                        if user_config:get().platformFolders then
                            user_config:get().platformFolders[item.folder] = nil
                        end
                        user_config:save()
                        sound.play("nav_confirm")
                        dispatch_info("Deleted", "Removed mapping for: " .. item.folder)
                        open_platform_editor(true)
                    end
                }
                
                choice_menu = choice_menu + listitem {
                    text = "Cancel",
                    width = item_width,
                    onClick = function()
                        platform_choice_popup.visible = false
                        open_platform_editor(true)
                    end
                }
                
                choice_menu:updatePosition(0, 0)
                choice_menu:focusFirstElement()
                
                platform_choice_menu = choice_menu
                
                if not platform_choice_popup then
                    platform_choice_popup = popup {
                        visible = true,
                        title = string.format("Manage %s", item.folder),
                        id = "platform_choice_popup"
                    }
                end
                platform_choice_popup.children = { choice_menu }
                platform_choice_popup.visible = true
            end
        }
    end

    selector_menu = selector_menu + (scroll_container { width = item_width, height = list_height, scroll_speed = 30 } + p_list)
    
    -- Close button
    selector_menu = selector_menu + listitem {
        text = "Close",
        width = item_width,
        onClick = function()
            if platform_editor_popup then
                platform_editor_popup.visible = false
            end
        end,
        icon = "refresh"
    }

    selector_menu:updatePosition(0, 0)
    selector_menu:focusFirstElement()

    platform_editor_menu = selector_menu

    if not platform_editor_popup then
        platform_editor_popup = popup {
            visible = true,
            title = "Edit Platform Mappings",
            id = "platform_editor_popup"
        }
    end
    platform_editor_popup.title = "Edit Platform Mappings"
    platform_editor_popup.children = {selector_menu}
    platform_editor_popup.visible = true
end

local function on_backup_cache()
    log.write("Backing up cache to ARCHIVE folder")
    local pb_text = make_terminal_progress(0)
    dispatch_info("Backing up cache to SD2/ARCHIVE folder", "Please wait...\n\nThis process may take a considerable amount of time depending on the size of your scraped media cache.\n\n" .. pb_text)
    local thread = love.thread.newThread("lib/backend/task_backend.lua")
    thread:start("backup", WORK_DIR)
end

local function on_backup_cache_sd1()
    log.write("Backing up cache to SD1/ARCHIVE folder")
    local pb_text = make_terminal_progress(0)
    dispatch_info("Backing up cache to SD1/ARCHIVE folder", "Please wait...\n\nThis process may take a considerable amount of time depending on the size of your scraped media cache.\n\n" .. pb_text)
    local thread = love.thread.newThread("lib/backend/task_backend.lua")
    thread:start("backup_sd1", WORK_DIR)
end

local function on_backup_config_sd1()
    log.write("Backing up config to SD1/ARCHIVE folder")
    dispatch_info("Backing up config to SD1/ARCHIVE folder", "Please wait...")
    local thread = love.thread.newThread("lib/backend/task_backend.lua")
    thread:start("backup_config_sd1", WORK_DIR)
end

local function on_migrate_cache()
    log.write("Migrating cache to SD2")
    dispatch_info("Migrating cache to SD2", "Please wait...")
    local thread = love.thread.newThread("lib/backend/task_backend.lua")
    thread:start("migrate", WORK_DIR)
end

local function on_toggle_artwork_manager()
    if artwork_manager_running then
        os.execute("pkill -9 -f artwork_manager.py")
        artwork_manager_running = false
        artwork_manager_status = "Server stopped."
        return
    end

    local ip = utils.get_ip_address()
    if ip then
        local server_path = WORK_DIR .. "/scripts/artwork_manager.py"
        local logo_path = WORK_DIR .. "/assets/scrappy_logo.png"
        local theme_name = theme:get_current_name() or "dark"
        local accent_color = user_config:read("main", "customAccent") or "cbaa0f"
        local accent_mode = tostring(user_config:read("main", "accentMode") or "muos"):lower()
        if accent_mode == "muos" then
            accent_color = theme:read("button", "BUTTON_FOCUS") or "cbaa0f"
        end
        local cache_path = get_cache_path()
        
        os.execute(string.format('python3 "%s" --theme %s --accent "%s" --logo "%s" --cache "%s" > /dev/null 2>&1 &',
            server_path, theme_name, accent_color, logo_path, cache_path))

        artwork_manager_running = true
        artwork_manager_ip = ip
        artwork_manager_status = 'Go to http://' .. ip .. ':8082 on phone/PC (same network)'
    else
        artwork_manager_status = "No IP found! Check network connection."
    end
end

local function on_toggle_template_maker()
    if template_maker_running then
        os.execute("pkill -9 -f template_maker.py")
        template_maker_running = false
        template_maker_status = "Server stopped."
        template_popup_visible = true
        return
    end

    local ip = utils.get_ip_address()
    if ip then
        local server_path = WORK_DIR .. "/scripts/template_maker.py"
        local logo_path = WORK_DIR .. "/assets/scrappy_logo.png"
        local theme_name = theme:get_current_name() or "dark"
        local accent_color = user_config:read("main", "customAccent") or "cbaa0f"
        local accent_mode = tostring(user_config:read("main", "accentMode") or "muos"):lower()
        if accent_mode == "muos" then
            accent_color = theme:read("button", "BUTTON_FOCUS") or "cbaa0f"
        end
        local templates_dir = WORK_DIR .. "/templates"
        local resources_dir = WORK_DIR .. "/templates/resources"
        local sample_dir = WORK_DIR .. "/sample"

        os.execute(string.format(
            'python3 "%s" --theme %s --accent "%s" --logo "%s" --templates-dir "%s" --resources-dir "%s" --sample-dir "%s" > /dev/null 2>&1 &',
            server_path, theme_name, accent_color, logo_path,
            templates_dir, resources_dir, sample_dir))

        template_maker_running = true
        template_maker_ip = ip
        template_maker_status = 'Go to http://' .. ip .. ':8083 on phone/PC (same network)'
    else
        template_maker_status = "No IP found! Check network connection."
    end
end

local function on_app_update()
    log.write("Updating Scrappy")
    command_output = ""
    dispatch_info("Updating Scrappy", "Checking for latest release...")
    local thread = love.thread.newThread("lib/backend/task_backend.lua")
    thread:start("update_app", WORK_DIR)
end

function tools:load()
    -- Restore saved scraper module from config
    local saved_scraper = user_config:read("main", "scraperModule")
    if saved_scraper then
        for i, opt in ipairs(scraper_opts) do
            if opt == saved_scraper then
                scraper_index = i
                skyscraper.module = saved_scraper
                break
            end
        end
    end

    -- Restore saved theme from config
    local saved_theme = user_config:read("main", "theme")
    if saved_theme then
        for i, opt in ipairs(theme_opts) do
            if opt == saved_theme then
                theme_index = i
                break
            end
        end
    end

    local saved_custom = sanitize_hex(user_config:read("main", "customAccent") or "cbaa0f")
    if is_hex6(saved_custom) then
        custom_accent = saved_custom
    else
        custom_accent = "cbaa0f"
    end

    local saved_mode = user_config:read("main", "accentMode")
    if saved_mode then
        saved_mode = tostring(saved_mode):lower()
        if saved_mode ~= "off" and saved_mode ~= "muos" and saved_mode ~= "custom" then
            saved_mode = "muos"
        end
        accent_mode = saved_mode
    else
        local saved_muos = user_config:read("main", "muosAccent")
        local muos_on = (saved_muos == nil) or (saved_muos ~= "0")
        if not muos_on then
            accent_mode = "off"
        else
            local src = tostring(user_config:read("main", "accentSource") or "muos"):lower()
            accent_mode = (src == "custom") and "custom" or "muos"
        end
    end

    muos_accent = accent_mode ~= "off"

    -- Restore offline mode setting from config
    local saved_offline = user_config:read("main", "offlineMode")
    offline_mode = (saved_offline == "1")

    menu = component:root{
        column = true,
        gap = 10 * _G.scale
    }
    info_window = popup {
        visible = false
    }
    local item_width = love.graphics.getWidth() - 20 * _G.scale

    menu = menu + (scroll_container {
        width = love.graphics.getWidth(),
        height = love.graphics.getHeight() - (70 * _G.scale),
        scroll_speed = 30
    } + (component {
        column = true,
        gap = 10 * _G.scale
    } -- TODO: Implement auto update
    + listitem {
        text = "Update Scrappy",
        width = item_width,
        onClick = on_app_update,
        icon = "download"
    } + listitem {
        text = "Migrate Cache to SD2",
        width = item_width,
        onClick = on_migrate_cache,
        icon = "sd_card"
    } + listitem {
        text = "Backup Cache to SD1/ARCHIVE Folder",
        width = item_width,
        onClick = on_backup_cache_sd1,
        icon = "backup"
    } + listitem {
        text = "Backup Cache to SD2/ARCHIVE Folder",
        width = item_width,
        onClick = on_backup_cache,
        icon = "backup"
    } + listitem {
        text = "Backup Scraper Config to SD1/ARCHIVE Folder",
        width = item_width,
        onClick = on_backup_config_sd1,
        icon = "password"
    } + listitem {
        id = "scraper_module",
        text = "Change Skyscraper Module (current: " .. scraper_opts[scraper_index] .. ")",
        width = item_width,
        onClick = on_change_scraper,
        icon = "canvas"
    } + listitem {
        id = "theme_toggle",
        text = "Change Theme (current: " .. theme_opts[theme_index] .. ")",
        width = item_width,
        onClick = on_change_theme,
        icon = "theme"
    } + listitem {
        id = "accent_settings",
        text = "Accent (current: " .. accent_status_text() .. ")",
        width = item_width,
        onClick = on_open_accent_settings,
        icon = "accent"
    } + listitem {
        id = "offline_toggle",
        text = "Offline Mode: " .. (offline_mode and "ON" or "OFF"),
        width = item_width,
        onClick = on_toggle_offline_mode,
        icon = "offline"
    } + listitem {
        id = "clock_toggle",
        text = "Show Clock: " .. (user_config:read("main", "clockEnabled") == "1" and "ON" or "OFF"),
        width = item_width,
        icon = "clock",
        onClick = function()
            local current = user_config:read("main", "clockEnabled") or "1"
            local new_val = (current == "1") and "0" or "1"
            user_config:insert("main", "clockEnabled", new_val)
            user_config:save()
            local item = menu ^ "clock_toggle"
            if item then
                item.text = "Show Clock: " .. (new_val == "1" and "ON" or "OFF")
                -- icon remains "clock"
            end
        end
    } + listitem {
        id = "clock_format",
        text = "Time Format: " .. (user_config:read("main", "clockFormat") or "12h"),
        width = item_width,
        icon = "time",
        onClick = function()
            local current = user_config:read("main", "clockFormat") or "12h"
            local new_val = (current == "12h") and "24h" or "12h"
            user_config:insert("main", "clockFormat", new_val)
            user_config:save()
            local item = menu ^ "clock_format"
            if item then
                item.text = "Time Format: " .. new_val
            end
        end
    } + listitem {
        id = "sound_toggle",
        text = "UI Sounds: " .. (sound.enabled and "ON" or "OFF"),
        width = item_width,
        icon = "sound",
        onClick = function()
            local current = user_config:read("main", "soundEnabled")
            local new_val = (current == "0") and "1" or "0"
            user_config:insert("main", "soundEnabled", new_val)
            user_config:save()
            sound.enabled = (new_val == "1")
            local item = menu ^ "sound_toggle"
            if item then
                item.text = "UI Sounds: " .. (sound.enabled and "ON" or "OFF")
            end
            if sound.enabled then
                sound.play("nav_confirm")
            end
        end
    } + listitem {
        id = "manual_toggle",
        text = function()
            return "Scrape Game Manuals: " .. (artwork.is_manuals_enabled() and "ON" or "OFF")
        end,
        width = item_width,
        icon = "manual",
        onClick = function()
            if artwork.is_manuals_enabled() then
                set_skyscraper_media_toggle("manuals", "manual_toggle", "Scrape Game Manuals", false)
            else
                manual_warning_visible = true
                manual_warning_fade = 0
            end
        end
    } + listitem {
        id = "video_toggle",
        text = function()
            return "Video Preview Scraping: " .. (artwork.is_videos_enabled() and "ON" or "OFF")
        end,
        width = item_width,
        icon = "video",
        onClick = function()
            if artwork.is_videos_enabled() then
                set_skyscraper_media_toggle("videos", "video_toggle", "Video Preview Scraping", false)
            else
                -- Show warning popup before turning ON
                video_warning_visible = true
                video_warning_fade = 0
            end
        end
    } + listitem {
        id = "video_target_toggle",
        text = function()
            local target = artwork.get_video_target()
            if target == "box" then
                return "Video Target: Box (Main Menu Artwork)"
            else
                return "Video Target: Preview (Info Section)"
            end
        end,
        width = item_width,
        icon = "video_source",
        onClick = function()
            local current = artwork.get_video_target()
            local new_target = (current == "box") and "preview" or "box"
            user_config:insert("main", "videoTarget", new_target)
            user_config:save()
            local item = menu ^ "video_target_toggle"
            if item then
                if new_target == "box" then
                    item.text = "Video Target: Box (Main Menu Artwork)"
                else
                    item.text = "Video Target: Preview (Info Section)"
                end
            end
            if sound.enabled then
                sound.play("nav_confirm")
            end
        end
    } + listitem {
        text = "Edit Region Priorities",
        width = item_width,
        onClick = open_region_editor,
        icon = "region"
    } + listitem {
        text = "Update Cache (uses threads, doesn't generate artwork)",
        width = item_width,
        onClick = on_update_press,
        icon = "cache"
    } + listitem {
        text = "Run Custom Import (adds custom data to cache, read FAQ!)",
        width = item_width,
        onClick = on_import_press,
        icon = "file_import"
    } + listitem {
        id = "grid_size_settings",
        text = "Manage Grid Images",
        width = item_width,
        onClick = open_grid_size_settings,
        icon = "grid"
    } + listitem {
        text = "Manage Preview Presets",
        width = item_width,
        onClick = open_manage_presets_menu,
        icon = "manage"
    } + listitem {
        text = "Change Preview Game Artwork",
        width = item_width,
        onClick = open_preset_selector,
        icon = "preview"
    } + listitem {
        text = "Rescan ROMs Folders (overwrites [platforms] config)",
        width = item_width,
        onClick = on_refresh_press,
        icon = "folder"
    } + listitem {
        text = "Edit Platform Mappings",
        width = item_width,
        onClick = open_platform_editor,
        icon = "mapping"
    } + listitem {
        text = "Reset Configs (can't be undone!)",
        width = item_width,
        onClick = on_reset_configs,
        icon = "refresh"
    } + listitem {
        text = "Clear Skyscraper Cache (can't be undone!)",
        width = item_width,
        onClick = on_clear_cache_press,
        icon = "cache_clean"
    } + listitem {
        text = "Clear Logs",
        width = item_width,
        onClick = on_clear_logs,
        icon = "clear_logs"
    } + listitem {
        id = "artwork_manager_toggle",
        text = function()
            if artwork_manager_running then
                return "Stop Artwork Manager (http://" .. (artwork_manager_ip or "") .. ":8082)"
            elseif artwork_manager_status == "No IP found! Check network connection." then
                return "Artwork Manager (No Network Connection!)"
            else
                return "Start Artwork Manager (Web)"
            end
        end,
        width = item_width,
        onClick = on_toggle_artwork_manager,
        icon = "artwork"
    } + listitem {
        id = "template_maker_toggle",
        text = function()
            if template_maker_running then
                return "Stop Template Maker (http://" .. (template_maker_ip or "") .. ":8083)"
            elseif template_maker_status == "No IP found! Check network connection." then
                return "Template Maker (No Network Connection!)"
            else
                return "Start Template Maker (Web)"
            end
        end,
        width = item_width,
        onClick = on_toggle_template_maker,
        icon = "canvas"
    } + listitem {
        id = "showcase_scrappy",
        text = "Visual Tour",
        width = item_width,
        onClick = function()
            scenes:push("showcase")
        end,
        icon = "showcase"
    } + listitem {
        id = "faq_scrappy",
        text = "FAQ",
        width = item_width,
        onClick = function()
            scenes:push("faq")
        end,
        icon = "faq"
    } + listitem {
        id = "about_scrappy",
        text = "About Scrappy",
        width = item_width,
        onClick = function()
            scenes:push("about")
        end,
        icon = "info"
    }))

    info_window = info_window + (component {
        column = true,
        gap = 15 * _G.scale
    } + output_log {
        visible = false,
        id = "scraping_log",
        width = info_window.width - (40 * (_G.scale or 1)),
        height = love.graphics.getHeight() * 0.50
    })

    menu:updatePosition(10, 10)
    menu:focusFirstElement()
    -- Create help footer
    footer = component { row = true, gap = 15 * _G.scale }
        + label { id = "footer_a", text = "Select", icon = "button_a" }
        + label { id = "footer_b", text = "Back", icon = "button_b" }
        + label { id = "footer_dpad", text = "Navigate", icon = "dpad" }
    footer:updatePosition(love.graphics.getWidth() * 0.5 - footer.width * 0.5, love.graphics.getHeight() - footer.height - (15 * _G.scale))
end

function tools:update(dt)
    if footer then footer:update(dt) end
    if vk and vk.visible then
        vk:update(dt)
    end
    if region_popup and region_popup.visible and region_menu then
        region_menu:update(dt)
        
        local held = nil
        if icon_input.isEventDown("up") then held = "up"
        elseif icon_input.isEventDown("down") then held = "down"
        elseif icon_input.isEventDown("left") then held = "left"
        elseif icon_input.isEventDown("right") then held = "right"
        elseif icon_input.isEventDown("return") then held = "return" end

        -- Animate scroll position to target
        for k, v in pairs(region_icon_scales) do
            local target = 1.0
            if held then
                if k == "navigate" and (held == "up" or held == "down") then target = 0.7
                elseif k == "reorder" and (held == "left" or held == "right") then target = 0.7
                elseif k == "confirm" and held == "return" then target = 0.7 end
            end
            region_icon_scales[k] = v + (target - v) * 15 * dt
        end

        if held then
            if region_hold_dir ~= held then
                region_hold_dir = held
                region_hold_time = 0
                region_repeat_acc = 0
                
                -- Perform action immediately on first press
                if held == "up" or held == "down" then
                    sound.play("nav_move")
                    region_menu:keypressed(held)
                elseif held == "left" or held == "right" then
                    local focused = region_menu:getRoot().focusedElement
                    if focused and type(focused.id) == "string" and focused.id:match("^region_%d+$") then
                        move_region(held == "left" and -1 or 1)
                    end
                elseif held == "return" then
                    if region_menu then 
                        sound.play("nav_confirm")
                        region_menu:keypressed("return")
                    end
                end
            else
                region_hold_time = region_hold_time + dt
                if region_hold_time > 0.4 then -- repeat delay
                    region_repeat_acc = region_repeat_acc + dt
                    if region_repeat_acc > 0.08 then -- repeat rate
                        region_repeat_acc = 0
                        -- Repeat key action
                        if held == "up" or held == "down" then
                            sound.play("nav_move")
                            region_menu:keypressed(held)
                        elseif held == "left" or held == "right" then
                            local focused = region_menu:getRoot().focusedElement
                            if focused and type(focused.id) == "string" and focused.id:match("^region_%d+$") then
                                move_region(held == "left" and -1 or 1)
                            end
                        end
                    end
                end
            end
        else
            region_hold_dir = nil
        end
    elseif manage_presets_popup and manage_presets_popup.visible and manage_presets_menu then
        manage_presets_menu:update(dt)
    elseif platform_choice_popup and platform_choice_popup.visible and platform_choice_menu then
        platform_choice_menu:update(dt)
    elseif supported_platforms_popup and supported_platforms_popup.visible and supported_platforms_menu then
        supported_platforms_menu:update(dt)
    elseif platform_editor_popup and platform_editor_popup.visible and platform_editor_menu then
        platform_editor_menu:update(dt)
    elseif accent_popup and accent_popup.visible and accent_menu then
        accent_menu:update(dt)
    elseif preset_popup and preset_popup_visible and preset_menu then
        preset_menu:update(dt)
    elseif grid_size_popup and grid_size_popup_visible and grid_size_menu then
        grid_size_menu:update(dt)
    else
        menu:update(dt)
    end
    -- Update info window state
    if info_window and info_window.visible then
        info_window:update(dt)
    end
    if missing_media_popup_visible then
        missing_media_fade = missing_media_fade + (1 - missing_media_fade) * 20 * dt
    else
        missing_media_fade = 0
    end
    update_state()
    update_task_state()

    -- Monitor regeneration requests from web UI
    if artwork_manager_running then
        regen_check_timer = regen_check_timer + dt
        if regen_check_timer >= 1.0 then
            regen_check_timer = 0
            local f = io.open(REGEN_FILE, "r")
            if f then
                local content = f:read("*a")
                f:close()
                if content and content ~= "" then
                    os.remove(REGEN_FILE)
                    local ok, data = pcall(json.decode, content)
                    if ok and data and data.platform and data.rom then
                        local platforms = user_config:get().platforms

                        -- Find the actual source folder for this platform mapping
                        local input_folder = data.platform
                        for src, dest in pairs(platforms or {}) do
                            if dest == data.platform then
                                input_folder = src
                                break
                            end
                        end

                        local platform_path = user_config:get_platform_path(input_folder)
                        if platform_path and platform_path ~= "" then
                            local xml = data.xml or "box2d"
                            -- Trigger regeneration with refresh and specified template
                            skyscraper.update_artwork(platform_path, data.rom, input_folder, data.platform, xml)
                        end 
                    end
                end
            end
        end
    end

    -- Monitor template maker preview requests
    if template_maker_running then
        tpl_regen_check_timer = tpl_regen_check_timer + dt
        if tpl_regen_check_timer >= 1.0 then
            tpl_regen_check_timer = 0
            local f = io.open(TPL_REGEN_FILE, "r")
            if f then
                local content = f:read("*a")
                f:close()
                os.remove(TPL_REGEN_FILE)

                if content and content ~= "" then
                    local ok, data = pcall(json.decode, content)
                    if ok and data and data.xml_path then
                        skyscraper.update_sample(data.xml_path)
                    end
                end
            end
        end
    end
end

open_grid_size_settings = function()
    local item_width = math.min(love.graphics.getWidth() - 120 * _G.scale, 560 * _G.scale)
    local current_size = user_config:read("main", "gridSize") or "Dynamic"
    local current_source = user_config:read("main", "gridSource") or "cover"

    local source_labels = {
        cover = "Cover",
        wheel = "Wheel",
        screen_wheel = "Screenshot + Wheel"
    }

    local function get_next_source(cur)
        if cur == "cover" then
            return "wheel"
        elseif cur == "wheel" then
            return "screen_wheel"
        else
            return "cover"
        end
    end

    local function apply_grid_source(source)
        user_config:insert("main", "gridSource", source)
        user_config:save()
        if grid_size_popup then
            grid_size_popup.visible = false
            grid_size_popup_visible = false
        end
        open_grid_size_settings()
        local label = source_labels[source] or source
        dispatch_info("Grid Source", "Grid source set to " .. label .. ". Please run a scrape to apply.")
    end

    local function apply_grid_size(size)
        user_config:insert("main", "gridSize", tostring(size))
        user_config:save()
        if grid_size_popup then
            grid_size_popup.visible = false
            grid_size_popup_visible = false
        end
        dispatch_info("Grid Size", "Grid max size set to " .. tostring(size) .. ". Please run a scrape to apply.")
    end

    grid_size_menu = component:root{
        column = true,
        gap = 8 * _G.scale,
        width = item_width
    }

    local list_height = math.min(love.graphics.getHeight() - 220 * _G.scale, 380 * _G.scale)

    local grid_list = component {
        column = true,
        gap = 8 * _G.scale,
        width = item_width,
        height = 0
    }

    local current_source_label = source_labels[current_source] or "Cover"
    grid_list = grid_list + listitem {
        id = "grid_src_toggle",
        text = "Source: " .. current_source_label,
        width = item_width,
        onClick = function()
            local new_source = get_next_source(current_source)
            apply_grid_source(new_source)
        end,
        icon = "image"
    } + listitem {
        text = "Set maximum grid thumbnail boundaries.",
        width = item_width,
        focusable = false,
        icon = "info"
    } + listitem {
        text = "Use 'Dynamic' for hardware auto-scaling.",
        width = item_width,
        focusable = false
    }

    local presets = {"Dynamic", "120", "140", "204"}
    for _, size in ipairs(presets) do
        grid_list = grid_list + listitem {
            id = "grid_" .. size,
            text = size .. (current_size == size and " (Current)" or ""),
            width = item_width,
            onClick = function()
                apply_grid_size(size)
            end,
            active = (current_size == size)
        }
    end

    grid_list = grid_list + listitem {
        id = "grid_custom",
        text = "Custom...",
        width = item_width,
        onClick = function()
            if not vk then
                vk = virtual_keyboard.create({
                    title = "Custom Grid Size",
                    placeholder = "e.g. 150",
                    on_done = function(text)
                        local num = tonumber(text)
                        if num and num > 0 then
                            apply_grid_size(tostring(num))
                        else
                            dispatch_info("Invalid Size", "Please enter a valid positive number.")
                        end
                    end,
                    on_cancel = function() end
                })
            end
            vk:show("", "custom_grid_size")
        end
    }

    grid_size_menu = grid_size_menu + (scroll_container {
        width = item_width,
        height = list_height,
        scroll_speed = 30
    } + grid_list)

    grid_size_menu = grid_size_menu + listitem {
        id = "grid_close",
        text = "Close",
        width = item_width,
        onClick = function()
            grid_size_popup.visible = false
            grid_size_popup_visible = false
        end,
        icon = "refresh"
    }

    grid_size_menu:updatePosition(0, 0)
    grid_size_menu:focusFirstElement()

    grid_size_popup = popup {
        visible = true,
        title = "Grid Image Settings",
        id = "grid_size_popup"
    }
    grid_size_popup.children = {grid_size_menu}
    grid_size_popup_visible = true
end

-- Draw the confirmation popup
local function draw_confirm_popup()
    if not confirm_popup_visible then
        confirm_fade = 0
        return
    end

    confirm_fade = confirm_fade + (1 - confirm_fade) * 20 * love.timer.getDelta()
    if confirm_fade > 0.999 then confirm_fade = 1 end

    local sw, sh = love.graphics.getWidth(), love.graphics.getHeight()
    local font = love.graphics.getFont()
    local font_h = font:getHeight()

    love.graphics.push()
    love.graphics.origin()

    -- Dim background
    love.graphics.setColor(0, 0, 0, 0.8 * confirm_fade)
    love.graphics.rectangle("fill", 0, 0, sw, sh)

    local popup_scale = 0.85 + 0.15 * confirm_fade
    love.graphics.translate(sw / 2, sh / 2)
    love.graphics.scale(popup_scale, popup_scale)
    love.graphics.translate(-sw / 2, -sh / 2)

    -- Popup box dimensions
    local box_w = math.min(sw - (40 * _G.scale), 340 * _G.scale)
    
    -- Warning message
    local msg = "Changing region priorities will delete cached artwork."
    local _, lines = font:getWrap(msg, box_w - (30 * _G.scale))
    local text_h = #lines * font_h
    
    local title_h = font_h + (30 * _G.scale)
    local button_h = (38 * _G.scale)
    local box_h = text_h + title_h + button_h + (20 * _G.scale)

    local box_x = (sw - box_w) / 2
    local box_y = (sh - box_h) / 2

    -- Draw box background
    love.graphics.setColor(0.18, 0.18, 0.18, 1)
    love.graphics.rectangle("fill", box_x, box_y, box_w, box_h, 8 * _G.scale, 8 * _G.scale)

    -- Draw border
    love.graphics.setColor(0.4, 0.4, 0.4, 1)
    love.graphics.rectangle("line", box_x, box_y, box_w, box_h, 8 * _G.scale, 8 * _G.scale)

    love.graphics.setColor(1, 1, 1, 1)

    -- Title
    love.graphics.printf("Clear Cache?", box_x, box_y + (12 * _G.scale), box_w, "center")

    -- Draw message
    love.graphics.printf(msg, box_x + (15 * _G.scale), box_y + title_h, box_w - (30 * _G.scale), "center")

    -- Button icons and labels
    local icon_size = 24 * _G.scale
    local btn_y = box_y + box_h - (38 * _G.scale)
    local left_center = box_x + box_w * 0.25
    local right_center = box_x + box_w * 0.75

    local proceed_total_w = icon_size + (6 * _G.scale) + font:getWidth("Proceed")
    local proceed_x = left_center - proceed_total_w / 2
    if button_a_icon then
        local iw, ih = button_a_icon:getDimensions()
        local sx, sy = icon_size / iw, icon_size / ih
        love.graphics.draw(button_a_icon, proceed_x, btn_y, 0, sx, sy)
    end
    love.graphics.print("Proceed", proceed_x + icon_size + (6 * _G.scale), btn_y + (icon_size - font_h) / 2)

    local cancel_total_w = icon_size + (6 * _G.scale) + font:getWidth("Cancel")
    local cancel_x = right_center - cancel_total_w / 2
    if button_b_icon then
        local iw, ih = button_b_icon:getDimensions()
        local sx, sy = icon_size / iw, icon_size / ih
        love.graphics.draw(button_b_icon, cancel_x, btn_y, 0, sx, sy)
    end
    love.graphics.print("Cancel", cancel_x + icon_size + (6 * _G.scale), btn_y + (icon_size - font_h) / 2)

    love.graphics.pop()
end

-- Draw the standalone clear cache popup
local function draw_clear_cache_popup()
    if not clear_cache_popup_visible then
        clear_cache_fade = 0
        return
    end

    clear_cache_fade = clear_cache_fade + (1 - clear_cache_fade) * 20 * love.timer.getDelta()
    if clear_cache_fade > 0.999 then clear_cache_fade = 1 end

    local sw, sh = love.graphics.getWidth(), love.graphics.getHeight()
    local font = love.graphics.getFont()
    local font_h = font:getHeight()

    love.graphics.push()
    love.graphics.origin()

    -- Dim background
    love.graphics.setColor(0, 0, 0, 0.8 * clear_cache_fade)
    love.graphics.rectangle("fill", 0, 0, sw, sh)

    local popup_scale = 0.85 + 0.15 * clear_cache_fade
    love.graphics.translate(sw / 2, sh / 2)
    love.graphics.scale(popup_scale, popup_scale)
    love.graphics.translate(-sw / 2, -sh / 2)

    -- Popup box dimensions
    local box_w = math.min(sw - (40 * _G.scale), 380 * _G.scale)
    
    -- Warning message
    local msg = "This clears the cache. Re-scrape ROMs to rebuild.\nExisting artwork will not be deleted."
    local _, lines = font:getWrap(msg, box_w - (30 * _G.scale))
    local text_h = #lines * font_h
    
    local title_h = font_h + (30 * _G.scale)
    local button_h = (45 * _G.scale)
    local box_h = text_h + title_h + button_h + (20 * _G.scale)
    
    local box_x = (sw - box_w) / 2
    local box_y = (sh - box_h) / 2

    -- Draw box background
    love.graphics.setColor(0.18, 0.18, 0.18, 1)
    love.graphics.rectangle("fill", box_x, box_y, box_w, box_h, 8 * _G.scale, 8 * _G.scale)

    -- Draw border
    love.graphics.setColor(0.4, 0.4, 0.4, 1)
    love.graphics.rectangle("line", box_x, box_y, box_w, box_h, 8 * _G.scale, 8 * _G.scale)

    love.graphics.setColor(1, 1, 1, 1)

    -- Title
    love.graphics.printf("Clear Cache?", box_x, box_y + (15 * _G.scale), box_w, "center")

    -- Draw message
    love.graphics.printf(msg, box_x + (15 * _G.scale), box_y + title_h, box_w - (30 * _G.scale), "center")

    -- Button icons and labels - positioned below text
    local icon_size = 24 * _G.scale
    local btn_y = box_y + box_h - (45 * _G.scale)

    -- Calculate button positions
    local left_center = box_x + box_w * 0.25
    local right_center = box_x + box_w * 0.75

    -- Confirm clear button A
    local proceed_total_w = icon_size + 6 + font:getWidth("Clear")
    local proceed_x = left_center - proceed_total_w / 2
    if button_a_icon then
        local iw, ih = button_a_icon:getDimensions()
        local sx, sy = icon_size / iw, icon_size / ih
        love.graphics.draw(button_a_icon, proceed_x, btn_y, 0, sx, sy)
    end
    love.graphics.print("Clear", proceed_x + icon_size + 6, btn_y + (icon_size - font_h) / 2)

    -- Cancel button B
    local cancel_total_w = icon_size + 6 + font:getWidth("Cancel")
    local cancel_x = right_center - cancel_total_w / 2
    if button_b_icon then
        local iw, ih = button_b_icon:getDimensions()
        local sx, sy = icon_size / iw, icon_size / ih
        love.graphics.draw(button_b_icon, cancel_x, btn_y, 0, sx, sy)
    end
    love.graphics.print("Cancel", cancel_x + icon_size + 6, btn_y + (icon_size - font_h) / 2)

    love.graphics.pop()
end


-- Draw the offline mode confirmation popup
local function draw_offline_popup()
    if not offline_popup_visible then
        offline_fade = 0
        return
    end

    offline_fade = offline_fade + (1 - offline_fade) * 20 * love.timer.getDelta()
    if offline_fade > 0.999 then offline_fade = 1 end

    local sw, sh = love.graphics.getWidth(), love.graphics.getHeight()
    local font = love.graphics.getFont()
    local font_h = font:getHeight()

    love.graphics.push()
    love.graphics.origin()

    -- Dim background
    love.graphics.setColor(0, 0, 0, 0.8 * offline_fade)
    love.graphics.rectangle("fill", 0, 0, sw, sh)

    local popup_scale = 0.85 + 0.15 * offline_fade
    love.graphics.translate(sw / 2, sh / 2)
    love.graphics.scale(popup_scale, popup_scale)
    love.graphics.translate(-sw / 2, -sh / 2)

    -- Popup box dimensions - taller for more content
    local box_w = math.min(sw - (40 * _G.scale), 420 * _G.scale)
    
    -- Explanation message
    local msg = "Offline Mode allows scraping using cached data without internet.\n\n" ..
                    "• Works only with 'Scrape All' (uses cached data)\n" ..
                    "• 'Scrape only missing artwork' requires internet\n" ..
                    "• Single ROM scraping requires internet\n" .. "• Network warnings will be suppressed"
    local _, lines = font:getWrap(msg, box_w - (30 * _G.scale))
    local text_h = #lines * font_h
    
    local title_h = font_h + (30 * _G.scale)
    local button_h = (45 * _G.scale)
    local box_h = text_h + title_h + button_h + (30 * _G.scale)
    
    local box_x = (sw - box_w) / 2
    local box_y = (sh - box_h) / 2

    -- Draw box background
    love.graphics.setColor(0.18, 0.18, 0.18, 1)
    love.graphics.rectangle("fill", box_x, box_y, box_w, box_h, 8 * _G.scale, 8 * _G.scale)

    -- Draw border
    love.graphics.setColor(0.4, 0.4, 0.4, 1)
    love.graphics.rectangle("line", box_x, box_y, box_w, box_h, 8 * _G.scale, 8 * _G.scale)

    love.graphics.setColor(1, 1, 1, 1)

    -- Title
    love.graphics.printf("Enable Offline Mode?", box_x, box_y + (15 * _G.scale), box_w, "center")

    -- Draw explanation message
    love.graphics.printf(msg, box_x + (15 * _G.scale), box_y + title_h, box_w - (30 * _G.scale), "left")

    -- Button icons and labels
    local icon_size = 24 * _G.scale
    local btn_y = box_y + box_h - (45 * _G.scale)

    -- Calculate button positions
    local left_center = box_x + box_w * 0.25
    local right_center = box_x + box_w * 0.75

    -- Confirm enable button A
    local proceed_total_w = icon_size + (6 * _G.scale) + font:getWidth("Enable")
    local proceed_x = left_center - proceed_total_w / 2
    if button_a_icon then
        local iw, ih = button_a_icon:getDimensions()
        local sx, sy = icon_size / iw, icon_size / ih
        love.graphics.draw(button_a_icon, proceed_x, btn_y, 0, sx, sy)
    end
    love.graphics.print("Enable", proceed_x + icon_size + (6 * _G.scale), btn_y + (icon_size - font_h) / 2)

    -- Cancel button B
    local cancel_total_w = icon_size + (6 * _G.scale) + font:getWidth("Cancel")
    local cancel_x = right_center - cancel_total_w / 2
    if button_b_icon then
        local iw, ih = button_b_icon:getDimensions()
        local sx, sy = icon_size / iw, icon_size / ih
        love.graphics.draw(button_b_icon, cancel_x, btn_y, 0, sx, sy)
    end
    love.graphics.print("Cancel", cancel_x + icon_size + (6 * _G.scale), btn_y + (icon_size - font_h) / 2)

    love.graphics.pop()
end

-- Draw a toggle warning confirmation popup
local function draw_toggle_warning_popup(fade, title, msg)
    local sw, sh = love.graphics.getWidth(), love.graphics.getHeight()
    local font = love.graphics.getFont()
    local font_h = font:getHeight()

    love.graphics.push()
    love.graphics.origin()

    -- Dim background
    love.graphics.setColor(0, 0, 0, 0.8 * fade)
    love.graphics.rectangle("fill", 0, 0, sw, sh)

    local popup_scale = 0.85 + 0.15 * fade
    love.graphics.translate(sw / 2, sh / 2)
    love.graphics.scale(popup_scale, popup_scale)
    love.graphics.translate(-sw / 2, -sh / 2)

    -- Popup box dimensions
    local box_w = math.min(sw - (40 * _G.scale), 360 * _G.scale)

    local _, lines = font:getWrap(msg, box_w - (30 * _G.scale))
    local text_h = #lines * font_h

    local title_h = font_h + (30 * _G.scale)
    local button_h = (38 * _G.scale)
    local box_h = text_h + title_h + button_h + (20 * _G.scale)

    local box_x = (sw - box_w) / 2
    local box_y = (sh - box_h) / 2

    -- Draw box background
    love.graphics.setColor(0.18, 0.18, 0.18, 1)
    love.graphics.rectangle("fill", box_x, box_y, box_w, box_h, 8 * _G.scale, 8 * _G.scale)

    -- Draw border
    love.graphics.setColor(0.4, 0.4, 0.4, 1)
    love.graphics.rectangle("line", box_x, box_y, box_w, box_h, 8 * _G.scale, 8 * _G.scale)

    love.graphics.setColor(1, 1, 1, 1)

    -- Title
    love.graphics.printf(title, box_x, box_y + (12 * _G.scale), box_w, "center")

    -- Draw message
    love.graphics.printf(msg, box_x + (15 * _G.scale), box_y + title_h, box_w - (30 * _G.scale), "center")

    -- Button icons and labels
    local icon_size = 24 * _G.scale
    local btn_y = box_y + box_h - (38 * _G.scale)
    local left_center = box_x + box_w * 0.25
    local right_center = box_x + box_w * 0.75

    local proceed_total_w = icon_size + (6 * _G.scale) + font:getWidth("Yes")
    local proceed_x = left_center - proceed_total_w / 2
    if button_a_icon then
        local iw, ih = button_a_icon:getDimensions()
        local sx, sy = icon_size / iw, icon_size / ih
        love.graphics.draw(button_a_icon, proceed_x, btn_y, 0, sx, sy)
    end
    love.graphics.print("Yes", proceed_x + icon_size + (6 * _G.scale), btn_y + (icon_size - font_h) / 2)

    local cancel_total_w = icon_size + (6 * _G.scale) + font:getWidth("No")
    local cancel_x = right_center - cancel_total_w / 2
    if button_b_icon then
        local iw, ih = button_b_icon:getDimensions()
        local sx, sy = icon_size / iw, icon_size / ih
        love.graphics.draw(button_b_icon, cancel_x, btn_y, 0, sx, sy)
    end
    love.graphics.print("No", cancel_x + icon_size + (6 * _G.scale), btn_y + (icon_size - font_h) / 2)

    love.graphics.pop()
end

local function step_fade(visible, fade)
    if not visible then
        return 0
    end
    local next_fade = fade + (1 - fade) * 20 * love.timer.getDelta()
    if next_fade > 0.999 then
        return 1
    end
    return next_fade
end

local function draw_manual_warning_popup()
    manual_warning_fade = step_fade(manual_warning_visible, manual_warning_fade)
    if not manual_warning_visible then return end
    draw_toggle_warning_popup(
        manual_warning_fade,
        "Enable Manuals?",
        "Game manuals will be downloaded when available. While playing in Pickles, press Menu + Select to open a game's manual after scraping. Proceed?"
    )
end

-- Draw the video warning confirmation popup
local function draw_video_warning_popup()
    video_warning_fade = step_fade(video_warning_visible, video_warning_fade)
    if not video_warning_visible then return end
    draw_toggle_warning_popup(
        video_warning_fade,
        "Enable Videos?",
        "Enabling video scraping consumes significantly more storage space and download time. Proceed?"
    )
end

local function draw_missing_media_popup()
    if not missing_media_popup_visible then return end

    local sw, sh = love.graphics.getWidth(), love.graphics.getHeight()
    local font = love.graphics.getFont()
    local font_h = font:getHeight()

    love.graphics.push()
    love.graphics.origin()

    -- Dim background
    love.graphics.setColor(0, 0, 0, 0.8 * missing_media_fade)
    love.graphics.rectangle("fill", 0, 0, sw, sh)

    local popup_scale = 0.85 + 0.15 * missing_media_fade
    love.graphics.translate(sw / 2, sh / 2)
    love.graphics.scale(popup_scale, popup_scale)
    love.graphics.translate(-sw / 2, -sh / 2)

    -- Popup box dimensions
    local box_w = math.min(sw - (40 * _G.scale), 380 * _G.scale)
    
    -- Message
    local msg = "The following files were not found in cache:"
    local list_text = missing_media_list or ""
    local _, msg_lines = font:getWrap(msg, box_w - (30 * _G.scale))
    local _, list_lines = font:getWrap(list_text, box_w - (40 * _G.scale))
    
    local text_h = (#msg_lines + #list_lines + 2) * font_h
    local title_h = font_h + (30 * _G.scale)
    local button_h = (45 * _G.scale)
    local box_h = text_h + title_h + button_h + (60 * _G.scale)
    
    local box_x = (sw - box_w) / 2
    local box_y = (sh - box_h) / 2

    -- Draw box background
    love.graphics.setColor(0.18, 0.18, 0.18, 1)
    love.graphics.rectangle("fill", box_x, box_y, box_w, box_h, 8 * _G.scale, 8 * _G.scale)

    -- Draw border
    love.graphics.setColor(0.4, 0.4, 0.4, 1)
    love.graphics.rectangle("line", box_x, box_y, box_w, box_h, 8 * _G.scale, 8 * _G.scale)

    love.graphics.setColor(1, 1, 1, 1)

    -- Title
    love.graphics.printf("Missing Artwork", box_x, box_y + (15 * _G.scale), box_w, "center")

    -- Warning message
    love.graphics.setColor(0.9, 0.9, 0.9, 1)
    love.graphics.printf(msg, box_x + (15 * _G.scale), box_y + title_h, box_w - (30 * _G.scale), "center")
    
    love.graphics.setColor(0.9, 0.4, 0.4, 1)
    love.graphics.printf(list_text, box_x + (20 * _G.scale), box_y + title_h + (#msg_lines * font_h) + (10 * _G.scale), box_w - (40 * _G.scale), "center")
    
    love.graphics.setColor(0.9, 0.9, 0.9, 1)
    love.graphics.printf("Import this preset anyway?", box_x, box_y + box_h - (90 * _G.scale), box_w, "center")

    -- Buttons
    local icon_size = 24 * _G.scale
    local btn_y = box_y + box_h - (45 * _G.scale)
    local left_center = box_x + box_w * 0.25
    local right_center = box_x + box_w * 0.75

    local proceed_total_w = icon_size + 6 + font:getWidth("Import")
    local proceed_x = left_center - proceed_total_w / 2
    if button_a_icon then
        local iw, ih = button_a_icon:getDimensions()
        local sx, sy = icon_size / iw, icon_size / ih
        love.graphics.draw(button_a_icon, proceed_x, btn_y, 0, sx, sy)
    end
    love.graphics.print("Import", proceed_x + icon_size + 6, btn_y + (icon_size - font_h) / 2)

    local cancel_total_w = icon_size + 6 + font:getWidth("Cancel")
    local cancel_x = right_center - cancel_total_w / 2
    if button_b_icon then
        local iw, ih = button_b_icon:getDimensions()
        local sx, sy = icon_size / iw, icon_size / ih
        love.graphics.draw(button_b_icon, cancel_x, btn_y, 0, sx, sy)
    end
    love.graphics.print("Cancel", cancel_x + icon_size + 6, btn_y + (icon_size - font_h) / 2)

    love.graphics.pop()
end

-- Draw the template maker restart notification popup
local function draw_template_popup()
    if not template_popup_visible then
        template_fade = 0
        return
    end

    template_fade = template_fade + (1 - template_fade) * 20 * love.timer.getDelta()
    if template_fade > 0.999 then template_fade = 1 end

    local sw, sh = love.graphics.getWidth(), love.graphics.getHeight()
    local font = love.graphics.getFont()
    local font_h = font:getHeight()

    love.graphics.push()
    love.graphics.origin()

    -- Dim background
    love.graphics.setColor(0, 0, 0, 0.8 * template_fade)
    love.graphics.rectangle("fill", 0, 0, sw, sh)

    local popup_scale = 0.85 + 0.15 * template_fade
    love.graphics.translate(sw / 2, sh / 2)
    love.graphics.scale(popup_scale, popup_scale)
    love.graphics.translate(-sw / 2, -sh / 2)

    -- Popup box dimensions
    local box_w = math.min(sw - (40 * _G.scale), 400 * _G.scale)
    
    local msg = "Please restart Scrappy to refresh the templates list."
    local _, lines = font:getWrap(msg, box_w - (30 * _G.scale))
    local text_h = #lines * font_h
    
    local title_h = font_h + (30 * _G.scale)
    local button_h = (45 * _G.scale)
    local box_h = text_h + title_h + button_h + (30 * _G.scale)
    
    local box_x = (sw - box_w) / 2
    local box_y = (sh - box_h) / 2

    -- Draw box background
    love.graphics.setColor(0.18, 0.18, 0.18, 1)
    love.graphics.rectangle("fill", box_x, box_y, box_w, box_h, 8 * _G.scale, 8 * _G.scale)

    -- Draw border
    love.graphics.setColor(0.4, 0.4, 0.4, 1)
    love.graphics.rectangle("line", box_x, box_y, box_w, box_h, 8 * _G.scale, 8 * _G.scale)

    love.graphics.setColor(1, 1, 1, 1)

    -- Title
    love.graphics.printf("Notice", box_x, box_y + (15 * _G.scale), box_w, "center")

    -- Draw message
    love.graphics.printf(msg, box_x + (15 * _G.scale), box_y + title_h, box_w - (30 * _G.scale), "center")

    -- Confirm button A
    local icon_size = 24 * _G.scale
    local btn_y = box_y + box_h - (45 * _G.scale)
    local center_x = box_x + box_w * 0.5

    local proceed_total_w = icon_size + (6 * _G.scale) + font:getWidth("OK")
    local proceed_x = center_x - proceed_total_w / 2
    if button_a_icon then
        local iw, ih = button_a_icon:getDimensions()
        local sx, sy = icon_size / iw, icon_size / ih
        love.graphics.draw(button_a_icon, proceed_x, btn_y, 0, sx, sy)
    end
    love.graphics.print("OK", proceed_x + icon_size + (6 * _G.scale), btn_y + (icon_size - font_h) / 2)

    love.graphics.pop()
end

function tools:draw()
    love.graphics.clear(theme:read_color("main", "BACKGROUND", "#000000"))
    menu:draw()
    if region_popup and region_popup.visible then
        region_popup:draw()
    end
    if accent_popup and accent_popup.visible then
        accent_popup:draw()
    end
    if manage_presets_popup and manage_presets_popup.visible then
        manage_presets_popup:draw()
    end
    if platform_editor_popup and platform_editor_popup.visible then
        platform_editor_popup:draw()
    end
    if platform_choice_popup and platform_choice_popup.visible then
        platform_choice_popup:draw()
    end
    if supported_platforms_popup and supported_platforms_popup.visible then
        supported_platforms_popup:draw()
    end
    if preset_popup and preset_popup_visible then
        preset_popup:draw()
    end
    if grid_size_popup and grid_size_popup_visible then
        grid_size_popup:draw()
    end
    -- Draw confirmation popup on top of everything
    draw_confirm_popup()
    draw_clear_cache_popup()
    draw_offline_popup()
    draw_missing_media_popup()
    draw_manual_warning_popup()
    draw_video_warning_popup()
    draw_template_popup()
    info_window:draw()

    -- Draw footer when no popup is active
    local popup_active = (region_popup and region_popup.visible) or 
                         (accent_popup and accent_popup.visible) or 
                         (manage_presets_popup and manage_presets_popup.visible) or
                         (platform_editor_popup and platform_editor_popup.visible) or
                         (platform_choice_popup and platform_choice_popup.visible) or
                         (supported_platforms_popup and supported_platforms_popup.visible) or
                         preset_popup_visible or
                         grid_size_popup_visible or
                         confirm_popup_visible or 
                         clear_cache_popup_visible or 
                         offline_popup_visible or
                         manual_warning_visible or
                         video_warning_visible or
                         template_popup_visible
    
    if footer and not (vk and vk.visible and (vk.fade or 0) > 0.5) and not popup_active and not info_window.visible then
        footer:draw()
    end

    if vk and vk.visible then
        vk:draw()
    end
end

function tools:keypressed(key)
    -- Handle virtual keyboard input first
    if vk and vk.visible then
        local mapped = nil
        if key == 'up' or key == 'down' or key == 'left' or key == 'right' then
            mapped = key
        end
        if key == 'return' then
            mapped = 'confirm'
        end
        if key == 'escape' then
            mapped = 'cancel'
        end
        if key == 'backspace' then mapped = 'backspace' end
        if key == 'x' then mapped = 'x' end
        if key == 'y' then mapped = 'y' end
        if key == 'space' then mapped = 'space' end
        
        if mapped then
            vk:handle_key(mapped)
            return
        end
        return
    end

    -- Missing media popup check
    if missing_media_popup_visible then
        if key == "return" or key == "a" then
            on_confirm_missing_media()
            return
        elseif key == "escape" or key == "b" then
            on_cancel_missing_media()
            return
        end
        return -- Block all other keys
    end

    -- Handle info popup
    if info_window.visible then
        if key == "return" or key == "a" or key == "escape" or key == "b" then
            info_window.visible = false
            command_output = ""
            local scraping_log = info_window ^ "scraping_log"
            if scraping_log then scraping_log.text = "" end
            return
        end
        return -- Block all other keys
    end

    -- 2. Handle modal confirmation popups
    if clear_cache_popup_visible then
        if key == "return" or key == "a" then
            on_confirm_clear_cache_standalone()
            return
        elseif key == "escape" or key == "b" then
            on_cancel_clear_cache_standalone()
            return
        end
        return -- Block all other keys while popup is visible
    end

    if confirm_popup_visible then
        if key == "return" or key == "a" then
            on_confirm_cache_clear()
            return
        elseif key == "escape" or key == "b" then
            on_cancel_cache_clear()
            return
        end
        return -- Block all other keys while confirmation is visible
    end

    if offline_popup_visible then
        if key == "return" or key == "a" then
            on_confirm_offline_mode()
            return
        elseif key == "escape" or key == "b" then
            on_cancel_offline_mode()
            return
        end
        return -- Block all other keys while popup is visible
    end

    if manual_warning_visible then
        if key == "return" or key == "a" then
            on_confirm_manual_warning()
            return
        elseif key == "escape" or key == "b" then
            on_cancel_manual_warning()
            return
        end
        return -- Block all other keys while popup is visible
    end

    if video_warning_visible then
        if key == "return" or key == "a" then
            on_confirm_video_warning()
            return
        elseif key == "escape" or key == "b" then
            on_cancel_video_warning()
            return
        end
        return -- Block all other keys while popup is visible
    end

    if template_popup_visible then
        if key == "return" or key == "a" or key == "escape" or key == "b" then
            template_popup_visible = false
        end
        return -- Block all other keys while popup is visible
    end

    -- 3. Accent popup
    if accent_popup and accent_popup.visible then
        if key == "escape" or key == "b" then
            sound.play("nav_back")
            close_accent_popup()
            return
        end
        if key == "left" or key == "right" then
            return -- Block L/R navigation
        end
        if accent_menu then
            accent_menu:keypressed(key)
        end
        return
    end

    -- Manage presets popup navigation
    if manage_presets_popup and manage_presets_popup.visible then
        if key == "escape" or key == "b" then
            if manage_presets_view == "capture_roms" then
                open_capture_platform_selector()
            elseif manage_presets_view == "capture_platforms" or manage_presets_view == "delete_presets" then
                open_manage_presets_menu()
            else
                sound.play("nav_back")
                manage_presets_popup.visible = false
            end
            return
        end
        if key == "left" or key == "right" then
            return -- Block L/R navigation
        end
        if manage_presets_menu then
            manage_presets_menu:keypressed(key)
        end
        return
    end

    -- 4c. Platform choice popup
    if platform_choice_popup and platform_choice_popup.visible then
        if key == "escape" or key == "b" then
            sound.play("nav_back")
            platform_choice_popup.visible = false
            return
        end
        if key == "left" or key == "right" then
            return -- Block L/R navigation
        end
        if platform_choice_menu then
            platform_choice_menu:keypressed(key)
        end
        return
    end

    -- 4d. Supported platforms popup
    if supported_platforms_popup and supported_platforms_popup.visible then
        if key == "escape" or key == "b" then
            sound.play("nav_back")
            supported_platforms_popup.visible = false
            return
        end
        if key == "left" or key == "right" then
            return -- Block L/R navigation
        end
        if supported_platforms_menu then
            supported_platforms_menu:keypressed(key)
        end
        return
    end

    -- 4b. Platform editor popup
    if platform_editor_popup and platform_editor_popup.visible then
        if key == "escape" or key == "b" then
            sound.play("nav_back")
            platform_editor_popup.visible = false
            return
        end
        if key == "left" or key == "right" then
            return -- Block L/R navigation
        end
        if platform_editor_menu then
            platform_editor_menu:keypressed(key)
        end
        return
    end

    -- 5. Preset popup
    if preset_popup and preset_popup_visible then
        if key == "escape" or key == "b" then
            sound.play("nav_back")
            preset_popup_visible = false
            return
        end
        if key == "left" or key == "right" then
            return -- Block L/R navigation
        end
        if preset_menu then
            preset_menu:keypressed(key)
        end
        return
    end

    -- 6. Grid size popup
    if grid_size_popup and grid_size_popup_visible then
        if key == "escape" or key == "b" then
            sound.play("nav_back")
            grid_size_popup.visible = false
            grid_size_popup_visible = false
            return
        end
        if key == "left" or key == "right" then
            return -- Block L/R navigation
        end
        if grid_size_menu then
            grid_size_menu:keypressed(key)
        end
        return
    end

    -- 7. Virtual Keyboard
    if vk and vk.visible then
        local mapped = nil
        if key == 'up' or key == 'down' or key == 'left' or key == 'right' then
            mapped = key
        end
        if key == 'return' then
            mapped = 'confirm'
        end
        if key == 'escape' then
            mapped = 'cancel'
        end
        if key == 'backspace' then mapped = 'backspace' end
        if key == 'x' then mapped = 'x' end
        if key == 'y' then mapped = 'y' end
        if key == 'space' then mapped = 'space' end
        
        if mapped then
            vk:handle_key(mapped)
            return
        end
        return
    end



    if region_popup and region_popup.visible then
        if key == "escape" or key == "b" then
            sound.play("nav_back")
            region_popup.visible = false
            return
        end
        -- All other inputs handled in tools:update for hold-to-repeat and icons
        return
    end

    menu:keypressed(key)
    if key == "escape" and not info_window.visible then
        if artwork_manager_running or template_maker_running then
            local server_names = {}
            if artwork_manager_running then table.insert(server_names, "Artwork Manager") end
            if template_maker_running then table.insert(server_names, "Template Maker") end
            dispatch_info("Servers still running!",
                table.concat(server_names, " & ") .. " is still running.\nPlease stop it before exiting Advanced Tools.")
        else
            scenes:pop()
        end
    end
end

function tools:gamepadpressed(joystick, button)
    local btn = type(button) == 'string' and button:lower() or button

    -- Virtual keyboard priority handler
    if vk and vk.visible then
        local map = {
            dpup = 'up', dpdown = 'down', dpleft = 'left', dpright = 'right',
            a = 'confirm', b = 'cancel', x = 'x', y = 'y'
        }
        if map[btn] then
            vk:handle_key(map[btn])
            return true
        end
        return true
    end

    -- Handle missing media popup
    if missing_media_popup_visible then
        if btn == "a" then
            on_confirm_missing_media()
            return true
        elseif btn == "b" then
            on_cancel_missing_media()
            return true
        end
        return true
    end

    -- Handle info popup
    if info_window.visible then
        if btn == "a" or btn == "b" then
            sound.play("nav_back")
            info_window.visible = false
            command_output = ""
            local scraping_log = info_window ^ "scraping_log"
            if scraping_log then scraping_log.text = "" end
            return true
        end
        return true -- Block all buttons
    end

    -- 2. Handle modal confirmation popups
    if clear_cache_popup_visible then
        if btn == "a" then
             on_confirm_clear_cache_standalone()
             return true
        elseif btn == "b" then
             on_cancel_clear_cache_standalone()
             return true
        end
        return true
    end

    if confirm_popup_visible then
        if btn == "a" then
             on_confirm_cache_clear()
             return true
        elseif btn == "b" then
             on_cancel_cache_clear()
             return true
        end
        return true
    end

    if offline_popup_visible then
        if btn == 'a' then
            on_confirm_offline_mode()
            return true
        elseif btn == 'b' then
            on_cancel_offline_mode()
            return true
        end
        return true -- Block all buttons while popup is visible
    end

    if manual_warning_visible then
        if btn == "a" then
            on_confirm_manual_warning()
            return true
        elseif btn == "b" then
            on_cancel_manual_warning()
            return true
        end
        return true -- Block all buttons while popup is visible
    end

    if video_warning_visible then
        if btn == "a" then
            on_confirm_video_warning()
            return true
        elseif btn == "b" then
            on_cancel_video_warning()
            return true
        end
        return true -- Block all buttons while popup is visible
    end

    if template_popup_visible then
        if btn == "a" or btn == "b" then
            template_popup_visible = false
            return true
        end
        return true -- Block all buttons while popup is visible
    end


    -- Handle manage presets popup
    if manage_presets_popup and manage_presets_popup.visible then
        if btn == "b" then
            if manage_presets_view == "capture_roms" then
                open_capture_platform_selector()
            elseif manage_presets_view == "capture_platforms" or manage_presets_view == "delete_presets" then
                open_manage_presets_menu()
            else
                sound.play("nav_back")
                manage_presets_popup.visible = false
            end
            return true
        end
        if btn == "dpup" or btn == "dpdown" or btn == "a" then
            return false
        end
        return true
    end

    -- Handle platform choice popup
    if platform_choice_popup and platform_choice_popup.visible then
        if btn == "b" then
            sound.play("nav_back")
            platform_choice_popup.visible = false
            return true
        end
        if btn == "dpup" or btn == "dpdown" or btn == "a" then
            return false
        end
        return true
    end

    -- Handle supported platforms popup
    if supported_platforms_popup and supported_platforms_popup.visible then
        if btn == "b" then
            sound.play("nav_back")
            supported_platforms_popup.visible = false
            return true
        end
        if btn == "dpup" or btn == "dpdown" or btn == "a" then
            return false
        end
        return true
    end

    -- Handle platform editor popup
    if platform_editor_popup and platform_editor_popup.visible then
        if btn == "b" then
            sound.play("nav_back")
            platform_editor_popup.visible = false
            return true
        end
        if btn == "dpup" or btn == "dpdown" or btn == "a" then
            return false
        end
        return true
    end

    -- Handle accent popup
    if accent_popup and accent_popup.visible then
        if btn == "b" then
            sound.play("nav_back")
            close_accent_popup()
            return true
        end
        if btn == "dpleft" or btn == "dpright" then
            return true -- Block L/R navigation
        end
        if btn == "dpup" or btn == "dpdown" or btn == "a" then
            return false -- Let input.lua emit virtual key events for keypressed
        end
        return true -- Block other buttons
    end

    -- Handle manage presets popup
    if manage_presets_popup and manage_presets_popup.visible then
        if btn == "b" then
            sound.play("nav_back")
            manage_presets_popup.visible = false
            return true
        end
        if btn == "dpleft" or btn == "dpright" then
            return true -- Block L/R navigation
        end
        if btn == "dpup" or btn == "dpdown" or btn == "a" then
            return false -- Let input.lua emit virtual key events for keypressed
        end
        return true -- Block other buttons
    end

    -- Handle preset popup
    if preset_popup and preset_popup_visible then
        if btn == "b" then
            sound.play("nav_back")
            preset_popup_visible = false
            return true
        end
        if btn == "dpleft" or btn == "dpright" then
            return true -- Block L/R navigation
        end
        if btn == "dpup" or btn == "dpdown" or btn == "a" then
            return false -- Let input.lua emit virtual key events for keypressed
        end
        return true -- Block other buttons
    end

    -- Handle grid size popup
    if grid_size_popup and grid_size_popup_visible then
        if btn == "b" then
            sound.play("nav_back")
            grid_size_popup.visible = false
            grid_size_popup_visible = false
            return true
        end
        if btn == "dpleft" or btn == "dpright" then
            return true -- Block L/R navigation
        end
        if btn == "dpup" or btn == "dpdown" or btn == "a" then
            return false -- Let input.lua emit virtual key events for keypressed
        end
        return true -- Block other buttons
    end

    -- Handle region popup
    if region_popup and region_popup.visible then
        if btn == "b" then
            sound.play("nav_back")
            region_popup.visible = false
            return true
        end
        return true -- Block other gamepad inputs in popups
    end



    -- Use global D-pad handler for repeat
    return false
end

return tools
