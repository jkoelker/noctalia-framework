--!nonstrict

local summarizeDiagnostic = require("./diagnostics.luau")
local sensorName = require("./thermal_sensors.luau")
local tr = noctalia.tr

local snapshot = noctalia.state.get("snapshot") or {}
local tab = "controls"
local selectedReport = 1
local showRaw = false
local panelOpen = false
local lastDiagnosticRequest = 0
local lastControlsRequest = 0
local drafts = {}
local pendingSliders = {}
local pendingLedMode
local fanId
local showFanCustom = false
local showTemperatures = false
local editLedCustom = false
local sequence = 0

local diagnostics = {
    "smart_battery", "thresholds", "power", "usb", "firmware", "sensors", "privacy", "intrusion",
    "features", "system", "keyboard_controller", "deck", "bay", "expansion_gpu",
    "expansion_display", "expansion_audio", "stylus", "usb_legacy",
}

local function send(action, value, fan)
    sequence += 1
    local nonce = tostring(noctalia.nowMs()) .. ":" .. sequence
    noctalia.state.set("command", {
        action = action, value = value, fan = fan,
        nonce = nonce,
    })
    return nonce
end

local function requestDiagnostic(automatic)
    lastDiagnosticRequest = os.time()
    send(if automatic then "diagnostic-auto" else "diagnostic", diagnostics[selectedReport])
end

local function label(text, color)
    return ui.label({ text = text, fontSize = 13, color = color or "on_surface", maxLines = 3 })
end

local function caption(text)
    return label(text, "on_surface_variant")
end

local function button(text, callback, enabled, selected, glyph, variant)
    return ui.button({
        text = text, onClick = callback, enabled = enabled ~= false,
        selected = selected == true, glyph = glyph, variant = variant,
    })
end

local function iconButton(key, glyph, tooltip, callback)
    return ui.button({ key = key, glyph = glyph, tooltip = tooltip, variant = "ghost", onClick = callback })
end

local function section(title, children, detail)
    local heading = ui.label({ text = title, fontSize = 16, fontWeight = "bold", flexGrow = detail and 1 or 0 })
    if detail then
        heading = ui.row({ gap = 10, align = "center" }, {
            heading,
            ui.label({ text = detail, fontSize = 11, color = "on_surface_variant", textAlign = "right" }),
        })
    end
    table.insert(children, 1, heading)
    return ui.column({ gap = 8, padding = 12, radius = 10, fill = "surface_container" }, children)
end

local function reading(key)
    local data = (snapshot.readings or {})[key]
    if data then
        return data.value, data.error
    end
    return nil, tr("ui.waiting")
end

local render

local function metricRow(title, value, color)
    return ui.row({ gap = 8, align = "center", justify = "space_between" }, {
        label(title), label(value, color),
    })
end

local function slider(key, min, max, initial, unit, commit, current)
    local pending = pendingSliders[key]
    local value = drafts[key] or (pending and pending.value) or math.clamp(initial, min, max)
    return ui.row({ gap = 10, align = "center" }, {
        ui.slider({
            key = key, min = min, max = max, step = 1, value = value,
            flexGrow = 1,
            onChange = function(raw)
                local nextValue = tonumber(raw)
                if nextValue == nil or nextValue == value then
                    return
                end
                drafts[key] = nextValue
                render()
            end,
            onDragEnd = function()
                local requested = drafts[key]
                drafts[key] = nil
                if requested ~= nil and requested ~= (pending and pending.value or current) then
                    local nonce = commit(requested)
                    pendingSliders[key] = { nonce = nonce, value = requested }
                end
                render()
            end,
        }),
        ui.label({ text = if key == "keyboard" and value == 0 then tr("ui.off") else tostring(value) .. unit, minWidth = 44 }),
    })
end

