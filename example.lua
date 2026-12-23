-- Kiri example: every control.
loadstring(game:HttpGet("https://raw.githubusercontent.com/kurx3/kiri/main/kiri.lua"))()
local Kiri = _G.Kiri

local Window = Kiri:CreateWindow({
    Title = "Kiri Hub",
    SubTitle = "v1.0",
    Theme = "Dusk",         -- Dusk, Ink, Fern, Tide, Ember, Plum, Paper
    MinimizeKey = "End",
    MouseKey = "Insert",    -- opens the menu and releases the cursor
    Folder = "KiriHub",       -- where configs are saved
    -- Hidden = true,       -- start without showing the window
})

local Main = Window:Tab("Main", "house")

Main:Paragraph("Welcome", "Drag a list to scroll it, use Page Up and Page Down, or run KiriWheel.exe for the mouse wheel. Click a number to type it.")

-- One line: title, values, function. Extra options go in a table at the end.
Main:Section("Player")
Main:Toggle("Auto farm", false, function(on) print("Auto farm:", on) end, { Id = "farm", Keybind = "F", Desc = "Right-click the key to switch to hold" })
Main:Slider("Walk speed", 16, 100, 16, function(v) print("Speed:", v) end, { Id = "speed" })
Main:Dropdown("Weapon", { "Sword", "Bow", "Staff" }, "Sword", function(v) print("Weapon:", v) end, { Id = "weapon" })
Main:Button("Say hi", function() Kiri:Notify({ Title = "Hi!", Content = "Button clicked", Type = "Success", Duration = 3 }) end)

-- Or the table form.
local More = Main:Section("More")
More:AddDropdown({ Id = "targets", Title = "Targets", Multi = true, Values = { "Head", "Torso", "Arms", "Legs" }, Default = { "Head" }, Callback = function(set)
    for part in pairs(set) do print("Target:", part) end
end })
More:AddKeybind({ Id = "dash", Title = "Dash", Default = "Q", Mode = "Hold", Callback = function(held) print("Dash:", held) end })
More:AddInput({ Id = "name", Title = "Display name", Placeholder = "type here", Callback = function(text) print("Name:", text) end })
More:AddSlider({ Id = "smooth", Title = "Smoothing", Description = "Higher is slower", Min = 0, Max = 1, Default = 0.35, Rounding = 2 })

Window:Section("Other")
local Visuals = Window:Tab("Visuals", "eye")
Visuals:Toggle("Boxes", true, { Id = "boxes" })
Visuals:Toggle("Names", true, { Id = "names" })
Visuals:Toggle("Tracers", false, { Id = "tracers" })
Visuals:AddColorPicker({ Id = "espcolor", Title = "ESP colour", Default = Color3.fromRGB(167, 139, 250), Callback = function(c) print(c.R, c.G, c.B) end })
Visuals:Slider("Max distance", 50, 2000, 600, { Id = "dist", Suffix = " st" })

Window:SettingsTab()        -- theme, accent, menu key, configs, unload
Kiri:LoadAutoloadConfig()

Kiri:OnUnload(function() print("menu unloaded") end)
-- Read values anywhere:  Kiri.Options.speed.Value   Kiri.Options.dash:GetState()
