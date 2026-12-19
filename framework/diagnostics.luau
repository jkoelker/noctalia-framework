--!nonstrict

local function field(line)
    local key, value = line:match("^%s*(.-)%s*:%s*(.-)%s*$")
    if key and value ~= "" then
        -- The tool pads some labels internally, e.g. "Left  (23)".
        return (key:gsub("%s+", " ")), value
    end
end

local function fields(text)
    local values, flags = {}
    for line in text:gmatch("[^\r\n]+") do
        local key, value = field(line)
        if key and values[key] == nil then
            values[key] = value
        elseif flags and line:match("^    %S") then
            -- --sysinfo decodes each set bit on its own indented line.
            values[flags] ..= "\n" .. line:sub(5)
            continue
        end
        flags = if key == "Flags" or key == "Reset Flags" then key else nil
    end
    return values
end

local function spacedUnits(value)
    return value and (value:gsub("(%d)(%a)", "%1 %2"))
end

local function degreesC(value)
    return value and (value:gsub("(%d)%s*C$", "%1 °C"))
end

local states = {
    ["true"] = "detail.Yes", ["false"] = "detail.No",
    on = "ui.on", off = "ui.off",
    ["Cut off"] = "detail.Enabled", ["Not cut off"] = "detail.Disabled",
}

local function addRow(rows, title, value)
    if value and value ~= "" then
        if states[value] then
            value = noctalia.tr(states[value])
        elseif title == "Charger Voltage" or title == "Charger Current" or title == "Input current" then
            value = spacedUnits(value)
        elseif title == "GPU Temperature" then
            value = degreesC(value)
        elseif title == "Lid Angle" then
            value = value:gsub(" Deg$", "°")
        elseif title == "Times opened" or title == "Opened while powered off" then
            value = value:gsub(" times$", "")
        end
        table.insert(rows, { noctalia.tr("detail." .. title), value })
    end
end

local function addCard(cards, title, rows)
    if #rows > 0 then
        table.insert(cards, { title = title, rows = rows })
    end
end

local function addColumnCard(cards, title, columns, notes)
    if #columns > 0 then
        table.insert(cards, { title = title, columns = columns, notes = notes })
    end
end

local function cardFromFields(cards, title, values, names)
    local rows = {}
    for _, name in ipairs(names) do
        if type(name) == "table" then
            addRow(rows, name[1], values[name[2]])
        else
            addRow(rows, name, values[name])
        end
    end
    addCard(cards, title, rows)
end

-- Keep repeated device headings separate so multiple cards never merge.
local function blocks(text, matchesHeading, onBlock)
    local title, start
    for offset, line, after in text:gmatch("()([^\r\n]+)()") do
        if matchesHeading(line) then
            if title then
                onBlock(title, text:sub(start, offset - 1))
            end
            title, start = line:gsub(":$", ""), after
        end
    end
    if title then
        onBlock(title, text:sub(start))
    end
end

local batteryHealthLabels = {
    HEALTHY = "Healthy",
    ["GOOD (with notes)"] = "Good (with notes)",
    ["NEEDS ATTENTION"] = "Needs attention",
}

local function batteryCards(cards, values, name, notes)
    local charge, remaining, full, chargeUnit =
        (values.Charge or ""):match("^(%d+%%)%s*%(([%d.]+)%s*/%s*([%d.]+)%s*(%a+)%)$")
    local measuredFull, design, capacityUnit, retained =
        (values.Capacity or ""):match("^([%d.]+)%s*/%s*([%d.]+)%s*(%a+)%s*%(([%d.]+%%)%)$")
    local designValue, designUnit = (values.Design or ""):match("^([%d.]+)%s*(%a+)%s*@")
    local function amount(number, unit)
        return number and unit and (number .. " " .. unit)
    end

    local health = {}
    addRow(health, "Charge level", charge or (values.Charge or ""):match("^(%d+%%)") or values["Charge level"])
    local healthLabel = batteryHealthLabels[values.Status]
    addRow(health, "Health", healthLabel and noctalia.tr("detail." .. healthLabel))
    addRow(health, "Charge cycles", values["Cycle count"] or values["Cycle Count"] or values["Charge cycles"])
    addRow(health, "Charging status", if name then values.Status else nil)
    local title = if name then noctalia.tr("detail.Battery device", { name = name })
        else noctalia.tr("detail.Battery overview")
    addColumnCard(cards, title, health, notes)

    local capacity = {}
    addRow(capacity, "Remaining", values["Remaining capacity"] or amount(remaining, chargeUnit))
    addRow(capacity, "Full capacity", values["Full capacity"] or amount(measuredFull, capacityUnit) or amount(full, chargeUnit))
    addRow(capacity, "Design capacity", values["Design capacity"] or amount(design, capacityUnit) or amount(designValue, designUnit))
    addRow(capacity, "vs. design", values["Full vs. design capacity"] or retained)
    addColumnCard(cards, noctalia.tr("detail.Capacity"), capacity)

    local readings = {}
    local current = (values.Current or ""):match("^(.-)%s*%(") or values.Current
    addRow(readings, "Temperature", degreesC(values.Temperature))
    addRow(readings, "Pack voltage", spacedUnits(values.Voltage))
    addRow(readings, "Current", spacedUnits(current))
    addRow(readings, "Cell spread", spacedUnits((values["Current cell balance"] or ""):match("^(.-)%s+spread$")))
    addColumnCard(cards, noctalia.tr("detail.Electrical readings"), readings)

    local cells = {}
    for index = 1, 4 do
        local value = spacedUnits(values["Cell " .. index])
        if value then
            table.insert(cells, { noctalia.tr("detail.Cell", { number = tostring(index) }), value })
        end
    end
    addColumnCard(cards, noctalia.tr("detail.Cell voltages"), cells)
