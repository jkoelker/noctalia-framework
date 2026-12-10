--!nonstrict

local function render(snapshot)
    local readings = snapshot.readings or {}
    local thermal = readings.thermal and readings.thermal.value
    local limit = readings.charge and readings.charge.value
    local children, rows = {}, {}
    local maxRpm
    local stalled = false

    for _, fan in ipairs(thermal and thermal.fans or {}) do
        local speed = if fan.stalled then noctalia.tr("ui.stalled") else fan.rpm .. " RPM"
        table.insert(rows, { key = fan.name, value = speed })
        if fan.stalled then
            stalled = true
        else
            maxRpm = math.max(maxRpm or 0, fan.rpm)
        end
    end
    if limit ~= nil then
        table.insert(rows, { key = noctalia.tr("ui.charge_limit"), value = limit .. "%" })
    end
    if snapshot.manual then
        table.insert(rows, { key = noctalia.tr("ui.last_fan_override"), value = snapshot.manual.label })
    end

    local color = if stalled or snapshot.failed then "error"
        elseif snapshot.manual then "primary" else "on_surface"
    table.insert(children, ui.glyph({ name = "device-laptop", size = 16, color = color }))
    if maxRpm ~= nil and noctalia.getConfig("show_fan_speed") ~= false then
        table.insert(children, ui.label({ text = maxRpm .. " RPM", color = color }))
    end
    if limit ~= nil and noctalia.getConfig("show_charge_limit") ~= false then
        table.insert(children, ui.label({ text = "≤" .. limit .. "%" }))
    end

    local container = if barWidget.isVertical() then ui.column else ui.row
    barWidget.render(container({ gap = 5, align = "center" }, children))
    barWidget.setTooltip(if #rows > 0 then rows else noctalia.tr("ui.bar_tooltip"))
end

noctalia.state.watch("snapshot", function(value) render(value or {}) end)

function onConfigChanged()
    render(noctalia.state.get("snapshot") or {})
end

render(noctalia.state.get("snapshot") or {})
