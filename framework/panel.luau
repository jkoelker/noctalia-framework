--!nonstrict

local hardware = require("./hardware.luau")
local sensorName = require("./thermal_sensors.luau")
local widgets = require("./widgets.luau")
local makeReports = require("./reports.luau")
local tr = noctalia.tr
local label, caption, button = widgets.label, widgets.caption, widgets.button
local iconButton, section = widgets.iconButton, widgets.section
local snapshot = noctalia.state.get("snapshot") or {}
local tab = "controls"
local panelOpen = false
local lastControlsRequest = 0
local drafts = {}
local fanId, rpmError, editLedCustom
local showFanCustom, showTemperatures, showDetails
local sequence = 0
local render

local function send(action, value, fan)
    sequence += 1
    noctalia.state.set("command", {
        action = action, value = value, fan = fan,
        nonce = tostring(noctalia.nowMs()) .. ":" .. sequence,
    })
end

local reports = makeReports(send, function() render() end)

local function switchTab(nextTab, report)
    if tab == nextTab then return end
    tab = nextTab
    if tab == "diagnostics" then
        reports.open(report)
    else
        reports.close()
    end
    render()
end

local function refresh()
    lastControlsRequest = os.time()
    send("refresh")
end

local function row(children)
    return ui.row({ gap = 8, align = "center" }, children)
end

local function metric(title, value, color)
    return row({
        ui.label({ text = title, fontSize = 13, flexGrow = 1, maxLines = 0, color = "on_surface_variant" }),
        ui.label({ text = value, fontSize = 14, fontWeight = "medium", color = color or "on_surface",
            textAlign = "right", maxWidth = 230, maxLines = 0 }),
    })
end

local function hint(text, error)
    local color = if error then "error" else "on_surface_variant"
    return row({ ui.glyph({ name = if error then "alert-triangle" else "info-circle", size = 16, color = color }),
        ui.label({ text = text, color = color, flexGrow = 1, fontSize = 12, maxLines = 0 }) })
end

local function choice(text, selected, callback)
    return ui.button({ text = text, tooltip = text, fontSize = 13, controlSize = "sm", flexGrow = 1,
        glyph = if selected then "check" else nil, selected = selected, onClick = callback })
end

local modes = {
    { "auto", "ui.auto", "Auto" }, { "ultra-low", "ui.ultra_low", "UltraLow" },
    { "low", "ui.low", "Low" }, { "medium", "ui.medium", "Medium" }, { "high", "ui.high", "High" },
    { "custom", "ui.custom", "Custom" },
}
local forces = { low = "ui.light", medium = "ui.medium", high = "ui.firm" }

local function display(action, value)
    if action == "button-level" then
        for _, mode in ipairs(modes) do
            if mode[1] == value then return tr(mode[2]) end
        end
    elseif action == "touchscreen" then return tr("ui." .. value)
    elseif action == "click-force" then return tr(forces[value])
    elseif action == "auto" then return tr("ui.auto")
    elseif action == "fan-rpm" then return value .. " RPM"
    elseif (action == "keyboard" or action == "haptic") and value == 0 then return tr("ui.off") end
    return value .. "%"
end

local function feedback(body, slot)
    local pending = snapshot.pending[slot]
    local failed = snapshot.errors[slot]
    if pending then
        table.insert(body, caption(tr("ui.applying", { value = display(pending.action, pending.value) })))
    elseif failed then
        table.insert(body, row({
            ui.label({ text = failed.error, fontSize = 12, color = "error", flexGrow = 1, maxLines = 0 }),
            button(tr("ui.retry"), function() send(failed.action, failed.value, failed.fan) end, true, false, "refresh"),
        }))
    end
end

local function lastRequest(action)
    local value = snapshot.requested[action]
    return value ~= nil and tr("ui.last_request", { value = display(action, value) }) or nil
end

local function readError(body, data, name)
    if data.last ~= nil then
        table.insert(body, caption(tr("ui.stale", { time = hardware.timestamp(data.updatedAt) })))
    end
    if not snapshot.accessError then
        table.insert(body, hint(tr("ui.read_error", { label = name, error = data.error }), true))
    end
