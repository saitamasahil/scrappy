require("globals")
local log = require("lib.log")
local ini = require("lib.ini")
local nativefs = require("lib.nativefs")
local muos = require("helpers.muos")
local utils = require("helpers.utils")

-- Folder value for ROMs loose in the ROMS root, since ini values cannot be empty
local ROOT_FOLDER = "."
local MEDIA_PLAYER_SYSTEM = "Media Player"

local function read_lines(path)
    local content = nativefs.read(path)
    if not content then
        return nil
    end
    local lines = {}
    for line in content:gmatch("[^\r\n]+") do
        table.insert(lines, line)
    end
    return lines
end

local function content_cfg_path(folder, name)
    if folder == ROOT_FOLDER then
        return string.format("%s/%s.cfg", muos.CORE_DIR, name)
    end
    return string.format("%s/%s/%s.cfg", muos.CORE_DIR, folder, name)
end

-- System from a folder's core.cfg (core, system, catalogue, ...)
local function folder_system(folder)
    local lines = read_lines(content_cfg_path(folder, "core"))
    return lines and lines[2]
end

-- muOS also assigns cores per ROM, in a cfg named after the ROM (name, core, system, catalogue, ...)
-- that overrides its folder's core.cfg. Loose ROMs in ROMS only have these. Returns the platform such
-- a ROM moves to, "unmapped" when Skyscraper has no platform for its system, or nil if it follows its folder.
local function reassigned_platform(folder, folder_sys, file)
    local lines = read_lines(content_cfg_path(folder, file:match("^(.+)%.[^.]+$") or file))
    local system = lines and lines[3]
    if not system or system == folder_sys then
        return nil
    end
    local platform = muos.assignment[system]
    if platform == "coleco_" then
        -- One core runs several systems, so tell them apart by extension
        local ext = (file:match("%.([^.]+)$") or ""):lower()
        platform = ({ gg = "gamegear", col = "coleco", sg = "sg-1000" })[ext] or "mastersystem"
    end
    return platform or "unmapped"
end

local config = {}
config.__index = config

function config.new(type, path)
    return setmetatable({
        type = type,
        path = path,
        values = {}
    }, config)
end

function config:load()
    local values = ini.load(self.path)
    if values ~= nil then
        self.values = values
    end
    return values ~= nil
end

function config:save()
    return ini.save_ordered(self.values, self.path)
end

function config:create_from(example_file)
    local example = ini.load(example_file)
    if ini.save(example, self.path) ~= nil then
        self.values = example
        return 1
    end

    return nil
end

function config:read(section, key)
    if not self:section_exists(section) then
        return nil
    end
    return ini.readKey(self.values, section, key)
end

function config:insert(section, key, value)
    if self.values[section] == nil then
        self.values[section] = {}
    end
    ini.addKey(self.values, section, key, tostring(value))
end

function config:section_exists(section)
    return self.values[section] ~= nil
end

function config:get()
    return self.values
end

-- User-specific config
local user_config = setmetatable({}, {
    __index = config
})
user_config.__index = user_config

function user_config.create(config_path)
    local self = config.new("user", config_path or "config.ini")
    setmetatable(self, user_config)
    self:init()
    return self
end

function user_config:start_fresh()
    if self:create_from("config.ini.example") then
        log.write("Created user config")
        self:detect_sd()
        self:load_platforms()
        self:fill_defaults()
    else
        log.write("Failed to create user config")
    end
end

function user_config:init()
    if self:load() then
        log.write("Loaded user config")
        -- Fill defaults if missing
        self:fill_defaults()
    else
        self:start_fresh()
    end
end

function user_config:fill_defaults()
    self:fill_selected_platforms()
    if not self:read("main", "sd") then
        self:detect_sd()
    end
    if not self:read("main", "parseCache") then
        self:insert("main", "parseCache", 1)
    end
    if not self:read("main", "filterTemplates") then
        self:insert("main", "filterTemplates", 1)
    end

    if not self:read("main", "clockEnabled") then
        self:insert("main", "clockEnabled", "1")
    end
    if not self:read("main", "clockFormat") then
        self:insert("main", "clockFormat", "12h")
    end

    if not self:read("main", "accentSource") then
        self:insert("main", "accentSource", "muos")
    end
    if not self:read("main", "customAccent") then
        self:insert("main", "customAccent", "cbaa0f")
    end

    if not self:read("main", "accentMode") then
        local saved_muos = self:read("main", "muosAccent")
        local muos_on = (saved_muos == nil) or (saved_muos ~= "0")
        if not muos_on then
            self:insert("main", "accentMode", "off")
        else
            local src = tostring(self:read("main", "accentSource") or "muos"):lower()
            self:insert("main", "accentMode", (src == "custom") and "custom" or "muos")
        end
    end
    if not self:read("main", "samplePreset") then
        self:insert("main", "samplePreset", "Streets of Rage")
    end
    if not self:read("main", "gridSize") then
        self:insert("main", "gridSize", "Dynamic")
    end
    if not self:read("main", "gridSource") then
        self:insert("main", "gridSource", "cover")
    end
    if not self:read("main", "videoTarget") then
        self:insert("main", "videoTarget", "preview")
    end
    if not self:read("main", "fetchBatchSize") then
        self:insert("main", "fetchBatchSize", "6")
    end
    self:save()
