function()
  local function get(o, k)
    local ok, v = pcall(function() return o[k] end)
    if ok then return v end
  end
  local aw = hl.get_active_window()
  local g = aw and get(aw, "group")
  local size = 0
  if g then
    local s, ws = get(g, "size"), get(g, "windows")
    if type(s) == "number" then size = s
    elseif type(ws) == "table" then size = #ws
    else size = 2 end -- Grouped but size unknown: cycle
  end
  if size > 1 then
    hl.dispatch(hl.dsp.group.next())
  else
    hl.dispatch(hl.dsp.group.toggle())
  end
end
