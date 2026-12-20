require("globals")
local parser = require("lib.parser")
local log = require("lib.log")
local channels = require("lib.backend.channels")
local pprint = require("lib.pprint")
local utils = require("helpers.utils")
local wifi = require("helpers.wifi")
local socket = require("socket")
local configs = require("helpers.config")
local user_config = configs.user_config

-- Helper to check if offline mode is enabled
local function is_offline_mode()
    return (user_config:read("main", "offlineMode") == "1")
end

-- Helper to read configured fetch DB auto-save batch size from disk
local function get_fetch_batch_size()
    pcall(user_config.load, user_config)
    local raw = user_config:read("main", "fetchBatchSize")
    local val = tonumber(raw or "")
    if not val then
        return 6
    end
    if val < 0 then
        return 0
    end
    return math.floor(val)
end

local function log_version(output)
    if not output then
        log.write("Failed to run Skyscraper")
        return
    end

    for _, line in ipairs(output) do
        -- Attempt to parse errors
        local _, err = parser.parse(line)
        if err then
            log.write("Failed to start Skyscraper: " .. err, "skyscraper")
            break
        end

        -- Check for version pattern in the line
        local version = line:match("(%d+%.%d+%.%d+)")
        if version then
            log.write(string.format("Skyscraper version: %s\n", version))
            break
        end
    end
end

local function emit_ready(game, platform, input_folder, skipped)
    channels.SKYSCRAPER_GAME_QUEUE:push({
        game = game,
        platform = platform,
        input_folder = input_folder,
        skipped = skipped
    })
end

local function run_fetch_command(cmd, current_platform, input_folder, op, game_override, batch_offset, batch_count, total_games)
    local stderr_to_stdout = " 2>&1"
    local output = io.popen("nice -n 19 " .. cmd .. stderr_to_stdout)
    if not output then
        log.write("Failed to run Skyscraper")
        channels.SKYSCRAPER_OUTPUT:push({
            data = {},
            error = "Failed to run Skyscraper",
            loading = false
        })
        return false, false, true, false
    end

    local parsed = false
    local retriable_error = false
    local fatal_error = false
    local aborted = false
    local line_count = 0
    local games_emitted = 0

    for line in output:lines() do
        line_count = line_count + 1

        -- Abort check every line
        local abort_sig = channels.SKYSCRAPER_ABORT:pop()
        if abort_sig and (abort_sig == true or abort_sig.abort) then
            aborted = true
            log.write("[fetch] Abort signal received, killing process")
            channels.SKYSCRAPER_OUTPUT:push({
                log = "[fetch] Aborted by user"
            })
            if output then
                pcall(output.close, output)
                output = nil
            end
            os.execute("killall -9 Skyscraper Skyscraper.aarch64 2>/dev/null")
            break
        end

        -- Check network connection
        if not is_offline_mode() and not wifi.is_connected() then
            aborted = true
            log.write("Network disconnected during scraping")
            channels.SKYSCRAPER_OUTPUT:push({
                log = "[fetch] Network disconnected. Stopping scrape.",
                error = "Network disconnected",
                loading = false
            })
            if output then
                pcall(output.close, output)
                output = nil
            end
            os.execute("killall -9 Skyscraper Skyscraper.aarch64 2>/dev/null")
            break
        end

        line = utils.strip_ansi_colors(line)

        -- Adjust per-batch #cur/batch_count progress to global #idx/total_games progress
        if total_games and batch_count and total_games > batch_count then
            line = line:gsub("^(%s*)#(%d+)/(%d+)", function(ws, cur_str, tot_str)
                local cur_num = tonumber(cur_str)
                local tot_num = tonumber(tot_str)
                if cur_num and tot_num and tot_num >= 1 and tot_num <= batch_count and cur_num >= 0 and cur_num <= tot_num then
                    local adjusted = math.min(total_games, (batch_offset or 0) + cur_num)
                    return string.format("%s#%d/%d", ws, adjusted, total_games)
                end
                return ws .. "#" .. cur_str .. "/" .. tot_str
            end)
        end

        -- Filter repetitive startup/shutdown boilerplate logs in multi-batch mode
        local is_boilerplate = false
        if total_games and total_games > 1 then
            local offset = batch_offset or 0
            local batch_end = offset + (batch_count or 1)
            if offset > 0 and (
                line:find("Running Skyscraper") or
                line:find("Fetching limits for user") or
                line:find("Setting threads to") or
                line:find("Adjusting to .* threads") or
                line:find("Forcing .* thread") or
                line:find("Looking for optional") or
                line:find("Starting scraping run") or
                line:find("Sit back, relax")
            ) then
                is_boilerplate = true
            end
            if batch_end < total_games and (
                line:find("Resource gathering run completed") or
                line:find("And here are some neat stats") or
                line:find("Total completion time") or
                line:find("Average search match") or
                line:find("Average entry completeness") or
                line:find("Total number of games") or
                line:find("Successfully processed games") or
                line:find("Skipped games") or
                line:find("Writing quick id xml") or
                line:find("resources to cache, please wait")
            ) then
                is_boilerplate = true
            end
        end

        -- RUNNING TASK; PUSH OUTPUT
        if (op == "update" or op == "import") and not is_boilerplate then
            channels.TASK_OUTPUT:push({
                output = line,
                error = nil
            })
        end

        local res, error, skipped, rtype = parser.parse(line)
        if res == nil and (error == nil or error == "") and line:match("^%s*#%d+/%d+") then
            res = line
            rtype = "log"
        end
        if res ~= nil or error then
            parsed = true
        end
        if res ~= nil then
            if not is_boilerplate or rtype == "game" then
                log.write(string.format("[fetch] %s", line), "skyscraper")
                channels.SKYSCRAPER_OUTPUT:push({
                    log = string.format("[fetch] %s", line)
                })
            end
            if rtype == "game" then
                games_emitted = games_emitted + 1
                emit_ready(res, current_platform, input_folder, skipped)
            end
        end

        if res == nil and (error == nil or error == "") and not is_boilerplate then 
            log.write(string.format("[fetch:raw] %s", line), "skyscraper") 
        end

        if error ~= nil and error ~= "" then
            log.write("ERROR: " .. error, "skyscraper")
            channels.SKYSCRAPER_OUTPUT:push({
                data = {},
                error = error,
                loading = false
            })
            if error:lower():find("invalid/empty json") then
                retriable_error = true
            else
                fatal_error = true
            end
            break
        end
    end

    if output then
        pcall(output.close, output)
        output = nil
    end

    -- For single-game scrape runs, if process ended without emitting a game result,
    -- emit a skipped event so UI/state does not hang indefinitely.
    local game_name = game_override
    if game_name and game_name ~= "none" and games_emitted == 0 and not aborted then
        emit_ready(game_name, current_platform, input_folder, true)
    end

    return (not aborted and not fatal_error), aborted, fatal_error, retriable_error
