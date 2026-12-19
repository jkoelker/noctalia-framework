--!nonstrict

local hardware = require("./hardware.luau")
local model = noctalia.string.trim(noctalia.readFile("/sys/class/dmi/id/product_name") or "")
local desktop = hardware.isDesktop(model)
local laptop12 = model:match("^Laptop 12") ~= nil
local laptop16 = model:match("^Laptop 16") ~= nil
local tr = noctalia.tr

-- An upgraded 13 can still have the original mainboard's product name.
local haptic = model:match("^Laptop 13 Pro") ~= nil
    or (noctalia.readFile("/proc/bus/input/devices") or ""):find("093A:1343 Touchpad", 1, true) ~= nil
local function hapticTouchpadEnabled()
    return haptic or noctalia.getConfig("force_haptic_touchpad") == true
end

local state = {
    readings = {}, pending = {}, errors = {}, requested = {},
    model = model,
    hapticTouchpad = hapticTouchpadEnabled(),
}
local nextRefresh = 0
local pendingRefresh = false
local pendingDiagnostic
local busy = false
local activeControl
local pendingControls = {}
local dispatch
local polkitPolicy = "/usr/share/polkit-1/actions/io.github.jkoelker.noctalia-framework.policy"

local function polkitAvailable()
    return noctalia.fileExists(polkitPolicy) and noctalia.commandExists("pkexec")
end

local function toolPath(access)
    local override = noctalia.getConfig("tool_path")
    if type(override) == "string" and override ~= "" then
        return if override:sub(1, 1) == "/" and not override:find("\0", 1, true)
            and noctalia.commandExists(override) then override else nil
    end

    local path = (noctalia.getenv("PATH") or "") .. ":/usr/bin:/usr/sbin:/usr/local/bin:/usr/local/sbin:/bin:/sbin"
    if access ~= "direct" then
        -- Keep the packaged path used by the Polkit policy and existing sudo rules.
        path = "/usr/bin:/usr/sbin:" .. path
    end
    for directory in path:gmatch("[^:]+") do
        if directory:sub(1, 1) == "/" then
            local candidate = directory:gsub("/+$", "") .. "/framework_tool"
            if noctalia.commandExists(candidate) then
                return candidate
            end
        end
    end
end

local function readSettings()
    local configuredDriver = noctalia.getConfig("driver")
    local driver = if configuredDriver == "cros-ec" or configuredDriver == "portio" then configuredDriver else "auto"
    local access = noctalia.getConfig("access")
    if access ~= "sudo" and access ~= "direct" and access ~= "polkit" then
        access = if polkitAvailable() then "polkit" else "direct"
    end
    return driver, access, toolPath(access)
end

local function command(driver, access, path, args)
    local argv = if access == "polkit" then { "pkexec", "--disable-internal-agent", path }
        elseif access == "sudo" then { "sudo", "-n", "--", path }
        else { path }
    if driver ~= "auto" then
        table.insert(argv, "--driver")
        table.insert(argv, driver)
    end
    for _, arg in ipairs(args) do
        table.insert(argv, arg)
    end
    return argv
end