end

-- Only the drag is local. The service owns queued requests, including changes
-- submitted while another write is being verified or the panel is closed.
local function slider(body, action, title, low, current, fan, presets)
    local slot = hardware.slot(action, fan)
    local pending = snapshot.pending[slot]
    local target = if pending and pending.action == action then pending.value else current
    local value = drafts[slot] or target
    local shown = if pending and current ~= nil and not drafts[slot] then current else value
    table.insert(body, metric(title, if shown then display(action, shown) else "—"))
    if presets then table.insert(body, row(presets)) end
    table.insert(body, ui.slider({
        key = slot .. "-slider", min = low, max = 100, step = 1,
        value = math.clamp(value or low, low, 100), controlSize = "sm",
        onChange = function(raw)
            local nextValue = tonumber(raw)
            if nextValue ~= nil and nextValue ~= value then
                drafts[slot] = nextValue
                render()
            end
        end,
        onDragEnd = function()
            local requested = drafts[slot]
            drafts[slot] = nil
            if requested ~= nil and requested ~= target then send(action, requested, fan) end
            render()
        end,
    }))
end

local function battery()
    local charge, power = snapshot.readings.charge, snapshot.readings.power
    local info = power.value or power.last
    local ac = info and info.ac
    local status = if ac == "connected" then tr("ui.ac_connected") elseif ac == "not connected" then tr("ui.ac_disconnected") else ac
    local level = info and info.battery
    local body = { row({
        ui.label({ text = if level then level .. "%" else "—", fontSize = 21, fontWeight = "bold" }),
        caption(tr("ui.battery_level")),
        if level then ui.progress({ progress = level / 100, track = "outline_variant", height = 7, radius = 4, flexGrow = 1 })
            else ui.spacer({ flexGrow = 1 }),
        iconButton("battery-report", "activity", tr("ui.diagnostics"), function() switchTab("diagnostics", "smart_battery") end),
    }) }
    if not power.value then readError(body, power, tr("ui.battery_level")) end
    if charge.value ~= nil then
        local presets = {}
        local pending = snapshot.pending.charge
        local target = drafts.charge or (pending and pending.value) or charge.value
        for _, value in ipairs({ 60, 80, 100 }) do
            table.insert(presets, choice(value .. "%", target == value, function()
                drafts.charge = nil
                -- Even the last measured preset can reverse a write in flight.
                send("charge", value)
            end))
        end
        table.insert(body, ui.separator({}))
        slider(body, "charge", tr("ui.charge_limit"), 25, charge.value, nil, presets)
        table.insert(body, row({ caption("25%"), ui.spacer({ flexGrow = 1 }), caption("100%") }))
    elseif not charge.unsupported then
        if charge.last then table.insert(body, metric(tr("ui.charge_limit"), charge.last .. "%")) end
        readError(body, charge, tr("ui.charge_limit"))
    end
    feedback(body, "charge")
    return section(tr("ui.battery_charging"), body, status, "battery")
end

