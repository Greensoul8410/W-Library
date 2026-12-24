# Darksoul UI

A single-file Roblox (Luau) UI library with tabs, groupboxes, themes, notifications, dialogs and config saving.

Library by Demon (`@greensoul8410`).

> Use it only in ways that follow the [Roblox Terms of Use](https://en.help.roblox.com/hc/en-us/articles/115004647846). Exploiting other games can get your account banned.

## Loading

Replace `YOUR_USERNAME/YOUR_REPO` with your repository.

```lua
local Library = loadstring(game:HttpGet(
    "https://raw.githubusercontent.com/YOUR_USERNAME/YOUR_REPO/main/Darksoul_Ui_Library.lua"
))()
```

## Quick start

```lua
local Window = Library:Window({
    Title = "My Menu",
    Keybind = Enum.KeyCode.RightControl, -- show / hide
    ConfigurationSaving = { FolderName = "MyMenu", FileName = "default" },
})

local Tab = Window:Tab({ Name = "Main", Icon = "home" })
local Box = Tab:Groupbox({ Name = "Player", Side = "Left" })

Box:Toggle({
    Name = "Show hints",
    Default = true,
    Flag = "ShowHints",
    Callback = function(value) print("Hints:", value) end,
})

Box:Slider({
    Name = "Music volume",
    Min = 0, Max = 100, Default = 50, Step = 5, Suffix = "%",
    Callback = function(value) print(value) end,
})

Window:Notify({ Title = "Loaded", Content = "Ready to go", Type = "Success" })
```

## Controls

Add these to a tab, groupbox or sub tab.

```lua
Box:Section("Settings")
Box:Divider()
Box:Label("Some text")
Box:Paragraph({ Title = "About", Content = "Longer text goes here." })

Box:Button({ Name = "Run", Style = "Primary", Callback = function() end })

Box:Dropdown({
    Name = "Difficulty",
    Options = { "Easy", "Normal", "Hard" },
    Default = "Normal",
    Multi = false,
    Callback = function(selected) end,
})

Box:Input({
    Name = "Nickname",
    Placeholder = "Type here",
    Callback = function(text, enterPressed) end,
})

Box:Keybind({
    Name = "Sprint",
    Default = Enum.KeyCode.LeftShift,
    Callback = function(key) end,  -- key pressed
    OnChanged = function(key) end, -- key rebound
})

Box:ColorPicker({
    Name = "Highlight",
    Default = Color3.fromRGB(120, 90, 255),
    Callback = function(color) end,
})

Box:Stepper({ Name = "Rounds", Min = 1, Max = 10, Default = 3, Callback = function(v) end })

local Bar = Box:Progress({ Name = "Loading" })
Bar:Set(0.5) -- 0 to 1
```

Also available: `OrderList`, `ButtonRow`, `SubTab`, `Status`, `StatusList`, `Image`, `Viewport`, `Table`, `ConfigManager` and `ThemeManager`.

## Dialogs

```lua
Window:Confirm({
    Title = "Reset settings?",
    Content = "This cannot be undone.",
    ConfirmText = "Reset",
    Callback = function() end,
})
```

## Configs

Give a control a `Flag` to include it in saved configs.

```lua
Window:SaveConfig("default")
Window:LoadConfig("default")

-- Or add a ready-made manager
Tab:ConfigManager()
```

Saving needs file functions such as `writefile` and `readfile`, which are not available in every environment.

## Themes

```lua
Library:SetTheme("Midnight")
Tab:ThemeManager()
```

Presets include Midnight, Ocean, Rose, Emerald, Amber, Mono, Nebula, Synthwave, Sakura, Crimson, Cyber, Dracula and Coffee.

## Network requests

The library contacts outside services, so tell your users:

- **GitHub:** downloads the Lucide icon pack (which is run as code) and font files.
- **Roblox:** the library can request the public server list.
- **Custom backgrounds:** images given as a URL are downloaded from that address.

## Credits

- UI library: Demon (`@greensoul8410`)
- Icons: [Lucide](https://lucide.dev), loaded from [Footagesus/Icons](https://github.com/Footagesus/Icons)
- Font: [Valley Sans](https://github.com/HelsinkiTypeStudio/valley-sans)