local function run(args, callback, driver, access, path)
    if driver == nil then
        driver, access, path = readSettings()
    end
    local smartBattery = args[1] == "--smartbattery"
    local stylus = args[1] == "--stylus-battery"
    if access == "polkit" then
        if not polkitAvailable() then
            callback(nil, tr("error.polkit_missing"))
            return
        end
        -- Noctalia cannot stop a root process that is waiting for a pen.
        if stylus then
            callback(nil, tr("error.stylus_polkit"))
            return
        end
    end
    if not path then
        callback(nil, tr("ui.no_tool"))
        return
    end
    local argv = command(driver, access, path, args)
    if smartBattery then
        -- script -c receives a shell command; preserve each argument literally.
        for index, arg in ipairs(argv) do
            argv[index] = "'" .. arg:gsub("'", "'\\''") .. "'"
        end
        argv = { "/bin/sh", "-c", [[printf '\n' | SHELL=/bin/sh script -q -e -E never -c "$1" /dev/null]],
            "framework-smart-battery", table.concat(argv, " ") }
    end
    local started = noctalia.runAsync(argv, function(result)
        local out = noctalia.string.trim(result.stdout or "")
        local err = noctalia.string.trim(result.stderr or "")
        if smartBattery then
            -- sudo may emit terminal session markers into the PTY.
            out = out:gsub("\27%][^\7\27]*\27\\", ""):gsub("\27%][^\7\27]*\7", "")
            out = out:gsub("^Enter unseal key[^\r\n]*[\r\n]*", "")
            out = noctalia.string.trim(out)
        end
        -- Some framework_tool EC errors are logged while the process exits 0.
        local detail = err:match("(%[ERROR%][^\r\n]*)") or out:match("(%[ERROR%][^\r\n]*)")
            or out:match("^(Failed to[^\r\n]*)")
        if stylus and (result.timedOut or result.exitCode == 124 or result.exitCode == 137) then
            callback(nil, tr("error.stylus_timeout"))
        elseif result.timedOut then
            callback(nil, tr("error.timeout"))
        elseif access == "polkit" and (result.exitCode == 126 or result.exitCode == 127) then
            callback(nil, if err ~= "" then err else tr("error.polkit_denied"), true)
        elseif args[1] == "--power" and result.exitCode == 1 and out:find("AC is:", 1, true) then
            -- A missing battery sets exit status 1 even with a valid AC report.
            callback(out)
        elseif detail and ((args[1] == "--audio-card-info" and detail:find("No Framework Audio Cards detected", 1, true))
            or (args[1] == "--nvidia" and detail:find("Nvidia, device not found", 1, true))) then
            callback("")
        elseif args[1] == "--versions" and detail and result.exitCode == 0 and out:find("Firmware", 1, true) then
            -- Missing optional devices must not hide the rest of the firmware inventory.
            callback(out, nil, nil, detail)
        elseif result.exitCode ~= 0 or detail then
            callback(nil, detail or (err ~= "" and err) or (out ~= "" and out)
                or tr("error.exit_code", { code = tostring(result.exitCode) }))
        else
            callback(out)
        end
    end, if smartBattery then 14000 else 5000)
    if not started then
        callback(nil, tr("error.start"))
    end
end

local function publish()
    noctalia.state.set("snapshot", state)
end

local function percent(text, pattern, min)
    local value = tonumber(text:match(pattern))
    return if value and value >= min and value <= 100 then value else nil
end

local function parseThermal(text)
    local fans, sensors = {}, {}
    local namedFans = {
        ["APU Fan"] = { 0, "fan.apu" },
        ["Left Fan"] = { 0, "fan.left" },
        ["Right Fan"] = { 1, "fan.right" },
        ["Front Fan"] = { 1, "fan.front" },
        ["Third Fan"] = { 2, "fan.third" },
    }
    for line in text:gmatch("[^\r\n]+") do
        local name, rpm, suffix = line:match("^%s*(.-):%s*(%d+)%s+RPM(.*)$")
        if name then
            local known = namedFans[name]
            local number = name:match("^Fan (%d+)$")
            local key = if known then known[2] elseif number then "fan.numbered" else nil
            local label = key and tr(key, { number = number })
            table.insert(fans, {
                name = if label and label ~= key then label else name,
                id = if known then known[1] else tonumber(number),
                rpm = tonumber(rpm),
                stalled = suffix:find("Stalled", 1, true) ~= nil,
            })
        else
            local sensor, temp = line:match("^%s*(.-):%s*(-?%d+)%s+C%s*$")
            if sensor then
                table.insert(sensors, { name = sensor, temp = tonumber(temp) })
            end
        end
    end
    if #fans > 0 or #sensors > 0 then
        return { fans = fans, sensors = sensors }
    end