local function fanTargets(fans)
    local names, ids = { tr("ui.all_fans") }, {}
    local selected = 1
    for _, fan in ipairs(fans) do
        if fan.id ~= nil then
            table.insert(names, fan.name)
            ids[#names] = fan.id
            if fanId == fan.id then selected = #names end
        end
    end
    local function select(index)
        if fanId ~= ids[index] then
            drafts[hardware.slot("fan-duty", fanId)] = nil
            fanId, rpmError, drafts.rpm = ids[index], nil, nil
            render()
        end
    end
    if #names == 1 then return nil end
    if #fans > 2 then
        return ui.select({ key = "fan-target", options = names, selectedIndex = selected - 1, controlSize = "sm",
            onChange = function(index) select(tonumber(index) + 1) end })
    end
    local choices = {}
    for i, name in ipairs(names) do
        table.insert(choices, choice(name, i == selected, function() select(i) end))
    end
    return row(choices)
end

local function customFan(body, request, target)
    local slot = hardware.slot("fan-duty", target)
    local duty = request and request.action == "fan-duty" and request.value or nil
    slider(body, "fan-duty", tr("ui.custom_duty"), 1, duty, target)
    local function apply(text)
        local rpm = tonumber(text)
        if rpm and rpm >= 1 and rpm <= 65535 and rpm % 1 == 0 then
            rpmError = nil
            send("fan-rpm", rpm, target)
        else
            rpmError = tr("ui.rpm_error")
        end
        render()
    end
    table.insert(body, row({ label(tr("ui.target_rpm")), ui.input({
        key = slot .. "-rpm", placeholder = "RPM", value = drafts.rpm or "", flexGrow = 1, controlSize = "sm",
        onChange = function(text)
            drafts.rpm = text
            if rpmError then rpmError = nil; render() end
        end,
        onSubmit = apply,
    }), button(tr("ui.apply"), function() apply(drafts.rpm or "") end) }))
    if rpmError then table.insert(body, hint(rpmError, true)) end
    table.insert(body, hint(tr("ui.manual_warning")))
end

local function fans()
    local data = snapshot.readings.thermal
    local thermal = data.value or data.last
    local body = {}
    local multiple = thermal and #thermal.fans > 1
    local all = snapshot.requested["fan:all"]
    local status = tr("ui.mode_unknown")
    if all then
        status = if all.action == "auto" then tr("ui.auto_requested") else tr("ui.last_request", { value = hardware.fanValue(all) })
    end
    if not data.value then readError(body, data, tr("ui.cooling")) end
    local hasTarget = false
    for _, fan in ipairs(thermal and thermal.fans or {}) do
        if fan.id == fanId then hasTarget = true end
        local speed = if fan.stalled then tr("ui.stalled") else fan.rpm .. " RPM"
        table.insert(body, metric(fan.name, speed, if fan.stalled then "error" else nil))
        if multiple and fan.id ~= nil then
            local slot = hardware.slot("fan-duty", fan.id)
            local last = snapshot.requested[slot]
            if not all and last then
                status = nil
                table.insert(body, caption(tr("ui.last_request", { value = hardware.fanValue(last) })))
            end
            feedback(body, slot)
        end
    end
    if fanId ~= nil and (not hasTarget or not multiple) then
        fanId, drafts.rpm, rpmError = nil, nil, nil
    end
    local target = fanId
    if multiple or not data.value or #thermal.fans == 0 then
        table.insert(body, button(tr("ui.restore_auto"), function() send("auto") end, true, false, "automatic-gearbox"))
    end
    feedback(body, "fan:all")
    if data.value and #thermal.fans > 0 then
        if multiple then
            local targets = fanTargets(thermal.fans)
            if targets then table.insert(body, targets) end
        end
        local slot = hardware.slot("fan-duty", target)
        local request = snapshot.pending[slot] or snapshot.requested[slot]
        local presets = {}
        if not multiple or target ~= nil then
            table.insert(presets, choice(tr("ui.auto"), request ~= nil and request.action == "auto", function()
                send("auto", nil, target)
            end))
        end
        for _, value in ipairs({ 40, 60, 80, 100 }) do
            local selected = request ~= nil and request.action == "fan-duty" and request.value == value
            table.insert(presets, choice(value .. "%", selected, function() send("fan-duty", value, target) end))
        end
        table.insert(body, row(presets))
        table.insert(body, button(tr(if showFanCustom then "ui.hide_custom_fan" else "ui.custom_speed"), function()
            showFanCustom = not showFanCustom
            render()
        end, true, false, if showFanCustom then "chevron-up" else "chevron-down", "ghost"))
        if showFanCustom then customFan(body, request, target) end
    end
    if thermal and #thermal.sensors > 0 then
        local cpu = hardware.cpu(thermal)
        local text = tr("ui.temperatures")
        if cpu and not showTemperatures then text ..= " · CPU " .. cpu.temp .. " °C" end
        table.insert(body, ui.separator({}))
        table.insert(body, button(text, function()
            showTemperatures = not showTemperatures
            render()
        end, true, false, if showTemperatures then "chevron-up" else "chevron-down", "ghost"))
        if showTemperatures then
            for _, sensor in ipairs(thermal.sensors) do
                table.insert(body, metric(sensorName(snapshot.model, sensor.name), sensor.temp .. " °C"))
            end
        end
    end
    return section(tr("ui.cooling"), body, status, "propeller")
end

local function lighting()
    local keyboard, led = snapshot.readings.keyboard, snapshot.readings.button
    local body = {}
    if keyboard and not keyboard.unsupported then
        if keyboard.value then
            slider(body, "keyboard", tr("ui.keyboard"), 0, keyboard.value)
        else
            if keyboard.last then table.insert(body, metric(tr("ui.keyboard"), display("keyboard", keyboard.last))) end
            readError(body, keyboard, tr("ui.keyboard"))
        end
        feedback(body, "keyboard")
    end
    if led and not led.unsupported then
        if #body > 0 then table.insert(body, ui.separator({})) end
        local power = led.value
        if power then
            local pending = snapshot.pending.button
            local preset = pending and pending.action == "button-level" and pending.value
            local custom = power.level and not preset and (editLedCustom or power.level == "Custom")
            local options, selected = {}, nil
            for index, mode in ipairs(modes) do
                if mode[1] ~= "custom" or power.level then
                    table.insert(options, tr(mode[2]))
                    if (preset and preset == mode[1]) or (not preset and power.level == mode[3]) then selected = index - 1 end
                end
            end
            table.insert(body, metric(tr("ui.power_led"), power.value .. "%"))
            table.insert(body, ui.select({
                key = "led-mode", options = options, placeholder = tr("ui.choose_led"), controlSize = "sm",
                selectedIndex = if custom then #options - 1 else selected,
                onChange = function(index)
                    local mode = modes[tonumber(index) + 1]
                    editLedCustom = mode[1] == "custom"
                    drafts.button = nil
                    if not editLedCustom then send("button-level", mode[1]) end
                    render()
                end,
            }))
            if custom then
                slider(body, "button", tr("ui.custom"), 0, power.value)
            elseif not power.level and lastRequest("button-level") then
                table.insert(body, caption(lastRequest("button-level")))
            end
        else
            if led.last then table.insert(body, metric(tr("ui.power_led"), led.last.value .. "%")) end
            readError(body, led, tr("ui.power_led"))
        end
        feedback(body, "button")
    end
    if #body > 0 then return section(tr("ui.lighting"), body, nil, "bulb") end
end

local function touchscreen()
    local body = {}
    if snapshot.touchscreen then
        local choices = {}
        for _, value in ipairs({ "on", "off" }) do
            table.insert(choices, choice(tr("ui." .. value), snapshot.touchscreen == value, function()
                send("touchscreen", value)
            end))
        end
        table.insert(body, row(choices))
        if snapshot.touchscreen == "unknown" then
            local last = lastRequest("touchscreen")
            if last then table.insert(body, caption(last)) end
            table.insert(body, hint(tr("ui.write_only")))
        end
        local default = noctalia.getConfig("touchscreen_default") or "unchanged"
        local key = if default == "off" or default == "on" then "ui." .. default else "settings.touchscreen_" .. default
        table.insert(body, metric(tr("settings.touchscreen_default"), tr(key)))
    else
        table.insert(body, hint(tr("ui.disconnected")))
    end
    if snapshot.touchscreenError then table.insert(body, hint(snapshot.touchscreenError, true)) end
    feedback(body, "touchscreen")
    return section(tr("ui.touchscreen"), body, nil, "hand-finger")
end

local function touchpad()
    local body = {}
    local function group(action, name, values, default)
        local detail = lastRequest(action) or tr("ui.default", { value = display(action, default) })
        table.insert(body, metric(tr(name), detail))
        local choices = {}
        for _, value in ipairs(values) do
            table.insert(choices, choice(display(action, value), snapshot.requested[action] == value, function()
                send(action, value)
            end))
        end
        table.insert(body, row(choices))
        feedback(body, action)
    end
    group("click-force", "ui.click_force", { "low", "medium", "high" }, "medium")
    group("haptic", "ui.feedback", { 0, 25, 50, 75, 100 }, 50)
    table.insert(body, hint(tr("ui.write_only")))
    return section(tr("ui.touchpad"), body, nil, "mouse")
end

local function controls()
    local body = {}
    if not snapshot.readingsUpdatedAt then
        table.insert(body, caption(tr("ui.reading")))
    else
        if snapshot.accessError then
            local details = #snapshot.accessError > 140 or snapshot.accessError:find("\n", 1, true)
            local errorBody = {
                hint(if details and not showDetails then tr("settings.access_description") else snapshot.accessError, true),
                row({ button(tr("ui.settings"), function() noctalia.openSettings() end, true, false, "settings"),
                    button(tr("ui.retry"), refresh, not snapshot.refreshing, false, "refresh"),
                    if details then button(tr("ui.details"), function() showDetails = not showDetails; render() end, true, showDetails) else nil }),
            }
            table.insert(body, section(tr("ui.access"), errorBody))
        end
        local readings = snapshot.readings
        if readings.charge and (not snapshot.accessError or readings.charge.last or readings.power.last) then
            table.insert(body, battery())
        end
        table.insert(body, fans())
        local lights = lighting()
        if lights then table.insert(body, lights) end
        if snapshot.touchscreen or snapshot.touchscreenDisconnected then table.insert(body, touchscreen()) end
        if snapshot.hapticTouchpad then table.insert(body, touchpad()) end
    end
    return ui.scroll({ key = "controls", flexGrow = 1, gap = 10 }, body)
end

render = function()
    if not panelOpen then return end
    local desktop = hardware.isDesktop(snapshot.model)
    local tabs = {
        button(tr("ui.controls"), function() switchTab("controls") end, true, tab == "controls", "adjustments-horizontal"),
        button(tr("ui.diagnostics"), function() switchTab("diagnostics") end, true, tab == "diagnostics", "activity"),
        ui.spacer({ flexGrow = 1 }),
    }
    if tab == "controls" then
        if snapshot.refreshing then table.insert(tabs, caption(tr("ui.refreshing"))) end
        table.insert(tabs, iconButton("controls-refresh", "refresh", tr("ui.refresh_readings"), refresh, not snapshot.refreshing))
    end
    panel.render(ui.column({ flexGrow = 1, gap = 10 }, {
        row({ ui.glyph({ name = if desktop then "device-desktop" else "device-laptop", size = 24, color = "primary" }),
            ui.label({ text = if desktop then "Framework Desktop" else "Framework Laptop", fontSize = 18, fontWeight = "bold", flexGrow = 1 }),
            iconButton("close", "x", tr("ui.close"), function() panel.close() end) }),
        row(tabs), if tab == "controls" then controls() else reports.view(snapshot),
    }))
end

noctalia.state.watch("snapshot", function(value)
    snapshot = value or {}
    render()
end)

local function resetSections()
    showTemperatures = noctalia.getConfig("collapse_temperatures") == false
    showFanCustom = noctalia.getConfig("collapse_custom_fan_controls") == false
end

function onOpen(context)
    panelOpen = true
    if context == "diagnostics" or context == "controls" then tab = context end
    drafts = {}
    fanId, rpmError, editLedCustom, showDetails = nil, nil, false, false
    resetSections()
    if tab == "diagnostics" then reports.open() else refresh() end
    render()
end

function onConfigChanged()
    resetSections()
    render()
end

function onClose()
    panelOpen = false
    if tab == "diagnostics" then reports.close() end
end

function update()
    if not panelOpen then return end
    local interval = noctalia.getConfig("diagnostic_refresh_interval") or 2
    if tab == "diagnostics" then
        reports.update(snapshot, interval)
    elseif os.time() >= math.max(lastControlsRequest, snapshot.readingsUpdatedAt or 0) + interval then
        lastControlsRequest = os.time()
        send("refresh-auto")
    end
end

panel.setWantsSecondTicks(true)