end

local function battery(text, cards)
    if text:match("^[%w_.%-]+[\r\n]") then
        blocks(text, function(line) return line:match("^[%w_.%-]+$") end, function(title, block)
            batteryCards(cards, fields(block), title)
        end)
        return
    end
    local notes = {}
    for line in text:gmatch("[^\r\n]+") do
        local kind, message = line:match("^%s*(%a+):%s*(.+)$")
        if kind == "Issue" or kind == "Note" then
            table.insert(notes, {
                text = noctalia.tr("detail." .. kind, { message = message }),
                issue = kind == "Issue",
            })
        end
    end
    batteryCards(cards, fields(text), nil, notes)
end

local function thermal(text, cards)
    local function degrees(value)
        return if value == "-" then noctalia.tr("detail.Disabled") else value .. " °C"
    end
    for line in text:gmatch("[^\r\n]+") do
        local warn, high, halt, fanOff, fanMax, name =
            line:match("^%s*%d+%s+([%d%-]+)%s+([%d%-]+)%s+([%d%-]+)%s+([%d%-]+)%s+([%d%-]+)%s+(.+)$")
        if name then
            addColumnCard(cards, name, {
                { noctalia.tr("detail.Warning"), degrees(warn) },
                { noctalia.tr("detail.Throttle"), degrees(high) },
                { noctalia.tr("detail.Shut down"), degrees(halt) },
                { noctalia.tr("detail.Fan off"), degrees(fanOff) },
                { noctalia.tr("detail.Full speed"), degrees(fanMax) },
            })
        end
    end
end

local function usb(text, cards)
    blocks(text, function(line) return line:match("^USB%-C Port %d+.*:$") end, function(title, block)
        local values = fields(block)
        local role = values.Role or values["Power Role"]
        local noContract = values["PD Contract"] == "No"
        local rows = {}
        if role == "Disconnected" then
            addRow(rows, "Status", role)
        elseif noContract then
            addRow(rows, "Status", noctalia.tr("detail.No PD contract"))
        end
        -- Low-power devices can negotiate 5 V without a PD contract.
        if role ~= "Disconnected" and (not noContract or values.Negotiated) then
            addRow(rows, "Power role", role)
            addRow(rows, "Charging type", values["Charging Type"])
            addRow(rows, "Negotiated", values.Negotiated)
            addRow(rows, "Maximum power", values["Max Power"])
            addRow(rows, "Voltage (now / max)", values["Voltage Now"])
            addRow(rows, "Current limit", values["Current Lim"])
            addRow(rows, "Data role", values["Data Role"])
        end
        local port, suffix = title:match("^USB%-C Port (%d+)(.*)$")
        addCard(cards, noctalia.tr("detail.USB-C port", { number = port }) .. suffix, rows)
    end)
end

local firmwareFields = {
    ["Mainboard Hardware"] = { { "Model", "Type" }, "Revision" },
    ["UEFI BIOS"] = { "Version", "Release Date" },
    ["EC Firmware"] = { "Build version", "Current image", "RO Version", "RW Version" },
    ["Intel Retimers"] = { "Left", "Right" },
}

local deviceFields = {
    "Model Number", "Firmware Version", "Version", "Active Firmware", "Inactive Firmware", "Operating Mode",
    { "GPU", "Name" }, "VBIOS Version", { "GPU", "dGPU" },
}

local function pdLabel(name)
    if name == "Version" or name == "Left" or name == "Right" or name == "Left (01)" or name == "Left (23)"
        or name == "Right (01)" or name == "Right (23)" then
        return noctalia.tr("detail." .. name)
    end
    return name
end

-- A PD controller can have a single version or separate Main / Backup
-- images. Preserve the tool's identifiers and order, including numbered PDs.
local function pdControllers(cards, block)
    local rows, controller = {}
    for line in block:gmatch("[^\r\n]+") do
        local name, value = field(line)
        if not name then
            controller = pdLabel(line:match("^%s*(.-)%s*$"):gsub("%s+", " "))
        elseif name == "Main" or name == "Backup" then
            table.insert(rows, { if controller then controller .. " · " .. name else name, value })
        else
            table.insert(rows, { pdLabel(name), value })
        end
    end
    addCard(cards, noctalia.tr("detail.PD Controllers"), rows)