end

local reads = {
    thermal = { "--thermal", parseThermal },
    charge = { "--charge-limit", function(text) return percent(text, "Maximum%s+(%d+)%%", 0) end },
    keyboard = { "--kblight", function(text) return percent(text, "Keyboard backlight:%s*(%d+)%%", 0) end },
    button = { "--fp-brightness", function(text)
        local value = percent(text, "Brightness:%s*(%d+)%%", 0)
        if value then
            return { value = value, level = text:match("Requested:%s*([^\r\n]+)") }
        end
    end },
    power = { "--power", function(text)
        local battery = percent(text, "Charge level:%s*(%d+)%%", 0)
            or percent(text, "Battery SoC:%s*(%d+)%%", 0)
        local ac = text:match("AC is:[ \t]*([^\r\n]+)")
        if battery or ac then
            return { battery = battery, ac = ac }
        end
    end },
}

local function read(key, done, driver, access, path)
    local spec = reads[key]
    run({ spec[1] }, function(output, err)
        local value = output and spec[2](output)
        local previous = state.readings[key]
        local unsupported = err and (err:find("EC Response Code: InvalidCommand", 1, true)
            or err:find("EC Response Code: InvalidParameter", 1, true))
        state.readings[key] = {
            value = value,
            error = if value ~= nil then nil else err or tr("error.no_reading"),
            unsupported = unsupported ~= nil,
            last = if not value and previous then previous.value or previous.last else nil,
            updatedAt = if value ~= nil then os.time() else previous and previous.updatedAt,
        }
        done(value)
    end, driver, access, path)
end

local function finishOperation()
    busy = false
    if activeControl then
        local slot = hardware.slot(activeControl.action, activeControl.fan)
        if state.pending[slot] == activeControl then
            state.pending[slot] = nil
            state.errors[slot] = if activeControl.error then activeControl else nil
        end
        activeControl = nil
    end
    publish()
    if #pendingControls > 0 then
        dispatch(table.remove(pendingControls, 1))
    end
end

local function failure(message)
    if activeControl then
        activeControl.error = message
        if activeControl.nonce then return end
    else
        state.touchscreenError = message
    end
    noctalia.notifyError(if desktop then "Framework Desktop" else "Framework Laptop", message)
end

local inhibitPath
local seenTouchscreen = false
local appliedDefault
local nextTouchscreenScan = 0

local function touchscreenChoicePath()
    local dir, err = noctalia.pluginDataDir()
    if not dir then
        failure(err)
        return
    end
    return dir .. "/touchscreen"
end

local function saveTouchscreenChoice(value)
    local path = touchscreenChoicePath()
    if path then
        local saved, err = noctalia.writeFile(path, value)
        if not saved then failure(err) end
    end
end

local function refreshTouchscreen()
    local value = noctalia.string.trim(inhibitPath and noctalia.readFile(inhibitPath) or "")
    state.touchscreen = if value == "0" then "on" elseif value == "1" then "off" else nil
end

local function writeTouchscreen(value, remember, done)
    local function complete(err)
        if err then
            failure(err)
        else
            state.touchscreenError = nil
            if laptop12 then state.requested.touchscreen = value end
            if remember then saveTouchscreenChoice(value) end
        end
        done()
    end
    if laptop12 then
        run({ "--touchscreen-enable", tostring(value == "on") }, function(_, err)
            complete(err)
        end)
        return
    end

    local function verify(result)
        refreshTouchscreen()
        if not result or result.exitCode ~= 0 then
            complete(tr("error.touchscreen_access"))
        elseif state.touchscreen ~= value then
            complete(tr("error.verify_setting"))
        else
            complete()
        end
    end
    local started = noctalia.runAsync({ "/bin/sh", "-c", [[printf '%s\n' "$1" > "$2"]],
        "framework-touchscreen", if value == "on" then "0" else "1", inhibitPath }, verify, 5000)
    if not started then
        verify(nil)
    end