local function battery()
    local limit, err = reading("charge")
    local power = reading("power")
    local level = if power and power.battery then power.battery .. "%" else tr("ui.unavailable")
    local body = {
        ui.row({ gap = 12 }, {
            ui.column({ gap = 3, flexGrow = 1 }, { caption(tr("ui.battery_level")), label(level) }),
            ui.column({ gap = 3, flexGrow = 1 }, {
                caption(tr("ui.charge_limit")), label(if limit ~= nil then limit .. "%" else tr("ui.unavailable")),
            }),
        }),
    }
    if limit ~= nil then
        local presets = {}
        for _, value in ipairs({ 60, 80, 100 }) do
            table.insert(presets, button(value .. "%", function()
                if limit ~= value then
                    drafts.charge = nil
                    pendingSliders.charge = nil
                    send("charge", value)
                end
            end, true, limit == value))
        end
        table.insert(body, ui.row({ gap = 8 }, presets))
        table.insert(body, slider("charge", 25, 100, limit, "%", function(value)
            return send("charge", value)
        end, limit))
    else
        table.insert(body, caption(tr("ui.read_error", { label = tr("ui.charge_limit"), error = err })))
    end
    local ac = power and power.ac
    local powerStatus = if ac == "connected" then tr("ui.ac_connected")
        elseif ac == "not connected" then tr("ui.ac_disconnected") else ac
    return section(tr("ui.battery_charging"), body, powerStatus)
end

local function temperatureControls(thermal)
    local collapsedByDefault = noctalia.getConfig("collapse_temperatures") == true
    local body = {}
    if collapsedByDefault then
        table.insert(body, button(tr(if showTemperatures then "ui.hide_temperatures" else "ui.show_temperatures"), function()
            showTemperatures = not showTemperatures
            render()
        end, true, false, if showTemperatures then "chevron-up" else "chevron-down", "ghost"))
    else
        table.insert(body, label(tr("ui.temperatures")))
    end
    if not collapsedByDefault or showTemperatures then
        for _, sensor in ipairs(thermal.sensors) do
            table.insert(body, metricRow(sensorName(snapshot.model, sensor.name), sensor.temp .. " °C"))
        end
    end
    return ui.column({ gap = 6 }, body)
end

local function fans()
    local thermal, err = reading("thermal")
    local auto = button(tr("ui.auto"), function() send("auto") end, true, snapshot.firmwareRequested, "automatic-gearbox")
    local body = {}
    if not thermal then
        table.insert(body, caption(tr("ui.read_error", { label = tr("ui.cooling"), error = err })))
        table.insert(body, auto)
        return section(tr("ui.cooling"), body)
    end

    for _, fan in ipairs(thermal.fans) do
        local speed = if fan.stalled then tr("ui.stalled") else fan.rpm .. " RPM"
        table.insert(body, metricRow(fan.name, speed, if fan.stalled then "error" else nil))
    end
    if #thermal.sensors > 0 then
        table.insert(body, temperatureControls(thermal))
    end
    local manual = snapshot.manual
    if #thermal.fans > 0 then
        if #thermal.fans > 1 then
            local targets = {
                button(tr("ui.all_fans"), function()
                    fanId = nil
                    drafts.duty = nil
                    pendingSliders.duty = nil
                    render()
                end, true, fanId == nil),
            }
            for _, fan in ipairs(thermal.fans) do
                if fan.id ~= nil then
                    local id = fan.id
                    table.insert(targets, button(fan.name, function()
                        fanId = id
                        drafts.duty = nil
                        pendingSliders.duty = nil
                        render()
                    end, true, fanId == id))
                end
            end
            table.insert(body, ui.row({ gap = 6 }, targets))
        end
        local duty = if manual and manual.action == "fan-duty" and manual.fan == fanId then manual.value else nil
        local function setDuty(value)
            drafts.duty = nil
            return send("fan-duty", value, fanId)
        end
        local presets = { auto }
        for _, value in ipairs({ 40, 60, 80, 100 }) do
            table.insert(presets, button(value .. "%", function()
                pendingSliders.duty = nil
                setDuty(value)
            end, true, duty == value))
        end
        table.insert(body, ui.row({ gap = 8 }, presets))
        local collapseCustom = noctalia.getConfig("collapse_custom_fan_controls") ~= false
        if collapseCustom then
            table.insert(body, button(tr(if showFanCustom then "ui.hide_custom_fan" else "ui.show_custom_fan"), function()
                showFanCustom = not showFanCustom
                drafts.duty = nil
                render()
            end, true, false, if showFanCustom then "chevron-up" else "chevron-down", "ghost"))
        end
        if not collapseCustom or showFanCustom then
            table.insert(body, label(tr("ui.custom_duty")))
            table.insert(body, slider("duty", 1, 100, duty or 70, "%", setDuty, duty))
            table.insert(body, label(tr("ui.exact_rpm")))
            table.insert(body, ui.input({
                key = "rpm", placeholder = tr("ui.rpm_placeholder"), value = drafts.rpm or "",
                onChange = function(value)
                    drafts.rpm = value
                end,
                onSubmit = function(value)
                    local rpm = tonumber(value)
                    if rpm and rpm >= 1 and rpm <= 65535 and rpm % 1 == 0 then
                        send("fan-rpm", rpm, fanId)
                    else
                        noctalia.notifyError("Framework Laptop", tr("ui.rpm_error"))
                    end
                end,
            }))
        end
    else
        table.insert(body, auto)
    end
    return section(tr("ui.cooling"), body)