end

function user_config:detect_sd()
    log.write("Detecting SD storage preference")

    -- Detect SD2 ROMs
    local rom_folder = ""
    for _, item in ipairs(nativefs.getDirectoryItems(muos.SD2_PATH) or {}) do
        if item:lower() == "roms" then
            rom_folder = item
            break
        end
    end
    if rom_folder ~= "" and #nativefs.getDirectoryItems(string.format("%s/%s", muos.SD2_PATH, rom_folder)) > 0 then
        self:insert("main", "sd", 2)
        log.write("Found SD2")
        return
    end

    log.write("No SD2 found. Defaulting to SD1")
    self:insert("main", "sd", 1)
end

function user_config:get_paths()
    --[[
    Get paths from config
    Args:
      None
    Returns:
    (user)
      rom_path: string  -- Primary ROM path for single path operations
      catalogue_path: string
  ]]
    -- Check for overrides
    local rom_path_override = self:read("overrides", "romPath")
    local catalogue_path_override = self:read("overrides", "cataloguePath")
    if rom_path_override and catalogue_path_override then
        return rom_path_override, catalogue_path_override
    end

    local catalogue_path = muos.CATALOGUE

    -- Backward compat: Try MuOS union mount first
    local union_roms_path = muos.UNION_PATH .. "/ROMS"
    if nativefs.getInfo(union_roms_path) then
        log.write("Using legacy union mount: " .. union_roms_path)
        return union_roms_path, catalogue_path
    end

    -- New muOS: union mount removed. Scan both SD cards and prefer the one with ROMs.
    local function find_roms_on(sd_path)
        for _, item in ipairs(nativefs.getDirectoryItems(sd_path) or {}) do
            if item:lower() == "roms" then
                local full = string.format("%s/%s", sd_path, item)
                local items = nativefs.getDirectoryItems(full)
                if items and #items > 0 then
                    return full
                end
            end
        end
        return nil
    end

    -- Secondary storage takes priority if it has ROMs
    local sd2_roms = find_roms_on(muos.SD2_PATH)
    if sd2_roms then
        log.write("Primary ROM path: " .. sd2_roms)
        return rom_path_override or sd2_roms, catalogue_path_override or catalogue_path
    end

    -- Fall back to primary storage
    local sd1_roms = find_roms_on(muos.SD1_PATH)
    if sd1_roms then
        log.write("Primary ROM path: " .. sd1_roms)
        return rom_path_override or sd1_roms, catalogue_path_override or catalogue_path
    end

    -- Last resort: use configured sd value as before
    local sd = self:read("main", "sd")
    local rom_path = sd == "1" and muos.SD1_PATH or muos.SD2_PATH
    for _, item in ipairs(nativefs.getDirectoryItems(rom_path) or {}) do
        if item:lower() == "roms" then
            rom_path = string.format("%s/%s", rom_path, item)
            break
        end
    end
    return rom_path_override or rom_path, catalogue_path_override or catalogue_path
end

-- Returns all valid ROMS paths across both SD cards.
-- On old muOS with union mount, returns just the union path.
-- On new muOS, returns paths from both SD1 and SD2 if they have ROMs.
function user_config:get_all_rom_paths()
    local rom_path_override = self:read("overrides", "romPath")
    if rom_path_override then
        return { rom_path_override }
    end

    -- Backward compat: union mount covers both cards
    local union_roms_path = muos.UNION_PATH .. "/ROMS"
    if nativefs.getInfo(union_roms_path) then
        return { union_roms_path }
    end

    -- New muOS: scan both cards independently
    local paths = {}
    local function try_add(sd_path)
        for _, item in ipairs(nativefs.getDirectoryItems(sd_path) or {}) do
            if item:lower() == "roms" then
                local full = string.format("%s/%s", sd_path, item)
                if nativefs.getInfo(full) then
                    table.insert(paths, full)
                end
                break
            end
        end
    end

    -- Priority: SD2 then SD1
    try_add(muos.SD2_PATH)  -- /mnt/sdcard/ROMS
    try_add(muos.SD1_PATH)  -- /mnt/mmc/ROMS

    if #paths == 0 then
        -- Absolute fallback
        local primary, _ = self:get_paths()
        return { primary }
    end
    return paths
end

