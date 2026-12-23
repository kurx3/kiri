--[[
    Kiri GUI by kurx3 - a lightweight drawn menu for scripts
    https://github.com/kurx3/kiri
    MIT License, Copyright (c) 2026 kurx3. Keep this notice in copies.

        local Kiri   = loadstring(readfile("kiri.lua"))() or _G.Kiri
        local Window = Kiri:CreateWindow("Kiri Hub", "v1.0")
        local Main   = Window:Tab("Main", "house")
        Main:Toggle("Auto farm", false, function(on) print(on) end)

    Why it is light:
      * Nothing is redrawn unless it changed. An idle menu reads the mouse and
        stops there: no layout, no Drawing writes.
      * Only rows on screen own Drawing objects, and they are recycled while
        scrolling. 20 elements and 2000 elements cost the same.
      * Every property write is compared with the last one first.

    Executor facts this relies on (checked live): Drawing Transparency 1 = opaque,
    centred text is centred on both axes, TextBounds is a stub (7px per letter),
    the mouse wheel cannot be read, Camera.ViewportSize costs ~30us per read and
    disconnecting RenderStepped from inside its own callback crashes.
]]

local Kiri = { Version = "1.0.0", Options = {}, Unloaded = false, Loaded = false, Themes = {} }

-- A second copy replaces the first one.
do
    local old = _G.Kiri
    if type(old) == "table" and old._kill then pcall(old._kill) end
end

local floor, min, max, abs, sin, exp = math.floor, math.min, math.max, math.abs, math.sin, math.exp
local V2, RGB, newDrawing, clock = Vector2.new, Color3.fromRGB, Drawing.new, os.clock
local RunService = game:GetService("RunService")
local Mouse = game:GetService("Players").LocalPlayer:GetMouse()
local keyDown, mouse1, mouse2 = iskeypressed, ismouse1pressed, ismouse2pressed
local rbxActive = isrbxactive or function() return true end
local log = warn or print

local function clamp(v, lo, hi) if v < lo then return lo elseif v > hi then return hi end return v end
local function round(v) return floor(v + 0.5) end
local function lerp(a, b, t) return a + (b - a) * t end

-- Shared state. `S` holds the things many functions change.
local S = {
    wake = true, mx = 0, my = 0, down = false, down2 = false, now = 0, nextAt = 0, lastAt = 0,
    hot = nil, press = nil, focus = nil, listen = nil, over = false, blocked = false, dead = false, hold = false, freed = false, freeWas = true, lockAt = false, pinned = false, flag = nil, flagged = false,
    vw = 1920, vh = 1080, vpAt = -10, frames = 0, paints = 0, writes = 0, objects = 0,
}

-- Themes ---------------------------------------------------------------------

local Palettes = {
    Dusk   = { Bg = "0C0B11", Card = "15131D", CardHi = "1D1A28", Ctl = "272335", Line = "272334", Text = "ECEAF3", Sub = "9690AB", Faint = "6A657E", Accent = "A78BFA" },
    Ink    = { Bg = "0B0B0C", Card = "141415", CardHi = "1C1C1E", Ctl = "29292C", Line = "262628", Text = "F1F1F2", Sub = "98989D", Faint = "66666B", Accent = "EDEDEF" },
    Fern   = { Bg = "0A0E0B", Card = "121814", CardHi = "19211B", Ctl = "243027", Line = "223026", Text = "E9F1EA", Sub = "8FA394", Faint = "60725F", Accent = "9BD17A" },
    Tide   = { Bg = "090D13", Card = "111822", CardHi = "18212E", Ctl = "222E3F", Line = "213044", Text = "E8EEF6", Sub = "8A9BB1", Faint = "5D6D83", Accent = "62B6F7" },
    Ember  = { Bg = "110C0A", Card = "1B1411", CardHi = "251B17", Ctl = "35261F", Line = "35271F", Text = "F5ECE7", Sub = "AD978C", Faint = "7C675C", Accent = "F58A55" },
    Plum   = { Bg = "110A0F", Card = "1B1219", CardHi = "261923", Ctl = "372432", Line = "352331", Text = "F5EAF1", Sub = "AC92A3", Faint = "7B6273", Accent = "F27FB2" },
    Paper  = { Bg = "F4F3F0", Card = "FFFFFF", CardHi = "FAF9F6", Ctl = "E4E2DC", Line = "DBD8D0", Text = "1E1D1B", Sub = "66635C", Faint = "96928A", Accent = "5B4BD6" },
}
local Order = { "Dusk", "Ink", "Fern", "Tide", "Ember", "Plum", "Paper" }
for i, n in ipairs(Order) do Kiri.Themes[i] = n end

local T = {}        -- live colours
local Mixes = {}    -- cached blends, so hovering allocates nothing
local Custom        -- accent override

local function hex(h)
    h = tostring(h):gsub("^#", "")
    if #h ~= 6 then return nil end
    local r, g, b = tonumber(h:sub(1, 2), 16), tonumber(h:sub(3, 4), 16), tonumber(h:sub(5, 6), 16)
    return r and g and b and RGB(r, g, b) or nil
end
local function toHex(c)
    return string.format("%02X%02X%02X", round(clamp(c.R, 0, 1) * 255), round(clamp(c.G, 0, 1) * 255), round(clamp(c.B, 0, 1) * 255))
end
local function mix(a, b, t)
    if t <= 0.04 then return a elseif t >= 0.96 then return b end
    local q = floor(t * 14 + 0.5)
    local ma = Mixes[a] if not ma then ma = {} Mixes[a] = ma end
    local mb = ma[b] if not mb then mb = {} ma[b] = mb end
    local c = mb[q]
    if not c then
        t = q / 14
        c = RGB(round(lerp(a.R, b.R, t) * 255), round(lerp(a.G, b.G, t) * 255), round(lerp(a.B, b.B, t) * 255))
        mb[q] = c
    end
    return c
end
local function setAccent(c)
    T.Accent = c
    T.OnAccent = (c.R * 0.299 + c.G * 0.587 + c.B * 0.114) > 0.55 and RGB(18, 16, 24) or RGB(255, 255, 255)
    Mixes = {}
    T.Tint = mix(T.Bg, c, 0.14)
end
local function applyTheme(name)
    local p = Palettes[name] if not p then return false end
    for k, v in pairs(p) do T[k] = type(v) == "string" and hex(v) or v end
    T.Ok, T.Warn, T.Err, T.Black = RGB(111, 207, 151), RGB(240, 180, 95), RGB(240, 124, 124), RGB(0, 0, 0)
    T.White = RGB(255, 255, 255)
    setAccent(Custom or T.Accent)
    Kiri.Theme = name
    return true
end
applyTheme("Dusk")

-- Text measuring (TextBounds can be a stub, so widths are built in) -----

local W1 = { 27,28,39,59,54,82,80,23,30,30,42,68,22,40,22,39,54,54,54,54,54,54,54,54,54,54,22,22,68,68,68,45,96,64,57,62,70,51,49,69,71,27,36,58,47,90,75,75,56,75,60,53,52,69,62,93,59,55,57,30,38,30,68,42,27,51,59,46,59,52,31,59,57,24,24,50,24,86,57,59,59,59,35,42,34,57,48,72,46,48,45,30,24,30,68 }
local W2 = { 28,33,49,59,58,87,85,29,37,37,46,71,27,40,27,44,58,58,58,58,58,58,58,58,58,58,27,27,71,71,71,44,95,70,64,62,74,53,52,71,77,32,44,65,51,96,79,76,61,76,65,56,59,72,67,100,66,61,61,37,44,37,71,42,31,54,62,48,62,54,38,62,60,28,28,56,28,92,60,61,62,62,40,44,39,60,54,80,55,54,48,37,33,37,71 }
local function tw(s, size, bold)
    local w, n = bold and W2 or W1, 0
    for i = 1, #s do n = n + (w[s:byte(i) - 31] or 54) end
    return n * size * (bold and 0.0103 or 0.0109)     -- the drawn fonts run wider than the table; measured on screen
end
local function fit(s, room, size, bold)
    if tw(s, size, bold) <= room then return s end
    local n = #s
    while n > 0 and tw(s:sub(1, n), size, bold) > room - size * 0.6 do n = n - 1 end
    return s:sub(1, n) .. ".."