end

local function lighting()
    local keyboard, keyboardError = reading("keyboard")
    local powerButton, buttonError = reading("button")
    local body = {}
    if keyboard ~= nil then
        table.insert(body, label(tr("ui.keyboard")))
        table.insert(body, slider("keyboard", 0, 100, keyboard, "%", function(value)
            return send("keyboard", value)
        end, keyboard))
    else
        table.insert(body, caption(tr("ui.read_error", { label = tr("ui.keyboard"), error = keyboardError })))
    end
    if powerButton then
        local modes = {
            { "auto", "ui.auto", "Auto" }, { "ultra-low", "ui.ultra_low", "UltraLow" },
            { "low", "ui.low", "Low" }, { "medium", "ui.medium", "Medium" }, { "high", "ui.high", "High" },
            { "custom", "ui.custom", "Custom" },
        }
        local options, current = {}, nil
        for index, mode in ipairs(modes) do
            options[index] = tr(mode[2])
            if powerButton.level == mode[3] then
                current = index
            end
        end
        table.insert(body, metricRow(tr("ui.power_led"), powerButton.value .. "%", "on_surface_variant"))
        local custom = if pendingLedMode then false else editLedCustom or powerButton.level == "Custom"
        table.insert(body, ui.select({
            key = "led-mode", options = options, placeholder = tr("ui.choose_led"),
            selectedIndex = if custom then #modes - 1 elseif pendingLedMode then pendingLedMode.index
                elseif current then current - 1 else nil,
            onChange = function(index)
                local choice = tonumber(index)
                local mode = choice and modes[choice + 1]
                if not mode then return end
                drafts.button = nil
                pendingSliders.button = nil
                editLedCustom = mode[1] == "custom"
                if editLedCustom then
                    pendingLedMode = nil
                elseif pendingLedMode or powerButton.level ~= mode[3] then
                    pendingLedMode = { index = choice, nonce = send("button-level", mode[1]) }
                end
                render()
            end,
        }))
        if custom then
            table.insert(body, slider("button", 0, 100, powerButton.value, "%", function(value)
                return send("button", value)
            end, if powerButton.level == "Custom" then powerButton.value else nil))
        end
    else
        table.insert(body, caption(tr("ui.read_error", { label = tr("ui.power_led"), error = buttonError })))
    end
    return section(tr("ui.lighting"), body)
end

local function touchscreen()
    local controls = { ui.label({ text = tr("ui.touchscreen"), fontSize = 16, fontWeight = "bold", flexGrow = 1 }) }
    for _, value in ipairs({ "on", "off" }) do
        table.insert(controls, button(tr("ui." .. value), function()
            send("touchscreen", value)
        end, true, snapshot.touchscreen == value))
    end
    return ui.row({ gap = 8, align = "center", padding = 12, radius = 10, fill = "surface_container" }, controls)
end