end

local function applyTouchscreenDefault(done)
    local mode = noctalia.getConfig("touchscreen_default") or "unchanged"
    if mode == appliedDefault then
        done()
        return
    end
    -- Apply once per device or preference change, never on ordinary refreshes.
    appliedDefault = mode
    local target = mode
    if mode == "remember" then
        local path = touchscreenChoicePath()
        target = path and noctalia.readFile(path)
    end
    if (target == "on" or target == "off") and target ~= state.touchscreen then
        writeTouchscreen(target, false, done)
    else
        done()
    end
end

local function updateTouchscreen(discover, done)
    if desktop or laptop16 then
        done()
        return
    elseif laptop12 then
        -- framework_tool can set touch input but cannot report its state.
        state.touchscreen = "unknown"
    else
        refreshTouchscreen()
    end
    if state.touchscreen then
        applyTouchscreenDefault(done)
        return
    end
    -- A known screen can return at a different path. Panel refreshes must
    -- neither reset the retry deadline nor trigger a scan on every tick.
    if not discover and not inhibitPath then
        local retry = seenTouchscreen or (noctalia.getConfig("touchscreen_default") or "unchanged") ~= "unchanged"
        if not retry or os.time() < nextTouchscreenScan then
            done()
            return
        end
    end

    -- Dry-run lists paths without sending events. Check BUS_I2C (0018)
    -- here because the legacy udev rule also permits external touchscreens.
    inhibitPath = nil
    state.touchscreenDisconnected = seenTouchscreen
    appliedDefault = nil
    nextTouchscreenScan = os.time() + (noctalia.getConfig("refresh_interval") or 15)
    local started = noctalia.runAsync({
        "udevadm", "trigger", "--dry-run", "--verbose", "--subsystem-match=input",
        "--sysname-match=input[0-9]*", "--property-match=ID_INPUT_TOUCHSCREEN=1",
    }, function(result)
        if result.exitCode == 0 then
            for path in result.stdout:gmatch("[^\r\n]+") do
                if path:match("^/sys/devices/.+/input%d+$")
                    and noctalia.string.trim(noctalia.readFile(path .. "/id/bustype") or "") == "0018" then
                    inhibitPath = path .. "/inhibited"
                    refreshTouchscreen()
                    if state.touchscreen then
                        seenTouchscreen = true
                        state.touchscreenDisconnected = false
                        applyTouchscreenDefault(done)
                        return
                    end
                    inhibitPath = nil
                end
            end
        end
        done()
    end, 5000)
    if not started then
        done()
    end
end

local function refresh(discover)
    local keys = { "thermal" }
    if not desktop then
        table.insert(keys, "charge")
        table.insert(keys, "power")
        table.insert(keys, "button")
    end
    local driver, access, path = readSettings()
    busy = true
    if discover then
        state.refreshing = true
        publish()
    end
    local function complete()
        state.refreshing = false
        state.accessError = nil
        local anyReading = false
        for _, reading in pairs(state.readings) do
            if reading.value ~= nil then anyReading = true; break end
        end
        if not anyReading then state.accessError = state.readings.thermal.error end
        state.readingsUpdatedAt = os.time()
        nextRefresh = state.readingsUpdatedAt + (noctalia.getConfig("refresh_interval") or 15)
        finishOperation()
    end
    local function step(index)
        if index > #keys then
            updateTouchscreen(discover, complete)
            return
        end
        read(keys[index], function()
            step(index + 1)
        end, driver, access, path)
    end
    -- The Laptop 16 keyboard is a separate USB device. On the 12 the
    -- replaceable input deck, not the mainboard generation, determines lighting.
    local function start()
        if not desktop and not laptop16 and (not laptop12 or state.keyboardController) then
            table.insert(keys, "keyboard")
        else
            state.readings.keyboard = nil
        end
        step(1)
    end
    if laptop12 and (discover or state.keyboardController == nil) then
        run({ "--stm32-kbd-info" }, function(output, err)
            if output then
                state.keyboardController = output:find("Firmware:", 1, true) ~= nil
            elseif err and err:find("Not detected", 1, true) then
                state.keyboardController = false
            end
            start()
        end, driver, access, path)
    else
        start()
    end