end

while true do
    -- Demand a table with command, platform, type, and game from SKYSCRAPER_INPUT
    local input_data = channels.SKYSCRAPER_INPUT:demand()

    -- Check for exit signal to terminate thread gracefully
    if input_data.exit then
        log.write("[fetch] Exit signal received, terminating thread")
        break
    end

    -- Extract the command, platform, type, and game
    local command = input_data.command
    local current_platform = input_data.platform
    local input_folder = input_data.input_folder
    local op = input_data.op

    log.write("Starting Skyscraper, please wait...")

    -- Check network connection
    if not is_offline_mode() and not wifi.is_connected() then
        log.write("Network disconnected, aborting scrape")
        channels.SKYSCRAPER_OUTPUT:push({
            log = "[fetch] Network disconnected. Please connect to a network and try again.",
            error = "Network not connected",
            loading = false
        })
    else
        if current_platform then
            channels.SKYSCRAPER_OUTPUT:push({
                log = "[fetch] Starting Skyscraper for \"" .. current_platform .. "\", please wait..."
            })
        end

        log.write(string.format("Running command: %s", command))
        log.write(string.format("Platform: %s | Game: %s", current_platform or "none", input_data.game or "none"))

        -- Log API/network context
        if command:find("screenscraper") then
            log.write("[fetch] Using ScreenScraper API - network delays or rate limits may occur")
        end

        if current_platform and current_platform ~= "none" then
            channels.SKYSCRAPER_OUTPUT:push({
                log = string.format("[fetch] Starting platform %s", current_platform),
                platform_started = current_platform
            })
        end

        -- Special command: version check
        if input_data.version then
            local output = io.popen("nice -n 19 " .. command .. " 2>&1")
            if output then
                local result = output:read("*a")
                pcall(output.close, output)
                local lines = utils.split(result, "\n")
                log_version(lines)
            end
        else
            -- Check if include_from file is provided with multiple ROMs to scrape
            local include_file = command:match('%-%-includefrom "([^"]+)"')
            local rom_list = {}
            if include_file then
                local f = io.open(include_file, "r")
                if f then
                    for rom_line in f:lines() do
                        rom_line = rom_line:gsub("^%s*(.-)%s*$", "%1")
                        if rom_line ~= "" then
                            table.insert(rom_list, rom_line)
                        end
                    end
                    f:close()
                end
            end

            local aborted = false
            local batch_size = get_fetch_batch_size()

            if #rom_list > 1 and batch_size >= 1 and batch_size < #rom_list then
                local total_batches = math.ceil(#rom_list / batch_size)
                if batch_size == 1 then
                    log.write(string.format("[fetch] Auto-saving DB per game for %d games in platform '%s'", #rom_list, current_platform or "none"))
                else
                    log.write(string.format("[fetch] Fetching %d games in %d batches of up to %d for platform '%s'",
                        #rom_list, total_batches, batch_size, current_platform or "none"))
                end

                local temp_batch_include = "/tmp/scrappy_fetch_batch.txt"
                local all_completed = true
                local batch_idx = 0

                for start_idx = 1, #rom_list, batch_size do
                    batch_idx = batch_idx + 1
                    local end_idx = math.min(start_idx + batch_size - 1, #rom_list)
                    local batch_count = end_idx - start_idx + 1
                    local batch_offset = start_idx - 1

                    -- Abort check before starting each batch
                    local abort_sig = channels.SKYSCRAPER_ABORT:pop()
                    if abort_sig and (abort_sig == true or abort_sig.abort) then
                        aborted = true
                        all_completed = false
                        break
                    end
                    if not is_offline_mode() and not wifi.is_connected() then
                        aborted = true
                        all_completed = false
                        log.write("Network disconnected during scraping")
                        channels.SKYSCRAPER_OUTPUT:push({
                            log = "[fetch] Network disconnected. Stopping scrape.",
                            error = "Network disconnected",
                            loading = false
                        })
                        break
                    end

                    -- Write batch ROMs to temporary include file
                    local bf, berr = io.open(temp_batch_include, "w")
                    if not bf then
                        log.write("[fetch] Failed to write batch include file: " .. tostring(berr))
                        channels.SKYSCRAPER_OUTPUT:push({
                            log = "[fetch] Failed to prepare fetch batch.",
                            error = "Failed to write temporary fetch batch file",
                            loading = false
                        })
                        all_completed = false
                        break
                    end
                    for i = start_idx, end_idx do
                        bf:write(rom_list[i] .. "\n")
                    end
                    bf:close()

                    -- Replace includefrom parameter with the batch include file
                    local batch_cmd = command:gsub('%-%-includefrom "[^"]+"', function()
                        return string.format('--includefrom "%s"', temp_batch_include)
                    end)
                    local game_override = (batch_count == 1) and rom_list[start_idx] or nil

                    local _, was_aborted, was_fatal, was_retriable = run_fetch_command(
                        batch_cmd, current_platform, input_folder, op, game_override, batch_offset, batch_count, #rom_list
                    )

                    if was_aborted or was_fatal or was_retriable then
                        if was_aborted then
                            aborted = true
                        end
                        all_completed = false
                        break
                    end

                    if end_idx < #rom_list then
                        local save_msg = string.format("[fetch] Auto-saved DB cache (%d/%d games)", end_idx, #rom_list)
                        log.write(save_msg, "skyscraper")
                        channels.SKYSCRAPER_OUTPUT:push({
                            log = save_msg
                        })
                    end
                end

                pcall(os.remove, temp_batch_include)
                if include_file and include_file:match("^/tmp/scrappy_fetch_") then
                    pcall(os.remove, include_file)
                end

                if current_platform and not aborted and all_completed then
                    channels.SKYSCRAPER_OUTPUT:push({
                        log = string.format("[fetch] Platform %s completed", current_platform)
                    })
                end
            else
                -- Single batch, single game, or full-folder command: run directly
                if #rom_list > 1 then
                    log.write(string.format("[fetch] Running single pass for %d games in platform '%s' (batch size: %d)",
                        #rom_list, current_platform or "none", batch_size))
                end
                local game_override = (#rom_list == 1) and rom_list[1] or input_data.game
                local batch_count = (#rom_list > 0) and #rom_list or 1
                local total_games = (#rom_list > 0) and #rom_list or 1

                local _, was_aborted, was_fatal, was_retriable = run_fetch_command(
                    command, current_platform, input_folder, op, game_override, 0, batch_count, total_games
                )

                if include_file and include_file:match("^/tmp/scrappy_fetch_") then
                    pcall(os.remove, include_file)
                end

                if current_platform and not was_aborted and not was_fatal and not was_retriable then
                    channels.SKYSCRAPER_OUTPUT:push({
                        log = string.format("[fetch] Platform %s completed", current_platform)
                    })
                end
            end
        end
    end
end

function love.threaderror(thread, errorstr)
    print(errorstr)
    log.write(errorstr)
end