local function touchpad()
    local forceLabels = { low = "ui.light", medium = "ui.medium", high = "ui.firm" }
    local intensities, forces = {}, {}
    local function intensityLabel(value)
        return if value == 0 then tr("ui.off") else value .. "%"
    end
    for _, value in ipairs({ 0, 25, 50, 75, 100 }) do
        table.insert(intensities, button(intensityLabel(value), function() send("haptic", value) end))
    end
    for _, force in ipairs({ "low", "medium", "high" }) do
        table.insert(forces, button(tr(forceLabels[force]), function() send("click-force", force) end))
    end
    local body = {
        metricRow(tr("ui.click_force"), tr("ui.default", { value = tr("ui.medium") }), "on_surface_variant"),
        ui.row({ gap = 6 }, forces),
        metricRow(tr("ui.feedback"), tr("ui.default", { value = "50%" }), "on_surface_variant"),
        ui.row({ gap = 6 }, intensities),
    }
    return section(tr("ui.touchpad"), body)
end

local function rawReport(result)
    local lines = {}
    -- Each line can wrap independently, and blank lines preserve the report's sections.
    for line in (result.text:gsub("\r\n", "\n") .. "\n"):gmatch("(.-)\n") do
        if line == "" then
            table.insert(lines, ui.spacer({ height = 6 }))
        else
            table.insert(lines, label(line, if result.failed then "error" else nil))
        end
    end
    return { ui.column({ gap = 3, padding = 12, radius = 10, fill = "surface_container" }, lines) }
end

local function summaryCard(card, title)
    local body = {}
    if card.columns then
        local columns = {}
        for _, metric in ipairs(card.columns) do
            table.insert(columns, ui.column({ gap = 3, flexGrow = 1 }, {
                caption(metric[1]),
                ui.label({ text = metric[2], fontSize = 14, fontWeight = "medium" }),
            }))
        end
        body = { ui.row({ gap = 10, align = "start" }, columns) }
        for _, note in ipairs(card.notes or {}) do
            table.insert(body, label(note.text, if note.issue then "error" else "on_surface_variant"))
        end
    else
        for _, metric in ipairs(card.rows) do
            table.insert(body, ui.row({ gap = 10, align = "center", justify = "space_between" }, {
                caption(metric[1]),
                ui.label({ text = metric[2], fontSize = 13, maxLines = 3, maxWidth = 270, textAlign = "right" }),
            }))
        end
    end
    return section(title, body, if title ~= card.title then card.title else nil)
end

local function reportSummary(key, result)
    if result.failed then
        return { section(tr("ui.report_unavailable"), { label(result.text:gsub("^%[ERROR%]%s*", ""), "error") }) }
    end
    local summary = {}
    for _, card in ipairs(summarizeDiagnostic(key, result.text)) do
        local title = if key == "thresholds" then sensorName(snapshot.model, card.title) else card.title
        table.insert(summary, summaryCard(card, title))
    end
    if #summary == 0 then
        local empty = {
            expansion_display = "ui.no_display_card",
            expansion_audio = "ui.no_audio_card",
            expansion_gpu = "ui.no_expansion_gpu",
            stylus = "ui.no_stylus",
        }
        local message = tr("ui.no_summary")
        if result.empty then
            message = tr(empty[key] or "ui.no_report_data")
        elseif not result.text:find("\n", 1, true) then
            message = result.text
        end
        table.insert(summary, section(tr("ui.report_overview"), { caption(message) }))
    end
    return summary
end

local function diagnosticsView()
    local key = diagnostics[selectedReport]
    local reportOptions = {}
    for index, report in ipairs(diagnostics) do
        reportOptions[index] = tr("report." .. report)
    end
    local result = snapshot.diagnostic
    local detail = { caption(tr("ui.reading")) }
    local current = result and result.key == key
    local ready = current and result.text ~= nil
    if ready then
        detail = if showRaw then rawReport(result) else reportSummary(key, result)
        if result.note then
            table.insert(detail, 1, caption(result.note))
        end
    end

    return ui.column({ key = "diagnostics", flexGrow = 1, gap = 10 }, {
        ui.row({ gap = 8, align = "center" }, {
            ui.select({
                options = reportOptions, selectedIndex = selectedReport - 1, flexGrow = 1,
                onChange = function(index)
                    local choice = tonumber(index)
                    if choice and diagnostics[choice + 1] and choice + 1 ~= selectedReport then
                        selectedReport = choice + 1
                        showRaw = false
                        render()
                        requestDiagnostic(false)
                    end
                end,
            }),
            ui.button({
                key = "report-format", text = tr(if showRaw then "ui.summary" else "ui.raw"),
                glyph = if showRaw then "list-details" else "code",
                enabled = ready == true,
                onClick = function()
                    showRaw = not showRaw
                    render()
                end,
            }),
            iconButton("report-refresh", "refresh", tr(if current and result.loading then "ui.refreshing_report" else "ui.refresh_report"),
                function()
                    if not (current and result.loading) then
                        requestDiagnostic(false)
                    end
                end),
        }),
        ui.scroll({
            key = "report-" .. key .. (if showRaw then "-raw" else ""), flexGrow = 1, gap = 8,
        }, detail),
    })