end

local diagnostics = {
    power = "--power",
    smart_battery = "--smartbattery",
    thresholds = "--thermalget",
    sensors = "--sensors",
    privacy = "--privacy",
    usb = "--pdports-chromebook",
    usb_legacy = "--pdports",
    firmware = "--versions",
    features = "--features",
    deck = "--inputdeck",
    bay = "--expansion-bay",
    intrusion = "--intrusion",
    stylus = "--stylus-battery",
    expansion_display = "--dp-hdmi-info",
    expansion_audio = "--audio-card-info",
    expansion_gpu = "--nvidia",
    keyboard_controller = "--stm32-kbd-info",
    system = "--sysinfo",
}

local function batteryReport(device, text)
    local fields = {}
    for key, value in text:gmatch("POWER_SUPPLY_([A-Z_]+)=([^\r\n]+)") do
        fields[key] = value
    end
    if fields.TYPE ~= "Battery" or fields.PRESENT == "0" then
        return nil
    end
    local lines = { device }
    local function add(label, value)
        if value and value ~= "" then
            table.insert(lines, label .. ": " .. value)
        end
    end
    local function measure(key, unit)
        local value = tonumber(fields[key])
        return if value then string.format("%.2f %s", value / 1000000, unit) else nil
    end
    add("Manufacturer", fields.MANUFACTURER)
    add("Model", fields.MODEL_NAME)
    add("Chemistry", fields.TECHNOLOGY)
    add("Status", fields.STATUS)
    add("Charge level", fields.CAPACITY and (fields.CAPACITY .. "%"))
    add("Charge cycles", fields.CYCLE_COUNT)
    local quantity, unit = "CHARGE", "Ah"
    if fields.ENERGY_FULL or fields.ENERGY_FULL_DESIGN then
        quantity, unit = "ENERGY", "Wh"
    end
    add("Remaining capacity", measure(quantity .. "_NOW", unit))
    add("Full capacity", measure(quantity .. "_FULL", unit))
    add("Design capacity", measure(quantity .. "_FULL_DESIGN", unit))
    local full = tonumber(fields[quantity .. "_FULL"])
    local design = tonumber(fields[quantity .. "_FULL_DESIGN"])
    if full and design and design > 0 then
        add("Full vs. design capacity", string.format("%.1f%%", full / design * 100))
    end
    add("Voltage", measure("VOLTAGE_NOW", "V"))
    add("Current", measure("CURRENT_NOW", "A"))
    add("Power", measure("POWER_NOW", "W"))
    return table.concat(lines, "\n")
end

local function readBatteryReport(done)
    local root = "/sys/class/power_supply"
    local devices = noctalia.listDir(root) or {}
    table.sort(devices)
    local reports = {}
    local function step(index)
        local device = devices[index]
        if not device then
            if #reports == 0 then
                done(nil, tr("error.linux_battery"))
            else
                done(table.concat(reports, "\n\n"))
            end
            return
        end
        local queued = noctalia.readFileAsync(root .. "/" .. device .. "/uevent", function(text)
            local report = text and batteryReport(device, text)
            if report then
                table.insert(reports, report)
            end
            step(index + 1)
        end)
        if not queued then
            done(nil, tr("error.queue_battery"))
        end
    end
    step(1)
end

local function integer(value, min, max)
    local n = tonumber(value)
    if n and n >= min and n <= max and n % 1 == 0 then
        return n
    end
end

local function available(key)
    return state.readings[key] and state.readings[key].value
end

