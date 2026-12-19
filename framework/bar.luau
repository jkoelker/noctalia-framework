--!nonstrict

local hardware = require("./hardware.luau")
local sensorName = require("./thermal_sensors.luau")
local tr = noctalia.tr

local function render(snapshot)
    local readings = snapshot.readings or {}
    local thermal = readings.thermal and readings.thermal.value
    local limit = readings.charge and readings.charge.value
    local requested = snapshot.requested or {}
    local desktop = hardware.isDesktop(snapshot.model)
    local vertical = barWidget.isVertical()
    local children, rows = {}, {}
    local maxRpm, stalled, manual
    local function add(key, value)
        table.insert(rows, { key = key, value = value })
    end
    local function glyph(name, color)
        table.insert(children, ui.glyph({ name = name, size = 16, color = color }))
    end
    local function text(value)
        table.insert(children, ui.label({ text = value }))
    end
    local all = requested["fan:all"]
    for _, fan in ipairs(thermal and thermal.fans or {}) do
        add(fan.name, if fan.stalled then tr("ui.stalled") else fan.rpm .. " RPM")
        if fan.stalled then
            stalled = true
        else
            maxRpm = math.max(maxRpm or 0, fan.rpm)
        end
        local request = requested[hardware.slot("fan-duty", fan.id)]
        if not all and request and request.action ~= "auto" then
            manual = true
            add(tr("ui.last_fan_override"), fan.name .. ": " .. hardware.fanValue(request))
        end
    end
    if all and all.action ~= "auto" then
        manual = true
        add(tr("ui.last_fan_override"), tr("ui.all_fans") .. ": " .. hardware.fanValue(all))
    end
    local cpu = hardware.cpu(thermal)
    if cpu then add(sensorName(snapshot.model, cpu.name), cpu.temp .. " °C") end
    if limit then add(tr("ui.charge_limit"), limit .. "%") end
    local error = snapshot.accessError or snapshot.touchscreenError
    if not error then
        for _, reading in pairs(readings) do
            if reading.error and not reading.unsupported then error = reading.error; break end
        end
    end
    if not error then
        for _, request in pairs(snapshot.errors or {}) do error = request.error; break end
    end
    if error then add(tr("ui.unavailable"), error) end
    if snapshot.readingsUpdatedAt then
        add(tr("detail.Status"), if snapshot.refreshing then tr("ui.refreshing")
            else tr("ui.updated", { time = hardware.timestamp(snapshot.readingsUpdatedAt) }))
    else
        add(tr("detail.Status"), tr("ui.waiting"))
    end
    add(tr("ui.left_click"), tr("ui.open_panel"))
    add(tr("ui.right_click"), tr("ui.refresh_readings"))

    glyph(if desktop then "device-desktop" else "device-laptop")
    if stalled or error then glyph("alert-triangle", "error") end
    if manual then glyph("adjustments-horizontal", "primary") end
    if noctalia.getConfig("show_fan_speed") ~= false then
        if stalled then
            if not vertical then text(tr("ui.stalled")) end
        elseif maxRpm then
            if vertical then
                text(if maxRpm >= 1000 then string.format("%.1fk", maxRpm / 1000) else tostring(maxRpm))
                text("RPM")
            else
                text(maxRpm .. " RPM")
            end
        end
    end
    if limit and noctalia.getConfig("show_charge_limit") ~= false then text("≤" .. limit .. "%") end
    local container = if vertical then ui.column else ui.row
    barWidget.render(container({ gap = if vertical then 3 else 5, align = "center" }, children))
    barWidget.setTooltip(rows)
end

noctalia.state.watch("snapshot", function(value) render(value or {}) end)

function onConfigChanged()
    render(noctalia.state.get("snapshot") or {})
end

render(noctalia.state.get("snapshot") or {})
