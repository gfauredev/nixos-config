function()
  local function get(o, k)
    local ok, v = pcall(function() return o[k] end)
    if ok then return v end
  end
  local function refresh_win(w, addr)
    if addr and hl.get_window then
      local ok, fresh = pcall(hl.get_window, "address:" .. tostring(addr))
      if ok and fresh then return fresh end
    end
    return w
  end
  local function get_xy(w)
    if not w then return nil, nil end
    local at = get(w, "at") or get(w, "position") or get(w, "pos")
    if type(at) == "table" then
      local x = at.x or at[1]
      local y = at.y or at[2]
      if type(x) == "number" and type(y) == "number" then
        return x, y
      end
    end
    local x, y = get(w, "x"), get(w, "y")
    if type(x) == "number" and type(y) == "number" then
      return x, y
    end
    return nil, nil
  end
  local aw = hl.get_active_window()
  local floating = aw and (get(aw, "floating") or get(aw, "is_floating"))
  local g = aw and not floating and get(aw, "group")
  local size = 0
  local peer = nil
  local peer_addr = nil
  if g then
    local s, ws = get(g, "size"), get(g, "windows")
    if type(s) == "number" then
      size = s
    elseif type(ws) == "table" then
      size = #ws
    end
    if type(ws) == "table" then
      local aw_addr = get(aw, "address")
      for _, w in ipairs(ws) do
        local w_addr = get(w, "address")
        if (aw_addr ~= nil and w_addr ~= nil and w_addr ~= aw_addr) or (aw_addr == nil and w ~= aw) then
          peer = w
          peer_addr = w_addr
          break
        end
      end
    end
  end
  if size > 1 then
    local ws = hl.get_active_workspace()
    local layout = ws and get(ws, "tiled_layout")
    if not layout or layout == "dwindle" then
      hl.dispatch(hl.dsp.layout("preselect @dir@"))
      hl.dispatch(hl.dsp.window.move({ out_of_group = true }))
      local moved = hl.get_active_window()
      peer = refresh_win(peer, peer_addr)
      local wx, wy = get_xy(moved)
      local px, py = get_xy(peer)
      if wx and wy and px and py then
        local vertical = ("@dir@" == "u" or "@dir@" == "d")
        if (vertical and math.abs(wx - px) > math.abs(wy - py))
          or (not vertical and math.abs(wy - py) > math.abs(wx - px)) then
          hl.dispatch(hl.dsp.layout("togglesplit"))
          moved = hl.get_active_window()
          peer = refresh_win(peer, peer_addr)
          wx, wy = get_xy(moved)
          px, py = get_xy(peer)
        end
        if wx and wy and px and py then
          if ("@dir@" == "u" and wy > py)
            or ("@dir@" == "d" and wy < py)
            or ("@dir@" == "l" and wx > px)
            or ("@dir@" == "r" and wx < px) then
            hl.dispatch(hl.dsp.layout("swapsplit"))
          end
        end
      end
      return
    end
  end
  hl.dispatch(hl.dsp.window.move({ direction = "@dir@", group_aware = true }))
end
