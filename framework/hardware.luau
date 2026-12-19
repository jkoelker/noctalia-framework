--!nonstrict

local hardware = {}

function hardware.isDesktop(model)
    return (model or ""):match("^Desktop") ~= nil
end

-- Only exclude known-inapplicable commands. Decks and expansion cards can be
-- replaced independently of the DMI product, and some boards predate these names.
function hardware.reports(model, keyboardController)
    local desktop = hardware.isDesktop(model)
    local twelve = (model or ""):match("^Laptop 12") ~= nil
    local sixteen = (model or ""):match("^Laptop 16") ~= nil
    return {
        smart_battery = not desktop, thresholds = true, power = true, usb = true,
        firmware = true, sensors = not desktop, privacy = not desktop, intrusion = not desktop,
        features = true, system = true, deck = not desktop, usb_legacy = true,
        stylus = twelve, keyboard_controller = twelve and keyboardController ~= false,
        bay = sixteen, expansion_gpu = sixteen, expansion_display = true, expansion_audio = true,
    }
end

-- Slots group mutually exclusive settings, but never merge two different fans.
function hardware.slot(action, fan)
    if action == "auto" or action == "fan-duty" or action == "fan-rpm" then
        return "fan:" .. tostring(fan or "all")
    end
    return if action == "button-level" then "button" else action
end

function hardware.fanValue(request)
    if request.action == "auto" then return noctalia.tr("ui.auto_requested") end
    return request.value .. (if request.action == "fan-duty" then "%" else " RPM")
end

function hardware.cpu(thermal)
    local fallback
    for _, sensor in ipairs(thermal and thermal.sensors or {}) do
        local name = sensor.name
        if name == "PECI" or name == "peci-temp" or name == "cpu@4c" or name == "cpu_virtual@4c" then
            return sensor
        elseif name == "F75303_CPU" or name == "apu_f75303@4d" then
            fallback = sensor
        end
    end
    return fallback
end

function hardware.timestamp(time)
    return noctalia.formatTime("{:%H:%M:%S}", time)
end

return hardware