end

local function firmware(text, cards)
    blocks(text, function(line)
        -- Component headings start at column one; their fields are indented.
        return line:match("^%S") and (not line:find(":", 1, true) or line:match("^%S+ Device:"))
    end, function(title, block)
        if title == "PD Controllers" then
            pdControllers(cards, block)
        else
            local names = firmwareFields[title]
            cardFromFields(cards, if names then noctalia.tr("detail." .. title) else title, fields(block), names or deviceFields)
        end
    end)
    local tool = {}
    addRow(tool, "Tool Version", text:match("Tool Version:%s*([^\r\n]+)"))
    addCard(cards, noctalia.tr("detail.Tool"), tool)
end

local featured = {
    { "Fan control", "PwmFan" }, { "Keyboard backlight", "PwmKeyboardBacklight" },
    { "Thermal monitoring", "Thermal" }, { "Motion sensors", "MotionSense" },
    { "Charger", "Charger" }, { "Battery", "Battery" }, { "Smart battery", "SmartBattery" },
    { "USB-C commands", "TypecCmd" },
}

local function features(text, cards)
    local values = {}
    local enabled, count = 0, 0
    for line in text:gmatch("[^\r\n]+") do
        local name, state = line:match("^%s*%d+%s*|%s*(.-)%s*|%s*(%a+)%s*$")
        if name and (state == "true" or state == "false") then
            count += 1
            if state == "true" then
                enabled += 1
            end
            values[name] = noctalia.tr(if state == "true" then "detail.Enabled" else "detail.Disabled")
        end
    end
    if count > 0 then
        values.Total = noctalia.tr("detail.Enabled count", { enabled = tostring(enabled), count = tostring(count) })
        local names = { { "Enabled features", "Total" } }
        for _, row in ipairs(featured) do
            table.insert(names, row)
        end
        cardFromFields(cards, noctalia.tr("detail.EC capabilities"), values, names)
    end
end

local simpleReports = {
    power = { "Power & charging", {
        { "AC adapter", "AC is" }, { "Battery", "Battery is" }, "Charge level",
        "Charger Voltage", "Charger Current", { "Input current", "Chg Input Current" }, "Battery Cutoff",
    } },
    sensors = { "Sensor readings", {
        { "Ambient light", "ALS" }, "Lid Angle", "Lid Sensor", "Base Sensor",
    } },
    privacy = { "Physical privacy switches", { "Camera", "Microphone" } },
    intrusion = { "Chassis status", {
        { "Currently open", "Chassis currently open" }, { "Ever opened", "Chassis ever opened" },
        { "Times opened", "Chassis opened" }, { "Opened while powered off", "Chassis opened while off" },
        "Coin cell ever removed",
    } },
    system = { "Embedded controller", { { "Firmware image", "Current Image" }, "Reset Flags", "Flags" } },
    keyboard_controller = { "Keyboard controller", { "Firmware", "Chip ID", "Fn Lock", "Fn/Ctrl swap", "Caps Lock" } },
    deck = { "Input deck", {
        "Chassis Closed", "Input Deck State", "Deck State", "Touchpad present", "Power Button Board",
        "Audio Daughterboard", "Touchpad", "Pos 0", "Pos 1", "Pos 2", "Pos 3", "Pos 4",
    } },
    bay = { "Expansion bay", {
        "Board", "Vendor", { "Link configuration", "Config" }, "Enabled", "No fault",
        "Door closed", "HW Version",
    } },
    expansion_gpu = { "Expansion GPU", {
        { "GPU", "Name" }, "Architecture", "VBIOS Version", "GPU Temperature", { "Power draw", "Current Usage" },
        "Power Limit", "Performance State",
    } },
    stylus = { "Stylus", { { "Battery", "Stylus Battery Strength" } } },
}

local function expansionCards(text, cards)
    blocks(text, function(line) return line:match("^[^%s].- Expansion Card%s*$") end, function(title, block)
        cardFromFields(cards, title, fields(block), {
            "Active Firmware", "Inactive Firmware", "Firmware Version", "Operating Mode",
        })
    end)
end

local parsers = {
    smart_battery = battery,
    thresholds = thermal,
    usb = usb,
    usb_legacy = usb,
    firmware = firmware,
    features = features,
    expansion_audio = expansionCards,
    expansion_display = expansionCards,
}

local function summarize(key, text)
    local cards = {}
    if parsers[key] then
        parsers[key](text, cards)
    elseif simpleReports[key] then
        local title, names = table.unpack(simpleReports[key])
        cardFromFields(cards, noctalia.tr("detail." .. title), fields(text), names)
    end
    return cards
end

return summarize