local function write(args, key, expected)
    local driver, access, path = readSettings()
    busy = true
    run(args, function(_, err, denied)
        if denied then
            failure(err)
            finishOperation()
            return
        end
        -- Refresh even after errors: the device may have accepted a write
        -- before the tool failed to read it back.
        read(key, function(value)
            local actual = value
            if key == "button" and value then
                actual = if type(expected) == "string" then value.level else value.value
            end
            if err then
                failure(err)
            elseif key == "button" and value and type(expected) == "string" and not value.level then
                -- EC v0 reports a percentage but not the requested preset.
                state.requested["button-level"] = activeControl.value
            elseif actual ~= expected then
                failure(tr("error.verify_setting"))
            end
            finishOperation()
        end, driver, access, path)
    end, driver, access, path)
end

local function writeOnly(args)
    busy = true
    run(args, function(_, err)
        if err then
            failure(err)
        else
            state.requested[activeControl.action] = activeControl.value
        end
        finishOperation()
    end)
end

local function setTouchpad(action, value)
    local n = integer(value, 0, 100)
    if action == "haptic" and n and n % 25 == 0 then
        writeOnly({ "--haptic-intensity", tostring(n) })
    elseif action == "click-force" and (value == "low" or value == "medium" or value == "high") then
        writeOnly({ "--click-force", value })
    end
end

local function setTouchscreen(value)
    if value ~= "on" and value ~= "off" then
        return
    end
    if not laptop12 then
        refreshTouchscreen()
        if not state.touchscreen then
            return
        end
    end
    busy = true
    writeTouchscreen(value, noctalia.getConfig("touchscreen_default") == "remember", finishOperation)
end