function user_config:load_platforms()
    -- Gather all ROM root paths across storage devices
    local all_rom_paths = self:get_all_rom_paths()
    local rom_path = all_rom_paths[1] -- Primary path for core.cfg resolution

    log.write(string.format("Loading platforms from %d ROM root(s): %s",
        #all_rom_paths, table.concat(all_rom_paths, ", ")))

    -- Function to parse core.cfg files
    local function parse_dir(cfg_file)
        local lines = {}
        for line in cfg_file:gmatch("[^\r\n]+") do
            table.insert(lines, line)
        end
        if #lines < 3 then
            return nil, "Error parsing cfg file"
        end
        return lines[2], nil
    end

    -- Recursive function to scan directories
    local function scan_directories(base_path, relative_path)
        local platforms = {}
        local contains_files = false
        local items = nativefs.getDirectoryItems(base_path)

        for _, item in ipairs(items) do
            local item_path = base_path .. "/" .. item
            local file_info = nativefs.getInfo(item_path)

            -- Ignore hidden folders and files
            if file_info and file_info.type == "directory" and item:sub(1, 1) ~= "." then
                -- Construct the relative path for the current directory
                local current_relative_path = relative_path and (relative_path .. "/" .. item) or item

                -- Folders muOS plays with its Media Player hold music or video, not games, and can be huge
                if folder_system(current_relative_path) ~= MEDIA_PLAYER_SYSTEM then
                    -- Recursively collect platforms from subdirectories
                    local sub_platforms = scan_directories(item_path, current_relative_path)
                    for _, sub_platform in ipairs(sub_platforms) do
                        table.insert(platforms, sub_platform)
                    end
                end
            elseif file_info and file_info.type == "file" then
                contains_files = true
            end
        end

        -- Add current folder to platforms if it contains files
        if contains_files and relative_path then
            table.insert(platforms, relative_path)
        end

        return platforms, contains_files
    end

    -- Scan ALL rom roots and merge, tracking which root each platform came from
    local platforms = {}
    local platform_to_root = {} -- maps relative platform path -> absolute rom root
    local seen_leaf = {}        -- dedup by leaf folder name across cards

    for _, roms_root in ipairs(all_rom_paths) do
        local found = scan_directories(roms_root, nil)
        for _, item in ipairs(found) do
            local leaf = tostring(item):match("[^/]+$") or tostring(item)
            if not seen_leaf[leaf] then
                seen_leaf[leaf] = true
                table.insert(platforms, item)
                platform_to_root[item] = roms_root
            else
                log.write(string.format("Skipping duplicate platform '%s' from %s (already found on another card)", leaf, roms_root))
            end
        end
    end

    -- Update rom_path to point to the correct root per platform in the loop below
    local function get_rom_path_for(item)
        return platform_to_root[item] or rom_path
    end

    ini.deleteSection(self.values, "platforms")
    ini.deleteSection(self.values, "platformsSelected")
    ini.deleteSection(self.values, "platformFolders")

    local inserted = {}
    for _, item in ipairs(platforms) do
        -- Use leaf folder for core assignment
        local leaf = tostring(item):match("[^/]+$") or tostring(item)
        -- Also check parent folder for inheritance
        local parent = tostring(item):match("^([^/]+)/") or nil
        local assignment = nil

        -- Helper function to try reading core.cfg from a path and get assignment
        local function try_core_cfg(core_base_path, folder_name_to_check)
            local core_path = core_base_path .. "/" .. folder_name_to_check .. "/core.cfg"
            local core_info = nativefs.getInfo(core_path)
            if core_info then
                local file = nativefs.read(core_path)
                if file then
                    local folder_name, err = parse_dir(file)
                    if not err and folder_name then
                        local result = muos.assignment[folder_name]
                        -- Fallback for cores with alternate labels
                        if not result then
                            local fn = tostring(folder_name):lower()
                            if fn:find("dosbox") then
                                result = "pc"
                            end
                            if fn:find("msx") or fn:find("bluemsx") then
                                result = "msx"
                            end
                        end
                        -- Handle multi-system umbrella cores
                        -- These map to "coleco_" which is not a valid Skyscraper platform.
                        -- Disambiguate using the folder name and file extensions.
                        if result == "coleco_" or result == "coleco" then
                            local leaf_l = tostring(leaf):lower():gsub("[%W_]", "")
                            -- Check folder name first for quick match
                            if leaf_l:find("mastersystem") or leaf_l:find("sms") or leaf_l:find("segamastersystem") then
                                result = "mastersystem"
                            elseif leaf_l:find("sg1000") or leaf_l:find("sg 1000") then
                                result = "sg-1000"
                            elseif leaf_l:find("gamegear") or leaf_l:find("gg") then
                                result = "gamegear"
                            elseif leaf_l:find("coleco") then
                                result = "coleco"
                            elseif leaf_l:find("msx") then
                                result = "msx"
                            else
                                -- Folder name didn't help, check file extensions
                                local platform_path = string.format("%s/%s", get_rom_path_for(item), item)
                                local files = nativefs.getDirectoryItems(platform_path) or {}
                                local has_sms, has_sg, has_col, has_gg = false, false, false, false
                                for _, f in ipairs(files) do
                                    local fl = f:lower()
                                    if fl:match("%.sms$") then has_sms = true end
                                    if fl:match("%.sg$") then has_sg = true end
                                    if fl:match("%.col$") then has_col = true end
                                    if fl:match("%.gg$") then has_gg = true end
                                end
                                if has_sms then result = "mastersystem"
                                elseif has_gg then result = "gamegear"
                                elseif has_col then result = "coleco"
                                elseif has_sg then result = "sg-1000"
                                else result = "mastersystem" -- Default for SMS Plus GX
                                end
                            end
                            log.write(string.format("Multi-system core resolved: '%s' -> '%s' for folder '%s'", folder_name, result, item))
                        end
                        return result
                    end
                end
            end
            return nil
        end

        -- 1. Attempt to resolve via muOS core.cfg
        -- MuOS stores core assignments with full folder path
        -- e.g., /opt/muos/share/info/content/Atari Collection/Atari 5200/core.cfg
        -- Check full folder path first for nested folders
        if not assignment then
            assignment = try_core_cfg(muos.CORE_DIR, item)
        end
        -- Then try leaf folder name
        if not assignment then
            assignment = try_core_cfg(muos.CORE_DIR, leaf)
        end

        -- 1b. If still no assignment and this is a subfolder, try PARENT folder's core.cfg
        if not assignment and parent then
            assignment = try_core_cfg(muos.CORE_DIR, parent)
            if assignment then
                log.write(string.format("Inherited platform '%s' for '%s' from parent folder '%s'", assignment, item,
                    parent))
            end
        end

        -- 2. Fallback: infer assignment by matching leaf folder name
        if not assignment then
            local item_l = tostring(leaf):lower()
            -- Heuristic shortcuts and common aliases for folder names
            local alias = {
                ["pc"] = "pc",
                ["dos"] = "pc",
                ["dosgames"] = "pc",
                ["arcade"] = "arcade",
                ["mame"] = "arcade",
                ["genesis"] = "megadrive",
                ["sega genesis"] = "megadrive",
                ["md"] = "megadrive",
                ["smd"] = "megadrive",
                ["megadrive"] = "megadrive",
                ["sms"] = "mastersystem",
                ["sega master system"] = "mastersystem",
                ["mastersystem"] = "mastersystem",
                ["sg-1000"] = "sg-1000",
                ["sg1000"] = "sg-1000", -- legacy alias
                ["gg"] = "gamegear",
                ["gamegear"] = "gamegear",
                ["pce"] = "pcengine",
                ["pcengine"] = "pcengine",
                ["pcecd"] = "pcenginecd",
                ["pcenginecd"] = "pcenginecd",
                ["supergrafx"] = "pcengine_",
                ["fds"] = "fds",
                ["nes"] = "nes",
                ["snes"] = "snes",
                ["n64"] = "n64",
                ["psx"] = "psx",
                ["ps1"] = "psx",
                ["psx-multi"] = "psx",
                ["psp"] = "psp",
                ["ngp"] = "ngp",
                ["ngpc"] = "ngpc",
                ["32x"] = "sega32x",
                ["sega32x"] = "sega32x",
                ["segacd"] = "segacd",
                ["megacd"] = "segacd",
                ["cd-i"] = "cdi",
                ["gamecube"] = "gc",
                ["gc"] = "gc",
                ["nintendo gamecube"] = "gc",
                ["intellivision"] = "intellivision",
                ["mattel - intellivision"] = "intellivision",
                ["mattel intellivision"] = "intellivision"
            }
            if alias[item_l] then
                assignment = alias[item_l]
            end
            -- Exact key/label match using normalized strings
            if not assignment then
                local function normalize_string(str)
                    return tostring(str):lower():gsub("[%W_]", "")
                end
                
                local item_norm = normalize_string(leaf)
                
                for key, label in pairs(muos.platforms or {}) do
                    if type(label) == "string" then
                        local key_norm = normalize_string(key)
                        local label_norm = normalize_string(label)
                        if label_norm == item_norm or key_norm == item_norm then
                            assignment = key
                            break
                        end
                    end
                end
            end
            -- Partial label contains match
            if not assignment then
                local function normalize_string(str)
                    return tostring(str):lower():gsub("[%W_]", "")
                end
                
                local item_norm = normalize_string(leaf)
                
                for key, label in pairs(muos.platforms or {}) do
                    if type(label) == "string" then
                        local label_norm = normalize_string(label)
                        -- Ensure partial match actually finds the normalized string inside the normalized label
                        if label_norm:find(item_norm, 1, true) then
                            assignment = key
                            break
                        end
                    end
                end
            end
            if assignment then
                log.write(string.format("Inferred platform '%s' for folder '%s' via leaf label match", assignment, item))
            end
        end

        -- 2b. Fallback: if still no assignment and has parent, try parent folder name against aliases
        if not assignment and parent then
            local parent_l = tostring(parent):lower()
            local alias = {
                ["gba"] = "gba",
                ["gbc"] = "gbc",
                ["gb"] = "gb",
                ["nes"] = "nes",
                ["snes"] = "snes",
                ["n64"] = "n64",
                ["nds"] = "nds",
                ["psx"] = "psx",
                ["psp"] = "psp",
                ["genesis"] = "megadrive",
                ["megadrive"] = "megadrive",
                ["arcade"] = "arcade",
                ["mame"] = "arcade",
                ["intellivision"] = "intellivision",
                ["mattel - intellivision"] = "intellivision",
                ["mattel intellivision"] = "intellivision"
            }
            if alias[parent_l] then
                assignment = alias[parent_l]
                log.write(string.format("Inherited platform '%s' for '%s' from parent folder alias", assignment, item))
            end
            -- Also try muos.platforms lookup for parent using normalized strings
            if not assignment then
                local function normalize_string(str)
                    return tostring(str):lower():gsub("[%W_]", "")
                end
                
                local parent_norm = normalize_string(parent)
                
                for key, label in pairs(muos.platforms or {}) do
                    if type(label) == "string" then
                        local key_norm = normalize_string(key)
                        local label_norm = normalize_string(label)
                        if label_norm:find(parent_norm, 1, true) or key_norm == parent_norm then
                            assignment = key
                            log.write(string.format("Inherited platform '%s' for '%s' from parent folder '%s'",
                                assignment, item, parent))
                            break
                        end
                    end
                end
            end
        end

        -- 3. Refine assignment using file content heuristics
        if assignment then
            -- Heuristic override: if core assignment is GB but folder contains GBC roms, treat as GBC
            if assignment == "gb" then
                local platform_path = string.format("%s/%s", get_rom_path_for(item), item)
                local files = nativefs.getDirectoryItems(platform_path) or {}
                for _, f in ipairs(files) do
                    if f:lower():match("%.gbc$") then
                        assignment = "gbc"
                        break
                    end
                end
            end
            -- Heuristic override: Wonderswan vs Wonderswan Color
            if assignment == "wonderswancolor" then
                local platform_path = string.format("%s/%s", get_rom_path_for(item), item)
                local files = nativefs.getDirectoryItems(platform_path) or {}
                local has_ws, has_wsc = false, false
                for _, f in ipairs(files) do
                    local fl = f:lower()
                    if fl:match("%.ws$") then
                        has_ws = true
                    end
                    if fl:match("%.wsc$") then
                        has_wsc = true
                    end
                    if has_wsc then
                        break
                    end
                end
                if has_ws and not has_wsc then
                    assignment = "wonderswan"
                end
            end
            -- Heuristic override: Neo Geo Pocket vs Neo Geo Pocket Color
            if assignment == "ngpc" then
                local platform_path = string.format("%s/%s", get_rom_path_for(item), item)
                local files = nativefs.getDirectoryItems(platform_path) or {}
                local has_ngp, has_ngpc_like = false, false
                for _, f in ipairs(files) do
                    local fl = f:lower()
                    if fl:match("%.ngp$") then
                        has_ngp = true
                    end
                    if fl:match("%.ngc$") or fl:match("%.ngpc$") then
                        has_ngpc_like = true
                    end
                    if has_ngpc_like then
                        break
                    end
                end
                if has_ngp and not has_ngpc_like then
                    assignment = "ngp"
                end
            end
            -- Heuristic override: SG-1000 vs Master System
            if assignment == "mastersystem" then
                local leaf_l = tostring(item):lower():gsub("[%W_]", "")
                if leaf_l:find("sg1000") or leaf_l:find("sg 1000") then
                    assignment = "sg-1000"
                else
                    local platform_path = string.format("%s/%s", get_rom_path_for(item), item)
                    local files = nativefs.getDirectoryItems(platform_path) or {}
                    local sms_count, sg_count = 0, 0
                    for _, f in ipairs(files) do
                        local fl = f:lower()
                        if fl:match("%.sms$") then sms_count = sms_count + 1 end
                        if fl:match("%.sg$") then sg_count = sg_count + 1 end
                    end
                    if sg_count > 0 and sg_count > sms_count then
                        assignment = "sg-1000"
                    end
                end
            end
            -- Override umbrella coleco core based on folder content
            if assignment == "coleco" then
                local platform_path = string.format("%s/%s", get_rom_path_for(item), item)
                local files = nativefs.getDirectoryItems(platform_path) or {}
                local has_msx_like, has_sg = false, false
                for _, f in ipairs(files) do
                    local fl = f:lower()
                    if fl:match("%.mx1$") or fl:match("%.mx2$") or fl:match("%.dsk$") or fl:match("%.cas$") then
                        has_msx_like = true
                        break
                    end
                    if fl:match("%.sg$") then
                        has_sg = true
                    end
                end
                if tostring(item):lower() == "msx" or has_msx_like then
                    assignment = "msx"
                elseif has_sg then
                    assignment = "sg-1000"
                end
            end
        end

        -- 4. Save to config
        local key = item
        if not inserted[key] then
            if assignment then
                self:insert("platforms", key, assignment)
                self:insert("platformsSelected", key, 1)
            else
                log.write(string.format("Unable to find platform for %s", item))
                self:insert("platforms", key, "unmapped")
                self:insert("platformsSelected", key, 0)
            end
            -- Store ROM root for dual storage support
            self:insert("platformRoots", key, get_rom_path_for(item))
            inserted[key] = true
        end
    end

    -- ROMs assigned apart from their folder, including loose ROMs in ROMS, get one entry per folder
    -- and platform; platformFolders maps such an entry to the folder it scrapes
    local sources = {}
    for _, roms_root in ipairs(all_rom_paths) do
        table.insert(sources, { folder = ROOT_FOLDER, root = roms_root })
    end
    for _, item in ipairs(platforms) do
        table.insert(sources, { folder = item, root = get_rom_path_for(item) })
    end
    for _, source in ipairs(sources) do
        local path = source.folder == ROOT_FOLDER and source.root or string.format("%s/%s", source.root, source.folder)
        local folder_sys = folder_system(source.folder)
        for _, file in ipairs(nativefs.getDirectoryItems(path) or {}) do
            local file_info = file:sub(1, 1) ~= "." and nativefs.getInfo(string.format("%s/%s", path, file))
            local platform = file_info and file_info.type == "file" and reassigned_platform(source.folder, folder_sys, file)
            if platform and platform ~= "unmapped" then
                local label = source.folder == ROOT_FOLDER and "ROMS" or source.folder
                local key = string.format("%s (%s)", label, muos.platforms[platform] or platform)
                if not inserted[key] then
                    self:insert("platforms", key, platform)
                    self:insert("platformsSelected", key, 1)
                    self:insert("platformFolders", key, source.folder)
                    self:insert("platformRoots", key, source.root)
                    inserted[key] = true
                end
            end
        end
    end

    -- Ensure selected flags are populated for any new platforms
    self:fill_selected_platforms()
end

-- Returns the absolute path to a specific platform's ROM folder.
-- Uses stored root from [platformRoots] if available for dual-SD support,
-- Falling back to primary get_paths result for backward compatibility
function user_config:get_platform_path(platform_relative)
    if not platform_relative or platform_relative == "" then
        return nil
    end
    local folder = self:read("platformFolders", platform_relative) or platform_relative
    local root = self:read("platformRoots", platform_relative)
    if not root or root == "" then
        -- Fallback: old single-SD behaviour
        root = self:get_paths()
        if not root or root == "" then
            return nil
        end
    end
    if folder == ROOT_FOLDER then
        return root
    end
    return string.format("%s/%s", root, folder)
end

-- Whether a file in a platform entry's folder belongs to that entry, given per-ROM assignments
function user_config:rom_in_platform(platform_relative, file)
    local folder = self:read("platformFolders", platform_relative)
    local platform = reassigned_platform(folder or platform_relative, folder_system(folder or platform_relative), file)
    if folder then
        return platform == self:read("platforms", platform_relative)
    end
    return platform == nil
end
function user_config:fill_selected_platforms()
    for platform in utils.orderedPairs(self:get().platforms or {}) do
        if not self:read("platformsSelected", platform) then
            self:insert("platformsSelected", platform, 0)
        end
    end
end

function user_config:has_platforms()
    local platforms = self:get().platforms

    if not platforms then
        return false
    end

    local count = 0
    for _ in pairs(platforms) do
        count = count + 1
    end

    return count > 0
end

-- Skyscraper-specific config
local skyscraper_config = {}
skyscraper_config.__index = skyscraper_config
setmetatable(skyscraper_config, {
    __index = config
})

function skyscraper_config.create(config_path)
    local self = config.new("skyscraper", config_path or "skyscraper_config.ini")
    setmetatable(self, skyscraper_config)
    self:init()
    return self
end

function skyscraper_config:start_fresh()
    if self:create_from("skyscraper_config.ini.example") then
        log.write("Created skyscraper config")
        self:reset()
    else
        log.write("Failed to create skyscraper config")
    end
end

function skyscraper_config:init()
    if self:load() then
        log.write("Loaded skyscraper config")
        local artwork_xml = self:read("main", "artworkXml")
        if not artwork_xml or artwork_xml == "\"\"" then
            self:insert("main", "artworkXml", string.format("\"%s/%s\"", WORK_DIR, "templates/box2d.xml"))
        end
        local cache_path = self:read("main", "cacheFolder")
        if not cache_path or cache_path == "\"\"" then
            self:insert("main", "cacheFolder", string.format("\"%s/%s\"", WORK_DIR, "data/cache"))
        end
        local output_path = self:read("main", "gameListFolder")
        if not output_path or output_path == "\"\"" then
            self:insert("main", "gameListFolder", string.format("\"%s/%s\"", WORK_DIR, "data/output"))
        end
        local region_prios = self:read("main", "regionPrios")
        if not region_prios or region_prios == "\"\"" then
            self:insert("main", "regionPrios",
                "\"us,wor,eu,jp,ss,uk,au,ame,de,cus,cn,kr,asi,br,sp,fr,gr,it,no,dk,nz,nl,pl,ru,se,tw,ca\"")
        end
        local subdirs = self:read("main", "subdirs")
        if not subdirs or subdirs == "\"\"" then
            self:insert("main", "subdirs", "\"false\"")
        end
        
        -- Validate TheGamesDB API key must be 64 characters
        local tgdb_creds = self:read("thegamesdb", "userCreds")
        if tgdb_creds then
            local stripped_key = tgdb_creds:gsub('"', '')
            if #stripped_key ~= 64 or tgdb_creds:find("<your%-private%-api%-key") then
                log.write("Removing invalid/default TheGamesDB credentials from config")
                if self.values["thegamesdb"] then
                    self.values["thegamesdb"] = nil
                    self:save()
                end
            end
        end

        -- Validate IGDB credentials format
        local igdb_creds = self:read("igdb", "userCreds")
        if igdb_creds then
            local stripped_creds = igdb_creds:gsub('"', '')
            local client_id, client_secret = stripped_creds:match("^([^:]+):(.+)$")
            local lower_creds = stripped_creds:lower()
            local is_placeholder = lower_creds:find("client%-id", 1, true) or
                                   lower_creds:find("client%-secret", 1, true) or
                                   lower_creds:find("clientid", 1, true) or
                                   lower_creds:find("secretkey", 1, true)
            if not client_id or not client_secret or is_placeholder then
                log.write("Removing invalid/default IGDB credentials from config")
                if self.values["igdb"] then
                    self.values["igdb"] = nil
                    self:save()
                end
            end
        end

        -- Sync credentials to Skyscraper's native path so it doesn't fall back to anonymous
        self:sync_native_config()
    else
        self:start_fresh()
    end
end

function skyscraper_config:reset()
    self:insert("main", "cacheFolder", string.format("\"%s/%s\"", WORK_DIR, "data/cache"))
    self:insert("main", "gameListFolder", string.format("\"%s/%s\"", WORK_DIR, "data/output"))
    self:insert("main", "artworkXml", string.format("\"%s/%s\"", WORK_DIR, "templates/box2d.xml"))
    self:save()
end

function skyscraper_config:has_credentials(module_name)
    module_name = module_name or "screenscraper"
    local creds = self:read(module_name, "userCreds")
    if module_name == "thegamesdb" then
        return creds ~= nil and creds ~= "\"\""
    elseif module_name == "igdb" then
        if not creds or creds == "\"\"" then
            return false
        end
        local stripped_creds = creds:gsub('"', '')
        local client_id, client_secret = stripped_creds:match("^([^:]+):(.+)$")
        if not client_id or not client_secret then
            return false
        end
        local lower_creds = stripped_creds:lower()
        return not (lower_creds:find("client%-id", 1, true) or
                    lower_creds:find("client%-secret", 1, true) or
                    lower_creds:find("clientid", 1, true) or
                    lower_creds:find("secretkey", 1, true))
    end
    return creds and creds:find("USER:PASS") == nil
end

function skyscraper_config:get_paths()
    local cache_path = self:read("main", "cacheFolder")
    local output_path = self:read("main", "gameListFolder")
    return cache_path, output_path
end

function skyscraper_config:sync_native_config()
    local ok, err = pcall(function()
        local native_dir = string.format("%s/static/.skyscraper", WORK_DIR)
        local native_path = string.format("%s/config.ini", native_dir)
        os.execute(string.format('mkdir -p "%s"', native_dir))

        local f = io.open(native_path, "w")
        if f then
            f:write("[main]\n")
            if self:read("main", "artworkXml") then
                f:write(string.format("artworkXml = %s\n", self:read("main", "artworkXml")))
            end
            if self:read("main", "cacheFolder") then
                f:write(string.format("cacheFolder = %s\n", self:read("main", "cacheFolder")))
            end
            if self:read("main", "gameListFolder") then
                f:write(string.format("gameListFolder = %s\n", self:read("main", "gameListFolder")))
            end
            
            local ss_creds = self:read("screenscraper", "userCreds")
            if ss_creds then
                f:write("\n[screenscraper]\n")
                f:write(string.format("userCreds = %s\n", ss_creds))
            end
            
            local tgdb_creds = self:read("thegamesdb", "userCreds")
            if tgdb_creds then
                f:write("\n[thegamesdb]\n")
                f:write(string.format("userCreds = %s\n", tgdb_creds))
            end

            local igdb_creds = self:read("igdb", "userCreds")
            if igdb_creds then
                f:write("\n[igdb]\n")
                f:write(string.format("userCreds = %s\n", igdb_creds))
            end
            f:close()
        end
    end)
    if not ok then
        log.write("Failed to sync native Skyscraper config: " .. tostring(err))
    end
end

-- Theme specific
local theme = setmetatable({}, {
    __index = config
})
theme.__index = theme

-- Current active theme name and muOS accent state
local current_theme_name = "dark"
local muos_accent_enabled = true

-- Singleton instances initialized before theme create
local user_config_instance
local skyscraper_config_instance

local function clamp01(x)
    if x < 0 then
        return 0
    end
    if x > 1 then
        return 1
    end
    return x
end

local function hex_to_rgb01(hex)
    local h = tostring(hex or ""):gsub("#", "")
    if #h == 3 then
        h = h:sub(1, 1) .. h:sub(1, 1) .. h:sub(2, 2) .. h:sub(2, 2) .. h:sub(3, 3) .. h:sub(3, 3)
    end
    if #h ~= 6 then
        return nil
    end
    local r = tonumber(h:sub(1, 2), 16)
    local g = tonumber(h:sub(3, 4), 16)
    local b = tonumber(h:sub(5, 6), 16)
    if not r or not g or not b then
        return nil
    end
    return r / 255, g / 255, b / 255
end

local function rgb01_to_hsl(r, g, b)
    local maxc = math.max(r, g, b)
    local minc = math.min(r, g, b)
    local l = (maxc + minc) / 2
    if maxc == minc then
        return 0, 0, l
    end
    local d = maxc - minc
    local s
    if l > 0.5 then
        s = d / (2 - maxc - minc)
    else
        s = d / (maxc + minc)
    end
    local h
    if maxc == r then
        h = (g - b) / d + (g < b and 6 or 0)
    elseif maxc == g then
        h = (b - r) / d + 2
    else
        h = (r - g) / d + 4
    end
    h = h / 6
    return h, s, l
end

local function hue2rgb(p, q, t)
    if t < 0 then
        t = t + 1
    end
    if t > 1 then
        t = t - 1
    end
    if t < 1 / 6 then
        return p + (q - p) * 6 * t
    end
    if t < 1 / 2 then
        return q
    end
    if t < 2 / 3 then
        return p + (q - p) * (2 / 3 - t) * 6
    end
    return p
end

local function hsl_to_rgb01(h, s, l)
    if s == 0 then
        return l, l, l
    end
    local q
    if l < 0.5 then
        q = l * (1 + s)
    else
        q = l + s - l * s
    end
    local p = 2 * l - q
    local r = hue2rgb(p, q, h + 1 / 3)
    local g = hue2rgb(p, q, h)
    local b = hue2rgb(p, q, h - 1 / 3)
    return r, g, b
end

local function mk_color(r, g, b)
    return {clamp01(r), clamp01(g), clamp01(b), 1}
end

local function build_material_overrides(seed_hex, theme_name)
    local r, g, b = hex_to_rgb01(seed_hex)
    if not r then
        return nil
    end
    local h, s, l = rgb01_to_hsl(r, g, b)
    s = clamp01(math.max(0.45, math.min(s, 0.65)))

    local focus_l = (theme_name == "light") and 0.72 or 0.30
    local container_l = (theme_name == "light") and 0.88 or 0.24

    local fr, fg, fb = hsl_to_rgb01(h, s, focus_l)
    local cr, cg, cb = hsl_to_rgb01(h, s * 0.40, container_l)

    local focus = mk_color(fr, fg, fb)
    local container = mk_color(cr, cg, cb)

    return {
        button = {
            BUTTON_FOCUS = focus
        },
        select = {
            SELECT_FOCUS = focus
        },
        listitem = {
            ITEM_FOCUS = focus
        },
        checkbox = {
            CHECKBOX_FOCUS = focus,
            CHECKBOX_INDICATOR_BG = focus
        },
        keyboard = {
            KEY_FOCUS = focus
        }
    }
end

function theme.create(theme_name, muos_accent)
    theme_name = theme_name or "dark"
    muos_accent = muos_accent ~= false -- default to true
    current_theme_name = theme_name
    muos_accent_enabled = muos_accent

    -- Select theme file based on dark/light and muOS accent on/off
    local filename
    if theme_name == "light" then
        filename = muos_accent and "theme_light.ini" or "theme_light_classic.ini"
    else
        filename = muos_accent and "theme.ini" or "theme_classic.ini"
    end

    local self = config.new("theme", filename)
    setmetatable(self, theme)
    self:init()

    self._material_overrides = nil
    if muos_accent_enabled then
        local mode = tostring(user_config_instance:read("main", "accentMode") or "muos"):lower()
        local src = user_config_instance:read("main", "accentSource") or "muos"
        local custom = user_config_instance:read("main", "customAccent") or "cbaa0f"
        local seed
        if mode == "custom" or tostring(src):lower() == "custom" then
            seed = custom
        else
            seed = self:read("button", "BUTTON_FOCUS") or self:read("listitem", "ITEM_FOCUS") or "cbaa0f"
        end
        self._material_overrides = build_material_overrides(seed, theme_name)
    end
    return self
end

function theme:init()
    if self:load() then
        log.write("Loaded theme config: " .. current_theme_name .. " (muOS accent: " .. tostring(muos_accent_enabled) ..
                      ")")
    else
        log.write("Failed to load theme config")
    end
end

function theme:read_color(section, key, fallback)
    if self._material_overrides and self._material_overrides[section] and self._material_overrides[section][key] then
        return self._material_overrides[section][key]
    end
    
    self._color_cache = self._color_cache or {}
    local cache_key = section .. "_" .. key
    if self._color_cache[cache_key] then
        return self._color_cache[cache_key]
    end
    
    local color = self:read(section, key)
    local result
    if not color then
        result = utils.hex(fallback or "#000000")
    else
        result = utils.hex_v(color)
    end
    
    self._color_cache[cache_key] = result
    return result
end

function theme:read_number(section, key, fallback)
    local number = self:read(section, key)
    return number and tonumber(number) or fallback
end

function theme:get_current_name()
    return current_theme_name
end

function theme:is_muos_accent()
    return muos_accent_enabled
end

-- Singleton instances
user_config_instance = user_config.create("config.ini")
skyscraper_config_instance = skyscraper_config.create("skyscraper_config.ini")

-- Load theme based on saved preferences
local saved_theme = user_config_instance:read("main", "theme") or "dark"
local saved_mode = tostring(user_config_instance:read("main", "accentMode") or ""):lower()
local muos_on
if saved_mode == "off" then
    muos_on = false
elseif saved_mode == "muos" or saved_mode == "custom" then
    muos_on = true
else
    local saved_muos = user_config_instance:read("main", "muosAccent")
    muos_on = saved_muos ~= "0" -- Default to true
end
local theme_instance = theme.create(saved_theme, muos_on)

-- Proxy object that always points to the current theme_instance
local proxy_theme = setmetatable({}, {
    __index = function(t, k)
        return theme_instance[k]
    end
})

local exports = {
    user_config = user_config_instance,
    skyscraper_config = skyscraper_config_instance,
    theme = proxy_theme -- Export the proxy instead of the instance
}

function exports.reload_theme(theme_name, muos_accent)
    -- Update the internal instance; the proxy will see the new one
    theme_instance = theme.create(theme_name, muos_accent)
    -- Clear the color cache on the proxy object so colors recalculate for the new theme
    proxy_theme._color_cache = nil
    return theme_instance
end

return exports

