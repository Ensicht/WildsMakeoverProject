def links(legacy, s):
    # Match the optional author hook in this function only. Its code is not replaced.
    anchor='end)\n@link()\n@ctx.update_touch_map()\n]], v, rebuild)'
    return legacy.once(s,anchor,"""end)
]] .. (find(d, "if SKS.adapter.attach_display_names then", {}, rebuild, true) and [[
if SKS.adapter.attach_display_names then SKS.adapter.attach_display_names(@ctx.parts, @sculpt.K.keys) end
]] or "") .. [[
@link()
@ctx.update_touch_map()
]], v, rebuild)""")