end
local function wrap(s, room, size)
    local out = {}
    for para in (tostring(s) .. "\n"):gmatch("(.-)\r?\n") do
        local cur = ""
        for word in para:gmatch("%S+") do
            local try = cur == "" and word or (cur .. " " .. word)
            if cur == "" or tw(try, size) <= room then cur = try else out[#out + 1] = cur cur = word end
        end
        out[#out + 1] = cur
    end
    return out
end

-- Pen: draws into a layer and only writes what differs from last time ---------
-- A layer keeps its objects between paints; the tail it did not use is hidden.

local L, Zn, A, Ct, Cb          -- layer, zone owner, alpha, clip top / bottom
local FreeLayers = {}

local function newLayer()
    local l = table.remove(FreeLayers)
    if l then return l end
    return { Square = { n = 0 }, Text = { n = 0 }, Line = { n = 0 }, Circle = { n = 0 }, Triangle = { n = 0 } }
end
local KINDS = { "Square", "Text", "Line", "Circle", "Triangle" }
local function begin(owner, alpha, top, bottom)
    local l = owner.layer
    if not l then l = newLayer() owner.layer = l end
    L, Zn, A, Ct, Cb = l, owner.zones, alpha, top or -1e5, bottom or 1e5
    l.Square.n, l.Text.n, l.Line.n, l.Circle.n, l.Triangle.n = 0, 0, 0, 0, 0
    Zn.n = 0
    owner.dirty = false
    S.paints = S.paints + 1
end
local function hideFrom(list, i)
    while true do
        local c = list[i]
        if not c then return end
        if c.vis then c.vis = false c.o.Visible = false S.writes = S.writes + 1 end
        i = i + 1
    end
end
local function finish()
    hideFrom(L.Square, L.Square.n + 1) hideFrom(L.Text, L.Text.n + 1)
    hideFrom(L.Line, L.Line.n + 1) hideFrom(L.Circle, L.Circle.n + 1)
    hideFrom(L.Triangle, L.Triangle.n + 1)
end
local function release(owner)       -- hand the objects back for another row
    local l = owner.layer
    if not l then return end
    for i = 1, #KINDS do hideFrom(l[KINDS[i]], 1) end
    owner.layer = nil owner.zones.n = 0
    FreeLayers[#FreeLayers + 1] = l
end
local function take(kind)
    local list = L[kind]
    local n = list.n + 1
    list.n = n
    local c = list[n]
    if not c then
        local o = newDrawing(kind)
        o.Visible = false
        if kind == "Text" then o.Outline = false elseif kind == "Circle" then o.NumSides = 24 elseif kind == "Triangle" then o.Filled = true end
        c = { o = o, vis = false }
        list[n] = c
        S.objects = S.objects + 1
    end
    return c, c.o
end
local function common(c, o, color, z, alpha)
    local w = 0
    if c.color ~= color then c.color = color o.Color = color w = 1 end
    if c.z ~= z then c.z = z o.ZIndex = z w = w + 1 end
    alpha = floor(alpha * 50 + 0.5) * 0.02
    if c.a ~= alpha then c.a = alpha o.Transparency = alpha w = w + 1 end
    if not c.vis then c.vis = true o.Visible = true w = w + 1 end
    S.writes = S.writes + w
end
local function square(x, y, w, h, color, corner, z, alpha, filled)
    local full = h
    local x2, y2 = floor(x + w + 0.5), floor(min(y + h, Cb) + 0.5)
    x, y = floor(x + 0.5), floor(max(y, Ct) + 0.5)
    w, h = x2 - x, y2 - y
    alpha = (alpha or 1) * A
    if h < full - 1 and h < 20 then alpha = alpha * h * 0.05 end     -- cut short by the clip edge
    if w < 1 or h < 1 or alpha < 0.01 then return end
    local c, o = take("Square")
    if c.x ~= x or c.y ~= y then c.x, c.y = x, y o.Position = V2(x, y) S.writes = S.writes + 1 end
    if c.w ~= w or c.h ~= h then c.w, c.h = w, h o.Size = V2(w, h) S.writes = S.writes + 1 end
    corner = floor(min(corner or 0, w * 0.5, h * 0.5))
    if c.corner ~= corner then c.corner = corner o.Corner = corner S.writes = S.writes + 1 end
    if c.filled ~= filled then c.filled = filled o.Filled = filled S.writes = S.writes + 1 end
    common(c, o, color, z, alpha)
end
local function rect(x, y, w, h, color, corner, z, alpha) square(x, y, w, h, color, corner, z, alpha, true) end
local function ring(x, y, w, h, color, corner, z, alpha) square(x, y, w, h, color, corner, z, alpha, false) end
-- Text and shapes cannot be cut, so they fade as they reach the clip edge.
local function edge(mid, half) return clamp((min(mid - Ct, Cb - mid) - half * 0.4) / (half * 0.9), 0, 1) end
local function text(s, x, mid, size, color, z, alpha, bold, center)
    alpha = (alpha or 1) * A * edge(mid, size * 0.6)
    if alpha < 0.01 or s == "" then return end
    local c, o = take("Text")
    if c.s ~= s then c.s = s o.Text = s S.writes = S.writes + 1 end
    if c.size ~= size then c.size = size o.Size = size S.writes = S.writes + 1 end
    local font = bold and 2 or 1
    if c.font ~= font then c.font = font o.Font = font S.writes = S.writes + 1 end
    center = center and true or false
    if c.center ~= center then c.center = center o.Center = center S.writes = S.writes + 1 end
    x, mid = floor(x + 0.5), floor((center and mid or mid - size * 0.59) + 0.5)
    if c.x ~= x or c.y ~= mid then c.x, c.y = x, mid o.Position = V2(x, mid) S.writes = S.writes + 1 end
    common(c, o, color, z, alpha)
end
local function line(x1, y1, x2, y2, color, z, alpha, thick)
    alpha = (alpha or 1) * A * edge((y1 + y2) * 0.5, abs(y2 - y1) * 0.5 + 2)
    if alpha < 0.01 then return end
    local c, o = take("Line")
    if c.x1 ~= x1 or c.y1 ~= y1 then c.x1, c.y1 = x1, y1 o.From = V2(x1, y1) S.writes = S.writes + 1 end
    if c.x2 ~= x2 or c.y2 ~= y2 then c.x2, c.y2 = x2, y2 o.To = V2(x2, y2) S.writes = S.writes + 1 end
    thick = thick or 1.5
    if c.th ~= thick then c.th = thick o.Thickness = thick S.writes = S.writes + 1 end
    common(c, o, color, z, alpha)
end
local function circle(x, y, r, color, z, alpha, filled)
    alpha = (alpha or 1) * A * edge(y, r)
    if alpha < 0.01 then return end
    filled = filled and true or false
    local c, o = take("Circle")
    if c.x ~= x or c.y ~= y then c.x, c.y = x, y o.Position = V2(x, y) S.writes = S.writes + 1 end
    if c.r ~= r then c.r = r o.Radius = r S.writes = S.writes + 1 end
    if c.filled ~= filled then c.filled = filled o.Filled = filled o.Thickness = 1.5 S.writes = S.writes + 2 end
    common(c, o, color, z, alpha)
end
local function triangle(x1, y1, x2, y2, x3, y3, color, z)
    local c, o = take("Triangle")
    if c.x1 ~= x1 or c.y1 ~= y1 then c.x1, c.y1 = x1, y1 o.PointA = V2(x1, y1) S.writes = S.writes + 1 end
    if c.x2 ~= x2 or c.y2 ~= y2 then c.x2, c.y2 = x2, y2 o.PointB = V2(x2, y2) S.writes = S.writes + 1 end
    if c.x3 ~= x3 or c.y3 ~= y3 then c.x3, c.y3 = x3, y3 o.PointC = V2(x3, y3) S.writes = S.writes + 1 end
    common(c, o, color, z, A)
end
-- The Kiri mark, on a 723 x 637 grid. Later triangles sit on top, which makes the fade on the big wing.
local Mark = {
    { 0, 79, 189, 260, 57, 407, RGB(222, 198, 249) }, { 0, 591, 189, 260, 50, 383, RGB(222, 198, 249) },
    { 270, 162, 723, 0, 461, 325, RGB(117, 62, 252) }, { 514, 73, 723, 0, 606, 146, RGB(122, 46, 251) },
    { 78, 488, 304, 147, 488, 304, RGB(109, 98, 252) }, { 78, 488, 191, 317, 283, 396, RGB(106, 136, 252) },
    { 80, 508, 374, 397, 565, 637, RGB(121, 58, 251) },
}
local function mark(x, y, h, z)
    local k = h / 637
    for i = 1, #Mark do local m = Mark[i] triangle(x + m[1] * k, y + m[2] * k, x + m[3] * k, y + m[4] * k, x + m[5] * k, y + m[6] * k, m[7], z + i) end
end
-- A clickable area. `act` is a permanent table, so nothing is allocated here.
local function zone(act, x, y, w, h)
    local y2 = min(y + h, Cb)
    y = max(y, Ct)
    if y2 <= y then return end
    local n = Zn.n + 1
    Zn.n = n
    local q = Zn[n]
    if not q then q = {} Zn[n] = q end
    q.act, q.x, q.y, q.x2, q.y2 = act, x, y, x + w, y2
end
local function newOwner(o) o = o or {} o.zones = { n = 0 } o.dirty = true return o end

-- Icons: a few strokes on a 16px grid, no downloads ---------------------------
-- {x,y,x,y,...} is a connected stroke, {c=true,x,y,r} a circle.

local Icons = {
    house = { { 2, 8, 8, 2.5, 14, 8 }, { 4, 7, 4, 13.5, 12, 13.5, 12, 7 } },
    user = { { c = true, 8, 5.5, 3 }, { 2.5, 14, 4.5, 10.8, 11.5, 10.8, 13.5, 14 } },
    eye = { { 1.5, 8, 5, 4, 11, 4, 14.5, 8, 11, 12, 5, 12, 1.5, 8 }, { c = true, 8, 8, 2 } },
    sword = { { 13.5, 2.5, 5.5, 10.5 }, { 3.5, 8.5, 7.5, 12.5 }, { 5, 11, 2.5, 13.5 } },
    crosshair = { { c = true, 8, 8, 4.5 }, { 8, 1.5, 8, 5 }, { 8, 11, 8, 14.5 }, { 1.5, 8, 5, 8 }, { 11, 8, 14.5, 8 } },
    sliders = { { 2, 5, 14, 5 }, { 2, 11, 14, 11 }, { c = true, 6, 5, 2 }, { c = true, 10.5, 11, 2 } },
    zap = { { 9, 1.5, 3.5, 9, 8, 9, 7, 14.5, 12.5, 7, 8, 7, 9, 1.5 } },
    map = { { 2, 4, 6, 2.5, 10, 4, 14, 2.5, 14, 12, 10, 13.5, 6, 12, 2, 13.5, 2, 4 } },
    list = { { 2.5, 4, 13.5, 4 }, { 2.5, 8, 13.5, 8 }, { 2.5, 12, 9.5, 12 } },
    star = { { 8, 1.8, 9.9, 6, 14.3, 6.4, 11, 9.4, 12, 13.8, 8, 11.5, 4, 13.8, 5, 9.4, 1.7, 6.4, 6.1, 6, 8, 1.8 } },
    shield = { { 8, 1.8, 13.5, 4, 12.8, 9.5, 8, 14.2, 3.2, 9.5, 2.5, 4, 8, 1.8 } },
    box = { { 8, 1.8, 14, 5, 14, 11, 8, 14.2, 2, 11, 2, 5, 8, 1.8 }, { 2, 5, 8, 8, 14, 5 }, { 8, 8, 8, 14.2 } },
    info = { { c = true, 8, 8, 6 }, { 8, 7.5, 8, 11.2 }, { 8, 4.6, 8, 5.4 } },
    folder = { { 2, 13, 2, 3.5, 6, 3.5, 7.5, 5.5, 14, 5.5, 14, 13, 2, 13 } },
    play = { { 4.5, 2.5, 13, 8, 4.5, 13.5, 4.5, 2.5 } },
    search = { { c = true, 7, 7, 4.5 }, { 10.3, 10.3, 14, 14 } },
    dot = { { c = true, 8, 8, 2 } },
}
for alias, to in pairs({
    home = "house", users = "user", person = "user", visuals = "eye", swords = "sword", combat = "sword", target = "crosshair",
    aim = "crosshair", settings = "sliders", gear = "sliders", cog = "sliders", ["sliders-horizontal"] = "sliders", bolt = "zap",
    package = "box", globe = "map", compass = "map", menu = "list", heart = "star", gamepad = "play", lock = "shield",
}) do Icons[alias] = Icons[to] end
local function icon(name, x, y, size, color, z, alpha)
    local k = size / 16
    local set = Icons[name] or Icons.dot
    for i = 1, #set do
        local p = set[i]
        if p.c then circle(x + p[1] * k, y + p[2] * k, p[3] * k, color, z, alpha, name == "dot")
        else for j = 1, #p - 3, 2 do line(x + p[j] * k, y + p[j + 1] * k, x + p[j + 2] * k, y + p[j + 3] * k, color, z, alpha, 1.3) end end
    end
end
-- 0 points down, 1 points up
local function chevron(cx, cy, t, color, z, alpha)
    local d = lerp(2, -2, t)
    line(cx - 4, cy - d, cx, cy + d, color, z, alpha) line(cx, cy + d, cx + 4, cy - d, color, z, alpha)
end
local function tick_(cx, cy, color, z, alpha)
    line(cx - 4, cy, cx - 1, cy + 3, color, z, alpha) line(cx - 1, cy + 3, cx + 4, cy - 3, color, z, alpha)
end

-- Springs: every animation, always interruptible -------------------------------

local Active = {}
local SNAP, POP, BOUNCE, GLIDE = { 1500, 78 }, { 1000, 46 }, { 900, 34 }, { 320, 33 }
local function spring(v, kind, owner, eps) return { v = v, g = v, s = 0, k = kind[1], d = kind[2], o = owner, e = eps or 0.01, on = false, at = 0 } end
local function to(p, goal, delay)
    p.g = goal
    p.at = delay and (S.now + delay) or 0
    if not p.on and (p.v ~= goal or p.s ~= 0) then p.on = true Active[#Active + 1] = p S.wake = true end
end
local function jump(p, v) p.v, p.g, p.s = v, v, 0 if p.o then p.o.dirty = true end S.wake = true end
local function runSprings(dt)
    local n, now = #Active, S.now
    local steps = max(1, math.ceil(dt * 240))
    local h = dt / steps
    local i = 1
    while i <= n do
        local p = Active[i]
        if now >= p.at then
            local v, s, g, k, d = p.v, p.s, p.g, p.k, p.d
            for _ = 1, steps do s = s + ((g - v) * k - s * d) * h v = v + s * h end
            p.v, p.s = v, s
            if p.o then p.o.dirty = true end
            if abs(g - v) < p.e and abs(s) < p.e * 30 then
                p.v, p.s, p.on = g, 0, false
                Active[i] = Active[n] Active[n] = nil
                n = n - 1 i = i - 1
                if p.fin then p.fin(p) end
                n = #Active
            end
        end
        i = i + 1
    end
    S.wake = true
end

-- Callbacks run after the frame, each in its own thread, so they may wait() ----

local Queue = {}
local function push(fn, name, a, b) if fn then Queue[#Queue + 1] = { fn, name, a, b } S.wake = true end end
local function flush()
    local q = Queue
    Queue = {}
    for i = 1, #q do
        local e = q[i]
        local fn, name, a, b = e[1], e[2], e[3], e[4]
        if e.el then
            local el = e.el
            el.queued = false
            a, b, name = el._v, el.old, el.title
            for j = 1, #el.subs do push(el.subs[j], name, a, b) end
            fn = el.cb
        end
        if fn then
            task.spawn(function()
                local ok, err = pcall(fn, a, b)
                if not ok then
                    err = tostring(err)
                    log("[Kiri] \"" .. tostring(name) .. "\": " .. err)
                    Kiri:Notify({ Title = tostring(name) .. " failed", Content = err, Type = "Error", Duration = 8 })
                end
            end)
        end
    end
end
local function changed(el, old)     -- many changes in one frame become one call
    if el.queued then return end
    el.queued, el.old = true, old
    Queue[#Queue + 1] = { el = el }
    S.wake = true
end

-- Keys -------------------------------------------------------------------------

local VK, KeyName, Scan = {}, {}, {}
do
    local function key(code, name, ...)
        KeyName[code] = name Scan[#Scan + 1] = code VK[name:lower()] = code
        for _, alias in ipairs({ ... }) do VK[alias:lower()] = code end
    end
    for i = 0, 25 do key(65 + i, string.char(65 + i)) end
    local digits = { "Zero", "One", "Two", "Three", "Four", "Five", "Six", "Seven", "Eight", "Nine" }
    for i = 0, 9 do key(48 + i, tostring(i), digits[i + 1]) key(96 + i, "Num" .. i, "Keypad" .. digits[i + 1]) end
    for i = 1, 12 do key(111 + i, "F" .. i) end
    key(2, "MB2", "MouseButton2") key(4, "MB3", "MouseButton3") key(5, "Mouse4") key(6, "Mouse5")
    key(8, "Backspace") key(9, "Tab") key(13, "Enter", "Return") key(20, "Caps", "CapsLock") key(27, "Escape", "Esc") key(32, "Space")
    key(33, "PageUp") key(34, "PageDown") key(35, "End") key(36, "Home") key(37, "Left") key(38, "Up") key(39, "Right") key(40, "Down")
    key(45, "Insert") key(46, "Delete")
    key(160, "LShift", "LeftShift", "Shift") key(161, "RShift", "RightShift") key(162, "LCtrl", "LeftControl", "Ctrl") key(163, "RCtrl", "RightControl")
    key(164, "LAlt", "LeftAlt", "Alt") key(165, "RAlt", "RightAlt")
    key(186, ";", "Semicolon") key(187, "=", "Equals") key(188, ",", "Comma") key(189, "-", "Minus") key(190, ".", "Period") key(191, "/", "Slash")
    key(192, "`", "Backquote") key(219, "[", "LeftBracket") key(220, "\\", "BackSlash") key(221, "]", "RightBracket") key(222, "'", "Quote")
end
local Typed = { [32] = "  ", [186] = ";:", [187] = "=+", [188] = ",<", [189] = "-_", [190] = ".>", [191] = "/?", [192] = "`~", [219] = "[{", [220] = "\\|", [221] = "]}", [222] = "'\"" }
for i = 0, 25 do Typed[65 + i] = string.char(97 + i, 65 + i) end
for i = 0, 9 do Typed[48 + i] = tostring(i) .. (")!@#$%^&*("):sub(i + 1, i + 1) Typed[96 + i] = i .. "" .. i end
local TypeScan = { 8, 46, 37, 39, 36, 35, 13, 27 }
for code in pairs(Typed) do TypeScan[#TypeScan + 1] = code end

-- A Windows virtual-key code is a whole number from 1 to 254; anything else (from a damaged config) is no key.
local function vkOk(n) n = tonumber(n) return n and n >= 1 and n <= 254 and n % 1 == 0 and n or nil end
local MODES = { Toggle = true, Hold = true, Always = true }
local function toVK(k)
    if k == nil or k == false or k == "" or k == "None" then return nil end
    if type(k) == "number" then return vkOk(k) end
    if type(k) ~= "string" then local ok, n = pcall(function() return k.Name end) k = ok and n or tostring(k) end
    k = k:gsub("^Enum%.KeyCode%.", ""):gsub("%s", "")
    return VK[k:lower()]
end
local function keyLabel(vk) return vk and (KeyName[vk] or ("Key" .. vk)) or "None" end

local Held = {}
local function edgeKey(vk)
    local d = keyDown(vk) and true or false
    local was = Held[vk]
    Held[vk] = d
    return d and not was, d
end
local Binds = {}
local function primeKeys() S.keyWas, S.freeWas = true, true for i = 1, #Scan do Held[Scan[i]] = keyDown(Scan[i]) and true or false end for i = 1, #Binds do Binds[i].down = true end end

-- Text fields --------------------------------------------------------------------

local function focusOn(f)
    local old = S.focus
    if old == f then return end
    S.focus = f
    if old then
        to(old.glow, 0) old.all = false old.act.o.dirty = true S.wake = true
        local how = old.how or "blur"
        old.how = nil
        if old.commit then old.commit(old.text, how) end
    end
    if f then f.caret = #f.text S.blink = S.now to(f.glow, 1) end
    primeKeys()
end
local function newField(owner, opt)
    local f = { text = "", caret = 0, all = false, ph = "", view = 0 }
    for k, v in pairs(opt or {}) do f[k] = v end
    f.glow = spring(0, SNAP, owner)
    f.act = { o = owner, field = f }
    f.act.down = function()
        local rel, c = S.mx - (f.tx or 0), 0
        focusOn(f)
        while c < #f.text - f.view and tw(f.text:sub(f.view + 1, f.view + c + 1), f.size or 13) - 3 < rel do c = c + 1 end
        f.caret, f.all, S.blink = min(#f.text, f.view + c), false, S.now
        owner.dirty = true S.wake = true
    end
    return f
end
local function drawField(f, x, y, w, h, z, pad)
    local size, on = f.size or 13, S.focus == f
    pad = pad or 9
    rect(x, y, w, h, T.Ctl, 6, z) ring(x, y, w, h, mix(T.Line, T.Accent, f.glow.v), 6, z + 1)
    local room, mid = w - pad - 9, y + h * 0.5
    f.tx = x + pad
    if not on then
        f.view = 0
        if f.text == "" then text(fit(f.ph, room, size), x + pad, mid, size, T.Faint, z + 2)
        else text(fit(f.text, room, size), x + pad, mid, size, T.Text, z + 2) end
    else
        f.view = min(f.view, f.caret)
        while tw(f.text:sub(f.view + 1, f.caret), size) > room do f.view = f.view + 1 end
        local last = #f.text
        while last > f.caret and tw(f.text:sub(f.view + 1, last), size) > room do last = last - 1 end
        local shown = f.text:sub(f.view + 1, last)
        if f.all and shown ~= "" then rect(x + pad - 2, mid - 8, tw(shown, size) + 4, 16, T.Accent, 3, z + 2, 0.35) end
        text(shown, x + pad, mid, size, T.Text, z + 3)
        if S.blinkOn then rect(x + pad + tw(f.text:sub(f.view + 1, f.caret), size), mid - 7, 1.4, 14, T.Accent, 0, z + 4) end
    end
    zone(f.act, x, y, w, h)
end
local function typeInto(f)
    local now = S.now
    local shift = keyDown(16)
    local ctrl = keyDown(17)
    local before = f.text
    local touched = false
    for i = 1, #TypeScan do
        local vk = TypeScan[i]
        local hitKey, d = edgeKey(vk)
        if hitKey then S.repKey, S.repAt = vk, now + 0.38
        elseif d and S.repKey == vk and now >= S.repAt then S.repAt = now + 0.035 hitKey = true end
        if hitKey then
            touched = true
            local ch = Typed[vk]
            if vk == 13 then f.how = "enter" focusOn(nil) return
            elseif vk == 27 then f.how = "cancel" focusOn(nil) return
            elseif ctrl then
                if vk == 65 then f.all = true
                elseif (vk == 67 or vk == 88) and setclipboard then
                    pcall(setclipboard, f.text)
                    if vk == 88 then f.text, f.caret, f.all = "", 0, false end
                end
            elseif vk == 37 then f.caret = f.all and 0 or max(0, f.caret - 1) f.all = false
            elseif vk == 39 then f.caret = f.all and #f.text or min(#f.text, f.caret + 1) f.all = false
            elseif vk == 36 then f.caret, f.all = 0, false
            elseif vk == 35 then f.caret, f.all = #f.text, false
            elseif vk == 8 or vk == 46 then
                if f.all then f.text, f.caret, f.all = "", 0, false
                elseif vk == 8 and f.caret > 0 then f.text = f.text:sub(1, f.caret - 1) .. f.text:sub(f.caret + 1) f.caret = f.caret - 1
                elseif vk == 46 then f.text = f.text:sub(1, f.caret) .. f.text:sub(f.caret + 2) end
            elseif ch then
                ch = ch:sub(shift and 2 or 1, shift and 2 or 1)
                if not f.num or ch:match("[%d%.%-]") then
                    if f.all then f.text, f.caret, f.all = "", 0, false end
                    if #f.text < (f.maxlen or 200) then f.text = f.text:sub(1, f.caret) .. ch .. f.text:sub(f.caret + 1) f.caret = f.caret + 1 end
                end
            end
        end
    end
    if touched then S.blink = now f.act.o.dirty = true S.wake = true end
    if f.text ~= before and f.change then f.change(f.text) end
end

-- Scrolling: drag anywhere in the list, throw it, pull past the end ---------------

local function newScroller(owner)
    local sc = { max = 0, view = 0, o = owner }
    sc.p = spring(0, GLIDE, owner, 0.3)
    sc.act = { o = owner, sc = sc }
    sc.bar = { o = owner, hov = spring(0, SNAP, owner) }
    sc.bar.down = function() sc.from = sc.p.v end
    sc.bar.drag = function(_, dy)
        local track = sc.view - sc.thumb
        if track > 0 then jump(sc.p, clamp(sc.from + dy / track * sc.max, 0, sc.max)) end
    end
    return sc
end
local function band(over, limit) return limit * (1 - exp(-over / (limit * 2.2))) end
local function scrollDrag(sc, dy)
    local v = sc.from - dy
    if v < 0 then v = -band(-v, 60) elseif v > sc.max then v = sc.max + band(v - sc.max, 60) end
    local dt = max(S.dt, 0.004)
    sc.vel = lerp(sc.vel or 0, (v - sc.p.v) / dt, 0.35)
    jump(sc.p, v)
end
local function scrollThrow(sc)
    sc.p.s = clamp(sc.vel or 0, -3200, 3200)
    sc.vel = 0
    to(sc.p, clamp(sc.p.v + sc.p.s * 0.16, 0, sc.max))
end
local function scrollBy(sc, d) to(sc.p, clamp(sc.p.g + d, 0, sc.max)) end
local function setExtent(sc, total, view)
    sc.view, sc.max, sc.total = view, max(0, total - view), total
    if sc.p.g > sc.max then to(sc.p, sc.max) end
end
local function scrollbar(sc, x, y, z)
    if sc.max <= 0 then return end
    local over = max(0, -sc.p.v, sc.p.v - sc.max)
    sc.thumb = max(26, sc.view / sc.total * sc.view)
    local h = max(14, sc.thumb - over)
    local ty = y + clamp(sc.p.v / sc.max, 0, 1) * (sc.view - h)
    local w = 3 + sc.bar.hov.v * 3
    rect(x + 6 - w, ty, w, h, mix(T.Ctl, T.Faint, sc.bar.hov.v), 3, z)
    zone(sc.bar, x - 5, ty - 4, 14, h + 8)
end

-- Window -------------------------------------------------------------------------

local HEAD, PAD = 46, 4
local Win = newOwner({ x = 0, y = 0, w = 620, h = 430, side = 154, title = "Kiri", sub = "", tabs = {}, open = false, key = 35 })
local Side, Body = newOwner({ items = {} }), newOwner({ flow = {}, all = true, relay = true })
local Pop, Dlg, Toasts = newOwner({ on = false }), newOwner({ on = false }), {}
Win.show = spring(0, SNAP, Win) Win.fold = spring(0, POP, Win)
Side.sc, Body.sc = newScroller(Side), newScroller(Body)
Side.top, Side.bot = spring(0, SNAP, Side, 0.3), spring(0, SNAP, Side, 0.3)
Pop.grow, Dlg.grow = spring(0, POP, Pop), spring(0, POP, Dlg)
Pop.sc = newScroller(Pop)

local start
local function viewport()
    if S.now - S.vpAt > 1 then
        S.vpAt = S.now
        local ok, v = pcall(function() return workspace.CurrentCamera.ViewportSize end)
        if ok and v and v.X > 100 then S.vw, S.vh = v.X, v.Y end
    end
    return S.vw, S.vh
end
local function redraw() Win.dirty = true S.wake = true end
local function relayout() Body.relay = true Body.all = true S.wake = true end
local function closePop() if Pop.on then Pop.on = false if S.focus and S.focus.act.o == Pop then focusOn(nil) end to(Pop.grow, 0) if Pop.el then Pop.el.dirty = true end S.wake = true end end
Pop.grow.fin = function() if not Pop.on then release(Pop) Pop.el = nil end end

-- Freeing the mouse. Roblox lets go of a locked mouse while GuiService.MenuIsOpen is true, so that one
-- byte is set while you use the menu and cleared after. Opening the real Roblox menu (Esc) is the backup.
local function mouseLocked()
    local vw, vh = viewport()
    return abs(Mouse.X - vw / 2) <= 1 and abs(Mouse.Y - vh / 2) <= 1
end
local function tapEsc()
    keypress(27) task.wait(0.05) keyrelease(27)
end
local function unblock() if S.blocked and setrobloxinput then pcall(setrobloxinput, true) S.blocked = false end end
-- Finds that byte through Roblox's own property table, so it keeps working when Roblox updates.
local function findFlag()
    if S.flag ~= nil then return S.flag end
    S.flag = false
    pcall(function()
        local function q(a) return memory_read("uintptr_t", a) end
        local lo = getbase()
        local function code(a) return a > lo and a < lo + 0x10000000 end
        local gs = game:GetService("GuiService").Address
        local class = q(gs + 0x18)
        local list, n = q(class + 0x40), q(class + 0x48)
        if n < 1 or n > 400 then return end
        for i = 0, n - 1 do
            local prop = q(list + i * 16)
            if memory_read("string", q(prop + 8)) == "MenuIsOpen" then
                local get = q(q(prop + 0xB8) + 8)
                -- movzx eax, byte ptr [rcx + offset]
                if memory_read("byte", get) ~= 0x0F or memory_read("byte", get + 1) ~= 0xB6 or memory_read("byte", get + 2) ~= 0x81 then return end
                local off, part = memory_read("int", get + 3), 0
                for at = 0x20, 0x200, 8 do      -- the property lives in the last inner part of the object
                    local vt = q(gs + at)
                    if code(vt) and code(q(vt)) then part = at end
                end
                if off > 0 and off < 0x400 and memory_read("byte", gs + part + off) == 0 then S.flag = gs + part + off end
                return
            end
        end
    end)
    return S.flag
end
local function setFlag(v)
    S.flagged = v == 1
    return (pcall(memory_write, "byte", S.flag, v))
end
local freeMouse
function freeMouse(on)
    if S.hold or on == S.freed then return end
    if not on and S.flagged then
        setFlag(0)
        S.freed, S.lockAt = false, false
        Side.dirty = true S.wake = true
        return
    end
    if on ~= mouseLocked() then S.freed = false Side.dirty = true S.wake = true return end   -- already how we want it
    S.hold, S.freed = true, on          -- hold: ignore keys and leave game input alone until it has landed
    task.spawn(function()
        local ok, err = pcall(function()
            if on and findFlag() then
                setFlag(1)
                for _ = 1, 12 do                -- a locked mouse snaps straight back from a nudge
                    task.wait(0.03)
                    if not mouseLocked() then return end
                    if mousemoverel then mousemoverel(0, 24) end
                end
                setFlag(0)
                S.flag = false                  -- wrong byte or a stubborn game: do not try it again
            end
            if not (keypress and keyrelease and rbxActive()) then S.freed = false return end
            local was = S.blocked
            unblock()
            task.wait(was and 0.25 or 0.05)     -- Roblox misses an Esc sent right after its input comes back
            tapEsc()
            if not on then task.wait(0.35)
            else
                local function came()           -- Roblox's menu can take a second to let go
                    for _ = 1, 15 do
                        if mousemoverel then mousemoverel(0, 24) end
                        task.wait(0.1)
                        if not mouseLocked() then return true end
                    end
                end
                -- The second Esc is a retry if the first was missed, and closes the Roblox menu again if it was not.
                local ok = came()
                if not ok then tapEsc() ok = came() end
                if not ok then
                    S.freed = false
                    Kiri:Notify({ Title = "Mouse is still locked", Content = "This game keeps hold of it, even with the Roblox menu open.", Type = "Warning", Duration = 6 })
                end
            end
        end)
        if not ok then S.freed = false log("[Kiri] " .. tostring(err)) end
        S.hold, S.lockAt = false, false
        primeKeys()
        Side.dirty = true S.wake = true S.rehit = true
        if S.freed and not Win.open then freeMouse(false) end       -- hidden while Esc was landing
    end)
end

local function setOpen(on, quiet)
    if Win.open == on then return end
    Win.open = on
    if not on and S.freed then freeMouse(false) end
    closePop() focusOn(nil) S.listen = nil S.press = nil
    to(Win.show, on and 1 or 0)
    if not on and not quiet and not Win.told then
        Win.told = true
        Kiri:Notify({ Title = Win.title .. " is hidden", Content = "Press " .. keyLabel(Win.key) .. " to bring it back.", Duration = 4 })
    end
    for _, fn in ipairs(Win.onMin or {}) do push(fn, "OnMinimized", not on) end
    redraw()
end
Win.show.fin = function()
    if not Win.open then
        release(Win) release(Side) release(Body)
        for i = 1, #Body.flow do release(Body.flow[i]) end
        if S.dying then S.dead = true end
    end
end

-- Elements ------------------------------------------------------------------------

local El = {}
El.__index = function(t, k) if k == "Value" then return rawget(t, "_v") end return El[k] end
El.__newindex = function(t, k, v)
    if k == "Value" then t:SetValue(v) elseif k == "Title" then t:SetTitle(v) elseif k == "Description" or k == "Desc" then t:SetDesc(v)
    else rawset(t, k, v) end
end
local Kind = {}

function El:Get() return self._v end
function El:SetValue(v) local f = Kind[self.kind].set if f then f(self, v) end return self end
El.Set = El.SetValue
function El:SetTitle(s) self.title = tostring(s) self.dirty = true S.wake = true return self end
function El:SetDesc(s) self.desc = s and tostring(s) or "" relayout() self.dirty = true return self end
El.SetDescription = El.SetDesc
function El:SetContent(s) return self:SetValue(s) end
function El:OnChanged(fn) self.subs[#self.subs + 1] = fn push(fn, self.title, self._v) return self end
El.OnClick = function(self, fn) self.cb = fn return self end
function El:Lock() self.locked = true self.dirty = true S.wake = true return self end
function El:Unlock() self.locked = false self.dirty = true S.wake = true return self end
function El:SetVisible(on) self.hidden = not on relayout() return self end
function El:Destroy()
    local list = self.tab.items
    for i = #list, 1, -1 do if list[i] == self then table.remove(list, i) end end
    for i = #Binds, 1, -1 do if Binds[i].el == self then table.remove(Binds, i) end end
    if self.id then Kiri.Options[self.id] = nil end
    if Pop.el == self then closePop() end
    release(self) self.gone = true relayout()
end

-- Every element is a flat row: a hairline below it, and a soft fill under the mouse.
-- Boxes are kept for things you type into. Returns the line its title is centred on.
local function under(el, x, y, w, h, z, act)
    local hov, p, flash = act and act.hov.v or 0, act and act.prs.v or 0, el.ping.v
    if el.sep then rect(x + PAD, y + h - 1, w - PAD * 2, 1, T.Line, 0, z) end
    rect(x - 8 + p * 2, y + 1 + p, w + 12 - p * 4, h - 3 - p * 2, T.CardHi, 6, z + 1, clamp(max(hov, p), 0, 1))
    if flash > 0.02 then rect(x - 8, y + 1, w + 12, h - 3, T.Accent, 6, z + 1, flash * 0.14) end
    if act then zone(act, x - 8, y, w + 12, h) end
end
local function card(el, x, y, w, h, z, act, right, color)
    under(el, x, y, w, h, z, act)
    local room = w - PAD * 2 - (right or 0)
    local mid = y + 20
    text(fit(el.title, room, 13), x + PAD, mid, 13, color or T.Text, z + 3)
    if el.desc ~= "" then text(fit(el.desc, room, 12), x + PAD, mid + 17, 12, T.Sub, z + 3) end
    return el.desc ~= "" and y + h * 0.5 or mid
end
local function rowH(el) return el.desc ~= "" and 56 or 40 end
local function ping(el) if el.layer then jump(el.ping, 1) to(el.ping, 0) end end    -- nothing to show for rows off screen

local function chipWidth(b) return max(26, tw(S.listen == b and "..." or keyLabel(b.vk), 11, true) + 16) end
local function chip(b, x, mid, z)
    local w, on = chipWidth(b), S.listen == b
    rect(x - w, mid - 10, w, 20, mix(T.Ctl, T.Accent, on and 0.3 or b.act.hov.v * 0.18), 6, z)
    text(on and "..." or keyLabel(b.vk), x - w * 0.5, mid, 11, on and T.Accent or (b.vk and T.Text or T.Faint), z + 1, 1, true, true)
    if b.mode == "Hold" then rect(x - w + 6, mid + 7, w - 12, 1, T.Accent, 0, z + 1, 0.8) end
    zone(b.act, x - w - 3, mid - 13, w + 6, 26)
    return w
end
local function newBind(el, key, mode, fire)
    local b = { el = el, vk = toVK(key), mode = mode or "Toggle", on = false, down = true, fire = fire }
    b.act = { o = el, el = el, hov = spring(0, SNAP, el), sc = Body.sc,
        click = function() S.listen = b primeKeys() el.dirty = true S.wake = true end,
        alt = function() b.mode = b.mode == "Hold" and "Toggle" or "Hold" b.on = false el.dirty = true S.wake = true end }
    Binds[#Binds + 1] = b
    return b
end

Kind.Toggle = {
    init = function(el, c)
        el._v = c.Default == true or c.Value == true
        el.p = spring(el._v and 1 or 0, BOUNCE, el)
        el.act.click = function() el:SetValue(not el._v) end
        if c.Keybind then
            local k = type(c.Keybind) == "table" and c.Keybind or { Default = c.Keybind }
            el.keybind = newBind(el, k.Default or k.Key, k.Mode, function(b, down)
                if b.mode == "Hold" then el:SetValue(down) elseif down then el:SetValue(not el._v) end
                ping(el)
            end)
        end
    end,
    set = function(el, v)
        v = v and true or false
        if v == el._v then return end
        el._v = v to(el.p, v and 1 or 0) changed(el, not v)
    end,
    paint = function(el, x, y, w, h, z)
        local b = el.keybind
        local mid = card(el, x, y, w, h, z, el.act, 48 + (b and chipWidth(b) + 8 or 0))
        local p, tx = el.p.v, x + w - PAD - 36
        local on = clamp(p, 0, 1)
        rect(tx, mid - 10, 36, 20, mix(T.Ctl, T.Accent, on), 10, z + 2)
        -- The knob stretches with its speed and settles round.
        local st = min(7, abs(el.p.s) * 0.45)
        rect(clamp(tx + 3 + p * 16 - st * 0.5, tx + 2, tx + 20 - st), mid - 7 + st * 0.15, 14 + st, 14 - st * 0.3, mix(T.Sub, T.OnAccent, on), 7, z + 3)
        if b then chip(b, tx - 8, mid, z + 2) end
    end,
}

local function fmt(el, v)
    local s = string.format("%." .. el.dec .. "f", v)
    return s
end
Kind.Slider = {
    init = function(el, c)
        el.lo, el.hi = tonumber(c.Min) or 0, tonumber(c.Max) or 100
        el.dec = tonumber(c.Rounding or c.Decimals) or 0
        el.suffix = c.Suffix or ""
        el._v = clamp(tonumber(c.Default or c.Value) or el.lo, el.lo, el.hi)
        el.p = spring(0, SNAP, el, 0.002)
        el.p.v = el.hi > el.lo and (el._v - el.lo) / (el.hi - el.lo) or 0 el.p.g = el.p.v
        el.pull = spring(0, BOUNCE, el, 0.2)
        el.f = newField(el, { num = true, size = 12, commit = function(s, how) if how ~= "cancel" then el:SetValue(tonumber(s) or el._v) end el.editing = false el.dirty = true end })
        el.val = { o = el, el = el, sc = Body.sc, hov = spring(0, SNAP, el), click = function()
            el.editing = true el.f.text = fmt(el, el._v) focusOn(el.f) el.f.all = true el.dirty = true
        end }
        local function at(mx)
            local f = (mx - el.tx) / el.tw
            local over = f < 0 and f * el.tw or (f > 1 and (f - 1) * el.tw or 0)
            jump(el.pull, over < 0 and -band(-over, 9) or band(over, 9))
            f = clamp(f, 0, 1)
            el:SetValue(lerp(el.lo, el.hi, f))
            jump(el.p, el.hi > el.lo and (el._v - el.lo) / (el.hi - el.lo) or 0)
        end
        el.bar = { o = el, el = el, hov = spring(0, SNAP, el), down = function() at(S.mx) end, drag = function() at(S.mx) end, up = function() to(el.pull, 0) end }
    end,
    set = function(el, v)
        v = tonumber(v) if not v or v ~= v then return end
        local q = 10 ^ el.dec
        v = clamp(floor(v * q + 0.5) / q, el.lo, el.hi)
        if v == el._v then return end
        local old = el._v
        el._v = v
        to(el.p, el.hi > el.lo and (v - el.lo) / (el.hi - el.lo) or 0)
        changed(el, old)
    end,
    height = function(el) return el.desc ~= "" and 72 or 56 end,
    paint = function(el, x, y, w, h, z)
        card(el, x, y, w, h, z, el.act, 78)
        if el.editing then drawField(el.f, x + w - PAD - 64, y + 9, 64, 22, z + 2, 7)
        else
            local s = fmt(el, el._v) .. el.suffix
            local vw = tw(s, 13, true)
            text(s, x + w - PAD - vw * 0.5, y + 20, 13, mix(T.Text, T.Accent, el.val.hov.v), z + 3, 1, true, true)
            zone(el.val, x + w - PAD - vw - 10, y + 7, vw + 18, 26)
        end
        local tx, tw_, ty, pull = x + PAD, w - PAD * 2, y + h - 16, el.pull.v
        el.tx, el.tw = tx, tw_
        local grow = el.bar.hov.v
        local th, l, r = 5 - abs(pull) * 0.12, tx + min(0, pull), tx + tw_ + max(0, pull)
        rect(l, ty - th * 0.5, r - l, th, T.Ctl, 3, z + 2)
        local kx = lerp(l, r, clamp(el.p.v, 0, 1))
        rect(l, ty - th * 0.5, kx - l, th, T.Accent, 3, z + 3)
        local k = 11 + grow * 3
        rect(kx - k * 0.5, ty - k * 0.5, k, k, mix(T.Text, T.White, grow), 7, z + 4)
        zone(el.bar, x + 4, ty - 12, w - 8, 24)
    end,
}

Kind.Button = {
    init = function(el, c)
        el.primary, el.danger = c.Primary or c.Variant == "Primary", c.Danger or c.Variant == "Danger"
        el.rip = spring(1, SNAP, el)
        el.rip.k, el.rip.d = 420, 41
        el.act.down = function() el.rx = S.mx end
        el.act.click = function() jump(el.rip, 0) to(el.rip, 1) push(el.cb, el.title) end
    end,
    paint = function(el, x, y, w, h, z)
        local act = el.act
        if el.primary then
            local p = act.prs.v
            rect(x + p * 2, y + p * 1.2, w - p * 4, h - 6 - p * 2.4, mix(T.Accent, T.White, act.hov.v * 0.14), 6, z)
            text(fit(el.title, w - 26, 13, true), x + w * 0.5, y + h * 0.5 - 3, 13, T.OnAccent, z + 3, 1, true, true)
            zone(act, x, y, w, h)
        else
            card(el, x, y, w, h, z, act, 0, el.danger and T.Err or T.Accent)
        end
        local r = el.rip.v
        if r < 0.97 and el.rx then      -- the wave starts where you clicked
            local l2, r2 = lerp(el.rx, x - 8, r), lerp(el.rx, x + w + 4, r)
            rect(l2, y + 1, r2 - l2, h - 3, el.primary and T.White or T.Accent, 6, z + 2, (1 - r) * 0.24)
        end
    end,
}

local function openPop(el, kind, right, top, bottom, w, h)
    local _, vh = viewport()
    if Pop.el and Pop.el ~= el then release(Pop) end
    Pop.el, Pop.kind, Pop.on, Pop.w, Pop.h = el, kind, true, w, h
    Pop.x = max(6, right - w)
    Pop.up = bottom + 6 + h > vh - 6 and top - 6 - h > 0
    Pop.y = Pop.up and top - 6 - h or bottom + 6
    jump(Pop.sc.p, 0)
    Pop.grow.v, Pop.grow.s = max(Pop.grow.v < 0.9 and Pop.grow.v or 0, 0.15), 0
    to(Pop.grow, 1)
    Pop.dirty = true el.dirty = true S.wake = true
end

local function shown(el, v) return tostring(el.disp and el.disp(v) or v) end
local function dropText(el)
    if not el.multi then return el._v == nil and "None" or shown(el, el._v) end
    local n, one = 0, nil
    for i = 1, #el.list do if el._v[el.list[i]] then n = n + 1 one = one or el.list[i] end end
    return n == 0 and "None" or (n == 1 and shown(el, one) or n .. " selected")
end
local function dropFilter(el)
    local q, out = el.f.text:lower(), {}
    for i = 1, #el.list do if q == "" or shown(el, el.list[i]):lower():find(q, 1, true) then out[#out + 1] = el.list[i] end end
    el.hits = out
    Pop.dirty = true S.wake = true
end
Kind.Dropdown = {
    init = function(el, c)
        el.list = c.Values or c.Options or { "None" }
        el.multi, el.null, el.disp, el.rows = c.Multi and true or false, c.AllowNull, c.Displayer, c.MaxItems or 7
        local d = c.Default
        if d == nil then d = c.Value end
        if type(d) == "table" and not c.Multi then el.multi = true end
        if el.multi then
            el._v = {}
            if type(d) == "table" then for k, v in pairs(d) do if type(k) == "number" then el._v[v] = true elseif v then el._v[k] = true end end elseif d ~= nil then el._v[d] = true end
        else
            local found
            for _, v in ipairs(el.list) do if v == d then found = true end end
            if not found and type(d) == "number" then d = el.list[d] end
            if d == nil and not c.AllowNull then d = el.list[1] end
            el._v = d
        end
        el.find = c.Searchable
        el.f = newField(Pop, { ph = "Filter", size = 12, change = function() jump(Pop.sc.p, 0) dropFilter(el) end })
        el.act.click = function()
            if Pop.on and Pop.el == el then closePop() return end
            el.f.text, el.f.caret = "", 0
            el.hits = el.list
            local search = el.find or (el.find == nil and #el.list > 8)
            el.search = search
            local w = 170
            for i = 1, min(#el.list, 60) do w = max(w, tw(shown(el, el.list[i]), 12) + 48) end
            openPop(el, "list", el.cx + el.cw, el.cy - 13, el.cy + 13, min(w, 300), min(#el.list, el.rows) * 28 + 10 + (search and 34 or 0))
            if search then focusOn(el.f) end
        end
    end,
    set = function(el, v)
        local old = el._v
        if el.multi then
            local set = {}
            if type(v) == "table" then for k, x in pairs(v) do if type(k) == "number" and x ~= true then set[x] = true elseif x then set[k] = true end end end
            el._v = set
        else if v == old then return end el._v = v end
        el.dirty = true Pop.dirty = true changed(el, old)
    end,
    paint = function(el, x, y, w, h, z)
        local open = Pop.on and Pop.el == el
        local s = dropText(el)
        local cw = clamp(tw(s, 13) + 22, 60, w * 0.55)
        local mid = card(el, x, y, w, h, z, el.act, cw + 8)
        local cx = x + w - PAD - cw
        el.cx, el.cy, el.cw = cx, mid, cw
        local v, col = fit(s, cw - 20, 13), open and T.Accent or T.Sub
        local vw = tw(v, 13)
        text(v, cx + cw - 18 - vw * 0.5, mid, 13, col, z + 4, 1, false, true)
        chevron(cx + cw - 5, mid, open and 1 or 0, col, z + 4)
    end,
    pop = function(el, x, y, w, h, z)
        local top, hits, sc = y + 5, el.hits or el.list, Pop.sc
        if el.search then drawField(el.f, x + 6, y + 6, w - 12, 26, z + 2) top = top + 34 end
        local view = y + h - 5 - top
        setExtent(sc, #hits * 28, view)
        local ct, cb = Ct, Cb
        Ct, Cb = max(ct, top), min(cb, top + view)
        zone(sc.act, x, top, w, view)
        Pop.acts = Pop.acts or {}
        local first = max(1, floor(sc.p.v / 28) + 1)
        if #hits == 0 then text("No matches", x + w * 0.5, top + 14, 12, T.Faint, z + 3, 1, false, true) end
        for slot = 1, floor(view / 28) + 2 do
            local i = first + slot - 1
            local v = hits[i]
            if v == nil then break end
            local act = Pop.acts[slot]
            if not act then
                act = { o = Pop, sc = sc, hov = spring(0, SNAP, Pop) }
                act.click = function()
                    local e, val = Pop.el, act.v
                    if not e then return end
                    if e.multi then
                        local set = {}
                        for k in pairs(e._v) do set[k] = true end
                        set[val] = (not set[val]) or nil
                        e:SetValue(set)
                    else
                        if e.null and e._v == val then e:SetValue(nil) else e:SetValue(val) end
                        closePop()
                    end
                end
                Pop.acts[slot] = act
            end
            act.v = v
            local iy = top + (i - 1) * 28 - sc.p.v
            local sel
            if el.multi then sel = el._v[v] else sel = el._v == v end
            rect(x + 5, iy + 1, w - 10, 26, sel and T.Accent or T.CardHi, 6, z + 2, sel and 0.16 + act.hov.v * 0.08 or act.hov.v)
            text(fit(shown(el, v), w - 46, 12), x + 14, iy + 14, 12, sel and T.Text or mix(T.Sub, T.Text, act.hov.v), z + 3)
            if sel then tick_(x + w - 19, iy + 14, T.Accent, z + 3) end
            zone(act, x + 5, iy, w - 10, 28)
        end
        scrollbar(sc, x + w - 7, top, z + 4)
        Ct, Cb = ct, cb
    end,
}
function El:SetValues(list)
    self.list = list or {}
    if not self.multi and self._v ~= nil then
        local ok for _, v in ipairs(self.list) do if v == self._v then ok = true end end
        if not ok then self:SetValue((not self.null) and self.list[1] or nil) end
    end
    if Pop.el == self then dropFilter(self) end
    self.dirty = true S.wake = true
    return self
end
El.Refresh = El.SetValues

Kind.Keybind = {
    init = function(el, c)
        el.bind = newBind(el, c.Default or c.Value or c.Key, c.Mode, function(b, down)
            if b.mode == "Hold" then push(el.cb, el.title, down) ping(el)
            elseif down then b.on = not b.on push(el.cb, el.title, b.on) ping(el) end
        end)
        el.onKey = c.ChangedCallback
        el._v = keyLabel(el.bind.vk)
        el.act.click = el.bind.act.click
        el.act.alt = el.bind.act.alt
    end,
    set = function(el, v)
        if type(v) == "table" then el.bind.mode = v[2] or el.bind.mode v = v[1] end
        el.bind.vk = toVK(v) el.bind.down = true
        el._v = keyLabel(el.bind.vk)
        el.dirty = true S.wake = true
        push(el.onKey, el.title, el._v)
        for _, fn in ipairs(el.subs) do push(fn, el.title, el._v) end
    end,
    paint = function(el, x, y, w, h, z)
        local mid = card(el, x, y, w, h, z, el.act, chipWidth(el.bind) + 8)
        chip(el.bind, x + w - PAD, mid, z + 2)
    end,
}
function El:GetState()
    local b = self.bind or self.keybind
    if not b then return self._v end
    if b.mode == "Always" then return true elseif b.mode == "Hold" then return b.vk ~= nil and keyDown(b.vk) and true or false end
    return b.on
end

Kind.Input = {
    init = function(el, c)
        el._v = tostring(c.Default or c.Value or "")
        el.f = newField(el, { ph = c.Placeholder or "", num = c.Numeric, maxlen = c.MaxLength, size = 12, text = el._v,
            change = function(s) if not c.Finished then local old = el._v el._v = s changed(el, old) end end,
            commit = function(s, how)
                if c.Finished then
                    if how == "enter" then local old = el._v el._v = s changed(el, old) if c.ClearOnFocusLost then el.f.text = "" end
                    else el.f.text = el._v end
                end
            end })
        el.act.click = function() focusOn(el.f) el.dirty = true end
    end,
    set = function(el, v)
        v = tostring(v == nil and "" or v)
        if v == el._v then return end
        local old = el._v
        el._v, el.f.text, el.f.caret = v, v, #v
        el.dirty = true changed(el, old)
    end,
    paint = function(el, x, y, w, h, z)
        local fw = clamp(w * 0.42, 110, 220)
        local mid = card(el, x, y, w, h, z, el.act, fw + 8)
        drawField(el.f, x + w - PAD - fw, mid - 13, fw, 26, z + 2)
    end,
}

-- Colour: three segmented strips. A gradient square would need hundreds of objects.
local function hsvOf(c)
    local r, g, b = c.R, c.G, c.B
    local hi, lo = max(r, g, b), min(r, g, b)
    local d, h = hi - lo, 0
    if d > 0 then
        if hi == r then h = ((g - b) / d) % 6 elseif hi == g then h = (b - r) / d + 2 else h = (r - g) / d + 4 end
    end
    return h / 6, hi > 0 and d / hi or 0, hi
end
local function fromHsv(h, s, v)
    local i = floor(h * 6) local f = h * 6 - i
    local p, q, t = v * (1 - s), v * (1 - f * s), v * (1 - (1 - f) * s)
    i = i % 6
    local r, g, b
    if i == 0 then r, g, b = v, t, p elseif i == 1 then r, g, b = q, v, p elseif i == 2 then r, g, b = p, v, t
    elseif i == 3 then r, g, b = p, q, v elseif i == 4 then r, g, b = t, p, v else r, g, b = v, p, q end
    return RGB(round(r * 255), round(g * 255), round(b * 255))
end
local HUES = {}
for i = 1, 24 do HUES[i] = fromHsv((i - 0.5) / 24, 1, 1) end
Kind.ColorPicker = {
    init = function(el, c)
        el._v = c.Default or c.Value or RGB(255, 255, 255)
        el.hsv = { hsvOf(el._v) }
        el.alpha = c.Transparency
        el.f = newField(Pop, { size = 12, maxlen = 7, commit = function(s)
            local col = hex(s)
            if col then el:SetValue(col) end
            el.f.text = toHex(el._v)
        end })
        el.strips = {}
        for i = 1, 4 do
            local function at()
                local f = clamp((S.mx - Pop.x - 12) / (Pop.w - 24), 0, 1)
                if i == 4 then el.alpha = f else el.hsv[i] = i == 1 and min(f, 0.999) or f end
                local old = el._v
                el._v = fromHsv(el.hsv[1], el.hsv[2], el.hsv[3])
                if el.f then el.f.text = toHex(el._v) end
                Pop.dirty = true el.dirty = true changed(el, old)
            end
            el.strips[i] = { o = Pop, hov = spring(0, SNAP, Pop), down = at, drag = at }
        end
        el.act.click = function()
            if Pop.on and Pop.el == el then closePop() return end
            el.f.text = toHex(el._v)
            openPop(el, "color", el.cx + 38, el.cy - 10, el.cy + 10, 226, el.alpha and 150 or 126)
        end
    end,
    set = function(el, v)
        if type(v) == "string" then v = hex(v) end
        if not v then return end
        local old = el._v
        el._v, el.hsv, el.grid = v, { hsvOf(v) }, nil
        el.f.text = toHex(v)
        el.dirty = true Pop.dirty = true changed(el, old)
    end,
    paint = function(el, x, y, w, h, z)
        local mid = card(el, x, y, w, h, z, el.act, 100)
        el.cx, el.cy = x + w - PAD - 38, mid
        text("#" .. toHex(el._v), el.cx - 34, mid, 11, T.Sub, z + 3, 1, false, true)
        rect(el.cx, mid - 10, 38, 20, el._v, 6, z + 2) ring(el.cx, mid - 10, 38, 20, T.Line, 6, z + 3)
    end,
    pop = function(el, x, y, w, h, z)
        rect(x + 12, y + 12, 26, 26, el._v, 6, z + 2) ring(x + 12, y + 12, 26, 26, T.Line, 6, z + 3)
        drawField(el.f, x + 46, y + 12, w - 58, 26, z + 2)
        local H, Sa, V = el.hsv[1], el.hsv[2], el.hsv[3]
        -- Strip colours are rebuilt only when the colour moved.
        local g = el.grid
        if not g or g.h ~= H or g.s ~= Sa or g.v ~= V then
            if not g then g = { s2 = {}, v2 = {} } el.grid = g end
            if g.h ~= H or g.v ~= V then for i = 1, 16 do g.s2[i] = fromHsv(H, (i - 0.5) / 16, max(V, 0.25)) end end
            if g.h ~= H or g.s ~= Sa then for i = 1, 16 do g.v2[i] = fromHsv(H, Sa, (i - 0.5) / 16) end end
            g.h, g.s, g.v = H, Sa, V
        end
        local sw = w - 24
        for i = 1, el.alpha and 4 or 3 do
            local cells = i == 1 and HUES or (i == 2 and g.s2 or g.v2)
            local sy, n = y + 50 + (i - 1) * 24, #cells
            if i == 4 then rect(x + 12, sy, sw, 12, T.Ctl, 3, z + 2) rect(x + 12, sy, sw * el.alpha, 12, el._v, 3, z + 3)
            else for j = 1, n do rect(x + 12 + (j - 1) * sw / n, sy, sw / n, 12, cells[j], 0, z + 2) end end
            local f = i == 4 and el.alpha or el.hsv[i]
            local gw = 6 + el.strips[i].hov.v * 2
            rect(x + 12 + f * sw - gw * 0.5 - 1, sy - 4, gw + 2, 20, T.Bg, 4, z + 4) rect(x + 12 + f * sw - gw * 0.5, sy - 3, gw, 18, T.White, 3, z + 5)
            zone(el.strips[i], x + 4, sy - 6, w - 8, 24)
        end
    end,
}
function El:SetValueRGB(c, alpha) if alpha then self.alpha = alpha end return self:SetValue(c) end

Kind.Paragraph = {
    init = function(el, c) el._v = tostring(c.Content or c.Text or c.Desc or "") el.desc = "" end,
    set = function(el, v)
        v = tostring(v)
        if v == el._v then return end
        el._v = v
        local n = el.lines and #el.lines
        el.lines = wrap(v, (el.lw or 300) - PAD * 2, 12)
        if n ~= #el.lines then relayout() end
        el.dirty = true S.wake = true
    end,
    height = function(el, w) el.lw = w el.lines = wrap(el._v, w - PAD * 2, 12) return (el.title ~= "" and 34 or 14) + (el._v ~= "" and #el.lines * 17 + (el.title ~= "" and 8 or 10) or 4) end,
    paint = function(el, x, y, w, h, z)
        local ty = y + 14
        if el.title ~= "" then text(fit(el.title, w - PAD * 2, 13, true), x + PAD, ty, 13, T.Text, z + 3, 1, true) ty = ty + 20 end
        if el._v ~= "" then for i = 1, #el.lines do text(el.lines[i], x + PAD, ty + (i - 1) * 17, 12, T.Sub, z + 3) end end
    end,
}
Kind.Label = {
    init = function(el, c) el._v = el.title end,
    set = function(el, v) el._v = tostring(v) el.title = el._v el.dirty = true S.wake = true end,
    height = function() return 22 end,
    paint = function(el, x, y, w, h, z) text(fit(el.title, w - 8, 12), x + 4, y + h * 0.5, 12, T.Sub, z + 3) end,
}
Kind.Divider = {
    init = function() end, height = function() return 9 end,
    paint = function(_, x, y, w, h, z) rect(x + 2, y + h * 0.5, w - 4, 1, T.Line, 0, z) end,
}
Kind.Section = {
    init = function(el, c)
        el.closed = c.Closed and true or false
        el.turn = spring(el.closed and 0 or 1, SNAP, el)
        el.act.click = function() el.closed = not el.closed to(el.turn, el.closed and 0 or 1) relayout() Body.fresh = el end
    end,
    height = function(el) return el.first and 34 or 46 end,
    paint = function(el, x, y, w, h, z)
        local mid, hov = y + h - 18, el.act.hov.v
        text(fit(el.title, w - 40, 15, true), x + PAD, mid, 15, T.Text, z + 3, 1, true)
        chevron(x + w - PAD - 5, mid, 1 - el.turn.v, mix(T.Faint, T.Text, hov), z + 3)
        zone(el.act, x - 8, y, w + 12, h)
    end,
}


-- Saved configs: one row each, and every action sits on the row it affects.
Kind.Configs = {
    init = function(el)
        el.names, el.acts, el.auto = {}, {}, ""
        local function refresh() el.names = Kiri:GetConfigs() el.auto = Kiri:GetAutoload() relayout() end
        Kiri._refresh = refresh
        -- A short word next to the name instead of a popup. Clears itself.
        el.timer = spring(0, SNAP, el)
        el.timer.fin = function(p) if p.g == 0 then el.armed, el.note = false, false el.dirty = true end end
        local function say(name, word, secs) el.note, el.noteOn = word, name jump(el.timer, 1) to(el.timer, 0, secs or 1.6) end
        local function save(name)
            name = Kiri.CleanName(name)
            if name == "" then return end
            push(function()
                if Kiri:SaveConfig(name) then
                    el.f.text, el.f.caret = "", 0
                    say(name, "Saved")
                else Kiri:Notify({ Title = "Could not save " .. name, Content = "The file could not be written.", Type = "Error", Duration = 6 }) end
            end, "Save config")
        end
        el.f = newField(el, { ph = "Name a new config", size = 13, maxlen = 32, change = function() el.dirty = true end,
            commit = function(s, how) if how == "enter" then save(s) end end })
        el.add = { o = el, el = el, hov = spring(0, SNAP, el), click = function()
            if Kiri.CleanName(el.f.text) == "" then focusOn(el.f) else save(el.f.text) end
        end }
        el.make = function(i)
            local a = { o = el, el = el }
            local function part(fn) return { o = el, el = el, sc = Body.sc, hov = spring(0, SNAP, el), prs = spring(0, BOUNCE, el), click = function() local n = el.names[i] if n then fn(n) end end } end
            a.row = part(function(n) push(function()
                if Kiri:LoadConfig(n) then say(n, "Loaded") else refresh() Kiri:Notify({ Title = "Could not load " .. n, Content = "The file is missing or unreadable.", Type = "Error", Duration = 6 }) end
            end, "Load config") end)
            a.main = part(function(n) if Kiri.Active == n then save(n) else a.row.click() end end)
            a.auto = part(function(n) push(function() Kiri:SetAutoload(el.auto == n and "" or n) refresh() end, "Load on start") end)
            a.del = part(function(n)
                if el.armed ~= n then el.armed = n el.note = false jump(el.timer, 1) to(el.timer, 0, 2.5) return end
                el.armed = false
                push(function()
                    Kiri:DeleteConfig(n)
                    if el.auto == n then Kiri:SetAutoload("") end
                    if Kiri.Active == n then Kiri.Active = nil end
                    refresh()
                end, "Delete config")
            end)
            el.acts[i] = a
            return a
        end
        refresh()
    end,
    height = function(el) return 44 + max(1, #el.names) * 40 end,
    paint = function(el, x, y, w, h, z)
        local typed = Kiri.CleanName(el.f.text)
        local exists = false
        for i = 1, #el.names do if el.names[i] == typed then exists = true end end
        local word = exists and "Replace" or "Save"
        local right = x + w - PAD
        local bw = tw("Replace", 13, true) + 8
        drawField(el.f, x + PAD, y + 4, w - PAD * 2 - bw - 8, 30, z + 2, 10)
        text(word, right - tw(word, 13, true) * 0.5, y + 19, 13, typed == "" and T.Faint or mix(T.Accent, T.Text, el.add.hov.v), z + 3, 1, true, true)
        zone(el.add, right - bw - 4, y + 2, bw + 8, 34)
        local top = y + 44
        if #el.names == 0 then
            text("Nothing saved yet. Name one above to keep these settings.", x + PAD, top + 16, 12, T.Sub, z + 3)
            return
        end
        for i = 1, #el.names do
            local ry = top + (i - 1) * 40
            if ry + 40 > Ct and ry < Cb then
                local n, a = el.names[i], el.acts[i] or el.make(i)
                local active, mid, armed = Kiri.Active == n, ry + 20, el.armed == n
                rect(x - 8, ry + 1, w + 12, 37, T.CardHi, 6, z + 1, a.row.hov.v)
                if i < #el.names then rect(x + PAD, ry + 39, w - PAD * 2, 1, T.Line, 0, z) end
                zone(a.row, x - 8, ry, w + 12, 40)
                local edgeX = right
                local function action(act, s, color)
                    local sw = tw(s, 12)
                    text(s, edgeX - sw * 0.5, mid, 12, color, z + 3, 1, false, true)
                    zone(act, edgeX - sw - 9, ry, sw + 18, 40)
                    edgeX = edgeX - sw - 18
                end
                action(a.del, armed and "Really delete?" or "Delete", armed and T.Err or mix(T.Faint, T.Err, a.del.hov.v))
                if not armed then
                    action(a.auto, "On start", el.auto == n and T.Accent or mix(T.Faint, T.Text, a.auto.hov.v))
                    action(a.main, active and "Save" or "Load", mix(T.Sub, T.Text, a.main.hov.v))
                end
                local said = el.note and el.noteOn == n and el.note or (active and "In use") or nil
                local room = edgeX - x - PAD - (said and tw(said, 12) + 10 or 0)
                local shownName = fit(n, room, 13)
                text(shownName, x + PAD, mid, 13, T.Text, z + 3)
                if said then text(said, x + PAD + tw(shownName, 13) + 10, mid, 12, el.note and el.noteOn == n and T.Ok or T.Faint, z + 3) end
            end
        end
    end,
}

-- Tabs, and both ways of writing an element ---------------------------------------

local Positional = {
    Toggle = { "Default" }, Slider = { "Min", "Max", "Default" }, Dropdown = { "Values", "Default" }, Input = { "Placeholder" },
    Keybind = { "Default" }, ColorPicker = { "Default" }, Paragraph = { "Content" }, Button = {}, Label = {}, Section = {}, Divider = {}, Configs = {},
}
local function readArgs(kind, ...)
    local n, first = select("#", ...), (...)
    if n <= 1 and type(first) == "table" then return first end
    local c, names, at = { Title = first }, Positional[kind], 1
    for i = 2, n do
        local v = select(i, ...)
        if type(v) == "function" then c.Callback = v
        elseif type(v) == "table" and i == n and (kind ~= "Dropdown" or at > 1) and #v == 0 and next(v) ~= nil and v.R == nil then for k, x in pairs(v) do c[k] = x end
        else if names[at] then c[names[at]] = v end at = at + 1 end
    end
    return c
end

local function build(tab, sec, kind, ...)
    local c = readArgs(kind, ...)
    local el = {
        kind = kind, tab = tab, sec = sec or false, title = tostring(c.Title or c.Name or ""), desc = tostring(c.Description or c.Desc or ""),
        id = c.Id or c.Flag or false, cb = c.Callback or false, subs = {}, zones = { n = 0 }, dirty = true, layer = false, y = 0, h = 40,
        hidden = false, locked = false, gone = false, queued = false, old = false, seen = -1, editing = false,
    }
    el.layer = nil
    el.enter, el.ping = spring(1, SNAP, el), spring(0, SNAP, el)
    el.ping.k, el.ping.d = 160, 25
    el.act = { o = el, el = el, sc = Body.sc, hov = spring(0, SNAP, el), prs = spring(0, BOUNCE, el) }
    Kind[kind].init(el, c)
    setmetatable(el, El)
    if c.Locked then el.locked = true end
    local items = tab.items
    local at = #items + 1
    if sec then for i = #items, 1, -1 do if items[i] == sec or items[i].sec == sec then at = i + 1 break end end end
    table.insert(items, at, el)
    if el.id then Kiri.Options[el.id] = el end
    relayout()
    return el
end

local Tab, Sec = {}, {}
Tab.__index, Sec.__index = Tab, Sec
local function method(names, kind)
    for _, n in ipairs(names) do
        local a = function(self, ...) return build(self, self.last, kind, ...) end
        local b = function(self, ...) return build(self.tab, self.el, kind, ...) end
        Tab[n], Tab["Add" .. n], Tab["Create" .. n] = a, a, a
        Sec[n], Sec["Add" .. n], Sec["Create" .. n] = b, b, b
    end
end
method({ "Toggle" }, "Toggle") method({ "Slider" }, "Slider") method({ "Button" }, "Button") method({ "Dropdown" }, "Dropdown")
method({ "Keybind" }, "Keybind") method({ "Input" }, "Input") method({ "ColorPicker", "Colorpicker" }, "ColorPicker")
method({ "Paragraph" }, "Paragraph") method({ "Label" }, "Label") method({ "Divider" }, "Divider") method({ "ConfigList" }, "Configs")
function Tab:Section(...)
    local el = build(self, nil, "Section", ...)
    self.last = el
    return setmetatable({ tab = self, el = el }, Sec)
end
Tab.AddSection, Tab.CreateSection, Tab.Group = Tab.Section, Tab.Section, Tab.Section
function Sec:SetTitle(s) self.el:SetTitle(s) return self end

local function selectTab(tab)
    if Win.tab == tab and not Win.find then return end
    local from = Win.tab and Win.tab.index or 0
    Win.tab = tab
    closePop() focusOn(nil)
    if Win.find then Win.find = false Win.search.text = "" end
    -- The edge facing the new tab leads and the other follows, so the marker stretches.
    local y, down = tab.y or 0, tab.index > from
    Side.top.k, Side.top.d = down and 620 or 1500, down and 46 or 74
    Side.bot.k, Side.bot.d = down and 1500 or 620, down and 74 or 46
    to(Side.top, y) to(Side.bot, y + 30)
    jump(Body.sc.p, 0)
    Body.fresh = true
    Side.dirty = true relayout()
end

local Window = {}
Window.__index = Window
local function layoutSide()
    local y = 0
    for _, it in ipairs(Side.items) do
        if it.head then if y > 0 then y = y + 8 end it.y = y y = y + 24 else it.y = y y = y + 32 end
    end
    Side.total = y
    if Win.tab then jump(Side.top, Win.tab.y) jump(Side.bot, Win.tab.y + 30) end
    Side.dirty = true S.wake = true
end
function Window:Tab(a, b)
    local c = type(a) == "table" and a or { Title = a, Icon = b }
    local tab = setmetatable({ title = tostring(c.Title or c.Name or "Tab"), icon = c.Icon or "dot", items = {}, y = 0, index = #Win.tabs + 1 }, Tab)
    if type(tab.icon) ~= "string" then tab.icon = "dot" end
    tab.act = { o = Side, sc = Side.sc, hov = spring(0, SNAP, Side), click = function() selectTab(tab) end }
    Win.tabs[tab.index] = tab
    Side.items[#Side.items + 1] = tab
    if not Win.tab then Win.tab = tab end
    layoutSide() relayout()
    return tab
end
Window.AddTab, Window.CreateTab = Window.Tab, Window.Tab
function Window:Section(name)
    Side.items[#Side.items + 1] = { head = tostring(type(name) == "table" and name.Title or name) }
    layoutSide()
    return setmetatable({}, { __index = function(_, k) if k == "Tab" or k == "AddTab" then return function(_, ...) return Window:Tab(...) end end end })
end
function Window:SelectTab(i) local t = type(i) == "table" and i or Win.tabs[i] if t then selectTab(t) end end
function Window:SetTitle(s) Win.title = tostring(s) redraw() end
function Window:SetSubtitle(s) Win.sub = tostring(s) redraw() end
function Window:SetKeybind(k) Win.key = toVK(k) or Win.key Side.dirty = true S.wake = true end
function Window:Toggle() setOpen(not Win.open) end
function Window:Show() setOpen(true) end
function Window:Hide() setOpen(false) end
function Window:Dialog(c)
    local p = { title = tostring(c.Title or ""), lines = wrap(c.Content or "", 264, 12), buttons = {}, closing = {} }
    for i, b in ipairs(c.Buttons or { { Title = "OK" } }) do
        p.buttons[i] = { title = tostring(b.Title or b.Name or "OK"), act = { o = Dlg, hov = spring(0, SNAP, Dlg), prs = spring(0, BOUNCE, Dlg), click = function() push(b.Callback, p.title) p:Close() end } }
    end
    function p:Close() if Dlg.p == p and Dlg.on then Dlg.on = false to(Dlg.grow, 0) for _, f in ipairs(p.closing) do push(f, p.title) end S.wake = true end end
    function p:OnClosing(f) p.closing[#p.closing + 1] = f return p end
    p.OnClosed = p.OnClosing
    closePop() focusOn(nil)
    Dlg.p, Dlg.on, Dlg.fx, Dlg.fy = p, true, S.mx, S.my
    jump(Dlg.grow, 0) to(Dlg.grow, 1)
    setOpen(true)
    return p
end
Dlg.grow.fin = function() if not Dlg.on then release(Dlg) Dlg.p = nil end end

-- Painting the window ----------------------------------------------------------------

local Act = {
    bg = {}, veil = {},
    head = { o = Win, down = function() viewport() Win.fx, Win.fy = Win.x, Win.y end,
        drag = function(dx, dy)
            Win.x = round(clamp(Win.fx + dx, 60 - Win.w, S.vw - 60)) Win.y = round(clamp(Win.fy + dy, 0, S.vh - HEAD))
            Win.dirty = true S.wake = true
        end },
    size = { o = Win, hov = spring(0, SNAP, Win), down = function() Win.fw, Win.fh = Win.w, Win.h end,
        drag = function(dx, dy)
            Win.w, Win.h = round(clamp(Win.fw + dx, Win.minw or 470, 1400)), round(clamp(Win.fh + dy, Win.minh or 300, 1000))
            Win.dirty = true relayout()
        end },
    hide = { o = Win, hov = spring(0, SNAP, Win), click = function() setOpen(false) end },
    quit = { o = Win, hov = spring(0, SNAP, Win), click = function()
        Window:Dialog({ Title = "Unload " .. Win.title .. "?", Content = "The menu and everything it runs will stop.", Buttons = { { Title = "Unload", Callback = function() Kiri:Destroy() end }, { Title = "Keep it" } } })
    end },
}
Win.search = newField(Side, { ph = "Search", size = 12, change = function(s)
    Win.find = s ~= "" and s:lower() or false
    jump(Body.sc.p, 0) Body.fresh = false Side.dirty = true relayout()
end })

local function visibleHeight() return lerp(HEAD, Win.h, clamp(Win.fold.v, 0, 1.02)) end
local function place()      -- fade plus a small drop; short, because opening is frequent
    local a = clamp(Win.show.v, 0, 1)
    return Win.x, Win.y + (1 - a) * 10, a
end
local function paintWindow()
    local x, y, a = place()
    local w, h = Win.w, visibleHeight()
    begin(Win, a)
    rect(x, y, w, h, T.Bg, 11, 103)
    zone(Act.bg, x, y, w, h) zone(Act.head, x, y, w, HEAD)
    rect(x + 1, y + HEAD - 1, w - 2, 1, T.Line, 0, 105, clamp((h - HEAD) / 20, 0, 1))
    if h > HEAD + 30 then rect(x + Win.side, y + HEAD, 1, h - HEAD - 1, T.Line, 0, 105) end
    mark(x + 14, y + 12, 22, 106)
    text(Win.title, x + 47, y + 23, 14, T.Text, 106, 1, true)
    if Win.sub ~= "" then
        text(Win.sub, x + 55 + tw(Win.title, 14, true), y + 23.5, 12, T.Faint, 106)
    end
    local bx = x + w - 28
    rect(bx - 10, y + 12, 22, 22, T.Err, 6, 106, Act.quit.hov.v * 0.22)
    local qc = mix(T.Sub, T.Err, Act.quit.hov.v)
    line(bx - 3, y + 19, bx + 5, y + 27, qc, 107) line(bx + 5, y + 19, bx - 3, y + 27, qc, 107)
    rect(bx - 36, y + 12, 22, 22, T.Ctl, 6, 106, Act.hide.hov.v)
    line(bx - 30, y + 23, bx - 20, y + 23, mix(T.Sub, T.Text, Act.hide.hov.v), 107)
    zone(Act.hide, bx - 39, y + 8, 28, 30) zone(Act.quit, bx - 12, y + 8, 32, 30)
    if h > Win.h - 4 then
        local gx, gy, gc = x + w - 5, y + h - 5, mix(T.Ctl, T.Accent, Act.size.hov.v)
        line(gx - 8, gy, gx, gy - 8, gc, 125) line(gx - 4, gy, gx, gy - 4, gc, 125)
        zone(Act.size, x + w - 16, y + h - 16, 18, 18)
    end
    finish()
    Side.dirty = true Body.all = true
end
local function paintSide()
    local x, y, a = place()
    local h, sw = visibleHeight(), Win.side
    begin(Side, a, y + HEAD, y + h - 4)
    drawField(Win.search, x + 12, y + HEAD + 12, sw - 24, 28, 110, 28)
    icon("search", x + 20, y + HEAD + 20, 12, T.Faint, 113)
    local top, view = y + HEAD + 50, Win.h - HEAD - 50 - (Win.freeKey and 48 or 30)
    setExtent(Side.sc, Side.total or 0, view)
    local cb = Cb
    Ct, Cb = top, min(cb, top + view)
    zone(Side.sc.act, x, top, sw, view)
    local off = top - Side.sc.p.v
    if Win.tab and not Win.find then
        local t, b = Side.top.v, Side.bot.v
        rect(x + 10, off + t, sw - 20, b - t, T.Accent, 7, 110, 0.13)
    end
    for _, it in ipairs(Side.items) do
        local iy = off + it.y
        if it.head then text(it.head, x + 20, iy + 14, 11, T.Faint, 112)
        elseif iy > top - 34 and iy < Cb then
            local on, hov = Win.tab == it and not Win.find, it.act.hov.v
            if not on then rect(x + 10, iy, sw - 20, 30, T.CardHi, 7, 110, hov) end
            local col = on and T.Text or mix(T.Sub, T.Text, hov)
            icon(it.icon, x + 21 + (on and 0 or hov), iy + 8, 14, on and T.Accent or col, 112)
            text(fit(it.title, sw - 60, 13, on), x + 43, iy + 15, 13, col, 112, 1, on)
            zone(it.act, x + 10, iy, sw - 20, 31)
        end
    end
    Ct, Cb = y + HEAD, cb
    local low = y + Win.h - 17
    text(keyLabel(Win.key) .. " hides the menu", x + 16, low, 11, T.Faint, 112)
    if Win.freeKey then text(fit(keyLabel(Win.freeKey) .. (S.freed and " back to game" or " frees the mouse"), Win.side - 24, 11), x + 16, low - 17, 11, S.freed and T.Accent or T.Sub, 112) end
    finish()
end

local function bodyRect()
    local x, y, a = place()
    return x + Win.side + 13, y + HEAD + 1, Win.w - Win.side - 27, Win.h - HEAD - 2, a, y + visibleHeight() - 2
end
local function buildFlow(w)
    local old, flow = Body.flow, {}
    Body.mark = (Body.mark or 0) + 1
    local y = 8
    local Plain = { Section = true, Paragraph = true, Label = true, Divider = true, Configs = true }
    local function add(el)
        el.seen = Body.mark
        local prev = flow[#flow]
        if prev then prev.sep = not Plain[el.kind] and not Plain[prev.kind] and not prev.primary and not el.primary end
        el.sep, el.first = false, prev == nil
        el.y, el.h = y, (Kind[el.kind].height or rowH)(el, w)
        y = y + el.h
        flow[#flow + 1] = el
        el.dirty = true
    end
    if Win.find then
        for _, tab in ipairs(Win.tabs) do for _, el in ipairs(tab.items) do
            if not el.hidden and el.kind ~= "Section" and el.kind ~= "Divider" and el.kind ~= "Configs" and (el.title .. " " .. el.desc):lower():find(Win.find, 1, true) then add(el) end
        end end
    elseif Win.tab then
        for _, el in ipairs(Win.tab.items) do
            if not el.hidden and not (el.sec and el.sec.closed and el.kind ~= "Section") then add(el) end
        end
    end
    for i = 1, #old do if old[i].seen ~= Body.mark then release(old[i]) end end
    Body.flow, Body.total = flow, y + 6
end
local function paintBody()
    local x, y, w, h, a, cut = bodyRect()
    if Body.relay then
        Body.relay = false
        buildFlow(w)
        local fresh = Body.fresh
        if fresh then       -- rows arrive one after another, 12ms apart
            local n, on = 0, fresh == true
            for _, el in ipairs(Body.flow) do
                if on and n < 12 and (fresh == true or el.sec == fresh) then el.enter.v, el.enter.s = 0, 0 to(el.enter, 1, n * 0.012) n = n + 1 end
                if el == fresh then on = true end
            end
            Body.fresh = false
        end
    end
    local sc, all = Body.sc, Body.all
    if Body.dirty or all then
        setExtent(sc, Body.total, h)
        all = true
        begin(Body, a, y, cut)
        zone(sc.act, x - 12, y, w + 24, h)
        scrollbar(sc, x + w + 4, y, 122)
        if #Body.flow == 0 then text(Win.find and "Nothing matches \"" .. Win.find .. "\"" or "Nothing here yet", x + w * 0.5, y + h * 0.5 - 8, 13, T.Faint, 112, 1, false, true) end
        finish()
        Body.all = false
    end
    local top, flow = y - sc.p.v, Body.flow
    for i = 1, #flow do
        local el = flow[i]
        local ey = top + el.y
        if ey + el.h > y and ey < cut then
            if all or el.dirty then
                local e = el.enter.v
                begin(el, a * clamp(e, 0, 1) * (el.locked and 0.4 or 1), y, cut)
                Kind[el.kind].paint(el, x, ey + (1 - e) * 10, w, el.h, 110)
                if el.locked then Zn.n = 0 end
                finish()
            end
        elseif el.layer then release(el) end
    end
end

local function paintPop()
    local el = Pop.el
    if not el then return end
    local g = Pop.grow.v
    local h = Pop.h * clamp(g, 0, 1.04)
    local y = Pop.up and Pop.y + Pop.h - h or Pop.y
    begin(Pop, clamp(g * 2, 0, 1), y, y + h)
    Ct, Cb = -1e5, 1e5
    rect(Pop.x, y, Pop.w, h, T.Card, 9, 200) ring(Pop.x, y, Pop.w, h, T.Line, 9, 201)
    zone(Act.veil, Pop.x, y, Pop.w, h)
    Ct, Cb = y + 2, y + h - 2
    Kind[el.kind].pop(el, Pop.x, Pop.y, Pop.w, Pop.h, 202)
    if not Pop.on then Zn.n = 0 end
    finish()
end
local function paintDialog()
    local p = Dlg.p
    if not p then return end
    local g = clamp(Dlg.grow.v, 0, 1.03)
    begin(Dlg, 1)
    rect(Win.x, Win.y, Win.w, Win.h, T.Black, 11, 300, 0.55 * min(g, 1)) zone(Act.veil, Win.x, Win.y, Win.w, Win.h)
    local w, h = 300, 94 + #p.lines * 17
    -- grows out of the point that opened it
    local s = lerp(0.35, 1, g)
    local cx, cy = lerp(Dlg.fx, Win.x + Win.w * 0.5, g), lerp(Dlg.fy, Win.y + Win.h * 0.5, g)
    local x, y = cx - w * s * 0.5, cy - h * s * 0.5
    A = min(1, g * 1.6)
    rect(x, y, w * s, h * s, T.Card, 11, 301) ring(x, y, w * s, h * s, T.Line, 11, 302)
    A = clamp((g - 0.6) / 0.35, 0, 1)
    text(fit(p.title, w - 36, 14, true), x + 18, y + 24, 14, T.Text, 303, 1, true)
    for i = 1, #p.lines do text(p.lines[i], x + 18, y + 29 + i * 17, 12, T.Sub, 303) end
    local n = #p.buttons
    local bw = (w - 36 - (n - 1) * 8) / n
    for i = 1, n do
        local b = p.buttons[i]
        local bx, by, q = x + 18 + (i - 1) * (bw + 8), y + h - 42, b.act.prs.v
        rect(bx + q * 1.5, by + q, bw - q * 3, 28 - q * 2, i == 1 and mix(T.Accent, T.White, b.act.hov.v * 0.14) or mix(T.Ctl, T.Faint, b.act.hov.v * 0.25), 7, 303)
        text(fit(b.title, bw - 12, 12, true), bx + bw * 0.5, by + 14, 12, i == 1 and T.OnAccent or T.Text, 304, 1, true, true)
        if Dlg.on then zone(b.act, bx, by, bw, 28) end
    end
    finish()
end

-- Notifications -------------------------------------------------------------------------

local function stackToasts()
    local y = 0
    for i = #Toasts, 1, -1 do
        local t = Toasts[i]
        if not t.dying then to(t.off, y) y = y + t.h + 8 end
    end
end
local function dropToast(t) if not t.dying then t.dying = true to(t.p, 0) stackToasts() end end
function Kiri:Notify(a, b, c, d)
    local n = type(a) == "table" and a or { Title = a, Content = b, Type = type(c) == "string" and c or nil, Duration = d or (type(c) == "number" and c) or 4 }
    local t = newOwner({ title = tostring(n.Title or ""), lines = wrap(n.Content or "", 244, 12), kind = n.Type, born = S.now, life = n.Duration, btn = {} })
    if n.SubContent then for _, s in ipairs(wrap(n.SubContent, 244, 12)) do t.lines[#t.lines + 1] = s end end
    while #t.lines > 6 do table.remove(t.lines) end
    if #t.lines == 1 and t.lines[1] == "" then t.lines = {} end
    for i, x in ipairs(n.Buttons or {}) do t.btn[i] = { title = tostring(x.Title or x.Name), act = { o = t, hov = spring(0, SNAP, t), click = function() push(x.Callback, t.title) dropToast(t) end } } end
    t.h = 36 + #t.lines * 16 + (#t.lines > 0 and 4 or 0) + (#t.btn > 0 and 32 or 0)
    t.p, t.off = spring(0, POP, t), spring(0, POP, t, 0.3)
    t.act = { o = t, hov = spring(0, SNAP, t), click = function() dropToast(t) end }
    t.p.fin = function() if t.dying then release(t) for i = #Toasts, 1, -1 do if Toasts[i] == t then table.remove(Toasts, i) end end end end
    Toasts[#Toasts + 1] = t
    viewport() start()
    local alive = 0
    for i = #Toasts, 1, -1 do if not Toasts[i].dying then alive = alive + 1 if alive > 4 then dropToast(Toasts[i]) end end end
    to(t.p, 1) stackToasts()
    S.wake = true
    t.Close = dropToast
    return t
end
local function paintToast(t)
    local vw, vh = S.vw, S.vh
    local g = t.p.v
    local w = 280
    -- comes in on a curve instead of a straight line
    local x = vw - 18 - w + (1 - g) * 90
    local y = vh - 18 - t.h - t.off.v + sin(clamp(g, 0, 1) * 3.1416) * 12
    begin(t, clamp(g * 1.3, 0, 1))
    local col = t.kind == "Success" and T.Ok or (t.kind == "Warning" and T.Warn or (t.kind == "Error" and T.Err or T.Accent))
    rect(x, y, w, t.h, mix(T.Card, T.CardHi, t.act.hov.v), 9, 400) ring(x, y, w, t.h, T.Line, 9, 401)
    circle(x + 17, y + 18, 3.5, col, 402, 1, true)
    text(fit(t.title, w - 44, 13, true), x + 28, y + 18, 13, T.Text, 402, 1, true)
    for i = 1, #t.lines do text(t.lines[i], x + 28, y + 21 + i * 16, 12, T.Sub, 402) end
    if t.life then rect(x + 10, y + t.h - 3, (w - 20) * clamp(1 - (S.now - t.born) / t.life, 0, 1), 1.4, col, 0, 402, 0.7) end
    if not t.dying then
        zone(t.act, x, y, w, t.h)
        local bx = x + 28
        for _, b in ipairs(t.btn) do
            local bw = tw(b.title, 12, true) + 22
            rect(bx, y + t.h - 34, bw, 24, mix(T.Ctl, T.Accent, b.act.hov.v * 0.3), 6, 402) text(b.title, bx + bw * 0.5, y + t.h - 22, 12, T.Text, 403, 1, true, true)
            zone(b.act, bx, y + t.h - 34, bw, 24)
            bx = bx + bw + 6
        end
    end
    finish()
end

-- Input --------------------------------------------------------------------------------------

local function scan(owner)
    local z, mx, my = owner.zones, S.mx, S.my
    for i = z.n, 1, -1 do
        local q = z[i]
        if mx >= q.x and mx < q.x2 and my >= q.y and my < q.y2 then return q.act end
    end
end
local function hitTest()
    for i = #Toasts, 1, -1 do local a = scan(Toasts[i]) if a then return a end end
    if not Win.open then return nil end
    if Dlg.p then return scan(Dlg) end
    local a = Pop.on and scan(Pop) if a then return a end
    a = scan(Side) if a then return a end
    if Win.layer then
        local w = scan(Win)
        if not w then return nil end
        if w ~= Act.bg then return w end
        a = scan(Body)
        if a == Body.sc.bar then return a end
        local flow = Body.flow
        for i = 1, #flow do if flow[i].layer then local e = scan(flow[i]) if e then return e end end end
        return a or w
    end
end
local function setHot(a)
    local old = S.hot
    if old == a then return end
    S.hot = a
    if old and old.hov and old ~= S.press then to(old.hov, 0) end
    if a and a.hov and (not S.press or S.press == a) then to(a.hov, 1) end
end
local function pointer(down, moved)
    local was = S.down
    S.down = down
    local p = S.press
    if down and not was then
        local a = S.hot
        if Pop.on and (not a or a.o ~= Pop) and a ~= Act.veil then
            local el = Pop.el
            closePop()
            if a and a.el == el then return end     -- the same click should not reopen it
        end
        if S.focus and (not a or a.field ~= S.focus) then focusOn(nil) end
        if S.listen then local b = S.listen S.listen = nil b.el.dirty = true S.wake = true if a == b.act then return end end
        if not a then return end
        S.press, S.px, S.py, S.pulling = a, S.mx, S.my, a.sc and a == a.sc.act or false
        if a.sc then a.sc.from, a.sc.vel = a.sc.p.v, 0 if a.sc.p.on then to(a.sc.p, a.sc.p.v) a.sc.p.s = 0 end end
        if a.prs then to(a.prs, 1) end
        if a.down then a.down() end
    elseif down and p then
        local dx, dy = S.mx - S.px, S.my - S.py
        if S.pulling then if moved or p.sc.vel ~= 0 then scrollDrag(p.sc, dy) end
        elseif p.drag then if moved then p.drag(dx, dy) end
        else
            if p.sc and p.sc.max > 0 and abs(dy) > 7 then   -- a press that moves becomes a scroll
                if p.prs then to(p.prs, 0) end
                if p.hov then to(p.hov, 0) end
                p.sc.from = p.sc.p.v S.py = S.my S.pulling = true
            elseif p.prs then to(p.prs, S.hot == p and 1 or 0) end      -- slide off to cancel
        end
    elseif was and not down and p then
        S.press = nil
        if p.prs then to(p.prs, 0) end
        if S.pulling then scrollThrow(p.sc)
        else
            if p.up then p.up() end
            if p.click and S.hot == p then p.click() end
        end
        S.pulling = false
        if p.hov and S.hot ~= p then to(p.hov, 0) end
        if S.hot and S.hot.hov then to(S.hot.hov, 1) end
    end
end
local function keys()
    if S.listen then
        local b = S.listen
        for i = 1, #Scan do
            local vk = Scan[i]
            if edgeKey(vk) then
                S.listen = nil
                if vk ~= 27 then
                    b.vk = (vk ~= 8 and vk ~= 46) and vk or nil
                    b.down, S.keyWas, S.freeWas = true, true, true
                    if b.el.bind == b then b.el:SetValue(b.vk) end
                    ping(b.el)
                end
                b.el.dirty = true S.wake = true
                return
            end
        end
        return
    end
    if S.focus then typeInto(S.focus) return end
    local d = keyDown(Win.key) and true or false
    if d and not S.keyWas and not S.dying then setOpen(not Win.open) end
    S.keyWas = d
    d = Win.freeKey and keyDown(Win.freeKey) and true or false
    if d and not S.freeWas and not S.dying then
        if S.freed or (Win.open and not mouseLocked()) then setOpen(false, true) else setOpen(true) freeMouse(true) end
    end
    S.freeWas = d
    for i = 1, #Binds do
        local b = Binds[i]
        if b.vk then
            d = keyDown(b.vk) and true or false
            if d ~= b.down then
                b.down = d
                if d then b.live = true end
                if b.live and b.fire and not b.skip and not b.el.locked then b.fire(b, d) end
                if not d then b.live = false end
            end
        end
    end
    if S.over and Win.open then
        local sc = Pop.on and Pop.sc or (S.mx < Win.x + Win.side and Side.sc or Body.sc)
        if sc.max > 0 then
            if edgeKey(34) then scrollBy(sc, sc.view * 0.8) elseif edgeKey(33) then scrollBy(sc, -sc.view * 0.8) end
        end
    end
end

-- Mouse wheel. Scripts cannot read it, so KiriWheel.exe counts notches into a file ("session total").
-- Read only while the mouse is over the menu; without the program this does nothing.
local Wheel = { at = -10, retry = -10, id = nil, total = 0 }
local function wheel(now)
    if not (S.over and Win.open) or Dlg.on or now < Wheel.retry then return end
    local fresh = now - Wheel.at > 0.25         -- just arrived: ignore what was scrolled elsewhere
    Wheel.at = now
    local ok, data = pcall(readfile, "kiri_wheel.txt")
    local id, total = nil, nil
    if ok and type(data) == "string" then id, total = data:match("^(%d+) (%-?%d+)") end
    total = tonumber(total)
    if not total then Wheel.retry, Wheel.id = now + 2, nil return end
    local d = total - Wheel.total
    local same = id == Wheel.id and not fresh
    Wheel.id, Wheel.total = id, total
    if not same or d == 0 or S.press then return end
    -- The list under the mouse if it can scroll, otherwise the page.
    local sc = Body.sc
    if Pop.on then
        if S.hot and S.hot.o == Pop then sc = Pop.sc else closePop() end
    elseif S.mx < Win.x + Win.side and Side.sc.max > 0 then sc = Side.sc end
    local way = d > 0 and -1 or 1
    if (way < 0 and sc.p.g <= 0) or (way > 0 and sc.p.g >= sc.max) then
        to(sc.p, sc.p.g + way)  to(sc.p, clamp(sc.p.g, 0, sc.max))      -- nothing left: a small bounce
        sc.p.s = way * 240
    else scrollBy(sc, clamp(-d / 120 * 64, -sc.view, sc.view)) end
end

-- A pointer of our own while the mouse is freed: games that lock the mouse usually hide the real one.
local Cur = newOwner({ on = false })
local function paintCursor()
    begin(Cur, 1)
    circle(S.mx, S.my, 5, T.Black, 400, 0.75, true)
    circle(S.mx, S.my, 3.5, T.White, 401, 1, true)
    finish()
end

-- The one loop ----------------------------------------------------------------------------------

local function step()
    local now = clock()
    if now < S.nextAt then return end
    local busy = S.wake or #Active > 0
    local dt = min(now - S.lastAt, 0.05)
    S.now, S.lastAt, S.dt = now, now, dt
    S.nextAt = now + ((busy or S.press) and 0.0075 or 0.0155)

    local moved, edged = false, false
    if rbxActive() and not S.dying then
        local mx, my, d = Mouse.X, Mouse.Y, mouse1() and true or false
        moved = mx ~= S.mx or my ~= S.my
        edged = d ~= S.down
        S.mx, S.my = mx, my
        -- A mouse that sits on the exact centre is the game's: clicks go there, not to the menu under it.
        local vw, vh = viewport()
        if abs(mx - vw / 2) > 1 or abs(my - vh / 2) > 1 then S.lockAt = false elseif not S.lockAt then S.lockAt = now end
        local pin = S.lockAt and now - S.lockAt > 0.35 and not S.press and not S.focus and Win.freeKey and true or false
        if pin and S.flagged and memory_read("byte", S.flag) == 1 then pin = false end      -- just resting there
        if pin ~= S.pinned then S.pinned = pin S.rehit = true end
        if moved or edged or S.rehit then
            S.rehit = false
            if Win.open or #Toasts > 0 then
                local a = not pin and hitTest() or nil
                S.over = a ~= nil
                setHot(a)
                pointer(d, moved)
            else S.down, S.over = d, false setHot(nil) end
        elseif S.press then pointer(d, false) end
        local d2 = mouse2() and true or false
        if d2 and not S.down2 and S.hot and S.hot.alt then S.hot.alt() end
        S.down2 = d2
        if S.freed and S.pinned and not S.hold then      -- Roblox's menu was closed by hand: back to the game
            S.freed, S.flagged = false, false
            setOpen(false, true)
        end
        if not S.hold then keys() wheel(now) end
        local block = Win.blockInput and not S.hold and ((Win.open and S.over) or S.focus ~= nil) or false
        if block ~= S.blocked and setrobloxinput then S.blocked = block pcall(setrobloxinput, not block) end
    end
    if S.focus then
        local on = (now - S.blink) % 1 < 0.55
        if on ~= S.blinkOn then S.blinkOn = on S.focus.act.o.dirty = true S.wake = true end
    end
    for i = #Toasts, 1, -1 do
        local t = Toasts[i]
        if t.life and not t.dying then
            if now - t.born > t.life and S.hot ~= t.act then dropToast(t)
            elseif now - (t.drawn or 0) > 0.033 then t.drawn = now t.dirty = true S.wake = true end
        end
    end
    local cur = S.freed and Win.open and not S.dying and not S.hold
    if cur then if moved or not Cur.on then Cur.on = true paintCursor() end
    elseif Cur.on then Cur.on = false release(Cur) end
    if #Active > 0 then runSprings(dt) end
    if S.wake then
        S.wake = false
        S.frames = S.frames + 1
        if Win.open or Win.show.v > 0.01 then
            if Win.dirty then paintWindow() end
            if Side.dirty then paintSide() end
            paintBody()
        end
        if Pop.el and Pop.dirty then paintPop() end
        if Dlg.p and (Dlg.dirty or Win.dirty) then paintDialog() end
        for i = #Toasts, 1, -1 do if Toasts[i].dirty then paintToast(Toasts[i]) end end
        S.rehit = true
    end
    if #Queue > 0 then flush() end
end

-- Objects are freed from a separate thread: doing it inside the callback can crash.
local Conn
local function cleanup()
    S.dead = true
    unblock()
    if S.flagged then setFlag(0) end
    local owners = { Win, Side, Body, Pop, Dlg, Cur }
    for _, t in ipairs(Toasts) do owners[#owners + 1] = t end
    for _, tab in ipairs(Win.tabs) do for _, el in ipairs(tab.items) do owners[#owners + 1] = el end end
    for _, o in ipairs(owners) do pcall(release, o) end
    for _, l in ipairs(FreeLayers) do for i = 1, #KINDS do for _, c in ipairs(l[KINDS[i]]) do pcall(function() c.o:Remove() end) end end end
    FreeLayers = {}
    if Conn then pcall(function() Conn:Disconnect() end) Conn = nil end
    Kiri.Loaded = false
    if _G.Kiri == Kiri then _G.Kiri = nil end
end
-- A reload keeps the mouse free: the new copy is told, and gives it back later.
Kiri._kill = function() if S.flagged then setFlag(0) elseif S.freed then _G.KiriFreed = true end if not Kiri.Unloaded then Kiri.Unloaded = true for _, fn in ipairs(Win.onUnload or {}) do pcall(fn) end end cleanup() end
local errors = 0
function start()
    if Conn or S.dead then return end
    Kiri.Loaded = true
    S.now = clock() S.lastAt = S.now
    Conn = RunService.RenderStepped:Connect(function()
        if S.dead then return end
        local ok, err = pcall(step)
        if not ok then
            errors = errors + 1
            if errors <= 5 then log("[Kiri] " .. tostring(err)) end
        end
        if S.dead then task.spawn(function() task.wait(0.1) cleanup() end) end
    end)
end

-- Library ------------------------------------------------------------------------------------------

function Kiri:CreateWindow(a, b)
    local c = type(a) == "table" and a or { Title = a, SubTitle = b }
    Win.title, Win.sub = tostring(c.Title or c.Name or "Kiri"), tostring(c.SubTitle or c.Subtitle or c.Author or "")
    if c.Size then Win.w, Win.h = c.Size.X or c.Size[1], c.Size.Y or c.Size[2] end
    if c.MinSize then Win.minw, Win.minh = c.MinSize.X or c.MinSize[1], c.MinSize.Y or c.MinSize[2] end
    Win.side = c.TabWidth or c.SidebarWidth or Win.side
    Win.key = toVK(c.MinimizeKey or c.ToggleKey or c.Keybind or "End") or 35
    local fk = c.MouseKey
    if fk == nil then fk = "Insert" end
    Win.freeKey = fk and toVK(fk) or false        -- MouseKey = false turns it off
    S.keyWas, S.freeWas = true, true
    S.freed, _G.KiriFreed = _G.KiriFreed == true and Win.freeKey ~= false, false
    Win.blockInput = c.BlockInput ~= false
    if c.Accent then Custom = c.Accent end
    applyTheme(Palettes[c.Theme or ""] and c.Theme or "Dusk")
    Kiri:SetFolder(c.Folder or c.ConfigName or Kiri.Folder or "Kiri")
    S.now = clock()
    S.vpAt = -10
    local vw, vh = viewport()
    Win.w, Win.h = min(Win.w, vw - 20), min(Win.h, vh - 20)
    Win.x, Win.y = floor((vw - Win.w) / 2), floor((vh - Win.h) / 2)
    start()
    Win.fold.v, Win.fold.g = 0, 0
    if c.Hidden or c.StartHidden then Win.fold.v, Win.fold.g, Win.told = 1, 1, true
    else Body.fresh = true setOpen(true) to(Win.fold, 1, 0.06) end
    return setmetatable({}, Window)
end
function Kiri:SetTheme(name) if applyTheme(name) then Body.all = true redraw() Pop.dirty = true Dlg.dirty = true for _, fn in ipairs(Win.onTheme or {}) do push(fn, "OnThemeChanged", name) end end return self end
function Kiri:SetAccent(c)
    if type(c) == "string" then c = hex(c) end
    Custom = c
    return self:SetTheme(Kiri.Theme)
end
function Kiri:AddTheme(name, p)
    local base, out = Palettes[p.Base or "Dusk"], {}
    for k, v in pairs(base) do out[k] = p[k] or v end
    if not Palettes[name] then Kiri.Themes[#Kiri.Themes + 1] = name end
    Palettes[name] = out
end
function Kiri:Minimize() setOpen(not Win.open) end
function Kiri:OnUnload(fn) Win.onUnload = Win.onUnload or {} table.insert(Win.onUnload, fn) return self end
function Kiri:OnMinimized(fn) Win.onMin = Win.onMin or {} table.insert(Win.onMin, fn) return self end
function Kiri:OnThemeChanged(fn) Win.onTheme = Win.onTheme or {} table.insert(Win.onTheme, fn) return self end
-- Unloading folds the window into its title bar, then lets it go.
function Kiri:Destroy()
    if Kiri.Unloaded then return end
    Kiri.Unloaded = true
    for _, fn in ipairs(Win.onUnload or {}) do pcall(fn) end
    closePop()
    if S.blocked and setrobloxinput then pcall(setrobloxinput, true) S.blocked = false end
    S.dying = true
    for _, t in ipairs(Toasts) do dropToast(t) end
    if not Win.open then S.dead = true task.spawn(function() task.wait(0.1) cleanup() end) return end
    Dlg.on = false to(Dlg.grow, 0)
    Win.fold.fin = function() setOpen(false, true) end
    to(Win.fold, 0)
end
Window.Destroy = function() Kiri:Destroy() end
Window.Notify = function(_, ...) return Kiri:Notify(...) end
function Kiri:Stats() return { Objects = S.objects, Writes = S.writes, Paints = S.paints, Frames = S.frames, Animating = #Active, Errors = errors } end

-- Configs: plain text, one element per line (JSONDecode is not reliable everywhere) ------------------------

local function esc(s) return (tostring(s):gsub("[%%\t\r\n,]", function(c) return string.format("%%%02X", c:byte()) end)) end
local function unesc(s) return (s:gsub("%%(%x%x)", function(h) return string.char(tonumber(h, 16)) end)) end
-- Names are reduced to letters, digits, _ - and spaces, so a config can never point outside its folder.
local RESERVED = { CON = true, PRN = true, AUX = true, NUL = true }
local function path(name)
    local n = Kiri.CleanName(name):sub(1, 64)
    local u = n:upper()
    if n == "" or RESERVED[u] or u:match("^COM%d$") or u:match("^LPT%d$") then n = "_" .. n end
    return Kiri.Folder .. "/" .. n .. ".cfg"
end
Kiri.Ignore = {}
-- Folder may hold subfolders (a/b) but no dots, drive letters or leading slashes, so it stays in the workspace.
function Kiri:SetFolder(name)
    local f = tostring(name or "Kiri"):gsub("\\", "/"):gsub("[^%w_%- /]", "_"):gsub("/+", "/"):gsub("^[/%s]+", ""):gsub("[/%s]+$", "")
    Kiri.Folder = f ~= "" and f or "Kiri"
    return self
end
function Kiri:SetIgnoreIndexes(list) for _, id in ipairs(list) do Kiri.Ignore[id] = true end return self end
function Kiri:Export()
    local out = {}
    for id, el in pairs(Kiri.Options) do
        if not Kiri.Ignore[id] and not (id == "kiri_accent" and not Custom) then
            local k, v, s = el.kind, el._v, nil
            if k == "Toggle" then s = v and "1" or "0" if el.keybind then s = s .. "," .. (el.keybind.vk or 0) .. "," .. el.keybind.mode end
            elseif k == "Slider" then s = tostring(v)
            elseif k == "Input" then s = esc(v)
            elseif k == "Keybind" then s = (el.bind.vk or 0) .. "," .. el.bind.mode
            elseif k == "ColorPicker" then s = toHex(v) .. (el.alpha and "," .. el.alpha or "")
            elseif k == "Dropdown" then
                local picked = {}
                for _, o in ipairs(el.list) do if (el.multi and v[o]) or (not el.multi and v == o) then picked[#picked + 1] = esc(shown(el, o)) end end
                s = table.concat(picked, ",")
            end
            if s then out[#out + 1] = esc(id) .. "\t" .. s end
        end
    end
    table.sort(out)
    return table.concat(out, "\n")
end
function Kiri:Import(data)
    for row in (data .. "\n"):gmatch("(.-)\r?\n") do
        local id, s = row:match("^(.-)\t(.*)$")
        local el = id and Kiri.Options[unesc(id)]
        if el then
            local part = {}
            for p in (s .. ","):gmatch("(.-),") do part[#part + 1] = p end
            local k = el.kind
            if k == "Toggle" then
                el:SetValue(part[1] == "1")
                if el.keybind and part[2] then el.keybind.vk = vkOk(part[2]) el.keybind.mode = MODES[part[3]] and part[3] or "Toggle" el.keybind.down = true el.dirty = true end
            elseif k == "Slider" then el:SetValue(tonumber(part[1]))
            elseif k == "Input" then el:SetValue(unesc(s))
            elseif k == "Keybind" then el:SetValue({ vkOk(part[1]) or false, MODES[part[2]] and part[2] or nil })
            elseif k == "ColorPicker" then local a = tonumber(part[2]) if a and a == a then el.alpha = clamp(a, 0, 1) end el:SetValue(part[1])
            elseif k == "Dropdown" then
                local want, set, one = {}, {}, nil
                for _, p in ipairs(part) do if p ~= "" then want[unesc(p)] = true end end
                for _, o in ipairs(el.list) do if want[shown(el, o)] then set[o] = true one = one == nil and o or one end end
                if el.multi then el:SetValue(set) elseif one ~= nil or el.null then el:SetValue(one) end
            end
        end
    end
    S.wake = true
end
function Kiri.CleanName(name) return (tostring(name or ""):gsub("[^%w_%- ]", "_"):gsub("^%s+", ""):gsub("%s+$", "")) end
function Kiri:SaveConfig(name)
    local ok = pcall(function()
        if not isfolder(Kiri.Folder) then makefolder(Kiri.Folder) end
        writefile(path(name or "default"), Kiri:Export())
    end)
    if ok then Kiri.Active = Kiri.CleanName(name or "default") if Kiri._refresh then Kiri._refresh() end end
    return ok
end
function Kiri:LoadConfig(name)
    local p = path(name or "default")
    local ok, data = pcall(function() return isfile(p) and readfile(p) or nil end)
    if not ok or type(data) ~= "string" then return false end
    Kiri:Import(data)
    Kiri.Active = Kiri.CleanName(name or "default")
    Body.all, S.wake = true, true
    return true
end
function Kiri:DeleteConfig(name) return pcall(function() delfile(path(name)) end) end
function Kiri:GetConfigs()
    local out = {}
    local ok, files = pcall(function() return isfolder(Kiri.Folder) and listfiles(Kiri.Folder) or {} end)
    for _, f in ipairs(ok and files or {}) do local n = tostring(f):match("([^/\\]+)%.cfg$") if n then out[#out + 1] = n end end
    table.sort(out)
    return out
end
function Kiri:SetAutoload(name) return pcall(function() if not isfolder(Kiri.Folder) then makefolder(Kiri.Folder) end writefile(Kiri.Folder .. "/autoload.txt", name or "") end) end
function Kiri:GetAutoload()
    local ok, name = pcall(function() local p = Kiri.Folder .. "/autoload.txt" return isfile(p) and readfile(p) or "" end)
    return ok and type(name) == "string" and name or ""
end
function Kiri:LoadAutoloadConfig()
    local name = Kiri:GetAutoload()
    return name ~= "" and Kiri:LoadConfig(name)
end

-- Ready-made settings ---------------------------------------------------------------------------------

function Window:BuildInterfaceSection(tab)
    local s = tab:Section("Interface")
    s:Dropdown({ Title = "Theme", Id = "kiri_theme", Values = Kiri.Themes, Default = Kiri.Theme, Callback = function(v) Kiri:SetTheme(v) end })
    local a = s:ColorPicker({ Title = "Accent", Id = "kiri_accent", Description = "Colour used for anything switched on", Default = T.Accent, Callback = function(c) Kiri:SetAccent(c) end })
    Kiri:OnThemeChanged(function() if not Custom then a._v, a.grid, a.dirty = T.Accent, nil, true a.hsv = { hsvOf(T.Accent) } S.wake = true end end)
    local k = s:Keybind({ Title = "Menu key", Default = Win.key, ChangedCallback = function(n) local vk = toVK(n) if vk then Win.key = vk S.keyWas = true Side.dirty = true S.wake = true end end })
    k.bind.skip = true
    if Win.freeKey then
        local f = s:Keybind({ Title = "Mouse key", Description = "Opens the menu and frees the mouse. Again to go back", Default = Win.freeKey, ChangedCallback = function(n) Win.freeKey = toVK(n) or false S.freeWas = true Side.dirty = true S.wake = true end })
        f.bind.skip = true
    end
    s:Button({ Title = "Unload", Danger = true, Description = "Stops the script and removes the menu", Callback = function() Act.quit.click() end })
end
function Window:BuildConfigSection(tab)
    tab:Section("Configs"):ConfigList({})
end
function Window:SettingsTab(title)
    local tab = self:Tab(title or "Settings", "settings")
    self:BuildInterfaceSection(tab)
    self:BuildConfigSection(tab)
    return tab
end

_G.Kiri = Kiri
return Kiri