local function setFan(action, value, fan)
    local auto = action == "auto"
    local isDuty = action == "fan-duty"
    local speed = not auto and integer(value, 1, if isDuty then 100 else 65535)
    local thermal = available("thermal")
    -- Global Auto is also the recovery path when telemetry is unavailable.
    if not auto and (not speed or not thermal or #thermal.fans == 0) then return end
    local args = { if auto then "--autofanctrl" elseif isDuty then "--fansetduty" else "--fansetrpm" }
    if fan ~= nil then
        for _, entry in ipairs(thermal and thermal.fans or {}) do
            if entry.id == fan then
                table.insert(args, tostring(fan))
                break
            end
        end
        if #args == 1 then return end
    end
    if not auto then table.insert(args, tostring(speed)) end
    busy = true
    run(args, function(_, err)
        if err then
            failure(tr(if auto then "error.fan_auto" else "error.fan_override", { error = err }))
        else
            local request = { action = action, value = speed or nil }
            local all = hardware.slot(action)
            state.requested[all] = if fan == nil then request else nil
            state.errors[all] = nil
            local known = thermal or (state.readings.thermal and state.readings.thermal.last)
            for _, entry in ipairs(known and known.fans or {}) do
                if entry.id ~= nil and (fan == nil or entry.id == fan) then
                    local slot = hardware.slot(action, entry.id)
                    state.requested[slot] = request
                    state.errors[slot] = nil
                end
            end
        end
        nextRefresh = 0
        finishOperation()
    end)
end

local function diagnose(key)
    busy = true
    local previous = state.diagnostic
    state.diagnostic = if previous and previous.key == key then table.clone(previous) else { key = key }
    state.diagnostic.loading = true
    publish()
    local function complete(output, err, note)
        local empty = not err and (output == nil or output == "")
        state.diagnostic = {
            key = key,
            text = if empty then tr("ui.no_report_data") else err or output,
            empty = empty,
            failed = err ~= nil,
            note = note,
            updatedAt = os.time(),
        }
        finishOperation()
    end
    if key == "battery" then
        readBatteryReport(complete)
    elseif key == "smart_battery" then
        run({ diagnostics[key] }, function(output, err)
            if output and output ~= "" then
                complete(output)
            else
                readBatteryReport(function(linuxReport)
                    if linuxReport then
                        complete(linuxReport, nil, tr("ui.linux_battery_fallback"))
                    else
                        complete(nil, err or tr("error.no_battery"))
                    end
                end)
            end
        end)
    else
        run({ diagnostics[key] }, function(output, err, _, note)
            complete(output, err, note)
        end)
    end
end

local function handle(action, value, fan, nonce)
    if action == "refresh-auto" then
        if not busy and #pendingControls == 0 and not pendingRefresh and not pendingDiagnostic
            and os.time() < nextRefresh then
            refresh()
        end
        return
    end
    if action == "refresh" then
        if busy then
            pendingRefresh = true
        else
            refresh(true)
        end
        return
    end
    if (action == "diagnostic" or action == "diagnostic-auto") and (value == "battery" or diagnostics[value]) then
        if value ~= "battery" and not hardware.reports(model, state.keyboardController)[value] then
            if action == "diagnostic" then
                state.diagnostic = { key = value, text = tr("ui.not_supported"), failed = true, updatedAt = os.time() }
                publish()
            end
            return
        end
        if action == "diagnostic-auto" then
            -- Automatic reads are opportunistic and never replace a queued selection.
            if value ~= "stylus" and not busy and #pendingControls == 0 and not pendingDiagnostic and not pendingRefresh then
                diagnose(value)
            end
            return
        end
        if busy then
            pendingDiagnostic = value
        else
            pendingDiagnostic = nil
            diagnose(value)
        end
        return
    end
    local request = { action = action, value = value, fan = fan, nonce = nonce }
    local slot = hardware.slot(action, fan)
    local last = pendingControls[#pendingControls]
    if nonce and last and last.nonce and last == state.pending[slot] then
        pendingControls[#pendingControls] = request
    elseif busy then
        table.insert(pendingControls, request)
    end
    state.pending[slot] = request
    state.errors[slot] = nil
    publish()
    if not busy then dispatch(request) end
end

dispatch = function(request)
    activeControl = request
    local action, value, fan = request.action, request.value, request.fan
    if action == "auto" or action == "fan-duty" or action == "fan-rpm" then
        setFan(action, value, fan)
    elseif action == "charge" and available("charge") and integer(value, 25, 100) then
        write({ "--charge-limit", tostring(tonumber(value)) }, "charge", tonumber(value))
    elseif action == "keyboard" and available("keyboard") and integer(value, 0, 100) then
        write({ "--kblight", tostring(tonumber(value)) }, "keyboard", tonumber(value))
    elseif action == "button" and available("button") and available("button").level and integer(value, 0, 100) then
        write({ "--fp-brightness", tostring(tonumber(value)) }, "button", tonumber(value))
    elseif action == "button-level" and available("button") then
        local levels = { auto = "Auto", ["ultra-low"] = "UltraLow", low = "Low", medium = "Medium", high = "High" }
        if levels[value] then
            write({ "--fp-led-level", value }, "button", levels[value])
        end
    elseif action == "touchscreen" then
        setTouchscreen(value)
    elseif state.hapticTouchpad and (action == "haptic" or action == "click-force") then
        setTouchpad(action, value)
    end
    if not busy and activeControl == request then
        if request.nonce then failure(tr("ui.unavailable")) end
        finishOperation()
    end
end

noctalia.state.watch("command", function(request)
    if type(request) == "table" then
        handle(request.action, request.value, request.fan, request.nonce)
    end
end)

function onIpc(event, payload)
    handle(event, payload)
end

function update()
    if busy then
        return
    end
    if pendingDiagnostic then
        local key = pendingDiagnostic
        pendingDiagnostic = nil
        diagnose(key)
    elseif pendingRefresh then
        pendingRefresh = false
        refresh(true)
    elseif os.time() >= nextRefresh then
        refresh()
    end
end

function onConfigChanged()
    local enabled = hapticTouchpadEnabled()
    if state.hapticTouchpad ~= enabled then
        state.hapticTouchpad = enabled
        publish()
    end
    handle("refresh")
end

noctalia.setUpdateInterval(1000)
refresh(true)
