<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="assets/logo-dark.webp">
    <img src="assets/logo-light.webp" alt="Kiri" width="300">
  </picture>
</p>

<p align="center"><b>A lightweight, modern, sleek and fast GUI for scripting.</b></p>

<p align="center"><a href="https://kiridocs.pages.dev/"><b>Documentation</b></a></p>

<p align="center">
  <img src="assets/preview.webp" alt="The Kiri menu: Main, Visuals and Settings tabs, with toggles, a slider, a dropdown and a keybind" width="720">
</p>

<p align="center">Try this menu in your browser and copy its code from the <a href="https://kiridocs.pages.dev/#quick">Quick start</a>.</p>

## Features

- **Light and smooth:** Kiri only redraws what changes, so the menu stays smooth however many controls it has.
- **Modern design:** a clean layout with smooth, quiet animations.
- **All the controls you need:** toggles, sliders, dropdowns, buttons, keybinds, text boxes, colour pickers, text and dividers.
- **Easy to write:** most controls take one line of code.
- **Themes:** seven ready-made themes. You can also make your own or change the highlight colour.
- **Saved settings:** save your settings, switch between them, and load them automatically.
- **Search:** type in the search box to find any control on any tab.
- **Messages and prompts:** show short messages, or ask the user to confirm before an action.
- **Keeps working:** if one of your functions fails, Kiri shows the error and the rest of the menu keeps working.

## What you need

Kiri is one file and needs nothing else. Your executor must support `Drawing`, `loadstring` and `game:HttpGet`. To save settings, it must also support file functions such as `writefile`.

## Installation

Put these two lines at the top of your script. The first line loads Kiri. The second line gives you `Kiri` to use in the rest of your script.

```lua
loadstring(game:HttpGet("https://raw.githubusercontent.com/kurx3/kiri/main/kiri.lua"))()
local Kiri = _G.Kiri
```

You can also load Kiri from your own computer. Put `kiri.lua` in your executor's workspace folder and load it like this:

```lua
loadstring(readfile("kiri.lua"))()
local Kiri = _G.Kiri
```

## Quick start

Run this script to make a small menu. Every control is written the same way: a title, its values, then a function. That function is called a *callback*: Kiri runs it each time the control changes.

```lua
loadstring(game:HttpGet("https://raw.githubusercontent.com/kurx3/kiri/main/kiri.lua"))()
local Kiri = _G.Kiri

local Window = Kiri:CreateWindow("Kiri Hub", "v1.0")
local Main = Window:Tab("Main", "house")

Main:Toggle("Auto farm", false, function(on)
    print("Auto farm:", on)
end)

Main:Slider("Walk speed", 16, 100, 16, function(value)
    print("Speed:", value)
end)

Main:Button("Say hi", function()
    Kiri:Notify("Hi!", "Button clicked")
end)

Window:SettingsTab()
```

- Press **End** to show or hide the menu.
- If the game locks your mouse, press **Insert** to open the menu and free the mouse. Press it again to go back to the game.
- Running the script again replaces the old menu.

[`example.lua`](example.lua) is a full script that uses every control. The [documentation](https://kiridocs.pages.dev/) explains every option.

## Quick reference

| Code | What it makes |
| --- | --- |
| `Kiri:CreateWindow("Kiri Hub", "v1.0")` | A window with a title and a subtitle. |
| `Window:Tab("Main", "house")` | A tab with an icon. |
| `Window:Section("Other")` | A heading in the sidebar. |
| `Main:Section("Player")` | A heading inside the tab that can be folded. |
| `Main:Toggle("Fly", false, fn)` | An on/off switch. |
| `Main:Slider("Speed", 16, 100, 16, fn)` | A slider: lowest value, highest value, starting value. |
| `Main:Dropdown("Mode", { "A", "B" }, "A", fn)` | A dropdown. Give a list as the default to let users pick more than one. |
| `Main:Button("Click", fn)` | A button. |
| `Main:Keybind("Dash", "Q", fn)` | A key the user can change. |
| `Main:Input("Name", "hint", fn)` | A text box. |
| `Main:ColorPicker("Colour", color, fn)` | A colour picker. |
| `Main:Paragraph("Title", "Text")` | A block of text. |
| `Kiri:Notify("Title", "Text", "Success", 3)` | A pop-up message. The type and the number of seconds are optional. |
| `Window:SettingsTab()` | A Settings tab for the theme, highlight colour, keys and saved settings. |

`fn` is your callback: the function Kiri runs with the new value each time the control changes.

You can also write every control as a table, which names each setting. Give a control an `Id` so it is saved with your settings and you can read it later:

```lua
Main:AddSlider({ Id = "smooth", Title = "Smoothing", Min = 0, Max = 1, Default = 0.35, Rounding = 2 })
print(Kiri.Options.smooth.Value)
```

## Themes

Kiri has seven themes: **Dusk** (the default), **Ink**, **Fern**, **Tide**, **Ember**, **Plum** and **Paper**.

```lua
Kiri:SetTheme("Tide")
Kiri:SetAccent("F27FB2")         -- hex text or a Color3

Kiri:AddTheme("Mine", {
    Base = "Dusk",                -- colours you leave out come from this theme
    Bg = "101418",
    Accent = "FFB454",
})
Kiri:SetTheme("Mine")
```

## Closing the menu

When the menu is closed for good, stop your own loops and clean up:

```lua
Kiri:OnUnload(function()
    print("menu closed")
end)

Kiri:Destroy()   -- removes the menu and gives the mouse and keyboard back to the game
```

## Mouse wheel (optional)

You can always scroll lists by dragging them or with Page Up and Page Down. Scripts can't read the mouse wheel, so wheel scrolling needs KiriWheel, a small optional program for Windows.

While Roblox is the window in front, KiriWheel counts how far the wheel turns and writes that number to `kiri_wheel.txt` in its own folder. It does not record keys, clicks or where the mouse is.

Its full code is in [`tools/KiriWheel.cs`](tools/KiriWheel.cs), so you can read it and build it yourself. Open a terminal in its folder and run this command, which uses a compiler that comes with Windows:

```
C:\Windows\Microsoft.NET\Framework64\v4.0.30319\csc.exe /target:winexe /optimize KiriWheel.cs
```

Put `KiriWheel.exe` in the same folder as `kiri.lua` and run it. To close it, right-click its icon near the clock and choose **Quit**.

## License

Kiri is free to use under the [MIT License](LICENSE).
