--!nonstrict

local widgets = {}

function widgets.label(text, color)
    return ui.label({ text = text, fontSize = 13, color = color or "on_surface", maxLines = 0 })
end

function widgets.caption(text)
    return ui.label({ text = text, fontSize = 12, color = "on_surface_variant", maxLines = 0 })
end

function widgets.button(text, callback, enabled, selected, glyph, variant)
    return ui.button({
        text = text, onClick = callback, enabled = enabled ~= false,
        selected = selected == true, glyph = glyph or (if selected then "check" else nil),
        variant = variant, controlSize = "sm", fontSize = 13, tooltip = text,
    })
end

function widgets.iconButton(key, glyph, tooltip, callback, enabled)
    return ui.button({
        key = key, glyph = glyph, tooltip = tooltip, variant = "ghost",
        onClick = callback, enabled = enabled ~= false, controlSize = "sm",
    })
end

function widgets.section(title, children, detail, glyph)
    local header = {}
    if glyph then table.insert(header, ui.glyph({ name = glyph, size = 18 })) end
    table.insert(header, ui.label({ text = title, fontSize = 16, fontWeight = "bold", flexGrow = 1, maxLines = 0 }))
    if detail then
        table.insert(header, ui.label({
            text = detail, fontSize = 12, color = "on_surface_variant", textAlign = "right", maxWidth = 210, maxLines = 0,
        }))
    end
    table.insert(children, 1, ui.row({ gap = 8, align = "center" }, header))
    return ui.column({ gap = 8, padding = 12, radius = 10, fill = "surface_container" }, children)
end

return widgets
