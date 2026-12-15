<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="assets/logo-dark.webp">
    <img src="assets/logo-light.webp" alt="Kiri" width="300">
  </picture>
</p>

<p align="center"><b>A lightweight, modern, sleek and fast GUI for scripting.</b></p>

<p align="center"><a href="https://kurx3.github.io/kiri/"><b>Documentation</b></a></p>

<p align="center">
  <img src="assets/preview.webp" alt="The Kiri menu: a sidebar with tabs, and rows with toggles, a slider and a dropdown" width="720">
</p>

## Features

- **Lightweight performance:** only the elements that change are redrawn, keeping the interface responsive at any size.
- **Modern design:** a clean, focused layout with smooth, subtle animations.
- **Complete control set:** toggles, sliders, dropdowns, buttons, keybinds, text inputs, colour pickers, paragraphs and dividers.
- **Simple API:** most controls are created with a single line of code.
- **Custom themes:** seven built-in themes, with full support for custom palettes and accent colours.
- **Configuration profiles:** save, switch between and automatically load complete configurations.
- **Integrated search:** locate any control across every tab from a single search field.
- **Notifications and dialogs:** clear status messages and confirmation prompts, ready to use.
- **Error isolation:** an error in one callback is reported without interrupting the rest of the interface.

## Requirements

Kiri is a single file with no dependencies. It requires an executor that provides the `Drawing` library, `loadstring` and `game:HttpGet`. Saving configurations also requires file functions such as `writefile`.

## Installation

```lua
loadstring(game:HttpGet("https://raw.githubusercontent.com/kurx3/kiri/main/kiri.lua"))()
local Kiri = _G.Kiri
```

To load Kiri without a web request, place `kiri.lua` in your executor's workspace folder:

```lua
loadstring(readfile("kiri.lua"))()
local Kiri = _G.Kiri
```

## Quick start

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

Press **End** to show or hide the menu. Press **Insert** to open it and release the cursor in games that lock the mouse. Running the script again replaces the existing menu.

A complete script that uses every control is included in [`example.lua`](example.lua). Every option is covered in the [documentation](https://kurx3.github.io/kiri/).

## Quick reference

| Syntax | Result |
| --- | --- |
| `Kiri:CreateWindow("Kiri Hub", "v1.0")` | A window with a title and a subtitle. |
| `Window:Tab("Main", "house")` | A tab with an icon. |
| `Window:Section("Other")` | A heading in the sidebar. |
| `Main:Section("Player")` | A collapsible heading within the tab. |
| `Main:Toggle("Fly", false, fn)` | An on/off switch. |
| `Main:Slider("Speed", 16, 100, 16, fn)` | A slider with a minimum, maximum and default. |
| `Main:Dropdown("Mode", { "A", "B" }, "A", fn)` | A dropdown. Pass a list as the default to allow multiple selections. |
| `Main:Button("Click", fn)` | A button. |
| `Main:Keybind("Dash", "Q", fn)` | A configurable key binding. |
| `Main:Input("Name", "hint", fn)` | A text input. |
| `Main:ColorPicker("Colour", color, fn)` | A colour picker. |
| `Main:Paragraph("Title", "Text")` | A block of text. |
| `Kiri:Notify("Title", "Text", "Success", 3)` | A notification. Type and duration are optional. |
| `Window:SettingsTab()` | A tab with theme, accent, menu key and configuration settings. |

`fn` is your callback function. It receives the new value each time the control changes.

Every control also accepts a table of options, for example:

```lua
Main:AddSlider({ Id = "smooth", Title = "Smoothing", Min = 0, Max = 1, Default = 0.35, Rounding = 2 })
print(Kiri.Options.smooth.Value)
```

## Themes

Kiri includes seven themes: **Dusk** (default), **Ink**, **Fern**, **Tide**, **Ember**, **Plum** and **Paper**.

```lua
Kiri:SetTheme("Tide")
Kiri:SetAccent("F27FB2")         -- hex text or a Color3

Kiri:AddTheme("Mine", {
    Base = "Dusk",                -- inherits any colour not set
    Bg = "101418",
    Accent = "FFB454",
})
Kiri:SetTheme("Mine")
```

## Unloading

```lua
Kiri:OnUnload(function()
    print("menu closed")
end)

Kiri:Destroy()   -- removes all drawings and returns input to the game
```

## Mouse wheel (optional)

Lists can be scrolled by dragging or with Page Up and Page Down. Mouse wheel scrolling is provided by KiriWheel, an optional companion program for Windows. It records wheel movement while Roblox is the active window and writes the total to `kiri_wheel.txt` in its own folder. It does not record keys, clicks or cursor position.

The source is in [`tools/KiriWheel.cs`](tools/KiriWheel.cs). Build it with the compiler included with Windows:

```
C:\Windows\Microsoft.NET\Framework64\v4.0.30319\csc.exe /target:winexe /optimize KiriWheel.cs
```

Put `KiriWheel.exe` in the same folder as `kiri.lua` and run it. To exit, right-click its system tray icon and select **Quit**.

## License

Free to use in your own scripts. Redistribution as a standalone library and claiming the code as your own are not permitted. See [LICENSE](LICENSE).