end

render = function()
    local content = {
        ui.row({ gap = 8, align = "center" }, {
            ui.glyph({ name = "device-laptop", size = 24, color = "primary" }),
            ui.label({ text = "Framework Laptop", fontSize = 18, fontWeight = "bold", flexGrow = 1 }),
            iconButton("close", "x", tr("ui.close"), function() panel.close() end),
        }),
        ui.row({ gap = 8 }, {
            button(tr("ui.controls"), function() tab = "controls"; render() end, true, tab == "controls", "adjustments-horizontal"),
            button(tr("ui.diagnostics"), function()
                if tab ~= "diagnostics" then
                    tab = "diagnostics"
                    render()
                    requestDiagnostic(false)
                end
            end, true, tab == "diagnostics", "activity"),
            ui.spacer({ flexGrow = 1 }),
            if tab == "controls" then iconButton("controls-refresh", "refresh", tr("ui.refresh_readings"), function()
                send("refresh")
            end) else nil,
        }),
    }
    if tab == "controls" then
        local body = { battery() }
        if snapshot.touchscreen then
            table.insert(body, touchscreen())
        end
        table.insert(body, fans())
        table.insert(body, lighting())
        if snapshot.hapticTouchpad then
            table.insert(body, touchpad())
        end
        table.insert(content, ui.scroll({ key = "controls", flexGrow = 1, gap = 10 }, body))
    else
        table.insert(content, diagnosticsView())
    end
    panel.render(ui.column({ flexGrow = 1, gap = 10 }, content))
end

noctalia.state.watch("snapshot", function(value)
    snapshot = value or {}
    local completed = snapshot.completedControls or {}
    for key, pending in pairs(pendingSliders) do
        local action = if key == "duty" then "fan-duty" else key
        if completed[action] == pending.nonce then
            pendingSliders[key] = nil
        end
    end
    if pendingLedMode and completed["button-level"] == pendingLedMode.nonce then
        pendingLedMode = nil
    end
    if panelOpen then
        render()
    end
end)

function onOpen(context)
    panelOpen = true
    if context == "diagnostics" then
        tab = "diagnostics"
    end
    drafts = {}
    pendingSliders = {}
    pendingLedMode = nil
    fanId = nil
    showFanCustom = false
    showTemperatures = false
    editLedCustom = false
    render()
    if tab == "diagnostics" then
        requestDiagnostic(false)
    else
        send("refresh")
    end
end

function onConfigChanged()
    showFanCustom = false
    showTemperatures = false
    render()
end

function onClose()
    panelOpen = false
end

function update()
    if not panelOpen then
        return
    end
    local interval = noctalia.getConfig("diagnostic_refresh_interval") or 2
    if tab == "controls" then
        local lastRefresh = math.max(lastControlsRequest, snapshot.readingsUpdatedAt or 0)
        if os.time() >= lastRefresh + interval then
            lastControlsRequest = os.time()
            send("refresh-auto")
        end
        return
    end
    local lastRefresh = lastDiagnosticRequest
    local result = snapshot.diagnostic
    local key = diagnostics[selectedReport]
    if key == "stylus" then
        return
    end
    if result and result.key == key then
        lastRefresh = math.max(lastRefresh, result.updatedAt or 0)
    end
    if os.time() >= lastRefresh + interval then
        requestDiagnostic(true)
    end
end

panel.setWantsSecondTicks(true)
