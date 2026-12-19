--!nonstrict

local summarize = require("./diagnostics.luau")
local hardware = require("./hardware.luau")
local sensorName = require("./thermal_sensors.luau")
local widgets = require("./widgets.luau")
local tr = noctalia.tr

local reportOrder = {
    "smart_battery", "power", "usb", "thresholds", "sensors",
    "firmware", "features", "system", "keyboard_controller", "deck", "stylus",
    "bay", "expansion_gpu", "expansion_display", "expansion_audio",
    "privacy", "intrusion", "usb_legacy",
}

local emptyMessages = {
    expansion_display = "ui.no_display_card",
    expansion_audio = "ui.no_audio_card",
    expansion_gpu = "ui.no_expansion_gpu",
    stylus = "ui.no_stylus",
}

local function reportOptions(model, keyboardController)
    local allowed = hardware.reports(model, keyboardController)
    local keys, labels = {}, {}
    for _, key in ipairs(reportOrder) do
        if allowed[key] then
            table.insert(keys, key)
            table.insert(labels, (if key == "expansion_gpu" then "NVIDIA · " else "") .. tr("report." .. key))
        end
    end
    return keys, labels
end

local function metrics(body, columns)
    -- Keep threshold sets in 3 + 2 rows and split dense battery grids when
    -- a translation or device value needs more room than a quarter panel.
    local width = if #columns == 5 then 3 else #columns
    local maxCaption = if width == 3 then 19 else 15
    for _, metric in ipairs(columns) do
        if utf8.len(metric[1]) > maxCaption or utf8.len(metric[2]) > 11 then
            width = math.min(width, 2)
            break
        end
    end
    for start = 1, #columns, width do
        local row = {}
        for i = start, math.min(start + width - 1, #columns) do
            local metric = columns[i]
            table.insert(row, ui.column({ gap = 3, flexGrow = 1 }, {
                widgets.caption(metric[1]),
                ui.label({ text = metric[2], fontSize = 14, fontWeight = "medium", maxLines = 0 }),
            }))
        end
        table.insert(body, ui.row({ gap = 10, align = "start" }, row))
    end
end

local function summaryCard(card, title)
    local body = {}
    if card.columns then
        metrics(body, card.columns)
        if card.notes then
            for _, note in ipairs(card.notes) do
                table.insert(body, widgets.label(note.text, if note.issue then "error" else "on_surface_variant"))
            end
        end
    else
        for _, metric in ipairs(card.rows) do
            local name, value = metric[1], metric[2]
            if utf8.len(value) > 30 or value:find("\n", 1, true) then
                table.insert(body, ui.column({ gap = 3 }, { widgets.caption(name), widgets.label(value) }))
            else
                table.insert(body, ui.row({ gap = 10, align = "center" }, {
                    ui.label({ text = name, color = "on_surface_variant", fontSize = 12, maxLines = 0, flexGrow = 1 }),
                    ui.label({ text = value, fontSize = 13, textAlign = "right", maxLines = 0, flexGrow = 1 }),
                }))
            end
        end
    end
    return widgets.section(title, body)
end

local function summary(result, model, refresh, toggleFormat)
    local body = {}
    if result.failed or result.empty then
        local message = if result.failed then result.text:gsub("^%[ERROR%]%s*", "")
            else tr(emptyMessages[result.key] or "ui.no_report_data")
        local info = result.empty or result.key == "stylus"
        table.insert(body, widgets.section(tr(if info then "ui.report_overview" else "ui.report_unavailable"), {
            widgets.label(message, if info then "on_surface_variant" else "error"),
            widgets.button(tr(if info then "ui.refresh_report" else "ui.retry"), refresh, not result.loading, false, "refresh"),
        }, nil, if info then "info-circle" else "alert-triangle"))
    else
        for _, card in ipairs(summarize(result.key, result.text)) do
            local title = if result.key == "thresholds" then sensorName(model, card.title) else card.title
            table.insert(body, summaryCard(card, title))
        end
        if #body == 0 then
            table.insert(body, widgets.section(tr("ui.report_overview"), {
                widgets.caption(tr("ui.no_summary")),
                widgets.button(tr("ui.raw"), toggleFormat, true, false, "code"),
            }))
        end
    end
    return ui.scroll({ key = "summary-" .. result.key, gap = 8, flexGrow = 1 }, body)
end

local function rawLines(text)
    -- The renderer has a safety limit even on uncapped multiline labels.
    -- Give every physical line its own wrapping budget; copy the original.
    local lines = {}
    for line in (text .. "\n"):gmatch("(.-)\r?\n") do
        table.insert(lines, if line == "" then ui.spacer({ height = 14 }) else ui.label({
            text = line, fontFamily = "monospace", fontSize = 12, maxLines = 0,
        }))
    end
    return lines
end

return function(send, render)
    local selected, keys, labels, model, keyboardController
    local raw, requestOnView = false, false
    local frozen, copiedText, copiedUntil
    local lastRequest = 0

    local function request(automatic)
        lastRequest = os.time()
        send(if automatic then "diagnostic-auto" else "diagnostic", selected)
    end

    local function refresh()
        request(false)
    end

    local function choose(index)
        local key = keys[tonumber(index) + 1]
        if key == selected then return end
        selected, raw, frozen, copiedText = key, false, nil, nil
        refresh()
        render()
    end

    local function toggleFormat()
        raw = not raw
        render()
    end

    local function resume()
        frozen = nil
        refresh()
        render()
    end

    local function rawView(result)
        local lines = if frozen then frozen.lines else rawLines(result.text)
        local actions = {
            ui.label({ text = tr("ui.raw"), fontSize = 16, fontWeight = "bold", flexGrow = 1, maxLines = 0 }),
        }
        if selected ~= "stylus" then
            table.insert(actions, widgets.button(tr(if frozen then "ui.resume" else "ui.pause"), if frozen then resume else function()
                -- A refresh already in flight may finish while reading the output.
                frozen = table.clone(result)
                frozen.loading = false
                frozen.lines = lines
                render()
            end, true, false, if frozen then "player-play" else "player-pause"))
        end
        local copied = copiedText == result.text
        table.insert(actions, widgets.button(tr(if copied then "ui.copied" else "ui.copy"), function()
            if noctalia.copyToClipboard(result.text, "text/plain") then
                copiedText, copiedUntil = result.text, os.time() + 2
            else
                copiedText = nil
                noctalia.notifyError(tr("ui.raw"), tr("ui.copy_failed"))
            end
            render()
        end, true, copied, if copied then "check" else "copy"))
        return ui.column({ key = "raw-" .. selected, gap = 8, padding = 12, radius = 10, fill = "surface_container", flexGrow = 1 }, {
            ui.row({ gap = 6, align = "center" }, actions),
            ui.separator({}),
            ui.scroll({ flexGrow = 1 }, lines),
        })
    end

    local function view(snapshot)
        snapshot = snapshot or {}
        if not keys or model ~= snapshot.model or keyboardController ~= snapshot.keyboardController then
            model, keyboardController = snapshot.model, snapshot.keyboardController
            keys, labels = reportOptions(model, keyboardController)
        end
        local index = selected and table.find(keys, selected)
        if not index then
            selected = if hardware.isDesktop(model) then "firmware" else "smart_battery"
            index = table.find(keys, selected)
            raw, frozen, copiedText, requestOnView = false, nil, nil, true
        end
        local result = frozen or snapshot.diagnostic
        if result and result.key ~= selected then result = nil end
        local loading = result and result.loading
        if requestOnView then
            requestOnView = false
            if selected ~= "stylus" and not frozen and not loading then refresh() end
        end

        local ready = result and result.text ~= nil
        local content = {
            ui.row({ gap = 8, align = "center" }, {
                ui.select({
                    key = "report", options = labels, selectedIndex = index - 1,
                    flexGrow = 1, controlSize = "sm", onChange = choose,
                }),
                widgets.button(tr(if raw then "ui.summary" else "ui.raw"), toggleFormat,
                    raw or (ready and not result.empty) or false, false, if raw then "layout-grid" else "code"),
                widgets.iconButton("report-refresh", "refresh", tr(if loading then "ui.refreshing_report" else "ui.refresh_report"),
                    refresh, not loading and not frozen),
            }),
        }
        local status
        if ready and result.updatedAt then
            local time = hardware.timestamp(result.updatedAt)
            status = tr(if frozen or loading then "ui.stale" else "ui.updated", { time = time })
        elseif selected == "stylus" and not loading then
            status = tr("ui.no_stylus")
        else
            status = tr(if ready then "ui.report_overview" else "ui.reading")
        end
        local mode = if frozen then tr("ui.paused") elseif loading and ready then tr("ui.refreshing")
            elseif selected == "stylus" then tr("ui.manual_refresh")
            else tr("ui.auto_refresh", { seconds = tostring(noctalia.getConfig("diagnostic_refresh_interval") or 2) })
        table.insert(content, ui.row({ gap = 6, align = "center" }, {
            ui.glyph({ name = "clock", size = 15, color = "on_surface_variant" }),
            ui.label({ text = status, fontSize = 12, color = "on_surface_variant", flexGrow = 1, maxLines = 0 }),
            if frozen and not raw then widgets.button(tr("ui.resume"), resume, true, false, "player-play") else widgets.caption(mode),
        }))
        if ready then
            if result.note then table.insert(content, widgets.caption(result.note)) end
            table.insert(content, if raw and not result.empty then rawView(result)
                else summary(result, model, if frozen then resume else refresh, toggleFormat))
        end
        return ui.column({ key = "diagnostics", flexGrow = 1, gap = 10 }, content)
    end

    local function open(key)
        if key then selected, raw, frozen = key, false, nil end
        requestOnView = true
    end

    local function update(snapshot, interval)
        if copiedText and os.time() >= copiedUntil then
            copiedText = nil
            render()
        end
        if frozen or not selected or selected == "stylus" then return end
        local last = lastRequest
        local result = snapshot and snapshot.diagnostic
        if result and result.key == selected then
            if result.loading then return end
            last = math.max(last, result.updatedAt or 0)
        end
        if os.time() >= last + interval then request(true) end
    end

    local function close()
        copiedText, requestOnView = nil, false
    end

    return { view = view, open = open, update = update, close = close }
end
