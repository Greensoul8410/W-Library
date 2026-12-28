--[[
  Darksoul UI  -  Roblox (Luau) UI library
  ------------------------------------------------------------------------
  Single-file library. Load it from a script and keep the returned table:

    local Library = loadstring(game:HttpGet('<raw url of this file>'))()

    local Window = Library:Window({
      Title = 'Darksoul UI',
      Keybind = Enum.KeyCode.RightControl,
    })
    local Tab = Window:Tab({ Name = 'Main', Icon = 'home' })
    Tab:Toggle({ Name = 'Auto Farm', Default = false, Callback = function(value) end })
    Tab:Slider({ Name = 'Speed', Min = 16, Max = 100, Default = 16, Callback = function(value) end })
    Library:Notify({ Title = 'Loaded', Content = 'Darksoul UI ready', Type = 'Success' })

  File layout (top to bottom): services -> option helpers -> theme & icons ->
  layout metrics -> theming engine -> create / tween helpers -> input helpers ->
  card scaffolding -> Container (controls) -> executor info -> Window ->
  config save / load -> home tab -> seasonal trim -> minimize island ->
  control cleanup and window teardown.

  Enhanced edition. See the accompanying guide for KeySystem, Locked, Credits,
  appearance preferences, and the optional Christmas decorations.

  Public API (everything not starting with "_"):
    Library : Window / CreateWindow, Notify, Confirm, Dialog, LoadFont,
              PreloadIcons, SetTheme / GetTheme, SetDefaultTheme, SetDensity,
              SetCornerRadius, Destroy
    Window  : Tab, Notify, Dialog, Confirm, Toggle, Minimize / Restore,
              SaveConfig / LoadConfig / ExportConfig / ImportConfig, theme and
              background setters, SetKeybind, Destroy, ...
    Container (a tab, groupbox or sub tab): Section, Divider, Label, Paragraph,
              Button, Toggle, Slider, Dropdown, Input, Keybind, ColorPicker,
              Stepper, Progress, OrderList, Groupbox, ButtonRow, ConfigManager,
              ThemeManager, Status, StatusList, Image, Viewport, Table, SubTab.

  Library by Demon aka @greensoul8410
  The main panel opens without a group fade on touch devices.
  Pass IntroFade = true or false to override the default on any device.
  The embedded logo is the Darksoul logo (LOGO_PNG_BASE64, base64 PNG).
]]
local DarksoulUI = (function()
  local TweenService = game:GetService('TweenService')
  local UserInputService = game:GetService('UserInputService')
  local GuiService = game:GetService('GuiService')
  local RunService = game:GetService('RunService')
  local HttpService = game:GetService('HttpService')
  local Players = game:GetService('Players')
  local TeleportService = game:GetService('TeleportService')
  local MarketplaceService = game:GetService('MarketplaceService')
  local Stats = game:GetService('Stats')

  ------------------------------------------------------------------------------
  -- SERVICES & LIBRARY TABLE
  ------------------------------------------------------------------------------
  local LocalPlayer = Players.LocalPlayer
  -- These tables acquire fields and methods in several sections below.
  type DynamicState = { [string]: any }
  local Library: DynamicState = {}
  Library.Flags = {}
  Library.Windows = {}

  -- Common checks used at public entry points. Keep optional APIs out of startup.
  local Util: DynamicState = {}
  function Util.finite(value, fallback)
    local n = tonumber(value)
    if n and n == n and math.abs(n) < math.huge then return n end
    return fallback
  end
  function Util.bounds(options)
    local low = Util.finite(options.Min, 0)
    local high = Util.finite(options.Max, 100)
    if low > high then low, high = high, low end
    local step = Util.finite(options.Step, 1)
    if step <= 0 then step = 1 end
    return low, high, step
  end
  function Util.key(value, fallback)
    if type(value) == 'string' then
      local ok, code = pcall(function() return Enum.KeyCode[value] end)
      if ok and code then return code end
    elseif typeof(value) == 'EnumItem' and value.EnumType == Enum.KeyCode then
      return value
    end
    return fallback
  end
  function Util.exists(fn, path)
    if type(fn) ~= 'function' then return false end
    local ok, found = pcall(fn, path)
    return ok and found == true
  end
  function Util.list(path)
    if type(listfiles) ~= 'function' then return {} end
    local ok, files = pcall(listfiles, path)
    if not ok or type(files) ~= 'table' then return {} end
    local paths = {}
    for _, entry in ipairs(files) do
      if type(entry) == 'string' then table.insert(paths, entry) end
    end
    return paths
  end
  function Util.validFolder(path)
    if type(path) ~= 'string' or not path:match('%S') or path:find('^[/\\]') or path:find('[:%c]') then
      return false
    end
    for segment in path:gmatch('[^/\\]+') do
      if segment == '.' or segment == '..' or segment:match('^[. ]+$') then return false end
    end
    return true
  end
  function Util.releaseFlag(window, key, entry)
    if window and window.Flags[key] == entry then window.Flags[key] = nil end
    if Library.Flags[key] ~= entry then return end
    Library.Flags[key] = nil
    for i = #Library.Windows, 1, -1 do
      local other = Library.Windows[i]
      if other ~= window and not other._destroyed and other.Flags[key] then
        Library.Flags[key] = other.Flags[key]
        return
      end
    end
  end

  ------------------------------------------------------------------------------
  -- OPTION / CONTROL HELPERS
  ------------------------------------------------------------------------------
  -- normalizeOptions(input, aliases): Accepts a string or table and returns an options table; copies legacy alias keys onto the new names.
  local function normalizeOptions(input, aliases)
    local state = {}
    if type(input) == 'string' then
      state.Name = input
    elseif type(input) == 'table' then
      for key, inputItem in pairs(input) do
        state[key] = inputItem
      end
    end
    for key, item in pairs(aliases or {}) do
      if state[item] == nil and state[key] ~= nil then
        state[item] = state[key]
      end
    end
    if type(state.Range) == 'table' then
      state.Min = state.Min or state.Range[1]
      state.Max = state.Max or state.Range[2]
    end
    return state
  end
  -- registerControl(parent, options, control, frame, typeName): Finalizes a control: stores its Flag, wires visibility/tooltip/destroy helpers and registers it with its container.
  local function registerControl(parent, options, control, frame, typeName)
    control._type = typeName
    control._frame = frame
    control._listeners = control._listeners or {}
    local window = parent and parent.Window
    if window then window._ownedControls[control] = true end
    if window and typeName == 'Toggle' then
      control._ownerWindow = window
      window._activeNamesDirty = true
    end
    local name = options.Name or options.Text or options.Title
    control._searchName = type(name) == 'string' and name or ''
    control._searchKey = string.lower(control._searchName)
    if parent and parent._items then
      table.insert(parent._items, control)
    end
    if window then
      window._featureRevision = (window._featureRevision or 0) + 1
      window:_bindAccess(control, parent, options.Locked, frame, 'control', options)
    end
    if options.Flag then
      Library.Flags[options.Flag] = control
      if window then
        window:_flagCreated(options.Flag, control)
      end
    end
    control._userVisible = options.Visible ~= false
    function control:IsVisible()
      return control._userVisible
    end
    function control:_isShown()
      return control._userVisible and not (parent and parent._userVisible == false)
    end
    function control:SetVisible(value)
      value = value and true or false
      if value == control._userVisible or control._destroyed then
        return
      end
      control._userVisible = value
      if window then window._featureRevision = (window._featureRevision or 0) + 1 end
      if not value then
        if control._onHide then
          control._onHide()
        end
        if control.Open and type(control.SetOpen) == 'function' then
          control:SetOpen(false)
        end
      end
      if frame then
        frame.Visible = value
      end
      if window then
        window._controlsDirty = true
      end
    end
    if frame and not control._userVisible then
      frame.Visible = false
    end
    function control:SetTooltip(value)
      control._tooltip = value
      if frame and window and not control._tooltipBound then
        control._tooltipBound = true
        window:_attachTooltip(control, frame)
      end
    end
    function control:GetTooltip()
      return control._tooltip
    end
    if options.Tooltip ~= nil and options.Tooltip ~= false then
      control:SetTooltip(options.Tooltip)
    end
    function control:Destroy()
      if control._destroyed then
        return
      end
      control._destroyed = true
      if window and window._tipOwner == control then
        window:_hideTooltip()
      end
      for index, listener in ipairs(control._listeners) do
        pcall(listener)
      end
      control._listeners = {}
      if parent and parent._items then
        local index = table.find(parent._items, control)
        if index then
          table.remove(parent._items, index)
        end
      end
      if options.Flag then Util.releaseFlag(window, options.Flag, control) end
      if window then
        window._ownedControls[control] = nil
        window._accessItems[control] = nil
        window._featureRevision = (window._featureRevision or 0) + 1
        window._controlsDirty = true
        if typeName == 'Toggle' then window._activeNamesDirty = true end
      end
      if frame then
        Util.releaseTree(frame)
        frame:Destroy()
      end
    end
    return control
  end
  Library.Theme = {
    Background = Color3.fromRGB(20, 24, 34),
    Surface = Color3.fromRGB(24, 29, 41),
    Surface2 = Color3.fromRGB(31, 37, 51),
    Surface3 = Color3.fromRGB(44, 53, 72),
    Stroke = Color3.fromRGB(54, 63, 84),
    StrokeHover = Color3.fromRGB(94, 109, 140),
    Accent = Color3.fromRGB(146, 176, 255),
    AccentDark = Color3.fromRGB(14, 18, 30),
    Text = Color3.fromRGB(237, 241, 251),
    Muted = Color3.fromRGB(163, 174, 198),
    Warning = Color3.fromRGB(240, 176, 108),
    Success = Color3.fromRGB(150, 220, 170),
    Error = Color3.fromRGB(240, 120, 120),
  }

  ------------------------------------------------------------------------------
  -- THEME COLORS & PRESETS
  ------------------------------------------------------------------------------
  local themeKeys = {
    'Accent',
    'AccentDark',
    'Background',
    'Surface',
    'Surface2',
    'Surface3',
    'Stroke',
    'StrokeHover',
    'Text',
    'Muted',
    'Warning',
    'Success',
    'Error',
  }
  do
    local function rgb(r, g, b)
      return Color3.fromRGB(r, g, b)
    end
    local function makeThemePreset(
      background,
      surface,
      surface2,
      surface3,
      stroke,
      strokeHover,
      accent,
      accentDark,
      text,
      muted
    )
      return {
        Background = rgb(table.unpack(background)),
        Surface = rgb(table.unpack(surface)),
        Surface2 = rgb(table.unpack(surface2)),
        Surface3 = rgb(table.unpack(surface3)),
        Stroke = rgb(table.unpack(stroke)),
        StrokeHover = rgb(table.unpack(strokeHover)),
        Accent = rgb(table.unpack(accent)),
        AccentDark = rgb(table.unpack(accentDark)),
        Text = rgb(table.unpack(text)),
        Muted = rgb(table.unpack(muted)),
      }
    end
    Library.ThemePresets = {
      Midnight = table.clone(Library.Theme),
      Ocean = makeThemePreset(
        { 12, 20, 24 },
        { 15, 24, 29 },
        { 18, 29, 35 },
        { 31, 48, 56 },
        { 29, 44, 52 },
        { 58, 92, 104 },
        { 110, 214, 222 },
        { 10, 24, 28 },
        { 226, 238, 240 },
        { 108, 134, 140 }
      ),
      Rose = makeThemePreset(
        { 22, 15, 18 },
        { 27, 18, 22 },
        { 32, 21, 26 },
        { 48, 34, 40 },
        { 45, 30, 37 },
        { 98, 64, 78 },
        { 246, 160, 186 },
        { 30, 14, 20 },
        { 240, 228, 232 },
        { 138, 112, 120 }
      ),
      Emerald = makeThemePreset(
        { 13, 20, 17 },
        { 16, 24, 20 },
        { 20, 29, 24 },
        { 33, 47, 40 },
        { 30, 44, 37 },
        { 62, 96, 78 },
        { 132, 226, 170 },
        { 12, 26, 18 },
        { 228, 240, 233 },
        { 110, 136, 122 }
      ),
      Amber = makeThemePreset(
        { 22, 18, 13 },
        { 27, 22, 16 },
        { 32, 26, 19 },
        { 49, 41, 31 },
        { 46, 38, 28 },
        { 100, 82, 58 },
        { 246, 196, 120 },
        { 30, 22, 10 },
        { 242, 236, 226 },
        { 140, 126, 106 }
      ),
      Mono = makeThemePreset(
        { 16, 16, 17 },
        { 20, 20, 21 },
        { 25, 25, 26 },
        { 40, 40, 42 },
        { 38, 38, 40 },
        { 84, 84, 88 },
        { 236, 236, 240 },
        { 20, 20, 22 },
        { 234, 234, 236 },
        { 122, 122, 128 }
      ),
      Nebula = makeThemePreset(
        { 14, 12, 28 },
        { 18, 15, 35 },
        { 23, 19, 43 },
        { 39, 32, 68 },
        { 35, 29, 62 },
        { 84, 68, 140 },
        { 199, 125, 255 },
        { 22, 10, 40 },
        { 236, 230, 252 },
        { 124, 114, 160 }
      ),
      Synthwave = makeThemePreset(
        { 20, 12, 30 },
        { 25, 15, 37 },
        { 31, 18, 45 },
        { 52, 30, 72 },
        { 47, 27, 66 },
        { 110, 58, 150 },
        { 255, 94, 198 },
        { 38, 8, 30 },
        { 250, 232, 246 },
        { 150, 118, 160 }
      ),
      Sakura = makeThemePreset(
        { 24, 14, 20 },
        { 29, 17, 24 },
        { 35, 20, 29 },
        { 54, 32, 45 },
        { 50, 29, 41 },
        { 112, 66, 92 },
        { 255, 158, 200 },
        { 36, 12, 24 },
        { 248, 232, 240 },
        { 150, 112, 132 }
      ),
      Velvet = makeThemePreset(
        { 20, 10, 16 },
        { 25, 12, 20 },
        { 31, 15, 25 },
        { 50, 25, 40 },
        { 46, 23, 37 },
        { 104, 52, 82 },
        { 222, 110, 170 },
        { 30, 8, 20 },
        { 244, 228, 238 },
        { 142, 106, 126 }
      ),
      Crimson = makeThemePreset(
        { 18, 10, 12 },
        { 23, 12, 15 },
        { 28, 14, 18 },
        { 46, 24, 29 },
        { 42, 22, 27 },
        { 104, 46, 56 },
        { 244, 74, 94 },
        { 32, 8, 12 },
        { 244, 230, 232 },
        { 142, 106, 112 }
      ),
      Sunset = makeThemePreset(
        { 22, 13, 14 },
        { 27, 16, 17 },
        { 33, 19, 21 },
        { 52, 31, 32 },
        { 48, 28, 30 },
        { 112, 62, 58 },
        { 255, 138, 92 },
        { 34, 14, 8 },
        { 248, 234, 228 },
        { 150, 118, 110 }
      ),
      Gold = makeThemePreset(
        { 14, 13, 11 },
        { 18, 17, 14 },
        { 23, 21, 17 },
        { 38, 35, 28 },
        { 35, 32, 26 },
        { 92, 80, 54 },
        { 232, 196, 122 },
        { 30, 22, 8 },
        { 240, 234, 222 },
        { 136, 126, 106 }
      ),
      Cyber = makeThemePreset(
        { 13, 13, 15 },
        { 17, 17, 19 },
        { 21, 21, 24 },
        { 36, 36, 40 },
        { 33, 33, 37 },
        { 86, 84, 70 },
        { 250, 226, 72 },
        { 30, 26, 4 },
        { 240, 240, 232 },
        { 126, 124, 118 }
      ),
      Toxic = makeThemePreset(
        { 11, 14, 11 },
        { 14, 18, 14 },
        { 18, 23, 18 },
        { 31, 39, 30 },
        { 28, 36, 28 },
        { 74, 98, 60 },
        { 184, 255, 74 },
        { 18, 30, 6 },
        { 232, 242, 228 },
        { 116, 134, 110 }
      ),
      Matcha = makeThemePreset(
        { 16, 19, 14 },
        { 20, 23, 17 },
        { 24, 28, 21 },
        { 40, 46, 34 },
        { 37, 42, 31 },
        { 84, 98, 70 },
        { 176, 214, 140 },
        { 18, 26, 10 },
        { 236, 240, 228 },
        { 128, 136, 116 }
      ),
      Aurora = makeThemePreset(
        { 10, 20, 22 },
        { 12, 25, 27 },
        { 15, 30, 33 },
        { 26, 50, 53 },
        { 24, 45, 48 },
        { 50, 104, 104 },
        { 94, 240, 180 },
        { 6, 30, 22 },
        { 224, 246, 240 },
        { 102, 142, 134 }
      ),
      Frost = makeThemePreset(
        { 13, 17, 23 },
        { 16, 21, 28 },
        { 20, 26, 34 },
        { 34, 43, 56 },
        { 31, 40, 52 },
        { 72, 92, 118 },
        { 164, 214, 255 },
        { 12, 22, 34 },
        { 230, 238, 246 },
        { 114, 128, 146 }
      ),
      Abyss = makeThemePreset(
        { 7, 11, 22 },
        { 9, 14, 28 },
        { 12, 18, 35 },
        { 22, 31, 58 },
        { 20, 28, 52 },
        { 44, 64, 120 },
        { 72, 148, 255 },
        { 6, 14, 34 },
        { 226, 234, 250 },
        { 100, 116, 152 }
      ),
      Halloween = makeThemePreset(
        { 18, 12, 20 },
        { 23, 15, 25 },
        { 28, 18, 30 },
        { 46, 30, 48 },
        { 43, 28, 44 },
        { 104, 62, 40 },
        { 255, 138, 36 },
        { 36, 16, 4 },
        { 246, 234, 224 },
        { 146, 120, 128 }
      ),
      Haunted = makeThemePreset(
        { 14, 12, 20 },
        { 18, 15, 26 },
        { 22, 18, 32 },
        { 38, 31, 54 },
        { 35, 29, 50 },
        { 70, 96, 64 },
        { 156, 255, 110 },
        { 14, 30, 8 },
        { 232, 240, 228 },
        { 120, 116, 140 }
      ),
      Christmas = makeThemePreset(
        { 16, 30, 27 }, { 21, 37, 34 }, { 27, 46, 42 }, { 38, 61, 53 },
        { 50, 75, 66 }, { 122, 105, 80 }, { 255, 131, 133 }, { 38, 9, 15 },
        { 245, 247, 237 }, { 168, 194, 181 }
      ),
      Valentine = makeThemePreset(
        { 24, 12, 17 },
        { 30, 14, 21 },
        { 36, 17, 25 },
        { 58, 27, 40 },
        { 54, 25, 37 },
        { 130, 56, 84 },
        { 255, 92, 140 },
        { 40, 8, 20 },
        { 252, 232, 240 },
        { 160, 112, 132 }
      ),
      Lunar = makeThemePreset(
        { 22, 10, 10 },
        { 28, 12, 12 },
        { 34, 15, 14 },
        { 54, 24, 22 },
        { 50, 22, 20 },
        { 130, 92, 40 },
        { 246, 196, 84 },
        { 38, 16, 6 },
        { 250, 236, 222 },
        { 160, 120, 108 }
      ),
      Tropical = makeThemePreset(
        { 10, 22, 24 },
        { 12, 27, 30 },
        { 15, 33, 36 },
        { 26, 54, 58 },
        { 24, 50, 54 },
        { 44, 110, 110 },
        { 255, 170, 90 },
        { 36, 18, 6 },
        { 232, 246, 244 },
        { 104, 144, 142 }
      ),
      Dracula = makeThemePreset(
        { 24, 25, 33 },
        { 29, 30, 40 },
        { 34, 36, 47 },
        { 52, 55, 70 },
        { 48, 50, 64 },
        { 98, 114, 164 },
        { 189, 147, 249 },
        { 26, 18, 44 },
        { 246, 246, 238 },
        { 126, 132, 168 }
      ),
      Coffee = makeThemePreset(
        { 20, 16, 13 },
        { 25, 20, 16 },
        { 30, 24, 19 },
        { 48, 39, 31 },
        { 45, 36, 29 },
        { 104, 82, 62 },
        { 214, 170, 124 },
        { 32, 22, 12 },
        { 240, 230, 218 },
        { 142, 124, 108 }
      ),
    }

    local accents = {
      Periwinkle = rgb(184, 166, 255), Cobalt = rgb(113, 176, 255),
      Lagoon = rgb(98, 216, 213), Pistachio = rgb(183, 222, 147),
      Apricot = rgb(255, 179, 122), Orchid = rgb(229, 152, 247),
      Raspberry = rgb(255, 136, 176), Buttercup = rgb(245, 212, 116),
    }
    for name, accent in pairs(accents) do
      local variant = table.clone(Library.ThemePresets.Midnight)
      variant.Accent = accent
      Library.ThemePresets[name] = variant
    end
    for name, preset in pairs(Library.ThemePresets) do
      if name ~= 'Midnight' and name ~= 'Christmas' and not accents[name] then
        preset.Muted = preset.Muted:Lerp(preset.Text, 0.32)
        preset.Background = preset.Background:Lerp(preset.Text, 0.024)
        preset.Surface = preset.Surface:Lerp(preset.Text, 0.028)
        preset.Surface2 = preset.Surface2:Lerp(preset.Text, 0.038)
        preset.Stroke = preset.Stroke:Lerp(preset.Text, 0.07)
        preset.Accent = preset.Accent:Lerp(preset.Text, 0.09)
      end
      for _, key in ipairs({ 'Warning', 'Error', 'Success' }) do
        preset[key] = Library.Theme[key]
      end
    end
  end
  Library.ThemeName = 'Midnight'
  Library.Assets = {
    Shadow = 'rbxassetid://6014261993',
    Glow = 'rbxassetid://8992230677',
    Logo = 'rbxassetid://103859712365480',
  }

  ------------------------------------------------------------------------------
  -- ICONS, FONTS & ASSETS
  ------------------------------------------------------------------------------
  local LUCIDE_ICONS_URL =
    [[https://raw.githubusercontent.com/Footagesus/Icons/refs/heads/main/lucide/dist/Icons.lua]]
  local lucideIcons = nil
  local iconQueue, loadingIcons = {}, false
  -- loadLucideIcons(): Lazily downloads and caches the Lucide icon table.
  local function loadLucideIcons()
    if lucideIcons ~= nil then
      return lucideIcons
    end
    if loadingIcons then return false end
    loadingIcons = true
    local ok, result = pcall(function()
      if type(loadstring) ~= 'function' then return false end
      local source = game:HttpGet(LUCIDE_ICONS_URL)
      local chunk, reason = loadstring(source)
      if not chunk then error(reason or 'invalid icon data') end
      return chunk()
    end)
    if ok and type(result) == 'table' then
      lucideIcons = result
    else
      lucideIcons = false
      warn('[Darksoul UI] lucide icons unavailable: ' .. tostring(result))
    end
    loadingIcons = false
    local pending = iconQueue
    iconQueue = {}
    if lucideIcons then
      for image, populate in pairs(pending) do
        if image.Parent then pcall(populate) end
      end
    end
    return lucideIcons
  end
  do
    local fontSources = {
      ValleySans = {
        Regular = [[https://raw.githubusercontent.com/HelsinkiTypeStudio/valley-sans/main/fonts/ttf/ValleySans-Regular.ttf]],
        Medium = [[https://raw.githubusercontent.com/HelsinkiTypeStudio/valley-sans/main/fonts/ttf/ValleySans-Medium.ttf]],
        SemiBold = [[https://raw.githubusercontent.com/HelsinkiTypeStudio/valley-sans/main/fonts/ttf/ValleySans-SemiBold.ttf]],
      },
    }
    local fontWeights = {
      Regular = { 400, Enum.FontWeight.Regular },
      Medium = { 500, Enum.FontWeight.Medium },
      SemiBold = { 600, Enum.FontWeight.SemiBold },
      Bold = { 700, Enum.FontWeight.Bold },
    }
    -- Library:LoadFont(options): Downloads and registers a custom font family (needs writefile + getcustomasset).
    function Library:LoadFont(options)
      options = normalizeOptions(options, {})
      if
        type(writefile) ~= 'function'
        or type(isfile) ~= 'function'
        or typeof(getcustomasset) ~= 'function'
      then
        warn([[[Darksoul UI] custom fonts need writefile, isfile and getcustomasset]])
        return false
      end
      local name = options.Name or 'CustomFont'
      if type(name) ~= 'string' or name == '' or name:find('[/\\:%c]') then return false end
      local weights = options.Weights or fontSources[name]
      if type(weights) ~= 'table' then
        warn('[Darksoul UI] no font weights for ' .. name)
        return false
      end
      local folder = options.Folder or 'DarksoulFonts'
      if not Util.validFolder(folder) then return false end
      pcall(function()
        if
          type(isfolder) == 'function'
          and type(makefolder) == 'function'
          and not isfolder(folder)
        then
          makefolder(folder)
        end
      end)
      local list = {}
      local loaded = {}
      for key, weight in pairs(weights) do
        local entry = fontWeights[key]
        if entry then
          local text = folder .. '/' .. name .. '-' .. key .. '.ttf'
          local flag = true
          if not Util.exists(isfile, text) then
            flag = pcall(function()
              writefile(text, game:HttpGet(weight))
            end)
          end
          local ok, id = false, nil
          if flag then ok, id = pcall(getcustomasset, text) end
          if ok and type(id) == 'string' and id ~= '' then
            loaded[key] = true
            table.insert(list, { name = key, weight = entry[1], style = 'normal', assetId = id })
          else
            warn('[Darksoul UI] could not download ' .. key .. ' weight of ' .. name)
          end
        end
      end
      if #list == 0 then
        return false
      end
      local text = folder .. '/' .. name .. '.json'
      local ok = pcall(function()
        writefile(text, HttpService:JSONEncode({ name = name, faces = list }))
      end)
      if not ok then
        return false
      end
      local ready, asset = pcall(getcustomasset, text)
      if not ready or type(asset) ~= 'string' or asset == '' then return false end
      local function compute(weightName, fallbackFont)
        local entry = fontWeights[weightName]
        if entry and loaded[weightName] then
          local valid, face = pcall(Font.new, asset, entry[2])
          if valid then return face end
        end
        return fallbackFont
      end
      Library.Fonts.Regular = compute('Regular', Library.Fonts.Regular)
      Library.Fonts.Medium = compute('Medium', compute('Regular', Library.Fonts.Medium))
      Library.Fonts.Bold = compute('SemiBold', compute('Bold', Library.Fonts.Bold))
      return true
    end
  end
  -- Library:PreloadIcons(): Preloads the Lucide icon table.
  function Library:PreloadIcons()
    return loadLucideIcons() ~= false
  end
  -- toAssetUrl(value): Converts numbers / id strings into rbxassetid:// URLs.
  local function toAssetUrl(value: any)
    if type(value) == 'number' then
      return 'rbxassetid://' .. string.format('%.0f', value)
    end
    if type(value) == 'string' then
      if value:match('^%d+$') then
        return 'rbxassetid://' .. value
      end
      if
        value:find('^rbxassetid://')
        or value:find('^rbxasset://')
        or value:find('^rbxthumb://')
        or value:find('^http')
      then
        return value
      end
    end
    return nil
  end
  -- resolveIcon(icon): Resolves an icon (asset id, url, table or Lucide name) to image + sprite rect.
  local function resolveIcon(icon)
    if typeof(icon) == 'table' then
      return toAssetUrl(icon.Image) or icon.Image,
        icon.RectOffset,
        icon.RectSize,
        true,
        icon.Tint == true
    end
    local assetUrl = toAssetUrl(icon)
    if assetUrl then
      return assetUrl, nil, nil, true, false
    end
    if type(icon) ~= 'string' then
      return nil
    end
    local text = icon:gsub('^lucide:', '')
    local result = loadLucideIcons()
    if not result then
      return nil
    end
    local entry = (result.Icons and result.Icons[text]) or result[text]
    if type(entry) == 'table' then
      local image = entry.Image
      if type(image) == 'number' then
        image = 'rbxassetid://' .. tostring(image)
      end
      local entry2 = (result.Spritesheets and result.Spritesheets[tostring(image)]) or image
      return entry2, entry.ImageRectPosition, entry.ImageRectSize
    elseif type(entry) == 'string' then
      return entry
    end
    warn('[Darksoul UI] unknown lucide icon: ' .. text)
    return nil
  end
  local CHEVRON_ICON = 'chevron-right'
  local DEFAULT_FONT_FAMILY = 'rbxasset://fonts/families/BuilderSans.json'
  Library.Fonts = {
    Regular = Font.new(DEFAULT_FONT_FAMILY, Enum.FontWeight.Regular),
    Medium = Font.new(DEFAULT_FONT_FAMILY, Enum.FontWeight.Medium),
    Bold = Font.new(DEFAULT_FONT_FAMILY, Enum.FontWeight.SemiBold),
  }
  local Theme = Library.Theme
  local Assets = Library.Assets
  do
    local LOGO_PNG_BASE64 =
      table.concat({
        'iVBORw0KGgoAAAANSUhEUgAAAQAAAAEACAMAAABrrFhUAAABIFBMVEUkGigeDitpZGpRNF2Xaajg0uNkUWooGy6ikqg3IEdgJWG5msR5WoZgUmXQq9kuIDVJNk9gU2OopqhINU2iZ6MmIWI6KUOelKE7K0OelaFqaKKGdouGeIrgpuB7aYNjGxz/f///AP+pcsfO1NKpqemhZmh/f/8NbA1qNYZ7bYIAAP8YcXHTzdZlKqBdXQ0A/wD/AADFt8ik5qS1psEA//9doaHloaH//3/JycxBMT15qHmZM5mAb3yt6urAsL7Ft8ZANj1//3+8tcG9wcP/f3///6o/P79AQTx/hn9///+BY3qZZsy7wr3MZpkAAACKZpPs1+6FWpLSttaph7LKqNCPdZZ6V4blyepvVnXx5vNHKFRpSHSad6avlbb///+VaKf/DM6BAAAAYHRSTlMd+gn1+vzkXPH3C/z5of2Zo14HXwYMn6RiXwehYgWoCAIB+gUEBwID9WkBA68EBAEBoQSsAQQEAlpjBQVfEflipgJJiAIDBOe+AqYFjwUA/f3+/f3+/P3++v39/P38Af43JOE5AABMYElEQVR42uW9h2LbyNIl3ERogEhMIqngMPbkcPOX0+b9w+52k0gECYB8/7fYOtUARUqWLXns0dw7dBiPLZHo05W76rRQz/6yrOf8dKF+46/nB0B4Qv342wXg98qSsbJ+uwDs1SS9UtPfLACWEtFqSTD8VgGYKstfSaGC3yoApAHuqpj9ZgEg4ydXq2LyjFbwuQEQ/nblP6cOPDcAF+7WzarL5xMB8cwmYL913UxPns8RPjcAMQHgF1L8Nm3Afq/8rbvx/Uo824M8KwDWXrj08hs9ezYj8LwAqNglI+g0hf3bVIE/qyUJwCZrmlo8lwg8rw1QPgBoGieyfosAzNXIJw3YNNrRl8+VED0nAF+p5dbdbt1CO4X9W/QCX7IJcAmApqmeywg8LwA/MQCaAChHvz0AvlVe2AFwaLT92wNgChPQA1DI',
        '3x4AezYBhIFeN1pX3vM8yzN8qJi+/HK6p0/2fLeXAK31GDUB+rfphfhbBWBvWdPpdH/UgCujASkAKIpYXdxqx8XUsvZ/SwAE1n6671bkxcvl0iIA/mlrVABuUDeSc4Pl8iYe9bmi9Qucmv0SAFjdrgdefLP8009+utr6E7UXrAEMwIFEoFoQADJN87z1l8t47JlHu7gI/soBMKu3ppb0aemr1RYvnz53cgIAhQIaOjBu0zRJUzfN28yXM2MOrOCvFwAx/RK/TaTv8tJX2xW/rigK+q9sATgUJgnQ5Aj3ymohAvQrxcv3C8lasL/46wSA7Zg1kalr9n3VvbYuAOBEYMsAQASK2lOWiBiAHC/GgERBTvCQn8sciM8r++LqqsXqV7cviAGZANKArXmlBABe5Uy9VHEOHWAI0h6DtngBDKxv/5oAYMM3WfruycYbINzUb2OxV1O3B4AWv6ZfUayuVRBlWRueCAD+4Kat84KedBr8lQBA/l7x8lfbs82HaSt0FUkPe30OwHpNVnA/F+OqqkpdOK2BIO+0wQ39G3rW/dT6KwDgGzj7V39KTxe/IUGmpdX0qrghQPi9UUx1CQlYwwgE6rL7IkLBJ1FIjVEkpSDJWY45nPqVAwDLJ+JO9gHBlldf1rZd12ZtOAucpvgXQJBGEQFwWMMIBMqrq7o0UEESsrDThZQ1wY8hBr9mACxyWOz0bnefVq+7za9vJcByO7uw8ittAKB0wFKXkrShpB/0e1mXpW5aowvml++TPfyUQvCJAbDg9vzV7fI3eRbRnlfVmvd0rQs/K8YU8sS9YfQvZ5CANXlCHBB5VZtRcrgGAMCgJDnIktxYA4agIBeyF79KAEj6rSuEPKsN/1ylma5IkmkVVUlrb7KWbFtINnBq+eYrtu4rJWzNoUBRoTQq4QOSzGkOa/Oib9ZNlvT2ME/bmCC4tn59AED6l+5mtdnw+jd5U0GRaQG0eIe2kV5tW5AGTJUI8RX0dUuSGq8ywWA0o/eYxDprcwYhc6AOEIS6',
        'Xjth3r8IAk99ogLKpwOAkr3rGx+rN6+kgNCTBJMaZxmevs20fDEZ87OPQ8bJ9UmhhVpUtFJCwOYzQi+exJEPEBKog7EHgKA9CkEKa/iF9SsCAJ7/5i/uduVi8aukXcPe4bG1gw2lAIAW32V4JOhOunE3ruvPhIUzkbFmI4ADIvMl3uSFkYQwcwpd1lFUAsmjFLi+E38SIRCfzPgFS7ff/iQk1YfXI/veZFiElpNL/qivLrDCP/ORkLsKJ2zR6W9qrZ3DoeQDInFhdSDIAoKQQQyidWmX0S0EFCHHn8IffBoAyDPfJP36k0zT5ktvWJPZa3n1swCfM70O+g+NWxd+/YqsoRIWymOE1eEQHQ+IBCc/gjKpgiwniQHlCgu71OXayY6pkh//fAQ+BQDBFOW9leua9cPwRxTVyaJo29aXY/6MlydP+rWKU9TCCo+ef4awgPx/qTklVvPT9+UyivRJF0iHZkISDARBwnYAQnAjfgUScE3Gv3CN8pPb15Umuz9Wogjb1oG5VmSugjsFcdp+10dEKGQaeYqSI5tcoVN5Z3odWBemiOZnfp5ry5OaEwd4FBMbLq2fuQbxCdY/v6Kw1oh/yHldAXM+aFuJwJWk9G4SN+VqGAmw9YUVuyt/jC6xuSyaRo/uBbqmEEBi4LcTJSrOneETU66buG2s1MVzAnChvOP2U9zDr8yhtx1J7P6F9eYdFpNSBRIAQQpgpZQNkrzsKQuomgLdQu/4BlIGEUtJTmRcNBQyHQ6HrE+Yw5ufdaz4dADOS7UXKO2RR0vZ8/Pyyetz/7d4yE3t1Q2ZANpPay+Wq1Uji2qkREC+sMmcYP/mnXYGffVkHoQkn3BA1MQ5ApfPnImavr4rMp9VAo49bX9U6gXFPkAA2782y88jj6s3D5xwCMhMmtL6/17duNu03JUFt0oK8nrSewC1wOq+V+etc+DAMesdImrMJw75s0oAiW98/Bh65pgCGneTbJLcQWWXlt/mxftPei/YCTpqf60mtP6s2FEugGIIabhf',
        'LB5sGuUQaUrfDM+KQrp2ks4h+lcnjsOLxWcEYE8P4Ftd3gcTTt7PTRD6GOmnp/vA+mkNL3zXt6akAP52Re5tN6wbWjjZSq/wPzQ9YQUx7XzrENgUPGZ9aCz5aBHYxb7/lGNG8XTxX7qh5OVP1ZVr1m+sX+OQXrbO6IMYLt12pC7ov6ttSpbf3tmlHwlIeczF8Q/EnLHPeYVxiF3FjF0qfefFMg2fNIEinm41SYO3fhyQe9tbPhs/iD/5MArZWmjzhyo2oiLfNb1AVTBpnaywd7udRsc0/WAF+1DOLVgNHH2gz+VaAcJiHCZ6y3SVPi1H+AgvoGyf0rjlDNIgYoKA1o/DPScL22L8mE83CeHE37q0/kwDgNqnb71+7BOIuMiTkJIH+pklaRtNOBaI/e2Ww6rP6gW+CWZ15q5W7dJT+5dqsqQ1OI1Dv4fFe9KTHyxxZtBIAbarkFDLmt0QCDTcIXDy3UK856E9yo1DB5+aFTcTgOLFf6JkNNXx007SPsoNytLZrLYchE1RAdX0GLT9emLM0DsgsP5xfxZKEEyev00yrEDvhvSyC8qEgr0lTr97ar15KPkOpJ8nCWmdHKNazoq5WqVFNXvamj4CAEvMKDPfoJy1pOCUIJjZlPZk9NFTod5RtJ1PETiIhZFNPjKh3RVymzq3AOw0AGAjiaSRABp5BoOH1GBWkP3T8QxyCOXH+iMdC0t9bgCUoOw926CoDfczfYlS5m0IIwbnwQz/eeGHksI9xVggsJ8oueoBGAwGw6GG8sbjIGA1o7f5f6QfAYM7BdBOM1CBkNkrI+6xz2VYtyirp84ffYwKWGJEGR8QoM/kMjUZZlJxzkn2YhKd+iH8aTpZUu4zJtH/CmfFcZu64URdrZIzAMgGoCpQjS3j0cnA+n6McPIrcfK88bCLeb5CJYHkTUyky2cQmyIqbLFXnx0ARORFsc5MWR8umNdudV7ePwlm5lNzTLBNO/tovfBTlI1TCiI2CdnAhozgAAhwm1RUUHyj7UuhvkAqsfTd',
        '/+B6wjGqplChM/n8gRRMiMjfduvnunLw2QGYTn9UM0nPGUICKBPwZaD6Wt43FN76o+5tkZaY1oAE7vHvlTBFc/qe1qIoKiXn0bTZCQCSHCq9IptkH3uJtDGM4i7I6zLJqp+xCr5Uc/oKeksygJtMUzLp7cX++vMCMGU5txGIJSh/Uyrg+le9//sfSrp+ZwNwTLBs6fko8OV/nnTLJ+tdWCwBCB7CEwBGQ7tsfEqLq/GcJdxD6YQg8JQpFFpq7PuXfPyID5nQP7sbPmHJSq6rW6fJ2ucAgB58aV1zKV+vCYENqpsbLlObz/7L1gCAiO0GlbJVKmEfyK63LKtpSHJvAKD4IUvz4S0A3mgACJrGL+qA9plCrZsQZyHlzOgYAGhln4qQirgJA7Ch9RdacoD9pBEs8eT9n7juZbBXOM0p1yFONyi3TSimZR+398JtAiwsWH5U/txc4v8JgXbLp8S07aEBAKMS7So9AUB4+J9hVRSIDL+AEgUUbIZ5nt140AOogO+Y6QL6h5QSEZThNw7tv+mzWpJR2k8/FwBTiPHWJ/UkO1jqKApNITRJjRBMEeAbCZjD2KckHC+E2a8rmIyWLBUB0BbkBdwNxU/5tpOAgiVgYF52WfhVn+DRG5HHD1E5AwBZaNK9m9BNko2pRTk1VFKaYtPWV49vI3gaAGLvFeT+Xes1fRKysbpuTTEMFUrC5QIZno982ItCF3/ZcpyKINfHWWGRUfwWZi3psQHA3YYMwK7oVKB7lT4FllYg+vQPJ0ssSpQNZ5IbDGj9Scr730SoRNIb8OdvMY9ufQ4ArAvaRsQ/S5JNQbHAmhCADNBj0G5LcaFGpOfkBr9G3aIr1kwpz5cTNctXedPAbq4SyhoZgDZrV6vc5j2/A8AgovzQkqZURAgkOSU9I1RTMkq5EX3B/iU4XkmamlsscLqO+jwQeHQ48BQAKN65crnlIcG53Djis9sSCOA5aOOn6oZC0hQdf/TMSFMn6l/oqST9tyZpaEI+EU78IwApiUV1IgFQ',
        'hk4L/GomqkKa7M/nM1EYeUI2c+DrYj5do8Q0q8t1ac7VuPEGEeqjDeGTABAz37R8ZAuYJ6nN+bVBYEW+biqWZPXdDgB6Yin+CxksJ9WelW3yJkv4UDwkLzBDNaVt0TQV2WcAHEWAxGZcFLapE0AG2inX08iEQskW/oYPoxqcv67XEACLLObWdB0Ej4yIngCAhTlP7mtJYbEDNao6BBIWAalwQrRKDQBjH50AMGLzZZjeqC/9Tc6hE2mAwwC8IABCWn+i5bAzguoUgIpCvlnha66ZC4cAyCzWrbBBrImRM+h/VmH5a80dRhNdpKyk2+Uji+XiKR5gaXp+KOZsSN/3OKliAHRL2+pO1EvyEZscZ/5kDChXi+gh9sErcmJXyss34SHEE1MY0GQaALhtsspTt5CEAEuAdSoCNvl+KyoyPYK4efR+BdzfDeXd/iv1D+g1JjAbHKmtuccMNcpMZ6b5aBU/rpdIPGH9pF/c6peVvIMXalaZg5A1YsL0JRcJUwJjCVkocp+n4lG+al+ocboJcbaL5QMACwCEqyRzV+VQ7k5twNBYgV01VgFFBJn2UC4cZyF7gWWeRY2DQxUCIMnWa/MMSMZVXPgO5alGCbxHiYB4vAUUXdLRatR/Km+PaKh7UWbkc5V0k5JjW6o/k4C2XOj9z34ehu33FCFvssPB4VDf4UhwQspCZnCzqga74YkK7KRtIoPKFsi6CodyDQq9XsENkpnNHbuJRtxa7mZrBoBdAEWNVUaPVoTI1BF/T998QgDIvpnOt5SeiCJYHOyciEBjnu4/rfIi3bYE/rdSQndHRRhS5DJRzibJkhDQGQkgfU23m7wgAEpY/iHP0HsehcKyZsc4rAGArnSR0T/N2ZeyKhS7ooDLm/s+jF8JCCgNvEaagOJck5s89eYxnkA8OgWg54VubRqzfnO0eysCYzUnY+2sWp2jMGuJkSfIhzsUxNZZBgByCvqaTgJ8zRKArCDZlLeRoAAA9OKAWBIAdmHbKBx34oxSaq532mTcYlya',
        '5etogSBlVJAE4IdRAvcx87iPBOAPU2tpWn3bwpQiaw9jP6ITAT3mgyJyApluV26HPR/j5PUwI7R8NyQHzs+HXCeipYRuhoM0tzYAyD4ZsneMAIlCoOzihaezrGBzsicnMGnDaqD59BHpRmQ+nq0D2UA/o6dzOm+z8oN/sT4RAFYXApECcAG45Sq+MgExpUVjDnbp6Sgrz2AFv+QHpHTILwYDiIuPLMhsP70Kib0EAJQP2x0A9B4UCA53AGAHAOyAJCAm02Y+j3tGZNjaBMArXvAezUUGfw63cXQKBDolcOMPK4F45PqtJa+f94zWX3hcleHWlnXf3XUNLwgAtn/iarESUYjHHRQdAI6xgQ3y/bkBADbB1AOimBIoSMCOXjbMos1GMH7jVdxcOWUZi/JsOKgIAHJyP+BAlRtLTFsRIV6EQKDoPYH1wVEL8cgYUJrmz7CA+LeUkV90vnFcOBBAQT5hql7kG0c3sIJ7IxBhiDg3Iovp5MiDnR4AgqwDwNHDIwAwAQYA+xYAMo2kBFxzxWF8HlGMZMyi2fSiIJ8QdNXK2G+xQ03SD2ZMPwUAfIqDIDYteP+NQ+aan/Jqv+4YQAiAdNOsmxbZgIXdCUMfi5MUBwCAg5H/Q9OQ0SJ4XCiEU3aRLyKXEwCGDEAdjdE9mqHnYM9HsxCpKuvnLIGAL/tlkFl2WtYChEMrnsy4+PkAGL4ndHZmmVGA4Ph9pARkqubWNMaDAoCKrCBCIXKSPisAAeAzAPpwaOgnACANMADQqwOAW6hvAdgZACoOugOdtdpjo5s3JDAyK+n/QMSH7znpKeCCUcbnLawEm+pDaaF4lAJMjFnN2QCE2V3bEiBNhBsnAJyaglGEYbQ1bVjw2oYEgGxxqH/AnDD9bpupMTaJdRf6Y2BEjfiQpANgqOaVVKaDKmO/a/k5dIoBuA7atG9FOe1fgA6QDOToWzLh2c8EgDZLMpwpW8C2jYLzLhSLQnh/WwAAsgH1mpL8FHOBVWsEgKzgEYADi0E5pEUBABKG',
        'pvaEGjEAFmnU0CCA0yKbnDvDgp3Psu/JtUzMWzIAX1Fomt49Ckek1GZsqNC5RR7Z2u9/JgBWMOP3QgjACnC3k4vP+UCKp74nAOy6ofg+Zq/sD467O858zcsnAEp5qTo32DTkwoQg/1eZ3TTJAL8YgLFZoe1TMEU7EUIDBnUHwGr7k3UPgdiHCIROvulEwPqZAEyVw9LkZgVOwNv43vrJRxoAJuEm29lrEj+U7WRb9YldJTxu7+I+iqhmwgwDQMZJoFA9AN4tAvalWpjOj6maFP739K9Fzhaj8gkAy8LUjW+dm7mApSWEECR46s3y59oAa4/9RRoLp83lTOtuxweqMFABBEK7XV2QDlwpdVnYx9x+giJql7jVtqe8kQAA9JLqR9VJAHwZ/ekoATM1sDuMZxK50pg0ABJQkd7Q3yaoT0pxXv/7Rs3YV2WOKRinqC7/HADQyQEJIAsADcjuHr/uuzQZnUMUCrdkwZCTX+HwctyV+EbDmZIoIWI80LZHQsUVAZCQQukRGRTsOwEAgll2BHgNIAGe12/rYKH+Tsg84lw5yrhTK0Fy6r4435C5YjsIGeCKqSvV+6yA+LAPnJkhgMQ0QdxtwIBl5qnQV4iFlquQoriKRCC0oNpdfQN50QhTI2VF5h3rD30WFwhAt+0EgIpHyKJ6AIbi/FB475EA7JAlIBnawzYDgeSOll+TCHA0lOHcZrP1hfVzAKAEnAUgYRcAF3imciQOpk5Ewd6e0mE331EwHzWpiwM9tm4dAAIhPlL9kUJJW6pZSxJQmHNErwOAVD4QHq9+MBydN1tcKJnr4Y4ryI2p/4Qm2hFnxwC/3yMlyCgNb40IxO8LhsQHI0XP50bg3MRAjrjXN4gsaRtWNs6/rtyUABjKot20wdGoDSg1VqJXBxx8h/6QJCvNuPRNUHkj1H/UCGXwvjY+9O70ik7ajAVgIEG3gEkbzUmPe8cXUpRNIkAAZHAElBQK6w8fDcBUXaVYf8JC1WZ3P2s/8pElu7qqsOAXqVtTALMr',
        'i9R9Ib5RnQQMgcBoaLDAISFOkGdF7lczAhBN0CPbABCRxnbfNLpbkZFhubOHBGntU/RPMUNVaY540zvRzlfqBgAkWYhy7eq9vYcfAuDf0c3LfdAk/sgCz3qdmAkGWUJW6cri9MfVgx3bQZcPqIRgAAak93zs54k5eU23LWySgJxyIopmKMYjsScVeD0aSjSFGNtxVwBiv7HJgBJMJQRHKEkfWmCPcSb17ZlYUkAcJmEYpgDAfR9xsfjwWSCPdyVtErYwWWeH7y8xAg0DUGstLc5FNhnCebssQjbPRp6HMHyCVYH+6sZNi8imkC2tyByS+iCEWEACFraNugjFBaPRSNxxNjdtTREyvhRVYfIdttRVmWD0LI3/eL7HImrpgZMwd4FA652MYTwJAGR0rss+EAC0xWXw38++OfBZBHXJRZngKzSBouttKLXvclLsdZEN7SetCQ0+Mt34Wg/RFzuBC6Ece4a+IaiAbdemPC48785zzgpt1xQczpVkG8g2YA0l4OG7l3dcN4Xs6CRmM5jePNyCKD6YB7MPzFsGQJ73wE2DFzwlmVWFljPuAYjbtAIAiIbSV2ht6UUABhEeeZFu0OYKCUAd1XXdFj0fagQAKAOsCiNLdx5T1Jp8yAgqJP3C48bYMSZoMl7iedqLpvI2S5IcOkAi8JeHMyLxgbbeCZvADa2fAPDtM2Wi58TZ8CqnfdAxhyDXOJ6HDgx3tDe+4FhgxCIg2EVTBLBteaaEq7xiyQwSaDAleKAChAAPx96NxsYUQO88wcbfd/Ac6FaLSAaMofPU67Ovl2QBkzzJzandw92j4kPdUOhA2eRkUhOuA5wKwEvritRjleh6rbvuJAAQwhECgSZ8xREMIUAqPVfiSxW8crdhQfkQqQDiPlBqtsOqqKAcFlSAXrKQl+KMOgVRRGWjcYhQHhe+5B4ZVgJdI+SFK9yf6e6i6XgYeJbhBXmGjwDggnScOxByWn/SRW2n/YItDGRL69edp6El+Uk9NK2PdeabYqVHL4HKBHoE',
        '8gIlEb1gzxaSjZYDGyLwNX0zA7AjO8AFA3EajlbkAPlvhO13DflzsoNRaY4mV/55h+iFckIzaGrOLR+krRXv9wFWiHGgNA9z0oDi8jSteLMXMekHWXQCAN1ZfZecWw5NnXcoUS2bHz/Eu6LgnWvDZANG6GGAD235HJRtv1EBgkBGZFMEZiiOAmAvuEMyUF55ZOHliuAaB3OE44szPb9WNk8gkxagjct/kLZWvN8ExOkmYQHA2HN1RgEOC4AGobZaa5O1ewuIcZSGSFg46qmjsdgHprUCpAp8lulzI9yQ7PY1qWdqTsHIIP49ya00CFCwFwET03xHO72A/8cb/U6NG8jVXC3It/3O9Km0pAKr5Zl+fkM21sxgkw6km/zB6qh4f0+sz+MgBoBscqZmyAJRJ9WIAcQFSbiUzIAQ5vbxgLM+EiVO/HTlZqW0yyZrigJV0QCMotIUDCImU+skwOZzoaiK+1xwhPWLLvRuooCpNiDWb/iEukgR8J71RPBJsRlYT9zUTScPxULvA+ALdZFs0iShn4RBW1ycuRoSdsSILXJcc3xbGUsg02Jg0jlaRsmjkF68bNO8NKsrG78o9IwPW11SAByd0I7z2Sifi+1M0jCsIyl54SQYJpSZk0WVzVi8wYkMY6jGSLFz6PnS2p/1RIyLzJjBJE03DxLYiw9pAOlADgBalGVfn9VJMAGfFGt0ZwmScdoL5kKa+e3OJLQDz6PgXnCPjF/zkRe9am3mA0EmRwqQrVDms8kMCI6E7K5FhqLnBSJfnEBKdqJsFy+jyOOTUvTE/EgRscTEKUa3zuufLALtEYD2ocqYeG9LEL0xaI0IAEqG6AFfn5rZG4SIuTma/hr9Ir0zkGFtRIASn2As0TljXdrHV12ipdWauKwAktyI5m4ATI4pyqQ8lEgHAo6RfiGfGHHnPLlN+qvvKUgIflQzioFIBPaYvC/Qs4omLXW2yzgpvCUkeqhp6H0AfKF87n/LoQHZ3TMGwTEigjoYx0DJ9XqNjZ1boiiG7Ak9',
        'Y6n5M0YoBmD5FOmUqPS1tH5/MKDfm0PJdUMKJuEyOYESDMBZg7zJK1j1lUeGZ00yE1iWcIpi7RAArv/7011GHfF20DyVT3eDGGtbbTCdCQ3IzgnQSQkRI+bk0RqbY5IavQoUD80p2q1YBzw1+U9Xciyj/zrhok8nAZI8msJhK9bfkh05rN+y2asoOd6bKorHjg6Z02RCAbCBIED/hM2T1jP0BZXVAsIAEWjyJHV9L7BOYyEr8sNuyjp17wRxjwJALfJNR+aEKOjMjLzcLzEuj3FBSmV+tITNdB8lKqZvTHXf2y8p0ymqKOThmt+jE5rP/iEYuFcgrQYVeqbK6HAwzlD+c/cZvP3ca14U1dA7ykAvFvi0dRlxVuzBCoQJ68D0LB+gWPQIAEUCXzwRgKl65Z4A8OJMA/6s/sR1MnAis1ciAQDLBcSEdmiB7Cd2t6mWtV1nlK7x2TYKngN8JLNpRoNhuiLz4nznOFxAt033mRF6TMHFRYseug4AcdQGYQAouTkYRAWaMp8U6ad1lsk22S0Nk3yyCrxUy9WmQyC5YwKsPaeJmHlpxqD7Gxvin3LW1bZRARjaspISbBJVuP1pyRWeSyzBW6KHnrxfiPUTANGhMRV0KS+7raa3GUvfN38Ne6hiOSIrsPDYLxiCndJGWjwrHO2wDpyVfr4gS3kCgKPe6QjFezTAQyJgAAizYnxuYZbo0sxxum0IsJj2CAC8Vq9juYMPINNu0/ptO7Il6brfzfTiQMA1EcDGhYFxvvsuCrNhh8BCmbkrT/qtOTkfoHBqBTf+kFSrIgOKcQX6ZIKAmwODiP4nTFw3POsKCshS9AAAnXc7wvcBgFbMjtGtzeR5RklpIshS6JNZA2bRiQQEsrA5GiaTXzMAlMpGFAgmL4S6mApJGYDbDgcVhRg5S8B33x3C/pDYfJAYF/SZ/bkK6QAlDj7FVtxNh/Y0A0A5ZlHHeThFfO6SUqoTALw6C49EZP71EwGYMtFH9+1tdpZuBmqSMV2KkzUxDofHa3qe',
        'MnIYAHLAtTne3JEFIM8X0Y+6alZbni+yPN/3c1qcTxpE6w/XMI2RaRTpqmbjqG2jY9sw1wc9ndFbRg0XuW19YASQNUIHMgc6sFmql384y6GbWwCS+RMBuADxc9rzWmY3pyYAvSDkBFAqZw0gncTjRM6aHuhf1aLAPLDNv9jzM4dc5berbXqFp5BtW+CMd/2d8zYMI+6GKE2jCBrC5/TvPh+DH9tGvXHlF7uhrbvPOxxOdMDSGaAkK3impxTJNi3iQCMBo3eGQuI9gfAZAPH5GcULCj4T1IkrBKazmgFwnEN9aY4n6x0mX8paHkn0SgoZKPhhOk2vCNE6UDYRbb3D6ze9gbYtSFL9sNUmIToCIEkjCFU+FCQlqxgAEjrjdiocB4NM4qz4d60mtwCk507yMV6AeR6MCcnbMwMb7MkEUJKAk4IY3KGLEnYIAKxn8F9xVu4k7Xnhd4xKBECUZQfdhEYN4tb3ScQP2kQGFCBgreQ2Lv8R6/flkHPiHgAZFbqSRW1r8jnX36hLfQTAFnsKQggAJhW5uaOoOqPwIDFkfP7TAPgW91/0JjT3T5xAwK3LkAucQX/PXukIwMFGCeRS+/bo0vMmcUU+GqaQ7GOZhIemySgAuEJdLyczIHUUfUcA7HbcJmLDBXgO6QQDMozsLlcupJzNZhO7RtF8zhoABGAFTasBjABingin5tYP/TGpF7Xm+Q0A+6cAYBm2J7zIFWLu1ZRnDE/yJMMb46QEIhjUDABeh3qGJ5Rtd2cG6S7ZiTIqdbkLNxiTbPJtOFGUMubkCEtdkwXY2TUf+aFvQFTt2q6lRHed5CSJlj82hQFR0z4EEPnG6QFgHZhFBoC8mZmHnB7zIdQEOwDeWRl9HwAsAWYoDoPxwJaXf4HxhRQD/FnWmYB+/c4BKQP9jZTifwo+lvVsEv6GDPbOdnNus8wRl04oVdWDnQbVZl8CQRQ0LiKbfEaN1ioohS64NKSCOa0cTQIUZ3raoeUfjA6Mjb9rmK8v9J0xYiiKzSxUVcmb',
        'pik78xwDN9bTAPgPl/1g60u8l2VQtSbSD8F9TZ/moE5K0add3gIAHaBHWHR9NHz0K9ExXdSDaMONgU3oSiFICcIdGbeabHunADgfqSqsv6K/IUeBTGBsSoEmHeTROSUb/qjeCNCzfo/GMFTBSVhb/9X0uitbY9cwgszEVfFTAWAWU1/+c6BMi4GwptMrei9MRxjWx4xPy8kE3K6/uzPJBO+eMPQ3FNWRYR/Ym5R7+Lh93CIlIE9AG75jAdjVY/VGdD6DfIKkDLyIuCpmnbIpWGpu4DZmcG0jNn4BK2gAAMFWGt5Mp6gn7vHggmmo0vTJALT+zdhkflj+5IXT8jCGOSoiABwTBsEEHNd/cMo593XhoIPSWozMMAS0D63ONyH38GU4DbvkNkJZyJ1RANvbfzuS3fqHQwwXSm4RCLoyARr2gG7gnLzWNVvBJusoK8nkJdwVkLbyasJ1HRbdUbycPBGACcfuxp5Mrnxmiu3IUlEpZwBglAiAKIpOAfhByJiSeiH6I26IwewVbfkqN52GZDxGAzuDCERVFwFgr21OnSh+HNVhUy9IgPqSurFgI+xiEJ2sv6yDzg0wABhi3TACPNu/vLo8NYpPPhm6ZnL4eLlsTzmiNwYAWkaoeUbyCABsc4mwtfBntP2j2zP+KQhHHcqCwoy7+DJUQiuE+zYbe5s2ey9GHDrLulp4UTTxblnlIUvcZsOdIScAOBFH3zOweCTH+heP8fHLbZdLqNGX1vTiaQWRb6yL6T8oJsgOV1v3jCWaqXMYgBJOYEQAcBy4hl4aAFJpDsZNRexyYcxIXHBpAQ2iCPUHBeJB2U2HqO5kzK51JcQMxAm0cGES0wEDIEG2Y1GebwwA1h+xH/TKDoDE3E8A38VD1di30F/OTGy7/+ZxAFjTP++593q0/Mk/I8bvBYBPi7IwdOAEAEBUlh0ANcULs8KNuM/DvrSQ2i9wQoJAzJPkrkNDOgNP17amUZYVwOuW7zRMqP9SGa6AOSZ2hzhaR180gIhOACjLhcIw',
        '+y0AMIIAgNtjOk739KdlbG4qmN4ZK34HANZXpv81Dvn+h9tbEU4lAADQi2NvSnehAmsAAC+ALti0AABDNtHo8n/79sAGlSKEDP7DoZAIXc+tP+gUQImBKRnjClImk3wVhpyECm6lRU7MAAQkAWb9LHUIhkkLW2auNZF/wlc3dIbA9M1jJa685MWfzZbfBUB8uWd/d9VdgdMxwN8XgaQDgN6SwoAowvLXiFC5D7p1i8D0viEJ/Z0aI+/9C5PMEDotGVAKiqEEPrpJbxWg1o2ZDABBNWXKEZfIxExWXCiWHJKfALB2OBCgGLFtbwEwj36LAF/jwNd5+N//u2G6mb4LAGv6Jfu7f1r627PVb++IALfNMQCvukyAJQACAAD26nvf1YGHhr6c/B0Ohu23yWa7Wl5xtQdjtaHf+BIiUEAAPHXt2RLxBKm0+ApcG9ttkry1lZgLYfuthAAYAK7PJCAyAEgGoM/9u+Vvjsvfup0QAISrK3H0jrcA8G0gOMHtV3+y/vsKwE0jYXIGQOcGxupLdZW6BY8AluTpPPEaacnbBNvw3wQzqDptkmd8Jlb4lY2Tb49SQZ1pstikgVd4hlX49jvvW2FRdBz6NgEwJSNI4dxXyu4AgAjcAmDI+HGO16//DIDuTh/+fflPk7sSwFRHV//033zzhWevdy0fjYPvBEDPDMtCKHn+qczSSu3nc1KCtxu8N6j/eCAeZaYKQ+IaFlAMZUW+fIZag3XFj8kKoOZ7EYVZvduRClAwxcTsph5k8s9yzfRtsQHAHGQm3fpPNKAXgOPrpz9dcbB+lAAv/t/+cefNz+27ZGBzJgE3PQCsjwBgTUbP4vVF6JaqdR6i5f8bNT4kjID705USL8kfUMCaIekvcPQ/rqMM40EvL9Q05B1IwrcYQpmqMaWTNTpMpd8WE5xOePrQ1QPI7vQAhAQAFp8cn3B1pgEn6zd//OkWAPKj/69/svh37v/m5IXPYQk4AcBZ9xKAahz5gbTZDXZ2VaQYJCVf9t3bMMHjuJsb',
        'D8PFcZiGDcIhm4+6eP30bq8SPAJ9BCnAXnCQ16yjHXsM8BiiAvlOALqOkCPzdGqE4cQZ3L5w6c9P6stbAMi8UN6DV1E0BShMzH8LjV/H8VAzqWvI/3XIAFwbL2DkETagHBvOEEIAR4R21STtRF3M1eV3ztvEvEKOsuMsD7Wpetuk/hiTt2Z+9yVvD995vNskGXqNQam27Wa1Tta/NiqgGICsKflOhrOXpkghMq9SRrjpoEKtSkp0p58ZwTkFolVFX8189uZyg1KfvBW/x/FPNQDIl1yiLbtAkEtCDU8xXlDKQgjswIoTrnw2fd74O8ehgKAJw0YKCjcgtxKnXTETy1LMNC7D8O3bt2Tc7UshLHFBO9NoXWJIxLCVBWKsm0NfE+0BwIBaGOro5GnL6OT/Kv4dZ0nmJeWwa8Q8q/UH84WsIn3/te6YEta6/8M6OtwCgDDgCMChKdHN+Lt+aMqO1snqFT7nX9Q8mF8HlNmNbBKT+T9QaByCIn1UIcTdv0YwuPC8y3kQUDi5R++jzHD8uBuQ/f8eUSc6IxrnFgBTGVeiYgDKs8fU73oVqC7GntWfo96m2d0glDeO66qTczOYvr77YjRJAsgOUCj8d6eRIAPQ8FilwIBHroco+a/cePJv6i7F0w8XJM0hOTZb3yfifMkHZBMnbLB+G72D+wDDJVHm3GrA2pRFKRTOwyQry/W7XqfrL2s5Hj0YClvW73ggdhRLYHA41f27IBAAeZKjCKmGNSNgzOCBfkQdAxDmONdDOyqzDWVBNy+Eenl9QdhbF9fX3bAB+fhlrG8HMfHv9AVfgyTu+2q0DjOt68GuoHgKDTCBuiydt84xEMRmLNTXmKglAOryQ6uPzeq/toL5g7lAgFNkMYtlqYvD4UQN1uZnJ2LlmgJaQyE86gHoXxrkwAKNc3YblruoXFOWst2CU4e2dro/PcAcF1khxempy5sLyE/sZKFfh9xVWzdclAatFCW+bw+cdndnY2V5yTMioJdE4+jZ2nlOD6OKaMuS8Yxr',
        'q4H4UDYYsH6I2djuh+MPRhx6ADQDgEK8P+KSJBuB9bEkoLtZXsERWm2vyyZpUnKB3XVR+73VlVxAsaGZAKkffuUxP+//d3DtXKl90sG61oUteipnAqD7lF4EZoZVIEkcBsAYLG32/mCG20ntJxMurgXzR9YDmNdezCbjKipxCnErTPSHAwAo0X/SoiQmWAK6QAj6CQkQPDLDzWoUrlKSWGfIBtxkGXfjuCQ6PrqJJ0j9x+N+SpeSkRtKGNO81XBptEQetSYLGUPfZms4iVsz2FWEyAsmjV0bk9XLqXnUsor5I9SF9fppHSL/x+jpGM0vh/5CMHMbyprcDHlxAGCpOVvBowCwG6BIj+8PxAi9g4HJNSV6ZDaZ3OPfTE6+V8tUir/jil3VXbsrLLIbaUIZc7nbVWzVNHce/Z7eEfo20+RKO6C5KozONPU9haWJtm+9AB7WkKvYxt9N9x9TElMXMMbzgLwja8PBKNYa9qRuUBUyyYBxArdVMZS3fD/gWoCoWiDQNAfCrslyzs4xJAJm3VU7QII/khFIMl6rf5Z+6KZ5pin03ZVVHZGq4Q4yQW41liOen88OvQDclsWvEJWRseB9N1rbFFrKBVOUvuRliKcB8PtONo07FmI0Jqt46xg4EqKU+AbJ2/D0XOBwYD4YESaG+RQ9q2Zk9oArczROFbZb9Hqhy2KF7fXsihZ3/XqvwFWe6XWNZsmKoroIHGlMCgXa7QX50RloMg7d0RjpQGmrP0xVTE4gLO267HQfFxlL011shga9iXx3r+T7yuIF34zDN8PMjXeEazCGoKTNgR+U2JtLsvNddkai/op0lbIdNx0bi8rZzKF/UbSGCxnQWgdmohVtNsVFFQJBND6Q+Dc4TR0ObBPVYhLDMiMz/kLtf6Ac4lV0cI75cMkUahIARDY9lJF7GfNp2j5guvnJi7jyuZj0xKMxcIVHNy8MN4Ox66NxzLEiqQAZgST3uSWkXhsnQPthjvH+sFfhKuJaZrAXcXZY9+snC+Gv0raaw6sB',
        'APAK21VlZkCk9nMHDSWkACb0jkam1TDwIgDQBWv1MSGuTpwAJEBHlexurL3ggcl/W/phi1zReerh6ILnL1M3/cvSrGr+O3PlySy2yTzVEei9mE5ojsNRxMI1M8BaSAU8f+WTDzD8B1HWdKPjuGe9yShGDkCyigtGnKwe7hiAAFQRjsZB6nAgS16/5lzBIxQGHQABgiiCoIsEagagZQDqsrLHM542CoIfDVTMuIxDvNZ559CEeHheyosAQI7qahvFpyGCovS9KqMDxcL5lTkbK9cRn1J1F1wE5OK2PpIUDvI8zWz4vRToLAQtGE8l+2FOkV5tABBO5qzJodQkEyU8jembg/2f7XRr95vzDbxMXxDb7ykVIgAoYCjj03t6CZiq2PBUn5O12RMbJNCA2AGwIZGVo1vWDBxQk9BWGnXoV0hRZgTHOrK7gxzLmkOBwGxJgZ7sqGD5bhQTmzUGgK8ZgDypAMAIt1N3AJT2rubcjW8k3zOKiw4AwSER3zYCd19DBS2QbCdr+p6Y1H4+v+1yalrDuGoAuHhii8wN2DiYNDRti7OTxeD1BFcIIhQqZtwmSc+L1og9pj+ZERvcohAOiSh2b7LaoyU0AMAIupm7qQc2ALAYgIZEn9evQRIlBUyltDF0GLWILCaRgzYKbAK+iDtmLhCVZ+Qxq9H8bEGx4dNJAYA/enKT1A2G8DOUVNw7AAja86gqHcSCE/W/9mpcmnYlzn9C3QMwhSXh80PyhQXGeY0OOB0AN66brwiAYV13nHnZIQIAEYJ8Zgm9pneI5ugSjlo+cmjbrEFkRFpGOX+srvdsAnKywPqOpyP0W55rdACAeCIAX2P4EEeOPBZR3BnB9iCArAO16d5GEQDaSmk579SSAQgulPQdYYgttD4B4FLt/4G7LVebigCobG65LzJdkw8gmwIxiMyINIcKw0EURsEbXCyQhRn45aAEpk+wwmyQ7jgFT61YVfB0dQ4AnKc3SpIGwQigGhj6dyfGYgTFAAAdmOTrbXNRTpKEOQcs',
        'y9UKTTmWEIVPqcxrcRMPyrBhJh3dtM2CZSzFQTapAAYpCQBKDUt0VsKk2qMZTrMEikUkcfagbplQMWYqGyn4aibp7VkD2AQYOM5GzQpmgPNxHBuJp3eKFsYKclt85Z2/+QQAwAhkzBsrDPOnk5CY08NN1Z9AqQYP7tmgQoN23ORZl5/qLLNhySiLJQMjByS8HodMTQcAanm2GYMumuFgQcHiwG79C9KTWY27fBzm07u8hC+xwDuclZWuR6czwhZ6zQEAX+SRyaf2CgdfCCdkK8gUUnp8bgRIvCi0z0Nn8vp2ZrtBZZKCBqYfTWV3qhcBEst64Yf6CACmcKHGVZim1U5X5gwx9ht0R/BhK/0d2Kgq8AzZnmcPdxhD7JrAs1CbOUFBDseayDZt0D2v/vHMio+jjO+BAPdDYT85GbowbiDDMXPiFHcHRtCkrg3xO+XwqKiJGmYONmHOYcCl8pgJYOgz8crUb3GpIlcosr7CO5J5GplAmEmTGwgAAVBXiIH5DroB00ns7F0B1AJMDuJcmgIAYXV1XS8udInhvfNpUxnxFQCp3zhZ4T15YCLorGDK3K1FfC9VkPZM3F7thUyVLGAxe8Pcr+4qDPiEfDgYlJQ1f0mqGnIeZyTAec0PJEZFWpj1c+LYdM3FdWVSqgpMNMysttut28gMINtN6IRr7sznDqoLDs3kuZYKdVlpHyYghNXQ1pMBwI1CLTipNsyjWJ212Qk1lqbAhMjIXB9iQwBK2OcvcYWMbwnDiQMRmKFpIGz6gwUnPBplG8xMpq9xFLWaAUBnKSPuFRGa7nfoIBhWrV4oE1gSAOjH+5bUHOk+Uh4xHovz/bM6G8jsJ5V4MgCgUcVBPrNBp6D6Du5+p4WJUNyKCccnKtYAwuI1qKVcklePKWFAfMTMUmFTmlIdAdC170NQu078QC30LQClxpyXJAEAuRoA2NlNZoosAZqjTaP4ixY0HP1dbOcaTA+Gk6hNAwDGD0xOvnduECVoh+mgkaXfe4s9z8vKIkRdhNKf',
        'iGxgaFoZSQNSy1CEYnbCMKZOMibBxTXbh/D+/AIm4DIergQAsIsqkNEQAoCDMTkkNxr1jZLIvJi0pM3DBg2GX4gf7i7N1tmKb7dHN5f1AJXM+wcn0YR8aLg5rjWFmbsN1XHUJgwAaSbOSjJzgzrpXj6z5iwAIH6pIgvMUuF6feBrhPUJAPtTACIDgF3zFOEokiwA9BZoHo7Chn0RxiUOUWVReveq5ROR2Lvr5EhOKh3icDMHAFHw1IoQ16xB09ocQsaxqe5MYL8mvx9B6vmY/CXl8mTj2NhYIH1OwQfjQQDw+OBFFK9CilbWJaoH4X3eY/j8rO6GDCqOvdEubhsA8MpM5sGdopT6zPojMQSf8flY3A9wggXOelctAJAfQ6DA06eNc2BBcpvoTqPhHidbPDUThjBYFBwfKJmZqW/ALrVCa6pgHgG2AiCfeNE2dqRLmxJeRELX90JP8oK0XgzZlpRBfKVkZShGdzxNUiHInnZtcpGN0utMJygREgT++dOBAzAqUH50QWTrxx8zPE1Y2xAB7XI8qeO7AIyYxRbJHRRWalSGkajwwNXKLRY9LdZwICumUGzt3brc4ayovZeeg/mkMAAMhwgNyb6wCTRzyHw8Lr4IuLrgHEhLhjAr2IBD47R3ZprQUm40wJiAyUfxB/A0TuPoHCIQRtU5ZT2pQG0KoRl0k9sEDk5TonX1S/WKEj1HmRFKkuBdhVJ5FCLO3aGK/DAAGJ+2+d7BheT9N+sf+r4/Z7LeMTSAMugFa8DBIbuC+2XEHdKRquJWB6MBDxLpfACAoILDMTpQyMldyqoZRlfWhwPIwxVF8PY6aw62qVcsXbeN/10MmCByOKwhGTIsh7TBlO6/AwAcBaMVBApfswmI5e36KRv2bXzLXknWgJpsEplVfDyt/66Loq8qI/PYJJW+FB9JpCRsP2u0kzKUUoq7SsCXppNTC1/hCvm1Tdpp2sVBvrAJs3g06BgybWhJ3OohEyeXFMudU/9w4ksA7Iy4M3t6bMMFGgtIDyLF',
        'N8p0hToHuAoLoRfFFEdi4zP/VPGE0jZfN+/TgA8A8AXrwOGoA95d6j7mNV5TXEPm2avXtn1462iGaRrcpCl64BgBWgd6Ice+v2PO1Lq5V6RFdku5oFmudgAhvrIDYFjhPqsLddQAu6QkW4dML1/adyve/6riUrMGNACgephK6v0AvMZDwcqt4E90FYv9H893bSTh1g8oUQhZ1hifO4xNZqNu3JxJNTETA9VWcKs2c0XWh7C4c05BqSHFQbK7ckZyg/DRA4Bphy1QgDbJ5kAaUC9w484BdUH7brUrwCXdLfd6ac1N/d98pAqgeQjn3awDfiTFOUuFhf5WuHUnJPc3rupdTWZQqj+Yf9OYNsHcSw8AvZs9xJBYrcPiHjMjyiGGPwI2kCKX0XH9MpJmkRQvl02zxjTinGxqpvkYybvHrDruBCBc6yYr3kMn9wEAAnWpM0rgWu40Q5H24m7CRGKKyC6UQtQ1pWxNU3rqd93wcc7jz8aX23z1SokpuZ2tw2L0DgDM7ADZQC4RLvoIgNzGQlz0WSh8IIZMYAH0mpTknoBTCBWRH95uV6B4Ic+8//3HSgBf23E4cExFHuUeUTNlhUBAN2E2UwvsM3dJ/a7jcPDbBo1SWP7QBuVJo222CWWYjc+3hYtdZnxyUBWC6ZT79degmwx6UoCmNEwjUZ7pCF8j7m3brCohtG5Y0qM1P4dP8FpNCnIDJqZwURea3zVdO25yzsJSQBpscktS/NH0HuPSj0ajnEE/sOOjQnNyhEmy+B4AWVabAWLpBPzOxiLumGyxv2xOk6PlBHmYYep4BwG4X86kKBAqAJInSKT4aADA21hQLIT3gwhQLPbtnTcY8ZAwpZy2h8A9YhEI+tiGkt+SXcGO+2aiggHYvRuApqPQkdKwB5lxYlv2mT6SZ1gAnjKKEs2qNVJ/vPvMM1mGbAKjEhrwPmrlD6rAP9Iuktldh9xvq/X47ru9UajWEAJoesQf1pC5zsf/F1gjXfMybPEHS73CZD0FhnXT3gPgFbcF',
        'mDuW8DdDuxOAsVC3HTIsALAAlFjATw7vKcBeyE4AfD7Rf+8tlI+g1fUicOA3uGSbReD+jAGb+dpBfzR8PM8NWR06Kq50WXPjNB8PFDWX+OzmLkO1pW4y3c/KghrDMxHgcNezSPHQbOOsuT4w8DObQ0zvvuGelUYAVkXEd9B9o34GACjLIPLQKTcZF9FdRwDBZjdXZxkXLxEP30ZmZPiqsmJoAIBN4sDcCrqNzt/mzwTAenckUbC6W6d4/UH/XgFtRs1cUxIEm2RZ7uv3nrL0gvutw/7+lZ8FAJqzyROus84KVPcaLdgX4vJojILt0BjplMfbb99QWlJXpT2AEXhNgdMRgHvhGWbODQAc9HheRyh1/Lw9okDjAmQbcZowUvs7T/MNxcqdzTYNYuJnAkAfj9hLazNCpIv7nEx/7EKWEhRS9HxkBWxxu21qVFdglMbxvkCKz6MUbXkGgOBIuAeAj1m4pDpS355oIwVBLAA7vzOA91aHg1jdcJN8WxEC0exns8vP1UIDAJ9FINM8sH7PDPC1EDqzWQQOTnn7uegHZQS410MaxvldmfXdhCcAVAYAwxYl6E0HnjiJy5VdUAwAF6DRVrKDAszV/cpilBoBoAiu+IAAPAqAHyACuqmY/GVT6DtJIY5EEA0gHjgQAkwI0ozPssYFRmJxfi5k3QNwzkszh6Z1YUBlKxMJn1k4CADlfWT3ByVurKc/8V3WX87P1bEsOwFAPx9FkHv1MwHgQnxDVsDn982jaibOTsk4++2GHptmCAQOzZ3McUHZi1yA7LSTgDprxudnubNbAJDdo6LsnT+GXVC6jArjwXzY6F36apcmc0m5I+dhLs0nAIDba5gI1dDIF2V1cqWnUJMJ9zd1COgSrjDSqIucNmZe2jVTBNnVsAPAuQMAhZx1RybERCmjkSfOQ7KyYRdoazgdEjjG/vpqIs5y6pKLuPSYoO4cfYpbZpiLokHvnUmw0J5722w9831MwLzpGFF36wrWae0cZndOUymgQ6Xd7PKwds5D',
        'QYsB6K5jAB2TOKeWfnOBaTlcvmKXXXZpenF9tziyHaNibNLAVV6vDW2h9QkAINeKK62aKuMB8qyKjl5uryTT9los5rwvJQeGB6f2zhEQ9pAlYGck4D4ATXcjxbDqeJWDc+MWwQLuDPEsaQI6kqaeTEFRtT+pBIaG7Bo9lvrDd9E/DgCOwdGAyA0Xm0LKk9vf3NXWh05QVmBuyeLCZtmcGzm8BzigRgYACgXNfWEnRXanDwTfFW0qr240Zx2mSjL0+GLqK5ciVKdzzFCAqjD3rKGBiATA+jQAsImioKLUuNVilVdV1zEzVUtm7+aLld6YgKijDVw7enwPfzKWJuUHADfn4hln7wEAx0ENyCZ2Q1MmQ5zBR3Dg5vbM3CNaRgzhfog2U5w6fzjdfyQAe/QDrHXdML5txPfrYVKhNVNpS1yOvocMHJkzD5kUZxYIvQz0jB0A+oycCjLmdHHQOwCYq8vSCEC3/2aq/ipd8ZysFFN0N4NoFPcrgey6rKNo/IgbFx9/4eIM162XNWvYxteGCZmpt7kV78bIwOgIgB0591NHsC0YdqQdrsw7F/GscwL2aY1X9NXXRtu9+NtgE8DxbwjSZNdcofAtTkNNV9imqddlVT3IJPsxAHD/g16TaWERcwv0C3yt4rCfS+zorhmBDoTSKe9uJfrIjBugSKg6WycFgsYJDOVJhmvopPeoK/T7b5sMiFvSXEYgdZfi5dfKKwq+/nYV1phrrBYP3yrwEQDwYT1oM/0Nm4FCvia7V6RGAFZtTU7uX3FA6d3KwLqJ+RIgq6cA4S7bihGgQOC05QKMfB2pomET6XpfOBSwxDgq6m75tiEZx/op6UET4wZcktwzXhjqEJ4akYtPe+usEvtLTVZgXbZ8o6mPIelx3s3o5nWta9PChPKA8Yc2k6Zf9xQYx7OWGrVv8oOnN/awgBk2lcFx/cJcM8EdWd366Y1xWQUvF72kfPc7SIKsPfidQBqxKdbmEsj9/JMCwDSGhW5KVoKt7+0tEgCz/rbCJUrr',
        'cf/cvbuuUY/jaYdhv63gwuOLluumOAmVEAcxAJD/jqheDJlQ2qJYoyh7/d9xJ8AX6IPGPBCu2ABlSoob8Cy+76Ll4RbW0E8LQMBXTSMggqItj9Trm1VYld18DhN+ksPvHteumwgkIDhol11hkxAYS7kDAJP7AAwHx5sUPcM/i9E65EC7Pv/9wXBKFAUPb7EMGBHAzcDuKu9uIRWW+sQAmLZVvmV5gwsFhcjMaHZbRqb3qTieQLAaAIGyYVtMQZIEPBediEjmlz7pvEMgqG/zG6i/bbg0AoSARgHs4ejoM81Q93odVSEA2Ljfq5fq+7Bb/yNi4I8AAFcbEwKUY4UpxuVivr2B9D8yk1oUes+O4+iLoTGGZWHDSWO+tIb4GpotMEY1pz0Ne5yZ1Pagv0oUjBIDc5WtV4F3EVpFEvFH8/7iUiI30UxmHLIS4N3IKxfr7iLuufr0APCg57HMIHxDpFDX3aRaNT4x6h1TvDGEPD1mV/AUnWse11Vxfm0X6XltAgD8pMyKjaFpiTbvNDzz6wuwLJopOXTzIhrCFVMQjKKaPSIC+BgA8Dh8TuLxHVuwuWHF4420/Ng7vYPGMrQ4qA2AU8EUgyp5TOFHFfhATgNBv7K7y4wZPHb26D8uzPp3o3ODBIfazzUnsMRkBXjSS+P+jqn6LABwNyeBLNXFfpJg/fmaGYVp+TN1r4/wWCLobKOEDHjGi2OwQp7EQegJ7aoroNU36+fJ2trkf96dh+XhhLqbZUWS5l6pi2sYx8cbgKcDwFRmGEDjfvjVJi/5EkEmhr+4VywGNxRSQzP5gyGcqMRdSWadmC09PYPsMwDWnZ3pniYHwNk/rJ/1jh4mz+7oDuCa2aaMC9/2nhLePBEA0tpL3CjyBVoBV3nJ/g+0b+/AHGMtHugyZSTnaF1ViyoqI4T6+2BuCe9cYnrJYKnxuuniquLal3jnk1KuBWvIap+DPI7ykWPj6ecCQPFFikYAfEoNCl3PAm7ifve7C2YIM4nJtVrUeh3VfGPK/W8Q',
        'nenc2ebAW5j17wDvmwcb2cSClNJHjrLlmwXFE+T/owDoDr7TLVxuwcGPsqZ76yG42OtLGDiMri+4U5JvGLhzea9g4z/kkoeHBSPar2j53sOPaTHhHoWWkIIcNwvun7qgjwHAEnuP0g6sH/LGXIHqIb+DLmZxSTLAR4N7hPBlFNW4Net8wAnCYm6d7s+CyGja71s+eYLJazX9Ch27oO/1+br5wPrsAIAkJt3mYCPx+B4A5f3nWNw7ozq+/u4Ns3IMIcg8a04hPJn2y1ME2PdxN9mwOwsUZCQX4mFkzf0L8URxiZriRq3zrS+euqKPAWCvrCXuF4pHTCALzkUwHz/8ZswqOos98YZbCMl/rzEadGva4DAWppFm2J8Fm1QweM+De7Es/HQ5MaOiM5IC330l/scvAUDspuz4edYv9t2ND/7b9zwuGl6U198TgdYyHo66FL019IbHWucpcvOHhZAsZEQrXq0AAQYX1MyWrj95fAz0sQDgjq3/iMn0X8BuzcDBRckY6SApxMXDChhYJ3bRZiaeuk9+vNHwmOtb85Mzt/e4IpKjwt+scBkeBjX3FmJDmUZPcwIfAwDylrjTTVgfsBiCXA7JgHrUpwdwjszoRBAseKzENMR5jzyru0D1p8jMXYhpSyH2ZWdHY3/y2QHAAL1hQSEXTIkHGJUSni8uwBz6GEeER8UIPvwB9zl0Z/3mLPnDKRlXaDMuh202mBiUFZONkp4t5r8AALcJHKbV1uss2YDEMCxoPZfqMYcxmDW6tA3DV90tH/ZAXDwKvLGE+DMASYMbriJMKH8hPmI5H+cGu6rHSBYmGQECycbNG1rOWLwfAgrXY9y1yKNuTHtmm0oPToRJut6/f7Ak4C1qckMdnPMc1lpLW3Cw+MP+lwDgVhc6pqV1gxFYd5NmtCAbCvLte6LIK59dFy4SAgQ1mkc488XFUtX4fSLMhPFVqTPmTiahw323qNaPxaMrAJ8QAL7liYWgJEMAOt8kLKqIo+NAPLgGz8c4jblZdkbGkI3f',
        '/EeMVcni3VQnp0WAqCpaXK62coE3F8CqxUev5OdJANdrCvTirXVmOBzJG1SyGnsPe7GXKk5TkCzsrTl77wU4k/liqQr3qT7wba9hHjy5rqoMrP8ugd2NIfKMaaCeAwAeK+pKc/CHTOubZxQXMgTvzpAu1AsfY/cxvmB+mzkjq9MPNXYj4BYLkNwVuQv+7IS2v+YDAHMBg3oeABRfml2AuKoEpYYh+M/RoMhFgncyV6sROD/y1pl1bk98wYwMDcmSfPc1EDBtnk0eByR+fOtH0oC+rDS1+OD5AGDDXRuiubJ/PNxKQWvpLocQ90XgBpQPBAH27iIwls0YE6neBO8oEzC5tF4fMhDH4tqbTPPVXmtdLcTPWsTPBkAxjU5lqNaiNe47MhBQsljVHZ/TXRGIW77GMw8Lw3vjsSVhAO42dRl6Q3gLMjM5eINJ/HvyTCP+lnpeAIwa9LyTxwveEBuvCQJmMbROs5pv9x7z3oD81pcTz4tR4GamtvJMA+bmfo7ZGDR5xzcGX0pdHgvxYq6eGwAM8AtWUJCtrvv7vZIcfKASFKb8Rbe6MIUO4B5L0P/6km2I+XnS1igCUxVgEjftJJ1yJeAZjIz5l94nMWKfBIKuSl8y56CTmEvq0jwBg5SsYoPBnnb0hx+MDqRJT4AcFj1VIahUFO60DoT1/3GoOZZc+HaS7t5IfDU4psz2ew8XYX5pAEx9ojpysDqgusfqyNI1p/xunE3+SLFQ2jNA56FeHzkwzb2YbAa8ccyrP5xcG5m3Be89xT9ciZ9/kgf/RDJwgUAuKoxDwAiNQQALzYBBWfKpiOH4UxH/A6MQHtlfC9MfJ67FOI75di6wbuX9fWmE5ZrCYN5/Tjk+kQH7ZBCYQPXIvVq03Qr5TiLGoKqllGPDq5R2IpKEt/y3knvE6WsqsELz6lmKOqNq/P66O4W0PpXofrrXtTKFGmMOq0qbu697DBzYiDKSY/W1CtrU3AHXSwA7NTQTgyYOTQgZ3xfQ2Yk8pAi77Ihdu7u31K8P',
        'AAgBmwJzbItD0yZLjmJgQOD2qqmSvVoTAJ1Tx63FTJ2dZWFyyhRPppTg7OVEPrLq8hwAmAzIQxeB0YOyroFBt5M59px8P9pZZkfDdgsADkv5Ir/0FjPc91rhvsbua+pPJ/2fBQAT3Ht8bLtmTkB6eF1k7Qnvv4txqWl4B4BSc2Pj1356ax/zNmuYEp+54VFMj71PJvyfCwBcV8I1+0p35PwVSHEKtgccHLg+bs7V/XWWSQ9ANUOqnPe+g3weQkna/A6CykZUGQTq1w4AH9tS+oIMwdxWsOZbCzSuVmGL/gKl5bxbf8J1RTKcHNgVfJNfQltvVg9LQsuPZMW8Vdef+oE/DwAmw1XBmDya7lTcXHGgHWgDUh6LL7RMDADMhoy7SCyflN6BK8Wu886zQ5GLQL2nzPTrA6CrbwvPPt5WsO6h0Lg6lu9t5Tth8t67oaJvReaaiFN6/Kq2+VBpPv8cj6k+44tTWwQ21e0VJQyD4cLFhbAAoCPDZk7OBV/zUd6S+peyY4gW88/zjOqzvvprK+I+T+j4+SdMBrxyTwHg7gbZX2PSdV52DGn74LNtkvrcr8BcVorcpuqzJc1Ms5ELADYEACj2IuZerSKzdHS7xyZ/mlpB8BmlVP0Sr46X25tNYolLbiLu47oy90HlzNmO+PBbhVN+cpv2OJ6Y6yBU8LkfTf1CL9EfJ3kEw4TPMSahOdzkpl/WADWS9nhmyLGV+u9W8Pkf7xcDwJS4TlrpBOi2GICmA4ArQN0DXfwSi//FATCf+LojKDedZqtVgpFEaMCPpl4SBOIXfKpfHoCTavLE3XYAFMwd9hzP84wAqC/VT5jxTBx9KPT4U6Z4fzUALCEBG4ckoBKf3d7/+gAAu/x2td2gSDJW+ze/OQDgB0gF3Kwo9OUzacCzAgAOetDeZnyTzG8RAIt1ABJgP5cJeGYJ2AvcrpkVevQQ5+nfOgDQAZKASjzbgzwrACiAuJAA+XyP8bwAfKGmLkmAfmqD79+QBLz2yQhW3vM9x/MCgGtz',
        '3E0WP58APDcAuCBk9dT+5r8lACwV+G7xjBqg/i/QPZuZOye8YgAAAABJRU5ErkJggg==',
      })
    -- decodeBase64(data): Decodes a base64 string (used for the embedded logo).
    local function decodeBase64(data)
      local data2 = {}
      local text = [[ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/]]
      for i = 1, #text do
        data2[text:byte(i)] = i - 1
      end
      local list = {}
      for i = 1, string.len(data), 4 do
        local byte1, byte2, byte3, byte4 = data:byte(i, i + 3)
        local packed = data2[byte1] * 262144
          + data2[byte2] * 4096
          + (data2[byte3] or 0) * 64
          + (data2[byte4] or 0)
        local out1, out2, out3 = math.floor(packed / 65536), math.floor(packed / 256) % 256, packed % 256
        if byte4 ~= 61 then
          list[#list + 1] = string.char(out1, out2, out3)
        elseif byte3 ~= 61 then
          list[#list + 1] = string.char(out1, out2)
        else
          list[#list + 1] = string.char(out1)
        end
      end
      return table.concat(list)
    end
    pcall(function()
      if type(writefile) ~= 'function' or typeof(getcustomasset) ~= 'function' then
        return
      end
      local text = 'DarksoulAssets'
      if type(isfolder) == 'function' and type(makefolder) == 'function' and not isfolder(text) then
        makefolder(text)
      end
      local text2 = text .. '/DarksoulLogo.png'
      local result = decodeBase64(LOGO_PNG_BASE64)
      local exists = type(isfile) == 'function'
        and type(readfile) == 'function'
        and isfile(text2)
        and readfile(text2) == result
      if not exists then
        writefile(text2, result)
      end
      local asset = getcustomasset(text2)
      if type(asset) == 'string' and asset ~= '' then
        Assets.Logo = asset
      end
    end)
  end
  local Fonts = Library.Fonts

  ------------------------------------------------------------------------------
  -- LAYOUT METRICS
  ------------------------------------------------------------------------------
  local isTouchDevice = UserInputService.TouchEnabled and not UserInputService.KeyboardEnabled
  Library.Touch = isTouchDevice
  local SIDEBAR_WIDTH = 188
  local HEADER_HEIGHT = 62
  local TAB_HEIGHT = 34
  local CARD_HEIGHT = isTouchDevice and 54 or 48
  local CARD_DESC_HEIGHT = isTouchDevice and 70 or 64
  local OPTION_HEIGHT = isTouchDevice and 40 or 34
  local CHIP_HEIGHT = isTouchDevice and 34 or 28
  local FOOTER_HEIGHT = 64
  local SEARCH_MAX_WIDTH = 176
  local STACK_BREAKPOINT = 440
  local LayoutMetrics = {
    Card = {
      Compact = false,
      Height = CARD_HEIGHT,
      DescHeight = CARD_DESC_HEIGHT,
      Chip = CHIP_HEIGHT,
      Option = OPTION_HEIGHT,
      TextSize = 14,
      DescSize = 13,
      TitleHeight = 18,
      DescGap = 20,
      DescLine = 17,
      Slider = CARD_DESC_HEIGHT,
    },
    Row = {
      Compact = true,
      Height = isTouchDevice and 40 or 32,
      DescHeight = isTouchDevice and 54 or 46,
      Chip = isTouchDevice and 30 or 24,
      Option = isTouchDevice and 34 or 28,
      TextSize = 13,
      DescSize = 12,
      TitleHeight = 16,
      DescGap = 17,
      DescLine = 15,
      Slider = isTouchDevice and 54 or 46,
    },
  }

  ------------------------------------------------------------------------------
  -- THEMING ENGINE (live theme transitions)
  ------------------------------------------------------------------------------
  local tweenInfoCache = {}
  local themedProps = {}
  local themeBindings = {}
  local colorToThemeKey = {}
  local staleMarks = setmetatable({}, { __mode = 'k' })
  local themedCount = 0
  local pruneThreshold = 4000
  -- pruneStale(registry, isThemed): Drops destroyed instances from a theme registry.
  local function pruneStale(registry, isThemed)
    for key in pairs(registry) do
      if key.Parent == nil then
        if staleMarks[key] then
          registry[key] = nil
          staleMarks[key] = nil
          if isThemed then
            themedCount = themedCount - (1)
          end
        else
          staleMarks[key] = true
        end
      else
        staleMarks[key] = nil
      end
    end
  end
  -- pruneAll(): Prunes all theme registries.
  local function pruneAll()
    pruneStale(themedProps, true)
    pruneStale(themeBindings, false)
    pruneThreshold = math.max(4000, themedCount * 2)
  end
  local function colorKey(color)
    return math.floor(color.R * 255 + 0.5) * 65536
      + math.floor(color.G * 255 + 0.5) * 256 + math.floor(color.B * 255 + 0.5)
  end
  local function rebuildColorLookup()
    table.clear(colorToThemeKey)
    for i = #themeKeys, 1, -1 do
      local entry = themeKeys[i]
      colorToThemeKey[colorKey(Library.Theme[entry])] = entry
    end
  end
  rebuildColorLookup()
  -- trackThemedProps(instance, props): Remembers which properties of an instance follow which theme color.
  local function trackThemedProps(instance, props)
    for key, prop in pairs(props) do
      if typeof(prop) == 'Color3' then
        local entry = colorToThemeKey[colorKey(prop)]
        local entry2 = themedProps[instance]
        if entry then
          if not entry2 then
            entry2 = {}
            themedProps[instance] = entry2
            themedCount = themedCount + (1)
            if themedCount >= pruneThreshold then
              pruneAll()
            end
          end
          entry2[key] = entry
        elseif entry2 then
          entry2[key] = nil
        end
      end
    end
  end
  -- Apply a theme in a single pass, even during a hover or tab transition.
  local activeTweens = {}
  local function cancelProperties(instance, properties)
    local active = activeTweens[instance]
    if not active then return end
    for property in pairs(properties) do
      local animation = active[property]
      if animation then animation:Cancel() end
    end
  end
  local function applyThemeColors()
    for instance, bindings in pairs(themedProps) do
      if instance.Parent then
        cancelProperties(instance, bindings)
        for prop, key in pairs(bindings) do
          if instance[prop] ~= Theme[key] then instance[prop] = Theme[key] end
        end
      end
    end
  end
  function Util.releaseTree(root)
    local function release(instance)
      iconQueue[instance] = nil
      local active = activeTweens[instance]
      if active then cancelProperties(instance, table.clone(active)) end
      if themedProps[instance] then
        themedProps[instance] = nil
        themedCount = math.max(themedCount - 1, 0)
      end
      themeBindings[instance], staleMarks[instance] = nil, nil
      Library._cornerBases[instance] = nil
    end
    release(root)
    for _, child in ipairs(root:GetDescendants()) do release(child) end
  end
  -- bindThemeCallback(key, callback): Registers a callback that runs whenever the theme changes.
  local function bindThemeCallback(key, callback)
    themeBindings[key] = callback
    callback()
  end

  ------------------------------------------------------------------------------
  -- INSTANCE CREATION & ANIMATION HELPERS
  ------------------------------------------------------------------------------
  -- tween(instance, goal, duration, style, direction, skipTheme): Tweens properties (and keeps theme tracking in sync). duration <= 0 sets instantly.
  local function tween(instance, goal, duration, style, direction, skipTheme)
    duration = duration or 0.2
    if not skipTheme then
      trackThemedProps(instance, goal)
    end
    cancelProperties(instance, goal)
    if duration <= 0 then
      for key, value in pairs(goal) do
        if instance[key] ~= value then instance[key] = value end
      end
      return nil
    end
    style = style or Enum.EasingStyle.Quart
    direction = direction or Enum.EasingDirection.Out
    local text = duration .. style.Name .. direction.Name
    local entry = tweenInfoCache[text]
    if not entry then
      entry = TweenInfo.new(duration, style, direction)
      if duration <= 2 and math.floor(duration * 100 + 0.5) / 100 == duration then
        tweenInfoCache[text] = entry
      end
    end
    local tween2 = TweenService:Create(instance, entry, goal)
    local active = activeTweens[instance] or {}
    activeTweens[instance] = active
    for property in pairs(goal) do active[property] = tween2 end
    tween2.Completed:Once(function()
      for property in pairs(goal) do
        if active[property] == tween2 then active[property] = nil end
      end
      if not next(active) and activeTweens[instance] == active then activeTweens[instance] = nil end
      task.defer(function() tween2:Destroy() end)
    end)
    tween2:Play()
    return tween2
  end
  -- create(className, props, children): Creates an Instance with properties and optional children.
  local function create(className, props, children)
    local instance = Instance.new(className)
    for key, prop in pairs(props) do
      if key ~= 'Parent' then
        instance[key] = prop
      end
    end
    trackThemedProps(instance, props)
    if children then
      for index, childrenItem in ipairs(children) do
        childrenItem.Parent = instance
      end
    end
    if props.Parent then
      instance.Parent = props.Parent
    end
    return instance
  end
  Library.Roundness = 1
  Library._cornerBases = setmetatable({}, { __mode = 'k' })
  -- addCorner(parent, radius): Adds a UICorner.
  local function addCorner(parent, radius)
    radius = radius or UDim.new(0, 8)
    local corner = create(
      'UICorner',
      {
        CornerRadius = radius.Scale == 0
            and UDim.new(0, math.floor(radius.Offset * Library.Roundness + 0.5))
          or radius,
        Parent = parent,
      }
    )
    if radius.Scale == 0 then
      Library._cornerBases[corner] = radius.Offset
    end
    return corner
  end
  -- Library._fixedCorner(parent, radius): (internal) Fixed corner.
  function Library._fixedCorner(parent, radius)
    return create('UICorner', { CornerRadius = radius, Parent = parent })
  end
  -- Library._radius(value): (internal) Radius.
  function Library._radius(value)
    return math.floor(value * Library.Roundness + 0.5)
  end
  -- addStroke(parent, color, transparency, thickness): Adds a themed UIStroke.
  local function addStroke(parent, color, transparency, thickness)
    return create(
      'UIStroke',
      {
        Color = color or Theme.Stroke,
        Transparency = transparency or 0,
        Thickness = thickness or 1,
        ApplyStrokeMode = Enum.ApplyStrokeMode.Border,
        Parent = parent,
      }
    )
  end
  -- addPadding(parent, left, right, top, bottom): Adds a UIPadding.
  local function addPadding(parent, left, right, top, bottom)
    return create(
      'UIPadding',
      {
        PaddingLeft = UDim.new(0, left or 0),
        PaddingRight = UDim.new(0, right or 0),
        PaddingTop = UDim.new(0, top or 0),
        PaddingBottom = UDim.new(0, bottom or 0),
        Parent = parent,
      }
    )
  end
  -- createLabel(props): Creates a themed TextLabel.
  local function createLabel(props)
    local state = {
      BackgroundTransparency = 1,
      TextColor3 = Theme.Text,
      TextSize = 14,
      FontFace = Fonts.Medium,
      TextXAlignment = Enum.TextXAlignment.Left,
      TextYAlignment = Enum.TextYAlignment.Center,
      TextTruncate = Enum.TextTruncate.AtEnd,
    }
    for key, prop in pairs(props) do
      state[key] = prop
    end
    return create('TextLabel', state)
  end
  function Util.dispose(instance)
    Util.releaseTree(instance)
    instance:Destroy()
  end
  -- createTopHighlight(parent): Creates the thin top highlight line.
  local function createTopHighlight(parent)
    return create(
      'Frame',
      {
        Position = UDim2.fromOffset(0, 0),
        Size = UDim2.new(1, 0, 0, 1),
        BackgroundColor3 = Color3.new(1, 1, 1),
        BackgroundTransparency = 1,
        BorderSizePixel = 0,
        ZIndex = 0,
        Parent = parent,
      }
    )
  end
  local CUSTOM_ICON_SCALE = 1.35
  -- setIcon(imageLabel, icon, keepTint): Applies an icon (Lucide / asset) to an ImageLabel.
  local function setIcon(imageLabel, icon, keepTint)
    -- Asset IDs are synchronous. Queue named icons behind one optional request.
    iconQueue[imageLabel] = nil
    if lucideIcons == nil and type(icon) == 'string' and not toAssetUrl(icon) then
      iconQueue[imageLabel] = function() setIcon(imageLabel, icon, keepTint) end
      if not loadingIcons and not Util.iconsScheduled then
        Util.iconsScheduled = true
        task.defer(loadLucideIcons)
      end
      return
    end
    local image, rectOffset, rectSize, isCustom, isLogo = resolveIcon(icon)
    if not image then
      return
    end
    imageLabel.Image = image
    imageLabel.ImageRectOffset = rectOffset or Vector2.zero
    imageLabel.ImageRectSize = rectSize or Vector2.zero
    if icon == Assets.Logo then
      isLogo = true
    end
    local flag = isCustom and not isLogo
    imageLabel:SetAttribute('CustomIcon', flag or nil)
    if flag then
      tween(imageLabel, { ImageColor3 = Color3.new(1, 1, 1) }, 0)
    end
    local number = isCustom
        and not keepTint
        and icon ~= Assets.Logo
        and (typeof(icon) == 'table' and tonumber(icon.Scale) or CUSTOM_ICON_SCALE)
      or 1
    local customIconScale = imageLabel:FindFirstChild('CustomIconScale')
    if number ~= 1 then
      customIconScale = customIconScale
        or create('UIScale', { Name = 'CustomIconScale', Parent = imageLabel })
      customIconScale.Scale = number
    elseif customIconScale then
      customIconScale:Destroy()
    end
  end
  -- setIconColor(imageLabel, color, filled, duration): Colors an icon, with optional animation.
  local function setIconColor(imageLabel, color, filled, duration)
    if imageLabel:GetAttribute('CustomIcon') then
      tween(imageLabel, { ImageTransparency = filled and 0 or 0.4 }, duration)
    else
      tween(imageLabel, { ImageColor3 = color }, duration)
    end
  end

  ------------------------------------------------------------------------------
  -- INPUT HELPERS
  ------------------------------------------------------------------------------
  -- getGuiParent(): Picks the safest parent for the ScreenGui (gethui / CoreGui / PlayerGui).
  local function getGuiParent()
    local guiParent
    pcall(function()
      if typeof(gethui) == 'function' then
        guiParent = gethui()
      end
    end)
    if typeof(guiParent) == 'Instance' then
      return guiParent
    end
    local ok, parent = pcall(function()
      local core = game:GetService('CoreGui')
      local probe = Instance.new('Folder')
      probe.Parent = core
      probe:Destroy()
      return core
    end)
    if ok and parent then return parent end
    local player = LocalPlayer or Players.LocalPlayer
    if not player then error('Darksoul UI needs a Roblox client with a local player', 2) end
    return assert(player:WaitForChild('PlayerGui', 10), 'Darksoul UI could not find PlayerGui')
  end
  local lastInsetTime, cachedInset = nil, Vector2.zero
  -- getMousePosition(): Mouse position with the GUI inset removed (cached per frame).
  local function getMousePosition()
    local result = time()
    if lastInsetTime ~= result then
      lastInsetTime = result
      cachedInset = GuiService:GetGuiInset()
    end
    return UserInputService:GetMouseLocation() - cachedInset
  end
  -- isPressInput(input): True for left click / touch begin.
  local function isPressInput(input)
    return input.UserInputType == Enum.UserInputType.MouseButton1
      or input.UserInputType == Enum.UserInputType.Touch
  end
  -- isTouchInput(): True when the last input was touch.
  local function isTouchInput()
    return UserInputService:GetLastInputType() == Enum.UserInputType.Touch
  end
  -- createTapGuard(button, getScroller): Distinguishes a tap from a scroll-drag on touch devices.
  local function createTapGuard(button, getScroller)
    local canvasPosition
    button.InputBegan:Connect(function(input)
      if isPressInput(input) then
        local scroller = getScroller()
        canvasPosition = scroller and scroller.CanvasPosition
      end
    end)
    return function()
      local scroller = getScroller()
      return not (
        canvasPosition
        and scroller
        and (scroller.CanvasPosition - canvasPosition).Magnitude > 4
      )
    end
  end
  -- isPointInside(point, gui): True when a screen point is inside a GuiObject.
  local function isPointInside(point, gui)
    local absolutePosition, absoluteSize = gui.AbsolutePosition, gui.AbsoluteSize
    return point.X >= absolutePosition.X
      and point.X <= absolutePosition.X + absoluteSize.X
      and point.Y >= absolutePosition.Y
      and point.Y <= absolutePosition.Y + absoluteSize.Y
  end
  -- isMoveInput(input): True for mouse-move / touch-move input.
  local function isMoveInput(input)
    return input.UserInputType == Enum.UserInputType.MouseMovement
      or input.UserInputType == Enum.UserInputType.Touch
  end
  -- createIcon(parent, icon, color, position): Creates an icon inside a holder frame.
  local function createIcon(parent, icon, color, position)
    local frame = create(
      'Frame',
      {
        AnchorPoint = Vector2.new(0, 0.5),
        Position = position,
        Size = UDim2.fromOffset(16, 16),
        BackgroundTransparency = 1,
        Parent = parent,
      }
    )
    local image = create(
      'ImageLabel',
      {
        Size = UDim2.fromScale(1, 1),
        BackgroundTransparency = 1,
        ImageColor3 = color,
        ScaleType = Enum.ScaleType.Fit,
        Parent = frame,
      }
    )
    setIcon(image, icon)
    return frame, image
  end
  -- createChevron(parent, anchorX, offsetX): Creates a rotating chevron arrow.
  local function createChevron(parent, anchorX, offsetX)
    local frame = create(
      'Frame',
      {
        AnchorPoint = Vector2.new(anchorX, 0.5),
        Position = UDim2.new(anchorX, offsetX, 0.5, 0),
        Size = UDim2.fromOffset(18, 18),
        BackgroundTransparency = 1,
        Parent = parent,
      }
    )
    local state = {}
    local image = create(
      'ImageLabel',
      {
        AnchorPoint = Vector2.new(0.5, 0.5),
        Position = UDim2.fromScale(0.5, 0.5),
        Size = UDim2.fromOffset(16, 16),
        BackgroundTransparency = 1,
        ImageColor3 = Theme.Muted,
        ScaleType = Enum.ScaleType.Fit,
        Parent = frame,
      }
    )
    setIcon(image, 'chevron-down')
    if image.Image ~= '' then
      function state:Set(value)
        tween(
          image,
          { Rotation = value and 180 or 0, ImageColor3 = value and Theme.Accent or Theme.Muted },
          0.3,
          Enum.EasingStyle.Quint
        )
      end
      return state
    end
    Util.dispose(image)
    local function createArrow(rotation, transparency)
      return createLabel({
        AnchorPoint = Vector2.new(0.5, 0.5),
        Position = UDim2.fromScale(0.5, 0.5),
        Size = UDim2.fromOffset(18, 18),
        Text = '\226\128\186',
        TextSize = 22,
        TextXAlignment = Enum.TextXAlignment.Center,
        TextColor3 = Theme.Muted,
        TextTransparency = transparency,
        Rotation = rotation,
        Parent = frame,
      })
    end
    local result = createArrow(90, 0)
    local result2 = createArrow(270, 1)
    function state:Set(value)
      tween(result, { TextTransparency = value and 1 or 0 }, 0.2)
      tween(
        result2,
        { TextTransparency = value and 0 or 1, TextColor3 = value and Theme.Accent or Theme.Muted },
        0.2
      )
    end
    return state
  end

  ------------------------------------------------------------------------------
  -- CLICK EFFECTS & HOVER
  ------------------------------------------------------------------------------
  local ripplePool = {}
  -- playRipple(target): Plays a click ripple effect on a button.
  local function playRipple(target)
    local mouse = getMousePosition()
    local size = math.max(target.AbsoluteSize.X, target.AbsoluteSize.Y) * 2.2
    local removed = table.remove(ripplePool)
    if removed and not pcall(function()
      removed.Parent = nil
    end) then
      removed = nil
    end
    if not removed then
      removed = create(
        'Frame',
        { AnchorPoint = Vector2.new(0.5, 0.5), BackgroundColor3 = Theme.Accent, BorderSizePixel = 0 }
      )
      addCorner(removed, UDim.new(1, 0))
    end
    removed.Position =
      UDim2.fromOffset(mouse.X - target.AbsolutePosition.X, mouse.Y - target.AbsolutePosition.Y)
    removed.Size = UDim2.fromOffset(0, 0)
    removed.BackgroundColor3 = Theme.Accent
    removed.BackgroundTransparency = 0.82
    removed.ZIndex = target.ZIndex + 1
    removed.Parent = target
    tween(removed, { Size = UDim2.fromOffset(size, size), BackgroundTransparency = 1 }, 0.55)
    task.delay(0.55, function()
      if #Library.Windows == 0 then
        Util.dispose(removed)
        return
      end
      if removed.Parent ~= target or not target.Parent then
        Util.dispose(removed)
        return
      end
      removed.Parent = nil
      if #ripplePool < 4 then
        table.insert(ripplePool, removed)
      else
        Util.dispose(removed)
      end
    end)
  end
  -- flashStroke(stroke): Briefly flashes a stroke with the accent color.
  local function flashStroke(stroke)
    if not stroke or stroke:GetAttribute('Hidden') then
      return
    end
    tween(stroke, { Color = Theme.Accent, Transparency = 0.2 }, 0.08)
    task.delay(0.12, function()
      tween(stroke, { Color = Theme.Stroke, Transparency = 0 }, 0.35)
    end)
  end
  -- bindHoverStroke(hit, stroke): Highlights a stroke while the pointer hovers a hit area.
  local function bindHoverStroke(hit, stroke)
    hit.MouseEnter:Connect(function()
      tween(stroke, { Color = Theme.StrokeHover }, 0.12)
    end)
    hit.MouseLeave:Connect(function()
      tween(stroke, { Color = Theme.Stroke }, 0.25)
    end)
  end

  ------------------------------------------------------------------------------
  -- MISC UTILITIES
  ------------------------------------------------------------------------------
  local keyNames = {
    [Enum.KeyCode.LeftControl] = 'LCtrl',
    [Enum.KeyCode.RightControl] = 'RCtrl',
    [Enum.KeyCode.LeftShift] = 'LShift',
    [Enum.KeyCode.RightShift] = 'RShift',
    [Enum.KeyCode.LeftAlt] = 'LAlt',
    [Enum.KeyCode.RightAlt] = 'RAlt',
    [Enum.KeyCode.Return] = 'Enter',
    [Enum.KeyCode.Escape] = 'Esc',
    [Enum.KeyCode.Backspace] = 'Backspace',
  }
  -- keyName(keyCode): Readable name for a KeyCode.
  local function keyName(keyCode)
    if keyCode == nil then
      return 'None'
    end
    return keyNames[keyCode] or keyCode.Name
  end
  -- safeCall(callback, ...): Calls a callback in pcall and warns on errors.
  local function safeCall(callback, ...)
    if type(callback) ~= 'function' then
      return
    end
    local ok, result = pcall(callback, ...)
    if not ok then
      warn('[Darksoul UI] callback error: ' .. tostring(result))
    end
  end
  -- These functions already run on worker tasks. Avoid an unbounded polling loop.
  local function safeCallSync(fn)
    return pcall(fn)
  end
  -- numberFormatter(min, max, step): Rounds / formats a number for a given min, max and step.
  local function numberFormatter(min, max, step)
    local function precision(value)
      local mantissa, power = tostring(value):lower():match('^([^e]+)e([+-]?%d+)$')
      local fraction = (mantissa or tostring(value)):match('%.(%d+)') or ''
      return math.clamp(#fraction - (tonumber(power) or 0), 0, 12)
    end
    local decimals = math.max(precision(step), precision(min), precision(max))
    local text2 = '%.' .. decimals .. 'f'
    return {
      snap = function(number)
        number = Util.finite(number, min)
        if number <= min then return min end
        if number >= max then return max end
        local rounded = min + math.floor((number - min) / step + 0.5) * step
        return math.clamp(tonumber(string.format(text2, rounded)) or min, min, max)
      end,
      format = function(number)
        return string.format(text2, number)
      end,
    }
  end

  ------------------------------------------------------------------------------
  -- CARD / CONTROL SCAFFOLDING
  ------------------------------------------------------------------------------
  -- getMetrics(container): Returns layout metrics (card or compact row) for a container.
  local function getMetrics(container)
    return container._metrics or LayoutMetrics.Card
  end
  local function getCompactDropdownWidth(card, window)
    local size = card.AbsoluteSize.X / window.Scale.Scale
    return math.clamp(math.floor(size * 0.48), 90, 220)
  end
  -- createCard(container, className, height, options): Creates the base card for a control. Returns card, stroke.
  local function createCard(container, className, height, options)
    local compact = getMetrics(container).Compact
    local props = {
      Size = UDim2.new(1, 0, 0, height),
      BackgroundColor3 = Theme.Surface2,
      BackgroundTransparency = compact and 1 or 0,
      BorderSizePixel = 0,
      LayoutOrder = container:_nextOrder(),
      Parent = container.List,
    }
    if className == 'TextButton' then
      props.AutoButtonColor = false
      props.Text = ''
    end
    local instance = create(className, props)
    instance:SetAttribute('NoDrag', true)
    addCorner(instance)
    local stroke = addStroke(instance, Theme.Stroke, compact and 1 or 0)
    if compact then
      stroke:SetAttribute('Hidden', true)
    end
    return instance, stroke
  end
  -- createCardLabels(card, title, desc, rightInset, metrics): Creates title / description labels on a card.
  local function createCardLabels(card, title, desc, rightInset, metrics)
    metrics = metrics or LayoutMetrics.Card
    local label, label2
    if desc then
      local amount = math.floor((metrics.DescHeight - (metrics.DescGap + metrics.DescLine)) / 2)
      label = createLabel({
        Position = UDim2.fromOffset(14, amount),
        Size = UDim2.new(1, -(14 + rightInset), 0, metrics.TitleHeight),
        Text = title,
        TextSize = metrics.TextSize,
        Parent = card,
      })
      label2 = createLabel({
        Position = UDim2.fromOffset(14, amount + metrics.DescGap),
        Size = UDim2.new(1, -(14 + rightInset), 0, metrics.DescLine),
        Text = desc,
        TextSize = metrics.DescSize,
        FontFace = Fonts.Regular,
        TextColor3 = Theme.Muted,
        Parent = card,
      })
    else
      label = createLabel({
        Position = UDim2.fromOffset(14, 0),
        Size = UDim2.new(1, -(14 + rightInset), 1, 0),
        Text = title,
        TextSize = metrics.TextSize,
        Parent = card,
      })
    end
    return label, label2
  end
  -- beginControl(container, options, aliases, className, rightInset, typeName): Common start of every control: normalizes options, builds the card and labels.
  local function beginControl(container, options, aliases, className, rightInset, typeName)
    options = normalizeOptions(options, aliases)
    local metrics = getMetrics(container)
    local descHeight = options.Desc and metrics.DescHeight or metrics.Height
    local card, cardStroke = createCard(container, className or 'Frame', descHeight, options)
    bindHoverStroke(card, cardStroke)
    local titleLabel, descLabel
    if rightInset then
      titleLabel, descLabel =
        createCardLabels(card, options.Name or typeName, options.Desc, rightInset, metrics)
    end
    return options, card, cardStroke, descHeight, titleLabel, descLabel
  end
  -- fitCardLabels(titleLabel, descLabel, rightInset): Resizes title / description labels to fit beside right-side widgets.
  local function fitCardLabels(titleLabel, descLabel, rightInset)
    if titleLabel then
      titleLabel.Size =
        UDim2.new(1, -(14 + rightInset), titleLabel.Size.Y.Scale, titleLabel.Size.Y.Offset)
    end
    if descLabel then
      descLabel.Size = UDim2.new(1, -(14 + rightInset), 0, descLabel.Size.Y.Offset)
    end
  end

  ------------------------------------------------------------------------------
  -- CONTAINER (all controls live here)
  ------------------------------------------------------------------------------
  local Container: DynamicState = {}
  Container.__index = Container
  -- Container:_nextOrder(): (internal) Next order.
  function Container:_nextOrder()
    self._order = self._order + 1
    return self._order
  end

  ------------------------------------------------------------------------------
  -- BASIC CONTROLS
  ------------------------------------------------------------------------------
  -- Container:Section(options): Section header. Options: Name.
  function Container:Section(options)
    local flag = not (type(options) == 'table' and options.Visible == false)
    if type(options) == 'table' then
      options = options.Name or options.Title or ''
    end
    local inset = getMetrics(self).Compact and 14 or 2
    local frame = create(
      'Frame',
      {
        Size = UDim2.new(1, 0, 0, 28),
        BackgroundTransparency = 1,
        LayoutOrder = self:_nextOrder(),
        Parent = self.List,
      }
    )
    local label = createLabel({
      Position = UDim2.fromOffset(inset, 8),
      Size = UDim2.new(0, 0, 0, 16),
      AutomaticSize = Enum.AutomaticSize.X,
      Text = string.upper(options),
      TextSize = 12,
      TextColor3 = Theme.Muted,
      TextTruncate = Enum.TextTruncate.None,
      Parent = frame,
    })
    local lineInset = inset == 2 and 0 or inset
    local frame2 = create(
      'Frame',
      {
        AnchorPoint = Vector2.new(1, 0.5),
        Position = UDim2.new(1, -lineInset, 0, 16),
        Size = UDim2.new(1, -12, 0, 1),
        BackgroundColor3 = Theme.Stroke,
        BorderSizePixel = 0,
        Parent = frame,
      }
    )
    local function onSignal()
      frame2.Size = UDim2.new(
        1,
        -(label.AbsoluteSize.X / self.Window.Scale.Scale + inset + 12 + lineInset),
        0,
        1
      )
    end
    label:GetPropertyChangedSignal('AbsoluteSize'):Connect(onSignal)
    task.defer(onSignal)
    return registerControl(self, { Visible = flag }, {
      Set = function(_self, text)
        label.Text = string.upper(text)
      end,
    }, frame, 'Section')
  end
  -- Container:Divider(options): Thin divider line.
  function Container:Divider(options)
    local text = type(options) == 'table' and (options.Text or options.Name)
      or type(options) == 'string' and options
      or nil
    if text then
      local inset = getMetrics(self).Compact and 14 or 2
      local frame = create(
        'Frame',
        {
          Size = UDim2.new(1, 0, 0, 18),
          BackgroundTransparency = 1,
          LayoutOrder = self:_nextOrder(),
          Parent = self.List,
        }
      )
      local label = createLabel({
        AnchorPoint = Vector2.new(0.5, 0.5),
        Position = UDim2.fromScale(0.5, 0.5),
        Size = UDim2.new(0, 0, 0, 14),
        AutomaticSize = Enum.AutomaticSize.X,
        Text = text,
        TextSize = 11,
        FontFace = Fonts.Regular,
        TextColor3 = Theme.Muted,
        TextTruncate = Enum.TextTruncate.None,
        Parent = frame,
      })
      addPadding(label, 8, 8)
      local list = {}
      for index, item in ipairs({ 0, 1 }) do
        list[index] = create(
          'Frame',
          {
            AnchorPoint = Vector2.new(item, 0.5),
            Position = UDim2.new(item, item == 0 and inset or -inset, 0.5, 0),
            Size = UDim2.new(0.5, -inset, 0, 1),
            BackgroundColor3 = Theme.Stroke,
            BorderSizePixel = 0,
            Parent = frame,
          }
        )
      end
      local function onSignal()
        local size = label.AbsoluteSize.X / self.Window.Scale.Scale / 2
        for index, item in ipairs(list) do
          item.Size = UDim2.new(0.5, -(inset + size), 0, 1)
        end
      end
      label:GetPropertyChangedSignal('AbsoluteSize'):Connect(onSignal)
      task.defer(onSignal)
      return registerControl(
        self,
        { Visible = not (type(options) == 'table' and options.Visible == false) },
        {
          Set = function(_self, value)
            label.Text = tostring(value)
          end,
        },
        frame,
        'Divider'
      )
    end
    local frame = create(
      'Frame',
      {
        Size = UDim2.new(1, 0, 0, 1),
        BackgroundColor3 = Theme.Stroke,
        BorderSizePixel = 0,
        LayoutOrder = self:_nextOrder(),
        Parent = self.List,
      }
    )
    if getMetrics(self).Compact then
      frame.BackgroundTransparency = 1
      frame.Size = UDim2.new(1, 0, 0, 9)
      create(
        'Frame',
        {
          Position = UDim2.fromOffset(14, 4),
          Size = UDim2.new(1, -28, 0, 1),
          BackgroundColor3 = Theme.Stroke,
          BorderSizePixel = 0,
          Parent = frame,
        }
      )
    end
    return registerControl(
      self,
      { Visible = not (type(options) == 'table' and options.Visible == false) },
      {},
      frame,
      'Divider'
    )
  end
  -- Container:Label(options): Text label. Returns an object with :Set(text).
  function Container:Label(options)
    options = normalizeOptions(options, { Name = 'Text', Title = 'Text' })
    local label = createLabel({
      Size = UDim2.new(1, 0, 0, 18),
      Text = Library._rich(options.Text or ''),
      TextSize = 13,
      FontFace = Fonts.Regular,
      TextColor3 = Library._color(options.Color) or Theme.Muted,
      RichText = true,
      LayoutOrder = self:_nextOrder(),
      Parent = self.List,
    })
    if getMetrics(self).Compact then
      label.TextSize = 12
      addPadding(label, 14, 14)
    else
      addPadding(label, 2)
    end
    local label2 = {
      Set = function(_self, text)
        label.Text = Library._rich(text)
      end,
      Get = function()
        return label.Text
      end,
      SetColor = function(_self, color)
        tween(label, { TextColor3 = Library._color(color) or Theme.Muted }, 0.25)
      end,
    }
    if type(options.Update) == 'function' then
      local amount = math.max(tonumber(options.UpdateRate) or 1, 0.05)
      local flag = true
      label2._listeners = label2._listeners or {}
      table.insert(label2._listeners, function()
        flag = false
        Util.cancel(label2, '_poll')
      end)
      label2._poll = task.defer(function()
        while flag and label.Parent do
          if not self.Window:_allow(self, true, options.Locked) then
            task.wait(1)
            continue
          end
          local ok, text = safeCallSync(options.Update)
          if not flag or not label.Parent then break end
          if ok and text ~= nil then
            label.Text = Library._rich(text)
          elseif not ok then
            warn('[Darksoul UI] label update error: ' .. tostring(text))
          end
          task.wait(amount)
        end
      end)
      function label2:SetUpdateRate(value)
        amount = math.max(tonumber(value) or amount, 0.05)
      end
    end
    return registerControl(self, options, label2, label, 'Label')
  end
  -- Container:Paragraph(options): Title + wrapped body text.
  function Container:Paragraph(options)
    options = normalizeOptions(options, { Title = 'Name' })
    local card = createCard(self, 'Frame', 0, options)
    card.AutomaticSize = Enum.AutomaticSize.Y
    if getMetrics(self).Compact then
      addPadding(card, 14, 14, 6, 8)
    else
      addPadding(card, 14, 14, 11, 12)
    end
    create(
      'UIListLayout',
      { SortOrder = Enum.SortOrder.LayoutOrder, Padding = UDim.new(0, 4), Parent = card }
    )
    createLabel({ Size = UDim2.new(1, 0, 0, 14), Text = options.Name or '', LayoutOrder = 1, Parent = card })
    local label = createLabel({
      Size = UDim2.new(1, 0, 0, 0),
      AutomaticSize = Enum.AutomaticSize.Y,
      Text = Library._rich(options.Content or ''),
      TextSize = 13,
      FontFace = Fonts.Regular,
      TextColor3 = Theme.Muted,
      TextWrapped = true,
      TextTruncate = Enum.TextTruncate.None,
      TextYAlignment = Enum.TextYAlignment.Top,
      RichText = true,
      LayoutOrder = 2,
      Parent = card,
    })
    return registerControl(self, options, {
      Set = function(_self, text)
        label.Text = Library._rich(text)
      end,
    }, card, 'Paragraph')
  end
  -- createCompactButton(container, options): Button variant used in compact (row) containers.
  do
    local function createCompactButton(container, options)
      local flag = options.Style == 'Primary'
      local baseHeight = isTouchDevice and 34 or 28
      local cardHeight = baseHeight + 6 + (options.Desc and 16 or 0)
      local card = createCard(container, 'TextButton', cardHeight, options)
      local frame = create(
        'Frame',
        {
          Position = UDim2.fromOffset(14, 3),
          Size = UDim2.new(1, -28, 0, baseHeight),
          BackgroundColor3 = flag and Theme.Accent or Theme.Surface3,
          BackgroundTransparency = flag and 0.12 or 0.45,
          BorderSizePixel = 0,
          ClipsDescendants = true,
          Parent = card,
        }
      )
      addCorner(frame, UDim.new(0, 6))
      local stroke = addStroke(frame, flag and Theme.Accent or Theme.Stroke, flag and 0.4 or 0)
      local frame2 = create(
        'Frame',
        {
          AnchorPoint = Vector2.new(0.5, 0.5),
          Position = UDim2.fromScale(0.5, 0.5),
          Size = UDim2.new(0, 0, 1, 0),
          AutomaticSize = Enum.AutomaticSize.X,
          BackgroundTransparency = 1,
          Parent = frame,
        }
      )
      create(
        'UIListLayout',
        {
          FillDirection = Enum.FillDirection.Horizontal,
          VerticalAlignment = Enum.VerticalAlignment.Center,
          SortOrder = Enum.SortOrder.LayoutOrder,
          Padding = UDim.new(0, 6),
          Parent = frame2,
        }
      )
      local accentDark = flag and Theme.AccentDark or Theme.Text
      if options.Icon then
        local image = create(
          'ImageLabel',
          {
            Size = UDim2.fromOffset(14, 14),
            BackgroundTransparency = 1,
            ImageColor3 = flag and Theme.AccentDark or Theme.Accent,
            ScaleType = Enum.ScaleType.Fit,
            LayoutOrder = 1,
            Parent = frame2,
          }
        )
        setIcon(image, options.Icon)
      end
      local label = createLabel({
        Size = UDim2.new(0, 0, 1, 0),
        AutomaticSize = Enum.AutomaticSize.X,
        Text = options.Name or 'Button',
        TextSize = 13,
        TextColor3 = accentDark,
        TextTruncate = Enum.TextTruncate.None,
        LayoutOrder = 2,
        Parent = frame2,
      })
      if options.Desc then
        createLabel({
          Position = UDim2.fromOffset(14, baseHeight + 6),
          Size = UDim2.new(1, -28, 0, 14),
          Text = options.Desc,
          TextSize = 12,
          FontFace = Fonts.Regular,
          TextColor3 = Theme.Muted,
          Parent = card,
        })
      end
      local idleTransparency = flag and 0.12 or 0.45
      card.MouseEnter:Connect(function()
        tween(frame, { BackgroundTransparency = flag and 0 or 0.2 }, 0.12)
        tween(stroke, flag and { Transparency = 0 } or { Color = Theme.StrokeHover }, 0.12)
      end)
      card.MouseLeave:Connect(function()
        tween(frame, { BackgroundTransparency = idleTransparency }, 0.25)
        tween(stroke, flag and { Transparency = 0.4 } or { Color = Theme.Stroke }, 0.25)
      end)
      card.MouseButton1Click:Connect(function()
        playRipple(frame)
        safeCall(options.Callback)
      end)
      return registerControl(container, options, {
        SetText = function(_self, text)
          label.Text = text
        end,
      }, card, 'Button')
    end
    -- Container:Button(options): Button. Options: Name, Desc, Icon, Style ("Primary"), Callback().
    function Container:Button(options)
      options = normalizeOptions(options, { Title = 'Name', Description = 'Desc' })
      if getMetrics(self).Compact then
        return createCompactButton(self, options)
      end
      local flag = options.Style == 'Primary'
      local CARD_HEIGHT2 = options.Desc and CARD_DESC_HEIGHT or CARD_HEIGHT
      local card, cardStroke = createCard(self, 'TextButton', CARD_HEIGHT2, options)
      card.ClipsDescendants = true
      if flag then
        tween(card, { BackgroundColor3 = Theme.Accent, BackgroundTransparency = 0.12 }, 0)
        tween(cardStroke, { Color = Theme.Accent }, 0)
        cardStroke.Transparency = 0.4
        card.MouseEnter:Connect(function()
          tween(card, { BackgroundTransparency = 0 }, 0.12)
          tween(cardStroke, { Transparency = 0 }, 0.12)
        end)
        card.MouseLeave:Connect(function()
          tween(card, { BackgroundTransparency = 0.12 }, 0.25)
          tween(cardStroke, { Transparency = 0.4 }, 0.25)
        end)
      else
        bindHoverStroke(card, cardStroke)
      end
      local accentDark = flag and Theme.AccentDark or Theme.Text
      local textOffset = 0
      if options.Icon then
        createIcon(
          card,
          options.Icon,
          flag and Theme.AccentDark or Theme.Accent,
          UDim2.new(0, 14, 0.5, 0)
        )
        textOffset = 26
      end
      local cardLabels = createCardLabels(card, options.Name or 'Button', options.Desc, 30)
      if textOffset > 0 then
        for index, child in ipairs(card:GetChildren()) do
          if child:IsA('TextLabel') then
            child.Position = child.Position + UDim2.fromOffset(textOffset, 0)
            child.Size = child.Size - UDim2.fromOffset(textOffset, 0)
          end
        end
      end
      if flag then
        for index, child in ipairs(card:GetChildren()) do
          if child:IsA('TextLabel') then
            tween(child, { TextColor3 = accentDark }, 0)
          end
        end
      end
      createIcon(
        card,
        CHEVRON_ICON,
        flag and Theme.AccentDark or Theme.Muted,
        UDim2.new(1, -30, 0.5, 0)
      )
      card.MouseButton1Click:Connect(function()
        playRipple(card)
        safeCall(options.Callback)
      end)
      return registerControl(self, options, {
        SetText = function(_self, text)
          cardLabels.Text = text
        end,
      }, card, 'Button')
    end
    -- Container:Toggle(options): On / off switch. Options: Name, Desc, Default, Flag, Callback(value). Returns :Set / :Get.
  end
  function Container:Toggle(options)
    local card, cardStroke
    options, card, cardStroke = beginControl(
      self,
      options,
      { Title = 'Name', Description = 'Desc', CurrentValue = 'Default', Value = 'Default' },
      'TextButton',
      56,
      'Toggle'
    )
    local frame = create(
      'Frame',
      {
        AnchorPoint = Vector2.new(1, 0.5),
        Position = UDim2.new(1, -14, 0.5, 0),
        Size = isTouchDevice and UDim2.fromOffset(44, 24) or UDim2.fromOffset(36, 20),
        BackgroundColor3 = Theme.Surface3,
        BorderSizePixel = 0,
        Parent = card,
      }
    )
    addCorner(frame, UDim.new(1, 0))
    addStroke(frame, Theme.Stroke)
    local frame2 = create(
      'Frame',
      {
        AnchorPoint = Vector2.new(0, 0.5),
        Position = UDim2.new(0, 3, 0.5, 0),
        Size = isTouchDevice and UDim2.fromOffset(18, 18) or UDim2.fromOffset(14, 14),
        BackgroundColor3 = Theme.Muted,
        BorderSizePixel = 0,
        Parent = frame,
      }
    )
    addCorner(frame2, UDim.new(1, 0))
    local image = create(
      'ImageLabel',
      {
        AnchorPoint = Vector2.new(0.5, 0.5),
        Position = UDim2.fromScale(0.5, 0.5),
        Size = UDim2.new(1, 24, 1, 24),
        BackgroundTransparency = 1,
        Image = Assets.Glow,
        ImageColor3 = Theme.Accent,
        ImageTransparency = 1,
        ZIndex = 0,
        Parent = frame,
      }
    )
    local toggle = { Value = options.Default == true and self.Window:_allow(self, true, options.Locked) }
    local function animate(animated)
      local isOn = toggle.Value
      local duration = animated and 0.25 or 0
      tween(frame, { BackgroundColor3 = isOn and Theme.Accent or Theme.Surface3 }, duration)
      tween(image, { ImageTransparency = isOn and 0.75 or 1 }, duration)
      local knobSize = isTouchDevice and 18 or 14
      tween(
        frame2,
        {
          Position = isOn and UDim2.new(0, (isTouchDevice and 44 or 36) - 3 - knobSize, 0.5, 0)
            or UDim2.new(0, 3, 0.5, 0),
          BackgroundColor3 = isOn and Theme.AccentDark or Theme.Muted,
        },
        duration,
        Enum.EasingStyle.Back
      )
      if animated then
        tween(frame2, { Size = UDim2.fromOffset(knobSize + 4, knobSize - 2) }, 0.08)
        task.delay(0.08, function()
          tween(frame2, { Size = UDim2.fromOffset(knobSize, knobSize) }, 0.2, Enum.EasingStyle.Back)
        end)
      end
    end
    local flag = false
    function toggle:Set(value, silent)
      value = value == true
      if value == toggle.Value then
        return
      end
      toggle.Value = value
      if self._ownerWindow then self._ownerWindow._activeNamesDirty = true end
      animate(true)
      if not flag then
        flashStroke(cardStroke)
      end
      if not silent then
        safeCall(options.Callback, value)
      end
    end
    function toggle:Get()
      return toggle.Value
    end
    animate(false)
    card.MouseButton1Click:Connect(function()
      if not self.Window:_allow(toggle) then return end
      flag = true
      toggle:Set(not toggle.Value)
      flag = false
    end)
    local control = registerControl(self, options, toggle, card, 'Toggle')
    if toggle.Value then
      safeCall(options.Callback, true)
    end
    return control
  end
  -- Container:Slider(options): Numeric slider. Options: Name, Min, Max, Default, Step, Suffix, Callback(value), OnRelease(value).
  function Container:Slider(options)
    options = normalizeOptions(
      options,
      { Title = 'Name', Description = 'Desc', CurrentValue = 'Default', Value = 'Default', Increment = 'Step' }
    )
    local min, max, step = Util.bounds(options)
    local suffix = options.Suffix or ''
    local formatter = numberFormatter(min, max, step)
    local metrics = getMetrics(self)
    local compact = metrics.Compact
    local slider = metrics.Slider
    local card, cardStroke = createCard(self, 'Frame', slider, options)
    bindHoverStroke(card, cardStroke)
    createLabel({
      Position = UDim2.fromOffset(14, compact and 5 or 12),
      Size = UDim2.new(1, -120, 0, 18),
      Text = options.Name or 'Slider',
      TextSize = metrics.TextSize,
      Parent = card,
    })
    local frame = create(
      'Frame',
      {
        AnchorPoint = Vector2.new(1, 0),
        Position = UDim2.new(1, compact and -14 or -10, 0, compact and 2 or 9),
        Size = UDim2.fromOffset(40, 24),
        BackgroundColor3 = Theme.Surface,
        BorderSizePixel = 0,
        ClipsDescendants = true,
        Parent = card,
      }
    )
    addCorner(frame, UDim.new(0, 6))
    local stroke = addStroke(frame)
    local label = createLabel({
      Size = UDim2.new(1, 0, 1, 0),
      TextSize = 13,
      TextColor3 = Theme.Accent,
      TextXAlignment = Enum.TextXAlignment.Center,
      TextTruncate = Enum.TextTruncate.None,
      Parent = frame,
    })
    local textBox = create(
      'TextBox',
      {
        Position = UDim2.fromOffset(9, 0),
        Size = UDim2.new(0, 0, 1, 0),
        AutomaticSize = Enum.AutomaticSize.X,
        BackgroundTransparency = 1,
        Text = '',
        TextColor3 = Theme.Text,
        TextSize = 13,
        FontFace = Fonts.Medium,
        TextXAlignment = Enum.TextXAlignment.Left,
        ClearTextOnFocus = false,
        Visible = false,
        Parent = frame,
      }
    )
    create('UISizeConstraint', { MinSize = Vector2.new(14, 0), Parent = textBox })
    local label2 = createLabel({
      Size = UDim2.new(0, 0, 1, 0),
      AutomaticSize = Enum.AutomaticSize.X,
      Text = suffix,
      TextSize = 13,
      TextColor3 = Theme.Accent,
      TextTruncate = Enum.TextTruncate.None,
      Visible = false,
      Parent = frame,
    })
    local button = create(
      'TextButton',
      {
        Size = UDim2.fromScale(1, 1),
        BackgroundTransparency = 1,
        Text = '',
        AutoButtonColor = false,
        ZIndex = 2,
        Parent = frame,
      }
    )
    local flag = false
    local function task2(arg)
      local size
      if flag then
        size = 9 + textBox.AbsoluteSize.X / self.Window.Scale.Scale + label2.TextBounds.X + 9
        label2.Position = UDim2.fromOffset(9 + textBox.AbsoluteSize.X / self.Window.Scale.Scale, 0)
      else
        size = label.TextBounds.X + 18
      end
      size = math.max(size, 36)
      if arg then
        frame.Size = UDim2.fromOffset(size, 24)
      else
        tween(frame, { Size = UDim2.fromOffset(size, 24) }, 0.2)
      end
    end
    label:GetPropertyChangedSignal('TextBounds'):Connect(function()
      if not flag then
        task2(false)
      end
    end)
    textBox:GetPropertyChangedSignal('AbsoluteSize'):Connect(function()
      if flag then
        task2(false)
      end
    end)
    local frame2 = create(
      'Frame',
      {
        Position = UDim2.new(0, 14, 0, slider - (compact and 13 or 18)),
        Size = UDim2.new(1, -28, 0, 5),
        BackgroundColor3 = Theme.Surface3,
        BorderSizePixel = 0,
        Parent = card,
      }
    )
    addCorner(frame2, UDim.new(1, 0))
    local frame3 = create(
      'Frame',
      { Size = UDim2.new(0, 0, 1, 0), BackgroundColor3 = Theme.Accent, BorderSizePixel = 0, Parent = frame2 }
    )
    addCorner(frame3, UDim.new(1, 0))
    local image = create(
      'ImageLabel',
      {
        AnchorPoint = Vector2.new(0.5, 0.5),
        Position = UDim2.new(0, 0, 0.5, 0),
        Size = UDim2.fromOffset(28, 28),
        BackgroundTransparency = 1,
        Image = Assets.Glow,
        ImageColor3 = Theme.Accent,
        ImageTransparency = 0.85,
        ZIndex = 2,
        Parent = frame2,
      }
    )
    local frame4 = create(
      'Frame',
      {
        AnchorPoint = Vector2.new(0.5, 0.5),
        Position = UDim2.new(0, 0, 0.5, 0),
        Size = UDim2.fromOffset(12, 12),
        BackgroundColor3 = Theme.Accent,
        BorderSizePixel = 0,
        ZIndex = 3,
        Parent = frame2,
      }
    )
    addCorner(frame4, UDim.new(1, 0))
    local button2 = create(
      'TextButton',
      {
        Position = UDim2.new(
          0,
          8,
          0,
          slider - (compact and 13 or 18) - (isTouchDevice and 19 or 13)
        ),
        Size = UDim2.new(1, -16, 0, isTouchDevice and 40 or 28),
        BackgroundTransparency = 1,
        Text = '',
        AutoButtonColor = false,
        ZIndex = 4,
        Parent = card,
      }
    )
    local slider2: DynamicState = { Value = formatter.snap(options.Default) }
    local flag2 = false
    button.MouseEnter:Connect(function()
      tween(stroke, { Color = Theme.StrokeHover }, 0.12)
    end)
    button.MouseLeave:Connect(function()
      if not textBox:IsFocused() then
        tween(stroke, { Color = Theme.Stroke }, 0.2)
      end
    end)
    button.MouseButton1Click:Connect(function()
      flag = true
      textBox.Text = formatter.format(slider2.Value)
      label.Visible = false
      textBox.Visible = true
      label2.Visible = suffix ~= ''
      button.Visible = false
      tween(stroke, { Color = Theme.StrokeHover }, 0.12)
      textBox:CaptureFocus()
      task.defer(task2, false)
    end)
    textBox.FocusLost:Connect(function()
      local number = tonumber(textBox.Text)
      flag = false
      textBox.Visible = false
      label2.Visible = false
      label.Visible = true
      button.Visible = true
      tween(stroke, { Color = Theme.Stroke }, 0.2)
      if number then
        slider2:Set(number)
      end
      task2(false)
    end)
    button2.MouseEnter:Connect(function()
      if not flag2 then
        tween(image, { ImageTransparency = 0.78, Size = UDim2.fromOffset(34, 34) }, 0.15)
      end
    end)
    button2.MouseLeave:Connect(function()
      if not flag2 then
        tween(image, { ImageTransparency = 0.85, Size = UDim2.fromOffset(28, 28) }, 0.2)
      end
    end)
    local snap = formatter.snap
    local function getRatio()
      return (max - min) == 0 and 0 or (slider2.Value - min) / (max - min)
    end
    local function animate(ratio, duration, style)
      style = style or Enum.EasingStyle.Linear
      tween(frame3, { Size = UDim2.new(ratio, 0, 1, 0) }, duration, style)
      tween(frame4, { Position = UDim2.new(ratio, 0, 0.5, 0) }, duration, style)
      tween(image, { Position = UDim2.new(ratio, 0, 0.5, 0) }, duration, style)
    end
    local function updateText(duration, style)
      animate(getRatio(), duration, style)
      label.Text = formatter.format(slider2.Value) .. suffix
    end
    local function updateText2()
      updateText(0.16, Enum.EasingStyle.Quint)
    end
    local function animate2()
      tween(frame4, { Size = UDim2.fromOffset(14, 12) }, 0.08)
      tween(image, { Size = UDim2.fromOffset(32, 32), ImageTransparency = 0.78 }, 0.12)
      task.delay(0.1, function()
        tween(frame4, { Size = UDim2.fromOffset(12, 12) }, 0.25, Enum.EasingStyle.Quint)
        tween(image, { Size = UDim2.fromOffset(28, 28), ImageTransparency = 0.85 }, 0.25)
      end)
    end
    function slider2:Set(value, silent)
      value = snap(tonumber(value) or min)
      if value == slider2.Value then
        return
      end
      slider2.Value = value
      if flag2 then
        updateText(0)
      else
        updateText2()
        animate2()
        flashStroke(cardStroke)
      end
      if not silent then
        safeCall(options.Callback, value)
      end
    end
    function slider2:Get()
      return slider2.Value
    end
    local dragLeft, dragWidth
    local function setFromPointer(pointerX)
      local amount =
        math.clamp((pointerX - dragLeft) / dragWidth, 0, 1)
      slider2:Set(min + (max - min) * amount)
    end
    button2.InputBegan:Connect(function(input)
      if isPressInput(input) then
        if not self.Window:_allow(slider2) then return end
        flag2 = true
        dragLeft, dragWidth = frame2.AbsolutePosition.X, math.max(1, frame2.AbsoluteSize.X)
        slider2.Dragging = true
        tween(frame4, { Size = UDim2.fromOffset(16, 16) }, 0.15, Enum.EasingStyle.Back)
        tween(image, { Size = UDim2.fromOffset(44, 44), ImageTransparency = 0.7 }, 0.15)
        setFromPointer(getMousePosition().X)
      end
    end)
    self.Window:_listen('Changed', function(input)
      if flag2 and isMoveInput(input) then
        setFromPointer(getMousePosition().X)
      end
    end, slider2)
    self.Window:_listen('Ended', function(input)
      if flag2 and isPressInput(input) then
        flag2 = false
        slider2.Dragging = false
        tween(frame4, { Size = UDim2.fromOffset(12, 12) }, 0.2)
        tween(image, { Size = UDim2.fromOffset(28, 28), ImageTransparency = 0.85 }, 0.2)
        safeCall(options.OnRelease, slider2.Value)
      end
    end, slider2)
    slider2.Value = snap(slider2.Value)
    updateText(0)
    task.defer(task2, true)
    return registerControl(self, options, slider2, card, 'Slider')
  end
  -- Container:Dropdown(options): Select list. Options: Name, Options, Default, Multi, Searchable, MaxRows, Callback(value).
  function Container:Dropdown(options)
    options = normalizeOptions(
      options,
      {
        Title = 'Name',
        Description = 'Desc',
        CurrentOption = 'Default',
        Value = 'Default',
        MultipleOptions = 'Multi',
        Values = 'Options',
      }
    )
    if options.Multi and type(options.Default) ~= 'table' and options.Default ~= nil then
      options.Default = { options.Default }
    elseif not options.Multi and type(options.Default) == 'table' then
      options.Default = options.Default[1]
    end
    local flag = options.Multi == true
    local options2 = type(options.Options) == 'table' and options.Options or {}
    local card, cardStroke, cardHeight
    options, card, cardStroke, cardHeight = beginControl(self, options, {}, 'Frame')
    local metrics = getMetrics(self)
    local compact = metrics.Compact
    local chip = metrics.Chip
    local window = self.Window
    local rowHeight = isTouchDevice and 40 or 30
    local maxRows = math.clamp(math.floor(Util.finite(options.MaxRows, 6)), 1, 100)
    local flag2 = compact and options.Stacked == true
    local topInset = 2
    if flag2 then
      topInset = (options.Name or '') ~= '' and 20 or 2
      chip = isTouchDevice and 34 or 30
      cardHeight = topInset + chip + 4
      card.Size = UDim2.new(1, 0, 0, cardHeight)
    end
    local button = create(
      'TextButton',
      {
        Size = UDim2.new(1, 0, 0, cardHeight),
        BackgroundTransparency = 1,
        Text = '',
        AutoButtonColor = false,
        Parent = card,
      }
    )
    local titleLabel, descLabel
    if not flag2 then
      titleLabel, descLabel =
        createCardLabels(button, options.Name or 'Dropdown', options.Desc, 180, metrics)
    elseif topInset > 2 then
      titleLabel = createLabel({
        Position = UDim2.fromOffset(14, 1),
        Size = UDim2.new(1, -28, 0, 16),
        Text = options.Name,
        TextSize = metrics.TextSize,
        Parent = button,
      })
    end
    local frame = create(
      'Frame',
      {
        AnchorPoint = flag2 and Vector2.zero or Vector2.new(1, 0.5),
        Position = flag2 and UDim2.fromOffset(14, topInset)
          or UDim2.new(1, compact and -14 or -10, 0.5, 0),
        Size = UDim2.fromOffset(60, chip),
        BackgroundColor3 = Theme.Surface,
        BorderSizePixel = 0,
        ClipsDescendants = true,
        Parent = button,
      }
    )
    addCorner(frame, UDim.new(0, 6))
    local stroke = addStroke(frame)
    local label = createLabel({
      Position = UDim2.fromOffset(10, 0),
      Size = UDim2.new(1, -34, 1, 0),
      TextColor3 = Theme.Muted,
      TextSize = 13,
      TextTruncate = Enum.TextTruncate.AtEnd,
      ClipsDescendants = true,
      Parent = frame,
    })
    local chevron = createChevron(frame, 1, -6)
    local text = ''
    local function updateText()
      return text
    end
    local function task2(arg)
      if flag2 then
        frame.Size = UDim2.new(1, -28, 0, chip)
        return
      end
      local compactDropdownWidth
      if compact then
        compactDropdownWidth = getCompactDropdownWidth(card, window)
      else
        compactDropdownWidth = math.clamp(label.TextBounds.X + 10 + 34, 60, math.clamp(card.AbsoluteSize.X / window.Scale.Scale - 135, 60, 190))
      end
      fitCardLabels(titleLabel, descLabel, compactDropdownWidth + (compact and 24 or 20))
      if arg then
        frame.Size = UDim2.fromOffset(compactDropdownWidth, chip)
      else
        tween(frame, { Size = UDim2.fromOffset(compactDropdownWidth, chip) }, 0.2)
      end
    end
    label:GetPropertyChangedSignal('TextBounds'):Connect(function()
      if not compact then
        task2(false)
      end
    end)
    card:GetPropertyChangedSignal('AbsoluteSize'):Connect(function() task2(true) end)
    local frame2 = create(
      'Frame',
      {
        AnchorPoint = Vector2.new(1, 0),
        Size = UDim2.fromOffset(220, 0),
        BackgroundTransparency = 1,
        Visible = false,
        ZIndex = 45,
        Parent = window.Body,
      }
    )
    frame2:SetAttribute('NoDrag', true)
    local image = create(
      'ImageLabel',
      {
        Position = UDim2.fromOffset(-18, -12),
        Size = UDim2.new(1, 36, 1, 36),
        BackgroundTransparency = 1,
        Image = Assets.Shadow,
        ImageColor3 = Color3.new(0, 0, 0),
        ImageTransparency = 1,
        ScaleType = Enum.ScaleType.Slice,
        SliceCenter = Rect.new(49, 49, 450, 450),
        Parent = frame2,
      }
    )
    local frame3 = create(
      'Frame',
      {
        Size = UDim2.fromScale(1, 1),
        BackgroundColor3 = Theme.Background,
        BorderSizePixel = 0,
        ClipsDescendants = true,
        Parent = frame2,
      }
    )
    addCorner(frame3, UDim.new(0, 10))
    local stroke2 = addStroke(frame3, Theme.Stroke, 1)
    createTopHighlight(frame3)
    local frame4 = create(
      'Frame',
      { Size = UDim2.new(1, 0, 0, 120), BackgroundTransparency = 1, Parent = frame3 }
    )
    addPadding(frame4, 8, 8, 8, 8)
    local frame5 = create(
      'Frame',
      { Size = UDim2.new(1, 0, 0, 32), BackgroundColor3 = Theme.Surface, BorderSizePixel = 0, Parent = frame4 }
    )
    addCorner(frame5, UDim.new(0, 7))
    local stroke3 = addStroke(frame5)
    local iconHolder, icon = createIcon(frame5, 'search', Theme.Muted, UDim2.new(0, 10, 0.5, 0))
    iconHolder.Size = UDim2.fromOffset(14, 14)
    local textBox = create(
      'TextBox',
      {
        Position = UDim2.fromOffset(32, 0),
        Size = UDim2.new(1, -40, 1, 0),
        BackgroundTransparency = 1,
        Text = '',
        PlaceholderText = options.SearchPlaceholder or 'Search',
        PlaceholderColor3 = Theme.Muted,
        TextColor3 = Theme.Text,
        TextSize = 13,
        FontFace = Fonts.Regular,
        TextXAlignment = Enum.TextXAlignment.Left,
        TextTruncate = Enum.TextTruncate.AtEnd,
        ClearTextOnFocus = false,
        Parent = frame5,
      }
    )
    textBox.Focused:Connect(function()
      tween(stroke3, { Color = Theme.StrokeHover }, 0.15)
      tween(icon, { ImageColor3 = Theme.Accent }, 0.15)
    end)
    textBox.FocusLost:Connect(function()
      tween(stroke3, { Color = Theme.Stroke }, 0.2)
      tween(icon, { ImageColor3 = Theme.Muted }, 0.2)
    end)
    local frame6 = create(
      'Frame',
      { Size = UDim2.new(1, 0, 0, 28), BackgroundTransparency = 1, Visible = flag, Parent = frame4 }
    )
    local function createTextButton(text2, position)
      local button2 = create(
        'TextButton',
        {
          Position = position,
          Size = UDim2.new(0.5, -3, 1, 0),
          BackgroundColor3 = Theme.Surface3,
          BackgroundTransparency = 0.35,
          BorderSizePixel = 0,
          Text = '',
          AutoButtonColor = false,
          ClipsDescendants = true,
          Parent = frame6,
        }
      )
      addCorner(button2, UDim.new(0, 6))
      local stroke4 = addStroke(button2)
      createLabel({
        Size = UDim2.fromScale(1, 1),
        Text = text2,
        TextSize = 12,
        TextXAlignment = Enum.TextXAlignment.Center,
        Parent = button2,
      })
      button2.MouseEnter:Connect(function()
        tween(button2, { BackgroundTransparency = 0.05 }, 0.15)
        tween(stroke4, { Color = Theme.StrokeHover }, 0.15)
      end)
      button2.MouseLeave:Connect(function()
        tween(button2, { BackgroundTransparency = 0.35 }, 0.25)
        tween(stroke4, { Color = Theme.Stroke }, 0.25)
      end)
      button2.MouseButton1Click:Connect(function()
        playRipple(button2)
      end)
      return button2
    end
    local textButton =
      createTextButton(options.SelectAllText or 'Select all', UDim2.fromOffset(0, 0))
    local textButton2 =
      createTextButton(options.ClearAllText or 'Clear all', UDim2.new(0.5, 3, 0, 0))
    local scroll = create(
      'ScrollingFrame',
      {
        Size = UDim2.new(1, 0, 0, 100),
        BackgroundTransparency = 1,
        BorderSizePixel = 0,
        ScrollBarThickness = isTouchDevice and 4 or 3,
        ScrollBarImageColor3 = Theme.Accent,
        ScrollBarImageTransparency = 0.4,
        ScrollingDirection = Enum.ScrollingDirection.Y,
        CanvasSize = UDim2.new(),
        Parent = frame4,
      }
    )
    create(
      'UIListLayout',
      { SortOrder = Enum.SortOrder.LayoutOrder, Padding = UDim.new(0, 2), Parent = scroll }
    )
    local label3 = createLabel({
      Size = UDim2.new(1, 0, 0, rowHeight),
      Text = options.NoResultsText or 'No results',
      TextSize = 13,
      FontFace = Fonts.Regular,
      TextColor3 = Theme.Muted,
      TextXAlignment = Enum.TextXAlignment.Center,
      LayoutOrder = 0,
      Visible = false,
      Parent = scroll,
    })
    local dropdown: DynamicState = { Open = false }
    local map = {}
    local map2 = {}
    local text2 = ''
    local function compute(option)
      return text2 == '' or string.find(string.lower(tostring(option)), text2, 1, true) ~= nil
    end
    local function compute2(text3)
      return (text3:gsub('&', '&amp;'):gsub('<', '&lt;'):gsub('>', '&gt;'))
    end
    local function highlight(option)
      local text3 = tostring(option)
      local position = text2 ~= '' and string.find(string.lower(text3), text2, 1, true)
      if not position then
        return compute2(text3)
      end
      local endPosition = position + #text2 - 1
      return compute2(text3:sub(1, position - 1))
        .. '<font color="#'
        .. Theme.Accent:ToHex()
        .. '"><b>'
        .. compute2(text3:sub(position, endPosition))
        .. '</b></font>'
        .. compute2(text3:sub(endPosition + 1))
    end
    if flag then
      for index, item in ipairs(options.Default or {}) do
        map[item] = true
      end
    elseif options.Default ~= nil then
      map[options.Default] = true
    end
    local function refresh()
      if flag then
        local list = {}
        for index, option in ipairs(options2) do
          if map[option] then
            table.insert(list, option)
          end
        end
        return list
      end
      for index, option in ipairs(options2) do
        if map[option] then
          return option
        end
      end
      return nil
    end
    local function animate(row, duration)
      local flag3, flag4 = row.On == true, row.Hover == true
      tween(
        row.Frame,
        {
          BackgroundColor3 = flag3 and Theme.Accent or Theme.Surface3,
          BackgroundTransparency = flag3 and (flag4 and 0.8 or 0.88) or (flag4 and 0.55 or 1),
        },
        duration
      )
      tween(row.Label, { TextColor3 = (flag3 or flag4) and Theme.Text or Theme.Muted }, duration)
    end
    local function animate2(row, animated)
      local flag3 = map[row.Option] == true
      if row.On == flag3 and animated then
        return
      end
      row.On = flag3
      local duration = animated and 0.18 or 0
      animate(row, duration)
      if flag then
        tween(row.Box, { BackgroundColor3 = flag3 and Theme.Accent or Theme.Surface2 }, duration)
        tween(row.BoxStroke, { Color = flag3 and Theme.Accent or Theme.Stroke }, duration)
      else
        tween(
          row.Bar,
          {
            BackgroundTransparency = flag3 and 0 or 1,
            Size = UDim2.fromOffset(3, flag3 and rowHeight - 14 or 4),
          },
          animated and 0.3 or 0,
          Enum.EasingStyle.Quint
        )
      end
      tween(row.Check, { ImageTransparency = flag3 and 0 or 1 }, duration)
      if animated and flag3 then
        row.CheckScale.Scale = 0.5
        tween(row.CheckScale, { Scale = 1 }, 0.3, Enum.EasingStyle.Back)
      else
        row.CheckScale.Scale = 1
      end
    end
    local function animate3(animated)
      local result = refresh()
      if #options2 == 0 then
        text = options.EmptyText or 'None'
      elseif flag then
        if #result > 2 then
          text = tostring(result[1]) .. ', ' .. tostring(result[2]) .. '  +' .. (#result - 2)
        else
          text = #result > 0 and table.concat(result, ', ') or (options.NoneText or 'None')
        end
      else
        text = result ~= nil and tostring(result) or (options.NoneText or 'None')
      end
      label.Text = updateText()
      local flag3 = #options2 > 0 and (if flag then #result > 0 else result ~= nil)
      tween(label, { TextColor3 = flag3 and Theme.Text or Theme.Muted }, animated and 0.15 or 0)
      for key, entry in pairs(map2) do
        animate2(entry, animated)
      end
    end
    local function refresh2()
      local counter = 0
      for index, option in ipairs(options2) do
        if compute(option) then
          counter = counter + (1)
        end
      end
      return counter
    end
    local flag3 = true
    local vector = Vector2.new(220, 120)
    local flag4 = false
    local function animate4(animated)
      flag3 = options.Searchable ~= false and #options2 > (options.SearchAfter or 0)
      frame5.Visible = flag3
      local counter = 0
      if flag3 then
        counter = counter + (38)
      end
      frame6.Position = UDim2.fromOffset(0, counter)
      if flag and #options2 > 0 then
        frame6.Visible = true
        counter = counter + (34)
      else
        frame6.Visible = false
      end
      local result = refresh2()
      label3.Visible = result == 0
      local amount = math.clamp(result, 1, maxRows)
      local listHeight = amount * rowHeight + (amount - 1) * 2
      scroll.CanvasSize = UDim2.fromOffset(0, math.max(result, 1) * (rowHeight + 2) - 2)
      local scale = window.Scale.Scale
      local host = window:_popupHost(card)
      local size = host.AbsoluteSize.Y / scale
      local position = (frame.AbsolutePosition.Y - host.AbsolutePosition.Y) / scale
      local size2 = math.max(size - (position + frame.AbsoluteSize.Y / scale) - 14, position - 14)
        - counter
        - 16
      if size2 >= rowHeight then
        listHeight = math.min(listHeight, size2)
      end
      scroll.Position = UDim2.fromOffset(0, counter)
      scroll.Size = UDim2.new(1, 0, 0, listHeight)
      local amount2 = math.max(math.floor(frame.AbsoluteSize.X / scale), options.PopupWidth or 210)
      local size3 = host.AbsoluteSize.X / scale
      amount2 = math.min(amount2, math.max(size3 - 16, 120))
      vector = Vector2.new(amount2, counter + listHeight + 16)
      frame4.Size = UDim2.new(1, 0, 0, vector.Y)
      if not flag4 then
        return
      end
      if animated then
        frame2.Size = UDim2.fromOffset(vector.X, vector.Y)
      else
        tween(frame2, { Size = UDim2.fromOffset(vector.X, vector.Y) }, 0.22, Enum.EasingStyle.Quint)
      end
    end
    local function updateText2()
      for key, entry in pairs(map2) do
        local result = compute(key)
        entry.Frame.Visible = result
        if result then
          entry.Label.Text = highlight(key)
        end
      end
    end
    local scroller = nil
    local function onInput()
      local host = window:_popupHost(card)
      local scale = window.Scale.Scale
      if scroller then
        local size = frame.AbsolutePosition + frame.AbsoluteSize / 2
        if not isPointInside(size, scroller) then
          dropdown:SetOpen(false)
          return
        end
      end
      local size = host.AbsoluteSize / scale
      local position = (frame.AbsolutePosition - host.AbsolutePosition) / scale
      local size2 = frame.AbsoluteSize / scale
      local amount =
        math.clamp(position.X + size2.X, vector.X + 8, math.max(size.X - 8, vector.X + 8))
      local top = position.Y + size2.Y + 6
      if top + vector.Y > size.Y - 8 and position.Y - 6 - vector.Y >= 8 then
        frame2.AnchorPoint = Vector2.new(1, 1)
        frame2.Position = UDim2.fromOffset(amount, position.Y - 6)
        frame4.AnchorPoint = Vector2.new(0, 1)
        frame4.Position = UDim2.fromScale(0, 1)
      else
        frame2.AnchorPoint = Vector2.new(1, 0)
        frame2.Position = UDim2.fromOffset(amount, top)
        frame4.AnchorPoint = Vector2.zero
        frame4.Position = UDim2.fromScale(0, 0)
      end
    end
    local stopListening = nil
    local counter = 0
    local lockedScroller = nil
    local function unlockScroller()
      if lockedScroller then
        lockedScroller.ScrollingEnabled = true
        lockedScroller = nil
      end
    end
    local function refresh3()
      scroll.CanvasPosition = Vector2.zero
      if flag then
        return
      end
      local result = refresh()
      if result == nil then
        return
      end
      for index, option in ipairs(options2) do
        if option == result then
          scroll.CanvasPosition = Vector2.new(0, math.max(0, (index - 2) * (rowHeight + 2)))
          return
        end
      end
    end
    local createTextButton2
    local rowsBuilt = false
    local function animate5(open)
      if open and not window:_allow(dropdown) then return end
      if open and not rowsBuilt then
        rowsBuilt = true
        createTextButton2()
      end
      if open == dropdown.Open then
        return
      end
      dropdown.Open = open
      chevron:Set(open)
      tween(
        stroke,
        { Color = open and Theme.Accent or Theme.Stroke, Transparency = open and 0.35 or 0 },
        0.2
      )
      tween(frame, { BackgroundColor3 = open and Theme.Surface2 or Theme.Surface }, 0.2)
      counter = counter + (1)
      if open then
        if window._closePopup and window._closePopup ~= dropdown._close then
          window._closePopup()
        end
        window._closePopup = dropdown._close
        scroller = card:FindFirstAncestorWhichIsA('ScrollingFrame')
        if scroller and scroller.ScrollingEnabled then
          lockedScroller = scroller
          scroller.ScrollingEnabled = false
        end
        frame2.Parent = window:_popupHost(card)
        text2 = ''
        textBox.Text = ''
        textBox.PlaceholderText = options.SearchPlaceholder
          or (#options2 > 6 and ('Search ' .. #options2 .. ' options') or 'Search')
        updateText2()
        animate4(true)
        animate3(false)
        refresh3()
        flag4 = true
        frame2.Size = UDim2.fromOffset(vector.X, 0)
        onInput()
        frame2.Visible = true
        tween(frame2, { Size = UDim2.fromOffset(vector.X, vector.Y) }, 0.3, Enum.EasingStyle.Quint)
        tween(stroke2, { Transparency = 0 }, 0.12)
        tween(image, { ImageTransparency = 0.4 }, 0.3)
        if not stopListening then
          stopListening = window:_listen('Render', onInput)
        end
      else
        if window._closePopup == dropdown._close then
          window._closePopup = nil
        end
        unlockScroller()
        if textBox:IsFocused() then
          textBox:ReleaseFocus()
        end
        flag4 = false
        tween(frame2, { Size = UDim2.fromOffset(vector.X, 0) }, 0.2, Enum.EasingStyle.Quint)
        tween(image, { ImageTransparency = 1 }, 0.16)
        local counter2 = counter
        task.delay(0.14, function()
          if counter == counter2 and not dropdown.Open then
            tween(stroke2, { Transparency = 1 }, 0.06)
          end
        end)
        task.delay(0.21, function()
          if counter == counter2 and not dropdown.Open then
            frame2.Visible = false
            if stopListening then
              stopListening()
              stopListening = nil
            end
          end
        end)
      end
    end
    dropdown._close = function()
      animate5(false)
    end
    local function commit()
      animate3(true)
      safeCall(options.Callback, refresh())
    end
    createTextButton2 = function()
      local data = {}
      for index, option in ipairs(options2) do
        data[option] = index
      end
      for key, entry in pairs(map2) do
        if not data[key] then
          Util.releaseTree(entry.Frame)
          entry.Frame:Destroy()
          map2[key] = nil
        end
      end
      for index, option in ipairs(options2) do
        local entry = map2[option]
        if entry then
          entry.Frame.LayoutOrder = index
        else
          local button2 = create(
            'TextButton',
            {
              Size = UDim2.new(1, -6, 0, rowHeight),
              BackgroundColor3 = Theme.Surface3,
              BackgroundTransparency = 1,
              BorderSizePixel = 0,
              Text = '',
              AutoButtonColor = false,
              LayoutOrder = index,
              Parent = scroll,
            }
          )
          addCorner(button2, UDim.new(0, 7))
          local frame7, stroke4, frame8, image2
          if flag then
            frame7 = create(
              'Frame',
              {
                AnchorPoint = Vector2.new(0, 0.5),
                Position = UDim2.new(0, 8, 0.5, 0),
                Size = UDim2.fromOffset(18, 18),
                BackgroundColor3 = Theme.Surface2,
                BorderSizePixel = 0,
                Parent = button2,
              }
            )
            addCorner(frame7, UDim.new(0, 5))
            stroke4 = addStroke(frame7, Theme.Stroke)
            image2 = create(
              'ImageLabel',
              {
                AnchorPoint = Vector2.new(0.5, 0.5),
                Position = UDim2.fromScale(0.5, 0.5),
                Size = UDim2.fromOffset(12, 12),
                BackgroundTransparency = 1,
                ImageColor3 = Theme.AccentDark,
                ImageTransparency = 1,
                ScaleType = Enum.ScaleType.Fit,
                Parent = frame7,
              }
            )
          else
            frame8 = create(
              'Frame',
              {
                AnchorPoint = Vector2.new(0, 0.5),
                Position = UDim2.new(0, 3, 0.5, 0),
                Size = UDim2.fromOffset(3, 4),
                BackgroundColor3 = Theme.Accent,
                BackgroundTransparency = 1,
                BorderSizePixel = 0,
                Parent = button2,
              }
            )
            addCorner(frame8, UDim.new(1, 0))
            image2 = create(
              'ImageLabel',
              {
                AnchorPoint = Vector2.new(1, 0.5),
                Position = UDim2.new(1, -10, 0.5, 0),
                Size = UDim2.fromOffset(14, 14),
                BackgroundTransparency = 1,
                ImageColor3 = Theme.Accent,
                ImageTransparency = 1,
                ScaleType = Enum.ScaleType.Fit,
                Parent = button2,
              }
            )
          end
          setIcon(image2, 'check')
          local scale = create('UIScale', { Parent = image2 })
          local label4 = createLabel({
            Position = UDim2.fromOffset(flag and 36 or 14, 0),
            Size = UDim2.new(1, flag and -44 or -46, 1, 0),
            Text = highlight(option),
            TextSize = 13,
            TextColor3 = Theme.Muted,
            RichText = true,
            Parent = button2,
          })
          local state = {
            Option = option,
            Frame = button2,
            Box = frame7,
            BoxStroke = stroke4,
            Bar = frame8,
            Check = image2,
            CheckScale = scale,
            Label = label4,
            On = nil,
            Hover = false,
          }
          local isTap = createTapGuard(button2, function()
            return scroll
          end)
          button2.MouseEnter:Connect(function()
            if isTouchInput() then
              return
            end
            state.Hover = true
            animate(state, 0.15)
            if stroke4 and not map[option] then
              tween(stroke4, { Color = Theme.StrokeHover }, 0.15)
            end
          end)
          button2.MouseLeave:Connect(function()
            state.Hover = false
            animate(state, 0.25)
            if stroke4 and not map[option] then
              tween(stroke4, { Color = Theme.Stroke }, 0.25)
            end
          end)
          button2.MouseButton1Click:Connect(function()
            if not isTap() then
              return
            end
            if map[option] then
              if not flag and options.AllowNone == false then
                animate5(false)
                return
              end
              map[option] = nil
            else
              if not flag then
                map = {}
              end
              map[option] = true
            end
            commit()
            if not flag then
              animate5(false)
            end
          end)
          map2[option] = state
          animate2(state, false)
        end
      end
      updateText2()
      if dropdown.Open then
        animate4(false)
      end
    end
    textButton.MouseButton1Click:Connect(function()
      for index, option in ipairs(options2) do
        if compute(option) then
          map[option] = true
        end
      end
      commit()
    end)
    textButton2.MouseButton1Click:Connect(function()
      map = {}
      commit()
    end)
    function dropdown:Set(selection, silent)
      map = {}
      if flag then
        for index, item in ipairs(type(selection) == 'table' and selection or { selection }) do
          map[item] = true
        end
      elseif selection ~= nil then
        map[selection] = true
      end
      animate3(dropdown.Open)
      flashStroke(cardStroke)
      if not silent then
        safeCall(options.Callback, refresh())
      end
    end
    function dropdown:Get()
      return refresh()
    end
    local function compute3(left, right)
      if type(left) ~= 'table' or type(right) ~= 'table' then
        return left == right
      end
      if #left ~= #right then
        return false
      end
      for index, item in ipairs(left) do
        if right[index] ~= item then
          return false
        end
      end
      return true
    end
    function dropdown:Refresh(values, keepSelection, silent)
      local result = refresh()
      options2 = type(values) == 'table' and values or {}
      if not keepSelection then
        map = {}
      end
      if rowsBuilt then createTextButton2() end
      animate3(false)
      if not silent and not compute3(result, refresh()) then
        safeCall(options.Callback, refresh())
      end
    end
    function dropdown:_saveValue()
      local result = refresh()
      if flag then
        local data = {}
        for index, resultItem in ipairs(result) do
          data[resultItem] = true
        end
        for key in pairs(map) do
          if not data[key] then
            table.insert(result, key)
          end
        end
        return result
      end
      if result == nil then
        result = next(map)
      end
      return result
    end
    function dropdown:SetOpen(open)
      animate5(open == true)
    end
    local isTap = createTapGuard(button, function()
      return card:FindFirstAncestorWhichIsA('ScrollingFrame')
    end)
    button.MouseButton1Click:Connect(function()
      if isTap() then
        animate5(not dropdown.Open)
      end
    end)
    button.MouseEnter:Connect(function()
      if not dropdown.Open and not isTouchInput() then
        tween(stroke, { Color = Theme.StrokeHover }, 0.15)
        tween(frame, { BackgroundColor3 = Theme.Surface2 }, 0.15)
      end
    end)
    button.MouseLeave:Connect(function()
      if not dropdown.Open then
        tween(stroke, { Color = Theme.Stroke }, 0.25)
        tween(frame, { BackgroundColor3 = Theme.Surface }, 0.25)
      end
    end)
    textBox:GetPropertyChangedSignal('Text'):Connect(function()
      text2 = string.lower(textBox.Text)
      updateText2()
      if dropdown.Open then
        animate4(false)
      end
    end)
    dropdown._listeners = {
      function()
        animate5(false)
        unlockScroller()
        if stopListening then
          stopListening()
          stopListening = nil
        end
          Util.releaseTree(frame2)
        frame2:Destroy()
      end,
    }
    window:_listen('Began', function(input)
      if not dropdown.Open then
        return
      end
      if input.KeyCode == Enum.KeyCode.Escape then
        animate5(false)
      elseif isPressInput(input) then
        local mouse = getMousePosition()
        if not isPointInside(mouse, frame2) and not isPointInside(mouse, button) then
          animate5(false)
        end
      end
    end, dropdown)
    animate3(false)
    task.defer(task2, true)
    return registerControl(self, options, dropdown, card, 'Dropdown')
  end
  Library._amountSuffixes = { k = 1e3, m = 1e6, b = 1e9, t = 1e12, qa = 1e15, qi = 1e18 }
  -- Library._parseAmount(text): (internal) Parse amount.
  function Library._parseAmount(text)
    text = string.lower(tostring(text)):gsub('[%s,_%$]', '')
    text = text:gsub('kg$', ''):gsub('/s$', '')
    local number = tonumber(text)
    if number then
      return number
    end
    local capture, capture2 = text:match('^(.-)(%a+)$')
    local entry = capture2 and Library._amountSuffixes[capture2]
    number = capture and tonumber(capture)
    if number and entry then
      return number * entry
    end
    return nil
  end
  -- Container:Input(options): Text / numeric box. Options: Name, Default, Placeholder, Icon, Numeric, Callback(text).
  function Container:Input(options)
    local card, cardStroke, _cardHeight, titleLabel, descLabel
    options, card, cardStroke, _cardHeight, titleLabel, descLabel = beginControl(
      self,
      options,
      {
        Title = 'Name',
        Description = 'Desc',
        PlaceholderText = 'Placeholder',
        CurrentValue = 'Default',
        Value = 'Default',
      },
      'Frame',
      160,
      'Input'
    )
    local compact = getMetrics(self).Compact
    local boxHeight = compact and getMetrics(self).Chip + 2 or 30
    local frame = create(
      'Frame',
      {
        AnchorPoint = Vector2.new(1, 0.5),
        Position = UDim2.new(1, compact and -14 or -10, 0.5, 0),
        Size = UDim2.fromOffset(170, boxHeight),
        BackgroundColor3 = Theme.Surface,
        BorderSizePixel = 0,
        Parent = card,
      }
    )
    addCorner(frame, UDim.new(0, 6))
    local stroke = addStroke(frame)
    local icon = options.Icon
    if icon then
      createIcon(frame, icon, Theme.Muted, UDim2.new(0, 8, 0.5, 0))
    end
    local textBox = create(
      'TextBox',
      {
        Position = UDim2.fromOffset(icon and 30 or 8, 0),
        Size = UDim2.new(1, icon and -38 or -16, 1, 0),
        BackgroundTransparency = 1,
        Text = options.Default or '',
        PlaceholderText = options.Placeholder or '',
        PlaceholderColor3 = Theme.Muted,
        TextColor3 = Theme.Text,
        TextSize = compact and 13 or 14,
        FontFace = Fonts.Regular,
        TextXAlignment = Enum.TextXAlignment.Left,
        ClearTextOnFocus = false,
        TextTruncate = Enum.TextTruncate.None,
        ClipsDescendants = true,
        Parent = frame,
      }
    )
    frame.ClipsDescendants = true
    local text = textBox.Text
    local number = options.Numeric and Library._parseAmount(text) or nil
    if options.Numeric and not number then
      text = ''
    end
    local flag = false
    local padding = (icon and 30 or 8) + 8
    local function task2(arg)
      local compactDropdownWidth
      if compact then
        compactDropdownWidth = getCompactDropdownWidth(card, self.Window)
      else
        local size = card.AbsoluteSize.X / self.Window.Scale.Scale
        local amount = math.clamp(size - 14 - 110 - 20, 100, 200)
        local x = textBox.TextBounds.X
        if #textBox.Text == 0 then
          x = math.min(textBox.TextBounds.X, 90)
        end
        compactDropdownWidth = math.clamp(x + padding + 12, 90, amount) + (flag and 8 or 0)
        compactDropdownWidth = math.min(compactDropdownWidth, amount + 8)
      end
      fitCardLabels(titleLabel, descLabel, compactDropdownWidth + (compact and 24 or 20))
      if arg then
        frame.Size = UDim2.fromOffset(compactDropdownWidth, boxHeight)
      else
        tween(frame, { Size = UDim2.fromOffset(compactDropdownWidth, boxHeight) }, 0.18)
      end
    end
    local lastWidth = 0
    card:GetPropertyChangedSignal('AbsoluteSize'):Connect(function()
      if card.AbsoluteSize.X ~= lastWidth then
        lastWidth = card.AbsoluteSize.X
        task2(true)
      end
    end)
    textBox:GetPropertyChangedSignal('Text'):Connect(function()
      task2(false)
    end)
    textBox:GetPropertyChangedSignal('TextBounds'):Connect(function()
      task2(false)
    end)
    task.defer(task2, true)
    textBox.Focused:Connect(function()
      flag = true
      tween(stroke, { Color = Theme.StrokeHover }, 0.15)
      task2(false)
    end)
    textBox.FocusLost:Connect(function(enterPressed)
      if not self.Window:_allow(self, true, options.Locked) then return end
      flag = false
      tween(stroke, { Color = Theme.Stroke }, 0.15)
      task2(false)
      if options.Numeric then
        local parsed = Library._parseAmount(textBox.Text)
        if not parsed then
          textBox.Text = text
          return
        end
        text, number = textBox.Text, parsed
        safeCall(options.Callback, parsed, enterPressed)
        return
      end
      safeCall(options.Callback, textBox.Text, enterPressed)
    end)
    return registerControl(self, options, {
      Set = function(_self, value)
        textBox.Text = tostring(value)
        if options.Numeric then
          local parsed = Library._parseAmount(textBox.Text)
          if parsed then
            text, number = textBox.Text, parsed
          else
            textBox.Text = text
          end
        end
        flashStroke(cardStroke)
      end,
      Get = function()
        if options.Numeric then
          return number
        end
        return textBox.Text
      end,
      _saveValue = options.Numeric and function()
        return text
      end or nil,
    }, card, 'Input')
  end
  -- Container:Keybind(options): Keybind picker. Options: Name, Default, Callback(), OnChanged(key).
  function Container:Keybind(options)
    local card, cardStroke, _cardHeight, titleLabel, descLabel
    options, card, cardStroke, _cardHeight, titleLabel, descLabel = beginControl(
      self,
      options,
      { Title = 'Name', Description = 'Desc', CurrentKeybind = 'Default', Value = 'Default' },
      'Frame',
      110,
      'Keybind'
    )
    options.Default = Util.key(options.Default)
    local compact = getMetrics(self).Compact
    local chip = getMetrics(self).Chip
    local button = create(
      'TextButton',
      {
        AnchorPoint = Vector2.new(1, 0.5),
        Position = UDim2.new(1, compact and -14 or -10, 0.5, 0),
        Size = UDim2.fromOffset(44, chip),
        BackgroundColor3 = Theme.Surface,
        BorderSizePixel = 0,
        Text = '',
        AutoButtonColor = false,
        ClipsDescendants = true,
        Parent = card,
      }
    )
    addCorner(button, UDim.new(0, 6))
    local stroke = addStroke(button)
    local label = createLabel({
      Size = UDim2.new(1, 0, 1, 0),
      TextSize = 13,
      TextColor3 = Theme.Muted,
      TextXAlignment = Enum.TextXAlignment.Center,
      TextTruncate = Enum.TextTruncate.None,
      Parent = button,
    })
    local keybind = { Value = options.Default, Listening = false }
    local function task2(arg)
      local amount = math.max(label.TextBounds.X + 20, isTouchDevice and 44 or 36)
      fitCardLabels(titleLabel, descLabel, amount + (compact and 24 or 20))
      if arg then
        button.Size = UDim2.fromOffset(amount, chip)
      else
        tween(button, { Size = UDim2.fromOffset(amount, chip) }, 0.2)
      end
    end
    label:GetPropertyChangedSignal('TextBounds'):Connect(function()
      task2(false)
    end)
    local function animate()
      label.Text = keybind.Listening and '...' or keyName(keybind.Value)
      tween(stroke, { Color = keybind.Listening and Theme.StrokeHover or Theme.Stroke }, 0.15)
      tween(label, { TextColor3 = keybind.Listening and Theme.Accent or Theme.Muted }, 0.15)
    end
    function keybind:Set(value, silent)
      if value ~= nil then
        value = Util.key(value)
        if not value then return false end
      end
      local listening = keybind.Listening
      keybind.Value = value
      keybind.Listening = false
      animate()
      if not listening then
        flashStroke(cardStroke)
      end
      if not silent then
        safeCall(options.OnChanged, value)
      end
      return true
    end
    button.MouseButton1Click:Connect(function()
      if not self.Window:_allow(keybind) then return end
      keybind.Listening = not keybind.Listening
      animate()
    end)
    self.Window:_listen('Began', function(input, gameProcessed)
      if input.UserInputType ~= Enum.UserInputType.Keyboard then
        return
      end
      if not self.Window:_allow(keybind, true) then
        if input.KeyCode == keybind.Value and not gameProcessed then self.Window:_lockedNotice() end
        return
      end
      if keybind.Listening then
        self.Window._consumedKey = input.KeyCode
        self.Window._consumedAt = os.clock()
        if input.KeyCode == Enum.KeyCode.Escape then
          keybind.Listening = false
          animate()
        else
          keybind:Set(input.KeyCode)
        end
        return
      end
      if not gameProcessed and keybind.Value ~= nil and input.KeyCode == keybind.Value then
        safeCall(options.Callback, input.KeyCode)
      end
    end, keybind)
    animate()
    task.defer(task2, true)
    function keybind:Get()
      return keybind.Value
    end
    keybind._onHide = function()
      if keybind.Listening then
        keybind.Listening = false
        animate()
      end
    end
    return registerControl(self, options, keybind, card, 'Keybind')
  end
  -- Container:ColorPicker(options): HSV color picker. Callback(color).
  function Container:ColorPicker(options)
    local panelHeight = 194
    local card, cardStroke, cardHeight
    options, card, cardStroke, cardHeight = beginControl(
      self,
      options,
      { Title = 'Name', Description = 'Desc', Color = 'Default', CurrentValue = 'Default', Value = 'Default' },
      'Frame'
    )
    card.ClipsDescendants = true
    local metrics = getMetrics(self)
    local compact = metrics.Compact
    local button = create(
      'TextButton',
      {
        Size = UDim2.new(1, 0, 0, cardHeight),
        BackgroundTransparency = 1,
        Text = '',
        AutoButtonColor = false,
        Parent = card,
      }
    )
    createCardLabels(button, options.Name or 'Color', options.Desc, 140, metrics)
    local frame = create(
      'Frame',
      {
        AnchorPoint = Vector2.new(1, 0.5),
        Position = UDim2.new(1, compact and -38 or -34, 0.5, 0),
        Size = UDim2.fromOffset(22, 22),
        BorderSizePixel = 0,
        Parent = button,
      }
    )
    addCorner(frame, UDim.new(0, 6))
    addStroke(frame, Theme.Stroke)
    local label = createLabel({
      AnchorPoint = Vector2.new(1, 0.5),
      Position = UDim2.new(1, compact and -68 or -64, 0.5, 0),
      Size = UDim2.fromOffset(64, 16),
      TextSize = 12,
      FontFace = Fonts.Regular,
      TextColor3 = Theme.Muted,
      TextXAlignment = Enum.TextXAlignment.Right,
      Parent = button,
    })
    local chevron = createChevron(button, 1, compact and -14 or -12)
    local frame2 = create(
      'Frame',
      {
        Position = UDim2.fromOffset(14, cardHeight + 2),
        Size = UDim2.new(1, -28, 0, panelHeight - 12),
        BackgroundTransparency = 1,
        Visible = false,
        Parent = card,
      }
    )
    local button2 = create(
      'TextButton',
      {
        Size = UDim2.new(1, 0, 0, 118),
        BackgroundColor3 = Color3.new(1, 1, 1),
        BorderSizePixel = 0,
        Text = '',
        AutoButtonColor = false,
        Parent = frame2,
      }
    )
    addCorner(button2, UDim.new(0, 8))
    addStroke(button2, Theme.Stroke)
    local gradient = create(
      'UIGradient',
      { Color = ColorSequence.new(Color3.new(1, 1, 1), Color3.new(1, 0, 0)), Parent = button2 }
    )
    local frame3 = create(
      'Frame',
      {
        Size = UDim2.fromScale(1, 1),
        BackgroundColor3 = Color3.new(0, 0, 0),
        BorderSizePixel = 0,
        Parent = button2,
      }
    )
    addCorner(frame3, UDim.new(0, 8))
    create(
      'UIGradient',
      {
        Transparency = NumberSequence.new({
          NumberSequenceKeypoint.new(0, 1),
          NumberSequenceKeypoint.new(1, 0),
        }),
        Rotation = 90,
        Parent = frame3,
      }
    )
    local function createFrame(parent, diameter)
      local frame4 = create(
        'Frame',
        {
          AnchorPoint = Vector2.new(0.5, 0.5),
          Size = UDim2.fromOffset(diameter, diameter),
          BackgroundColor3 = Color3.new(1, 1, 1),
          BorderSizePixel = 0,
          ZIndex = 3,
          Parent = parent,
        }
      )
      addCorner(frame4, UDim.new(1, 0))
      addStroke(frame4, Color3.new(0, 0, 0), 0.7)
      local frame5 = create(
        'Frame',
        {
          AnchorPoint = Vector2.new(0.5, 0.5),
          Position = UDim2.fromScale(0.5, 0.5),
          Size = UDim2.new(1, -4, 1, -4),
          BorderSizePixel = 0,
          ZIndex = 3,
          Parent = frame4,
        }
      )
      addCorner(frame5, UDim.new(1, 0))
      return frame4, frame5
    end
    local satKnob, satKnobFill = createFrame(button2, 14)
    local button3 = create(
      'TextButton',
      {
        Position = UDim2.fromOffset(0, 132),
        Size = UDim2.new(1, 0, 0, 10),
        BackgroundColor3 = Color3.new(1, 1, 1),
        BorderSizePixel = 0,
        Text = '',
        AutoButtonColor = false,
        Parent = frame2,
      }
    )
    addCorner(button3, UDim.new(1, 0))
    create(
      'UIGradient',
      {
        Color = ColorSequence.new({
          ColorSequenceKeypoint.new(0, Color3.fromRGB(255, 0, 0)),
          ColorSequenceKeypoint.new(1 / 6, Color3.fromRGB(255, 255, 0)),
          ColorSequenceKeypoint.new(2 / 6, Color3.fromRGB(0, 255, 0)),
          ColorSequenceKeypoint.new(3 / 6, Color3.fromRGB(0, 255, 255)),
          ColorSequenceKeypoint.new(4 / 6, Color3.fromRGB(0, 0, 255)),
          ColorSequenceKeypoint.new(5 / 6, Color3.fromRGB(255, 0, 255)),
          ColorSequenceKeypoint.new(1, Color3.fromRGB(255, 0, 0)),
        }),
        Parent = button3,
      }
    )
    local instance, hueKnobFill = createFrame(button3, 16)
    instance.Position = UDim2.fromScale(0, 0.5)
    local frame4 = create(
      'Frame',
      {
        Position = UDim2.fromOffset(0, 154),
        Size = UDim2.fromOffset(compact and 110 or 124, 28),
        BackgroundColor3 = Theme.Surface,
        BorderSizePixel = 0,
        Parent = frame2,
      }
    )
    addCorner(frame4, UDim.new(0, 7))
    local stroke = addStroke(frame4)
    local frame5 = create(
      'Frame',
      {
        AnchorPoint = Vector2.new(0, 0.5),
        Position = UDim2.new(0, 6, 0.5, 0),
        Size = UDim2.fromOffset(16, 16),
        BorderSizePixel = 0,
        Parent = frame4,
      }
    )
    addCorner(frame5, UDim.new(0, 4))
    addStroke(frame5, Theme.Stroke)
    local textBox = create(
      'TextBox',
      {
        Position = UDim2.fromOffset(30, 0),
        Size = UDim2.new(1, -38, 1, 0),
        BackgroundTransparency = 1,
        Text = '',
        TextTruncate = Enum.TextTruncate.None,
        ClipsDescendants = false,
        TextColor3 = Theme.Text,
        TextSize = 13,
        FontFace = Fonts.Regular,
        TextXAlignment = Enum.TextXAlignment.Left,
        ClearTextOnFocus = false,
        Parent = frame4,
      }
    )
    local label2 = createLabel({
      Position = UDim2.fromOffset(compact and 118 or 134, 154),
      Size = UDim2.new(1, compact and -118 or -134, 0, 28),
      TextXAlignment = Enum.TextXAlignment.Right,
      TextSize = 12,
      FontFace = Fonts.Regular,
      TextColor3 = Theme.Muted,
      Parent = frame2,
    })
    local colorPicker = { Open = false }
    local hue, saturation, brightness = Color3.toHSV(Library._color(options.Default) or Theme.Accent)
    local activePad = nil
    local function compute(color)
      return string.format(
        '#%02X%02X%02X',
        math.floor(color.R * 255 + 0.5),
        math.floor(color.G * 255 + 0.5),
        math.floor(color.B * 255 + 0.5)
      )
    end
    local function animate(duration)
      local color = Color3.fromHSV(hue, saturation, brightness)
      colorPicker.Value = color
      frame.BackgroundColor3 = color
      frame5.BackgroundColor3 = color
      satKnobFill.BackgroundColor3 = color
      hueKnobFill.BackgroundColor3 = Color3.fromHSV(hue, 1, 1)
      label.Text = compute(color)
      gradient.Color = ColorSequence.new(Color3.new(1, 1, 1), Color3.fromHSV(hue, 1, 1))
      tween(
        satKnob,
        { Position = UDim2.fromScale(saturation, 1 - brightness) },
        duration,
        Enum.EasingStyle.Quint
      )
      tween(instance, { Position = UDim2.fromScale(hue, 0.5) }, duration, Enum.EasingStyle.Quint)
      if not textBox:IsFocused() then
        textBox.Text = compute(color)
      end
      label2.Text = string.format(
        '%d  %d  %d',
        math.floor(color.R * 255 + 0.5),
        math.floor(color.G * 255 + 0.5),
        math.floor(color.B * 255 + 0.5)
      )
    end
    local function commitColor(duration, silent)
      animate(duration)
      if not silent then
        safeCall(options.Callback, colorPicker.Value)
      end
    end
    function colorPicker:Set(color, silent)
      color = Library._color(color)
      if not color then return false end
      hue, saturation, brightness = Color3.toHSV(color)
      commitColor(0.25, silent)
      flashStroke(cardStroke)
      return true
    end
    function colorPicker:Get()
      return colorPicker.Value
    end
    local function animate2(open)
      colorPicker.Open = open
      tween(
        card,
        { Size = UDim2.new(1, 0, 0, open and (cardHeight + panelHeight) or cardHeight) },
        0.35,
        Enum.EasingStyle.Quint
      )
      chevron:Set(open)
      if open then
        frame2.Visible = true
      else
        task.delay(0.35, function()
          if not colorPicker.Open then
            frame2.Visible = false
          end
        end)
      end
    end
    function colorPicker:SetOpen(open)
      animate2(open == true)
    end
    button.MouseButton1Click:Connect(function()
      animate2(not colorPicker.Open)
    end)
    local function pickFromPad(vector)
      saturation =
        math.clamp((vector.X - button2.AbsolutePosition.X) / button2.AbsoluteSize.X, 0, 1)
      brightness = 1 - math.clamp(
        (vector.Y - button2.AbsolutePosition.Y) / button2.AbsoluteSize.Y,
        0,
        1
      )
      commitColor(0.04)
    end
    local function pickHue(vector)
      hue = math.clamp((vector.X - button3.AbsolutePosition.X) / button3.AbsoluteSize.X, 0, 0.999)
      commitColor(0.04)
    end
    button2.InputBegan:Connect(function(input)
      if isPressInput(input) then
        activePad = 'sv'
        tween(satKnob, { Size = UDim2.fromOffset(18, 18) }, 0.2, Enum.EasingStyle.Quint)
        pickFromPad(getMousePosition())
      end
    end)
    button3.InputBegan:Connect(function(input)
      if isPressInput(input) then
        activePad = 'hue'
        tween(instance, { Size = UDim2.fromOffset(20, 20) }, 0.2, Enum.EasingStyle.Quint)
        pickHue(getMousePosition())
      end
    end)
    self.Window:_listen('Changed', function(input)
      if not activePad or not isMoveInput(input) then
        return
      end
      local mouse = getMousePosition()
      if activePad == 'sv' then
        pickFromPad(mouse)
      else
        pickHue(mouse)
      end
    end, colorPicker)
    self.Window:_listen('Ended', function(input)
      if activePad and isPressInput(input) then
        activePad = nil
        tween(satKnob, { Size = UDim2.fromOffset(14, 14) }, 0.25, Enum.EasingStyle.Quint)
        tween(instance, { Size = UDim2.fromOffset(16, 16) }, 0.25, Enum.EasingStyle.Quint)
      end
    end, colorPicker)
    textBox.Focused:Connect(function()
      tween(stroke, { Color = Theme.StrokeHover }, 0.15)
    end)
    textBox.FocusLost:Connect(function()
      tween(stroke, { Color = Theme.Stroke }, 0.15)
      local capture, capture2, capture3 = textBox.Text:match('^%s*#?(%x%x)(%x%x)(%x%x)%s*$')
      if capture then
        colorPicker:Set(
          Color3.fromRGB(tonumber(capture, 16), tonumber(capture2, 16), tonumber(capture3, 16))
        )
      else
        textBox.Text = compute(colorPicker.Value)
      end
    end)
    animate(0)
    return registerControl(self, options, colorPicker, card, 'ColorPicker')
  end
  -- Container:Stepper(options): +/- numeric stepper.
  function Container:Stepper(options)
    local card, cardStroke, _cardHeight, titleLabel, descLabel
    options, card, cardStroke, _cardHeight, titleLabel, descLabel = beginControl(
      self,
      options,
      { Title = 'Name', Description = 'Desc', CurrentValue = 'Default', Value = 'Default', Increment = 'Step' },
      'Frame',
      150,
      'Stepper'
    )
    local min, max, step = Util.bounds(options)
    local suffix = options.Suffix or ''
    local formatter = numberFormatter(min, max, step)
    local compact = getMetrics(self).Compact
    local chip = getMetrics(self).Chip
    local frame = create(
      'Frame',
      {
        AnchorPoint = Vector2.new(1, 0.5),
        Position = UDim2.new(1, compact and -14 or -10, 0.5, 0),
        Size = UDim2.fromOffset(0, chip),
        AutomaticSize = Enum.AutomaticSize.X,
        BackgroundColor3 = Theme.Surface,
        BorderSizePixel = 0,
        Parent = card,
      }
    )
    addCorner(frame, UDim.new(0, 6))
    local stroke = addStroke(frame)
    create(
      'UIListLayout',
      {
        FillDirection = Enum.FillDirection.Horizontal,
        SortOrder = Enum.SortOrder.LayoutOrder,
        VerticalAlignment = Enum.VerticalAlignment.Center,
        Parent = frame,
      }
    )
    local function createTextButton(text, arg)
      local button = create(
        'TextButton',
        {
          Size = UDim2.fromOffset(chip, chip),
          BackgroundTransparency = 1,
          Text = text,
          TextColor3 = Theme.Muted,
          TextSize = 18,
          FontFace = Fonts.Medium,
          AutoButtonColor = false,
          LayoutOrder = arg,
          Parent = frame,
        }
      )
      button.MouseEnter:Connect(function()
        tween(button, { TextColor3 = Theme.Accent }, 0.12)
      end)
      button.MouseLeave:Connect(function()
        tween(button, { TextColor3 = Theme.Muted }, 0.2)
      end)
      return button
    end
    local textButton = createTextButton('\226\136\146', 1)
    local label = createLabel({
      Size = UDim2.new(0, 30, 1, 0),
      TextSize = 13,
      TextColor3 = Theme.Accent,
      TextXAlignment = Enum.TextXAlignment.Center,
      TextTruncate = Enum.TextTruncate.None,
      LayoutOrder = 2,
      Parent = frame,
    })
    local textButton2 = createTextButton('+', 3)
    local function task2(instant)
      local amount = math.max(label.TextBounds.X + 12, 30)
      if instant then
        label.Size = UDim2.new(0, amount, 1, 0)
      else
        tween(label, { Size = UDim2.new(0, amount, 1, 0) }, 0.2)
      end
    end
    label:GetPropertyChangedSignal('TextBounds'):Connect(function()
      task2(false)
    end)
    frame:GetPropertyChangedSignal('AbsoluteSize'):Connect(function()
      fitCardLabels(
        titleLabel,
        descLabel,
        frame.AbsoluteSize.X / self.Window.Scale.Scale + (compact and 24 or 20)
      )
    end)
    local stepper: DynamicState = { Value = formatter.snap(options.Default) }
    local snap = formatter.snap
    local flag = false
    local function animate()
      label.Text = formatter.format(stepper.Value) .. suffix
      tween(textButton, { TextTransparency = stepper.Value <= min and 0.6 or 0 }, 0.15)
      tween(textButton2, { TextTransparency = stepper.Value >= max and 0.6 or 0 }, 0.15)
    end
    function stepper:Set(value, silent)
      value = snap(tonumber(value) or min)
      if value == stepper.Value then
        return
      end
      stepper.Value = value
      animate()
      if not flag then
        flashStroke(cardStroke)
      end
      if not silent then
        safeCall(options.Callback, value)
      end
    end
    function stepper:Get()
      return stepper.Value
    end
    local function animate2(direction)
      flag = true
      stepper:Set(stepper.Value + direction * step)
      flag = false
      tween(stroke, { Color = Theme.StrokeHover }, 0.08)
      task.delay(0.12, function()
        tween(stroke, { Color = Theme.Stroke }, 0.2)
      end)
    end
    local function bindHold(button, direction)
      local flag2 = false
      button.InputBegan:Connect(function(input)
        if not isPressInput(input) then
          return
        end
        if not self.Window:_allow(stepper) then return end
        flag2 = true
        animate2(direction)
        task.delay(0.4, function()
          while flag2 and not stepper._destroyed and button.Parent and self.Window:_allow(stepper, true) do
            animate2(direction)
            task.wait(0.07)
          end
        end)
      end)
      button.InputEnded:Connect(function(input)
        if isPressInput(input) then
          flag2 = false
        end
      end)
      button.MouseLeave:Connect(function()
        flag2 = false
      end)
    end
    bindHold(textButton, -1)
    bindHold(textButton2, 1)
    animate()
    task.defer(task2, true)
    return registerControl(self, options, stepper, card, 'Stepper')
  end
  -- Container:Progress(options): Progress bar (value / max).
  function Container:Progress(options)
    options = normalizeOptions(
      options,
      { Title = 'Name', Description = 'Desc', CurrentValue = 'Default', Value = 'Default' }
    )
    local metrics = getMetrics(self)
    local compact = metrics.Compact
    local padding = compact and 6 or 10
    local card, cardStroke = createCard(
      self,
      'Frame',
      (options.Desc and metrics.DescHeight or metrics.Height) + padding,
      options
    )
    bindHoverStroke(card, cardStroke)
    local topPadding
    if options.Desc then
      topPadding = math.floor((metrics.DescHeight - (metrics.DescGap + metrics.DescLine)) / 2) - 2
    else
      topPadding = compact and 5 or 12
    end
    createLabel({
      Position = UDim2.fromOffset(14, topPadding),
      Size = UDim2.new(1, -110, 0, 18),
      Text = options.Name or 'Progress',
      TextSize = metrics.TextSize,
      Parent = card,
    })
    if options.Desc then
      createLabel({
        Position = UDim2.fromOffset(14, topPadding + metrics.DescGap),
        Size = UDim2.new(1, -110, 0, metrics.DescLine),
        Text = options.Desc,
        TextSize = metrics.DescSize,
        FontFace = Fonts.Regular,
        TextColor3 = Theme.Muted,
        Parent = card,
      })
    end
    local label = createLabel({
      AnchorPoint = Vector2.new(1, 0),
      Position = UDim2.new(1, -14, 0, topPadding),
      Size = UDim2.fromOffset(90, 18),
      TextXAlignment = Enum.TextXAlignment.Right,
      TextSize = 13,
      TextColor3 = Library._color(options.TextColor) or Theme.Accent,
      RichText = true,
      Parent = card,
    })
    local frame = create(
      'Frame',
      {
        Position = UDim2.new(0, 14, 1, compact and -12 or -16),
        Size = UDim2.new(1, -28, 0, 5),
        BackgroundColor3 = Theme.Surface3,
        BorderSizePixel = 0,
        Parent = card,
      }
    )
    addCorner(frame, UDim.new(1, 0))
    local frame2 = create(
      'Frame',
      {
        Size = UDim2.new(0, 0, 1, 0),
        BackgroundColor3 = Library._color(options.Color) or Theme.Accent,
        BorderSizePixel = 0,
        Parent = frame,
      }
    )
    addCorner(frame2, UDim.new(1, 0))
    local progress = { Value = math.clamp(Util.finite(options.Default, 0), 0, 1) }
    local format = options.Format
    local function animate(duration)
      local ratio = progress.Value
      tween(frame2, { Size = UDim2.new(ratio, 0, 1, 0) }, duration, Enum.EasingStyle.Quint)
      if type(format) == 'function' then
        local ok, text = pcall(format, ratio)
        if ok then
          label.Text = Library._rich(tostring(text or ''))
        else
          label.Text = string.format('%d%%', math.floor(ratio * 100 + 0.5))
        end
      else
        label.Text = string.format('%d%%', math.floor(ratio * 100 + 0.5))
      end
    end
    function progress:Set(ratio, silent)
      ratio = math.clamp(Util.finite(ratio, 0), 0, 1)
      if ratio == progress.Value then
        return
      end
      progress.Value = ratio
      animate(0.35)
      if not silent then
        safeCall(options.Callback, ratio)
      end
    end
    function progress:Get()
      return progress.Value
    end
    function progress:SetColor(color)
      tween(frame2, { BackgroundColor3 = Library._color(color) or Theme.Accent }, 0.25)
    end
    function progress:SetTextColor(color)
      tween(label, { TextColor3 = Library._color(color) or Theme.Accent }, 0.25)
    end
    bindThemeCallback(label, function()
      animate(0)
    end)
    return registerControl(self, options, progress, card, 'Progress')
  end
  -- Container:OrderList(options): Re-orderable list.
  function Container:OrderList(options)
    options = normalizeOptions(
      options,
      { Title = 'Name', Description = 'Desc', Options = 'Items', Values = 'Items' }
    )
    local metrics = getMetrics(self)
    local compact = metrics.Compact
    local window = self.Window
    local rowHeight = isTouchDevice and 40 or 32
    local rowGap = 4
    local rowStep = rowHeight + rowGap
    local gripWidth = isTouchDevice and 34 or 26
    local actionWidth = isTouchDevice and 30 or 22
    local amount = math.max(math.floor(tonumber(options.MaxRows) or 6), 1)
    local flag = options.Numbered ~= false
    local flag2 = options.Arrows ~= false
    local card = createCard(self, 'Frame', 0, options)
    card.AutomaticSize = Enum.AutomaticSize.Y
    if compact then
      addPadding(card, 14, 14, 6, 8)
    else
      addPadding(card, 14, 14, 11, 12)
    end
    create(
      'UIListLayout',
      { SortOrder = Enum.SortOrder.LayoutOrder, Padding = UDim.new(0, 6), Parent = card }
    )
    local text = tostring(options.Name or '')
    createLabel({
      Size = UDim2.new(1, 0, 0, 18),
      Text = text,
      TextSize = metrics.TextSize,
      Visible = text ~= '',
      LayoutOrder = 1,
      Parent = card,
    })
    if options.Desc then
      createLabel({
        Size = UDim2.new(1, 0, 0, 0),
        AutomaticSize = Enum.AutomaticSize.Y,
        Text = options.Desc,
        TextSize = metrics.DescSize,
        FontFace = Fonts.Regular,
        TextColor3 = Theme.Muted,
        TextWrapped = true,
        TextTruncate = Enum.TextTruncate.None,
        LayoutOrder = 2,
        Parent = card,
      })
    end
    local scroll = create(
      'ScrollingFrame',
      {
        Size = UDim2.new(1, 0, 0, rowHeight + 2),
        BackgroundTransparency = 1,
        BorderSizePixel = 0,
        ScrollBarThickness = isTouchDevice and 4 or 3,
        ScrollBarImageColor3 = Theme.Accent,
        ScrollBarImageTransparency = 0.4,
        ScrollingDirection = Enum.ScrollingDirection.Y,
        CanvasSize = UDim2.new(),
        ScrollingEnabled = false,
        LayoutOrder = 3,
        Parent = card,
      }
    )
    scroll:SetAttribute('NoDrag', true)
    local frame =
      create('Frame', { Size = UDim2.fromScale(1, 1), BackgroundTransparency = 1, Parent = scroll })
    local label = createLabel({
      Size = UDim2.new(1, 0, 0, rowHeight),
      Text = tostring(options.EmptyText or 'Nothing to order'),
      TextSize = 13,
      FontFace = Fonts.Regular,
      TextColor3 = Theme.Muted,
      TextXAlignment = Enum.TextXAlignment.Center,
      Visible = false,
      Parent = frame,
    })
    local function createTextButton(parent, icon, fallbackText, offset, gui)
      gui.BackgroundTransparency = 1
      gui.Text = ''
      gui.AutoButtonColor = false
      gui.Parent = parent
      local button = create('TextButton', gui)
      local image = create(
        'ImageLabel',
        {
          AnchorPoint = Vector2.new(0.5, 0.5),
          Position = UDim2.fromScale(0.5, 0.5),
          Size = isTouchDevice and UDim2.fromOffset(16, 16) or UDim2.fromOffset(14, 14),
          BackgroundTransparency = 1,
          ImageColor3 = Theme.Muted,
          ScaleType = Enum.ScaleType.Fit,
          Parent = button,
        }
      )
      setIcon(image, icon)
      if image.Image ~= '' then
        return button, { Object = image, Color = 'ImageColor3', Fade = 'ImageTransparency' }
      end
      Util.dispose(image)
      local label2 = createLabel({
        Size = UDim2.fromScale(1, 1),
        Text = fallbackText,
        TextSize = 18,
        TextColor3 = Theme.Muted,
        TextXAlignment = Enum.TextXAlignment.Center,
        TextTruncate = Enum.TextTruncate.None,
        Rotation = offset,
        Parent = button,
      })
      return button, { Object = label2, Color = 'TextColor3', Fade = 'TextTransparency' }
    end
    local function animate(entry, color, fade, duration)
      tween(entry.Object, { [entry.Color] = color, [entry.Fade] = fade }, duration)
    end
    local orderList: DynamicState = {}
    local list = {}
    local list2 = {}
    local dragged = nil
    local moveItem, current
    local function compute(index)
      return 1 + (index - 1) * rowStep
    end
    local function refresh()
      local data = {}
      for index, item in ipairs(list) do
        data[index] = item.Value
      end
      return data
    end
    local function animate2(animated)
      local count = #list
      for index, item in ipairs(list) do
        item.Index.Text = tostring(index)
        if item ~= dragged then
          tween(
            item.Frame,
            { Position = UDim2.fromOffset(3, compute(index)) },
            animated and 0 or 0.22,
            Enum.EasingStyle.Quint
          )
        end
        if item.UpIcon then
          tween(
            item.UpIcon.Object,
            { [item.UpIcon.Fade] = index == 1 and 0.7 or 0 },
            animated and 0 or 0.15
          )
          tween(
            item.DownIcon.Object,
            { [item.DownIcon.Fade] = index == count and 0.7 or 0 },
            animated and 0 or 0.15
          )
        end
      end
    end
    local function updateHeight()
      local count = #list
      local contentHeight = math.max(count, 1) * rowStep - rowGap + 2
      local amount2 = math.clamp(count, 1, amount)
      local viewHeight = amount2 * rowStep - rowGap + 2
      local flag3 = count > amount
      scroll.Size = UDim2.new(1, 0, 0, viewHeight)
      scroll.CanvasSize = UDim2.fromOffset(0, contentHeight)
      frame.Size = UDim2.new(1, flag3 and -8 or 0, 0, contentHeight)
      if not dragged then
        scroll.ScrollingEnabled = flag3
      end
      label.Visible = count == 0
      local amount3 = math.max(contentHeight - viewHeight, 0)
      if scroll.CanvasPosition.Y > amount3 then
        scroll.CanvasPosition = Vector2.new(0, amount3)
      end
    end
    local function commit(silent)
      orderList.Value = refresh()
      if not silent then
        safeCall(options.Callback, refresh())
      end
    end
    local function getScroller()
      if scroll.ScrollingEnabled then
        return scroll
      end
      return card:FindFirstAncestorWhichIsA('ScrollingFrame')
    end
    local function createFrame(item)
      local frame2 = create(
        'Frame',
        {
          Size = UDim2.new(1, -6, 0, rowHeight),
          BackgroundColor3 = Theme.Surface,
          BorderSizePixel = 0,
          Parent = frame,
        }
      )
      addCorner(frame2, UDim.new(0, 7))
      local state = { Value = item, Frame = frame2 }
      state.Stroke = addStroke(frame2)
      state.Scale = create('UIScale', { Parent = frame2 })
      local gripButton
      gripButton, state.GripIcon =
        createTextButton(frame2, 'grip-vertical', '=', 0, { Size = UDim2.new(0, gripWidth, 1, 0) })
      local counter = gripWidth
      state.Index = createLabel({
        Position = UDim2.fromOffset(counter, 0),
        Size = UDim2.new(0, 22, 1, 0),
        TextSize = 12,
        TextColor3 = Theme.Accent,
        TextTruncate = Enum.TextTruncate.None,
        Visible = flag,
        Parent = frame2,
      })
      if flag then
        counter = counter + (22)
      end
      local rightInset = flag2 and actionWidth * 2 + 8 or 10
      state.Text = createLabel({
        Position = UDim2.fromOffset(counter, 0),
        Size = UDim2.new(1, -(counter + rightInset), 1, 0),
        Text = tostring(item),
        TextSize = 13,
        Parent = frame2,
      })
      local list3 = {}
      if flag2 then
        local upButton, downButton
        upButton, state.UpIcon = createTextButton(
          frame2,
          'chevron-up',
          '\226\128\186',
          -90,
          {
            AnchorPoint = Vector2.new(1, 0),
            Position = UDim2.new(1, -(actionWidth + 6), 0, 0),
            Size = UDim2.new(0, actionWidth, 1, 0),
          }
        )
        downButton, state.DownIcon = createTextButton(
          frame2,
          'chevron-down',
          '\226\128\186',
          90,
          {
            AnchorPoint = Vector2.new(1, 0),
            Position = UDim2.new(1, -4, 0, 0),
            Size = UDim2.new(0, actionWidth, 1, 0),
          }
        )
        for key, item2 in pairs({ [upButton] = -1, [downButton] = 1 }) do
          local upIcon = item2 < 0 and state.UpIcon or state.DownIcon
          local isTap = createTapGuard(key, getScroller)
          key.MouseEnter:Connect(function()
            if not isTouchInput() then
              tween(upIcon.Object, { [upIcon.Color] = Theme.Accent }, 0.12)
            end
          end)
          key.MouseLeave:Connect(function()
            tween(upIcon.Object, { [upIcon.Color] = Theme.Muted }, 0.2)
          end)
          key.MouseButton1Click:Connect(function()
            if isTap() then
              moveItem(state, item2)
            end
          end)
          table.insert(list3, key)
        end
      end
      gripButton.InputBegan:Connect(function(input)
        if isPressInput(input) then
          current(state)
        end
      end)
      frame2.InputBegan:Connect(function(input)
        if input.UserInputType ~= Enum.UserInputType.MouseButton1 then
          return
        end
        local mouse = getMousePosition()
        for index, item2 in ipairs(list3) do
          if isPointInside(mouse, item2) then
            return
          end
        end
        current(state)
      end)
      frame2.MouseEnter:Connect(function()
        if not isTouchInput() and state ~= dragged then
          tween(state.Stroke, { Color = Theme.StrokeHover }, 0.12)
          animate(state.GripIcon, Theme.Text, 0, 0.12)
        end
      end)
      frame2.MouseLeave:Connect(function()
        if state ~= dragged then
          tween(state.Stroke, { Color = Theme.Stroke }, 0.25)
          animate(state.GripIcon, Theme.Muted, 0, 0.25)
        end
      end)
      return state
    end
    local function clear(list3)
      local map = {}
      for index, item in ipairs(list) do
        map[item.Value] = map[item.Value] or {}
        table.insert(map[item.Value], item)
      end
      local data = {}
      for index, item in ipairs(list3) do
        local entry = map[item]
        local removed = entry and table.remove(entry, 1)
        if not removed then
          removed = createFrame(item)
          removed.Frame.Position = UDim2.fromOffset(3, compute(index))
        end
        data[index] = removed
      end
      for key, entry in pairs(map) do
        for index, entry2 in ipairs(entry) do
          Util.dispose(entry2.Frame)
        end
      end
      list = data
    end
    local function compute2(list3, reference)
      local data = {}
      for index, item in ipairs(list3) do
        data[item] = (data[item] or 0) + 1
      end
      local list4 = {}
      for index, item in ipairs({ reference, list3 }) do
        for index2, entry in ipairs(item) do
          if (data[entry] or 0) > 0 then
            data[entry] = data[entry] - (1)
            table.insert(list4, entry)
          end
        end
      end
      return list4
    end
    local function animate3(item)
      local top = compute(item) - 1
      local viewHeight = scroll.AbsoluteWindowSize.Y / window.Scale.Scale
      local y = scroll.CanvasPosition.Y
      if top < y then
        y = top
      elseif top + rowHeight + 2 > y + viewHeight then
        y = top + rowHeight + 2 - viewHeight
      end
      if y ~= scroll.CanvasPosition.Y then
        tween(scroll, { CanvasPosition = Vector2.new(0, math.max(y, 0)) }, 0.2)
      end
    end
    function moveItem(item, step)
      if dragged then
        return
      end
      local index = table.find(list, item)
      local newIndex = index and index + step
      if not newIndex or newIndex < 1 or newIndex > #list then
        return
      end
      list[index], list[newIndex] = list[newIndex], list[index]
      animate2(false)
      tween(item.Stroke, { Color = Theme.Accent }, 0.08)
      task.delay(0.18, function()
        if item ~= dragged then
          tween(item.Stroke, { Color = Theme.Stroke }, 0.3)
        end
      end)
      animate3(newIndex)
      commit(false)
    end
    local dragOffset, pointer = 0, nil
    local snapshot, stopRender, stopRelease = nil, nil, nil
    local function getIndexAt(vector)
      local scale = window.Scale.Scale
      local position = (vector.Y - dragOffset - scroll.AbsolutePosition.Y) / scale
        + scroll.CanvasPosition.Y
      position = math.clamp(position, compute(1), compute(#list))
      dragged.Frame.Position = UDim2.fromOffset(3, position)
      local amount2 = math.clamp(math.floor((position - 1) / rowStep + 0.5) + 1, 1, #list)
      local index = table.find(list, dragged)
      if index ~= amount2 then
        table.remove(list, index)
        table.insert(list, amount2, dragged)
        animate2(false)
      end
    end
    local function onInput(input)
      if not dragged or not pointer then
        return
      end
      local scale = window.Scale.Scale
      local y = scroll.AbsolutePosition.Y
      local size = y + scroll.AbsoluteSize.Y
      local edge = rowHeight * scale
      local scrollSpeed = 0
      if pointer.Y < y + edge then
        scrollSpeed = -(y + edge - pointer.Y) / edge
      elseif pointer.Y > size - edge then
        scrollSpeed = (pointer.Y - (size - edge)) / edge
      end
      if scrollSpeed == 0 then
        return
      end
      local amount2 = math.max(scroll.CanvasSize.Y.Offset - scroll.AbsoluteWindowSize.Y / scale, 0)
      local amount3 = math.clamp(
        scroll.CanvasPosition.Y + math.clamp(scrollSpeed, -1.5, 1.5) * 360 * input,
        0,
        amount2
      )
      if amount3 ~= scroll.CanvasPosition.Y then
        scroll.CanvasPosition = Vector2.new(0, amount3)
        getIndexAt(pointer)
      end
    end
    function current(item)
      if dragged or #list < 2 or orderList._destroyed then
        return
      end
      dragged = item
      snapshot = table.clone(list)
      pointer = getMousePosition()
      dragOffset = pointer.Y - item.Frame.AbsolutePosition.Y
      item.Frame.ZIndex = 5
      tween(item.Frame, { BackgroundColor3 = Theme.Surface3 }, 0.12)
      tween(item.Stroke, { Color = Theme.Accent }, 0.12)
      tween(item.Scale, { Scale = 1.02 }, 0.18, Enum.EasingStyle.Back)
      animate(item.GripIcon, Theme.Accent, 0, 0.12)
      scroll.ScrollingEnabled = false
      local ancestor = card:FindFirstAncestorWhichIsA('ScrollingFrame')
      if ancestor and ancestor.ScrollingEnabled then
        stopRelease = ancestor
        ancestor.ScrollingEnabled = false
      end
      stopRender = window:_listen('Render', onInput)
    end
    local function animate4(arg)
      local droppedItem = dragged
      if not droppedItem then
        return
      end
      dragged = nil
      pointer = nil
      if stopRender then
        stopRender()
        stopRender = nil
      end
      if stopRelease then
        stopRelease.ScrollingEnabled = true
        stopRelease = nil
      end
      tween(droppedItem.Frame, { BackgroundColor3 = Theme.Surface }, 0.2)
      tween(droppedItem.Stroke, { Color = Theme.Stroke }, 0.25)
      tween(droppedItem.Scale, { Scale = 1 }, 0.2)
      animate(droppedItem.GripIcon, Theme.Muted, 0, 0.25)
      task.delay(0.22, function()
        if droppedItem ~= dragged then
          droppedItem.Frame.ZIndex = 1
        end
      end)
      animate2(false)
      updateHeight()
      for index, item in ipairs(list) do
        if snapshot[index] ~= item then
          commit(arg)
          break
        end
      end
    end
    window:_listen('Changed', function(input)
      if dragged and isMoveInput(input) then
        pointer = getMousePosition()
        getIndexAt(pointer)
      end
    end, orderList)
    window:_listen('Ended', function(input)
      if dragged and isPressInput(input) then
        animate4(false)
      end
    end, orderList)
    table.insert(orderList._listeners, function()
      animate4(true)
    end)
    orderList._onHide = function()
      animate4(false)
    end
    function orderList:Set(values, silent)
      if type(values) ~= 'table' then
        return
      end
      animate4(true)
      list2 = table.clone(values)
      clear(compute2(refresh(), list2))
      animate2(false)
      updateHeight()
      commit(silent)
    end
    function orderList:Get()
      return refresh()
    end
    function orderList:Refresh(values, keepOrder, silent)
      animate4(true)
      values = type(values) == 'table' and table.clone(values) or {}
      if keepOrder ~= false then
        values = compute2(values, orderList:_saveValue())
      else
        list2 = {}
      end
      clear(values)
      animate2(false)
      updateHeight()
      commit(silent)
    end
    function orderList:_saveValue()
      local result = refresh()
      local data = {}
      for index, resultItem in ipairs(result) do
        data[resultItem] = (data[resultItem] or 0) + 1
      end
      for index, item in ipairs(list2) do
        if (data[item] or 0) > 0 then
          data[item] = data[item] - (1)
        else
          table.insert(result, item)
        end
      end
      return result
    end
    clear(type(options.Items) == 'table' and options.Items or {})
    animate2(true)
    updateHeight()
    orderList.Value = refresh()
    return registerControl(self, options, orderList, card, 'OrderList')
  end
  for key, item in pairs(table.clone(Container)) do
    if type(item) == 'function' and key:sub(1, 1) ~= '_' and key:sub(1, 6) ~= 'Create' then
      Container['Create' .. key] = item
    end
  end

  ------------------------------------------------------------------------------
  -- EXECUTOR / GAME INFO
  ------------------------------------------------------------------------------
  -- getExecutorName(): Returns the detected executor name.
  local function getExecutorName()
    local executor
    pcall(function()
      if typeof(identifyexecutor) == 'function' then
        executor = (identifyexecutor())
      elseif typeof(getexecutorname) == 'function' then
        executor = getexecutorname()
      end
    end)
    if type(executor) == 'string' and #executor > 0 then
      return executor
    end
    return RunService:IsStudio() and 'Studio' or 'Unknown'
  end
  -- isExecutorSupported(options): Checks the executor against options.SupportedExecutors.
  local function isExecutorSupported(options)
    local executorName = getExecutorName()
    local supportedExecutors = options.SupportedExecutors
    if type(supportedExecutors) == 'table' then
      local text = string.lower(executorName)
      for index, supportedExecutor in ipairs(supportedExecutors) do
        if string.find(text, string.lower(tostring(supportedExecutor)), 1, true) then
          return executorName, true, 'Your executor is supported and fully compatible.'
        end
      end
      return executorName, false, 'Not on the supported list. Some features may not work.'
    end
    local list = {
      { 'writefile', writefile },
      { 'readfile', readfile },
      { 'getcustomasset', getcustomasset },
      { 'setclipboard', setclipboard or toclipboard },
      { 'request', request or http_request or (syn and syn.request) },
    }
    local list2 = {}
    for index, item in ipairs(list) do
      if type(item[2]) ~= 'function' then
        table.insert(list2, item[1])
      end
    end
    if #list2 == 0 then
      return executorName, true, 'Your executor is supported and fully compatible.'
    end
    return executorName,
      false,
      'Missing ' .. table.concat(list2, ', ') .. '. Some features may not work.'
  end
  local UnsupportedStore = {}
  function UnsupportedStore.Path(folder)
    return tostring(folder) .. '/unsupported_skip.txt'
  end
  function UnsupportedStore.Available()
    return type(writefile) == 'function'
      and type(readfile) == 'function'
      and type(isfile) == 'function'
  end
  function UnsupportedStore.Saved(folder, key)
    if not UnsupportedStore.Available() then
      return false
    end
    local path = UnsupportedStore.Path(folder)
    local ok, result = pcall(function()
      return isfile(path) and readfile(path) or nil
    end)
    return ok and result == key
  end
  function UnsupportedStore.Write(folder, path, contents)
    if not UnsupportedStore.Available() then
      return false
    end
    return pcall(function()
      if type(isfolder) == 'function' and type(makefolder) == 'function' then
        local text = ''
        for match in tostring(folder):gmatch('[^/\\]+') do
          text = text == '' and match or text .. '/' .. match
          if not isfolder(text) then
            makefolder(text)
          end
        end
      end
      writefile(path, contents)
    end)
  end
  function UnsupportedStore.Save(folder, contents)
    return UnsupportedStore.Write(folder, UnsupportedStore.Path(folder), contents)
  end
  function UnsupportedStore.DisclaimerKey(gui)
    if gui.Id ~= nil then
      return (tostring(gui.Id):gsub('[\r\n]', ' '))
    end
    local text = tostring(gui.Title) .. '\0' .. tostring(gui.Text)
    local hash = 5381
    for i = 1, #text do
      hash = (hash * 33 + text:byte(i)) % 4294967296
    end
    return string.format('%08x', hash)
  end
  function UnsupportedStore.DisclaimerAccepted(folder, key)
    if not UnsupportedStore.Available() then
      return false
    end
    local text = tostring(folder) .. '/disclaimers.txt'
    local ok, result = pcall(function()
      return isfile(text) and readfile(text) or ''
    end)
    if not ok or type(result) ~= 'string' then
      return false
    end
    for match in result:gmatch('[^\r\n]+') do
      if match == key then
        return true
      end
    end
    return false
  end
  function UnsupportedStore.AcceptDisclaimer(folder, key)
    if UnsupportedStore.DisclaimerAccepted(folder, key) then
      return true
    end
    local text = tostring(folder) .. '/disclaimers.txt'
    local ok, result = pcall(function()
      return isfile(text) and readfile(text) or ''
    end)
    result = ok and type(result) == 'string' and result or ''
    if result ~= '' and not result:match('\n$') then
      result = result .. ('\n')
    end
    return UnsupportedStore.Write(folder, text, result .. key .. '\n')
  end
  local placeInfo = nil
  -- getPlaceInfo(): Cached MarketplaceService info for the current place.
  local function getPlaceInfo()
    if placeInfo == nil then
      local ok, result = pcall(function()
        return MarketplaceService:GetProductInfo(game.PlaceId)
      end)
      placeInfo = ok and type(result) == 'table' and result or false
    end
    return placeInfo or nil
  end
  -- getGameName(): Name of the current game.
  local function getGameName()
    local placeInfo2 = getPlaceInfo()
    if placeInfo2 and placeInfo2.Name then
      return placeInfo2.Name
    end
    return RunService:IsStudio() and 'Studio' or 'Unknown game'
  end
  local countryNames = {
    US = 'United States',
    GB = 'United Kingdom',
    DE = 'Germany',
    FR = 'France',
    NL = 'Netherlands',
    SG = 'Singapore',
    JP = 'Japan',
    AU = 'Australia',
    BR = 'Brazil',
    IN = 'India',
    HK = 'Hong Kong',
    CA = 'Canada',
  }
  -- fetchPublicIpInfo(onResult): Fetches region info over HTTP for the home tab.
  local function fetchPublicIpInfo(onResult)
    task.spawn(function()
      local request2 = request or http_request or (syn and syn.request) or (http and http.request)
      local text
      if type(request2) == 'function' then
        pcall(function()
          local result = request2({ Url = 'https://ipinfo.io/json', Method = 'GET' })
          local body = type(result) == 'table' and (result.Body or result.body) or nil
          if type(body) == 'string' then
            local decoded = HttpService:JSONDecode(body)
            if type(decoded) == 'table' and decoded.country then
              local entry = countryNames[decoded.country] or decoded.country
              text = decoded.city and (decoded.city .. ', ' .. entry) or entry
            end
          end
        end)
      end
      onResult(text or 'Unavailable')
    end)
  end
  local notificationColors = setmetatable({}, {
    __index = function(_self, kind)
      if kind == 'Success' or kind == 'Warning' or kind == 'Error' then
        return Theme[kind]
      end
      return nil
    end,
  })

  ------------------------------------------------------------------------------
  -- WINDOW
  ------------------------------------------------------------------------------
  local Window: DynamicState = {}
  Window.__index = Window

  ------------------------------------------------------------------------------
  -- WINDOW CONSTRUCTOR  (Library:Window / Library.CreateWindow)
  ------------------------------------------------------------------------------
  -- Library.Window(_self, options): Creates the main window. Options: Title, Subtitle, Icon, Keybind, Size, Theme, DefaultTheme, Background, Backdrop, Home, Profile, Search, ConfigurationSaving, ToggleButton, ...
  function Library.Window(_self, options)
    if options == nil and _self ~= Library then options = _self end
    LocalPlayer = LocalPlayer or Players.LocalPlayer
    if not LocalPlayer then error('Darksoul UI needs to run on the client', 2) end
    options = normalizeOptions(
      options,
      { Name = 'Title', LoadingSubtitle = 'Subtitle', ToggleUIKeybind = 'Keybind' }
    )
    options.Keybind = Util.key(options.Keybind, Enum.KeyCode.RightControl)
    if typeof(options.Size) == 'Vector2' then
      options.Size = UDim2.fromOffset(options.Size.X, options.Size.Y)
    elseif typeof(options.Size) ~= 'UDim2' then
      options.Size = nil
    end
    local size = options.Size or UDim2.fromOffset(760, 520)
    local keybind = options.Keybind
    local proxy = setmetatable(
      {
        Tabs = {},
        CurrentTab = nil,
        Open = true,
        Keybind = keybind,
        _connections = {},
        _controls = {},
        Flags = {},
        _ownedControls = {},
        _themeHooks = {},
        _inputListeners = { Began = {}, Changed = {}, Ended = {}, Render = {} },
        _dispatching = {}, _viewports = {}, _accessItems = {}, _keyInputs = {},
        _scaleControls = {}, _presetControls = {}, _snowControls = {}, _accessVersion = 0,
        _destroyed = false,
        _identity = { Names = {}, Avatars = {} },
        _pinned = {},
        Minimized = false,
        _hideName = false,
        _hideAvatar = false,
        Title = options.Title or 'Darksoul UI',
        _logoIcon = options.Icon or Assets.Logo,
        _sessionStart = os.clock(),
        _islandLocked = options.IslandDraggable == false,
      },
      Window
    )
    local configurationSaving = type(options.ConfigurationSaving) == 'table'
        and options.ConfigurationSaving
      or {}
    proxy.ConfigFolder = configurationSaving.FolderName or 'DarksoulUI'
    if not Util.validFolder(proxy.ConfigFolder) then error('Invalid configuration folder', 2) end
    proxy.ConfigName = configurationSaving.FileName
    proxy._configListeners = {}
    proxy._pendingFlags = {}
    proxy._keySystem = type(options.KeySystem) == 'table' and options.KeySystem or {}
    proxy._credits = options.Credits
    proxy._grants = {}
    proxy._premium = false
    local defaultTheme = options.DefaultTheme or options.Theme
    if defaultTheme ~= nil then
      Library.DefaultTheme = defaultTheme
    end
    local saved = proxy:_readConfigSettings()
    proxy:_applyDefaultTheme()
    if type(saved.Preset) == 'string' and Library.ThemePresets[saved.Preset] then
      Library:SetTheme(saved.Preset, true)
    end
    proxy._uiScale = math.clamp(Util.finite(saved.UIScale, Util.finite(options.UIScale, 1)), 0.6, 1.5)
    proxy._adaptive = options.AdaptiveSize ~= false
    if type(saved.AdaptiveSize) == 'boolean' then proxy._adaptive = saved.AdaptiveSize end
    proxy._snowEnabled = saved.ChristmasSnow ~= false and options.ChristmasSnow ~= false
    proxy.UIScale = proxy._uiScale
    if options.Density ~= nil then
      Library:SetDensity(options.Density)
    end
    if options.CornerRadius ~= nil then
      Library:SetCornerRadius(options.CornerRadius, true)
    end
    -- Listeners are copied only if a callback mutates its own dispatch list.
    local function compute(eventName)
      return function(...)
        local listeners = proxy._inputListeners[eventName]
        if #listeners == 0 or proxy._destroyed then return end
        proxy._dispatching[listeners] = (proxy._dispatching[listeners] or 0) + 1
        for _, fn in ipairs(listeners) do
          if proxy._destroyed then break end
          safeCall(fn, ...)
        end
        local depth = proxy._dispatching[listeners] - 1
        proxy._dispatching[listeners] = depth > 0 and depth or nil
      end
    end
    proxy._renderDispatch = compute('Render')
    table.insert(proxy._connections, UserInputService.InputBegan:Connect(compute('Began')))
    table.insert(proxy._connections, UserInputService.InputChanged:Connect(compute('Changed')))
    table.insert(proxy._connections, UserInputService.InputEnded:Connect(compute('Ended')))
    local gui = create(
      'ScreenGui',
      {
        Name = options.Name or 'DarksoulUI',
        IgnoreGuiInset = true,
        ResetOnSpawn = false,
        DisplayOrder = 999,
        ZIndexBehavior = Enum.ZIndexBehavior.Sibling,
      }
    )
    -- Release connections if Roblox removes the ScreenGui outside Window:Destroy().
    table.insert(proxy._connections, gui.Destroying:Connect(function()
      if not proxy._destroyed then
        proxy._externalDestroy = true
        proxy:Destroy()
      end
    end))
    proxy.Gui = gui
    local window = create(
      'Frame',
      {
        Name = 'Window',
        Visible = false,
        AnchorPoint = Vector2.new(0.5, 0.5),
        Position = UDim2.fromScale(0.5, 0.5),
        Size = size,
        BackgroundTransparency = 1,
        Parent = gui,
      }
    )
    proxy.Root = window
    local scale = create('UIScale', { Parent = window })
    proxy.Scale = scale
    local image = create(
      'ImageLabel',
      {
        Position = UDim2.fromOffset(-25, -25),
        Size = UDim2.new(1, 50, 1, 50),
        BackgroundTransparency = 1,
        Image = Assets.Shadow,
        ImageColor3 = Color3.new(0, 0, 0),
        ImageTransparency = 0.6,
        ScaleType = Enum.ScaleType.Slice,
        SliceCenter = Rect.new(49, 49, 450, 450),
        Parent = window,
      }
    )
    proxy.Shadow = image
    proxy._shadowRest = 0.6
    proxy._skipIntroFade = options.IntroFade == false or (options.IntroFade == nil and isTouchDevice)
    local fader = create(
      'CanvasGroup',
      {
        Name = 'Fader',
        Visible = false,
        Size = UDim2.fromScale(1, 1),
        BackgroundTransparency = 1,
        GroupTransparency = 1,
        ZIndex = 2,
        Parent = window,
      }
    )
    proxy._fader = fader
    proxy._bodyAlpha = proxy._skipIntroFade and 0 or 1
    local body = create(
      'Frame',
      {
        Name = 'Body',
        Size = UDim2.fromScale(1, 1),
        BackgroundColor3 = Theme.Background,
        BorderSizePixel = 0,
        ClipsDescendants = true,
        ZIndex = 2,
        Parent = window,
      }
    )
    proxy.Body = body
    addCorner(body, UDim.new(0, 10))
    proxy.BodyStroke = addStroke(body, Theme.Stroke)
    createTopHighlight(body)
    proxy._backgroundImage = create(
      'ImageLabel',
      {
        Name = 'BackgroundImage',
        Size = UDim2.fromScale(1, 1),
        BackgroundTransparency = 1,
        ScaleType = Enum.ScaleType.Crop,
        ImageTransparency = 1,
        Visible = false,
        ZIndex = 0,
        Parent = body,
      }
    )
    addCorner(proxy._backgroundImage, UDim.new(0, 10))
    proxy.BackgroundTransparency =
      math.clamp(tonumber(options.BackgroundTransparency) or 0.35, 0, 1)
    proxy._backgroundGeneration = 0
    local sidebar = create(
      'Frame',
      {
        Name = 'Sidebar',
        Size = UDim2.new(0, SIDEBAR_WIDTH, 1, 0),
        BackgroundTransparency = 1,
        BorderSizePixel = 0,
        ClipsDescendants = true,
        Parent = body,
      }
    )
    proxy.Sidebar = sidebar
    local fill = create(
      'Frame',
      {
        Name = 'Fill',
        Size = UDim2.new(1, 24, 1, 0),
        BackgroundColor3 = Theme.Surface,
        BorderSizePixel = 0,
        ZIndex = 0,
        Parent = sidebar,
      }
    )
    addCorner(fill, UDim.new(0, 10))
    proxy.SidebarFill = fill
    create(
      'Frame',
      {
        Name = 'Divider',
        AnchorPoint = Vector2.new(1, 0),
        Position = UDim2.fromScale(1, 0),
        Size = UDim2.new(0, 1, 1, 0),
        BackgroundColor3 = Theme.Stroke,
        BorderSizePixel = 0,
        ZIndex = 2,
        Parent = sidebar,
      }
    )
    local header = create(
      'Frame',
      { Name = 'Header', Size = UDim2.new(1, 0, 0, HEADER_HEIGHT), BackgroundTransparency = 1, Parent = sidebar }
    )
    local image2 = create(
      'ImageLabel',
      {
        AnchorPoint = Vector2.new(0, 0.5),
        Position = UDim2.new(0, 14, 0.5, 0),
        Size = UDim2.fromOffset(32, 32),
        BackgroundTransparency = 1,
        Image = '',
        ImageColor3 = Theme.Accent,
        ScaleType = Enum.ScaleType.Fit,
        Parent = header,
      }
    )
    setIcon(image2, options.Icon or Assets.Logo, true)
    local version = options.Version or options.Subtitle
    proxy._brandTitle = createLabel({
      Position = UDim2.new(0, 56, 0.5, version and -15 or -9),
      Size = UDim2.new(1, -68, 0, 18),
      Text = proxy.Title,
      TextSize = 14,
      FontFace = Fonts.Bold,
      Parent = header,
    })
    if version then
      proxy._brandVersion = createLabel({
        Position = UDim2.new(0, 56, 0.5, 3),
        Size = UDim2.new(1, -68, 0, 14),
        Text = tostring(version),
        TextSize = 11,
        FontFace = Fonts.Regular,
        TextColor3 = Theme.Muted,
        Parent = header,
      })
    end
    local flag = options.Profile ~= false
    local tabs = create(
      'ScrollingFrame',
      {
        Name = 'Tabs',
        Position = UDim2.fromOffset(0, HEADER_HEIGHT),
        Size = UDim2.new(1, 0, 1, -(HEADER_HEIGHT + (flag and FOOTER_HEIGHT + 4 or 12))),
        BackgroundTransparency = 1,
        BorderSizePixel = 0,
        ScrollBarThickness = 0,
        ScrollingDirection = Enum.ScrollingDirection.Y,
        AutomaticCanvasSize = Enum.AutomaticSize.Y,
        CanvasSize = UDim2.new(),
        Parent = sidebar,
      }
    )
    proxy.TabList = tabs
    local frame = create(
      'Frame',
      {
        Position = UDim2.fromOffset(8, 2),
        Size = UDim2.new(1, -16, 0, TAB_HEIGHT),
        BackgroundColor3 = Theme.Surface3,
        BackgroundTransparency = 0.35,
        BorderSizePixel = 0,
        Visible = false,
        Parent = tabs,
      }
    )
    addCorner(frame, UDim.new(0, 7))
    local frame2 = create(
      'Frame',
      {
        AnchorPoint = Vector2.new(0, 0.5),
        Position = UDim2.new(0, 0, 0.5, 0),
        Size = UDim2.fromOffset(2, 14),
        BackgroundColor3 = Theme.Accent,
        Visible = false,
        BorderSizePixel = 0,
        Parent = frame,
      }
    )
    addCorner(frame2, UDim.new(1, 0))
    proxy._indicatorPill = frame2
    proxy.Indicator = frame
    local stack = create(
      'Frame',
      {
        Name = 'Stack',
        Position = UDim2.fromOffset(8, 2),
        Size = UDim2.new(1, -16, 0, 0),
        AutomaticSize = Enum.AutomaticSize.Y,
        BackgroundTransparency = 1,
        ZIndex = 2,
        Parent = tabs,
      }
    )
    create(
      'UIListLayout',
      { SortOrder = Enum.SortOrder.LayoutOrder, Padding = UDim.new(0, 2), Parent = stack }
    )
    proxy._tabStack = stack
    proxy:_overflowHint(sidebar, tabs, stack, true, Theme.Surface)
    if flag then
      proxy:_buildProfile(sidebar)
    end
    local content = create(
      'Frame',
      {
        Name = 'Content',
        Position = UDim2.fromOffset(SIDEBAR_WIDTH + 1, 0),
        Size = UDim2.new(1, -(SIDEBAR_WIDTH + 1), 1, 0),
        BackgroundTransparency = 1,
        ClipsDescendants = true,
        Parent = body,
      }
    )
    proxy.Content = content
    -- Credit line shown in the bottom-right corner of every page.
    proxy._credit = createLabel({
      Name = 'Credit',
      AnchorPoint = Vector2.new(1, 1),
      Position = UDim2.new(1, -12, 1, -6),
      Size = UDim2.fromOffset(240, 14),
      Text = 'Library by Demon aka @greensoul8410',
      TextSize = 10,
      TextColor3 = Theme.Muted,
      TextTransparency = 0.35,
      TextXAlignment = Enum.TextXAlignment.Right,
      Active = false,
      ZIndex = 100,
      Parent = body,
    })
    proxy:_sidebarResize(sidebar, tonumber(options.SidebarWidth) or SIDEBAR_WIDTH)
    proxy._outLayer = create(
      'CanvasGroup',
      {
        Name = 'TransitionOut',
        Size = UDim2.fromScale(1, 1),
        BackgroundTransparency = 1,
        Visible = false,
        ZIndex = 2,
        Parent = content,
      }
    )
    proxy._inLayer = create(
      'CanvasGroup',
      {
        Name = 'TransitionIn',
        Size = UDim2.fromScale(1, 1),
        BackgroundTransparency = 1,
        Visible = false,
        ZIndex = 3,
        Parent = content,
      }
    )
    local button = create(
      'TextButton',
      {
        AnchorPoint = Vector2.new(1, 0),
        Position = UDim2.new(1, -14, 0, 14),
        Size = UDim2.fromOffset(34, 34),
        BackgroundColor3 = Theme.Surface2,
        BackgroundTransparency = 1,
        Text = '',
        AutoButtonColor = false,
        ZIndex = 5,
        Parent = content,
      }
    )
    button:SetAttribute('NoDrag', true)
    local image3 = create(
      'ImageLabel',
      {
        AnchorPoint = Vector2.new(0.5, 0.5),
        Position = UDim2.fromScale(0.5, 0.5),
        Size = UDim2.fromOffset(20, 20),
        BackgroundTransparency = 1,
        ImageColor3 = Theme.Muted,
        ScaleType = Enum.ScaleType.Fit,
        Parent = button,
      }
    )
    setIcon(image3, 'minimize-2')
    if image3.Image == '' then
      local fallback = createLabel({ Size = UDim2.fromScale(1, 1), Text = utf8.char(0x2212),
        FontFace = Fonts.Bold, TextSize = 20, TextXAlignment = Enum.TextXAlignment.Center,
        TextColor3 = Theme.Muted, Parent = button })
      image3:GetPropertyChangedSignal('Image'):Connect(function()
        fallback.Visible = image3.Image == ''
      end)
    end
    button.MouseEnter:Connect(function()
      tween(
        image3,
        { ImageColor3 = Theme.Text, Size = UDim2.fromOffset(18, 18) },
        0.2,
        Enum.EasingStyle.Quint
      )
    end)
    button.MouseLeave:Connect(function()
      tween(
        image3,
        { ImageColor3 = Theme.Muted, Size = UDim2.fromOffset(20, 20) },
        0.25,
        Enum.EasingStyle.Quint
      )
    end)
    button.MouseButton1Click:Connect(function()
      proxy:Minimize()
    end)
    proxy.MinimizeButton = button
    if options.Search ~= false then
      proxy:_buildSearch(content)
    end
    proxy:_creditsButton(content)
    local notifications = create(
      'Frame',
      {
        Name = 'Notifications',
        AnchorPoint = Vector2.new(1, 1),
        Position = UDim2.new(1, -20, 1, -20),
        Size = UDim2.new(0, 280, 1, -40),
        BackgroundTransparency = 1,
        Parent = gui,
      }
    )
    proxy._toastScale = create('UIScale', { Parent = notifications })
    local function onSignal()
      local factor = math.min(proxy._fitScale or 1, math.max(0.05, (gui.AbsoluteSize.X - 40) / 280))
      proxy._toastScale.Scale = factor
      notifications.Size = UDim2.fromOffset(280, math.max(1, (gui.AbsoluteSize.Y - 40) / factor))
    end
    proxy._fitToasts = onSignal
    onSignal()
    table.insert(proxy._connections, gui:GetPropertyChangedSignal('AbsoluteSize'):Connect(onSignal))
    create(
      'UIListLayout',
      {
        SortOrder = Enum.SortOrder.LayoutOrder,
        VerticalAlignment = Enum.VerticalAlignment.Bottom,
        Padding = UDim.new(0, 4),
        Parent = notifications,
      }
    )
    proxy.NotifyHolder = notifications
    proxy._notifyOrder = 0
    proxy._toasts = {}
    proxy.MaxNotifications = math.clamp(math.floor(Util.finite(options.MaxNotifications, 4)), 1, 50)
    proxy._controlsDirty = true
    table.insert(
      proxy._connections,
      body.DescendantAdded:Connect(function()
        proxy._controlsDirty = true
      end)
    )
    table.insert(
      proxy._connections,
      body.DescendantRemoving:Connect(function()
        proxy._controlsDirty = true
      end)
    )
    proxy._statusFPS = Util.fpsMeter()
    proxy:SetDragStyle(options.DragStyle or (options.DragSkeleton == false and 'Off' or 'Outline'))
    proxy:SetIslandStyle(options.IslandStyle)
    if options.Transparent then
      proxy:SetTransparent(true)
    end
    if options.Background then
      task.spawn(proxy.SetBackground, proxy, options.Background)
    end
    proxy:_enableDrag()
    local minSize = typeof(options.MinSize) == 'Vector2' and options.MinSize or Vector2.new(480, 360)
    minSize = Vector2.new(math.max(1, minSize.X), math.max(1, minSize.Y))
    if typeof(options.MaxSize) == 'Vector2' then
      proxy.MaxSize = Vector2.new(math.max(minSize.X, options.MaxSize.X), math.max(minSize.Y, options.MaxSize.Y))
    end
    proxy.KeepOnScreen = options.KeepOnScreen ~= false
    proxy:_enableResize(minSize)
    if size.X.Scale == 0 and size.Y.Scale == 0 then
      local maximum = proxy.MaxSize or Vector2.new(math.huge, math.huge)
      window.Size = UDim2.fromOffset(math.clamp(size.X.Offset, minSize.X, maximum.X),
        math.clamp(size.Y.Offset, minSize.Y, maximum.Y))
    end
    if options.SaveSize ~= false then
      local proxy2 = proxy
      local state = { _type = 'WindowSize', _listeners = {} }
      function state:Get()
        local size2 = proxy2:GetSize()
        return { Width = size2.X, Height = size2.Y }
      end
      function state:Set(value)
        if type(value) == 'table' and tonumber(value.Width) and tonumber(value.Height) then
          proxy2:SetSize(Vector2.new(tonumber(value.Width), tonumber(value.Height)))
        end
      end
      local saveSize = type(options.SaveSize) == 'string' and options.SaveSize or '__WindowSize'
      Library.Flags[saveSize] = state
      proxy:_flagCreated(saveSize, state)
    end
    table.insert(
      proxy._connections,
      UserInputService.InputBegan:Connect(function(input, gameProcessed)
        if gameProcessed or UserInputService:GetFocusedTextBox() then
          return
        end
        if
          input.UserInputType == Enum.UserInputType.Keyboard and
          (input.KeyCode == proxy.Keybind or (proxy.Keybind == Enum.KeyCode.RightControl
            and input.KeyCode == Enum.KeyCode.LeftControl))
        then
          task.defer(function()
            local flag2 = proxy._consumedKey == input.KeyCode
              and os.clock() - (proxy._consumedAt or 0) < 0.2
            proxy._consumedKey = nil
            if not flag2 and not proxy._destroyed then
              proxy:Toggle()
            end
          end)
        end
      end)
    )
    pcall(function()
      if typeof(syn) == 'table' and typeof(syn.protect_gui) == 'function' then
        syn.protect_gui(gui)
      end
    end)
    local mounted, reason = pcall(function()
      gui.Parent = options.Parent or getGuiParent()
    end)
    if not mounted or not gui.Parent then
      proxy:Destroy()
      error('Darksoul UI could not attach the window: ' .. tostring(reason or 'no GUI parent'), 2)
    end
    scale.Scale = 1
    image.ImageTransparency = 1
    proxy.BodyStroke.Transparency = 1
    window.Visible = false
    proxy:_fitToScreen(true)
    scale.Scale = proxy._fitScale * 0.97
    table.insert(
      proxy._connections,
      gui:GetPropertyChangedSignal('AbsoluteSize'):Connect(function()
        proxy:_fitToScreen(true)
        proxy:_clampToScreen()
      end)
    )
    local toggleButton = options.ToggleButton
    if toggleButton == nil or toggleButton == true then
      toggleButton = {}
    end
    if type(toggleButton) == 'table' then
      proxy:_createToggleButton(toggleButton)
    end
    local hasToggleButton = proxy.ToggleButton ~= nil and proxy:_toggleButtonAllowed()
    if
      (options.OpenButton ~= nil and options.OpenButton ~= false)
      or (options.OpenButton == nil and isTouchDevice and not hasToggleButton)
    then
      proxy:_createOpenButton(type(options.OpenButton) == 'table' and options.OpenButton or {})
    end
    proxy:_fitExtras()
    if options.Backdrop ~= false then
      proxy:_buildBackdrop(type(options.Backdrop) == 'table' and options.Backdrop or {})
    end
    proxy._introStarted = false
    proxy._introDone = false
    table.insert(Library.Windows, proxy)
    if options.Home ~= false then
      safeCall(proxy._buildHome, proxy, type(options.Home) == 'table' and options.Home or {})
    end
    proxy:_loadKey()
    local loading = options.Loading
    if type(loading) == 'table' then
      options.LoadingDuration = loading.Duration or options.LoadingDuration
      options.LoadingText = loading.Text or loading.Subtitle or options.LoadingText
      options.LoadingSteps = loading.Steps or options.LoadingSteps
      options.LoadingTitle = loading.Title or options.LoadingTitle
      loading = loading.Enabled ~= false
    end
    local list = {}
    local unsupportedExecutor = options.UnsupportedExecutor
    if unsupportedExecutor ~= false then
      unsupportedExecutor = type(unsupportedExecutor) == 'table' and unsupportedExecutor or {}
      local supportedExecutors = options.SupportedExecutors
        or (type(options.Home) == 'table' and options.Home.SupportedExecutors or nil)
      local executorName, isSupported, current =
        isExecutorSupported({ SupportedExecutors = supportedExecutors })
      if not isSupported and not UnsupportedStore.Saved(proxy.ConfigFolder, executorName) then
        local flag2 = unsupportedExecutor.Block == true
        local configFolder = proxy.ConfigFolder
        table.insert(list, {
          Title = unsupportedExecutor.Title or 'Unsupported executor',
          Subtitle = executorName,
          Text = flag2 and ((unsupportedExecutor.Text or current) .. " This script can't run here.")
            or (unsupportedExecutor.Text or current),
          Icon = 'shield-alert',
          Color = Theme.Warning,
          ContinueText = 'Continue anyway',
          ExitText = 'Exit',
          Block = flag2,
          RememberText = "Don't ask again on this executor",
          Remember = function()
            UnsupportedStore.Save(configFolder, executorName)
          end,
        })
      end
    end
    local disclaimer = options.Disclaimer or options.Disclaimers
    if
      type(disclaimer) == 'string'
      or (type(disclaimer) == 'table' and (disclaimer.Title ~= nil or disclaimer.Text ~= nil))
    then
      disclaimer = { disclaimer }
    end
    if type(disclaimer) == 'table' then
      for index, disclaimerItem in ipairs(disclaimer) do
        if type(disclaimerItem) == 'string' then
          disclaimerItem = { Text = disclaimerItem }
        end
        if type(disclaimerItem) == 'table' then
          local disclaimerKey = UnsupportedStore.DisclaimerKey(disclaimerItem)
          local configFolder = proxy.ConfigFolder
          local flag2 = disclaimerItem.Block == true
          local flag3 = disclaimerItem.Remember ~= false and not flag2
          if not (flag3 and UnsupportedStore.DisclaimerAccepted(configFolder, disclaimerKey)) then
            local callback = disclaimerItem.Callback
            table.insert(list, {
              Title = disclaimerItem.Title or 'Disclaimer',
              Subtitle = disclaimerItem.Subtitle,
              Text = disclaimerItem.Text or '',
              Icon = disclaimerItem.Icon or 'info',
              Color = disclaimerItem.Color or Theme.Accent,
              ContinueText = disclaimerItem.AcceptText or 'I understand',
              ExitText = disclaimerItem.DeclineText == nil and 'Exit' or disclaimerItem.DeclineText,
              RememberText = flag3 and (disclaimerItem.RememberText or "Don't show again") or nil,
              Remember = function()
                UnsupportedStore.AcceptDisclaimer(configFolder, disclaimerKey)
              end,
              Callback = type(callback) == 'function' and callback or nil,
              Block = flag2,
            })
          end
        end
      end
    end
    if #list > 0 then
      options._prompts = list
    end
    if loading == false and options._prompts then
      options.LoadingDuration = options.LoadingDuration or 0.5
      loading = true
    end
    if loading == false then
      task.defer(function()
        proxy:_playIntro()
      end)
    else
      proxy:_showLoader(options)
    end
    return proxy
  end
  Library.CreateWindow = Library.Window
  -- Library:Notify(options): Shows a notification on the newest window. Options: Title, Content, Type, Duration, Icon.
  function Library:Notify(options)
    local entry = Library.Windows[#Library.Windows]
    if entry then
      return entry:Notify(options)
    end
    return nil
  end
  -- Library:Confirm(options): Opens a confirm dialog on the newest window.
  function Library:Confirm(options)
    local entry = Library.Windows[#Library.Windows]
    if entry then
      return entry:Confirm(options)
    end
    return nil
  end
  -- Library:Dialog(options): Opens a dialog on the newest window.
  function Library:Dialog(options)
    local entry = Library.Windows[#Library.Windows]
    if entry then
      return entry:Dialog(options)
    end
    return nil
  end
  -- isVisibleWithin(gui, root, point): True if a gui is visible and not clipped by a root frame.
  local function isVisibleWithin(gui, root, point)
    local gui2 = gui
    while gui2 and gui2 ~= root and gui2:IsA('GuiObject') do
      if not gui2.Visible then
        return false
      end
      local parent = gui2.Parent
      if
        parent
        and parent ~= root
        and parent:IsA('GuiObject')
        and (parent.ClipsDescendants or parent:IsA('ScrollingFrame'))
        and not isPointInside(point, parent)
      then
        return false
      end
      gui2 = parent
    end
    return true
  end
  -- Window:_refreshControls(): (internal) Refresh controls.
  function Window:_refreshControls()
    local list = {}
    for index, child in ipairs(self.Body:GetDescendants()) do
      if child:IsA('GuiButton') or child:IsA('TextBox') or child:GetAttribute('NoDrag') then
        table.insert(list, child)
      end
    end
    self._controls = list
    self._controlsDirty = false
  end
  -- Window:_overControl(point): (internal) Over control.
  function Window:_overControl(point)
    if self._dialog or self:_overPopout(point) then
      return true
    end
    if self._controlsDirty then
      self:_refreshControls()
    end
    for index, control in ipairs(self._controls) do
      if
        control.Parent
        and isPointInside(point, control)
        and isVisibleWithin(control, self.Body, point)
      then
        return true
      end
    end
    return false
  end
  -- Window:_tooltipCard(): (internal) Tooltip card.
  function Window:_tooltipCard()
    if self._tip then
      return self._tip
    end
    local tooltip = create(
      'CanvasGroup',
      {
        Name = 'Tooltip',
        Size = UDim2.fromOffset(0, 0),
        BackgroundTransparency = 1,
        GroupTransparency = 1,
        Visible = false,
        ZIndex = 60,
        Parent = self.Gui,
      }
    )
    local scale = create('UIScale', { Parent = tooltip })
    local margin = 4
    local frame = create(
      'Frame',
      {
        Position = UDim2.fromOffset(margin, margin),
        Size = UDim2.fromOffset(0, 0),
        AutomaticSize = Enum.AutomaticSize.XY,
        BackgroundTransparency = 1,
        Parent = tooltip,
      }
    )
    create(
      'UIListLayout',
      { SortOrder = Enum.SortOrder.LayoutOrder, Padding = UDim.new(0, 2), Parent = frame }
    )
    local function createUIStroke(parent)
      create(
        'UIStroke',
        {
          Color = Color3.new(0, 0, 0),
          Transparency = 0.35,
          Thickness = 1,
          ApplyStrokeMode = Enum.ApplyStrokeMode.Contextual,
          Parent = parent,
        }
      )
    end
    local frame2 = create(
      'Frame',
      {
        Size = UDim2.fromOffset(0, 18),
        AutomaticSize = Enum.AutomaticSize.X,
        BackgroundTransparency = 1,
        LayoutOrder = 1,
        Parent = frame,
      }
    )
    create(
      'UIListLayout',
      {
        FillDirection = Enum.FillDirection.Horizontal,
        VerticalAlignment = Enum.VerticalAlignment.Center,
        SortOrder = Enum.SortOrder.LayoutOrder,
        Padding = UDim.new(0, 6),
        Parent = frame2,
      }
    )
    local image = create(
      'ImageLabel',
      {
        Size = UDim2.fromOffset(14, 14),
        BackgroundTransparency = 1,
        ImageColor3 = Theme.Accent,
        ScaleType = Enum.ScaleType.Fit,
        LayoutOrder = 1,
        Parent = frame2,
      }
    )
    local label = createLabel({
      Size = UDim2.fromOffset(0, 18),
      AutomaticSize = Enum.AutomaticSize.X,
      TextSize = 13,
      FontFace = Fonts.Bold,
      TextTruncate = Enum.TextTruncate.None,
      LayoutOrder = 2,
      Parent = frame2,
    })
    createUIStroke(label)
    local label2 = createLabel({
      Size = UDim2.fromOffset(0, 0),
      AutomaticSize = Enum.AutomaticSize.XY,
      TextSize = 12,
      FontFace = Fonts.Medium,
      TextWrapped = true,
      TextTruncate = Enum.TextTruncate.None,
      TextYAlignment = Enum.TextYAlignment.Top,
      LineHeight = 1.1,
      LayoutOrder = 2,
      Parent = frame,
    })
    createUIStroke(label2)
    create('UISizeConstraint', { MaxSize = Vector2.new(240, math.huge), Parent = label2 })
    local function onSignal()
      local amount = math.max(scale.Scale, 0.01)
      local size = frame.AbsoluteSize / amount
      tooltip.Size = UDim2.fromOffset(size.X + margin * 2, size.Y + margin * 2)
    end
    frame:GetPropertyChangedSignal('AbsoluteSize'):Connect(onSignal)
    local state: DynamicState = {
      Holder = tooltip,
      Scale = scale,
      Pad = margin,
      Head = frame2,
      Icon = image,
      Title = label,
      Body = label2,
      Shown = false,
      Fit = onSignal,
    }
    self._tip = state
    state.Follow = function(dt)
      local tipOwner = self._tipOwner
      if not tipOwner then
        return
      end
      local frame3 = tipOwner._frame
      if
        tipOwner._destroyed
        or not self.Open
        or self.Minimized
        or not frame3
        or not frame3.Parent
        or (tipOwner._isShown and not tipOwner:_isShown())
        or not isVisibleWithin(frame3, self.Body, frame3.AbsolutePosition + frame3.AbsoluteSize / 2)
      then
        self:_hideTooltip()
        return
      end
      local position = getMousePosition() - self.Gui.AbsolutePosition
      local padding = state.Pad * scale.Scale
      local size = tooltip.AbsoluteSize - Vector2.one * padding * 2
      local absoluteSize = self.Gui.AbsoluteSize
      local x, y
      if state.Touch then
        x, y = position.X - size.X / 2, position.Y - size.Y - 30
      else
        x, y = position.X + 14, position.Y + 20
        if x + size.X > absoluteSize.X - 8 then
          x = position.X - size.X - 10
        end
        if y + size.Y > absoluteSize.Y - 8 then
          y = position.Y - size.Y - 12
        end
      end
      local vector = Vector2.new(
        math.clamp(x, 8, math.max(8, absoluteSize.X - size.X - 8)),
        math.clamp(y, 8, math.max(8, absoluteSize.Y - size.Y - 8))
      )
      local position2 = state.Position
      if not position2 or state.Snap then
        position2 = vector + Vector2.new(0, 6)
        state.Snap = false
      else
        position2 = position2:Lerp(vector, math.min(dt * 22, 1))
      end
      state.Position = position2
      tooltip.Position = UDim2.fromOffset(
        math.floor(position2.X - padding + 0.5),
        math.floor(position2.Y - padding + 0.5)
      )
    end
    self:_listen('Began', function(input)
      if
        self._tipOwner
        and not state.Touch
        and (
          input.UserInputType == Enum.UserInputType.MouseButton1
          or input.UserInputType == Enum.UserInputType.MouseButton2
          or input.UserInputType == Enum.UserInputType.Keyboard
        )
      then
        self:_hideTooltip()
      end
    end)
    return state
  end
  -- Window:_showTooltip(control, arg): (internal) Show tooltip.
  function Window:_showTooltip(control, arg)
    local tooltip = control._tooltip
    local text, title, icon
    if type(tooltip) == 'table' then
      text, title, icon =
        tooltip.Text or tooltip.Content or tooltip.Desc, tooltip.Title or tooltip.Name, tooltip.Icon
    elseif tooltip ~= nil and tooltip ~= false then
      text = tostring(tooltip)
    end
    if (text == nil or text == '') and (title == nil or title == '') then
      return
    end
    local card = self:_tooltipCard()
    card.Title.Text = title or ''
    card.Title.Visible = title ~= nil and title ~= ''
    card.Icon.Visible = icon ~= nil
    if icon ~= nil then
      setIcon(card.Icon, icon)
    end
    card.Head.Visible = card.Title.Visible or icon ~= nil
    card.Body.Text = text or ''
    card.Body.Visible = text ~= nil and text ~= ''
    card.Fit()
    card.Body.TextColor3 = Theme.Text
    card.Scale.Scale = self.Scale.Scale
    card.Touch = arg == true
    local shown = card.Shown
    self._tipOwner = control
    card.Shown = true
    if not card.Stop then card.Stop = self:_listen('Render', card.Follow) end
    card.Generation = (card.Generation or 0) + 1
    local holder = card.Holder
    if not shown then
      card.Snap = true
      holder.Visible = true
      holder.GroupTransparency = 1
      card.Scale.Scale = card.Scale.Scale * 0.96
    end
    tween(holder, { GroupTransparency = 0 }, 0.14, Enum.EasingStyle.Quad)
    tween(card.Scale, { Scale = self.Scale.Scale }, 0.18, Enum.EasingStyle.Back)
  end
  -- Window:_hideTooltip(owner): (internal) Hide tooltip.
  function Window:_hideTooltip(owner)
    local tip = self._tip
    if not tip or not tip.Shown or (owner and self._tipOwner ~= owner) then
      return
    end
    self._tipOwner = nil
    self._tipHiddenAt = os.clock()
    tip.Shown = false
    if tip.Stop then
      tip.Stop()
      tip.Stop = nil
    end
    tip.Generation = (tip.Generation or 0) + 1
    local generation = tip.Generation
    tween(tip.Holder, { GroupTransparency = 1 }, 0.1, Enum.EasingStyle.Quad)
    task.delay(0.1, function()
      if tip.Generation == generation then
        tip.Holder.Visible = false
      end
    end)
  end
  -- Window:_attachTooltip(control, arg): (internal) Attach tooltip.
  function Window:_attachTooltip(control, arg)
    local flag, counter, current = false, 0, nil
    local function scheduleShow(delay2, arg2)
      counter = counter + (1)
      local counter2 = counter
      task.delay(delay2, function()
        if counter ~= counter2 or not flag or control._destroyed or self._destroyed then
          return
        end
        if arg2 and current and (getMousePosition() - current).Magnitude > 10 then
          return
        end
        self:_showTooltip(control, arg2)
      end)
    end
    table.insert(
      control._listeners,
      (function()
        local list = {
          arg.MouseEnter:Connect(function()
            if isTouchInput() then
              return
            end
            flag = true
            local flag2 = os.clock() - (self._tipHiddenAt or 0) < 0.35 or self._tipOwner ~= nil
            scheduleShow(flag2 and 0 or 0.45, false)
          end),
          arg.MouseLeave:Connect(function()
            flag = false
            counter = counter + (1)
            self:_hideTooltip(control)
          end),
          arg.InputBegan:Connect(function(input)
            if input.UserInputType == Enum.UserInputType.Touch then
              flag = true
              current = getMousePosition()
              scheduleShow(0.5, true)
            end
          end),
          arg.InputEnded:Connect(function(input)
            if input.UserInputType == Enum.UserInputType.Touch then
              flag = false
              counter = counter + (1)
              self:_hideTooltip(control)
            end
          end),
        }
        return function()
          for index, item in ipairs(list) do
            item:Disconnect()
          end
        end
      end)()
    )
  end
  Library.DragStyles = { 'Outline', 'Brackets', 'Ghost', 'Frame', 'Off' }
  -- createDragGhost(window): Creates the outline shown while dragging the window.
  do
    local function createDragGhost(window)
      local root = window.Root
      local dragStyle = window.DragStyle or 'Outline'
      local frame = create(
        'Frame',
        {
          AnchorPoint = root.AnchorPoint,
          Position = root.Position,
          Size = UDim2.fromOffset(root.AbsoluteSize.X, root.AbsoluteSize.Y),
          BackgroundColor3 = dragStyle == 'Ghost' and Theme.Background or Theme.Accent,
          BackgroundTransparency = 1,
          BorderSizePixel = 0,
          ZIndex = 40,
          Parent = window.Gui,
        }
      )
      addCorner(frame, UDim.new(0, 10))
      local list = {}
      local function refresh(instance, map)
        local data = {}
        for key in pairs(map) do
          data[key] = 1
        end
        table.insert(list, { Object = instance, Shown = map, Hidden = data })
      end
      local function createFrame(arg, arg2)
        for index, item in ipairs({
          Vector2.new(0, 0),
          Vector2.new(1, 0),
          Vector2.new(0, 1),
          Vector2.new(1, 1),
        }) do
          local size =
            UDim2.new(item.X, item.X == 0 and arg2 or -arg2, item.Y, item.Y == 0 and arg2 or -arg2)
          for index2, item2 in ipairs({ UDim2.fromOffset(arg, 2), UDim2.fromOffset(2, arg) }) do
            local frame2 = create(
              'Frame',
              {
                AnchorPoint = item,
                Position = size,
                Size = item2,
                BackgroundColor3 = Theme.Accent,
                BackgroundTransparency = 1,
                BorderSizePixel = 0,
                Parent = frame,
              }
            )
            addCorner(frame2, UDim.new(1, 0))
            refresh(frame2, { BackgroundTransparency = 0 })
          end
        end
      end
      if dragStyle == 'Brackets' then
        createFrame(22, 0)
      elseif dragStyle == 'Ghost' then
        refresh(frame, { BackgroundTransparency = 0.35 })
        refresh(addStroke(frame, Theme.Stroke, 1, 1), { Transparency = 0 })
      elseif dragStyle == 'Frame' then
        refresh(addStroke(frame, Theme.StrokeHover, 1, 1), { Transparency = 0 })
      else
        refresh(frame, { BackgroundTransparency = 0.92 })
        refresh(addStroke(frame, Theme.Accent, 1, 1.5), { Transparency = 0.2 })
        createFrame(16, 6)
      end
      local scale = create('UIScale', { Scale = 1.02, Parent = frame })
      for index, item in ipairs(list) do
        tween(item.Object, item.Shown, 0.15, Enum.EasingStyle.Quad)
      end
      tween(scale, { Scale = 1 }, 0.25, Enum.EasingStyle.Quint)
      local function clear()
        for index, item in ipairs(list) do
          tween(item.Object, item.Hidden, 0.2, Enum.EasingStyle.Quad)
        end
        task.delay(0.22, function()
          Util.dispose(frame)
        end)
      end
      return frame, clear
    end
    -- Window:_enableDrag(): (internal) Enable drag.
    function Window:_enableDrag()
      local flag, flag2 = false, false
      local zero, zero2 = Vector2.zero, Vector2.zero
      local current = nil
      local instance, current2 = nil, nil
      local function getRootOffset()
        local root = self.Root
        return root.AbsolutePosition
          + root.AbsoluteSize * root.AnchorPoint
          - self.Gui.AbsolutePosition
      end
      local function animate()
        if not instance then
          return
        end
        local vector = Vector2.new(instance.Position.X.Offset, instance.Position.Y.Offset)
        if self.KeepOnScreen then
          vector = self:_clampedCentre(vector)
        end
        if self._clampTween then
          self._clampTween:Cancel()
        end
        self._clampTween = tween(
          self.Root,
          { Position = UDim2.fromOffset(vector.X, vector.Y) },
          0.3,
          Enum.EasingStyle.Quint
        )
        current2()
        instance, current2 = nil, nil
      end
    local dragStep, stopDrag
      table.insert(
        self._connections,
        UserInputService.InputBegan:Connect(function(input)
          if not isPressInput(input) then
            return
          end
          if self.Minimized or not self.Open or not self.Root.Visible then
            return
          end
          local mouse = getMousePosition()
          if self._resizeActive or (self._grip and isPointInside(mouse, self._grip)) then
            return
          end
          if not isPointInside(mouse, self.Body) or self:_overControl(mouse) then
            return
          end
          if self._clampTween then
            self._clampTween:Cancel()
            self._clampTween = nil
          end
          flag, flag2 = true, false
        if not stopDrag then stopDrag = self:_listen('Render', dragStep) end
          zero2 = mouse
          zero = mouse - getRootOffset()
        end)
      )
      table.insert(
        self._connections,
        UserInputService.InputEnded:Connect(function(input)
          if not flag then
            return
          end
          if isPressInput(input) then
            flag = false
          if stopDrag then
            stopDrag()
            stopDrag = nil
          end
            current = nil
            if instance then
              animate()
            else
              self:_clampToScreen()
            end
          end
        end)
      )
    dragStep = function(dt)
        if not flag then
          return
        end
        local mouse = getMousePosition()
        if not flag2 and (mouse - zero2).Magnitude > 3 then
          flag2 = true
          if self.DragSkeleton then
            instance, current2 = createDragGhost(self)
          end
        end
        if not flag2 then
          return
        end
        if instance and (not self.Open or not self.Root.Visible) then
          flag = false
        if stopDrag then
          stopDrag()
          stopDrag = nil
        end
          animate()
          return
        end
        current = mouse - zero
        local alpha = 1 - math.exp(-dt * 45)
        if instance then
          local vector = Vector2.new(instance.Position.X.Offset, instance.Position.Y.Offset)
          local color = vector:Lerp(current, alpha)
          instance.Position = UDim2.fromOffset(color.X, color.Y)
        else
          local color = getRootOffset():Lerp(current, alpha)
          self.Root.Position = UDim2.fromOffset(color.X, color.Y)
        end
    end
    end
    -- Window:SetDragStyle(value): Sets drag style.
  end
  function Window:SetDragStyle(value)
    value = table.find(Library.DragStyles, value) and value or 'Outline'
    self.DragStyle = value
    self.DragSkeleton = value ~= 'Off'
    return value
  end
  -- Window:GetDragStyle(): Returns drag style.
  function Window:GetDragStyle()
    return self.DragStyle
  end
  Library.IslandStyles = { 'Show on Hover', 'Always Show' }
  -- Window:SetIslandStyle(value): Sets island style.
  function Window:SetIslandStyle(value)
    value = table.find(Library.IslandStyles, value) and value or 'Show on Hover'
    self.IslandStyle = value
    if self._islandSettle then
      self._islandSettle()
    end
    return value
  end
  -- Window:GetIslandStyle(): Returns island style.
  function Window:GetIslandStyle()
    return self.IslandStyle
  end
  -- Window:SetDragSkeleton(value): Sets drag skeleton.
  function Window:SetDragSkeleton(value)
    if value == false then
      self:SetDragStyle('Off')
    elseif self.DragStyle == 'Off' or not self.DragStyle then
      self:SetDragStyle('Outline')
    end
  end
  -- Window:_sidebarResize(gui, width): (internal) Sidebar resize.
  function Window:_sidebarResize(gui, width)
    local divider = gui:FindFirstChild('Divider')
    local currentWidth = width
    local function setWidth(width2, remember)
      if remember ~= false then
        currentWidth = width2
      end
      local size = self.Body.AbsoluteSize.X / self.Scale.Scale - 334
      width2 = math.floor(math.clamp(width2, 150, math.max(math.min(300, size), 150)))
      self.SidebarWidth = width2
      gui.Size = UDim2.new(0, width2, 1, 0)
      self.Content.Position = UDim2.fromOffset(width2 + 1, 0)
      self.Content.Size = UDim2.new(1, -(width2 + 1), 1, 0)
    end
    self.SetSidebarWidth = function(_unused, value)
      setWidth(tonumber(value) or SIDEBAR_WIDTH)
    end
    setWidth(width)
    local button = create(
      'TextButton',
      {
        AnchorPoint = Vector2.new(1, 0),
        Position = UDim2.new(1, 0, 0, 0),
        Size = UDim2.new(0, 6, 1, 0),
        BackgroundTransparency = 1,
        Text = '',
        AutoButtonColor = false,
        ZIndex = 6,
        Parent = gui,
      }
    )
    button:SetAttribute('NoDrag', true)
    local flag, startX, startWidth = false, 0, width
    local function animate(active)
      if divider then
        tween(divider, { BackgroundColor3 = active and Theme.Accent or Theme.Stroke }, 0.15)
      end
    end
    button.MouseEnter:Connect(function()
      animate(true)
    end)
    button.MouseLeave:Connect(function()
      if not flag then
        animate(false)
      end
    end)
    button.InputBegan:Connect(function(input)
      if
        input.UserInputType == Enum.UserInputType.MouseButton1
        or input.UserInputType == Enum.UserInputType.Touch
      then
        flag, startX, startWidth = true, input.Position.X, self.SidebarWidth
        currentWidth = startWidth
        animate(true)
      end
    end)
    self:_listen('Changed', function(input)
      if flag and isMoveInput(input) then
        setWidth(startWidth + (input.Position.X - startX) / self.Scale.Scale)
      end
    end)
    self:_listen('Ended', function(input)
      if
        flag
        and (
          input.UserInputType == Enum.UserInputType.MouseButton1
          or input.UserInputType == Enum.UserInputType.Touch
        )
      then
        flag = false
        animate(false)
      end
    end)
    self.Body:GetPropertyChangedSignal('AbsoluteSize'):Connect(function()
      if not flag then
        setWidth(currentWidth, false)
      end
    end)
  end
  -- Window:SetTransparent(value): Sets transparent.
  function Window:SetTransparent(value)
    self.Transparent = value == true
    local transparent = self.Transparent
    self._shadowRest = transparent and 0.85 or 0.6
    tween(self.Body, { BackgroundTransparency = transparent and 0.35 or 0 }, 0.25)
    local fillTransparency = transparent and 0.5 or (self.Background and 0.45 or 0)
    tween(self.SidebarFill, { BackgroundTransparency = fillTransparency }, 0.25)
    if self.Open and not self.Minimized and self.Root.Visible then
      tween(self.Shadow, { ImageTransparency = self._shadowRest }, 0.25)
    end
  end
  do
    -- Animate the page once. Per-card visibility changes disturb scrolling and
    -- used to override SetVisible(false) during a staggered reveal.
    function Window:_revealCards(tab)
      if tab and tab._page then tab._page.Visible = true end
    end
    -- Window:_playIntro(arg): (internal) Play intro.
    function Window:_playIntro(arg)
      -- A caller may set _introDone while a loading prompt is still open.
      -- Only this method records whether it has actually started.
      if self._introStarted or self._destroyed then
        return
      end
      self._introStarted = true
      self._introDone = true
      self.Root.Visible = true
      safeCall(self._refreshBackdrop, self, true)
      self:_refreshActivity()
      task.delay(0.4, function()
        if not self._destroyed then self:_refreshToggleButton() end
      end)
      local root, shadow, scale = self.Root, self.Shadow, self.Scale
      if self.CurrentTab then
        safeCall(self._revealCards, self, self.CurrentTab, arg and 0.15 or 0.25)
      end
      if arg then
        scale.Scale = self._fitScale or 1
        root.Position = UDim2.fromScale(0.5, 0.5)
        self:_fade(0, 0.3)
        tween(self.BodyStroke, { Transparency = 0 }, 0.3)
        tween(shadow, { ImageTransparency = self._shadowRest }, 0.3)
      else
        root.Position = UDim2.new(0.5, 0, 0.5, 24)
        tween(scale, { Scale = self._fitScale or 1 }, 0.3, Enum.EasingStyle.Quint)
        tween(root, { Position = UDim2.fromScale(0.5, 0.5) }, 0.5, Enum.EasingStyle.Quint)
        self:_fade(0, 0.35)
        tween(self.BodyStroke, { Transparency = 0 }, 0.35)
      end
      if not arg then
        tween(shadow, { ImageTransparency = self._shadowRest }, 0.5)
      end
      for index, tab in ipairs(self.Tabs) do
        tab._button.Visible = true
      end
      self.Indicator.Visible = false
      task.defer(function()
        if not self._destroyed and self.CurrentTab then
          self:_placeIndicator(self.CurrentTab)
        end
      end)
    end
  end
  -- Window:_showLoader(options): (internal) Show loader.
  function Window:_showLoader(options)
    local loadingDuration = math.max(0, Util.finite(options.LoadingDuration, 1.6))
    local gui = self.Gui
    local loadingSteps = type(options.LoadingSteps) == 'table' and options.LoadingSteps
      or { 'Preparing interface', 'Loading icons', 'Almost there' }
    local loaderWidth, loaderPadding, stepHeight = 340, 22, 24
    local headerHeight = 80
    local loaderHeight = headerHeight + #loadingSteps * stepHeight + 18
    local group = create(
      'CanvasGroup',
      {
        AnchorPoint = Vector2.new(0.5, 0.5),
        Position = UDim2.new(0.5, 0, 0.5, 10),
        Size = UDim2.fromOffset(loaderWidth, loaderHeight),
        BackgroundColor3 = Theme.Background,
        BorderSizePixel = 0,
        GroupTransparency = 1,
        ZIndex = 10,
        Parent = gui,
      }
    )
    local corner = addCorner(group, UDim.new(0, 12))
    local stroke = addStroke(group, Theme.Stroke, 1)
    local scale = create('UIScale', { Scale = 0.97, Parent = group })
    local image = create(
      'ImageLabel',
      {
        Position = UDim2.fromOffset(-25, -25),
        Size = UDim2.new(1, 50, 1, 50),
        BackgroundTransparency = 1,
        Image = Assets.Shadow,
        ImageColor3 = Color3.new(0, 0, 0),
        ImageTransparency = 1,
        ScaleType = Enum.ScaleType.Slice,
        SliceCenter = Rect.new(49, 49, 450, 450),
        ZIndex = 0,
        Parent = group,
      }
    )
    local group2 = create(
      'CanvasGroup',
      { Size = UDim2.fromScale(1, 1), BackgroundTransparency = 1, Parent = group }
    )
    local image2 = create(
      'ImageLabel',
      {
        Position = UDim2.fromOffset(loaderPadding, loaderPadding),
        Size = UDim2.fromOffset(30, 30),
        BackgroundTransparency = 1,
        ImageColor3 = Theme.Accent,
        ScaleType = Enum.ScaleType.Fit,
        Parent = group2,
      }
    )
    setIcon(image2, options.Icon or Assets.Logo, true)
    local textInset = loaderPadding + 42
    createLabel({
      Position = UDim2.fromOffset(textInset, loaderPadding - 2),
      Size = UDim2.new(1, -(textInset + 70), 0, 18),
      Text = options.LoadingTitle or options.Title or 'Darksoul UI',
      TextSize = 15,
      FontFace = Fonts.Bold,
      Parent = group2,
    })
    createLabel({
      Position = UDim2.fromOffset(textInset, loaderPadding + 17),
      Size = UDim2.new(1, -(textInset + 70), 0, 15),
      Text = options.LoadingText or options.Subtitle or 'Loading',
      TextSize = 12,
      FontFace = Fonts.Regular,
      TextColor3 = Theme.Muted,
      Parent = group2,
    })
    local label3 = createLabel({
      AnchorPoint = Vector2.new(1, 0),
      Position = UDim2.new(1, -loaderPadding, 0, loaderPadding + 6),
      Size = UDim2.fromOffset(56, 16),
      Text = '0%',
      TextSize = 13,
      FontFace = Fonts.Medium,
      TextColor3 = Theme.Muted,
      TextXAlignment = Enum.TextXAlignment.Right,
      Parent = group2,
    })
    create(
      'Frame',
      {
        Position = UDim2.fromOffset(loaderPadding, headerHeight - 14),
        Size = UDim2.new(1, -loaderPadding * 2, 0, 1),
        BackgroundColor3 = Theme.Stroke,
        BorderSizePixel = 0,
        Parent = group2,
      }
    )
    local list = {}
    for index, loadingStep in ipairs(loadingSteps) do
      local frame = create(
        'Frame',
        {
          Position = UDim2.fromOffset(loaderPadding, headerHeight + (index - 1) * stepHeight),
          Size = UDim2.new(1, -loaderPadding * 2, 0, stepHeight),
          BackgroundTransparency = 1,
          Parent = group2,
        }
      )
      local frame2 = create(
        'Frame',
        {
          AnchorPoint = Vector2.new(0.5, 0.5),
          Position = UDim2.new(0, 7, 0.5, 0),
          Size = UDim2.fromOffset(6, 6),
          BackgroundColor3 = Theme.Surface3,
          BorderSizePixel = 0,
          Parent = frame,
        }
      )
      addCorner(frame2, UDim.new(1, 0))
      local frame3 = create(
        'Frame',
        {
          AnchorPoint = Vector2.new(0.5, 0.5),
          Position = UDim2.new(0, 7, 0.5, 0),
          Size = UDim2.fromOffset(12, 12),
          BackgroundTransparency = 1,
          Visible = false,
          Parent = frame,
        }
      )
      addCorner(frame3, UDim.new(1, 0))
      local stroke2 = create('UIStroke', { Color = Theme.Accent, Thickness = 2, Parent = frame3 })
      create(
        'UIGradient',
        {
          Transparency = NumberSequence.new({
            NumberSequenceKeypoint.new(0, 0),
            NumberSequenceKeypoint.new(0.5, 0),
            NumberSequenceKeypoint.new(0.501, 1),
            NumberSequenceKeypoint.new(1, 1),
          }),
          Parent = stroke2,
        }
      )
      local image3 = create(
        'ImageLabel',
        {
          AnchorPoint = Vector2.new(0.5, 0.5),
          Position = UDim2.new(0, 7, 0.5, 0),
          Size = UDim2.fromOffset(14, 14),
          BackgroundTransparency = 1,
          ImageColor3 = Theme.Accent,
          ImageTransparency = 1,
          ScaleType = Enum.ScaleType.Fit,
          Parent = frame,
        }
      )
      setIcon(image3, 'check')
      local label4 = createLabel({
        Position = UDim2.fromOffset(24, 0),
        Size = UDim2.new(1, -24, 1, 0),
        Text = tostring(loadingStep),
        TextSize = 13,
        FontFace = Fonts.Regular,
        TextColor3 = Theme.Muted,
        TextTransparency = 1,
        Parent = frame,
      })
      list[index] =
        { Dot = frame2, Spinner = frame3, Check = image3, Label = label4, State = 'pending' }
      task.delay(0.15 + index * 0.06, function()
        if group.Parent and list[index].State == 'pending' then
          tween(label4, { TextTransparency = 0.45 }, 0.3)
        end
      end)
    end
    local function animate(index, state)
      local entry = list[index]
      if not entry or entry.State == state then
        return
      end
      entry.State = state
      entry.Dot.Visible = state == 'pending'
      entry.Spinner.Visible = state == 'active'
      tween(entry.Check, { ImageTransparency = state == 'done' and 0 or 1 }, 0.2)
      tween(
        entry.Label,
        {
          TextTransparency = state == 'pending' and 0.45 or 0,
          TextColor3 = state == 'active' and Theme.Text or Theme.Muted,
        },
        0.2
      )
    end
    local frame = create(
      'Frame',
      {
        AnchorPoint = Vector2.new(0, 1),
        Position = UDim2.fromScale(0, 1),
        Size = UDim2.new(1, 0, 0, 2),
        BackgroundColor3 = Theme.Surface3,
        BorderSizePixel = 0,
        Parent = group2,
      }
    )
    local frame2 = create(
      'Frame',
      { Size = UDim2.fromScale(0, 1), BackgroundColor3 = Theme.Accent, BorderSizePixel = 0, Parent = frame }
    )
    tween(
      group,
      { GroupTransparency = 0, Position = UDim2.fromScale(0.5, 0.5) },
      0.45,
      Enum.EasingStyle.Quint
    )
    tween(scale, { Scale = 1 }, 0.45, Enum.EasingStyle.Quint)
    tween(image, { ImageTransparency = 0.55 }, 0.4)
    tween(
      frame2,
      { Size = UDim2.fromScale(0.85, 1) },
      loadingDuration * 0.8,
      Enum.EasingStyle.Quart
    )
    local connection
    connection = RunService.RenderStepped:Connect(function(dt)
      if not group.Parent then
        connection:Disconnect()
        return
      end
      label3.Text = math.floor(frame2.Size.X.Scale * 100 + 0.5) .. '%'
      for index, item in ipairs(list) do
        if item.State == 'active' then
          item.Spinner.Rotation = (item.Spinner.Rotation + dt * 360) % 360
        end
      end
    end)
    table.insert(self._connections, connection)
    for index in ipairs(loadingSteps) do
      task.delay(loadingDuration * (index - 1) / #loadingSteps, function()
        if not group.Parent then
          return
        end
        if index > 1 then
          animate(index - 1, 'done')
        end
        animate(index, 'active')
      end)
    end
    local function refresh()
      for index in ipairs(list) do
        animate(index, 'done')
      end
    end
    local function clear()
      refresh()
      tween(group2, { GroupTransparency = 1 }, 0.18)
      local fitScale = self._fitScale or 1
      local size = self:GetSize()
      tween(
        group,
        {
          Size = UDim2.fromOffset(size.X * fitScale, size.Y * fitScale),
          Position = UDim2.fromScale(0.5, 0.5),
        },
        0.5,
        Enum.EasingStyle.Quint
      )
      tween(
        corner,
        { CornerRadius = UDim.new(0, Library._radius(10)) },
        0.5,
        Enum.EasingStyle.Quint
      )
      tween(scale, { Scale = 1 }, 0.5, Enum.EasingStyle.Quint)
      task.delay(0.28, function()
        if self._destroyed or not group.Parent then return end
        self:_playIntro(true)
        tween(group, { GroupTransparency = 1 }, 0.25)
        tween(stroke, { Transparency = 1 }, 0.2)
        tween(image, { ImageTransparency = 1 }, 0.2)
      end)
      task.delay(0.6, function()
        if self._destroyed or not group.Parent then return end
        Util.dispose(group)
      end)
    end
    local function animate2()
      refresh()
      tween(group2, { GroupTransparency = 1 }, 0.18)
    end
    local function createCanvasGroup(gui2, arg)
      local dialogWidth, dialogPadding, value = 360, 24, 220
      local color = gui2.Color or Theme.Accent
      local group3 = create(
        'CanvasGroup',
        {
          AnchorPoint = Vector2.new(0.5, 0),
          Position = UDim2.fromScale(0.5, 0),
          Size = UDim2.new(0, dialogWidth, 1, 0),
          BackgroundTransparency = 1,
          GroupTransparency = 1,
          ZIndex = 5,
          Parent = group,
        }
      )
      local frame3 = create(
        'Frame',
        {
          Position = UDim2.fromOffset(dialogPadding, dialogPadding),
          Size = UDim2.fromOffset(44, 44),
          BackgroundColor3 = color,
          BackgroundTransparency = 0.86,
          BorderSizePixel = 0,
          Parent = group3,
        }
      )
      addCorner(frame3, UDim.new(0, 12))
      addStroke(frame3, color, 1).Transparency = 0.6
      local image3 = create(
        'ImageLabel',
        {
          AnchorPoint = Vector2.new(0.5, 0.5),
          Position = UDim2.fromScale(0.5, 0.5),
          Size = UDim2.fromOffset(22, 22),
          BackgroundTransparency = 1,
          ImageColor3 = color,
          ScaleType = Enum.ScaleType.Fit,
          Parent = frame3,
        }
      )
      setIcon(image3, gui2.Icon or 'info')
      createLabel({
        Position = UDim2.fromOffset(
          dialogPadding + 58,
          gui2.Subtitle and dialogPadding + 3 or dialogPadding + 12
        ),
        Size = UDim2.new(1, -(dialogPadding * 2 + 58), 0, 20),
        Text = gui2.Title,
        TextSize = 17,
        Parent = group3,
      })
      if gui2.Subtitle then
        createLabel({
          Position = UDim2.fromOffset(dialogPadding + 58, dialogPadding + 25),
          Size = UDim2.new(1, -(dialogPadding * 2 + 58), 0, 16),
          Text = tostring(gui2.Subtitle),
          TextSize = 13,
          TextColor3 = color,
          Parent = group3,
        })
      end
      local scroll = create(
        'ScrollingFrame',
        {
          Position = UDim2.fromOffset(dialogPadding, dialogPadding + 60),
          Size = UDim2.new(1, -dialogPadding * 2, 0, 16),
          BackgroundTransparency = 1,
          BorderSizePixel = 0,
          ScrollBarThickness = isTouchDevice and 4 or 3,
          ScrollBarImageColor3 = Theme.Accent,
          ScrollBarImageTransparency = 0.4,
          ScrollingDirection = Enum.ScrollingDirection.Y,
          CanvasSize = UDim2.new(),
          Parent = group3,
        }
      )
      local label4 = createLabel({
        Size = UDim2.new(1, -8, 0, 0),
        Text = tostring(gui2.Text),
        TextSize = 13,
        FontFace = Fonts.Regular,
        TextColor3 = Theme.Muted,
        TextWrapped = true,
        TextTruncate = Enum.TextTruncate.None,
        TextYAlignment = Enum.TextYAlignment.Top,
        Parent = scroll,
      })
      local frame4 = create(
        'Frame',
        {
          AnchorPoint = Vector2.new(0, 1),
          Position = UDim2.new(0, dialogPadding, 1, -dialogPadding + 4),
          Size = UDim2.new(1, -dialogPadding * 2, 0, 34),
          BackgroundTransparency = 1,
          Parent = group3,
        }
      )
      create(
        'UIListLayout',
        {
          FillDirection = Enum.FillDirection.Horizontal,
          HorizontalAlignment = Enum.HorizontalAlignment.Right,
          SortOrder = Enum.SortOrder.LayoutOrder,
          Padding = UDim.new(0, 8),
          Parent = frame4,
        }
      )
      local flag = false
      local instance = nil
      if not gui2.Block and gui2.RememberText and UnsupportedStore.Available() then
        local buttonSize = isTouchDevice and 20 or 16
        instance = create(
          'TextButton',
          {
            AnchorPoint = Vector2.new(0, 1),
            Position = UDim2.new(0, dialogPadding, 1, -dialogPadding + 4 - 34 - 12),
            Size = UDim2.new(1, -dialogPadding * 2, 0, isTouchDevice and 28 or 22),
            BackgroundTransparency = 1,
            Text = '',
            AutoButtonColor = false,
            Parent = group3,
          }
        )
        local frame5 = create(
          'Frame',
          {
            AnchorPoint = Vector2.new(0, 0.5),
            Position = UDim2.fromScale(0, 0.5),
            Size = UDim2.fromOffset(buttonSize, buttonSize),
            BackgroundColor3 = Theme.Surface2,
            BorderSizePixel = 0,
            Parent = instance,
          }
        )
        addCorner(frame5, UDim.new(0, 4))
        local stroke2 = addStroke(frame5, Theme.Stroke, 1)
        local image4 = create(
          'ImageLabel',
          {
            AnchorPoint = Vector2.new(0.5, 0.5),
            Position = UDim2.fromScale(0.5, 0.5),
            Size = UDim2.fromOffset(buttonSize - 4, buttonSize - 4),
            BackgroundTransparency = 1,
            ImageColor3 = Theme.AccentDark,
            ImageTransparency = 1,
            ScaleType = Enum.ScaleType.Fit,
            Parent = frame5,
          }
        )
        setIcon(image4, 'check')
        local label5 = createLabel({
          Position = UDim2.fromOffset(buttonSize + 8, 0),
          Size = UDim2.new(1, -(buttonSize + 8), 1, 0),
          Text = gui2.RememberText,
          TextSize = 12,
          FontFace = Fonts.Regular,
          TextColor3 = Theme.Muted,
          Parent = instance,
        })
        instance.MouseEnter:Connect(function()
          tween(stroke2, { Color = flag and Theme.Accent or Theme.StrokeHover }, 0.12)
          tween(label5, { TextColor3 = Theme.Text }, 0.12)
        end)
        instance.MouseLeave:Connect(function()
          tween(stroke2, { Color = flag and Theme.Accent or Theme.Stroke }, 0.2)
          tween(label5, { TextColor3 = flag and Theme.Text or Theme.Muted }, 0.2)
        end)
        instance.MouseButton1Click:Connect(function()
          flag = not flag
          tween(frame5, { BackgroundColor3 = flag and Theme.Accent or Theme.Surface2 }, 0.15)
          tween(stroke2, { Color = flag and Theme.Accent or Theme.Stroke }, 0.15)
          tween(image4, { ImageTransparency = flag and 0 or 1 }, 0.15)
          tween(label5, { TextColor3 = flag and Theme.Text or Theme.Muted }, 0.15)
        end)
      end
      local flag2 = false
      local function createTextButton(arg2, arg3, arg4, arg5)
        local button = create(
          'TextButton',
          {
            Size = UDim2.fromOffset(0, 34),
            AutomaticSize = Enum.AutomaticSize.X,
            BackgroundColor3 = arg3 and Theme.Accent or Theme.Surface2,
            BackgroundTransparency = arg3 and 0.12 or 0,
            BorderSizePixel = 0,
            Text = '',
            AutoButtonColor = false,
            LayoutOrder = arg4,
            Parent = frame4,
          }
        )
        addCorner(button, UDim.new(0, 7))
        local stroke2 = addStroke(button, arg3 and Theme.Accent or Theme.Stroke, 1)
        stroke2.Transparency = arg3 and 0.4 or 0
        addPadding(button, 14, 14)
        createLabel({
          Size = UDim2.new(0, 0, 1, 0),
          AutomaticSize = Enum.AutomaticSize.X,
          Text = arg2,
          TextSize = 13,
          TextColor3 = arg3 and Theme.AccentDark or Theme.Text,
          TextXAlignment = Enum.TextXAlignment.Center,
          Parent = button,
        })
        button.MouseEnter:Connect(function()
          if arg3 then
            tween(button, { BackgroundTransparency = 0 }, 0.12)
            tween(stroke2, { Transparency = 0 }, 0.12)
          else
            tween(stroke2, { Color = Theme.StrokeHover }, 0.12)
          end
        end)
        button.MouseLeave:Connect(function()
          if arg3 then
            tween(button, { BackgroundTransparency = 0.12 }, 0.2)
            tween(stroke2, { Transparency = 0.4 }, 0.2)
          else
            tween(stroke2, { Color = Theme.Stroke }, 0.2)
          end
        end)
        button.MouseButton1Click:Connect(function()
          if flag2 then
            return
          end
          flag2 = true
          arg5()
        end)
      end
      if gui2.ExitText ~= false then
        createTextButton(gui2.ExitText or 'Exit', gui2.Block, 1, function()
          if gui2.Callback then
            task.spawn(gui2.Callback, false)
          end
          tween(
            group,
            { GroupTransparency = 1, Position = UDim2.new(0.5, 0, 0.5, 12) },
            0.25,
            Enum.EasingStyle.Quint
          )
          tween(image, { ImageTransparency = 1 }, 0.2)
          task.delay(0.25, function()
            self:Destroy()
          end)
        end)
      end
      if not gui2.Block then
        createTextButton(gui2.ContinueText or 'Continue', true, 2, function()
          if flag and gui2.Remember then
            gui2.Remember()
          end
          if gui2.Callback then
            task.spawn(gui2.Callback, true)
          end
          tween(group3, { GroupTransparency = 1 }, 0.15)
          task.delay(0.15, function()
            Util.dispose(group3)
            arg()
          end)
        end)
      end
      local flag3 = false
      local function updateText()
        local ok, result = pcall(function()
          local getTextBoundsParams = Instance.new('GetTextBoundsParams')
          getTextBoundsParams.Text = label4.Text
          getTextBoundsParams.Font = label4.FontFace
          getTextBoundsParams.Size = label4.TextSize
          getTextBoundsParams.Width = dialogWidth - dialogPadding * 2 - 8
          return game:GetService('TextService'):GetTextBoundsAsync(getTextBoundsParams)
        end)
        return ok and result and math.ceil(result.Y) + 2 or label4.TextBounds.Y
      end
      local function animate3(duration)
        local amount = math.max(updateText(), 16)
        local amount2 = math.min(amount, value)
        label4.Size = UDim2.new(1, -8, 0, amount)
        scroll.Size = UDim2.new(1, -dialogPadding * 2, 0, amount2)
        scroll.CanvasSize = UDim2.fromOffset(0, amount)
        local counter = dialogPadding + 60 + amount2 + 18 + 34 + dialogPadding - 4
        if instance then
          counter = counter + (instance.Size.Y.Offset + 10)
        end
        tween(
          group,
          { Size = UDim2.fromOffset(dialogWidth, counter) },
          duration,
          Enum.EasingStyle.Quint
        )
      end
      label4:GetPropertyChangedSignal('TextBounds'):Connect(function()
        if flag3 and group.Parent and group3.Parent then
          animate3(0.2)
        end
      end)
      task.delay(0.15, function()
        if not group.Parent then
          return
        end
        flag3 = true
        animate3(0.35)
        task.delay(0.12, function()
          tween(group3, { GroupTransparency = 0 }, 0.3)
          frame3.Size = UDim2.fromOffset(34, 34)
          frame3.Position = UDim2.fromOffset(dialogPadding + 5, dialogPadding + 5)
          tween(
            frame3,
            { Size = UDim2.fromOffset(44, 44), Position = UDim2.fromOffset(
              dialogPadding,
              dialogPadding
            ) },
            0.45,
            Enum.EasingStyle.Back
          )
        end)
      end)
    end
    local function showEntry(entries, index)
      if not group.Parent then
        return
      end
      local entry = entries[index]
      if not entry then
        clear()
        return
      end
      createCanvasGroup(entry, function()
        showEntry(entries, index + 1)
      end)
    end
    task.delay(loadingDuration, function()
      if self._destroyed or not group.Parent then return end
      tween(frame2, { Size = UDim2.fromScale(1, 1) }, 0.25, Enum.EasingStyle.Quint)
      task.delay(0.25, function()
        connection:Disconnect()
        if not group.Parent then
          return
        end
        if options._prompts then
          animate2()
          showEntry(options._prompts, 1)
        else
          clear()
        end
      end)
    end)
  end
  function Util.logicalSize(size, viewport)
    return Vector2.new(size.X.Offset + size.X.Scale * viewport.X, size.Y.Offset + size.Y.Scale * viewport.Y)
  end
  -- Window:_fitToScreen(arg): (internal) Fit to screen.
  function Window:_fitToScreen(arg)
    self._fitScale = self._fitScale or self._uiScale
    local absoluteSize = self.Gui.AbsoluteSize
    if absoluteSize.X == 0 or absoluteSize.Y == 0 then
      return
    end
    local size = self.Root.Size
    local w = math.max(1, size.X.Offset + absoluteSize.X * size.X.Scale)
    local h = math.max(1, size.Y.Offset + absoluteSize.Y * size.Y.Scale)
    local scale = self._uiScale * (self._adaptive and Library._adaptiveFactor(absoluteSize) or 1)
    self._fitScale = math.min(scale, math.max(1, absoluteSize.X - 24) / w,
      math.max(1, absoluteSize.Y - 24) / h)
    if self._introDone and self.Open and not self.Minimized then
      tween(self.Scale, { Scale = self._fitScale }, arg and 0 or 0.16)
    end
    self:_fitExtras()
  end
  function Window:_fitExtras()
    local scale = self._fitScale or 1
    if self._fitToasts then self._fitToasts() end
    if self._fitIsland then self._fitIsland() end
    if self._openScale then self._openScale.Scale = scale end
    if self._toggleScale then tween(self._toggleScale, { Scale = scale }, 0) end
    if self._tip and self._tip.Shown then tween(self._tip.Scale, { Scale = scale }, 0) end
    for _, button in pairs({ self.OpenButton, self.ToggleButton }) do
      local position = button.AbsolutePosition - self.Gui.AbsolutePosition
      local bounds = self.Gui.AbsoluteSize - button.AbsoluteSize
      local target = Vector2.new(math.clamp(position.X, 0, math.max(0, bounds.X)),
        math.clamp(position.Y, 0, math.max(0, bounds.Y)))
      if (target - position).Magnitude > 0.5 then
        target += button.AbsoluteSize * button.AnchorPoint
        button.Position = UDim2.fromOffset(target.X, target.Y)
      end
    end
  end
  -- Library._adaptiveFactor(width): (internal) Adaptive factor.
  function Library._adaptiveFactor(width)
    if isTouchDevice then
      return 1
    end
    local amount = math.min(width.X / 1920, width.Y / 1020)
    if amount > 0.9 and amount < 1.15 then
      return 1
    end
    return math.clamp(math.floor(amount * 20 + 0.5) / 20, 0.85, 1.75)
  end
  -- Window:SetAdaptiveSize(value): Sets adaptive size.
  function Window:SetAdaptiveSize(value)
    if self._adaptive == (value ~= false) then return end
    self._adaptive = value ~= false
    self:_fitToScreen(true)
    self:_clampToScreen(true)
    self:_remember({ AdaptiveSize = self._adaptive })
  end
  -- Window:GetAdaptiveSize(): Returns adaptive size.
  function Window:GetAdaptiveSize()
    return self._adaptive ~= false
  end
  -- Window:SetUIScale(value): Sets uiscale.
  function Window:SetUIScale(value)
    if self._destroyed then return end
    value = math.clamp(Util.finite(value, 1), 0.6, 1.5)
    self.UIScale, self._uiScale = value, value
    self:_fitToScreen(true)
    self:_clampToScreen(true)
    for slider in pairs(self._scaleControls) do
      if not slider.Dragging then slider:Set(math.floor(value * 100 + 0.5), true) end
    end
    self:_remember({ UIScale = value })
  end
  -- Window:GetUIScale(): Returns uiscale.
  function Window:GetUIScale()
    return self._uiScale or 1
  end
  Library.DensityModes = { Compact = 0.55, Default = 1, Comfortable = 1.45 }
  Library.Density = 'Default'
  -- Library._spaced(value, arg): (internal) Spaced.
  function Library._spaced(value, arg)
    if value <= 0 then
      return 0
    end
    return math.max(math.floor(value * arg + (arg - 1) * 4 + 0.5), 0)
  end
  -- Library._space(layout, arg): (internal) Space.
  function Library._space(layout, arg)
    local entry = Library.DensityModes[Library.Density] or 1
    if layout:IsA('UIListLayout') or layout:IsA('UIGridLayout') then
      layout:SetAttribute('Space', arg)
      layout.Padding = UDim.new(0, Library._spaced(arg, entry))
    elseif layout:IsA('UIPadding') then
      layout:SetAttribute('SpaceL', arg[1])
      layout:SetAttribute('SpaceR', arg[2])
      layout:SetAttribute('SpaceT', arg[3])
      layout:SetAttribute('SpaceB', arg[4])
      layout.PaddingLeft = UDim.new(0, math.floor(arg[1] * math.sqrt(entry) + 0.5))
      layout.PaddingRight = UDim.new(0, math.floor(arg[2] * math.sqrt(entry) + 0.5))
      layout.PaddingTop = UDim.new(0, Library._spaced(arg[3], entry))
      layout.PaddingBottom = UDim.new(0, Library._spaced(arg[4], entry))
    end
    return layout
  end
  -- Library:SetDensity(value): Sets density.
  function Library:SetDensity(value)
    if type(value) == 'string' then
      for key in pairs(Library.DensityModes) do
        if key:lower() == value:lower() then
          value = key
          break
        end
      end
    end
    if not Library.DensityModes[value] then
      value = 'Default'
    end
    Library.Density = value
    for index, window in ipairs(Library.Windows) do
      if window.Gui and window.Gui.Parent then
        for index2, child in ipairs(window.Gui:GetDescendants()) do
          local attribute = child:GetAttribute('Space')
          if attribute then
            Library._space(child, attribute)
          elseif child:GetAttribute('SpaceL') then
            Library._space(
              child,
              {
                child:GetAttribute('SpaceL'),
                child:GetAttribute('SpaceR'),
                child:GetAttribute('SpaceT'),
                child:GetAttribute('SpaceB'),
              }
            )
          end
        end
      end
    end
    return value
  end
  -- Window:SetDensity(value): Sets density.
  function Window:SetDensity(value)
    return Library:SetDensity(value)
  end
  -- Window:GetDensity(): Returns density.
  function Window:GetDensity()
    return Library.Density
  end
  -- Window:_clampedCentre(vector): (internal) Clamped centre.
  function Window:_clampedCentre(vector)
    local absoluteSize = self.Gui.AbsoluteSize
    local size = self.Root.AbsoluteSize / 2
    return Vector2.new(
      math.clamp(
        vector.X,
        math.min(size.X, absoluteSize.X / 2),
        math.max(absoluteSize.X - size.X, absoluteSize.X / 2)
      ),
      math.clamp(
        vector.Y,
        math.min(size.Y, absoluteSize.Y / 2),
        math.max(absoluteSize.Y - size.Y, absoluteSize.Y / 2)
      )
    )
  end
  -- Window:_clampToScreen(): (internal) Clamp to screen.
  function Window:_clampToScreen(instant)
    if not self.KeepOnScreen or self._resizeActive then
      return
    end
    local root = self.Root
    local size = root.AbsolutePosition + root.AbsoluteSize / 2 - self.Gui.AbsolutePosition
    local centre = self:_clampedCentre(size)
    if (centre - size).Magnitude > 0.5 then
      self._clampTween = tween(
        root,
        { Position = UDim2.fromOffset(centre.X, centre.Y) },
        instant and 0 or 0.2,
        Enum.EasingStyle.Quint
      )
    end
  end
  -- Window:_createOpenButton(options): (internal) Create open button.
  function Window:_createOpenButton(options)
    local gui = self.Gui
    local button = create(
      'TextButton',
      {
        AnchorPoint = Vector2.new(0.5, 0),
        Position = UDim2.new(0.5, 0, 0, 14),
        Size = UDim2.fromOffset(0, 40),
        AutomaticSize = Enum.AutomaticSize.X,
        BackgroundColor3 = Theme.Background,
        BorderSizePixel = 0,
        Text = '',
        AutoButtonColor = false,
        ZIndex = 30,
        Parent = gui,
      }
    )
    addCorner(button, UDim.new(1, 0))
    addStroke(button, Theme.Stroke)
    addPadding(button, 12, 16)
    local image = create(
      'ImageLabel',
      {
        AnchorPoint = Vector2.new(0, 0.5),
        Position = UDim2.new(0, 0, 0.5, 0),
        Size = UDim2.fromOffset(20, 20),
        BackgroundTransparency = 1,
        ImageColor3 = Theme.Accent,
        ScaleType = Enum.ScaleType.Fit,
        ZIndex = 31,
        Parent = button,
      }
    )
    setIcon(image, options.Icon or Assets.Logo, true)
    createLabel({
      Position = UDim2.fromOffset(28, 0),
      Size = UDim2.new(0, 0, 1, 0),
      AutomaticSize = Enum.AutomaticSize.X,
      Text = options.Title or 'Darksoul UI',
      TextSize = 13,
      TextTruncate = Enum.TextTruncate.None,
      ZIndex = 31,
      Parent = button,
    })
    self.OpenButton = button
    self._openScale = create('UIScale', { Parent = button })
    local flag, flag2 = false, false
    local zero = Vector2.zero
    button.InputBegan:Connect(function(input)
      if isPressInput(input) then
        flag = true
        flag2 = false
        zero = getMousePosition() - button.AbsolutePosition
      end
    end)
    table.insert(
      self._connections,
      UserInputService.InputChanged:Connect(function(input)
        if not flag then
          return
        end
        if isMoveInput(input) then
          local position = getMousePosition() - zero - gui.AbsolutePosition
          if (position - (button.AbsolutePosition - gui.AbsolutePosition)).Magnitude > 3 then
            flag2 = true
          end
          button.AnchorPoint = Vector2.new(0, 0)
          button.Position = UDim2.fromOffset(
            math.clamp(position.X, 0, math.max(gui.AbsoluteSize.X - button.AbsoluteSize.X, 0)),
            math.clamp(position.Y, 0, math.max(gui.AbsoluteSize.Y - button.AbsoluteSize.Y, 0))
          )
        end
      end)
    )
    table.insert(
      self._connections,
      UserInputService.InputEnded:Connect(function(input)
        if flag and isPressInput(input) then
          flag = false
          if not flag2 then
            self:Toggle()
          end
        end
      end)
    )
  end
  -- Window:_toggleButtonAllowed(): (internal) Toggle button allowed.
  function Window:_toggleButtonAllowed()
    return self._toggleEnabled and (isTouchDevice or self._togglePlatform == 'Both')
  end
  function Window:_spinLogo()
    local rotor = self._logoRotor
    if self._destroyed or not rotor or not self.ToggleButton.Visible then return end
    local target = (self._spinTarget or 0) + 360
    self._spinTarget = target
    local spin = tween(rotor, { Rotation = target }, 0.5, Enum.EasingStyle.Quad)
    spin.Completed:Once(function()
      if not self._destroyed and self._spinTarget == target and rotor.Parent then
        rotor.Rotation = 0
        self._spinTarget = 0
      end
    end)
  end
  -- Window:_refreshToggleButton(): (internal) Refresh toggle button.
  function Window:_refreshToggleButton()
    local toggleButton = self.ToggleButton
    if not toggleButton then
      return
    end
    local flag = self._introStarted and not self._destroyed and self:_toggleButtonAllowed()
    if flag and not toggleButton.Visible then
      toggleButton.Visible = true
      toggleButton.Size = UDim2.fromOffset(0, 0)
      tween(
        toggleButton,
        { Size = UDim2.fromOffset(self._toggleSize, self._toggleSize) },
        0.45,
        Enum.EasingStyle.Quint
      )
    elseif not flag then
      toggleButton.Visible = false
    end
    local minimized = self.Minimized or not self.Open
    tween(
      self._toggleStroke,
      { Color = minimized and Theme.Accent or Theme.Stroke, Transparency = minimized and 0.3 or 0 },
      0.35
    )
    local toggleIcon = self._toggleIcon
    local previous = self._toggleMinimized
    self._toggleMinimized = minimized
    if previous ~= nil and previous ~= minimized then self:_spinLogo() end
    if not toggleIcon:GetAttribute('CustomIcon') then
      tween(toggleIcon, { ImageColor3 = minimized and Theme.Text or Theme.Accent }, 0.35)
    end
  end
  -- Window:_createToggleButton(gui): (internal) Create toggle button.
  function Window:_createToggleButton(gui)
    local gui2 = self.Gui
    local number = math.max(1, Util.finite(gui.Size, isTouchDevice and 56 or 50))
    local amount = math.floor(number * 0.46)
    self._toggleEnabled = gui.Enabled ~= false
    self._togglePlatform = gui.Platform == 'Both' and 'Both' or 'Mobile'
    self._toggleSize = number
    local button = create(
      'TextButton',
      {
        AnchorPoint = Vector2.new(0.5, 0.5),
        Position = gui.Position or UDim2.new(0, 18 + number / 2, 0.5, 0),
        Size = UDim2.fromOffset(number, number),
        BackgroundColor3 = Theme.Background,
        BorderSizePixel = 0,
        Text = '',
        AutoButtonColor = false,
        ClipsDescendants = true,
        Visible = false,
        ZIndex = 30,
        Parent = gui2,
      }
    )
    addCorner(button, UDim.new(0, 12))
    local stroke = addStroke(button, Theme.Stroke)
    -- Keep the actual image upright so older callers that reset it cannot cancel the spin.
    local rotor = create('Frame', {
      Name = 'LogoRotor',
      AnchorPoint = Vector2.new(0.5, 0.5),
      Position = UDim2.fromScale(0.5, 0.5),
      Size = UDim2.fromScale(1, 1),
      BackgroundTransparency = 1,
      Active = false,
      ZIndex = 31,
      Parent = button,
    })
    self._logoRotor = rotor
    local image = create(
      'ImageLabel',
      {
        AnchorPoint = Vector2.new(0.5, 0.5),
        Position = UDim2.fromScale(0.5, 0.5),
        Size = UDim2.fromOffset(amount, amount),
        BackgroundTransparency = 1,
        ImageColor3 = Theme.Accent,
        ScaleType = Enum.ScaleType.Fit,
        ZIndex = 31,
        Parent = rotor,
      }
    )
    local scale = create('UIScale', { Parent = button })
    self._toggleScale = scale
    self.ToggleButton = button
    self._toggleStroke = stroke
    self._toggleIcon = image
    self._toggleMinimized = false
    self:SetToggleButtonIcon(gui.Icon or 'layout-grid')
    local flag, flag2 = false, false
    local zero = Vector2.zero
    button.InputBegan:Connect(function(input)
      if isPressInput(input) then
        flag = true
        flag2 = false
        zero = getMousePosition() - button.AbsolutePosition
        tween(scale, { Scale = (self._fitScale or 1) * 0.94 }, 0.18, Enum.EasingStyle.Quint)
      end
    end)
    table.insert(
      self._connections,
      UserInputService.InputChanged:Connect(function(input)
        if not flag or not isMoveInput(input) then
          return
        end
        local position = getMousePosition() - zero - gui2.AbsolutePosition
        if (position - (button.AbsolutePosition - gui2.AbsolutePosition)).Magnitude > 3 then
          flag2 = true
        end
        if flag2 then
          button.AnchorPoint = Vector2.zero
          button.Position = UDim2.fromOffset(
            math.clamp(position.X, 0, math.max(gui2.AbsoluteSize.X - button.AbsoluteSize.X, 0)),
            math.clamp(position.Y, 0, math.max(gui2.AbsoluteSize.Y - button.AbsoluteSize.Y, 0))
          )
        end
      end)
    )
    table.insert(
      self._connections,
      UserInputService.InputEnded:Connect(function(input)
        if not flag or not isPressInput(input) then
          return
        end
        flag = false
        tween(scale, { Scale = self._fitScale or 1 }, 0.4, Enum.EasingStyle.Quint)
        if flag2 then
          return
        end
        playRipple(button)
        self:Toggle()
      end)
    )
  end
  -- Window:SetToggleButton(value): Sets toggle button.
  function Window:SetToggleButton(value)
    self._toggleEnabled = value ~= false
    self:_refreshToggleButton()
  end
  -- Window:SetToggleButtonPlatform(value): Sets toggle button platform.
  function Window:SetToggleButtonPlatform(value)
    self._togglePlatform = value == 'Both' and 'Both' or 'Mobile'
    self:_refreshToggleButton()
  end
  -- Window:SetToggleButtonIcon(value): Sets toggle button icon.
  function Window:SetToggleButtonIcon(value)
    local toggleIcon = self._toggleIcon
    if not toggleIcon then
      return
    end
    toggleIcon.Image = ''
    setIcon(toggleIcon, value)
    if toggleIcon.Image == '' then
      setIcon(toggleIcon, Assets.Logo)
    end
    if not toggleIcon:GetAttribute('CustomIcon') then
      tween(
        toggleIcon,
        { ImageColor3 = (self.Minimized or not self.Open) and Theme.Text or Theme.Accent },
        0
      )
    end
  end
  -- Window:_enableResize(vector): (internal) Enable resize.
  function Window:_enableResize(vector)
    local maxSize = self.MaxSize or Vector2.new(math.huge, math.huge)
    self._minSize = vector
    local root = self.Root
    local frame = create(
      'Frame',
      {
        AnchorPoint = Vector2.new(0.5, 0.5),
        Position = UDim2.new(1, 4, 1, 4),
        Size = UDim2.fromOffset(32, 32),
        BackgroundTransparency = 1,
        Active = true,
        ZIndex = 20,
        Parent = root,
      }
    )
    self._grip = frame
    local frame2 = create(
      'Frame',
      {
        AnchorPoint = Vector2.new(1, 1),
        Position = UDim2.fromOffset(12, 12),
        Size = UDim2.fromOffset(26, 26),
        BackgroundTransparency = 1,
        ZIndex = 20,
        Parent = frame,
      }
    )
    addCorner(frame2, UDim.new(0, 10))
    local stroke = create(
      'UIStroke',
      { Color = Theme.Muted, Thickness = 2, Transparency = 0.55, Parent = frame2 }
    )
    create(
      'UIGradient',
      {
        Rotation = 45,
        Transparency = NumberSequence.new({
          NumberSequenceKeypoint.new(0, 1),
          NumberSequenceKeypoint.new(0.55, 1),
          NumberSequenceKeypoint.new(0.85, 0),
          NumberSequenceKeypoint.new(1, 0),
        }),
        Parent = stroke,
      }
    )
    local function animate(active)
      tween(
        stroke,
        { Color = active and Theme.Accent or Theme.Muted, Transparency = active and 0 or 0.55 },
        active and 0.15 or 0.3,
        Enum.EasingStyle.Quint
      )
    end
    local value = 20
    local flag = false
    local zero = Vector2.zero
    local zero2 = Vector2.zero
    local zero3 = Vector2.zero
    local zero4 = Vector2.zero
    local zero5 = Vector2.zero
    local zero6 = Vector2.zero
    local function getRootSize()
      return self:GetSize()
    end
    local function normalizeAnchor()
      if root.AnchorPoint == Vector2.zero then
        return
      end
      if self._clampTween then
        self._clampTween:Cancel()
        self._clampTween = nil
      end
      local position = root.AbsolutePosition - self.Gui.AbsolutePosition
      root.AnchorPoint = Vector2.zero
      root.Position = UDim2.fromOffset(position.X, position.Y)
    end
    local function centerAnchor()
      local position = root.AbsolutePosition - self.Gui.AbsolutePosition
      local size = root.AbsoluteSize / 2
      root.AnchorPoint = Vector2.new(0.5, 0.5)
      root.Position = UDim2.fromOffset(position.X + size.X, position.Y + size.Y)
    end
    local function compute(vector2)
      return Vector2.new(
        math.floor(math.clamp(vector2.X, vector.X, maxSize.X) + 0.5),
        math.floor(math.clamp(vector2.Y, vector.Y, maxSize.Y) + 0.5)
      )
    end
    local resizeStep, stopResize
    frame.InputBegan:Connect(function(input)
      if not isPressInput(input) or self.Minimized or not self.Open then
        return
      end
      if not self._resizeActive then
        normalizeAnchor()
        zero3 = getRootSize()
        zero4 = Vector2.zero
        zero6 = zero3
      end
      self._resizeActive = true
      if not stopResize then stopResize = self:_listen('Render', resizeStep) end
      flag = true
      zero = zero3
      zero2 = getMousePosition()
      zero5 = compute(zero)
      animate(true)
    end)
    frame.MouseEnter:Connect(function()
      if not flag then
        animate(true)
      end
    end)
    frame.MouseLeave:Connect(function()
      if not flag then
        animate(false)
      end
    end)
    table.insert(
      self._connections,
      UserInputService.InputEnded:Connect(function(input)
        if flag and isPressInput(input) then
          flag = false
          animate(false)
        end
      end)
    )
    resizeStep = function(dt)
      if not self._resizeActive then
        return
      end
      if flag then
        local delta = (getMousePosition() - zero2) / self.Scale.Scale
        zero5 = compute(zero + delta)
      end
      local amount = math.min(dt, 1 / 30)
      local amount2 = math.exp(-value * amount)
      local offset = zero3 - zero5
      local velocity = (zero4 + offset * value) * amount
      zero4 = (zero4 - velocity * value) * amount2
      zero3 = zero5 + (offset + velocity) * amount2
      local vector2 = Vector2.new(math.floor(zero3.X + 0.5), math.floor(zero3.Y + 0.5))
      if vector2 ~= zero6 then
        zero6 = vector2
        root.Size = UDim2.fromOffset(vector2.X, vector2.Y)
      end
      if not flag and (zero3 - zero5).Magnitude < 0.3 and zero4.Magnitude < 3 then
        zero3 = zero5
        zero4 = Vector2.zero
        zero6 = zero5
        root.Size = UDim2.fromOffset(zero5.X, zero5.Y)
        centerAnchor()
        self._resizeActive = false
        if stopResize then
          stopResize()
          stopResize = nil
        end
        self:_fitToScreen()
        self:_clampToScreen()
      end
    end
  end
  -- Window:GetSize(): Returns size.
  function Window:GetSize()
    return Util.logicalSize(self.Root.Size, self.Gui.AbsoluteSize)
  end
  -- Window:SetSize(value, instant): Sets size.
  function Window:SetSize(value, instant)
    if typeof(value) == 'UDim2' then
      value = Util.logicalSize(value, self.Gui.AbsoluteSize)
    end
    if typeof(value) ~= 'Vector2' or self._resizeActive then
      return
    end
    local minSize = self._minSize or Vector2.zero
    local maxSize = self.MaxSize or Vector2.new(math.huge, math.huge)
    value = Vector2.new(
      math.floor(math.clamp(value.X, minSize.X, maxSize.X) + 0.5),
      math.floor(math.clamp(value.Y, minSize.Y, maxSize.Y) + 0.5)
    )
    if value == self:GetSize() then
      return
    end
    local duration = (instant or not self.Root.Visible) and 0 or 0.2
    tween(
      self.Root,
      { Size = UDim2.fromOffset(value.X, value.Y) },
      duration,
      Enum.EasingStyle.Quint
    )
    task.delay(duration + 0.02, function()
      if not self._destroyed then
        self:_fitToScreen()
        self:_clampToScreen()
      end
    end)
  end

  ------------------------------------------------------------------------------
  -- CONFIG SAVE / LOAD
  ------------------------------------------------------------------------------
  local CONFIG_VERSION = 1
  local CONFIG_CODE_PREFIX = 'darksoul:'
  -- configFilePath(window, name): Path of a config file inside the window config folder.
  local function configFilePath(window, name)
    return window.ConfigFolder .. '/' .. name .. '.json'
  end
  -- hasFileApi(): True when the executor supports writefile / readfile / isfile.
  local function hasFileApi()
    return type(writefile) == 'function'
      and type(readfile) == 'function'
      and type(isfile) == 'function'
  end
  -- ensureFolder(path): Creates every folder level of a path.
  local function ensureFolder(path)
    if not Util.validFolder(path) then return false, 'invalid folder' end
    if type(isfolder) ~= 'function' or type(makefolder) ~= 'function' then
      return true
    end
    return pcall(function()
      local text = ''
      for match in tostring(path):gmatch('[^/\\]+') do
        text = text == '' and match or text .. '/' .. match
        if not isfolder(text) then
          makefolder(text)
        end
      end
    end)
  end
  -- colorToHex6(color): Color3 to hex.
  local function colorToHex6(color)
    return string.format(
      '%02x%02x%02x',
      math.floor(color.R * 255 + 0.5),
      math.floor(color.G * 255 + 0.5),
      math.floor(color.B * 255 + 0.5)
    )
  end
  -- parseStoredColor(stored): Reads a saved color (hex / table) back into a Color3.
  local function parseStoredColor(stored)
    if type(stored) == 'table' then
      if type(stored.Hex) == 'string' then
        stored = stored.Hex
      elseif type(stored[1]) == 'number' then
        return Color3.new(stored[1], stored[2] or 0, stored[3] or 0)
      end
    end
    if type(stored) == 'string' then
      local capture, capture2, capture3 = stored:match('^%s*#?(%x%x)(%x%x)(%x%x)%s*$')
      if capture then
        return Color3.fromRGB(tonumber(capture, 16), tonumber(capture2, 16), tonumber(capture3, 16))
      end
    end
    return nil
  end
  -- serializeControl(control): Turns a control's state into a saveable value.
  local function serializeControl(control)
    local type2 = control._type
    local saved = control:Get()
    if type(control._saveValue) == 'function' then
      saved = control:_saveValue()
    end
    if type2 == 'Keybind' then
      return { Type = type2, Value = saved and saved.Name or nil }
    elseif type2 == 'ColorPicker' then
      return { Type = type2, Value = typeof(saved) == 'Color3' and { Hex = colorToHex6(saved) }
        or nil }
    end
    return { Type = type2, Value = saved }
  end
  -- applyStoredValue(control, entry, silent): Restores a saved value onto a control.
  local function applyStoredValue(control, entry, silent)
    local type2 = control._type
    if control._accessWindow and not control._accessWindow:_allow(control, true) then return end
    local savedValue = entry.Value
    if type2 == 'Keybind' then
      local key = Util.key(savedValue)
      if savedValue == nil or key then control:Set(key, silent) end
    elseif type2 == 'ColorPicker' then
      local result = parseStoredColor(savedValue)
      if result then
        control:Set(result, silent)
      end
    elseif type2 == 'Dropdown' then
      control:Set(savedValue, silent)
    elseif type2 == 'Toggle' then
      if type(savedValue) == 'boolean' then
        control:Set(savedValue, silent)
      end
    elseif type2 == 'Slider' or type2 == 'Stepper' or type2 == 'Progress' then
      local number = Util.finite(savedValue)
      if number then
        control:Set(number, silent)
      end
    elseif savedValue ~= nil then
      control:Set(savedValue, silent)
    end
  end
  -- isValueCompatible(control, entry): Checks a saved entry matches the control type.
  local function isValueCompatible(control, entry)
    return type(entry) == 'table' and (entry.Type == nil or entry.Type == control._type)
  end
  -- collectControlValues(window): Collects the values of all flagged controls.
  local function collectControlValues(window)
    local data = {}
    if window and window._pendingFlags then
      for key, pendingFlag in pairs(window._pendingFlags) do
        data[key] = pendingFlag.Entry
      end
    end
    for key, flag in pairs(window.Flags) do
      if flag._type and type(flag.Get) == 'function' then
        local ok, result = pcall(serializeControl, flag)
        if ok then
          data[key] = result
        end
      end
    end
    return data
  end
  -- Window:_applyFlags(map, fn): (internal) Apply flags.
  function Window:_applyFlags(map, fn)
    fn = fn == true
    self._pendingFlags = {}
    for key, item in pairs(map) do
      local entry = self.Flags[key]
      if entry and type(entry.Set) == 'function' then
        if isValueCompatible(entry, item) then
          pcall(applyStoredValue, entry, item, fn)
        end
      elseif type(item) == 'table' then
        self._pendingFlags[key] = { Entry = item, Silent = fn }
      end
    end
  end
  -- Window:_flagCreated(flagName, fn): (internal) Flag created.
  function Window:_flagCreated(flagName, fn)
    self.Flags[flagName] = fn
    local ok, result = pcall(serializeControl, fn)
    if ok then
      fn._defaultEntry = result
    end
    local entry = self._pendingFlags and self._pendingFlags[flagName]
    if not entry then
      return
    end
    task.defer(function()
      if
        self._pendingFlags[flagName] ~= entry
        or self.Flags[flagName] ~= fn
        or fn._destroyed
      then
        return
      end
      self._pendingFlags[flagName] = nil
      if isValueCompatible(fn, entry.Entry) then
        pcall(applyStoredValue, fn, entry.Entry, entry.Silent)
      end
    end)
  end
  -- Window:_configChanged(): (internal) Config changed.
  function Window:_configChanged()
    for index, configListener in ipairs(self._configListeners) do
      safeCall(configListener)
    end
  end
  -- Window:OnConfigChanged(listener): On config changed.
  function Window:OnConfigChanged(listener)
    table.insert(self._configListeners, listener)
    return function()
      local index = table.find(self._configListeners, listener)
      if index then
        table.remove(self._configListeners, index)
      end
    end
  end
  -- isValidConfigName(name): Config names may not contain path characters.
  local function isValidConfigName(name)
    return type(name) == 'string' and name:find('%S') ~= nil
      and not name:find('[\\/:%*%?"<>|%c]') and not name:match('[%. ]$')
  end
  -- encodeConfigPayload(window, name, values): Builds the shareable JSON payload.
  local function encodeConfigPayload(window, name, values)
    return HttpService:JSONEncode({
      Folder = window.ConfigFolder,
      Name = name,
      Version = CONFIG_VERSION,
      Config = HttpService:JSONEncode(values),
    })
  end
  do
    local BASE64_ALPHABET = [[ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/]]
    local base64Lookup = {}
    for i = 1, #BASE64_ALPHABET do
      base64Lookup[BASE64_ALPHABET:byte(i)] = i - 1
    end
    -- decodeBase64Config(text): Base64 decode used by config codes.
    local function decodeBase64Config(text)
      if string.len(text) % 4 ~= 0 then
        return nil
      end
      local list = {}
      for i = 1, string.len(text), 4 do
        local bits, counter = 0, 0
        for j = 0, 3 do
          local byte = text:byte(i + j)
          local entry = base64Lookup[byte]
          if byte == 61 and i + 3 >= string.len(text) then
            counter = counter + (1)
            entry = 0
          elseif entry == nil or counter > 0 then
            return nil
          end
          bits = bits * 64 + entry
        end
        if counter > 2 then
          return nil
        end
        local text2 = string.char(
          bit32.extract(bits, 16, 8),
          bit32.extract(bits, 8, 8),
          bit32.extract(bits, 0, 8)
        )
        table.insert(list, text2:sub(1, 3 - counter))
      end
      return table.concat(list)
    end
    -- decodeConfigCode(code): Decodes a pasted "darksoul:" config code.
    local function decodeConfigCode(code)
      local ok, result = true, code
      if type(code) == 'string' then
        code = code:match('^%s*(.-)%s*$')
        if code:sub(1, #CONFIG_CODE_PREFIX) == CONFIG_CODE_PREFIX then
          code = decodeBase64Config((code:sub(#CONFIG_CODE_PREFIX + 1):gsub('%s', '')))
          if not code then return nil, 'invalid config code' end
        end
        ok, result = pcall(function() return HttpService:JSONDecode(code) end)
      end
      if not ok or type(result) ~= 'table' then
        return nil, 'invalid config code'
      end
      local state = {}
      if
        type(result.Config) == 'string' or (
          type(result.Config) == 'table' and result.Config.Type == nil
        )
      then
        state.Folder = type(result.Folder) == 'string' and result.Folder or nil
        state.Name = type(result.Name) == 'string' and result.Name or nil
        state.Version = tonumber(result.Version)
        local config = result.Config
        if type(config) == 'string' then
          ok, config = pcall(function()
            return HttpService:JSONDecode(result.Config)
          end)
          if not ok then
            return nil, 'invalid config code'
          end
        end
        if type(config) ~= 'table' then
          return nil, 'invalid config code'
        end
        result = config
      end
      for key, resultItem in pairs(result) do
        if type(key) ~= 'string' or type(resultItem) ~= 'table' then
          return nil, 'invalid config code'
        end
      end
      return result, state
    end
    -- writeConfig(window, name, values): Writes a config file.
    local function writeConfig(window, name, values)
      if not isValidConfigName(name) then
        return false, 'invalid config name'
      end
      if not hasFileApi() then
        return false, 'file API unavailable'
      end
      local ok, result = pcall(encodeConfigPayload, window, name, values)
      if not ok then
        return false, 'could not encode config'
      end
      local folderReady, folderError = ensureFolder(window.ConfigFolder)
      if not folderReady then return false, folderError end
      return pcall(writefile, configFilePath(window, name), result)
    end
    -- readConfig(window, name): Reads a config file.
    local function readConfig(window, name)
      if not hasFileApi() then
        return nil, 'file API unavailable'
      end
      if not isValidConfigName(name) then
        return nil, 'invalid config name'
      end
      local result = configFilePath(window, name)
      if not Util.exists(isfile, result) then
        return nil, 'no config named ' .. tostring(name)
      end
      local ok, result2 = pcall(readfile, result)
      if not ok or type(result2) ~= 'string' then
        return nil, 'could not read ' .. name
      end
      local values, meta = decodeConfigCode(result2)
      if not values then
        return nil, 'config is not valid JSON'
      end
      return values, meta
    end
    -- Window:ConfigExists(name): Config exists.
    function Window:ConfigExists(name)
      return isValidConfigName(name) and hasFileApi() and Util.exists(isfile, configFilePath(self, name)) or false
    end
    -- Window:SaveConfig(name): Saves all flagged controls to a config file.
    function Window:SaveConfig(name)
      name = name or self.ConfigName
      if not name then
        return false, 'no config name'
      end
      local ok, err = writeConfig(self, name, collectControlValues(self))
      if ok then
        self.ConfigName = name
      end
      return ok, err
    end
    -- Window:LoadConfig(name, fn): Loads a saved config.
    function Window:LoadConfig(name, fn)
      name = name or self.ConfigName
      if not name then
        return false, 'no config name'
      end
      local config, err = readConfig(self, name)
      if not config then
        return false, err
      end
      self:_applyFlags(config, fn)
      self.ConfigName = name
      self.LoadedConfig = name
      self:_configChanged()
      return true
    end
    -- Window:DeleteConfig(name): Delete config.
    function Window:DeleteConfig(name)
      if not hasFileApi() or type(delfile) ~= 'function' then
        return false, 'file API unavailable'
      end
      if not isValidConfigName(name) then
        return false, 'invalid config name'
      end
      local result = configFilePath(self, name)
      if not Util.exists(isfile, result) then
        return false, 'no config named ' .. name
      end
      local ok, result2 = pcall(delfile, result)
      if not ok then
        return false, result2
      end
      if self.LoadedConfig == name then
        self.LoadedConfig = nil
      end
      if self.ConfigName == name then self.ConfigName = nil end
      for _, scope in ipairs({ 'Global', 'Account' }) do
        if self:GetAutoload(scope) == name then
          local path = self.ConfigFolder .. (scope == 'Global' and '/autoload.txt'
            or ('/autoload_' .. tostring(LocalPlayer.UserId) .. '.txt'))
          pcall(delfile, path)
        end
      end
      self:_configChanged()
      return true
    end
    -- Window:RenameConfig(name, name2): Rename config.
    function Window:RenameConfig(name, name2)
      if not isValidConfigName(name) then return false, 'invalid config name' end
      if not isValidConfigName(name2) then
        return false, 'invalid config name'
      end
      if name == name2 then
        return self:ConfigExists(name)
      end
      if type(delfile) ~= 'function' then return false, 'file deletion unavailable' end
      if self:ConfigExists(name2) then
        return false, name2 .. ' already exists'
      end
      local config, err = readConfig(self, name)
      if not config then
        return false, err
      end
      local ok
      ok, err = writeConfig(self, name2, config)
      if not ok then
        return false, err
      end
      local removed, reason = pcall(delfile, configFilePath(self, name))
      if not removed or self:ConfigExists(name) then
        return false, reason or 'copy saved, original file could not be removed'
      end
      if self.LoadedConfig == name then
        self.LoadedConfig = name2
      end
      if self.ConfigName == name then
        self.ConfigName = name2
      end
      for index, item in ipairs({ 'Global', 'Account' }) do
        if self:GetAutoload(item) == name then
          self:SetAutoload(name2, item)
        end
      end
      self:_configChanged()
      return true
    end
    -- Window:ListConfigs(): List configs.
    function Window:ListConfigs()
      local list = {}
      if
        type(listfiles) ~= 'function'
        or type(isfolder) ~= 'function'
        or not Util.exists(isfolder, self.ConfigFolder)
      then
        return list
      end
      for index, resultItem in ipairs(Util.list(self.ConfigFolder)) do
        local match = resultItem:match('([^/\\]+)%.json$')
        if match then
          table.insert(list, match)
        end
      end
      table.sort(list, function(left, right)
        return left:lower() < right:lower()
      end)
      return list
    end
    -- Window:ResetConfig(arg): Reset config.
    function Window:ResetConfig(arg)
      self._pendingFlags = {}
      for key, flag in pairs(self.Flags) do
        if flag._defaultEntry and type(flag.Set) == 'function' then
          pcall(applyStoredValue, flag, flag._defaultEntry, arg == true)
        end
      end
      self:_configChanged()
      return true
    end
    -- deleteFolder(path): Deletes a folder if possible.
    local function deleteFolder(path)
      if not Util.validFolder(path) or type(isfolder) ~= 'function' then return false end
      local ok, found = pcall(isfolder, path)
      if not ok then return false end
      if not found then return true end
      if type(delfolder) ~= 'function' then return false end
      if not pcall(delfolder, path) then return false end
      local verified, remains = pcall(isfolder, path)
      return verified and not remains
    end
    -- Window:ClearWorkspace(): Clear workspace.
    function Window:ClearWorkspace()
      local result = deleteFolder(self.ConfigFolder)
      if not result then return false, 'could not clear configuration folder' end
    self:_cancelValidation()
    self:_setAccess(nil)
    self:_showKey('')
    self._appearancePending = nil
      self.ConfigName = nil
      self._pendingFlags = {}
      self.LoadedConfig = nil
      for index, item in ipairs(self._workspaceListeners or {}) do
        safeCall(item)
      end
      self:_configChanged()
      return result
    end
    -- Window:ExportConfig(name): Returns a shareable JSON config. DecodeConfig also accepts darksoul: codes.
    function Window:ExportConfig(name)
      local config, err
      if name then
        config, err = readConfig(self, name)
        if not config then
          return nil, err
        end
      else
        config = collectControlValues(self)
        name = self.LoadedConfig or self.ConfigName
      end
      local ok, result = pcall(encodeConfigPayload, self, name, config)
      if not ok then
        return nil, 'could not encode config'
      end
      return result
    end
    -- Window:DecodeConfig(code): Decode config.
    function Window:DecodeConfig(code)
      return decodeConfigCode(code)
    end
    -- Window:ImportConfig(code, name, force): Imports a config code or table.
    function Window:ImportConfig(code, name, force)
      local values, meta = decodeConfigCode(code)
      if not values then
        return false, meta
      end
      if not force and meta.Folder and meta.Folder ~= self.ConfigFolder then
        return false, 'config is for ' .. meta.Folder
      end
      if name == true then
        name = meta.Name
        if not isValidConfigName(name) then
          return false, 'config has no usable name'
        end
      end
      if name then
        local ok, err = writeConfig(self, name, values)
        if not ok then
          return false, err
        end
      end
      self:_applyFlags(values)
      if name then
        self.ConfigName = name
        self.LoadedConfig = name
      end
      self:_configChanged()
      return true, nil, name
    end
  end
  -- readFileSafe(path): readfile wrapped in pcall.
  local function readFileSafe(path)
    if not hasFileApi() or not Util.exists(isfile, path) then
      return nil
    end
    local ok, result = pcall(readfile, path)
    if ok and type(result) == 'string' and result ~= '' then
      return result
    end
    return nil
  end
  -- deleteFileSafe(path): delfile wrapped in pcall.
  local function deleteFileSafe(path)
    if not hasFileApi() then return false, 'file API unavailable' end
    local ok, found = pcall(isfile, path)
    if not ok then return false, found end
    if not found then return true end
    if type(delfile) ~= 'function' then return false, 'file deletion unavailable' end
    return pcall(delfile, path)
  end
  local function settingsPath(window)
    return window.ConfigFolder .. '/configsettings.txt'
  end
  -- Window:_readConfigSettings(): (internal) Read config settings.
  function Window:_readConfigSettings()
    local fileSafe = readFileSafe(settingsPath(self))
    if fileSafe then
      local ok, result = pcall(function()
        return HttpService:JSONDecode(fileSafe)
      end)
      if ok and type(result) == 'table' then
        return result
      end
    end
    return {}
  end
  -- Window:_writeConfigSettings(map): (internal) Write config settings.
  function Window:_writeConfigSettings(map)
    if not hasFileApi() then
      return false, 'file API unavailable'
    end
    local settings = self:_readConfigSettings()
    for key, item in pairs(map) do
      settings[key] = item
    end
    local folderReady, folderError = ensureFolder(self.ConfigFolder)
    if not folderReady then return false, folderError end
    return pcall(function()
      writefile(settingsPath(self), HttpService:JSONEncode(settings))
    end)
  end

  function Window:_flushAppearance()
    Util.cancel(self, '_saveTimer')
    local pending = self._appearancePending
    self._appearancePending = nil
    if pending then return self:_writeConfigSettings(pending) end
    return true
  end
  function Window:_remember(changes)
    if self._destroyed or not hasFileApi() then return end
    self._appearancePending = self._appearancePending or {}
    for key, value in pairs(changes) do self._appearancePending[key] = value end
    Util.cancel(self, '_saveTimer')
    self._saveTimer = task.delay(0.25, function()
      self._saveTimer = nil
      self:_flushAppearance()
    end)
  end
  local function autoloadPath(window, scope)
    if scope == 'Account' then
      return window.ConfigFolder
        .. '/autoload_'
        .. tostring(LocalPlayer and LocalPlayer.UserId or 0)
        .. '.txt'
    end
    return window.ConfigFolder .. '/autoload.txt'
  end
  -- Window:GetAutoloadMode(): Returns autoload mode.
  function Window:GetAutoloadMode()
    return self:_readConfigSettings().AutoloadMode == 'Account' and 'Account' or 'Global'
  end
  -- Window:GetAutoload(scope): Returns autoload.
  function Window:GetAutoload(scope)
    if scope then
      return readFileSafe(autoloadPath(self, scope))
    end
    return readFileSafe(autoloadPath(self, 'Account')) or readFileSafe(autoloadPath(self, 'Global'))
  end
  -- Window:SetAutoload(value, scope): Sets autoload.
  function Window:SetAutoload(value, scope)
    if not hasFileApi() then
      return false, 'file API unavailable'
    end
    scope = scope or self:GetAutoloadMode()
    local flag, current = true, nil
    if value == nil or value == '' then
      flag, current = deleteFileSafe(autoloadPath(self, scope))
      if not flag then return false, current end
      if scope == 'Global' then
        flag, current = deleteFileSafe(autoloadPath(self, 'Account'))
      end
    else
      if not isValidConfigName(value) then return false, 'invalid config name' end
      local folderReady, folderError = ensureFolder(self.ConfigFolder)
      if not folderReady then return false, folderError end
      flag, current = pcall(writefile, autoloadPath(self, scope), tostring(value))
      if flag and scope == 'Global' then
        flag, current = deleteFileSafe(autoloadPath(self, 'Account'))
      end
    end
    self:_configChanged()
    return flag, current
  end
  -- Window:SetAutoloadMode(value): Sets autoload mode.
  function Window:SetAutoloadMode(value)
    value = value == 'Account' and 'Account' or 'Global'
    if value == self:GetAutoloadMode() then
      return true
    end
    local autoload = self:GetAutoload()
    local ok, err = self:_writeConfigSettings({ AutoloadMode = value })
    if not ok then
      return false, err
    end
    local oldScope = value == "Account" and "Global" or "Account"
    if autoload then
      local saved, reason = self:SetAutoload(autoload, value)
      if not saved then
        self:_writeConfigSettings({ AutoloadMode = oldScope })
        return false, reason
      end
    end
    local cleared, reason = deleteFileSafe(autoloadPath(self, oldScope))
    if not cleared then return false, reason end
    self:_configChanged()
    return true
  end
  -- Window:LoadAutoload(fn): Load autoload.
  function Window:LoadAutoload(fn)
    local autoload = self:GetAutoload()
    if not autoload then
      return false, 'no autoload config'
    end
    return self:LoadConfig(autoload, fn)
  end
  --------------------------------------------------------------------------
  -- Access is window-local. A saved string is only input to the validator.
  --------------------------------------------------------------------------
  function Window:HasAccess(requirement)
    if self._destroyed then return false end
    if not requirement then return true end
    if not self._premium or (self._expiresAt and os.time() >= self._expiresAt) then return false end
    return requirement == true or (type(requirement) == 'string' and self._grants[requirement] == true)
  end

  function Window:_lockedNotice()
    if self._destroyed or (self._lastLock and os.clock() - self._lastLock < 0.6) then return end
    self._lastLock = os.clock()
    self:Notify({ Title = 'Feature locked', Content = 'Redeem a valid key to unlock this feature.', Type = 'Warning' })
  end

  function Window:_allow(item, silent, requirement)
    local allowed = self:HasAccess(requirement)
    while allowed and item do
      allowed = not item._destroyed and self:HasAccess(item._lock)
      item = item._accessParent or item.Parent
    end
    if not allowed and not silent then self:_lockedNotice() end
    return allowed
  end

  function Window:_bindAccess(item, parent, requirement, frame, kind, options)
    if not requirement and not (parent and parent._accessWindow) then return end
    item._lock, item._accessWindow, item._accessParent = requirement, self, parent
    self._accessItems[item] = true
    if kind == 'tab' then
      item._lockTitle = item._label
    elseif requirement and frame then
      local guard = create('TextButton', {
        Name = 'Locked', Size = UDim2.fromScale(1, 1), Active = true,
        Text = '', BackgroundColor3 = Theme.Background, BackgroundTransparency = 0.52,
        BorderSizePixel = 0, ZIndex = 90, AutoButtonColor = false, Parent = frame,
      })
      addCorner(guard)
      local chip = createLabel({
        Size = UDim2.fromOffset(58, 22), AnchorPoint = Vector2.new(1, 0.5),
        Position = UDim2.new(1, -6, 0.5, 0), BackgroundColor3 = Theme.Surface3,
        BackgroundTransparency = 0, FontFace = Fonts.Bold, Text = 'Locked',
        TextXAlignment = Enum.TextXAlignment.Center, TextSize = 11,
        TextColor3 = Theme.Warning, Parent = guard,
      })
      addCorner(chip, UDim.new(0, 6))
      guard.MouseButton1Click:Connect(function() self:_lockedNotice() end)
      item._guard = guard
    end
    if options then
      for _, field in ipairs({ 'Callback', 'OnRelease', 'OnChanged' }) do
        local fn = options[field]
        if type(fn) == 'function' then
          if field == 'Callback' and item._type == 'Toggle' then item._offCallback = fn end
          options[field] = function(...)
            if self:_allow(item) then return fn(...) end
            return nil
          end
        end
      end
      local set = item.Set
      if set then
        item._rawSet = set
        item.Set = function(control, ...)
          if not self:_allow(item) then return false end
          return set(control, ...)
        end
      end
    end
    self:_paintLock(item)
  end

  function Window:_paintLock(item)
    local locked = not self:_allow(item, true)
    if item._accessBody then item._accessBody.Visible = not locked end
    if item._guard then item._guard.Visible = locked end
    if item._lockTitle then item._lockTitle.Text = (locked and '[Locked] ' or '') .. item.Name end
    if locked then
      if item._onHide then item._onHide() end
      if item.Open and item.SetOpen then item:SetOpen(false) end
      if item._popped and item.Dock then item:Dock() end
      if item._type == 'Toggle' and item.Value and item._rawSet then
        item._rawSet(item, false, true)
        safeCall(item._offCallback, false)
      end
    end
  end

  function Window:_updateTier()
    if not self.TierLabel then return end
    local premium = self:HasAccess(true)
    self.TierLabel.Text = premium and 'Premium' or 'Free'
    tween(self.TierLabel, { TextColor3 = premium and Color3.fromRGB(255, 218, 89) or Theme.Accent }, 0)
  end

  function Window:_setAccess(result)
    local changed = self._premium ~= (result ~= nil)
    local previous = self._grants
    self._premium = result ~= nil
    self._expiresAt = result and result.ExpiresAt or nil
    self._grants = {}
    if result and type(result.Grants) == 'table' then
      for name, grant in pairs(result.Grants) do
        if type(name) == 'number' and type(grant) == 'string' then self._grants[grant] = true
        elseif type(name) == 'string' and grant == true then self._grants[name] = true end
      end
    end
    for name in pairs(previous) do if not self._grants[name] then changed = true end end
    for name in pairs(self._grants) do if not previous[name] then changed = true end end
    self:_updateTier()
    if not changed then return end
    if self._dialog and self._dialog._featureList then self._dialog.Close() end
    self:_closePopups()
    for item in pairs(self._accessItems) do
      if not item._destroyed then self:_paintLock(item) end
    end
    local current = self.CurrentTab
    if current and not self:_allow(current, true) then
      self:_settleTransition()
      current._page.Visible = false
      tween(current._label, { TextColor3 = Theme.Muted }, 0)
      if current._icon then setIconColor(current._icon, Theme.Muted, false, 0) end
      self.CurrentTab = nil
      self.Indicator.Visible = false
    end
    for _, tab in ipairs(self.Tabs) do
      if self:_allow(tab, true) then
        if not self.CurrentTab then self:SelectTab(tab) end
        if tab._subTabs and (not tab.CurrentSubTab or not self:_allow(tab.CurrentSubTab, true)) then
          if tab.CurrentSubTab then
            tab.CurrentSubTab._frame.Visible = false
            tab.CurrentSubTab = nil
          end
          for _, sub in ipairs(tab._subTabs) do
            if self:_allow(sub, true) then
              tab:SelectSubTab(sub, true)
              break
            end
          end
        end
      end
    end
    self:_refreshActivity()
  end

  Library._themeListeners = {}
  function Util.cancel(window, field)
    local thread = window[field]
    window[field] = nil
    if thread and thread ~= coroutine.running() then pcall(task.cancel, thread) end
  end
  function Window:_keyPath()
    local id = tostring(self._keySystem.StorageId or game.GameId or game.PlaceId):gsub('[^%w_-]', '_')
    return self.ConfigFolder .. '/key_' .. id:sub(1, 64) .. '_' .. tostring(LocalPlayer.UserId) .. '.txt'
  end
  function Window:_storeKey(value)
    local config = self._keySystem
    if config.Persist == false then return true end
    if type(config.Save) == 'function' then
      local ok, saved = pcall(config.Save, value)
      return ok and saved ~= false
    end
    if not hasFileApi() then return false end
    if value == '' and deleteFileSafe(self:_keyPath()) then return true end
    if not ensureFolder(self.ConfigFolder) then return false end
    return pcall(writefile, self:_keyPath(), value)
  end
  function Window:_showKey(key)
    self._keyText = key
    for input in pairs(self._keyInputs) do input:Set(key) end
  end
  function Window:_cancelValidation()
    self._accessVersion += 1
    for _, field in ipairs({ '_keyTimer', '_keyTimeout', '_keyWorker', '_expiryTask' }) do
      Util.cancel(self, field)
    end
  end
  function Window:_loadKey()
    local config, version = self._keySystem, self._accessVersion
    if config.Persist == false or type(config.Validate) ~= 'function' then return end
    task.defer(function()
      if self._destroyed or self._accessVersion ~= version then return end
      local ok, value
      if type(config.Load) == 'function' then ok, value = pcall(config.Load)
      else ok, value = true, readFileSafe(self:_keyPath()) end
      if self._destroyed or self._accessVersion ~= version then return end
      if ok and type(value) == 'string' and #value <= 4096 and value:match('%S') then
        self:_showKey(value)
        self:RedeemKey(value, 'restore')
      end
    end)
  end

  function Window:RedeemKey(value, reason)
    if self._destroyed then return false end
    local key = type(value) == 'string' and value:match('^%s*(.-)%s*$') or ''
    local config = self._keySystem
    local function reject(message)
      self:Notify({ Title = 'Key verification', Content = message, Type = 'Error' })
      return false
    end
    if key == '' or #key > 4096 then return reject('Enter a valid key.') end
    if type(config.Validate) ~= 'function' then return reject('No key validator is configured.') end
    self:_cancelValidation()
    local version = self._accessVersion
    local function live()
      return not self._destroyed and self._accessVersion == version
    end
    local function expireAt(deadline)
      if not deadline then return end
      self._expiryTask = task.delay(math.max(0, deadline - os.time()), function()
        self._expiryTask = nil
        if not live() then return end
        self:_cancelValidation()
        self:_setAccess(nil)
        self:_showKey('')
        self:_storeKey('')
        reject('Your key has expired.')
      end)
    end
    if reason == 'refresh' then expireAt(self._expiresAt)
    elseif self._premium then self:_setAccess(nil) end
    local function finish(ok, response)
      if not live() then return end
      Util.cancel(self, '_keyTimeout')
      Util.cancel(self, '_expiryTask')
      if response == true then response = { Valid = true } end
      local result = ok and type(response) == 'table' and response or {}
      local expiry = result.ExpiresAt
      local expired = expiry ~= nil and (not Util.finite(expiry) or tonumber(expiry) <= os.time())
      if result.Valid ~= true or expired or result.Revoked == true then
        self:_setAccess(nil)
        if ok and (reason == 'restore' or reason == 'refresh' or key == self._keyText) then
          self:_showKey('')
          self:_storeKey('')
        end
        reject(not ok and 'Verification unavailable. Try again.'
          or (expired and 'This key has expired.' or 'Invalid or revoked key.'))
        return
      end
      self:_setAccess({ Grants = result.Grants, ExpiresAt = tonumber(expiry) })
      if not live() then return end
      expireAt(self._expiresAt)
      self._keyTimer = task.delay(math.clamp(Util.finite(config.RecheckSeconds, 300), 5, 86400), function()
        self._keyTimer = nil
        if live() then self:RedeemKey(key, 'refresh') end
      end)
      if reason ~= 'refresh' then self:_showKey(key) end
      if not reason then
        local saved = self:_storeKey(key)
        self:Notify({ Title = 'Premium unlocked', Type = saved and 'Success' or 'Warning',
          Content = saved and 'Key verified.' or 'Key verified. Local storage is unavailable.' })
      end
    end
    self._keyTimeout = task.delay(math.clamp(Util.finite(config.Timeout, 15), 1, 120), function()
      self._keyTimeout = nil
      if live() then
        Util.cancel(self, '_keyWorker')
        finish(false)
        self._accessVersion += 1
      end
    end)
    self._keyWorker = task.defer(function()
      local ok, response = pcall(config.Validate, key, { UserId = LocalPlayer.UserId,
        PlaceId = game.PlaceId, Reason = reason or 'redeem' })
      if live() then
        self._keyWorker = nil
        finish(ok, response)
      end
    end)
    return true
  end

  -- parseColor(value): Accepts Color3 / hex string / table and returns a Color3.
  local function parseColor(value)
    if typeof(value) == 'Color3' then
      return value
    elseif type(value) == 'string' then
      local capture, capture2, capture3 = value:match('^%s*#?(%x%x)(%x%x)(%x%x)%s*$')
      if capture then
        return Color3.fromRGB(tonumber(capture, 16), tonumber(capture2, 16), tonumber(capture3, 16))
      end
    elseif type(value) == 'table' then
      local entry, entry2, entry3 = value[1] or value.R, value[2] or value.G, value[3] or value.B
      if tonumber(entry) and tonumber(entry2) and tonumber(entry3) then
        return Color3.fromRGB(tonumber(entry), tonumber(entry2), tonumber(entry3))
      end
    end
    return nil
  end
  -- colorToHexString(color): Color3 to #RRGGBB.
  local function colorToHexString(color)
    return string.format(
      '#%02X%02X%02X',
      math.floor(color.R * 255 + 0.5),
      math.floor(color.G * 255 + 0.5),
      math.floor(color.B * 255 + 0.5)
    )
  end
  Library._toneTags = {}
  for index, themeKey in ipairs(themeKeys) do
    Library._toneTags[string.lower(themeKey)] = themeKey
  end
  -- Library._color(value): (internal) Color.
  function Library._color(value)
    if type(value) == 'string' then
      local entry = Library._toneTags[string.lower(value)]
      if entry then
        return Theme[entry]
      end
    end
    return parseColor(value)
  end
  -- Library._rich(text): (internal) Rich.
  function Library._rich(text)
    text = tostring(text == nil and '' or text)
    if not string.find(text, '<', 1, true) then
      return text
    end
    return (
      string.gsub(text, '<(/?)(%a+%d*)>', function(match, match2)
        local entry = Library._toneTags[string.lower(match2)]
        if not entry then
          return nil
        end
        if match == '/' then
          return '</font>'
        end
        return '<font color="' .. colorToHexString(Theme[entry]) .. '">'
      end)
    )
  end
  -- Library.Colorize(...): Colorize.
  function Library.Colorize(...)
    local list = { ... }
    if list[1] == Library then
      table.remove(list, 1)
    end
    local text, entry = tostring(list[1] == nil and '' or list[1]), list[2]
    local entry2 = type(entry) == 'string' and Library._toneTags[string.lower(entry)]
    if entry2 then
      return '<' .. entry2 .. '>' .. text .. '</' .. entry2 .. '>'
    end
    local color = parseColor(entry)
    if not color then
      return text
    end
    return '<font color="' .. colorToHexString(color) .. '">' .. text .. '</font>'
  end
  -- Library:SetCornerRadius(value, arg): Sets corner radius.
  function Library:SetCornerRadius(value, arg)
    value = math.clamp(math.floor((tonumber(value) or 10) + 0.5), 0, 20)
    Library.Roundness = value / 10
    for key, cornerBas in pairs(Library._cornerBases) do
      if not key.Parent then
        Library._cornerBases[key] = nil
      else
        local udim = UDim.new(0, math.floor(cornerBas * Library.Roundness + 0.5))
        if arg then
          key.CornerRadius = udim
        else
          tween(key, { CornerRadius = udim }, 0.25, Enum.EasingStyle.Quint)
        end
      end
    end
    return value
  end
  -- Library:GetCornerRadius(): Returns corner radius.
  function Library:GetCornerRadius()
    return math.floor(Library.Roundness * 10 + 0.5)
  end
  -- Library:SetTheme(value, arg): Switches the active theme by preset name or custom table.
  function Library:SetTheme(value, arg, name)
    local previous = Library.ThemeName
    if type(value) == 'string' then
      local entry = Library.ThemePresets[value]
      if not entry then
        return false
      end
      Library.ThemeName = value
      value = entry
    elseif type(value) ~= 'table' then
      return false
    else
      Library.ThemeName = name
    end
    local flag = false
    for index, themeKey in ipairs(themeKeys) do
      local color = parseColor(value[themeKey])
      if color and color ~= Theme[themeKey] then
        Theme[themeKey] = color
        flag = true
      end
    end
    if not flag and previous == Library.ThemeName then
      return true
    end
    rebuildColorLookup()
    pruneAll()
    applyThemeColors()
    for key, themeBinding in pairs(themeBindings) do
      if key.Parent then
        pcall(themeBinding)
      end
    end
    for index, themeListener in ipairs(Library._themeListeners) do
      pcall(themeListener)
    end
    for _, window in ipairs(Library.Windows) do
      if not window._destroyed then
        window:_syncTheme()
        window:_refreshBackdrop()
      end
    end
    return true
  end
  -- Library:GetTheme(): Returns theme.
  function Library:GetTheme()
    local data = {}
    for index, themeKey in ipairs(themeKeys) do
      data[themeKey] = Theme[themeKey]
    end
    return data
  end
  -- Library:SetDefaultTheme(value): Sets default theme.
  function Library:SetDefaultTheme(value)
    Library.DefaultTheme = value
    if value == nil then
      return true
    end
    local flag = false
    for index, window in ipairs(Library.Windows) do
      if not window._destroyed then
        if window:GetDefaultTheme() then
          return true
        end
        flag = true
      end
    end
    return Library:SetTheme(value, not flag)
  end
  -- Library:GetDefaultTheme(): Returns default theme.
  function Library:GetDefaultTheme()
    return Library.DefaultTheme
  end
  do
    local function themesFolder(window)
      return window.ConfigFolder .. '/themes'
    end
    -- Window:SaveTheme(value): Save theme.
    function Window:SaveTheme(value)
      if not hasFileApi() then
        return false, 'file API unavailable'
      end
      if not isValidConfigName(value) then
        return false, 'theme needs a name'
      end
      local folderReady, folderError = ensureFolder(themesFolder(self))
      if not folderReady then return false, folderError end
      local data = {}
      for index, themeKey in ipairs(themeKeys) do
        data[themeKey] = colorToHexString(Theme[themeKey])
      end
      return pcall(function()
        writefile(themesFolder(self) .. '/' .. value .. '.json', HttpService:JSONEncode(data))
      end)
    end
    -- Window:LoadTheme(value, arg): Load theme.
    function Window:LoadTheme(value, arg)
      if Library.ThemePresets[value] then
        return Library:SetTheme(value, arg)
      end
      if not isValidConfigName(value) then return false, 'invalid theme name' end
      local fileSafe = readFileSafe(themesFolder(self) .. '/' .. tostring(value) .. '.json')
      if not fileSafe then
        return false, 'no theme named ' .. tostring(value)
      end
      local ok, result = pcall(function()
        return HttpService:JSONDecode(fileSafe)
      end)
      if not ok or type(result) ~= 'table' then
        return false, 'theme is not valid JSON'
      end
      return Library:SetTheme(result, arg, value)
    end
    -- Window:DeleteTheme(value): Delete theme.
    function Window:DeleteTheme(value)
      if not hasFileApi() or type(delfile) ~= 'function' then
        return false, 'file API unavailable'
      end
      if not isValidConfigName(value) then return false, 'invalid theme name' end
      local text = themesFolder(self) .. '/' .. tostring(value) .. '.json'
      if not Util.exists(isfile, text) then
        return false, 'no theme named ' .. tostring(value)
      end
      local removed, reason = deleteFileSafe(text)
      if not removed then return false, reason end
      if self:GetDefaultTheme() == value then
        self:SetDefaultTheme(nil)
      end
      return true
    end
    -- Window:ListThemes(): List themes.
    function Window:ListThemes()
      local list = {}
      if
        type(listfiles) ~= 'function'
        or type(isfolder) ~= 'function'
        or not Util.exists(isfolder, themesFolder(self))
      then
        return list
      end
      for index, item in ipairs(Util.list(themesFolder(self))) do
        local match = item:match('([^/\\]+)%.json$')
        if match then
          table.insert(list, match)
        end
      end
      table.sort(list)
      return list
    end
    -- Window:GetDefaultTheme(): Returns default theme.
    function Window:GetDefaultTheme()
      return readFileSafe(themesFolder(self) .. '/default.txt')
    end
    -- Window:SetDefaultTheme(value): Sets default theme.
    function Window:SetDefaultTheme(value)
      if not hasFileApi() then
        return false, 'file API unavailable'
      end
      local folderReady, folderError = ensureFolder(themesFolder(self))
      if not folderReady then return false, folderError end
      local text = themesFolder(self) .. '/default.txt'
      self:_remember({ Preset = false })
      if value == nil or value == '' then
        return deleteFileSafe(text)
      end
      if not isValidConfigName(value) then return false, 'invalid theme name' end
      local ok, err = pcall(writefile, text, tostring(value))
      if ok then self:_remember({ Preset = false }) end
      return ok, err
    end
    -- Window:_applyDefaultTheme(): (internal) Apply default theme.
    function Window:_applyDefaultTheme()
      local defaultTheme = self:GetDefaultTheme()
      if defaultTheme then
        local ok, result = pcall(self.LoadTheme, self, defaultTheme, true)
        if ok and result then
          return
        end
      end
      if Library.DefaultTheme ~= nil then
        pcall(Library.SetTheme, Library, Library.DefaultTheme, true)
      end
    end
  end
  Library.BackgroundPresets = {
    ['Deep Violet'] = 'rbxassetid://136310484943077',
    ['Blood Red'] = 'rbxassetid://121343473918667',
    ['Cyanic'] = 'rbxassetid://95656189244173',
    ['Amber Glow'] = 'rbxassetid://107795771598485',
    ['Bloomings'] = 'rbxassetid://133541508207801',
    ['Lavender Pink'] = 'rbxassetid://126107479485287',
  }
  Library.BackgroundPresetOrder =
    { 'Deep Violet', 'Blood Red', 'Cyanic', 'Amber Glow', 'Bloomings', 'Lavender Pink' }
  Library._imageExtensions =
    { png = true, jpg = true, jpeg = true, webp = true, gif = true, bmp = true }
  -- Window:_backgroundFolder(): (internal) Background folder.
  function Window:_backgroundFolder()
    return self.ConfigFolder .. '/backgrounds'
  end
  -- Window:_trimBackground(text): (internal) Trim background.
  function Window:_trimBackground(text)
    return (tostring(text or ''):match('^%s*(.-)%s*$'))
  end
  -- Window:_resolveBackground(url): (internal) Resolve background.
  function Window:_resolveBackground(url)
    url = self:_trimBackground(url)
    local entry = Library.BackgroundPresets[url]
    if entry then
      return entry
    end
    if url:match('^%d+$') then
      return 'rbxassetid://' .. url
    end
    if
      url:match('^rbxassetid://%d+')
      or url:match('^rbxasset://')
      or url:match('^rbxthumb://')
      or url:match('^https?://www%.roblox%.com/asset')
    then
      return url
    end
    local flag = hasFileApi() and typeof(getcustomasset) == 'function'
    if url:match('^https?://') then
      if not flag then
        return nil, 'web images need writefile and getcustomasset'
      end
      local match = url:match('^[^?#]+') or url
      local text = (match:match('%.(%w+)$') or 'png'):lower()
      if not Library._imageExtensions[text] then
        text = 'png'
      end
      local text2 = (match:gsub('^https?://', ''):gsub('[^%w]', '_')):sub(-60)
      local text3 = self:_backgroundFolder() .. '/cache'
      local text4 = text3 .. '/' .. text2 .. '_' .. #url .. '.' .. text
      if not Util.exists(isfile, text4) then
        local ok, result = pcall(function()
          local request2 = (syn and syn.request) or http_request or request
          if request2 then
            local result2 = request2({ Url = url, Method = 'GET' })
            return result2 and result2.Body
          end
          return game:HttpGet(url, true)
        end)
        if not ok or type(result) ~= 'string' or #result < 128 then
          return nil, 'could not download the image'
        end
        local text5 = result:sub(1, 64):lower()
        if text5:find('<!doctype') or text5:find('<html') then
          return nil, 'that link is a web page, not an image'
        end
        local folderReady, folderError = ensureFolder(text3)
        if not folderReady then return nil, folderError end
        if not pcall(writefile, text4, result) then
          return nil, 'could not save the image'
        end
      end
      local ok, result = pcall(getcustomasset, text4)
      if ok and type(result) == 'string' and result ~= '' then
        return result
      end
      pcall(delfile, text4)
      return nil, 'the downloaded file is not an image'
    end
    if flag then
      for index, item in ipairs({ self:_backgroundFolder() .. '/' .. url, url }) do
        if Util.exists(isfile, item) then
          local ok, result = pcall(getcustomasset, item)
          if ok and type(result) == 'string' and result ~= '' then
            return result
          end
          return nil, 'could not load ' .. url
        end
      end
    end
    return nil, 'no image called ' .. url
  end
  -- Window:SetBackground(value): Sets background.
  function Window:SetBackground(value)
    self._backgroundGeneration = self._backgroundGeneration + (1)
    local backgroundGeneration = self._backgroundGeneration
    local backgroundImage = self._backgroundImage
    value = value ~= false and self:_trimBackground(value) or ''
    if value == '' or value == 'None' then
      self.Background = nil
      tween(backgroundImage, { ImageTransparency = 1 }, 0.25)
      task.delay(0.25, function()
        if self._backgroundGeneration == backgroundGeneration then
          backgroundImage.Visible = false
          backgroundImage.Image = ''
        end
      end)
      self:SetTransparent(self.Transparent)
      return true
    end
    local asset, err = self:_resolveBackground(value)
    if self._backgroundGeneration ~= backgroundGeneration or self._destroyed then
      return false, 'replaced by a newer background'
    end
    if not asset then
      return false, err
    end
    self.Background = value
    backgroundImage.Image = asset
    backgroundImage.Visible = true
    tween(backgroundImage, { ImageTransparency = self.BackgroundTransparency }, 0.3)
    self:SetTransparent(self.Transparent)
    return true
  end
  -- Window:GetBackground(): Returns background.
  function Window:GetBackground()
    return self.Background
  end
  -- Window:SetBackgroundTransparency(value): Sets background transparency.
  function Window:SetBackgroundTransparency(value)
    self.BackgroundTransparency = math.clamp(tonumber(value) or 0.35, 0, 1)
    if self.Background then
      tween(self._backgroundImage, { ImageTransparency = self.BackgroundTransparency }, 0.15)
    end
  end
  -- Window:ListBackgrounds(): List backgrounds.
  function Window:ListBackgrounds()
    local copy = table.clone(Library.BackgroundPresetOrder)
    local folder = self:_backgroundFolder()
    if type(listfiles) == 'function' and type(isfolder) == 'function' and Util.exists(isfolder, folder) then
      local list = {}
      for index, item in ipairs(Util.list(folder)) do
        local match = item:match('([^/\\]+)$')
        local match2 = match and match:match('%.(%w+)$')
        if match2 and Library._imageExtensions[match2:lower()] then
          table.insert(list, match)
        end
      end
      table.sort(list)
      for index, item in ipairs(list) do
        table.insert(copy, item)
      end
    end
    return copy
  end
  local function createEmptyState(arg, icon, arg2)
    local frame = create(
      'Frame',
      {
        AnchorPoint = Vector2.new(0.5, 0.5),
        Position = UDim2.new(0.5, 0, 0.5, -10),
        Size = UDim2.fromOffset(200, 70),
        BackgroundTransparency = 1,
        Parent = arg,
      }
    )
    local image = create(
      'ImageLabel',
      {
        AnchorPoint = Vector2.new(0.5, 0),
        Position = UDim2.new(0.5, 0, 0, 0),
        Size = UDim2.fromOffset(26, 26),
        BackgroundTransparency = 1,
        ImageColor3 = Theme.Muted,
        ImageTransparency = 0.15,
        ScaleType = Enum.ScaleType.Fit,
        Parent = frame,
      }
    )
    setIcon(image, icon)
    local label = createLabel({
      Position = UDim2.fromOffset(0, 36),
      Size = UDim2.new(1, 0, 0, 16),
      Text = arg2,
      TextSize = 13,
      FontFace = Fonts.Regular,
      TextColor3 = Theme.Muted,
      TextXAlignment = Enum.TextXAlignment.Center,
      Parent = frame,
    })
    return frame, label, image
  end
  -- popIn(group, offsetY): Slides and fades a group in.
  local function popIn(group, offsetY)
    offsetY = offsetY or 0
    group.GroupTransparency = 1
    group.Position = UDim2.fromOffset(0, offsetY + 9)
    group.Visible = true
    tween(
      group,
      { GroupTransparency = 0, Position = UDim2.fromOffset(0, offsetY) },
      0.24,
      Enum.EasingStyle.Quint
    )
  end
  -- formatDuration(seconds): Seconds to d/h/m/s text.
  local function formatDuration(seconds)
    seconds = math.max(math.floor(seconds), 0)
    local amount = math.floor(seconds / 86400)
    local hours = math.floor(seconds / 3600) % 24
    local minutes = math.floor(seconds / 60) % 60
    if amount > 0 then
      return string.format('%dd %dh', amount, hours)
    elseif hours > 0 then
      return string.format('%dh %dm', hours, minutes)
    elseif minutes > 0 then
      return string.format('%dm %ds', minutes, seconds % 60)
    end
    return string.format('%ds', seconds)
  end
  -- shortenId(id): Shortens long ids for display.
  local function shortenId(id)
    if type(id) ~= 'string' or id == '' then
      return 'Studio'
    end
    if #id > 16 then
      return id:sub(1, 8) .. '...' .. id:sub(-4)
    end
    return id
  end
  -- copyToClipboard(text): Copies text with whichever clipboard function exists.
  local function copyToClipboard(text)
    local setclipboard2 = setclipboard or toclipboard or (Clipboard and Clipboard.set)
    if type(setclipboard2) ~= 'function' then
      return false
    end
    return (pcall(setclipboard2, tostring(text)))
  end
  -- fetchServerList(sortOrder): Downloads the public server list.
  local function fetchServerList(sortOrder)
    local text = string.format(
      [[https://games.roblox.com/v1/games/%d/servers/Public?sortOrder=%s&limit=100&excludeFullGames=true]],
      game.PlaceId,
      sortOrder
    )
    local ok, result = pcall(function()
      return game:HttpGet(text)
    end)
    if not ok or type(result) ~= 'string' then
      return nil
    end
    local ok2, result2 = pcall(function()
      return HttpService:JSONDecode(result)
    end)
    if not ok2 or type(result2) ~= 'table' or type(result2.data) ~= 'table' then
      return nil
    end
    return result2.data
  end

  local function createSmallButton(parent, text, props, onClick)
    local button = create(
      'TextButton',
      {
        BackgroundColor3 = Theme.Surface3,
        BackgroundTransparency = 0.45,
        BorderSizePixel = 0,
        Text = '',
        AutoButtonColor = false,
        ClipsDescendants = true,
        Parent = parent,
      }
    )
    for key, prop in pairs(props) do
      button[key] = prop
    end
    addCorner(button, UDim.new(0, 6))
    local stroke = addStroke(button)
    local label = createLabel({
      Size = UDim2.fromScale(1, 1),
      Text = text,
      TextSize = 12,
      TextXAlignment = Enum.TextXAlignment.Center,
      Parent = button,
    })
    if button.AutomaticSize == Enum.AutomaticSize.X then
      label.Size = UDim2.new(0, 0, 1, 0)
      label.AutomaticSize = Enum.AutomaticSize.X
      label.TextTruncate = Enum.TextTruncate.None
      addPadding(button, 14, 14)
    end
    button.MouseEnter:Connect(function()
      tween(button, { BackgroundTransparency = 0.15 }, 0.12)
      tween(stroke, { Color = Theme.StrokeHover }, 0.12)
    end)
    button.MouseLeave:Connect(function()
      tween(button, { BackgroundTransparency = 0.45 }, 0.25)
      tween(stroke, { Color = Theme.Stroke }, 0.25)
    end)
    button.MouseButton1Click:Connect(function()
      playRipple(button)
      safeCall(onClick)
    end)
    return button, label
  end
  local function createInfoCard(parent, height, order)
    local frame = create(
      'Frame',
      {
        Size = UDim2.new(1, 0, 0, height),
        BackgroundColor3 = Theme.Surface2,
        BorderSizePixel = 0,
        LayoutOrder = order,
        Parent = parent,
      }
    )
    frame:SetAttribute('NoDrag', true)
    addCorner(frame, UDim.new(0, 10))
    addStroke(frame)
    return frame
  end
  local statDefinitions = {
    Players = { 'users', 'Players' },
    Friends = { 'user-check', 'Friends' },
    Execs = { 'zap', 'Execs' },
    Session = { 'timer', 'Session' },
    Uptime = { 'timer', 'Session' },
    FPS = { 'gauge', 'FPS' },
    Ping = { 'wifi', 'Ping' },
    Executor = { 'terminal', 'Executor' },
    Game = { 'gamepad-2', 'Game' },
    Region = { 'globe', 'Region' },
    Time = { 'clock', 'Time' },
    ServerAge = { 'server', 'Server age' },
    Memory = { 'cpu', 'Memory' },
  }
  -- Library._healthColor(value, warnAt, dangerAt, inverted): (internal) Health color.
  function Library._healthColor(value, warnAt, dangerAt, inverted)
    if type(value) ~= 'number' then
      return Theme.Text
    end
    if inverted then
      return value <= warnAt and Theme.Success or value <= dangerAt and Theme.Warning or Theme.Error
    end
    return value >= warnAt and Theme.Success or value >= dangerAt and Theme.Warning or Theme.Error
  end
  local function readExecutionCount(path)
    if not hasFileApi() then
      return nil
    end
    local text = path .. '/executions.txt'
    local counter = 0
    pcall(function()
      ensureFolder(path)
      if isfile(text) then
        counter = tonumber(readfile(text)) or 0
      end
    end)
    counter = counter + (1)
    pcall(writefile, text, tostring(counter))
    return counter
  end
  local function createScrollPage(window, tab, top, name, icon)
    local scroll = create(
      'ScrollingFrame',
      {
        Position = UDim2.fromOffset(0, top),
        Size = UDim2.new(1, 0, 1, -top),
        BackgroundTransparency = 1,
        BorderSizePixel = 0,
        ScrollBarThickness = 2,
        ScrollBarImageColor3 = Theme.Accent,
        ScrollBarImageTransparency = 0.5,
        ScrollingDirection = Enum.ScrollingDirection.Y,
        AutomaticCanvasSize = Enum.AutomaticSize.Y,
        CanvasSize = UDim2.new(),
        Parent = tab,
      }
    )
    Library._space(addPadding(scroll, 24, 24, 2, 24), { 24, 24, 2, 24 })
    Library._space(
      create(
        'UIListLayout',
        { SortOrder = Enum.SortOrder.LayoutOrder, Padding = UDim.new(0, 8), Parent = scroll }
      ),
      8
    )
    window.List = scroll
    window._items = {}
    window._groupboxes = {}
    window._childCount = 0
    window._emptyText = icon
    window._empty, window._emptyCaption = createEmptyState(tab, name, icon)
    scroll.ChildAdded:Connect(function(child)
      if child:IsA('GuiObject') then
        window._childCount = window._childCount + (1)
        window:_refreshEmpty()
      end
    end)
    scroll.ChildRemoved:Connect(function(child)
      if child:IsA('GuiObject') then
        window._childCount = math.max(window._childCount - 1, 0)
        window:_refreshEmpty()
      end
    end)
    window:_refreshEmpty()
    return scroll
  end
  -- Container:_refreshEmpty(): (internal) Refresh empty.
  function Container:_refreshEmpty()
    local empty = self._empty
    if not empty then
      return
    end
    if self._subTabs then
      empty.Visible = false
    else
      empty.Visible = self._childCount == 0
    end
  end
  -- Container:_columns(): (internal) Columns.
  function Container:_columns()
    if self._columnSet then
      return self._columnSet
    end
    local columns = create(
      'Frame',
      {
        Name = 'Columns',
        Size = UDim2.new(1, 0, 0, 0),
        AutomaticSize = Enum.AutomaticSize.Y,
        BackgroundTransparency = 1,
        LayoutOrder = 100000,
        Parent = self.List,
      }
    )
    local current = Library._space(
      create(
        'UIListLayout',
        {
          FillDirection = Enum.FillDirection.Horizontal,
          SortOrder = Enum.SortOrder.LayoutOrder,
          Padding = UDim.new(0, 10),
          Parent = columns,
        }
      ),
      10
    )
    local function createFrame(index)
      local frame = create(
        'Frame',
        {
          Size = UDim2.new(0.5, -5, 0, 0),
          AutomaticSize = Enum.AutomaticSize.Y,
          BackgroundTransparency = 1,
          LayoutOrder = index,
          Parent = columns,
        }
      )
      Library._space(
        create(
          'UIListLayout',
          { SortOrder = Enum.SortOrder.LayoutOrder, Padding = UDim.new(0, 10), Parent = frame }
        ),
        10
      )
      return frame
    end
    local state = {
      Holder = columns,
      Left = createFrame(1),
      Right = createFrame(2),
      Counts = { 0, 0 },
      Stacked = false,
      Gap = 0,
    }
    local window = self.Window
    local function onSignal()
      local size = columns.AbsoluteSize.X / window.Scale.Scale
      if size <= 0 then
        return
      end
      local flag = size < STACK_BREAKPOINT
      local offset = current.Padding.Offset
      if flag == state.Stacked and offset == state.Gap then
        return
      end
      state.Stacked = flag
      state.Gap = offset
      current.FillDirection = flag and Enum.FillDirection.Vertical or Enum.FillDirection.Horizontal
      local size2 = flag and UDim2.new(1, 0, 0, 0) or UDim2.new(0.5, -offset / 2, 0, 0)
      state.Left.Size = size2
      state.Right.Size = size2
    end
    columns:GetPropertyChangedSignal('AbsoluteSize'):Connect(onSignal)
    current:GetPropertyChangedSignal('Padding'):Connect(onSignal)
    task.defer(onSignal)
    self._columnSet = state
    return state
  end

  ------------------------------------------------------------------------------
  -- LAYOUT CONTAINERS & ADVANCED CONTROLS
  ------------------------------------------------------------------------------
  -- Container:Groupbox(options, arg): Groups controls into a card. Options: Name, Icon, Side, Collapsed, PopOut.
  function Container:Groupbox(options, arg)
    if self._groupbox then
      return self.Parent:Groupbox(options, arg)
    end
    options = normalizeOptions(options, { Title = 'Name' })
    if arg ~= nil and options.Icon == nil then
      options.Icon = arg
    end
    local window = self.Window
    local columns = self:_columns()
    local side = options.Side
    if side == 'Left' or side == 1 then
      side = 1
    elseif side == 'Right' or side == 2 then
      side = 2
    else
      side = columns.Counts[1] <= columns.Counts[2] and 1 or 2
    end
    columns.Counts[side] = columns.Counts[side] + (1)
    local frame = create(
      'Frame',
      {
        Size = UDim2.new(1, 0, 0, 0),
        AutomaticSize = Enum.AutomaticSize.Y,
        BackgroundColor3 = Theme.Surface2,
        BorderSizePixel = 0,
        LayoutOrder = columns.Counts[side],
        Parent = side == 1 and columns.Left or columns.Right,
      }
    )
    frame:SetAttribute('NoDrag', true)
    addCorner(frame, UDim.new(0, 10))
    addStroke(frame)
    create('UIListLayout', { SortOrder = Enum.SortOrder.LayoutOrder, Parent = frame })
    local button = create(
      'TextButton',
      {
        Size = UDim2.new(1, 0, 0, 40),
        BackgroundColor3 = Theme.Surface3,
        BorderSizePixel = 0,
        Text = '',
        AutoButtonColor = false,
        LayoutOrder = 1,
        Parent = frame,
      }
    )
    addCorner(button, UDim.new(0, 10))
    local frame2 = create(
      'Frame',
      {
        AnchorPoint = Vector2.new(0, 1),
        Position = UDim2.fromScale(0, 1),
        Size = UDim2.new(1, 0, 0, 10),
        BackgroundColor3 = Theme.Surface3,
        BorderSizePixel = 0,
        Parent = button,
      }
    )
    local iconInset = 14
    if options.Icon then
      local image = create(
        'ImageLabel',
        {
          AnchorPoint = Vector2.new(0, 0.5),
          Position = UDim2.new(0, 14, 0.5, 0),
          Size = UDim2.fromOffset(14, 14),
          BackgroundTransparency = 1,
          ImageColor3 = Theme.Accent,
          ScaleType = Enum.ScaleType.Fit,
          ZIndex = 2,
          Parent = button,
        }
      )
      setIcon(image, options.Icon)
      iconInset = 37
    end
    local image = create(
      'ImageLabel',
      {
        AnchorPoint = Vector2.new(1, 0.5),
        Position = UDim2.new(1, -14, 0.5, 0),
        Size = UDim2.fromOffset(14, 14),
        BackgroundTransparency = 1,
        ImageColor3 = Theme.Muted,
        ScaleType = Enum.ScaleType.Fit,
        ZIndex = 2,
        Parent = button,
      }
    )
    setIcon(image, 'chevron-down')
    local flag = options.PopOut ~= false
    local button2, image2
    if flag then
      button2 = create(
        'TextButton',
        {
          AnchorPoint = Vector2.new(1, 0.5),
          Position = UDim2.new(1, -34, 0.5, 0),
          Size = UDim2.fromOffset(24, 24),
          BackgroundColor3 = Theme.Surface2,
          BackgroundTransparency = 1,
          BorderSizePixel = 0,
          Text = '',
          AutoButtonColor = false,
          ZIndex = 3,
          Parent = button,
        }
      )
      addCorner(button2, UDim.new(0, 6))
      image2 = create(
        'ImageLabel',
        {
          AnchorPoint = Vector2.new(0.5, 0.5),
          Position = UDim2.fromScale(0.5, 0.5),
          Size = UDim2.fromOffset(13, 13),
          BackgroundTransparency = 1,
          ImageColor3 = Theme.Muted,
          ImageTransparency = isTouchDevice and 0 or 0.45,
          ScaleType = Enum.ScaleType.Fit,
          ZIndex = 3,
          Parent = button2,
        }
      )
      setIcon(image2, 'picture-in-picture-2')
    end
    local label = createLabel({
      Position = UDim2.fromOffset(iconInset, 0),
      Size = UDim2.new(1, -(iconInset + (flag and 66 or 40)), 1, 0),
      Text = options.Name or 'Groupbox',
      TextSize = 13,
      FontFace = Fonts.Bold,
      ZIndex = 2,
      Parent = button,
    })
    local frame3 = create(
      'Frame',
      {
        Size = UDim2.new(1, 0, 0, 1),
        BackgroundColor3 = Theme.Stroke,
        BorderSizePixel = 0,
        LayoutOrder = 2,
        Parent = frame,
      }
    )
    local frame4 = create(
      'Frame',
      {
        Size = UDim2.new(1, 0, 0, 0),
        AutomaticSize = Enum.AutomaticSize.Y,
        BackgroundTransparency = 1,
        ClipsDescendants = true,
        LayoutOrder = 3,
        Parent = frame,
      }
    )
    local frame5 = create(
      'Frame',
      {
        Size = UDim2.new(1, 0, 0, 0),
        AutomaticSize = Enum.AutomaticSize.Y,
        BackgroundTransparency = 1,
        Parent = frame4,
      }
    )
    Library._space(addPadding(frame5, 0, 0, 6, 8), { 0, 0, 6, 8 })
    Library._space(
      create(
        'UIListLayout',
        { SortOrder = Enum.SortOrder.LayoutOrder, Padding = UDim.new(0, 2), Parent = frame5 }
      ),
      2
    )
    local proxy = setmetatable(
      {
        Name = options.Name or 'Groupbox',
        Window = window,
        Parent = self,
        List = frame5,
        Frame = frame,
        _frame = frame,
        _order = 0,
        _groupbox = true,
        _metrics = LayoutMetrics.Row,
        _items = {},
      },
      Container
    )
    table.insert(self._groupboxes, proxy)
    proxy._accessBody = frame4
    window:_bindAccess(proxy, self, options.Locked, button, 'group')
    local flag2 = false
    local counter = 0
    local function animate(open, instant)
      if not window:_allow(proxy) then return end
      open = open == true
      if open == flag2 then
        return
      end
      flag2 = open
      window:_refreshActivity()
      counter = counter + (1)
      local counter2 = counter
      local duration = instant and 0 or 0.32
      if open then
        for index, entry in ipairs(proxy._items) do
          if entry._onHide then
            entry._onHide()
          end
          if entry.Open and type(entry.SetOpen) == 'function' then
            entry:SetOpen(false)
          end
        end
      end
      window._controlsDirty = true
      local scale = window.Scale.Scale
      if open then
        frame4.AutomaticSize = Enum.AutomaticSize.None
        frame4.Size = UDim2.new(1, 0, 0, frame4.AbsoluteSize.Y / scale)
        tween(frame4, { Size = UDim2.new(1, 0, 0, 0) }, duration, Enum.EasingStyle.Quint)
      else
        tween(
          frame4,
          { Size = UDim2.new(1, 0, 0, frame5.AbsoluteSize.Y / scale) },
          duration,
          Enum.EasingStyle.Quint
        )
        local function task2()
          if counter == counter2 and not flag2 then
            frame4.AutomaticSize = Enum.AutomaticSize.Y
            frame4.Size = UDim2.new(1, 0, 0, 0)
          end
        end
        if duration > 0 then
          task.delay(duration, task2)
        else
          task2()
        end
      end
      local fadeDuration = instant and 0 or 0.3
      if open then
        local function task2()
          if counter == counter2 and flag2 then
            frame3.Visible = false
            frame2.Visible = false
          end
        end
        if duration > 0 then
          task.delay(duration, task2)
        else
          task2()
        end
      else
        frame3.Visible = true
        frame2.Visible = true
      end
      tween(image, { Rotation = open and -90 or 0 }, fadeDuration, Enum.EasingStyle.Quint)
    end
    local function animate2(hovered)
      local duration = hovered and 0.15 or 0.25
      tween(image, { ImageColor3 = hovered and Theme.Text or Theme.Muted }, duration)
      if image2 and not isTouchDevice then
        tween(image2, { ImageTransparency = hovered and 0 or 0.45 }, duration)
      end
    end
    button.MouseEnter:Connect(function()
      animate2(true)
    end)
    button.MouseLeave:Connect(function()
      animate2(false)
    end)
    local isTap = createTapGuard(button, function()
      return frame:FindFirstAncestorWhichIsA('ScrollingFrame')
    end)
    local flag3, counter2 = false, 0
    local popOut, scale, image3, button3, current
    local current2, current3, flag4, flag5 = nil, nil, false, false
    local flag6 = false
    local function getScale()
      return math.max(window.Scale.Scale, 0.05)
    end
    local function compute(point)
      return (point - window._popLayer.AbsolutePosition) / getScale()
    end
    local function compute2(vector, width, height)
      local size = window._popLayer.AbsoluteSize / getScale()
      local margin = 8
      local amount = math.clamp(
        vector.X,
        width / 2 + margin,
        math.max(size.X - width / 2 - margin, width / 2 + margin)
      )
      local amount2 =
        math.clamp(vector.Y, margin, math.max(size.Y - math.min(height, 120) - margin, margin))
      return Vector2.new(amount, amount2)
    end
    local function refresh()
      for index, entry in ipairs(proxy._items) do
        if entry._onHide then
          entry._onHide()
        end
        if entry.Open and type(entry.SetOpen) == 'function' then
          entry:SetOpen(false)
        end
      end
    end
    local function setPopIcon(popped)
      if image2 then
        setIcon(image2, popped and 'minimize-2' or 'picture-in-picture-2')
      end
    end
    local function task2()
      if not window:_allow(proxy) then return end
      if flag3 or not flag or not frame.Parent or proxy._destroyed then
        return
      end
      if proxy._settleDock then
        proxy._settleDock()
      end
      local layer = window:_popoutLayer()
      flag3 = true
      proxy._popped = true
      window:_refreshActivity()
      counter2 = counter2 + (1)
      local counter3 = counter2
      refresh()
      window:_closePopups()
      local result = getScale()
      local parent = frame.Parent
      local result2 = compute(frame.AbsolutePosition)
      local size = frame.AbsoluteSize.X / result
      local size2 = frame.AbsoluteSize.Y / result
      button3 = create(
        'TextButton',
        {
          Size = UDim2.new(1, 0, 0, size2),
          BackgroundColor3 = Theme.Surface2,
          BackgroundTransparency = 0.6,
          BorderSizePixel = 0,
          Text = '',
          AutoButtonColor = false,
          ClipsDescendants = true,
          LayoutOrder = frame.LayoutOrder,
          Parent = parent,
        }
      )
      button3:SetAttribute('NoDrag', true)
      addCorner(button3, UDim.new(0, 10))
      addStroke(button3, Theme.Stroke, 1).Transparency = 0.3
      local label2 = createLabel({
        Size = UDim2.new(1, -24, 0, 40),
        Position = UDim2.fromOffset(12, 0),
        Text = Library._rich(proxy.Name)
          .. '<font transparency="0.4">  \194\183  popped out, click to dock</font>',
        TextSize = 12,
        FontFace = Fonts.Regular,
        TextColor3 = Theme.Muted,
        TextXAlignment = Enum.TextXAlignment.Center,
        RichText = true,
        TextTransparency = 1,
        Parent = button3,
      })
      local button4 = button3
      button3.MouseEnter:Connect(function()
        tween(button4, { BackgroundTransparency = 0.35 }, 0.15)
      end)
      button3.MouseLeave:Connect(function()
        tween(button4, { BackgroundTransparency = 0.6 }, 0.25)
      end)
      button3.MouseButton1Click:Connect(function()
        if button3 == button4 then
          proxy:Dock()
        end
      end)
      tween(button3, { Size = UDim2.new(1, 0, 0, 40) }, 0.42, Enum.EasingStyle.Quint)
      tween(label2, { TextTransparency = 0 }, 0.3)
      button3.Visible = frame.Visible
      popOut = create(
        'Frame',
        {
          Name = 'PopOut',
          AnchorPoint = Vector2.new(0.5, 0),
          Position = UDim2.fromOffset(result2.X + size / 2, result2.Y),
          Size = UDim2.fromOffset(size, size2),
          BackgroundTransparency = 1,
          Parent = layer,
        }
      )
      popOut:SetAttribute('NoDrag', true)
      scale = create('UIScale', { Parent = popOut })
      image3 = create(
        'ImageLabel',
        {
          Position = UDim2.fromOffset(-24, -18),
          Size = UDim2.new(1, 48, 1, 44),
          BackgroundTransparency = 1,
          Image = Assets.Shadow,
          ImageColor3 = Color3.new(0, 0, 0),
          ImageTransparency = 1,
          ScaleType = Enum.ScaleType.Slice,
          SliceCenter = Rect.new(49, 49, 450, 450),
          ZIndex = 0,
          Parent = popOut,
        }
      )
      table.insert(window._popPanels, popOut)
      frame.Parent = popOut
      window._controlsDirty = true
      setPopIcon(true)
      local result3 = compute2(
        proxy._popSpot or Vector2.new(result2.X + size / 2 + 22, result2.Y - 14),
        size,
        size2
      )
      flag6 = true
      scale.Scale = 0.97
      tween(
        popOut,
        { Position = UDim2.fromOffset(result3.X, result3.Y) },
        0.5,
        Enum.EasingStyle.Quint
      )
      tween(scale, { Scale = 1 }, 0.55, Enum.EasingStyle.Back)
      tween(image3, { ImageTransparency = 0.35 }, 0.4)
      task.delay(0.5, function()
        if counter2 == counter3 then
          flag6 = false
        end
      end)
      local popOut2 = popOut
        local function syncPanel()
        if popOut ~= popOut2 or not popOut2.Parent then
          return
        end
        local size3 = frame.AbsoluteSize.Y / getScale()
        if math.abs(popOut2.Size.Y.Offset - size3) > 0.5 then
          popOut2.Size = UDim2.fromOffset(popOut2.Size.X.Offset, size3)
        end
        popOut2.Visible = frame.Visible
        if button3 then
          button3.Visible = frame.Visible
        end
        if not flag6 and not current2 then
          local vector = Vector2.new(popOut2.Position.X.Offset, popOut2.Position.Y.Offset)
          local result4 = compute2(vector, popOut2.Size.X.Offset, size3)
          if (result4 - vector).Magnitude > 0.5 then
            popOut2.Position = UDim2.fromOffset(result4.X, result4.Y)
          end
        end
        end
        local resized = frame:GetPropertyChangedSignal('AbsoluteSize'):Connect(syncPanel)
        local moved = window.Gui:GetPropertyChangedSignal('AbsoluteSize'):Connect(syncPanel)
        local shown = frame:GetPropertyChangedSignal('Visible'):Connect(syncPanel)
        current = function()
          resized:Disconnect()
          moved:Disconnect()
          shown:Disconnect()
        end
        task.defer(syncPanel)
    end
    local function clear(arg2)
      if not flag3 then
        return
      end
      flag3 = false
      proxy._popped = false
      window:_refreshActivity()
      counter2 = counter2 + (1)
      current2, flag4, flag5 = nil, false, false
      refresh()
      window:_closePopups()
      local popOut2, button4, current4, scale2, image4 = popOut, button3, current, scale, image3
      popOut, button3, current = nil, nil, nil
      setPopIcon(false)
      proxy._popSpot = Vector2.new(popOut2.Position.X.Offset, popOut2.Position.Y.Offset)
      local flag7 = false
      local function task3()
        if flag7 then
          return
        end
        flag7 = true
        if proxy._settleDock == task3 then
          proxy._settleDock = nil
        end
        if current4 then
          current4()
        end
        local index = table.find(window._popPanels, popOut2)
        if index then
          table.remove(window._popPanels, index)
        end
        if frame.Parent == popOut2 then
          if button4 and button4.Parent and not proxy._destroyed then
            frame.Parent = button4.Parent
            frame.LayoutOrder = button4.LayoutOrder
          end
        end
        if button4 then
          Util.dispose(button4)
        end
        if frame.Parent ~= popOut2 then
          Util.dispose(popOut2)
        end
        flag6 = false
        window._controlsDirty = true
      end
      proxy._settleDock = task3
      local result = not arg2
        and button4
        and button4.Parent
        and window.Root.Visible
        and frame.Visible
        and button4.AbsoluteSize.X > 0
        and isVisibleWithin(
          button4,
          window.Body,
          button4.AbsolutePosition + button4.AbsoluteSize / 2
        )
      if not result then
        task3()
        return
      end
      flag6 = true
      local result2 = getScale()
      local size = frame.AbsoluteSize.Y / result2
      local size2 = button4.AbsoluteSize.X / result2
      tween(button4, { Size = UDim2.new(1, 0, 0, size) }, 0.36, Enum.EasingStyle.Quint)
      local firstChildWhichIsA = button4:FindFirstChildWhichIsA('TextLabel')
      if firstChildWhichIsA then
        tween(firstChildWhichIsA, { TextTransparency = 1 }, 0.12)
      end
      local result3 = compute(button4.AbsolutePosition)
      tween(
        popOut2,
        { Position = UDim2.fromOffset(result3.X + size2 / 2, result3.Y), Size = UDim2.fromOffset(
          size2,
          size
        ) },
        0.36,
        Enum.EasingStyle.Quint
      )
      tween(scale2, { Scale = 1 }, 0.2)
      tween(image4, { ImageTransparency = 1 }, 0.3)
      task.delay(0.37, task3)
    end
    button.InputBegan:Connect(function(input)
      if not flag3 or not isPressInput(input) or not popOut then
        return
      end
      current2 = Vector2.new(input.Position.X, input.Position.Y)
      current3 = Vector2.new(popOut.Position.X.Offset, popOut.Position.Y.Offset)
      flag4 = false
      flag5 = false
    end)
    window:_listen('Changed', function(input)
      if not current2 or not popOut or not isMoveInput(input) then
        return
      end
      local position = Vector2.new(input.Position.X, input.Position.Y) - current2
      if not flag4 then
        if position.Magnitude < (isTouchDevice and 8 or 5) then
          return
        end
        flag4, flag5 = true, true
        flag6 = false
        refresh()
        window:_closePopups()
        tween(scale, { Scale = 1.025 }, 0.18, Enum.EasingStyle.Quint)
        tween(image3, { ImageTransparency = 0.15 }, 0.18)
      end
      local result =
        compute2(current3 + position / getScale(), popOut.Size.X.Offset, popOut.Size.Y.Offset)
      popOut.Position = UDim2.fromOffset(result.X, result.Y)
    end, proxy)
    window:_listen('Ended', function(input)
      if not current2 or not isPressInput(input) then
        return
      end
      current2 = nil
      if flag4 and popOut then
        flag4 = false
        tween(scale, { Scale = 1 }, 0.4, Enum.EasingStyle.Back)
        tween(image3, { ImageTransparency = 0.35 }, 0.3)
        proxy._popSpot = Vector2.new(popOut.Position.X.Offset, popOut.Position.Y.Offset)
      end
    end, proxy)
    if button2 then
      button2.MouseEnter:Connect(function()
        tween(button2, { BackgroundTransparency = 0 }, 0.15)
        tween(image2, { ImageColor3 = Theme.Text }, 0.15)
      end)
      button2.MouseLeave:Connect(function()
        tween(button2, { BackgroundTransparency = 1 }, 0.25)
        tween(image2, { ImageColor3 = Theme.Muted }, 0.25)
      end)
      button2.MouseButton1Click:Connect(function()
        if flag3 then
          clear()
        else
          task2()
        end
      end)
    end
    button.MouseButton1Click:Connect(function()
      if flag5 then
        flag5 = false
        return
      end
      if isTap() then
        animate(not flag2)
      end
    end)
    -- The heading remains accessible when a locked group is collapsed.
    function proxy:PopOut()
      task2()
    end
    function proxy:Dock()
      clear()
    end
    function proxy:IsPoppedOut()
      return flag3
    end
    function proxy:SetCollapsed(value)
      animate(value)
    end
    function proxy:Collapse()
      animate(true)
    end
    function proxy:Expand()
      animate(false)
    end
    function proxy:IsCollapsed()
      return flag2
    end
    function proxy:SetTitle(value)
      proxy.Name = tostring(value)
      label.Text = proxy.Name
    end
    proxy._userVisible = options.Visible ~= false
    function proxy:IsVisible()
      return proxy._userVisible
    end
    function proxy:SetVisible(value)
      value = value and true or false
      if value == proxy._userVisible then
        return
      end
      proxy._userVisible = value
      if not value then
        for index, entry in ipairs(proxy._items) do
          if entry._onHide then
            entry._onHide()
          end
          if entry.Open and type(entry.SetOpen) == 'function' then
            entry:SetOpen(false)
          end
        end
      end
      frame.Visible = value
      window._controlsDirty = true
      window:_refreshActivity()
    end
    if not proxy._userVisible then
      frame.Visible = false
    end
    function proxy:Destroy()
      if proxy._destroyed then return end
      for i = #proxy._items, 1, -1 do
        local entry = proxy._items[i]
        if type(entry.Destroy) == 'function' then
          entry:Destroy()
        end
      end
      local parent = proxy.Parent
      local index = table.find(parent._groupboxes, proxy)
      if index then
        table.remove(parent._groupboxes, index)
      end
      columns.Counts[side] = math.max(columns.Counts[side] - 1, 0)
      clear(true)
      proxy._destroyed = true
      for _, disconnect in ipairs(proxy._listeners or {}) do pcall(disconnect) end
      if proxy._settleDock then proxy._settleDock() end
      window._accessItems[proxy] = nil
      Util.releaseTree(frame)
      window._controlsDirty = true
      frame:Destroy()
    end
    if options.Collapsed then
      animate(true, true)
    end
    if options.PoppedOut then
      task.defer(task2)
    end
    return proxy
  end
  do
    local function makeGroupboxAlias(side)
      return function(container, input, arg)
        input = normalizeOptions(input, { Title = 'Name' })
        input.Side = side
        return container:Groupbox(input, arg)
      end
    end
    Container.CreateGroupbox = Container.Groupbox
    Container.AddGroupbox = Container.Groupbox
    Container.AddLeftGroupbox = makeGroupboxAlias('Left')
    Container.AddRightGroupbox = makeGroupboxAlias('Right')
  end
  -- Container:ButtonRow(options): Row of buttons.
  function Container:ButtonRow(options)
    local buttons = type(options) == 'table' and (options.Buttons or options) or {}
    local compact = getMetrics(self).Compact
    local rowHeight = isTouchDevice and 34 or 30
    local card = createCard(self, 'Frame', rowHeight + (compact and 4 or 14), {})
    local inset = compact and 14 or 7
    local frame = create(
      'Frame',
      {
        Position = UDim2.fromOffset(inset, compact and 2 or 7),
        Size = UDim2.new(1, -inset * 2, 0, rowHeight),
        BackgroundTransparency = 1,
        Parent = card,
      }
    )
    local amount = math.max(#buttons, 1)
    local buttonRow = { Buttons = {} }
    local window = self.Window
    buttonRow._listeners = {}
    local list = {}
    for index, button in ipairs(buttons) do
      if type(button) == 'string' then
        button = { Name = button }
      end
      local name = button.Name or button.Title or 'Button'
      table.insert(list, name)
      local button2, buttonStroke = createSmallButton(
        frame,
        name,
        {
          Position = UDim2.new((index - 1) / amount, (index - 1) * 6 / amount, 0, 0),
          Size = UDim2.new(1 / amount, -6 * (amount - 1) / amount, 1, 0),
        },
        function()
          if not window:_allow(buttonRow, false, button.Locked) then return end
          safeCall(button.Callback)
        end
      )
      buttonStroke.TextSize = 13
      if button.Style == 'Primary' then
        tween(button2, { BackgroundColor3 = Theme.Accent, BackgroundTransparency = 0.12 }, 0)
        tween(buttonStroke, { TextColor3 = Theme.AccentDark }, 0)
      elseif button.Style == 'Danger' then
        tween(buttonStroke, { TextColor3 = Theme.Error }, 0)
      end
      buttonRow.Buttons[index] = { Button = button2, Label = buttonStroke }
      if button.Locked then
        local entry = buttonRow.Buttons[index]
        window:_bindAccess(entry, self, button.Locked, button2, 'row')
        table.insert(buttonRow._listeners, function() window._accessItems[entry] = nil end)
      end
    end
    function buttonRow:SetText(index, text)
      local entry = buttonRow.Buttons[index]
      if entry then
        entry.Label.Text = tostring(text)
      end
    end
    return registerControl(
      self,
      { Locked = type(options) == 'table' and options.Locked, Name = table.concat(list, ' '), Visible = not (
          type(options) == 'table' and options.Visible == false
        ) },
      buttonRow,
      card,
      'ButtonRow'
    )
  end
  local function createTextInputRow(container, placeholder, buttonText, onSubmit)
    local rowHeight = isTouchDevice and 34 or 30
    local card = createCard(container, 'Frame', rowHeight + 4, {})
    local inset = getMetrics(container).Compact and 14 or 7
    local textBox
    local smallButton = buttonText
      and createSmallButton(
        card,
        buttonText,
        {
          AnchorPoint = Vector2.new(1, 0),
          Position = UDim2.new(1, -inset, 0, 2),
          Size = UDim2.fromOffset(0, rowHeight),
          AutomaticSize = Enum.AutomaticSize.X,
        },
        function()
          safeCall(onSubmit, textBox.Text)
        end
      )
    local frame = create(
      'Frame',
      {
        Position = UDim2.fromOffset(inset, 2),
        Size = UDim2.new(1, -(inset * 2 + (smallButton and 70 or 0)), 0, rowHeight),
        BackgroundColor3 = Theme.Surface,
        BorderSizePixel = 0,
        Parent = card,
      }
    )
    addCorner(frame, UDim.new(0, 6))
    local stroke = addStroke(frame)
    textBox = create(
      'TextBox',
      {
        Position = UDim2.fromOffset(8, 0),
        Size = UDim2.new(1, -16, 1, 0),
        BackgroundTransparency = 1,
        Text = '',
        PlaceholderText = placeholder,
        PlaceholderColor3 = Theme.Muted,
        TextColor3 = Theme.Text,
        TextSize = 13,
        FontFace = Fonts.Regular,
        TextXAlignment = Enum.TextXAlignment.Center,
        TextTruncate = Enum.TextTruncate.AtEnd,
        ClearTextOnFocus = false,
        Parent = frame,
      }
    )
    textBox.Focused:Connect(function()
      tween(stroke, { Color = Theme.StrokeHover }, 0.15)
    end)
    textBox.FocusLost:Connect(function(enterPressed)
      tween(stroke, { Color = Theme.Stroke }, 0.2)
      if enterPressed and textBox.Text ~= '' then
        safeCall(onSubmit, textBox.Text)
      end
    end)
    if smallButton then
      local function onSignal()
        local size = smallButton.AbsoluteSize.X / container.Window.Scale.Scale
        frame.Size = UDim2.new(1, -(inset * 2 + size + 6), 0, rowHeight)
      end
      smallButton:GetPropertyChangedSignal('AbsoluteSize'):Connect(onSignal)
      task.defer(onSignal)
    end
    return registerControl(container, { Name = placeholder }, {
      Get = function()
        return textBox.Text
      end,
      Set = function(_self, text)
        textBox.Text = tostring(text or '')
      end,
    }, card, 'ActionInput')
  end
  function Container:KeyRedemption()
    local window = self.Window
    local input = createTextInputRow(self, 'Enter a key', 'Redeem', function(value)
      window:RedeemKey(value)
    end)
    window._keyInputs[input] = true
    input:Set(window._keyText or '')
    table.insert(input._listeners, function() window._keyInputs[input] = nil end)
    return input
  end
  -- trim(value): Trims whitespace.
  local function trim(value)
    return (tostring(value or ''):match('^%s*(.-)%s*$'))
  end
  -- getManagerGroupbox(container, options, defaultName, icon): Gets (or creates) the groupbox used by Config / Theme managers.
  do
    local function getManagerGroupbox(container, options, defaultName, icon)
      if container._groupbox then
        return container
      end
      local groupbox = container:Groupbox({
        Name = options.Name or defaultName,
        Icon = options.Icon or icon,
        Side = options.Side,
        Locked = options.Locked,
      })
      groupbox._manager = true
      return groupbox
    end
    -- Container:ConfigManager(options): Ready-made config save / load / autoload UI.
    function Container:ConfigManager(options)
      options = normalizeOptions(options, { Title = 'Name' })
      local managerGroupbox = getManagerGroupbox(self, options, 'Configs', 'folder')
      local window = self.Window
      local state: DynamicState = {}
      local dropdown, label, dropdown2
      local function notify(success, title, content)
        window:Notify({ Title = title, Content = content, Type = success and 'Success' or 'Error', Duration = 3 })
      end
      local function updateStatus()
        label:Set(
          ('loaded: %s   |   autoload: %s'):format(
            window.LoadedConfig or 'none',
            window:GetAutoload() or 'none'
          )
        )
      end
      local function getSelected()
        local selected = dropdown:Get()
        if not selected then
          notify(false, 'No config selected', 'Pick one from the list first')
        end
        return selected
      end
      local textInputRow = createTextInputRow(
        managerGroupbox,
        options.Placeholder or 'config name',
        nil,
        function(options2)
          state:Create(options2)
        end
      )
      local configs = window:ListConfigs()
      local loadedConfig = window.LoadedConfig or window:GetAutoload()
      dropdown = managerGroupbox:Dropdown({
        Stacked = true,
        Options = configs,
        Default = table.find(configs, loadedConfig) and loadedConfig or nil,
        EmptyText = '--',
        NoneText = '--',
      })
      managerGroupbox:ButtonRow({
        {
          Name = 'Create',
          Callback = function()
            state:Create(textInputRow:Get())
          end,
        },
        {
          Name = 'Save',
          Callback = function()
            state:Save()
          end,
        },
      })
      managerGroupbox:ButtonRow({
        {
          Name = 'Load',
          Callback = function()
            state:Load()
          end,
        },
        {
          Name = 'Delete',
          Style = 'Danger',
          Callback = function()
            state:Delete()
          end,
        },
      })
      managerGroupbox:ButtonRow({
        {
          Name = 'Set autoload',
          Callback = function()
            state:SetAutoload()
          end,
        },
        {
          Name = 'Clear autoload',
          Callback = function()
            state:ClearAutoload()
          end,
        },
      })
      managerGroupbox:ButtonRow({
        {
          Name = 'Rename',
          Callback = function()
            state:Rename(nil, textInputRow:Get())
          end,
        },
        {
          Name = 'Reset',
          Style = 'Danger',
          Callback = function()
            state:Reset()
          end,
        },
      })
      label = managerGroupbox:Label('loaded: none   |   autoload: none')
      dropdown2 = managerGroupbox:Dropdown({
        Name = 'Autoload mode',
        Stacked = true,
        Options = { 'All accounts', 'This account' },
        Default = window:GetAutoloadMode() == 'Account' and 'This account' or 'All accounts',
        AllowNone = false,
        Callback = function(value)
          state:SetAutoloadMode(value == 'This account' and 'Account' or 'Global')
        end,
      })
      managerGroupbox:Button({
        Name = 'Refresh list',
        Callback = function()
          state:Refresh()
        end,
      })
      managerGroupbox:Divider({ Text = 'share' })
      managerGroupbox:Button({
        Name = 'Copy code',
        Callback = function()
          state:Export()
        end,
      })
      local textInputRow2 = createTextInputRow(
        managerGroupbox,
        'paste a config code...',
        nil,
        function(code)
          state:Import(code)
        end
      )
      managerGroupbox:Button({
        Name = 'Import code',
        Callback = function()
          state:Import(textInputRow2:Get())
        end,
      })
      function state:Refresh()
        local configs2 = window:ListConfigs()
        local selected = dropdown:Get()
        dropdown:Refresh(configs2, true)
        if selected and not table.find(configs2, selected) then
          dropdown:Set(
            window.LoadedConfig and table.find(configs2, window.LoadedConfig) and window.LoadedConfig
              or nil,
            true
          )
        end
        updateStatus()
      end
      local function select2(name)
        state:Refresh()
        dropdown:Set(name, true)
      end
      function state:Create(options2)
        options2 = trim(options2)
        if options2 == '' then
          notify(false, 'Name the config', 'Type a name before creating it')
          return false, 'invalid config name'
        end
        if not isValidConfigName(options2) then
          notify(false, 'Invalid name', 'Names cannot contain \\ / : * ? " < > |')
          return false, 'invalid config name'
        end
        local ok, err = window:SaveConfig(options2)
        if ok then
          window.LoadedConfig = options2
          textInputRow:Set('')
          select2(options2)
        end
        notify(ok, ok and 'Config created' or 'Create failed', ok and options2 or tostring(err))
        return ok, err
      end
      function state:Save(name)
        name = name or dropdown:Get()
        if not name then
          local text = trim(textInputRow:Get())
          if text == '' then
            notify(false, 'No config selected', 'Pick one from the list or type a name')
            return false, 'invalid config name'
          end
          return state:Create(text)
        end
        local ok, err = window:SaveConfig(name)
        if ok then
          window.LoadedConfig = name
          updateStatus()
        end
        notify(ok, ok and 'Config saved' or 'Save failed', ok and name or tostring(err))
        return ok, err
      end
      function state:Load(name)
        name = name or getSelected()
        if not name then
          return false, 'no config selected'
        end
        local ok, err = window:LoadConfig(name)
        notify(ok, ok and 'Config loaded' or 'Load failed', ok and name or tostring(err))
        return ok, err
      end
      function state:Delete(name)
        name = name or getSelected()
        if not name then
          return
        end
        window:Confirm({
          Title = 'Delete config',
          Content = 'Remove ' .. name .. '? This cannot be undone.',
          Icon = 'trash-2',
          ConfirmText = 'Delete',
          Callback = function()
            local ok, err = window:DeleteConfig(name)
            if ok then
              if window:GetAutoload('Account') == name then
                window:SetAutoload(nil, 'Account')
              end
              if window:GetAutoload('Global') == name then
                window:SetAutoload(nil, 'Global')
              end
              dropdown:Set(nil, true)
            end
            state:Refresh()
            notify(ok, ok and 'Config deleted' or 'Delete failed', ok and name or tostring(err))
          end,
        })
      end
      function state:Rename(name, newName)
        name = name or getSelected()
        if not name then
          return
        end
        newName = trim(newName)
        if newName == '' then
          notify(false, 'Name the config', 'Type the new name in the name box')
          return
        end
        if not isValidConfigName(newName) then
          notify(false, 'Invalid name', 'Names cannot contain \\ / : * ? " < > |')
          return
        end
        local ok, err = window:RenameConfig(name, newName)
        if ok then
          textInputRow:Set('')
          select2(newName)
        end
        notify(
          ok,
          ok and 'Config renamed' or 'Rename failed',
          ok and (name .. ' -> ' .. newName) or tostring(err)
        )
      end
      function state:Reset()
        window:Confirm({
          Title = 'Reset settings',
          Content = [[Put every setting back to its default and delete this script's folder? Saved configs, themes and autoload are removed for good.]],
          Icon = 'rotate-ccw',
          ConfirmText = 'Reset',
          Callback = function()
            window:ResetConfig()
            local current = window:ClearWorkspace()
            window:_applyDefaultTheme()
            dropdown:Set(nil, true)
            state:Refresh()
            dropdown2:Set('All accounts', true)
            notify(
              current,
              current and 'Settings reset' or 'Reset incomplete',
              current and 'Everything is back to its default'
                or 'Some files in ' .. window.ConfigFolder .. ' could not be deleted'
            )
          end,
        })
      end
      function state:SetAutoload(value)
        value = value or getSelected()
        if not value then
          return
        end
        local ok, err = window:SetAutoload(value)
        notify(ok, ok and 'Autoload set' or 'Autoload failed', ok and value or tostring(err))
      end
      function state:ClearAutoload()
        local autoload = window:GetAutoload()
        if not autoload then
          notify(false, 'No autoload', 'Nothing is set to autoload')
          return
        end
        local ok, err = window:SetAutoload(nil)
        notify(ok, ok and 'Autoload cleared' or 'Clear failed', ok and autoload or tostring(err))
      end
      function state:ToggleAutoload(name)
        name = name or getSelected()
        if not name then
          return
        end
        if window:GetAutoload() == name then
          state:ClearAutoload()
        else
          state:SetAutoload(name)
        end
      end
      function state:SetAutoloadMode(value)
        local ok, err = window:SetAutoloadMode(value)
        local text = value == 'Account' and 'This account' or 'All accounts'
        if dropdown2:Get() ~= text then
          dropdown2:Set(text, true)
        end
        notify(
          ok ~= false,
          ok ~= false and 'Autoload mode' or 'Mode change failed',
          ok ~= false and text or tostring(err)
        )
      end
      function state:Export(name)
        local ok, code = window:ExportConfig(name)
        if not ok then
          notify(false, 'Export failed', tostring(code))
          return nil
        end
        window:CopyToClipboard(ok, 'Config code')
        return ok
      end
      function state:Import(value)
        value = trim(value)
        if value == '' then
          notify(false, 'Nothing to import', 'Paste a config code first')
          return
        end
        local ok, payload = window:DecodeConfig(value)
        if not ok then
          notify(false, 'Import failed', 'Invalid config code')
          return
        end
        local text = trim(textInputRow:Get())
        if text == '' then
          text = nil
          if isValidConfigName(payload.Name) then
            text = payload.Name
            local counter = 2
            while window:ConfigExists(text) do
              text = ('%s (%d)'):format(payload.Name, counter)
              counter = counter + (1)
            end
          end
        elseif not isValidConfigName(text) then
          notify(false, 'Invalid name', 'Names cannot contain \\ / : * ? " < > |')
          return
        end
        local function doImport()
          local ok2, err = window:ImportConfig(value, text, true)
          if ok2 then
            textInputRow2:Set('')
            if text then
              textInputRow:Set('')
              select2(text)
            end
          end
          notify(
            ok2,
            ok2 and 'Config imported' or 'Import failed',
            ok2 and (text or 'Applied to current settings') or tostring(err)
          )
        end
        if payload.Folder and payload.Folder ~= window.ConfigFolder then
          window:Confirm({
            Title = 'Different script',
            Content = ([[This config was made for %s. Import it anyway? Only matching settings are applied.]]):format(
              payload.Folder
            ),
            Icon = 'triangle-alert',
            ConfirmText = 'Import',
            Callback = doImport,
          })
          return
        end
        doImport()
      end
      local disconnect = window:OnConfigChanged(function()
        state:Refresh()
        if window.LoadedConfig and dropdown:Get() == nil then
          dropdown:Set(window.LoadedConfig, true)
        end
      end)
      label._listeners = label._listeners or {}
      table.insert(label._listeners, disconnect)
      updateStatus()
      return state
    end
    local themePresetOrder = {
      'Midnight',
      'Nebula',
      'Synthwave',
      'Sakura',
      'Velvet',
      'Rose',
      'Crimson',
      'Sunset',
      'Amber',
      'Gold',
      'Cyber',
      'Toxic',
      'Matcha',
      'Emerald',
      'Aurora',
      'Ocean',
      'Frost',
      'Abyss',
      'Mono',
      'Halloween',
      'Haunted',
      'Christmas',
      'Valentine',
      'Lunar',
      'Tropical',
      'Dracula',
      'Coffee',
    }
    -- getAvailablePresets(): Returns theme presets in display order.
    local function getAvailablePresets()
      local list, data = {}, {}
      for index, themePresetOrderItem in ipairs(themePresetOrder) do
        if Library.ThemePresets[themePresetOrderItem] then
          table.insert(list, themePresetOrderItem)
          data[themePresetOrderItem] = true
        end
      end
      local list2 = {}
      for key in pairs(Library.ThemePresets) do
        if not data[key] then
          table.insert(list2, key)
        end
      end
      table.sort(list2)
      for index, item in ipairs(list2) do
        table.insert(list, item)
      end
      return list
    end

    local function track(registry, control)
      registry[control] = true
      table.insert(control._listeners, function() registry[control] = nil end)
      return control
    end
    function Window:_trackPicker(control)
      return track(self._presetControls, control)
    end
    function Window:_syncTheme()
      local name = Library.ThemeName
      local preset = name and Library.ThemePresets[name] and name or nil
      for picker in pairs(self._presetControls) do
        if picker:Get() ~= preset then picker:Set(preset, true) end
      end
      for toggle in pairs(self._snowControls) do
        toggle:SetVisible(name == 'Christmas')
        toggle:Set(self._snowEnabled, true)
      end
      self:_updateTier()
    end
    function Window:ChooseTheme(name)
      if not Library.ThemePresets[name] then return false end
      Library:SetTheme(name)
      self:_remember({ Preset = name })
      return true
    end
    function Window:_scaleSetting(container)
      return track(self._scaleControls, container:Slider({
        Name = 'UI Scale', Min = 60, Max = 150, Step = 5, Suffix = '%',
        Default = math.floor(self:GetUIScale() * 100 + 0.5),
        Callback = function(value) self:SetUIScale(value / 100) end,
        OnRelease = function() self:_flushAppearance() end,
      }))
    end
    function Window:_snowSetting(container)
      return track(self._snowControls, container:Toggle({
        Name = 'Christmas Snow', Visible = Library.ThemeName == 'Christmas',
        Default = self._snowEnabled, Callback = function(value) self:SetChristmasSnow(value) end,
      }))
    end
    function Window:_homeSettings(page)
      self.HomeTheme = self:_trackPicker(page:Dropdown({
        Name = 'Choose Theme', Options = getAvailablePresets(), AllowNone = false,
        Default = Library.ThemePresets[Library.ThemeName] and Library.ThemeName or nil,
        NoneText = 'Custom', Searchable = true, Callback = function(name) self:ChooseTheme(name) end,
      }))
      self.HomeScale = self:_scaleSetting(page)
      self:_snowSetting(page)
      self.KeyInput = page:KeyRedemption()
    end
    -- Container:ThemeManager(options): Ready-made theme picker / editor UI.
    function Container:ThemeManager(options)
      options = normalizeOptions(options, { Title = 'Name' })
      local managerGroupbox = getManagerGroupbox(self, options, 'Themes', 'palette')
      local window = self.Window
      local state: DynamicState = {}
      local dropdown, label, buttonRow, dropdown2
      local toggle, toggle2, dropdown5, dropdown6
      local dropdown7, _textInputRow, slider, callback
      local slider2, dropdown8, toggle3, slider3
      local function notify(success, title, content)
        window:Notify({ Title = title, Content = content, Type = success and 'Success' or 'Error', Duration = 3 })
      end
      local function updateStatus()
        local defaultTheme = window:GetDefaultTheme()
        label:Set('Default theme: ' .. (defaultTheme or 'none'))
        local selected = dropdown:Get() or dropdown2:Get()
        buttonRow:SetText(
          2,
          (selected and selected == defaultTheme) and 'Clear Default' or 'Set Default'
        )
      end
      local function getSelected()
        local selected = dropdown:Get()
        if not selected then
          notify(false, 'No theme selected', 'Pick one from the list first')
        end
        return selected
      end
      dropdown2 = managerGroupbox:Dropdown({
        Name = 'Preset',
        Options = getAvailablePresets(),
        Default = Library.ThemePresets[Library.ThemeName or ''] and Library.ThemeName or nil,
        NoneText = 'custom',
        AllowNone = false,
        Callback = function(value)
          if value then
            window:ChooseTheme(value)
            dropdown:Set(nil, true)
            updateStatus()
          end
        end,
      })
      window:_trackPicker(dropdown2)
      if options.Weather ~= false then window:_snowSetting(managerGroupbox) end
      if window._backdrop and options.Dim ~= false then
        toggle = managerGroupbox:Toggle({
          Name = 'Dim',
          Default = window._backdropDim,
          Callback = function(value)
            window:SetDim(value)
          end,
        })
      end
      if options.Transparent ~= false then
        toggle2 = managerGroupbox:Toggle({
          Name = 'Transparent',
          Default = window.Transparent == true,
          Callback = function(value)
            window:SetTransparent(value)
          end,
        })
      end
      if options.DragSkeleton ~= false and options.DragStyle ~= false then
        dropdown5 = managerGroupbox:Dropdown({
          Name = 'Drag Style',
          Options = Library.DragStyles,
          Default = window.DragStyle,
          AllowNone = false,
          Callback = function(value)
            if value then
              window:SetDragStyle(value)
            end
          end,
        })
      end
      if options.IslandStyle ~= false then
        dropdown6 = managerGroupbox:Dropdown({
          Name = 'Dynamic Island',
          Options = Library.IslandStyles,
          Default = window.IslandStyle,
          AllowNone = false,
          Callback = function(value)
            if value then
              window:SetIslandStyle(value)
            end
          end,
        })
      end
      if options.AdaptiveSize ~= false then
        toggle3 = managerGroupbox:Toggle({
          Name = 'Adaptive Size',
          Default = window:GetAdaptiveSize(),
          Callback = function(value)
            window:SetAdaptiveSize(value)
          end,
        })
      end
      if options.Scale ~= false then
        slider2 = window:_scaleSetting(managerGroupbox)
      end
      if options.Density ~= false then
        dropdown8 = managerGroupbox:Dropdown({
          Name = 'Density',
          Options = { 'Compact', 'Default', 'Comfortable' },
          Default = Library.Density,
          AllowNone = false,
          Callback = function(value)
            if value then
              Library:SetDensity(value)
            end
          end,
        })
      end
      if options.CornerRadius ~= false then
        slider3 = managerGroupbox:Slider({
          Name = 'Corner Radius',
          Min = 0,
          Max = 20,
          Increment = 1,
          Default = Library:GetCornerRadius(),
          Suffix = 'px',
          Callback = function(value)
            Library:SetCornerRadius(value)
          end,
        })
      end
      if options.Background ~= false then
        callback = function(name)
          if name == nil or name == '' then
            return 'None'
          end
          return table.find(window:ListBackgrounds(), name) and name or nil
        end
        local function applyBackground(source, silent)
          task.spawn(function()
            local ok, err = window:SetBackground(source)
            if ok and not silent then
              dropdown7:Set(callback(window.Background), true)
            elseif not ok and err ~= 'replaced by a newer background' then
              notify(false, 'Background failed', tostring(err))
            end
          end)
        end
        local backgrounds = window:ListBackgrounds()
        table.insert(backgrounds, 1, 'None')
        dropdown7 = managerGroupbox:Dropdown({
          Name = 'Background',
          Options = backgrounds,
          Default = callback(window.Background),
          NoneText = 'custom',
          AllowNone = false,
          Callback = function(value)
            if value then
              applyBackground(value, true)
            end
          end,
        })
        _textInputRow = createTextInputRow(managerGroupbox, 'image id or url', 'Set', function(value)
          value = trim(value)
          if value == '' then
            notify(false, 'No image', 'Paste an image id or link first')
            return
          end
          applyBackground(value)
        end)
        slider = managerGroupbox:Slider({
          Name = 'Background Opacity',
          Min = 0,
          Max = 100,
          Default = math.floor((1 - window.BackgroundTransparency) * 100 + 0.5),
          Suffix = '%',
          Callback = function(value)
            window:SetBackgroundTransparency(1 - value / 100)
          end,
        })
      end
      local textInputRow2 = createTextInputRow(
        managerGroupbox,
        options.Placeholder or 'theme name',
        'Create',
        function(options2)
          state:Create(options2)
        end
      )
      dropdown = managerGroupbox:Dropdown({
        Name = 'Theme',
        Options = window:ListThemes(),
        Default = (function()
          local defaultTheme = window:GetDefaultTheme()
          return defaultTheme and not Library.ThemePresets[defaultTheme] and defaultTheme or nil
        end)(),
        EmptyText = 'no themes',
        NoneText = 'select',
        Callback = function()
          updateStatus()
        end,
      })
      managerGroupbox:ButtonRow({
        {
          Name = 'Save',
          Callback = function()
            state:Save()
          end,
        },
        {
          Name = 'Load',
          Callback = function()
            state:Load()
          end,
        },
      })
      buttonRow = managerGroupbox:ButtonRow({
        {
          Name = 'Delete',
          Callback = function()
            state:Delete()
          end,
        },
        {
          Name = 'Set Default',
          Callback = function()
            state:ToggleDefault()
          end,
        },
      })
      label = managerGroupbox:Label('Default theme: none')
      function state:Refresh()
        dropdown:Refresh(window:ListThemes(), true)
        if dropdown7 then
          local backgrounds = window:ListBackgrounds()
          table.insert(backgrounds, 1, 'None')
          dropdown7:Refresh(backgrounds, true, true)
        end
        updateStatus()
      end
      function state:Create(options2)
        options2 = trim(options2)
        if options2 == '' then
          notify(false, 'Name the theme', 'Type a name before creating it')
          return
        end
        if Library.ThemePresets[options2] then
          notify(false, 'Name taken', options2 .. ' is a built-in preset')
          return
        end
        local ok, err = window:SaveTheme(options2)
        state:Refresh()
        if ok then
          dropdown:Set(options2, true)
          textInputRow2:Set('')
          updateStatus()
        end
        notify(ok, ok and 'Theme created' or 'Create failed', ok and options2 or tostring(err))
      end
      function state:Save(name)
        name = name or getSelected()
        if not name then
          return
        end
        local ok, err = window:SaveTheme(name)
        notify(ok, ok and 'Theme saved' or 'Save failed', ok and name or tostring(err))
      end
      function state:Load(name)
        name = name or getSelected()
        if not name then
          return
        end
        local ok, err = window:LoadTheme(name)
        if ok then
          dropdown2:Set(nil, true)
        end
        notify(ok ~= false, ok and 'Theme loaded' or 'Load failed', ok and name or tostring(err))
      end
      function state:Delete(name)
        name = name or getSelected()
        if not name then
          return
        end
        window:Confirm({
          Title = 'Delete theme',
          Content = 'Remove ' .. name .. '? This cannot be undone.',
          Icon = 'trash-2',
          ConfirmText = 'Delete',
          Callback = function()
            local ok, err = window:DeleteTheme(name)
            state:Refresh()
            notify(ok, ok and 'Theme deleted' or 'Delete failed', ok and name or tostring(err))
          end,
        })
      end
      function state:ToggleDefault(name)
        name = name or dropdown:Get() or dropdown2:Get()
        if not name then
          notify(false, 'Nothing selected', 'Pick a theme or a preset first')
          return
        end
        local flag = window:GetDefaultTheme() == name
        local ok, err = window:SetDefaultTheme(not flag and name or nil)
        updateStatus()
        notify(
          ok ~= false,
          flag and 'Default cleared' or 'Default theme set',
          ok ~= false and name or tostring(err)
        )
      end
      if options.Customize ~= false then
        managerGroupbox:Divider()
        local colors = options.Colors
          or {
            { 'Accent', 'Accent' },
            { 'AccentDark', 'On accent' }, { 'Surface', 'Panel' },
            { 'Surface3', 'Raised panel' }, { 'Stroke', 'Borders' },
            { 'StrokeHover', 'Hover border' }, { 'Success', 'Success' },
            { 'Warning', 'Warning' }, { 'Error', 'Error' },
            { 'Background', 'Background' },
            { 'Surface2', 'Surface' },
            { 'Text', 'Text' },
            { 'Muted', 'Muted text' },
          }
        for index, color in ipairs(colors) do
          local entry, entry2 = color[1], color[2] or color[1]
          local pendingColor, flag = nil, false
          local colorPicker
          colorPicker = managerGroupbox:ColorPicker({
            Name = entry2,
            Default = Theme[entry],
            Callback = function(value)
              pendingColor = value
              if flag then
                return
              end
              flag = true
              task.delay(0.08, function()
                flag = false
              if window._destroyed or colorPicker._destroyed then return end
                Library:SetTheme({ [entry] = pendingColor }, true)
                dropdown2:Set(nil, true)
              end)
            end,
          })
          local function refreshPicker()
            if colorPicker.Value ~= Theme[entry] then
              colorPicker:Set(Theme[entry], true)
            end
          end
          table.insert(window._themeHooks, refreshPicker)
          table.insert(Library._themeListeners, refreshPicker)
          table.insert(colorPicker._listeners, function()
            for _, hooks in ipairs({ Library._themeListeners, window._themeHooks }) do
              local i = table.find(hooks, refreshPicker)
              if i then table.remove(hooks, i) end
            end
          end)
        end
      end
      if options.Flag ~= false then
        local flag = type(options.Flag) == 'string' and options.Flag or '__Theme'
        local state3 =
          { _type = 'Theme', _searchName = 'Theme', _searchKey = 'theme', _listeners = {} }
        function state3:Get()
          local data = {}
          for index, themeKey in ipairs(themeKeys) do
            data[themeKey] = colorToHex6(Theme[themeKey])
          end
          return {
            Name = dropdown2:Get() or dropdown:Get(),
            Colors = data,
            ChristmasSnow = window._snowEnabled,
            Dim = if toggle then window._backdropDim == true else nil,
            Transparent = if toggle2 then window.Transparent == true else nil,
            DragStyle = dropdown5 and window.DragStyle or nil,
            IslandStyle = dropdown6 and window.IslandStyle or nil,
            CornerRadius = slider3 and Library:GetCornerRadius() or nil,
            UIScale = slider2 and window:GetUIScale() or nil,
            AdaptiveSize = if toggle3 then window:GetAdaptiveSize() else nil,
            Density = dropdown8 and Library.Density or nil,
            Background = dropdown7 and (window.Background or '') or nil,
            BackgroundTransparency = dropdown7 and window.BackgroundTransparency or nil,
          }
        end
        function state3:Set(value)
          if type(value) ~= 'table' then
            return
          end
          local name = type(value.Name) == 'string' and value.Name or nil
          if type(value.Colors) == 'table' then
            Library:SetTheme(value.Colors, true, name)
          elseif name and Library.ThemePresets[name] then
            Library:SetTheme(name)
          end
          if name and Library.ThemePresets[name] then
            Library.ThemeName = name
            dropdown2:Set(name, true)
            dropdown:Set(nil, true)
          else
            if name then
              Library.ThemeName = name
            end
            dropdown2:Set(nil, true)
            dropdown:Set(name and table.find(window:ListThemes(), name) and name or nil, true)
          end
          if type(value.ChristmasSnow) == 'boolean' then window:SetChristmasSnow(value.ChristmasSnow) end
          window:_syncTheme()
          window:_refreshBackdrop()
          if toggle and type(value.Dim) == 'boolean' then
            window:SetDim(value.Dim)
            toggle:Set(value.Dim, true)
          end
          if toggle2 and type(value.Transparent) == 'boolean' then
            window:SetTransparent(value.Transparent)
            toggle2:Set(value.Transparent, true)
          end
          if dropdown5 and type(value.DragStyle) == 'string' then
            dropdown5:Set(window:SetDragStyle(value.DragStyle), true)
          elseif dropdown5 and type(value.DragSkeleton) == 'boolean' then
            window:SetDragSkeleton(value.DragSkeleton)
            dropdown5:Set(window.DragStyle, true)
          end
          if dropdown6 and type(value.IslandStyle) == 'string' then
            dropdown6:Set(window:SetIslandStyle(value.IslandStyle), true)
          end
          if slider3 and tonumber(value.CornerRadius) then
            slider3:Set(Library:SetCornerRadius(value.CornerRadius), true)
          end
          if toggle3 and type(value.AdaptiveSize) == 'boolean' then
            window:SetAdaptiveSize(value.AdaptiveSize)
            toggle3:Set(value.AdaptiveSize, true)
          end
          if slider2 and tonumber(value.UIScale) then
            window:SetUIScale(tonumber(value.UIScale))
            slider2:Set(math.floor(window:GetUIScale() * 100 + 0.5), true)
          end
          if dropdown8 and type(value.Density) == 'string' then
            dropdown8:Set(Library:SetDensity(value.Density), true)
          end
          if dropdown7 and tonumber(value.BackgroundTransparency) then
            window:SetBackgroundTransparency(tonumber(value.BackgroundTransparency))
            slider:Set(math.floor((1 - window.BackgroundTransparency) * 100 + 0.5), true)
          end
          if
            dropdown7
            and type(value.Background) == 'string'
            and value.Background ~= (window.Background or '')
          then
            local background = value.Background
            dropdown7:Set(callback(background), true)
            task.spawn(window.SetBackground, window, background)
          end
          updateStatus()
        end
        Library.Flags[flag] = state3
        window:_flagCreated(flag, state3)
        table.insert(label._listeners, function() Util.releaseFlag(window, flag, state3) end)
      end
      window._workspaceListeners = window._workspaceListeners or {}
      local function resetWorkspace()
        dropdown:Set(nil, true)
        state:Refresh()
      end
      table.insert(window._workspaceListeners, resetWorkspace)
      table.insert(label._listeners, function()
        local i = table.find(window._workspaceListeners, resetWorkspace)
        if i then table.remove(window._workspaceListeners, i) end
      end)
      updateStatus()
      return state
    end
    Container.CreateButtonRow = Container.ButtonRow
    Container.CreateConfigManager = Container.ConfigManager
    Container.CreateThemeManager = Container.ThemeManager
  end
  do
    local statusHeights = { Plain = 22, Row = 24, Badge = 28, Dot = 24, Bar = 38, Stat = 46 }
    local function statusColor(tone)
      return Library._color(tone) or Theme.Accent
    end
    -- formatNumber(value): Number to short text.
    local function formatNumber(value)
      if value == math.floor(value) then
        return tostring(math.floor(value))
      end
      return string.format('%.1f', value)
    end
    -- parseProgress(value, max): Parses "current / max" or number pairs.
    local function parseProgress(value, max)
      if type(value) == 'number' and type(max) == 'number' then
        return value, max
      end
      if type(value) == 'string' then
        local text = (value:gsub(',', ''))
        local capture, capture2 = text:match('^%s*(%-?[%d%.]+)%s*/%s*(%-?[%d%.]+)')
        if capture then
          return tonumber(capture), tonumber(capture2)
        end
      end
      return nil, nil
    end
    -- Container:Status(options): Single status row.
    function Container:Status(options)
      options = normalizeOptions(
        options,
        { Title = 'Name', Text = 'Value', Content = 'Value', CurrentValue = 'Value', Default = 'Value' }
      )
      local style = statusHeights[options.Style] and options.Style or 'Plain'
      local compact = getMetrics(self).Compact
      local window = self.Window
      local entry = statusHeights[style]
      local padding = compact and 0 or 8
      local card = createCard(self, 'Frame', entry + padding * 2, options)
      local frame = create(
        'Frame',
        {
          Position = UDim2.fromOffset(14, padding),
          Size = UDim2.new(1, -28, 0, entry),
          BackgroundTransparency = 1,
          Parent = card,
        }
      )
      local status = {
        Value = options.Value,
        Max = options.Max,
        Tone = options.Tone or 'Accent',
        Name = options.Name or '',
        Color = options.Color or options.ValueColor,
      }
      local label, label2, frame2, stroke, frame3, frame4, frame5
      local flag = false
      local function getLabelText()
        return style == 'Plain' and (status.Name .. ':') or status.Name
      end
      if style == 'Plain' then
        create(
          'UIListLayout',
          {
            FillDirection = Enum.FillDirection.Horizontal,
            VerticalAlignment = Enum.VerticalAlignment.Center,
            SortOrder = Enum.SortOrder.LayoutOrder,
            Padding = UDim.new(0, 5),
            Parent = frame,
          }
        )
        label = createLabel({
          Size = UDim2.new(0, 0, 1, 0),
          AutomaticSize = Enum.AutomaticSize.X,
          TextSize = 12,
          FontFace = Fonts.Regular,
          TextColor3 = Theme.Muted,
          TextTruncate = Enum.TextTruncate.None,
          LayoutOrder = 1,
          Parent = frame,
        })
        label2 = createLabel({
          Size = UDim2.new(0, 0, 1, 0),
          AutomaticSize = Enum.AutomaticSize.X,
          TextSize = 12,
          TextColor3 = Theme.Text,
          TextTruncate = Enum.TextTruncate.None,
          LayoutOrder = 2,
          Parent = frame,
        })
      elseif style == 'Stat' then
        label = createLabel({
          Position = UDim2.fromOffset(0, 3),
          Size = UDim2.new(1, 0, 0, 14),
          TextSize = 11,
          TextColor3 = Theme.Muted,
          Parent = frame,
        })
        label2 = createLabel({
          Position = UDim2.fromOffset(0, 18),
          Size = UDim2.new(1, 0, 0, 24),
          TextSize = 20,
          FontFace = Fonts.Bold,
          TextColor3 = Theme.Text,
          Parent = frame,
        })
      else
        local dotWidth = 0
        if style == 'Dot' then
          dotWidth = 18
          frame4 = create(
            'Frame',
            {
              AnchorPoint = Vector2.new(0.5, 0.5),
              Position = UDim2.new(0, 5, 0.5, 0),
              Size = UDim2.fromOffset(8, 8),
              BackgroundColor3 = statusColor(status.Tone),
              BackgroundTransparency = 0.4,
              BorderSizePixel = 0,
              Parent = frame,
            }
          )
          addCorner(frame4, UDim.new(1, 0))
          frame3 = create(
            'Frame',
            {
              AnchorPoint = Vector2.new(0.5, 0.5),
              Position = UDim2.new(0, 5, 0.5, 0),
              Size = UDim2.fromOffset(8, 8),
              BackgroundColor3 = statusColor(status.Tone),
              BorderSizePixel = 0,
              Parent = frame,
            }
          )
          addCorner(frame3, UDim.new(1, 0))
        if options.Pulse == true then
          tween(frame4, { Size = UDim2.fromOffset(20, 20), BackgroundTransparency = 1 }, 1.4)
          else
            frame4.Visible = false
          end
        end
        local entry2 = style == 'Bar' and 18 or entry
        label = createLabel({
          Position = UDim2.fromOffset(dotWidth, 0),
          Size = UDim2.new(0.55, -dotWidth, 0, entry2),
          TextSize = 12,
          FontFace = Fonts.Regular,
          TextColor3 = Theme.Muted,
          Parent = frame,
        })
        if style == 'Badge' then
          flag = true
          frame2 = create(
            'Frame',
            {
              AnchorPoint = Vector2.new(1, 0.5),
              Position = UDim2.new(1, 0, 0.5, 0),
              Size = UDim2.fromOffset(0, 22),
              AutomaticSize = Enum.AutomaticSize.X,
              BackgroundColor3 = statusColor(status.Tone),
              BackgroundTransparency = 0.86,
              BorderSizePixel = 0,
              Parent = frame,
            }
          )
          addCorner(frame2, UDim.new(1, 0))
          stroke = addStroke(frame2, statusColor(status.Tone), 0.6)
          addPadding(frame2, 10, 10)
          label2 = createLabel({
            Size = UDim2.new(0, 0, 1, 0),
            AutomaticSize = Enum.AutomaticSize.X,
            TextSize = 12,
            TextColor3 = statusColor(status.Tone),
            TextTruncate = Enum.TextTruncate.None,
            Parent = frame2,
          })
        else
          label2 = createLabel({
            AnchorPoint = Vector2.new(1, 0),
            Position = UDim2.new(1, 0, 0, 0),
            Size = UDim2.new(0.45, 0, 0, entry2),
            TextSize = 12,
            TextColor3 = Theme.Text,
            TextXAlignment = Enum.TextXAlignment.Right,
            Parent = frame,
          })
        end
        if style == 'Bar' then
          local frame6 = create(
            'Frame',
            {
              Position = UDim2.fromOffset(0, 25),
              Size = UDim2.new(1, 0, 0, 5),
              BackgroundColor3 = Theme.Surface3,
              BorderSizePixel = 0,
              ClipsDescendants = true,
              Parent = frame,
            }
          )
          addCorner(frame6, UDim.new(1, 0))
          frame5 = create(
            'Frame',
            {
              Size = UDim2.new(0, 0, 1, 0),
              BackgroundColor3 = statusColor(status.Tone),
              BorderSizePixel = 0,
              Parent = frame6,
            }
          )
          addCorner(frame5, UDim.new(1, 0))
        end
      end
      local current = nil
      local function animate(animated)
        label.Text = Library._rich(getLabelText())
        local shown = status.Value
        local placeholder = shown == nil and (options.Placeholder or '-') or tostring(shown)
        if style == 'Bar' then
          local current2, max = parseProgress(shown, status.Max)
          if current2 and max then
            status.Max = max
            placeholder = formatNumber(current2) .. ' / ' .. formatNumber(max)
            local amount = max > 0 and math.clamp(current2 / max, 0, 1) or 0
            tween(
              frame5,
              { Size = UDim2.new(amount, 0, 1, 0) },
              animated and 0.4 or 0,
              Enum.EasingStyle.Quint
            )
          elseif type(shown) == 'number' and shown <= 1 then
            placeholder = string.format('%d%%', math.floor(shown * 100 + 0.5))
            tween(
              frame5,
              { Size = UDim2.new(math.clamp(shown, 0, 1), 0, 1, 0) },
              animated and 0.4 or 0,
              Enum.EasingStyle.Quint
            )
          end
        end
        placeholder = Library._rich((options.Prefix or '') .. placeholder .. (options.Suffix or ''))
        local flag2 = current ~= nil and placeholder ~= current
        current = placeholder
        label2.Text = placeholder
        local result = statusColor(status.Tone)
        local duration = animated and 0.25 or 0
        local text = not flag and Library._color(status.Color) or Theme.Text
        if not flag and not (flag2 and animated and options.Flash ~= false) then
          tween(label2, { TextColor3 = text }, duration)
        end
        if frame2 then
          tween(frame2, { BackgroundColor3 = result }, duration)
          tween(stroke, { Color = result }, duration)
          tween(label2, { TextColor3 = result }, duration)
        end
        if frame3 then
          tween(frame3, { BackgroundColor3 = result }, duration)
          tween(frame4, { BackgroundColor3 = result }, 0)
        end
        if frame5 then
          tween(frame5, { BackgroundColor3 = result }, duration)
        end
        if flag2 and animated and not flag and options.Flash ~= false then
          tween(label2, { TextColor3 = Theme.Accent }, 0.08)
          task.delay(0.1, function()
            if label2.Parent then
              tween(label2, { TextColor3 = Library._color(status.Color) or Theme.Text }, 0.45)
            end
          end)
        end
      end
      label.RichText = true
      label2.RichText = true
      bindThemeCallback(frame, function()
        if current ~= nil then
          animate(false)
        end
      end)
      function status:Set(value, max)
        status.Value = value
        if max ~= nil then
          status.Max = max
        end
        animate(true)
      end
      function status:Get()
        return status.Value
      end
      function status:SetTone(tone)
        status.Tone = tone
        animate(true)
      end
      function status:SetColor(color)
        status.Color = color
        animate(true)
      end
      function status:SetName(name)
        status.Name = tostring(name)
        animate(false)
      end
      function status:Text()
        return label2.Text
      end
      function status._shownColor()
        if status.Color ~= nil then
          return Library._color(status.Color) or Theme.Text
        end
        if style == 'Badge' or style == 'Dot' or style == 'Bar' then
          return statusColor(status.Tone)
        end
        return Theme.Text
      end
      status._listeners = {}
      if type(options.Update) == 'function' then
        local amount = math.max(tonumber(options.UpdateRate) or 1, 0.05)
        local flag2 = true
        table.insert(status._listeners, function()
          flag2 = false
          Util.cancel(status, '_poll')
        end)
        status._poll = task.defer(function()
          while flag2 and card.Parent do
            if not window:_allow(self, true, options.Locked) then
              task.wait(1)
              continue
            end
            local ok, value, max = safeCallSync(options.Update)
            if not flag2 or not card.Parent then break end
            if ok then
              if value ~= nil then
                status.Value = value
              end
              if type(max) == 'number' then
                status.Max = max
              elseif type(max) == 'string' or typeof(max) == 'Color3' then
                status.Tone = max
              end
              animate(true)
            else
              warn('[Darksoul UI] status update error: ' .. tostring(value))
            end
            task.wait(amount)
          end
        end)
        function status:SetUpdateRate(value)
          amount = math.max(tonumber(value) or amount, 0.05)
        end
      end
      if options.Pin then
        table.insert(window._pinned, status)
        table.insert(status._listeners, function()
          local index = table.find(window._pinned, status)
          if index then
            table.remove(window._pinned, index)
          end
        end)
      end
      animate(false)
      return registerControl(self, options, status, card, 'Status')
    end
    -- Container:Statuses(options, arg): Several status rows.
    function Container:Statuses(options, arg)
      local data = {}
      for index, item in ipairs(options or {}) do
        local copy = type(item) == 'table' and table.clone(item) or { Name = tostring(item) }
        for key, item2 in pairs(arg or {}) do
          if copy[key] == nil then
            copy[key] = item2
          end
        end
        local status = self:Status(copy)
        data[copy.Name or copy.Title or index] = status
      end
      return data
    end
    -- Container:StatusList(options): Scrollable status list.
    function Container:StatusList(options)
      options = normalizeOptions(options, { Title = 'Name' })
      local compact = getMetrics(self).Compact
      local window = self.Window
      local amount = math.max(math.floor(tonumber(options.MaxRows) or 5), 1)
      local card = createCard(self, 'Frame', 0, options)
      card.AutomaticSize = Enum.AutomaticSize.Y
      if compact then
        addPadding(card, 14, 14, 6, 8)
      else
        addPadding(card, 14, 14, 11, 12)
      end
      create(
        'UIListLayout',
        { SortOrder = Enum.SortOrder.LayoutOrder, Padding = UDim.new(0, 4), Parent = card }
      )
      local label = createLabel({
        Size = UDim2.new(1, 0, 0, 16),
        Text = string.upper(tostring(options.Name or '')),
        TextSize = 11,
        TextColor3 = Theme.Muted,
        Visible = tostring(options.Name or '') ~= '',
        LayoutOrder = 1,
        Parent = card,
      })
      local scroll = create(
        'ScrollingFrame',
        {
          Size = UDim2.new(1, 0, 0, 0),
          BackgroundTransparency = 1,
          BorderSizePixel = 0,
          ScrollBarThickness = 2,
          ScrollBarImageColor3 = Theme.Accent,
          ScrollBarImageTransparency = 0.4,
          ScrollingDirection = Enum.ScrollingDirection.Y,
          AutomaticCanvasSize = Enum.AutomaticSize.Y,
          CanvasSize = UDim2.new(),
          ScrollingEnabled = false,
          LayoutOrder = 2,
          Parent = card,
        }
      )
      scroll:SetAttribute('NoDrag', true)
      local frame = create(
        'Frame',
        {
          Size = UDim2.new(1, 0, 0, 0),
          AutomaticSize = Enum.AutomaticSize.Y,
          BackgroundTransparency = 1,
          Parent = scroll,
        }
      )
      local padding = addPadding(frame, 0, 0, 0, 0)
      create(
        'UIListLayout',
        { SortOrder = Enum.SortOrder.LayoutOrder, Padding = UDim.new(0, 2), Parent = frame }
      )
      local label2 = createLabel({
        Size = UDim2.new(1, 0, 0, 24),
        AutomaticSize = Enum.AutomaticSize.Y,
        Text = tostring(options.EmptyText or 'Nothing yet'),
        TextSize = 13,
        LineHeight = 1.1,
        FontFace = Fonts.Regular,
        TextColor3 = Theme.Muted,
        TextWrapped = true,
        TextTruncate = Enum.TextTruncate.None,
        LayoutOrder = 0,
        Parent = frame,
      })
      local list, list2, current, list3 = {}, {}, nil, {}
      local statusList: DynamicState = { _listeners = {} }
      local function onSignal()
        if statusList._destroyed then
          return
        end
        local scale: number = window.Scale.Scale
        local count = #list2
        local counter: number = 0
        if count == 0 then
          counter = (label2.AbsoluteSize.Y :: number) / scale
        else
          local amount2 = math.min(count, amount)
          for i = 1, amount2 do
            counter = counter + ((list[i].Frame.AbsoluteSize.Y :: number) / scale)
          end
          counter = counter + ((amount2 - 1) * 2)
        end
        counter = math.ceil(counter)
        local flag = count > amount
        scroll.ScrollingEnabled = flag
        padding.PaddingRight = UDim.new(0, flag and 8 or 0)
        if scroll.Size.Y.Offset ~= counter then
          scroll.Size = UDim2.new(1, 0, 0, counter)
        end
        local maxScroll = math.max(scroll.AbsoluteCanvasSize.Y - scroll.AbsoluteWindowSize.Y, 0)
          / scale
        if scroll.CanvasPosition.Y > maxScroll then
          scroll.CanvasPosition = Vector2.new(0, maxScroll)
        end
      end
      local function fitRow(gui)
        if gui.Value.Visible then
          gui.Text.Size =
            UDim2.new(1, -(math.ceil(gui.Value.AbsoluteSize.X / window.Scale.Scale) + 12), 0, 24)
        else
          gui.Text.Size = UDim2.new(1, 0, 0, 24)
        end
      end
      local function createFrame(index)
        local frame2 = create(
          'Frame',
          {
            Size = UDim2.new(1, 0, 0, 0),
            AutomaticSize = Enum.AutomaticSize.Y,
            BackgroundTransparency = 1,
            LayoutOrder = index,
            Parent = frame,
          }
        )
        local state = {
          Frame = frame2,
          Text = createLabel({
            Size = UDim2.new(1, 0, 0, 24),
            AutomaticSize = Enum.AutomaticSize.Y,
            Text = '',
            TextSize = 13,
            LineHeight = 1.1,
            FontFace = Fonts.Regular,
            TextColor3 = Theme.Muted,
            TextWrapped = true,
            TextTruncate = Enum.TextTruncate.None,
            RichText = true,
            Parent = frame2,
          }),
          Value = createLabel({
            AnchorPoint = Vector2.new(1, 0),
            Position = UDim2.new(1, 0, 0, 0),
            Size = UDim2.new(0, 0, 0, 24),
            AutomaticSize = Enum.AutomaticSize.X,
            Text = '',
            TextSize = 12,
            FontFace = Fonts.Medium,
            TextColor3 = Theme.Text,
            RichText = true,
            TextXAlignment = Enum.TextXAlignment.Right,
            TextTruncate = Enum.TextTruncate.None,
            Visible = false,
            Parent = frame2,
          }),
        }
        state.Connections = {
          frame2:GetPropertyChangedSignal('AbsoluteSize'):Connect(onSignal),
          state.Value:GetPropertyChangedSignal('AbsoluteSize'):Connect(function()
            fitRow(state)
          end),
        }
        return state
      end
      local function normalizeEntry(gui)
        if type(gui) == 'table' then
          local text = gui.Text or gui.Name or gui[1]
          local tone = gui.Tone or gui.Color
          return {
            Text = tostring(text == nil and '' or text),
            Value = gui.Value ~= nil and tostring(gui.Value) or nil,
            Tone = (type(tone) == 'string' or typeof(tone) == 'Color3') and tone or nil,
          }
        end
        return { Text = tostring(gui) }
      end
      local function compute(gui)
        return gui.Text .. '\0' .. (gui.Value or '\1') .. '\0' .. tostring(gui.Tone or '')
      end
      local function animate(gui, gui2)
        local result = compute(gui2)
        if gui.Key == result then
          return
        end
        gui.Key = result
        gui.Text.Text = Library._rich(gui2.Text)
        local toneColor = gui2.Tone and Library._color(gui2.Tone) or nil
        if gui2.Value then
          gui.Value.Text = Library._rich(gui2.Value)
          gui.Value.Visible = true
          tween(gui.Value, { TextColor3 = toneColor or Theme.Text }, 0)
          tween(gui.Text, { TextColor3 = Theme.Muted }, 0)
        else
          gui.Value.Visible = false
          tween(gui.Text, { TextColor3 = toneColor or Theme.Muted }, 0)
        end
        fitRow(gui)
      end
      local function clear(row)
        for index, connection in ipairs(row.Connections) do
          connection:Disconnect()
        end
        Util.dispose(row.Frame)
      end
      function statusList:Set(value)
        if type(value) ~= 'table' or statusList._destroyed then
          return
        end
        local data, list4 = {}, {}
        list3 = {}
        for index, entry in ipairs(value) do
          list3[index] = type(entry) == 'table' and table.clone(entry) or entry
          local result = normalizeEntry(entry)
          data[index] = result
          list4[index] = compute(result)
        end
        local text = table.concat(list4, '\2') .. '#' .. #data
        if text == current then
          return
        end
        current = text
        list2 = data
        for index, item in ipairs(list2) do
          local entry = list[index]
          if not entry then
            entry = createFrame(index)
            list[index] = entry
          end
          animate(entry, item)
        end
        for i = #list, #list2 + 1, -1 do
          clear(list[i])
          list[i] = nil
        end
        label2.Visible = #list2 == 0
        onSignal()
      end
      function statusList:Get()
        local data = {}
        for index, item in ipairs(list3) do
          data[index] = type(item) == 'table' and table.clone(item) or item
        end
        return data
      end
      function statusList:Clear()
        statusList:Set({})
      end
      function statusList:SetName(value)
        value = tostring(value or '')
        label.Text = string.upper(value)
        label.Visible = value ~= ''
        statusList._searchName = value
        statusList._searchKey = string.lower(value)
      end
      local amount2 = math.max(tonumber(options.UpdateRate) or 1, 0.05)
      function statusList:SetUpdateRate(value)
        amount2 = math.max(tonumber(value) or amount2, 0.05)
      end
      bindThemeCallback(frame, function()
        for index, item in ipairs(list) do
          if list2[index] then
            item.Key = nil
            animate(item, list2[index])
          end
        end
      end)
      local connection = label2:GetPropertyChangedSignal('AbsoluteSize'):Connect(onSignal)
      table.insert(statusList._listeners, function()
        statusList._destroyed = true
        connection:Disconnect()
        for index, item in ipairs(list) do
          for index2, connection2 in ipairs(item.Connections) do
            connection2:Disconnect()
          end
        end
      end)
      local function isActive()
        if
          window._destroyed
          or not window.Open
          or window.Minimized
          or not statusList._userVisible
        then
          return false
        end
        local instance = self
        if instance._groupbox then
          if instance._userVisible == false then
            return false
          end
          instance = instance.Parent
        end
        if instance._isSubTab then
          if instance.Parent.CurrentSubTab ~= instance then
            return false
          end
          instance = instance.Parent
        end
        return window.CurrentTab == instance
      end
      if type(options.Update) == 'function' then
        local flag = true
        table.insert(statusList._listeners, function()
          flag = false
          Util.cancel(statusList, '_poll')
        end)
        statusList._poll = task.defer(function()
          local flag2 = true
          while flag and card.Parent do
            if (flag2 or isActive()) and window:_allow(self, true, options.Locked) then
              flag2 = false
              local ok, result = safeCallSync(options.Update)
              if not flag or not card.Parent then break end
              if ok then
                if result ~= nil then
                  statusList:Set(result)
                end
              else
                warn('[Darksoul UI] status list update error: ' .. tostring(result))
              end
            end
            task.wait(amount2)
          end
        end)
      end
      statusList:Set(options.Rows or {})
      return registerControl(self, options, statusList, card, 'StatusList')
    end
    Container.CreateStatus = Container.Status
    Container.AddStatus = Container.Status
    Container.CreateStatuses = Container.Statuses
    Container.CreateStatusList = Container.StatusList
    Container.AddStatusList = Container.StatusList
  end
  -- Container:_mediaCard(options, arg): (internal) Media card.
  function Container:_mediaCard(options, arg)
    options = normalizeOptions(options, { Title = 'Name', Description = 'Desc' })
    local metrics = getMetrics(self)
    local compact = metrics.Compact
    local amount = math.clamp(tonumber(options.Height) or arg, 40, 600)
    local padding = compact and 14 or 8
    local flag = type(options.Name) == 'string' and options.Name ~= ''
    local topGap = compact and 4 or 10
    local top = flag and (topGap + (options.Desc and 38 or 22)) or (compact and 4 or padding)
    local totalHeight = top + amount + (compact and 6 or padding)
    local card, cardStroke = createCard(self, 'Frame', totalHeight, options)
    bindHoverStroke(card, cardStroke)
    local label, label2
    if flag then
      label = createLabel({
        Position = UDim2.fromOffset(14, topGap),
        Size = UDim2.new(1, -28, 0, metrics.TitleHeight),
        Text = options.Name,
        TextSize = metrics.TextSize,
        Parent = card,
      })
      if options.Desc then
        label2 = createLabel({
          Position = UDim2.fromOffset(14, topGap + metrics.TitleHeight + 1),
          Size = UDim2.new(1, -28, 0, metrics.DescLine),
          Text = options.Desc,
          TextSize = metrics.DescSize,
          FontFace = Fonts.Regular,
          TextColor3 = Theme.Muted,
          Parent = card,
        })
      end
    end
    local frame = create(
      'Frame',
      {
        Position = UDim2.fromOffset(padding, top),
        Size = UDim2.new(1, -padding * 2, 0, amount),
        BackgroundColor3 = Theme.Surface3,
        BackgroundTransparency = 0.5,
        BorderSizePixel = 0,
        ClipsDescendants = true,
        Parent = card,
      }
    )
    addCorner(frame, UDim.new(0, 6))
    addStroke(frame, Theme.Stroke)
    local image = create(
      'ImageLabel',
      {
        AnchorPoint = Vector2.new(0.5, 0.5),
        Position = UDim2.fromScale(0.5, 0.5),
        Size = UDim2.fromOffset(22, 22),
        BackgroundTransparency = 1,
        ImageColor3 = Theme.Muted,
        ImageTransparency = 0.3,
        ScaleType = Enum.ScaleType.Fit,
        Parent = frame,
      }
    )
    local frame2 = create(
      'Frame',
      {
        AnchorPoint = Vector2.new(0, 1),
        Position = UDim2.fromScale(0, 1),
        Size = UDim2.new(1, 0, 0, 30),
        BackgroundColor3 = Color3.new(0, 0, 0),
        BackgroundTransparency = 0.35,
        BorderSizePixel = 0,
        Visible = false,
        ZIndex = 3,
        Parent = frame,
      }
    )
    create(
      'UIGradient',
      { Rotation = 90, Transparency = NumberSequence.new(1, 0), Parent = frame2 }
    )
    local label3 = createLabel({
      Position = UDim2.fromOffset(10, 8),
      Size = UDim2.new(1, -20, 1, -10),
      TextSize = 12,
      TextColor3 = Color3.new(1, 1, 1),
      ZIndex = 4,
      Parent = frame2,
    })
    local function updateText(value)
      value = value ~= nil and tostring(value) or ''
      label3.Text = value
      frame2.Visible = value ~= ''
    end
    updateText(options.Caption)
    return options,
      {
        Frame = card,
        Stroke = cardStroke,
        Media = frame,
        Placeholder = image,
        Title = label,
        Desc = label2,
        SetCaption = updateText,
      }
  end
  -- Container:Image(options): Image card.
  function Container:Image(options)
    local parts
    options, parts = self:_mediaCard(options, 160)
    local window = self.Window
    local media = parts.Media
    setIcon(parts.Placeholder, 'image')
    local function compute(value, fallback)
      local ok, result = pcall(function()
        return Enum.ScaleType[tostring(value)]
      end)
      return ok and result or fallback
    end
    local image = create(
      'ImageLabel',
      {
        Size = UDim2.fromScale(1, 1),
        BackgroundTransparency = 1,
        ImageTransparency = 1,
        ScaleType = compute(options.ScaleType or 'Crop', Enum.ScaleType.Crop),
        ZIndex = 2,
        Parent = media,
      }
    )
    addCorner(image, UDim.new(0, 6))
    if options.Color then
      image.ImageColor3 = options.Color
    end
    local image2 = { Value = nil, _destroyed = false }
    local counter = 0
    function image2:SetImage(value: string | number | nil)
      counter = counter + (1)
      local counter2 = counter
      image2.Value = value
      if value == nil or value == '' or value == 'None' then
        tween(image, { ImageTransparency = 1 }, 0.2)
        tween(parts.Placeholder, { ImageTransparency = 0.3 }, 0.2)
        return true
      end
      local text, current
      if type(value) == 'number' then
        text = 'rbxassetid://' .. math.floor(value)
      elseif type(value) == 'string' and ({ avatar = true, headshot = true })[value:lower()] then
        text = 'rbxthumb://type=AvatarHeadShot&id=' .. LocalPlayer.UserId .. '&w=420&h=420'
      else
        local ok, result, current2 = pcall(window._resolveBackground, window, tostring(value))
        if ok then
          text, current = result, current2
        else
          current = tostring(result)
        end
      end
      if window._destroyed or image2._destroyed or counter ~= counter2 then
        return false, 'replaced by a newer image'
      end
      if not text then
        warn('[Darksoul UI] image: ' .. tostring(current))
        return false, current
      end
      image.ImageTransparency = 1
      image.Image = text
      task.spawn(function()
        local counter3 = 0
        while not image2._destroyed and not window._destroyed and not image.IsLoaded and counter3 < 4 and counter == counter2 and image.Parent do
          counter3 = counter3 + (task.wait(0.05))
        end
        if counter == counter2 and image.Parent then
          tween(image, { ImageTransparency = 0 }, 0.35)
          tween(parts.Placeholder, { ImageTransparency = 1 }, 0.2)
        end
      end)
      return true
    end
    image2.Set = image2.SetImage
    function image2:Get()
      return image2.Value
    end
    function image2:SetCaption(value)
      parts.SetCaption(value)
    end
    function image2:SetScaleType(value)
      image.ScaleType = compute(value, image.ScaleType)
    end
    function image2:SetColor(value)
      image.ImageColor3 = typeof(value) == 'Color3' and value or Color3.new(1, 1, 1)
    end
    function image2:SetTitle(value)
      if parts.Title then
        parts.Title.Text = tostring(value)
      end
    end
    if options.Image ~= nil then
      task.spawn(image2.SetImage, image2, options.Image)
    end
    return registerControl(self, options, image2, parts.Frame, 'Image')
  end
  -- Container:Viewport(options): 3D ViewportFrame card.
  function Container:Viewport(options)
    local parts
    options, parts = self:_mediaCard(options, 180)
    local window = self.Window
    local media = parts.Media
    setIcon(parts.Placeholder, 'box')
    local viewport = create(
      'ViewportFrame',
      {
        Size = UDim2.fromScale(1, 1),
        BackgroundTransparency = 1,
        ImageTransparency = 1,
        Ambient = options.Ambient or Color3.fromRGB(165, 160, 175),
        LightColor = options.LightColor or Color3.fromRGB(255, 250, 245),
        LightDirection = Vector3.new(-0.6, -1, -0.8),
        ZIndex = 2,
        Parent = media,
      }
    )
    local camera = Instance.new('Camera')
    camera.FieldOfView = math.clamp(tonumber(options.FieldOfView) or 35, 10, 90)
    camera.Parent = viewport
    viewport.CurrentCamera = camera
    local worldModel = Instance.new('WorldModel')
    worldModel.Parent = viewport
    local viewport2: DynamicState =
      { Model = nil, Spin = options.Spin ~= false, SpinSpeed = tonumber(options.SpinSpeed) or 25 }
    local amount = math.rad(tonumber(options.Angle) or 0)
    local amount2 = math.rad(tonumber(options.Pitch) or 10)
    local number = tonumber(options.Distance) or 1
    local model, distance, cFrame = nil, 10, CFrame.new()
    local modelSource = nil
    local counter = 0
    local flag, yaw, pitch = false, 0, 0
    local function updateCamera()
      if not model then
        return
      end
      local offset = cFrame:VectorToWorldSpace(
        Vector3.new(
          math.sin(amount) * math.cos(amount2),
          math.sin(amount2),
          -math.cos(amount) * math.cos(amount2)
        )
      )
      camera.CFrame = CFrame.lookAt(model + offset * distance, model)
    end
    local function fitModel(gui)
      local instance, size
      if gui:IsA('Model') then
        instance, size = gui:GetBoundingBox()
        cFrame = gui:GetPivot().Rotation
      elseif gui:IsA('BasePart') then
        instance, size = gui.CFrame, gui.Size
        cFrame = gui.CFrame.Rotation
      else
        return false
      end
      model = instance.Position
      local amount3 = math.max(size.Magnitude / 2, 0.5)
      distance = amount3 / math.tan(math.rad(camera.FieldOfView / 2)) * number
      updateCamera()
      return true
    end
    local function clear(fn)
      local source = fn
      if options.Clone ~= false then
        local archivable = fn.Archivable
        pcall(function()
          fn.Archivable = true
        end)
        local ok, result = pcall(fn.Clone, fn)
        pcall(function()
          fn.Archivable = archivable
        end)
        source = ok and result or nil
      end
      if not source then
        return nil
      end
      local function clear2(instance)
        if
          instance:IsA('LuaSourceContainer')
          or instance:IsA('Sound')
          or instance:IsA('ForceField')
        then
          instance:Destroy()
        elseif instance:IsA('BasePart') then
          instance.Anchored = true
          instance.CanCollide = false
        end
      end
      for index, child in ipairs(source:GetDescendants()) do
        pcall(clear2, child)
      end
      if source:IsA('BasePart') then
        source.Anchored = true
      end
      local humanoid = source:FindFirstChildOfClass('Humanoid')
      if humanoid then
        humanoid.DisplayDistanceType = Enum.HumanoidDisplayDistanceType.None
      end
      return source
    end
    local function resolveModel(source)
      if type(source) == 'function' then
        local ok, result = pcall(source)
        source = ok and result or nil
      end
      if
        type(source) == 'string' and ({ avatar = true, player = true, character = true })[source:lower()]
      then
        source = LocalPlayer
      end
      if typeof(source) == 'Instance' and source:IsA('Player') then
        local character = source.Character
        if not character then
          local deadline = os.clock() + 10
          while not source.Character and not viewport2._destroyed and os.clock() < deadline do
            task.wait(0.1)
          end
          character = source.Character
        end
        source = character
      end
      return typeof(source) == 'Instance' and source or nil
    end
    function viewport2:SetModel(model2)
      counter = counter + (1)
      local counter2 = counter
      modelSource = model2
      if viewport2.Model then
        viewport2.Model:Destroy()
        viewport2.Model = nil
      end
      model = nil
      if window._viewports[viewport2] then window._viewports[viewport2]() end
      if model2 == nil then
        tween(viewport, { ImageTransparency = 1 }, 0.2)
        tween(parts.Placeholder, { ImageTransparency = 0.3 }, 0.2)
        return true
      end
      local result = resolveModel(model2)
      if viewport2._destroyed or counter ~= counter2 then
        return false, 'replaced by a newer model'
      end
      if not result then
        return false, 'no model to show'
      end
      local result2 = clear(result)
      if not result2 then
        return false, 'could not copy the model'
      end
      result2.Parent = worldModel
      viewport2.Model = result2
      if not fitModel(result2) then
        result2:Destroy()
        viewport2.Model = nil
        return false, 'not a Model or a part'
      end
      viewport.ImageTransparency = 1
      tween(viewport, { ImageTransparency = 0 }, 0.35)
      tween(parts.Placeholder, { ImageTransparency = 1 }, 0.2)
      if window._viewports[viewport2] then window._viewports[viewport2]() end
      return true
    end
    viewport2.Set = viewport2.SetModel
    function viewport2:Get()
      return viewport2.Model
    end
    function viewport2:Refresh()
      return viewport2:SetModel(modelSource)
    end
    function viewport2:SetSpin(value)
      viewport2.Spin = value ~= false
      if window._viewports[viewport2] then window._viewports[viewport2]() end
    end
    function viewport2:SetSpinSpeed(value)
      viewport2.SpinSpeed = tonumber(value) or viewport2.SpinSpeed
      if window._viewports[viewport2] then window._viewports[viewport2]() end
    end
    function viewport2:SetAngle(value)
      amount = math.rad(tonumber(value) or 0)
      updateCamera()
    end
    function viewport2:SetCaption(value)
      parts.SetCaption(value)
    end
    function viewport2:SetTitle(value)
      if parts.Title then
        parts.Title.Text = tostring(value)
      end
    end
    media.InputBegan:Connect(function(input)
      if isPressInput(input) and viewport2.Model then
        flag = true
        yaw = getMousePosition().X
      end
    end)
    window:_listen('Changed', function(input)
      if flag and isMoveInput(input) then
        local x = getMousePosition().X
        amount = amount - ((x - yaw) * 0.012)
        yaw = x
        updateCamera()
      end
    end, viewport2)
    window:_listen('Ended', function(input)
      if flag and isPressInput(input) then
        flag = false
        pitch = os.clock() + 1.5
      end
    end, viewport2)
    local stopSpin
    local function spin(dt)
      if not flag and os.clock() >= pitch then
        amount += math.rad(viewport2.SpinSpeed) * dt
        updateCamera()
      end
    end
    local function updateSpin()
      local active = model and viewport2.Spin and viewport2.SpinSpeed ~= 0 and window._introStarted
        and window.Open and not window.Minimized and window:_allow(viewport2, true)
        and parts.Frame.Visible and not viewport2._destroyed
      local node = self
      if node._groupbox then
        active = active and node._userVisible ~= false and not node:IsCollapsed()
        if node._popped then node = nil else node = node.Parent end
      end
      if node and node._isSubTab then
        active = active and node.Parent.CurrentSubTab == node
        node = node.Parent
      end
      active = active and (not node or window.CurrentTab == node)
      if active and not stopSpin then stopSpin = window:_listen('Render', spin)
      elseif not active and stopSpin then
        stopSpin()
        stopSpin = nil
      end
    end
    window._viewports[viewport2] = updateSpin
    parts.Frame:GetPropertyChangedSignal('Visible'):Connect(updateSpin)
    table.insert(viewport2._listeners, function()
      window._viewports[viewport2] = nil
      if stopSpin then
        stopSpin()
        stopSpin = nil
      end
    end)
    if options.Model ~= nil and window:_allow(self, true, options.Locked) then
      task.spawn(viewport2.SetModel, viewport2, options.Model)
    end
    return registerControl(self, options, viewport2, parts.Frame, 'Viewport')
  end
  -- Container:Table(options): Sortable data table.
  function Container:Table(options)
    options = normalizeOptions(
      options,
      { Title = 'Name', Description = 'Desc', Data = 'Rows', OnRowClick = 'Callback' }
    )
    local window = self.Window
    local metrics = getMetrics(self)
    local compact = metrics.Compact
    local number = tonumber(options.RowHeight) or (isTouchDevice and 32 or 26)
    local amount = math.max(math.floor(tonumber(options.MaxRows) or 8), 1)
    local rowHeight = isTouchDevice and 28 or 24
    local fontSize = compact and 12 or 13
    local inset = compact and 14 or 8
    local flag = type(options.Name) == 'string' and options.Name ~= ''
    local topGap = compact and 4 or 10
    local flag2 = options.Search ~= false
    local searchHeight = isTouchDevice and 30 or 26
    local top = flag and (topGap + (options.Desc and 38 or 22)) or (compact and 4 or inset)
    local headerBottom = top + (flag2 and searchHeight + 6 or 0)
    local bottomGap = compact and 6 or inset
    local card, cardStroke =
      createCard(self, 'Frame', headerBottom + rowHeight + number + bottomGap, options)
    bindHoverStroke(card, cardStroke)
    local label
    if flag then
      label = createLabel({
        Position = UDim2.fromOffset(14, topGap),
        Size = UDim2.new(1, -28, 0, metrics.TitleHeight),
        Text = options.Name,
        TextSize = metrics.TextSize,
        Parent = card,
      })
      if options.Desc then
        createLabel({
          Position = UDim2.fromOffset(14, topGap + metrics.TitleHeight + 1),
          Size = UDim2.new(1, -28, 0, metrics.DescLine),
          Text = options.Desc,
          TextSize = metrics.DescSize,
          FontFace = Fonts.Regular,
          TextColor3 = Theme.Muted,
          Parent = card,
        })
      end
    end
    local text = ''
    local textBox, label2
    if flag2 then
      local frame = create(
        'Frame',
        {
          Position = UDim2.fromOffset(inset, top),
          Size = UDim2.new(1, -inset * 2, 0, searchHeight),
          BackgroundColor3 = Theme.Surface,
          BorderSizePixel = 0,
          Parent = card,
        }
      )
      frame:SetAttribute('NoDrag', true)
      addCorner(frame, UDim.new(0, 6))
      local stroke = addStroke(frame)
      local iconHolder, icon = createIcon(frame, 'search', Theme.Muted, UDim2.new(0, 9, 0.5, 0))
      iconHolder.Size = UDim2.fromOffset(13, 13)
      label2 = createLabel({
        AnchorPoint = Vector2.new(1, 0),
        Position = UDim2.new(1, -9, 0, 0),
        Size = UDim2.new(0, 0, 1, 0),
        AutomaticSize = Enum.AutomaticSize.X,
        Text = '',
        TextSize = 11,
        FontFace = Fonts.Regular,
        TextColor3 = Theme.Muted,
        TextTruncate = Enum.TextTruncate.None,
        Visible = false,
        Parent = frame,
      })
      textBox = create(
        'TextBox',
        {
          Position = UDim2.fromOffset(29, 0),
          Size = UDim2.new(1, -90, 1, 0),
          BackgroundTransparency = 1,
          Text = '',
          PlaceholderText = options.SearchPlaceholder or 'Search',
          PlaceholderColor3 = Theme.Muted,
          TextColor3 = Theme.Text,
          TextSize = 12,
          FontFace = Fonts.Regular,
          TextXAlignment = Enum.TextXAlignment.Left,
          TextTruncate = Enum.TextTruncate.AtEnd,
          ClearTextOnFocus = false,
          Parent = frame,
        }
      )
      textBox.Focused:Connect(function()
        tween(stroke, { Color = Theme.StrokeHover }, 0.15)
        tween(icon, { ImageColor3 = Theme.Accent }, 0.15)
      end)
      textBox.FocusLost:Connect(function()
        tween(stroke, { Color = Theme.Stroke }, 0.2)
        tween(icon, { ImageColor3 = Theme.Muted }, 0.2)
      end)
    end
    local frame = create(
      'Frame',
      {
        Position = UDim2.fromOffset(inset, headerBottom),
        Size = UDim2.new(1, -inset * 2, 0, rowHeight + number),
        BackgroundColor3 = Theme.Surface,
        BackgroundTransparency = 0.2,
        BorderSizePixel = 0,
        ClipsDescendants = true,
        Parent = card,
      }
    )
    addCorner(frame, UDim.new(0, 6))
    addStroke(frame, Theme.Stroke)
    local frame2 = create(
      'Frame',
      {
        Size = UDim2.new(1, 0, 0, rowHeight),
        BackgroundColor3 = Theme.Surface3,
        BackgroundTransparency = 0.45,
        BorderSizePixel = 0,
        Parent = frame,
      }
    )
    create(
      'Frame',
      {
        AnchorPoint = Vector2.new(0, 1),
        Position = UDim2.fromScale(0, 1),
        Size = UDim2.new(1, 0, 0, 1),
        BackgroundColor3 = Theme.Stroke,
        BorderSizePixel = 0,
        Parent = frame2,
      }
    )
    local scroll = create(
      'ScrollingFrame',
      {
        Position = UDim2.fromOffset(0, rowHeight),
        Size = UDim2.new(1, 0, 1, -rowHeight),
        BackgroundTransparency = 1,
        BorderSizePixel = 0,
        ScrollBarThickness = 2,
        ScrollBarImageColor3 = Theme.Accent,
        ScrollBarImageTransparency = 0.4,
        ScrollingDirection = Enum.ScrollingDirection.Y,
        AutomaticCanvasSize = Enum.AutomaticSize.Y,
        CanvasSize = UDim2.new(),
        Parent = frame,
      }
    )
    create('UIListLayout', { SortOrder = Enum.SortOrder.LayoutOrder, Parent = scroll })
    local label3 = createLabel({
      Position = UDim2.fromOffset(0, rowHeight),
      Size = UDim2.new(1, 0, 0, number),
      Text = options.EmptyText or 'Nothing here yet',
      TextSize = 12,
      FontFace = Fonts.Regular,
      TextColor3 = Theme.Muted,
      TextXAlignment = Enum.TextXAlignment.Center,
      Parent = frame,
    })
    local table2 = { Rows = {} }
    local current = nil
    local list, list2 = {}, {}
    local list3 = {}
    local sortColumn, flag3 = nil, false
    local lastHeight = nil
    local list4 =
      { Color3.fromRGB(245, 200, 90), Color3.fromRGB(200, 206, 218), Color3.fromRGB(214, 146, 96) }
    local function compute(column)
      local text2 = type(column.Align) == 'string' and column.Align:lower() or nil
      if text2 == 'right' then
        return Enum.TextXAlignment.Right
      elseif text2 == 'center' or text2 == 'centre' then
        return Enum.TextXAlignment.Center
      end
      return Enum.TextXAlignment.Left
    end
    local function refresh()
      local counter, counter2, counter3 = 0, 0, 0
      for index, item in ipairs(list) do
        local number2 = tonumber(item.Width)
        if number2 and number2 > 1 then
          counter = counter + (number2)
        elseif number2 and number2 > 0 then
          counter2 = counter2 + (number2)
        else
          counter3 = counter3 + (1)
        end
      end
      local amount2 = math.max(1 - counter2, 0)
      for index, item in ipairs(list) do
        local number2 = tonumber(item.Width)
        local weight
        if number2 and number2 > 1 then
          item.UDim = UDim.new(0, number2)
        else
          weight = (number2 and number2 > 0) and number2 or (
              counter3 > 0 and amount2 / counter3 or 0
            )
          item.UDim = UDim.new(weight, -counter * weight)
        end
      end
    end
    local function compute2(row, column)
      if column.Rank then
        return nil
      end
      if row[1] ~= nil or column.Key == nil then
        return row[column.Index]
      end
      return row[column.Key]
    end
    local function formatCell(fn: any, column, fn2)
      if type(column.Format) == 'function' then
        local ok, result = pcall(column.Format, fn, fn2)
        if ok and result ~= nil then
          return tostring(result)
        end
      end
      if type(fn) == 'number' then
        local flag4 = fn == math.floor(fn)
        local text2 = flag4 and string.format('%d', fn) or string.format('%.2f', fn)
        local capture, capture2, capture3 = text2:match('^(%-?)(%d+)(.*)$')
        if capture2 then
          capture2 = capture2:reverse():gsub('(%d%d%d)', '%1,'):reverse():gsub('^,', '')
          return capture .. capture2 .. capture3
        end
        return text2
      end
      if fn == nil then
        return ''
      end
      return tostring(fn)
    end
    local function animate()
      for index, item in ipairs(list2) do
        local column = item.Column
        local flag4 = sortColumn ~= nil and sortColumn == column
        tween(item.Label, { TextColor3 = flag4 and Theme.Text or Theme.Muted }, 0.15)
        item.Arrow.Visible = flag4
        if flag4 then
          tween(item.Arrow, { Rotation = flag3 and 0 or 180 }, 0.2, Enum.EasingStyle.Quint)
        end
      end
    end
    local function refresh2()
      local list5 = {}
      for index, row in ipairs(table2.Rows) do
        list5[index] = { Row = row, Index = index }
      end
      if sortColumn then
        local column = sortColumn
        table.sort(list5, function(left, right)
          local result, result2 = compute2(left.Row, column), compute2(right.Row, column)
          local number2, number3 = tonumber(result), tonumber(result2)
          if number2 and number3 then
            if number2 ~= number3 then
              if flag3 then
                return number2 > number3
              end
              return number2 < number3
            end
          elseif result ~= nil and result2 ~= nil then
            local text2, text3 = string.lower(tostring(result)), string.lower(tostring(result2))
            if text2 ~= text3 then
              if flag3 then
                return text2 > text3
              end
              return text2 < text3
            end
          elseif result ~= result2 then
            return result ~= nil
          end
          return left.Index < right.Index
        end)
      end
      for index, item in ipairs(list5) do
        item.Rank = index
      end
      if text == '' then
        return list5
      end
      local list6 = {}
      for index, item in ipairs(list5) do
        for index2, item2 in ipairs(list) do
          if not item2.Rank then
            local result = formatCell(compute2(item.Row, item2), item2, item.Row)
            result = string.lower((string.gsub(result, '<[^>]->', '')))
            if string.find(result, text, 1, true) then
              table.insert(list6, item)
              break
            end
          end
        end
      end
      return list6
    end
    local function createTextButton()
      local button = create(
        'TextButton',
        {
          Size = UDim2.new(1, 0, 0, number),
          BackgroundColor3 = Theme.Surface3,
          BackgroundTransparency = 1,
          BorderSizePixel = 0,
          AutoButtonColor = false,
          Text = '',
          Parent = scroll,
        }
      )
      local frame3 = create(
        'Frame',
        {
          Position = UDim2.new(0, 3, 0.5, 0),
          AnchorPoint = Vector2.new(0, 0.5),
          Size = UDim2.new(0, 2, 1, -10),
          BackgroundColor3 = Theme.Accent,
          BackgroundTransparency = 1,
          BorderSizePixel = 0,
          Parent = button,
        }
      )
      addCorner(frame3, UDim.new(1, 0))
      local frame4 = create(
        'Frame',
        { Size = UDim2.fromScale(1, 1), BackgroundTransparency = 1, Parent = button }
      )
      addPadding(frame4, 10, 10)
      create(
        'UIListLayout',
        {
          FillDirection = Enum.FillDirection.Horizontal,
          VerticalAlignment = Enum.VerticalAlignment.Center,
          SortOrder = Enum.SortOrder.LayoutOrder,
          Parent = frame4,
        }
      )
      local state: DynamicState = { Frame = button, Marker = frame3, Cells = {}, Hover = false }
      for index, item in ipairs(list) do
        local frame5 = create(
          'Frame',
          {
            Size = UDim2.new(item.UDim.Scale, item.UDim.Offset, 1, 0),
            BackgroundTransparency = 1,
            LayoutOrder = index,
            Parent = frame4,
          }
        )
        local label4 = createLabel({
          Size = UDim2.new(1, -6, 1, 0),
          TextSize = fontSize,
          FontFace = item.Rank and Fonts.Bold or Fonts.Regular,
          TextColor3 = Theme.Text,
          TextXAlignment = compute(item),
          RichText = not item.Rank,
          Parent = frame5,
        })
        local frame6
        if item.Rank then
          label4.Size = UDim2.fromScale(1, 1)
          label4.TextXAlignment = Enum.TextXAlignment.Center
          frame6 = create(
            'Frame',
            {
              AnchorPoint = Vector2.new(0.5, 0.5),
              Position = UDim2.fromScale(0.5, 0.5),
              Size = UDim2.fromOffset(number - 8, number - 8),
              BackgroundTransparency = 1,
              BorderSizePixel = 0,
              ZIndex = 0,
              Parent = frame5,
            }
          )
          addCorner(frame6, UDim.new(1, 0))
        end
        state.Cells[index] = { Label = label4, Badge = frame6 }
      end
      local isTap = createTapGuard(button, function()
        return scroll
      end)
      button.MouseEnter:Connect(function()
        state.Hover = true
        tween(button, { BackgroundTransparency = 0.35 }, 0.1)
      end)
      button.MouseLeave:Connect(function()
        state.Hover = false
        tween(
          button,
          {
            BackgroundColor3 = state.Highlighted and Theme.Accent or Theme.Surface3,
            BackgroundTransparency = state.Rest or 1,
          },
          0.2
        )
      end)
      button.MouseButton1Click:Connect(function()
        if state.Data and isTap() then
          safeCall(options.Callback, state.Data, state.Index)
        end
      end)
      return state
    end
    local function animate2(instant)
      local count = current or #table2.Rows
      local amount2 = math.clamp(count, 1, amount)
      local bodyHeight = rowHeight + amount2 * number
      local totalHeight = headerBottom + bodyHeight + bottomGap
      if lastHeight == totalHeight then
        return
      end
      local duration = (instant or lastHeight == nil) and 0 or 0.25
      lastHeight = totalHeight
      tween(
        frame,
        { Size = UDim2.new(1, -inset * 2, 0, bodyHeight) },
        duration,
        Enum.EasingStyle.Quint
      )
      tween(card, { Size = UDim2.new(1, 0, 0, totalHeight) }, duration, Enum.EasingStyle.Quint)
    end
    local function updateText()
      local result = refresh2()
      for index, resultItem in ipairs(result) do
        local entry = list3[index]
        if not entry then
          entry = createTextButton()
          list3[index] = entry
        end
        local row = resultItem.Row
        entry.Data = row
        entry.Index = resultItem.Index
        entry.Frame.LayoutOrder = index
        entry.Frame.Visible = true
        local flag4 = row.Highlight == true
        if not flag4 and type(options.Highlight) == 'function' then
          local ok, result2 = pcall(options.Highlight, row, resultItem.Index)
          flag4 = ok and result2 == true
        end
        entry.Highlighted = flag4
        entry.Rest = flag4 and 0.86 or (index % 2 == 0 and 0.78 or 1)
        if not entry.Hover then
          entry.Frame.BackgroundColor3 = flag4 and Theme.Accent or Theme.Surface3
          entry.Frame.BackgroundTransparency = entry.Rest
          trackThemedProps(entry.Frame, { BackgroundColor3 = entry.Frame.BackgroundColor3 })
        end
        entry.Marker.BackgroundTransparency = flag4 and 0 or 1
        for index2, item in ipairs(list) do
          local entry2 = entry.Cells[index2]
          if item.Rank then
            local entry3 = list4[resultItem.Rank]
            entry2.Label.Text = tostring(resultItem.Rank)
            entry2.Label.TextColor3 = entry3 and Color3.fromRGB(28, 22, 18) or Theme.Muted
            trackThemedProps(entry2.Label, { TextColor3 = entry2.Label.TextColor3 })
            entry2.Badge.BackgroundColor3 = entry3 or Theme.Surface3
            entry2.Badge.BackgroundTransparency = entry3 and 0.05 or 1
          else
            local result2 = compute2(row, item)
            entry2.Label.Text = Library._rich(formatCell(result2, item, row))
            local color = item.Color
            if type(color) == 'function' then
              local ok, result3 = pcall(color, result2, row)
              color = ok and result3 or nil
            end
            if type(row.Colors) == 'table' then
              local entry3 = row.Colors[item.Key or item.Index]
              if entry3 == nil then
                entry3 = row.Colors[item.Index]
              end
              if entry3 ~= nil then
                color = entry3
              end
            end
            local accent = Library._color(color) or (flag4 and Theme.Accent or Theme.Text)
            entry2.Label.TextColor3 = accent
            trackThemedProps(entry2.Label, { TextColor3 = accent })
          end
        end
      end
      for i = #result + 1, #list3 do
        list3[i].Frame.Visible = false
        list3[i].Data = nil
      end
      current = #result
      label3.Visible = #result == 0
      label3.Text = (#result == 0 and text ~= '' and #table2.Rows > 0)
          and (options.NoMatchText or 'No rows match')
        or (options.EmptyText or 'Nothing here yet')
      if label2 then
        label2.Visible = text ~= ''
        label2.Text = #result .. ' / ' .. #table2.Rows
      end
      animate2()
    end
    local function createFrame()
      for index, item in ipairs(list2) do
        Util.dispose(item.Frame)
      end
      table.clear(list2)
      for index, item in ipairs(list3) do
        Util.dispose(item.Frame)
      end
      table.clear(list3)
      local cells = frame2:FindFirstChild('Cells')
        or create(
          'Frame',
          { Name = 'Cells', Size = UDim2.fromScale(1, 1), BackgroundTransparency = 1, Parent = frame2 }
        )
      if not cells:FindFirstChildOfClass('UIListLayout') then
        addPadding(cells, 10, 10)
        create(
          'UIListLayout',
          {
            FillDirection = Enum.FillDirection.Horizontal,
            VerticalAlignment = Enum.VerticalAlignment.Center,
            SortOrder = Enum.SortOrder.LayoutOrder,
            Parent = cells,
          }
        )
      end
      for index, item in ipairs(list) do
        local button = create(
          'TextButton',
          {
            Size = UDim2.new(item.UDim.Scale, item.UDim.Offset, 1, 0),
            BackgroundTransparency = 1,
            AutoButtonColor = false,
            Text = '',
            LayoutOrder = index,
            Parent = cells,
          }
        )
        local center = item.Rank and Enum.TextXAlignment.Center or compute(item)
        local flag4 = center == Enum.TextXAlignment.Right
        local label4 = createLabel({
          Size = UDim2.new(1, center == Enum.TextXAlignment.Center and 0 or -16, 1, 0),
          Position = UDim2.fromOffset(flag4 and 16 or 0, 0),
          Text = string.upper(item.Name),
          TextSize = 11,
          FontFace = Fonts.Bold,
          TextColor3 = Theme.Muted,
          TextXAlignment = center,
          Parent = button,
        })
        local image = create(
          'ImageLabel',
          {
            AnchorPoint = Vector2.new(0, 0.5),
            Position = UDim2.new(0, 0, 0.5, 0),
            Size = UDim2.fromOffset(12, 12),
            BackgroundTransparency = 1,
            ImageColor3 = Theme.Accent,
            ScaleType = Enum.ScaleType.Fit,
            Visible = false,
            Parent = button,
          }
        )
        setIcon(image, 'chevron-down')
        local function onSignal()
          local x = label4.TextBounds.X
          if flag4 then
            image.Position = UDim2.new(1, -(x + 15), 0.5, 0)
          elseif center == Enum.TextXAlignment.Center then
            image.Position = UDim2.new(0.5, x / 2 + 3, 0.5, 0)
          else
            local size = button.AbsoluteSize.X / math.max(window.Scale.Scale, 0.01)
            image.Position = UDim2.new(0, math.clamp(x + 4, 0, math.max(size - 12, 0)), 0.5, 0)
          end
        end
        label4:GetPropertyChangedSignal('TextBounds'):Connect(onSignal)
        button:GetPropertyChangedSignal('AbsoluteSize'):Connect(onSignal)
        task.defer(onSignal)
        local flag5 = item.Sortable and not item.Rank
        if flag5 then
          button.MouseEnter:Connect(function()
            if sortColumn ~= item then
              tween(label4, { TextColor3 = Theme.Text }, 0.12)
            end
          end)
          button.MouseLeave:Connect(function()
            if sortColumn ~= item then
              tween(label4, { TextColor3 = Theme.Muted }, 0.2)
            end
          end)
          button.MouseButton1Click:Connect(function()
            if sortColumn ~= item then
              local flag6 = false
              for index2, row in ipairs(table2.Rows) do
                local result = compute2(row, item)
                if result ~= nil then
                  flag6 = tonumber(result) ~= nil
                  break
                end
              end
              sortColumn, flag3 = item, flag6
              item.FirstDescending = flag6
            elseif flag3 == item.FirstDescending then
              flag3 = not flag3
            else
              sortColumn = nil
            end
            animate()
            updateText()
          end)
        end
        table.insert(list2, { Frame = button, Label = label4, Arrow = image, Column = item })
      end
      animate()
    end
    function table2:SetColumns(columns)
      table.clear(list)
      if options.Rank then
        table.insert(
          list,
          { Name = '#', Rank = true, Width = isTouchDevice and 40 or 36, Sortable = false }
        )
      end
      for index, item in ipairs(type(columns) == 'table' and columns or {}) do
        if type(item) ~= 'table' then
          item = { Name = tostring(item) }
        end
        local name = item.Name or item.Title or ('Column ' .. index)
        table.insert(
          list,
          {
            Name = name,
            Key = item.Key or name,
            Index = index,
            Width = item.Width,
            Align = item.Align,
            Format = item.Format,
            Color = item.Color,
            Sortable = item.Sortable ~= false and options.Sortable ~= false,
          }
        )
      end
      sortColumn = nil
      refresh()
      createFrame()
      updateText()
    end
    local function compute3(key)
      if type(key) == 'number' then
        return list[key + (options.Rank and 1 or 0)]
      end
      for index, item in ipairs(list) do
        if not item.Rank and (item.Key == key or item.Name == key) then
          return item
        end
      end
      return nil
    end
    function table2:SetRows(rows)
      table2.Rows = {}
      for index, item in ipairs(type(rows) == 'table' and rows or {}) do
        table2.Rows[index] = type(item) == 'table' and item or { item }
      end
      updateText()
    end
    table2.Set = table2.SetRows
    function table2:GetRows()
      return table2.Rows
    end
    table2.Get = table2.GetRows
    function table2:AddRow(options2, index)
      options2 = type(options2) == 'table' and options2 or { options2 }
      if tonumber(index) then
        table.insert(table2.Rows, math.clamp(math.floor(index), 1, #table2.Rows + 1), options2)
      else
        table.insert(table2.Rows, options2)
      end
      updateText()
      return #table2.Rows
    end
    function table2:UpdateRow(index, row)
      if not table2.Rows[index] then
        return false
      end
      table2.Rows[index] = type(row) == 'table' and row or { row }
      updateText()
      for index2, item in ipairs(list3) do
        if item.Index == index and item.Frame.Visible then
          local accent = item.Highlighted and Theme.Accent or Theme.Surface3
          tween(item.Frame, { BackgroundColor3 = Theme.Accent, BackgroundTransparency = 0.7 }, 0.08)
          task.delay(0.1, function()
            if not item.Hover then
              tween(
                item.Frame,
                { BackgroundColor3 = accent, BackgroundTransparency = item.Rest },
                0.5
              )
            end
          end)
          break
        end
      end
      return true
    end
    function table2:RemoveRow(index)
      if not table2.Rows[index] then
        return false
      end
      table.remove(table2.Rows, index)
      updateText()
      return true
    end
    function table2:Clear()
      table2:SetRows({})
    end
    function table2:Sort(column, descending)
      sortColumn = column ~= nil and compute3(column) or nil
      flag3 = descending == true
      if sortColumn then
        sortColumn.FirstDescending = flag3
      end
      animate()
      updateText()
    end
    function table2:SetTitle(title)
      if label then
        label.Text = tostring(title)
      end
    end
    function table2:SetMaxRows(count)
      amount = math.max(math.floor(tonumber(count) or amount), 1)
      animate2()
    end
    table2:SetColumns(options.Columns or {})
    table2:SetRows(options.Rows or {})
    if options.SortBy ~= nil then
      table2:Sort(options.SortBy, options.SortDescending ~= false)
    end
    animate2(true)
    if textBox then
      textBox:GetPropertyChangedSignal('Text'):Connect(function()
        local text2 = string.lower(trim(textBox.Text))
        if text2 ~= text then
          text = text2
          scroll.CanvasPosition = Vector2.zero
          updateText()
        end
      end)
    end
    function table2:SetSearch(text2)
      if textBox then
        textBox.Text = tostring(text2 or '')
      end
    end
    bindThemeCallback(frame, updateText)
    return registerControl(self, options, table2, card, 'Table')
  end
  Container.CreateImage = Container.Image
  Container.AddImage = Container.Image
  Container.CreateViewport = Container.Viewport
  Container.AddViewport = Container.Viewport
  Container.CreateTable = Container.Table
  Container.AddTable = Container.Table
  Container.CreateLeaderboard = Container.Table
  do
    local function finishSubTabOut(sub)
      if sub.OutFrame then
        sub.OutFrame.Parent = sub.Area
        sub.OutFrame.Visible = false
        sub.OutFrame = nil
      end
      sub.Out.Visible = false
    end
    local function finishSubTabIn(sub)
      if sub.InFrame then
        sub.InFrame.Parent = sub.Area
        sub.InFrame.Position = UDim2.fromOffset(0, 0)
        sub.InFrame = nil
      end
      sub.In.Visible = false
    end
    -- Container:_setupSubTabs(): (internal) Setup sub tabs.
    function Container:_setupSubTabs()
      local headerBottom = self._headerBottom
      local page = self._page
      local subTabs = create(
        'ScrollingFrame',
        {
          Name = 'SubTabs',
          Position = UDim2.fromOffset(24, headerBottom - 4),
          Size = UDim2.new(1, -48, 0, 32),
          BackgroundTransparency = 1,
          BorderSizePixel = 0,
          ScrollBarThickness = 0,
          ScrollingDirection = Enum.ScrollingDirection.X,
          AutomaticCanvasSize = Enum.AutomaticSize.X,
          CanvasSize = UDim2.new(),
          Parent = page,
        }
      )
      subTabs:SetAttribute('NoDrag', true)
      local frame = create(
        'Frame',
        {
          Size = UDim2.fromOffset(0, 32),
          BackgroundColor3 = Theme.Surface3,
          BackgroundTransparency = 0.35,
          BorderSizePixel = 0,
          Visible = false,
          Parent = subTabs,
        }
      )
      addCorner(frame, UDim.new(0, 8))
      addStroke(frame, Theme.Stroke)
      local frame2 = create(
        'Frame',
        {
          Size = UDim2.new(0, 0, 1, 0),
          AutomaticSize = Enum.AutomaticSize.X,
          BackgroundTransparency = 1,
          ZIndex = 2,
          Parent = subTabs,
        }
      )
      create(
        'UIListLayout',
        {
          FillDirection = Enum.FillDirection.Horizontal,
          VerticalAlignment = Enum.VerticalAlignment.Center,
          SortOrder = Enum.SortOrder.LayoutOrder,
          Padding = UDim.new(0, 4),
          Parent = frame2,
        }
      )
      self.Window:_overflowHint(page, subTabs, frame2, false, Theme.Background)
      local pagesTop = headerBottom + 36
      local subPages = create(
        'Frame',
        {
          Name = 'SubPages',
          Position = UDim2.fromOffset(0, pagesTop),
          Size = UDim2.new(1, 0, 1, -pagesTop),
          BackgroundTransparency = 1,
          ClipsDescendants = true,
          Parent = page,
        }
      )
      local state = {
        Moving = false,
        Strip = subTabs,
        Row = frame2,
        Highlight = frame,
        Area = subPages,
        Out = create(
          'CanvasGroup',
          { Size = UDim2.fromScale(1, 1), BackgroundTransparency = 1, Visible = false, ZIndex = 2, Parent = subPages }
        ),
        In = create(
          'CanvasGroup',
          { Size = UDim2.fromScale(1, 1), BackgroundTransparency = 1, Visible = false, ZIndex = 3, Parent = subPages }
        ),
        Generation = 0,
      }
      self._sub = state
      self._subTabs = {}
      self.List.Visible = false
      self:_refreshEmpty()
      frame2:GetPropertyChangedSignal('AbsoluteSize'):Connect(function()
        if self.CurrentSubTab and not state.Moving then
          self:_placeSubHighlight(self.CurrentSubTab, true)
        end
      end)
    end
    -- Container:_placeSubHighlight(options, arg): (internal) Place sub highlight.
    function Container:_placeSubHighlight(options, arg)
      local sub = self._sub
      local scale = self.Window.Scale.Scale
      local button = options._button
      local size = button.AbsoluteSize.X / scale
      if size <= 0 then
        return
      end
      local position = (button.AbsolutePosition.X - sub.Row.AbsolutePosition.X) / scale
      local props = { Position = UDim2.fromOffset(position, 0), Size = UDim2.fromOffset(size, 32) }
      if arg or not sub.Highlight.Visible then
        sub.Highlight.Visible = true
        sub.Highlight.Position = props.Position
        sub.Highlight.Size = props.Size
      else
        sub.Moving = true
        tween(sub.Highlight, props, 0.35, Enum.EasingStyle.Quint)
        task.delay(0.36, function()
          sub.Moving = false
        end)
      end
      local size2 = sub.Strip.AbsoluteSize.X / scale
      local x = sub.Strip.CanvasPosition.X
      if position < x then
        tween(
          sub.Strip,
          { CanvasPosition = Vector2.new(math.max(position - 8, 0), 0) },
          0.3,
          Enum.EasingStyle.Quint
        )
      elseif position + size > x + size2 then
        tween(
          sub.Strip,
          { CanvasPosition = Vector2.new(position + size - size2 + 8, 0) },
          0.3,
          Enum.EasingStyle.Quint
        )
      end
    end
    -- Container:SubTab(options, arg): Adds a sub tab page.
    function Container:SubTab(options, arg)
      if self._groupbox or self._isSubTab then
        return self.Parent:SubTab(options, arg)
      end
      options = normalizeOptions(options, { Title = 'Name', Description = 'Desc' })
      if arg ~= nil and options.Icon == nil then
        options.Icon = arg
      end
      if not self._subTabs then
        self:_setupSubTabs()
      end
      local sub = self._sub
      local index = #self._subTabs + 1
      local proxy = setmetatable(
        {
          Name = options.Name or ('Page ' .. index),
          Window = self.Window,
          Parent = self,
          _order = 0,
          _isSubTab = true,
          _index = index,
          _iconName = options.Icon,
        },
        Container
      )
      local frame = create(
        'Frame',
        {
          Name = proxy.Name,
          Size = UDim2.fromScale(1, 1),
          BackgroundTransparency = 1,
          Visible = false,
          Parent = sub.Area,
        }
      )
      proxy._frame = frame
      createScrollPage(
        proxy,
        frame,
        0,
        options.Icon or self._iconName or 'layout-grid',
        options.EmptyText or 'Nothing here yet'
      )
      local button = create(
        'TextButton',
        {
          Size = UDim2.new(0, 0, 1, 0),
          AutomaticSize = Enum.AutomaticSize.X,
          BackgroundTransparency = 1,
          Text = '',
          AutoButtonColor = false,
          LayoutOrder = index,
          Parent = sub.Row,
        }
      )
      addPadding(button, 14, 14)
      create(
        'UIListLayout',
        {
          FillDirection = Enum.FillDirection.Horizontal,
          VerticalAlignment = Enum.VerticalAlignment.Center,
          SortOrder = Enum.SortOrder.LayoutOrder,
          Padding = UDim.new(0, 6),
          Parent = button,
        }
      )
      if options.Icon then
        local image = create(
          'ImageLabel',
          {
            Size = UDim2.fromOffset(14, 14),
            BackgroundTransparency = 1,
            ImageColor3 = Theme.Muted,
            ScaleType = Enum.ScaleType.Fit,
            LayoutOrder = 1,
            Parent = button,
          }
        )
        setIcon(image, options.Icon)
        if image:GetAttribute('CustomIcon') then
          image.ImageTransparency = 0.4
        end
        proxy._iconImage = image
      end
      proxy._label = createLabel({
        Size = UDim2.new(0, 0, 1, 0),
        AutomaticSize = Enum.AutomaticSize.X,
        Text = proxy.Name,
        TextSize = 13,
        TextColor3 = Theme.Muted,
        TextTruncate = Enum.TextTruncate.None,
        LayoutOrder = 2,
        Parent = button,
      })
      proxy._button = button
      self.Window:_bindAccess(proxy, self, options.Locked, button, 'tab')
      if options.Badge ~= nil then proxy:SetBadge(options.Badge) end
      button.MouseEnter:Connect(function()
        if self.CurrentSubTab ~= proxy then
          tween(proxy._label, { TextColor3 = Theme.Text }, 0.12)
        end
      end)
      button.MouseLeave:Connect(function()
        if self.CurrentSubTab ~= proxy then
          tween(proxy._label, { TextColor3 = Theme.Muted }, 0.2)
        end
      end)
      button.MouseButton1Click:Connect(function()
        self:SelectSubTab(proxy)
      end)
      table.insert(self._subTabs, proxy)
      if not self.CurrentSubTab and self.Window:_allow(proxy, true) then
        self:SelectSubTab(proxy, true)
      end
      return proxy
    end
    Container.CreateSubTab = Container.SubTab
    Container.AddSubTab = Container.SubTab
    -- Container:SelectSubTab(options, arg): Selects a sub tab.
    function Container:SelectSubTab(options, arg)
      if type(options) ~= 'table' then
        for index, item in ipairs(self._subTabs or {}) do
          if item.Name == options or index == options then
            options = item
            break
          end
        end
      end
      if type(options) ~= 'table' or not self._sub then
        return
      end
      if options.Parent ~= self or not self.Window:_allow(options) then return end
      local currentSubTab = self.CurrentSubTab
      if currentSubTab == options then
        return
      end
      self.Window:_resetSearch()
      self.Window:_closePopups()
      self.CurrentSubTab = options
    self.Window:_refreshActivity()
      local sub = self._sub
      finishSubTabOut(sub)
      finishSubTabIn(sub)
      sub.Generation = sub.Generation + (1)
      local generation = sub.Generation
      local duration = arg and 0 or 0.2
      if currentSubTab then
        tween(currentSubTab._label, { TextColor3 = Theme.Muted }, duration)
        if currentSubTab._iconImage then
          setIconColor(currentSubTab._iconImage, Theme.Muted, false, duration)
        end
      end
      tween(options._label, { TextColor3 = Theme.Text }, duration)
      if options._iconImage then
        setIconColor(options._iconImage, Theme.Accent, true, duration)
      end
      self:_placeSubHighlight(options, arg)
      if arg or not currentSubTab then
        if currentSubTab then
          currentSubTab._frame.Visible = false
        end
        options._frame.Visible = true
        return
      end
      local direction = options._index > currentSubTab._index and 1 or -1
      sub.OutFrame = currentSubTab._frame
      currentSubTab._frame.Parent = sub.Out
      sub.Out.GroupTransparency = 0
      sub.Out.Position = UDim2.fromOffset(0, 0)
      sub.Out.Visible = true
      tween(sub.Out, { GroupTransparency = 1, Position = UDim2.fromOffset(-direction * 28, 0) }, 0.2)
      sub.InFrame = options._frame
      options._frame.Visible = true
      options._frame.Parent = sub.In
      sub.In.GroupTransparency = 1
      sub.In.Position = UDim2.fromOffset(direction * 28, 0)
      sub.In.Visible = true
      tween(
        sub.In,
        { GroupTransparency = 0, Position = UDim2.fromOffset(0, 0) },
        0.34,
        Enum.EasingStyle.Quint
      )
      task.delay(0.2, function()
        if not self.Window._destroyed and sub.Generation == generation then
          finishSubTabOut(sub)
        end
      end)
      task.delay(0.34, function()
        if not self.Window._destroyed and sub.Generation == generation then
          finishSubTabIn(sub)
        end
      end)
    end
  end
  Window._searchIcons = {
    Tab = 'app-window',
    Page = 'panels-top-left',
    Groupbox = 'layout-grid',
    Button = 'mouse-pointer-click',
    ButtonRow = 'mouse-pointer-click',
    Toggle = 'toggle-right',
    Slider = 'sliders-horizontal',
    Dropdown = 'list',
    Input = 'text-cursor-input',
    Keybind = 'keyboard',
    ColorPicker = 'palette',
    Stepper = 'chevrons-up-down',
    Progress = 'activity',
    Status = 'activity',
    StatusList = 'activity',
    Label = 'type',
    Paragraph = 'type',
    OrderList = 'list-ordered',
  }
  -- Window:_searchResults(query): (internal) Search results.
  function Window:_searchResults(query)
    local list = {}
    local function addMatch(text: string, options)
      if type(text) ~= 'string' or text == '' then
        return
      end
      local position = string.find(string.lower(text), query, 1, true)
      if not position then
        return
      end
      options.Name = text
      options.At = position
      options.Rank = position == 1 and 0
        or (string.find(string.sub(text, position - 1, position - 1), '[%s%p]') and 1 or 2)
      options.Order = #list + 1
      table.insert(list, options)
    end
    local function compute(control)
      return not control._destroyed
        and control._type ~= 'Section'
        and control._type ~= 'Divider'
        and (control._isShown == nil or control:_isShown())
    end
    for index, tab in ipairs(self.Tabs) do
      addMatch(tab.Name, { Kind = 'Tab', Tab = tab, Icon = tab._iconName })
      for index2, item in ipairs(tab._subTabs or { tab }) do
        local subTab = item._isSubTab and item or nil
        local name = tab.Name
        if subTab then
          addMatch(subTab.Name, { Kind = 'Page', Tab = tab, Sub = subTab, Path = tab.Name })
          name = tab.Name .. '  \226\128\186  ' .. subTab.Name
        end
        if not item._noSearch then
          for index3, item2 in ipairs(item._items or {}) do
            if compute(item2) then
              addMatch(
                item2._searchName,
                { Kind = item2._type, Tab = tab, Sub = subTab, Target = item2, Path = name }
              )
            end
          end
          for index3, item2 in ipairs(item._groupboxes or {}) do
            if item2._userVisible ~= false then
              addMatch(
                item2.Name,
                { Kind = 'Groupbox', Tab = tab, Sub = subTab, Target = item2, Path = name }
              )
              local text = name .. '  \226\128\186  ' .. item2.Name
              for index4, entry in ipairs(item2._items) do
                if compute(entry) then
                  addMatch(
                    entry._searchName,
                    { Kind = entry._type, Tab = tab, Sub = subTab, Target = entry, Group = item2, Path = text }
                  )
                end
              end
            end
          end
        end
      end
    end
    table.sort(list, function(left, right)
      if left.Rank ~= right.Rank then
        return left.Rank < right.Rank
      end
      return left.Order < right.Order
    end)
    return list
  end
  -- Window:_flash(target, arg): (internal) Flash.
  function Window:_flash(target, arg)
    for index, item in ipairs({ 'SearchFlash', 'SearchGlow' }) do
      local firstChild = target:FindFirstChild(item)
      if firstChild then
        Util.dispose(firstChild)
      end
    end
    -- A single short outline leaves layouts and existing UIScales untouched.
    local flash = create('UIStroke', {
      Name = 'SearchFlash', ApplyStrokeMode = Enum.ApplyStrokeMode.Border,
      Thickness = 2, Color = Theme.Accent, Transparency = 1, Parent = target,
    })
    tween(flash, { Transparency = 0.08 }, 0.12)
    task.delay(0.35, function()
      if self._destroyed or not flash.Parent then return end
      tween(flash, { Transparency = 1 }, 0.35)
      task.delay(0.36, function() Util.dispose(flash) end)
    end)
  end
  -- Window:_revealResult(result): (internal) Reveal result.
  function Window:_revealResult(result)
    local tab, sub, target, group = result.Tab, result.Sub, result.Target, result.Group
    if not self:_allow(target or group or sub or tab) or not self:_allow(sub or tab) then return end
    if self.CurrentTab ~= tab then
      self:SelectTab(tab)
    end
    if sub then
      tab:SelectSubTab(sub)
    end
    if not target then
      local button = sub and sub._button or tab._button
      task.delay(0.1, function()
        if button.Parent then
          self:_flash(button, sub and 8 or 10)
        end
      end)
      return
    end
    local isCollapsed = group ~= nil and group:IsCollapsed()
    if isCollapsed then
      group:Expand()
    end
    local list = (sub or tab).List
    task.spawn(function()
      task.wait()
      task.wait()
      if isCollapsed then
        task.wait(0.3)
      end
      local frame = target._frame
      if self._destroyed or target._destroyed or not frame or not frame.Parent or not list then
        return
      end
      local scale = self.Scale.Scale
      local position = (frame.AbsolutePosition.Y - list.AbsolutePosition.Y) / scale
        + list.CanvasPosition.Y
      local size = frame.AbsoluteSize.Y / scale
      local viewHeight = list.AbsoluteWindowSize.Y / scale
      local amount = math.max(list.AbsoluteCanvasSize.Y / scale - viewHeight, 0)
      local amount2 = math.clamp(position + size / 2 - viewHeight / 2, 0, amount)
      if math.abs(amount2 - list.CanvasPosition.Y) > 2 then
        tween(list, { CanvasPosition = Vector2.new(0, amount2) }, 0.45, Enum.EasingStyle.Quint)
        task.wait(0.25)
      end
      if frame.Parent then
        self:_flash(frame, target._groupbox and 10 or 8)
      end
    end)
  end
  -- Window:_resetSearch(): (internal) Reset search.
  function Window:_resetSearch()
    if self.SearchBox and self.SearchBox.Text ~= '' then
      self.SearchBox.Text = ''
    end
  end
  -- Window:_fitTitle(control): (internal) Fit title.
  Library.Credits = {
    { Heading = 'Owner', Entries = { { Name = 'Demon' } } },
  }
  function Window:_creditsButton(content)
    local button, label = createSmallButton(content, 'Credits', {
      Name = 'Credits', Size = UDim2.fromOffset(66, 32), AnchorPoint = Vector2.new(1, 0),
      Position = UDim2.new(1, -56, 0, 15), ZIndex = 6,
    }, function() self:ShowCredits() end)
    button:SetAttribute('NoDrag', true)
    label.FontFace = Fonts.Bold
    self.CreditsButton = button
  end

  local function creditPortrait(window, row, name, avatar)
    local initial = utf8.len(name) and name:sub(1, (utf8.offset(name, 2) or (#name + 1)) - 1) or '?'
    local badge = createLabel({
      Name = 'Portrait', Size = UDim2.fromOffset(32, 32), Position = UDim2.fromOffset(10, 7),
      BackgroundTransparency = 0, BackgroundColor3 = Theme.Surface3, TextColor3 = Theme.Accent,
      Text = string.upper(initial), TextXAlignment = Enum.TextXAlignment.Center,
      FontFace = Fonts.Bold, Parent = row,
    })
    addCorner(badge, UDim.new(1, 0))
    if not avatar then return end
    local function display(asset)
      if not asset or window._destroyed or not row.Parent then return end
      local photo = create('ImageLabel', {
        Size = UDim2.fromScale(1, 1), BackgroundTransparency = 1,
        Image = asset, ScaleType = Enum.ScaleType.Crop, Parent = badge,
      })
      addCorner(photo, UDim.new(1, 0))
    end
    local asset = toAssetUrl(avatar)
    if not asset then return end
    if not asset:match('^http') then display(asset)
    elseif asset:match('^https://cdn%.discordapp%.com/avatars/%d+/[%w_%-]+%.%w+')
      or asset:match('^https://media%.discordapp%.net/avatars/%d+/[%w_%-]+%.%w+') then
      task.spawn(function() display(window:_resolveBackground(asset)) end)
    end
  end

  function Window:ShowCredits()
    if self._destroyed or self.Minimized then return end
    if self._dialog then self._dialog.Close() end
    self:_closePopups()
    self:_hideTooltip()
    local overlay = create('TextButton', {
      Name = 'CreditsOverlay', Size = UDim2.fromScale(1, 1), BackgroundColor3 = Color3.new(),
      BackgroundTransparency = 1, BorderSizePixel = 0, AutoButtonColor = false, Text = '',
      ZIndex = 110, Parent = self.Body,
    })
    local panel = create('CanvasGroup', {
      Name = 'CreditsPanel', AnchorPoint = Vector2.new(0.5, 0.5), Position = UDim2.new(0.5, 0, 0.5, 10),
      Size = UDim2.new(1, -48, 1, -48), BackgroundColor3 = Theme.Surface, BorderSizePixel = 0,
      GroupTransparency = 1, Active = true, Parent = overlay,
    })
    create('UISizeConstraint', { MaxSize = Vector2.new(396, 428), Parent = panel })
    addCorner(panel, UDim.new(0, 12))
    addStroke(panel, Theme.StrokeHover, 0.35)
    createLabel({ Text = 'Credits', FontFace = Fonts.Bold, TextSize = 19,
      Position = UDim2.fromOffset(18, 0), Size = UDim2.new(1, -110, 0, 56), Parent = panel })
    local scroll = create('ScrollingFrame', {
      Position = UDim2.fromOffset(14, 55), Size = UDim2.new(1, -28, 1, -69),
      BackgroundTransparency = 1, BorderSizePixel = 0, ScrollBarThickness = 3,
      ScrollBarImageColor3 = Theme.Accent, AutomaticCanvasSize = Enum.AutomaticSize.Y,
      ScrollingDirection = Enum.ScrollingDirection.Y, CanvasSize = UDim2.new(), Parent = panel,
    })
    addPadding(scroll, 3, 8, 2, 4)
    create('UIListLayout', { SortOrder = Enum.SortOrder.LayoutOrder, Padding = UDim.new(0, 6), Parent = scroll })
    local state = { Closed = false }
    local stop
    function state.Close()
      if state.Closed then return end
      state.Closed = true
      if stop then stop() end
      if self._dialog == state then self._dialog = nil end
      tween(overlay, { BackgroundTransparency = 1 }, 0.15)
      tween(panel, { GroupTransparency = 1, Position = UDim2.new(0.5, 0, 0.5, 8) }, 0.15)
      task.delay(0.16, function()
        if overlay.Parent then Util.dispose(overlay) end
      end)
    end
    self._dialog = state
    createSmallButton(panel, 'Close', {
      Name = 'Close', Size = UDim2.fromOffset(60, 30), Position = UDim2.new(1, -76, 0, 13),
    }, state.Close)
    overlay.MouseButton1Click:Connect(function()
      if not isPointInside(getMousePosition(), panel) then state.Close() end
    end)
    stop = self:_listen('Began', function(input)
      if input.KeyCode == Enum.KeyCode.Escape then state.Close() end
    end)
    local credits = type(self._credits) == 'table' and self._credits or Library.Credits
    for i = 1, math.min(10, #credits) do
      local group = credits[i]
      if type(group) ~= 'table' then continue end
      local entries = group.Entries or group.Body or {}
      if type(entries) ~= 'table' then entries = { entries } end
      local rows, expanded = {}, true
      local heading = tostring(group.Heading or group.Title or '')
      local button, caption = createSmallButton(scroll, heading, {
        Name = 'Heading', Size = UDim2.new(1, 0, 0, 32), LayoutOrder = i * 11,
      }, function()
        expanded = not expanded
        for _, row in ipairs(rows) do row.Visible = expanded end
      end)
      caption.TextXAlignment = Enum.TextXAlignment.Left
      caption.Position = UDim2.fromOffset(10, 0)
      caption.Size = UDim2.new(1, -50, 1, 0)
      tween(caption, { TextColor3 = Theme.Accent }, 0)
      local arrow = createLabel({ Text = utf8.char(0x203A), TextSize = 22, Rotation = 90,
        Size = UDim2.fromOffset(22, 22), Position = UDim2.new(1, -31, 0, 5),
        TextXAlignment = Enum.TextXAlignment.Center, Parent = button })
      button.MouseButton1Click:Connect(function()
        tween(arrow, { Rotation = expanded and 90 or 0 }, 0.15)
      end)
      for j = 1, math.min(10, #entries) do
        local entry = entries[j]
        if type(entry) ~= 'table' then entry = { Name = entry } end
        local name = tostring(entry.Name or entry.Text or entry.Body or '')
        local row = create('Frame', {
          Size = UDim2.new(1, 0, 0, 46), AutomaticSize = Enum.AutomaticSize.Y,
          LayoutOrder = i * 11 + j, BackgroundColor3 = Theme.Surface2, BorderSizePixel = 0, Parent = scroll,
        })
        addCorner(row, UDim.new(0, 7))
        bindHoverStroke(row, addStroke(row))
        creditPortrait(self, row, name, entry.Avatar or entry.Picture)
        local copy = create('Frame', { Size = UDim2.new(1, -66, 0, 0), AutomaticSize = Enum.AutomaticSize.Y,
          Position = UDim2.fromOffset(54, 0), BackgroundTransparency = 1, Parent = row })
        addPadding(copy, 0, 0, 12, 12)
        create('UIListLayout', { SortOrder = Enum.SortOrder.LayoutOrder, Padding = UDim.new(0, 3), Parent = copy })
        local function line(value, order, color, size)
          createLabel({ Text = tostring(value), LayoutOrder = order, Size = UDim2.new(1, 0, 0, 0),
            AutomaticSize = Enum.AutomaticSize.Y, TextWrapped = true, TextTruncate = Enum.TextTruncate.None,
            TextColor3 = color, TextSize = size, Parent = copy })
        end
        line(name, 1, Theme.Text, 15)
        if entry.Name and entry.Body then line(entry.Body, 2, Theme.Muted, 12) end
        table.insert(rows, row)
      end
    end
    tween(overlay, { BackgroundTransparency = 0.42 }, 0.15)
    tween(panel, { GroupTransparency = 0, Position = UDim2.fromScale(0.5, 0.5) }, 0.22)
    return state
  end

  function Window:_fitTitle(control)
    local reserve = (self.SearchBox and (self._searchWidth or SEARCH_MAX_WIDTH) + 72 or 56) + 74
    local width = control._titleX + reserve
    control._title.Size = UDim2.new(1, -width, 0, 24)
    if control._desc then
      control._desc.Size = UDim2.new(1, -width, 0, 16)
    end
  end
  -- Window:_buildSearch(gui): (internal) Build search.
  function Window:_buildSearch(gui)
    local frame = create(
      'Frame',
      {
        AnchorPoint = Vector2.new(1, 0),
        Position = UDim2.new(1, -56, 0, 14),
        Size = UDim2.fromOffset(SEARCH_MAX_WIDTH, 34),
        BackgroundTransparency = 1,
        BorderSizePixel = 0,
        ZIndex = 5,
        Parent = gui,
      }
    )
    frame:SetAttribute('NoDrag', true)
    local frame2 = create(
      'Frame',
      {
        AnchorPoint = Vector2.new(0, 1),
        Position = UDim2.new(0, 0, 1, -2),
        Size = UDim2.new(1, 0, 0, 1),
        BackgroundColor3 = Theme.Stroke,
        BorderSizePixel = 0,
        Parent = frame,
      }
    )
    local frame3 = create(
      'Frame',
      {
        AnchorPoint = Vector2.new(0.5, 1),
        Position = UDim2.new(0.5, 0, 1, -1),
        Size = UDim2.new(0, 0, 0, 2),
        BackgroundColor3 = Theme.Accent,
        BorderSizePixel = 0,
        ZIndex = 2,
        Parent = frame,
      }
    )
    addCorner(frame3, UDim.new(1, 0))
    local _, icon = createIcon(frame, 'search', Theme.Muted, UDim2.new(0, 2, 0.5, -1))
    icon.Parent.Size = UDim2.fromOffset(15, 15)
    local textBox = create(
      'TextBox',
      {
        Position = UDim2.fromOffset(26, 0),
        Size = UDim2.new(1, -28, 1, -2),
        BackgroundTransparency = 1,
        Text = '',
        PlaceholderText = 'Search',
        PlaceholderColor3 = Theme.Muted,
        TextColor3 = Theme.Text,
        TextSize = 13,
        FontFace = Fonts.Regular,
        TextXAlignment = Enum.TextXAlignment.Left,
        TextTruncate = Enum.TextTruncate.AtEnd,
        ClearTextOnFocus = false,
        Parent = frame,
      }
    )
    frame.MouseEnter:Connect(function()
      if not textBox:IsFocused() then
        tween(frame2, { BackgroundColor3 = Theme.StrokeHover }, 0.15)
      end
    end)
    frame.MouseLeave:Connect(function()
      tween(frame2, { BackgroundColor3 = Theme.Stroke }, 0.25)
    end)
    self.SearchBox = textBox
    local rowHeight = isTouchDevice and 40 or 34
    local inset = 8
    local frame4 = create(
      'Frame',
      {
        AnchorPoint = Vector2.new(1, 0),
        Size = UDim2.fromOffset(300, 0),
        BackgroundTransparency = 1,
        Visible = false,
        ZIndex = 45,
        Parent = self.Body,
      }
    )
    frame4:SetAttribute('NoDrag', true)
    local image = create(
      'ImageLabel',
      {
        Position = UDim2.fromOffset(-18, -12),
        Size = UDim2.new(1, 36, 1, 36),
        BackgroundTransparency = 1,
        Image = Assets.Shadow,
        ImageColor3 = Color3.new(0, 0, 0),
        ImageTransparency = 1,
        ScaleType = Enum.ScaleType.Slice,
        SliceCenter = Rect.new(49, 49, 450, 450),
        Parent = frame4,
      }
    )
    local frame5 = create(
      'Frame',
      {
        Size = UDim2.fromScale(1, 1),
        BackgroundColor3 = Theme.Background,
        BorderSizePixel = 0,
        ClipsDescendants = true,
        Parent = frame4,
      }
    )
    addCorner(frame5, UDim.new(0, 10))
    local stroke = addStroke(frame5, Theme.Stroke, 1)
    createTopHighlight(frame5)
    local scroll = create(
      'ScrollingFrame',
      {
        Position = UDim2.fromOffset(6, 6),
        Size = UDim2.new(1, -12, 1, -12),
        BackgroundTransparency = 1,
        BorderSizePixel = 0,
        ScrollBarThickness = isTouchDevice and 4 or 3,
        ScrollBarImageColor3 = Theme.Accent,
        ScrollBarImageTransparency = 0.4,
        ScrollingDirection = Enum.ScrollingDirection.Y,
        CanvasSize = UDim2.new(),
        Parent = frame5,
      }
    )
    create(
      'UIListLayout',
      { SortOrder = Enum.SortOrder.LayoutOrder, Padding = UDim.new(0, 2), Parent = scroll }
    )
    local label = createLabel({
      Size = UDim2.new(1, 0, 0, rowHeight),
      Text = 'No results',
      TextSize = 13,
      FontFace = Fonts.Regular,
      TextColor3 = Theme.Muted,
      TextXAlignment = Enum.TextXAlignment.Center,
      LayoutOrder = 0,
      Visible = false,
      Parent = scroll,
    })
    local list = {}
    local list2 = {}
    local selectedIndex = 1
    local flag = false
    local counter = 0
    local vector = Vector2.new(300, 0)
    local current = nil
    local callback
    local function onInput()
      local scale = self.Scale.Scale
      local absolutePosition = self.Body.AbsolutePosition
      local size = self.Body.AbsoluteSize.X / scale
      local size2 = (frame.AbsolutePosition.X + frame.AbsoluteSize.X - absolutePosition.X) / scale
      local size3 = (frame.AbsolutePosition.Y + frame.AbsoluteSize.Y - absolutePosition.Y) / scale
        + 6
      size2 = math.clamp(size2, vector.X + 8, math.max(size - 8, vector.X + 8))
      frame4.Position = UDim2.fromOffset(size2, size3)
    end
    local function positionPanel()
      local scale = self.Scale.Scale
      local size = self.Body.AbsoluteSize / scale
      local size2 = (frame.AbsolutePosition.Y + frame.AbsoluteSize.Y - self.Body.AbsolutePosition.Y)
          / scale
        + 6
      local amount = math.max(#list, 1)
      local panelHeight = math.min(amount, inset) * (rowHeight + 2) - 2 + 12
      panelHeight = math.max(math.min(panelHeight, size.Y - size2 - 12), rowHeight + 12)
      local amount2 =
        math.min(math.max(frame.AbsoluteSize.X / scale, 300), math.max(size.X - 16, 160))
      vector = Vector2.new(amount2, panelHeight)
    end
    local function animate()
      for index, item in ipairs(list) do
        local flag2 = index == selectedIndex
        tween(item.Button, { BackgroundTransparency = flag2 and 0.35 or 1 }, 0.12)
        setIconColor(item.Icon, flag2 and Theme.Accent or Theme.Muted, flag2, 0.12)
      end
    end
    local function scrollToSelected()
      local top = (selectedIndex - 1) * (rowHeight + 2)
      local viewHeight = scroll.AbsoluteWindowSize.Y / self.Scale.Scale
      local y = scroll.CanvasPosition.Y
      if top < y then
        y = top
      elseif top + rowHeight > y + viewHeight then
        y = top + rowHeight - viewHeight
      else
        return
      end
      scroll.CanvasPosition = Vector2.new(0, math.max(y, 0))
    end
    local function animate2(open)
      if open == flag then
        return
      end
      flag = open
      counter = counter + (1)
      local counter2 = counter
      if open then
        if self._closePopup and self._closePopup ~= callback then
          self._closePopup()
        end
        self._closePopup = callback
        onInput()
        frame4.Size = UDim2.fromOffset(vector.X, 0)
        frame4.Visible = true
        tween(frame4, { Size = UDim2.fromOffset(vector.X, vector.Y) }, 0.26, Enum.EasingStyle.Quint)
        tween(stroke, { Transparency = 0 }, 0.12)
        tween(image, { ImageTransparency = 0.55 }, 0.26)
        if not current then
          current = self:_listen('Render', onInput)
        end
      else
        if self._closePopup == callback then
          self._closePopup = nil
        end
        tween(frame4, { Size = UDim2.fromOffset(vector.X, 0) }, 0.18, Enum.EasingStyle.Quint)
        tween(image, { ImageTransparency = 1 }, 0.14)
        task.delay(0.19, function()
          if counter == counter2 and not flag then
            frame4.Visible = false
            stroke.Transparency = 1
            if current then
              current()
              current = nil
            end
          end
        end)
      end
    end
    callback = function()
      animate2(false)
    end
    local function updateText(arg)
      if not arg then
        return
      end
      animate2(false)
      textBox.Text = ''
      if textBox:IsFocused() then
        textBox:ReleaseFocus()
      end
      self:_revealResult(arg)
    end
    local lastQuery
    local function compute(text)
      return (string.gsub(string.gsub(string.gsub(text, '&', '&amp;'), '<', '&lt;'), '>', '&gt;'))
    end
    local function createTextButton(query)
      lastQuery = query
      for index, item in ipairs(list) do
        Util.releaseTree(item.Button)
        item.Button:Destroy()
      end
      table.clear(list)
      list2 = self:_searchResults(query)
      selectedIndex = 1
      for index, item in ipairs(list2) do
        if index > 24 then
          break
        end
        local button = create(
          'TextButton',
          {
            Size = UDim2.new(1, 0, 0, rowHeight),
            BackgroundColor3 = Theme.Surface3,
            BackgroundTransparency = 1,
            Text = '',
            AutoButtonColor = false,
            LayoutOrder = index,
            Parent = scroll,
          }
        )
        addCorner(button, UDim.new(0, 7))
        local frame6 = create(
          'Frame',
          {
            Position = UDim2.fromOffset(10, 0),
            Size = UDim2.new(1, -20, 1, 0),
            BackgroundTransparency = 1,
            ClipsDescendants = true,
            Parent = button,
          }
        )
        create(
          'UIListLayout',
          {
            FillDirection = Enum.FillDirection.Horizontal,
            VerticalAlignment = Enum.VerticalAlignment.Center,
            SortOrder = Enum.SortOrder.LayoutOrder,
            Padding = UDim.new(0, 5),
            Parent = frame6,
          }
        )
        local counter2 = 0
        local current2 = nil
        local function createImageLabel(icon2)
          if not icon2 then
            return
          end
          counter2 = counter2 + (1)
          local image2 = create(
            'ImageLabel',
            {
              Size = UDim2.fromOffset(14, 14),
              BackgroundTransparency = 1,
              ImageColor3 = Theme.Muted,
              ScaleType = Enum.ScaleType.Fit,
              LayoutOrder = counter2,
              Parent = frame6,
            }
          )
          setIcon(image2, icon2)
          current2 = current2 or image2
        end
        local function addText(text, color, rich)
          counter2 = counter2 + (1)
          return createLabel({
            Size = UDim2.new(0, 0, 1, 0),
            AutomaticSize = Enum.AutomaticSize.X,
            Text = text,
            RichText = rich == true,
            TextSize = 13,
            FontFace = color and Fonts.Medium or Fonts.Regular,
            TextColor3 = color or Theme.Muted,
            TextTruncate = Enum.TextTruncate.None,
            LayoutOrder = counter2,
            Parent = frame6,
          })
        end
        local function addSeparator()
          addText('>')
        end
        local tab, sub, group = item.Tab, item.Sub, item.Group
        local flag2 = item.Kind == 'Tab'
        local flag3 = item.Kind == 'Page'
        local flag4 = item.Kind == 'Groupbox'
        createImageLabel(tab._iconName or 'layout-grid')
        if not flag2 then
          addText(tab.Name)
          if sub then
            addSeparator()
            createImageLabel(sub._iconName or 'layers')
            if not flag3 then
              addText(sub.Name)
            end
          end
          if group and not flag4 then
            addSeparator()
            addText(group.Name)
          end
          if not flag3 then
            addSeparator()
          end
        end
        local name = item.Name
        local endPosition = item.At + #query
        local text = compute(string.sub(name, 1, item.At - 1))
          .. '<b>'
          .. compute(string.sub(name, item.At, endPosition - 1))
          .. '</b>'
          .. compute(string.sub(name, endPosition))
        addText(text, Theme.Accent, true)
        local current3 = current2
        local isTap = createTapGuard(button, function()
          return scroll
        end)
        button.MouseEnter:Connect(function()
          if not isTouchInput() then
            selectedIndex = index
            animate()
          end
        end)
        button.MouseButton1Click:Connect(function()
          if isTap() then
            updateText(item)
          end
        end)
        table.insert(list, { Button = button, Icon = current3 })
      end
      label.Visible = #list == 0
      scroll.CanvasSize = UDim2.fromOffset(0, math.max(#list, 1) * (rowHeight + 2) - 2)
      scroll.CanvasPosition = Vector2.zero
      animate()
      positionPanel()
      if flag then
        onInput()
        tween(frame4, { Size = UDim2.fromOffset(vector.X, vector.Y) }, 0.2, Enum.EasingStyle.Quint)
      end
    end
    local function onSignal()
      local match = string.match(string.lower(textBox.Text), '^%s*(.-)%s*$')
      if match == '' then
        animate2(false)
        return
      end
      createTextButton(match)
      animate2(true)
    end
    textBox.Focused:Connect(function()
      tween(frame3, { Size = UDim2.new(1, 0, 0, 2) }, 0.35, Enum.EasingStyle.Quint)
      tween(icon, { ImageColor3 = Theme.Accent }, 0.15)
      if textBox.Text ~= '' then
        onSignal()
      end
    end)
    textBox.FocusLost:Connect(function(enterPressed)
      tween(frame3, { Size = UDim2.new(0, 0, 0, 2) }, 0.3, Enum.EasingStyle.Quint)
      tween(icon, { ImageColor3 = Theme.Muted }, 0.2)
      if enterPressed then
        local query = textBox.Text:lower():match('^%s*(.-)%s*$')
        if query ~= '' and query ~= lastQuery then updateText(self:_searchResults(query)[1])
        elseif flag then updateText(list2[selectedIndex]) end
      end
    end)
    local searchGeneration = 0
    textBox:GetPropertyChangedSignal('Text'):Connect(function()
      searchGeneration += 1
      local revision = searchGeneration
      if textBox.Text == '' then
        animate2(false)
        return
      end
      task.delay(0.075, function()
        if not self._destroyed and revision == searchGeneration and textBox:IsFocused() then onSignal() end
      end)
    end)
    self:_listen('Began', function(input)
      if not flag then
        return
      end
      if input.KeyCode == Enum.KeyCode.Up or input.KeyCode == Enum.KeyCode.Down then
        if #list > 0 then
          local step = input.KeyCode == Enum.KeyCode.Up and -1 or 1
          selectedIndex = math.clamp(selectedIndex + step, 1, #list)
          animate()
          scrollToSelected()
        end
      elseif input.KeyCode == Enum.KeyCode.Escape then
        animate2(false)
      elseif isPressInput(input) then
        local mouse = getMousePosition()
        if not isPointInside(mouse, frame4) and not isPointInside(mouse, frame) then
          animate2(false)
        end
      end
    end)
    local function onSignal2()
      local size = gui.AbsoluteSize.X / self.Scale.Scale
      local amount = math.clamp(math.floor((size - 100) * 0.36), 80, SEARCH_MAX_WIDTH)
      self.CreditsButton.Position = UDim2.new(1, -66 - amount, 0, 15)
      frame.Size = UDim2.fromOffset(amount, 34)
      if amount ~= self._searchWidth then
        self._searchWidth = amount
        for index, tab in ipairs(self.Tabs) do
          self:_fitTitle(tab)
        end
      end
    end
    gui:GetPropertyChangedSignal('AbsoluteSize'):Connect(onSignal2)
    task.defer(onSignal2)
  end
  -- Window:_trackName(label, kind): (internal) Track name.
  function Window:_trackName(label, kind)
    table.insert(self._identity.Names, { Label = label, Kind = kind })
    self:_renderIdentity()
  end
  -- Window:_trackAvatar(image, placeholder): (internal) Track avatar.
  function Window:_trackAvatar(image, placeholder)
    table.insert(self._identity.Avatars, { Image = image, Placeholder = placeholder })
    self:_renderIdentity(true)
  end
  -- Window:_renderIdentity(animated): (internal) Render identity.
  function Window:_renderIdentity(animated)
    for index, name in ipairs(self._identity.Names) do
      if name.Kind == 'User' then
        name.Label.Text = self._hideName and '@hidden' or ('@' .. LocalPlayer.Name)
      else
        name.Label.Text = self._hideName and 'Hidden' or LocalPlayer.DisplayName
      end
    end
    local duration = animated and 0 or 0.2
    for index, avatar in ipairs(self._identity.Avatars) do
      tween(avatar.Image, { ImageTransparency = self._hideAvatar and 1 or 0 }, duration)
      tween(avatar.Placeholder, { ImageTransparency = self._hideAvatar and 0.2 or 1 }, duration)
    end
  end
  -- Window:SetHideName(value): Sets hide name.
  function Window:SetHideName(value)
    self._hideName = value == true
    self:_renderIdentity()
  end
  -- Window:SetHideAvatar(value): Sets hide avatar.
  function Window:SetHideAvatar(value)
    self._hideAvatar = value == true
    self:_renderIdentity()
  end
  do
    local function createAvatarBadge(arg, parent, map, arg2, arg3, arg4)
      local frame =
        create('Frame', { BackgroundColor3 = Theme.Surface3, BorderSizePixel = 0, Parent = parent })
      for key, item in pairs(map) do
        frame[key] = item
      end
      addCorner(frame, UDim.new(1, 0))
      addStroke(frame, arg2 or Theme.Stroke, arg3 or 0, arg4 or 1)
      local image = create(
        'ImageLabel',
        {
          Size = UDim2.fromScale(1, 1),
          BackgroundTransparency = 1,
          Image = 'rbxthumb://type=AvatarHeadShot&id='
            .. tostring(LocalPlayer.UserId)
            .. '&w=150&h=150',
          Parent = frame,
        }
      )
      addCorner(image, UDim.new(1, 0))
      local image2 = create(
        'ImageLabel',
        {
          AnchorPoint = Vector2.new(0.5, 0.5),
          Position = UDim2.fromScale(0.5, 0.5),
          Size = UDim2.fromScale(0.45, 0.45),
          BackgroundTransparency = 1,
          ImageColor3 = Theme.Muted,
          ImageTransparency = 1,
          ScaleType = Enum.ScaleType.Fit,
          Parent = frame,
        }
      )
      setIcon(image2, 'user')
      arg:_trackAvatar(image, image2)
      return frame
    end
    -- Window:_buildProfile(sidebar): (internal) Build profile.
    function Window:_buildProfile(sidebar)
      create(
        'Frame',
        {
          AnchorPoint = Vector2.new(0.5, 1),
          Position = UDim2.new(0.5, 0, 1, -FOOTER_HEIGHT),
          Size = UDim2.new(1, -20, 0, 1),
          BackgroundColor3 = Theme.Stroke,
          BorderSizePixel = 0,
          Parent = sidebar,
        }
      )
      local button = create(
        'TextButton',
        {
          AnchorPoint = Vector2.new(0.5, 1),
          Position = UDim2.new(0.5, 0, 1, -8),
          Size = UDim2.new(1, -16, 0, FOOTER_HEIGHT - 16),
          BackgroundColor3 = Theme.Surface2,
          BackgroundTransparency = 0,
          Text = '',
          AutoButtonColor = false,
          Parent = sidebar,
        }
      )
      addCorner(button, UDim.new(0, 8))
      local stroke = addStroke(button, Theme.Stroke, 0)
      local avatarBadge = createAvatarBadge(
        self,
        button,
        { AnchorPoint = Vector2.new(0, 0.5), Position = UDim2.new(0, 8, 0.5, 0), Size = UDim2.fromOffset(
          32,
          32
        ) }
      )
      local frame = create(
        'Frame',
        {
          AnchorPoint = Vector2.new(1, 1),
          Position = UDim2.new(1, 1, 1, 1),
          Size = UDim2.fromOffset(9, 9),
          BackgroundColor3 = Theme.Success,
          BorderSizePixel = 0,
          ZIndex = 2,
          Parent = avatarBadge,
        }
      )
      addCorner(frame, UDim.new(1, 0))
      addStroke(frame, Theme.Surface2, 0, 2)
      local label = createLabel({
        Position = UDim2.new(0, 48, 0.5, -15),
        Size = UDim2.new(1, -74, 0, 15),
        TextSize = 12,
        FontFace = Fonts.Bold,
        Parent = button,
      })
      self:_trackName(label, 'Display')
      local label2 = createLabel({
        Position = UDim2.new(0, 48, 0.5, 1),
        Size = UDim2.new(1, -74, 0, 13),
        Text = '\226\128\166',
        TextSize = 11,
        FontFace = Fonts.Regular,
        TextColor3 = Theme.Muted,
        Parent = button,
      })
      local image = create(
        'ImageLabel',
        {
          AnchorPoint = Vector2.new(1, 0.5),
          Position = UDim2.new(1, -8, 0.5, 0),
          Size = UDim2.fromOffset(14, 14),
          BackgroundTransparency = 1,
          ImageColor3 = Theme.Muted,
          ScaleType = Enum.ScaleType.Fit,
          Parent = button,
        }
      )
      setIcon(image, 'chevron-right')
      task.spawn(function()
        label2.Text = getGameName()
      end)
      button.MouseEnter:Connect(function()
        if isTouchInput() then
          return
        end
        tween(stroke, { Color = Theme.StrokeHover }, 0.12)
        tween(image, { ImageColor3 = Theme.Text, Position = UDim2.new(1, -6, 0.5, 0) }, 0.15)
      end)
      button.MouseLeave:Connect(function()
        tween(stroke, { Color = Theme.Stroke }, 0.2)
        tween(image, { ImageColor3 = Theme.Muted, Position = UDim2.new(1, -8, 0.5, 0) }, 0.2)
      end)
      button.MouseButton1Click:Connect(function()
        if self.Home then
          self:SelectTab(self.Home)
        end
      end)
      self.Profile = button
    end
    -- Window:Rejoin(): Rejoin.
  end
  function Window:Rejoin()
    self:Notify({
      Title = 'Rejoining',
      Content = 'Teleporting back into this server',
      Icon = 'refresh-cw',
      Duration = 3,
    })
    task.spawn(function()
      local ok, result = pcall(function()
        if #Players:GetPlayers() <= 1 or game.JobId == '' then
          TeleportService:Teleport(game.PlaceId, LocalPlayer)
        else
          TeleportService:TeleportToPlaceInstance(game.PlaceId, game.JobId, LocalPlayer)
        end
      end)
      if not ok then
        self:Notify({ Title = 'Rejoin failed', Content = tostring(result), Type = 'Error', Duration = 4 })
      end
    end)
  end
  -- hopServer(window, sortOrder, pick, label): Teleports to a server chosen by sort order and a picker.
  do
    local function hopServer(window, sortOrder, pick, label)
      task.spawn(function()
        local result = fetchServerList(sortOrder)
        if not result then
          window:Notify({
            Title = label .. ' failed',
            Content = 'Could not load the server list',
            Type = 'Error',
            Duration = 4,
          })
          return
        end
        local list = {}
        for index, resultItem in ipairs(result) do
          if type(resultItem) == 'table' and resultItem.id ~= game.JobId then
            local number, number2 = tonumber(resultItem.playing), tonumber(resultItem.maxPlayers)
            if number and number2 and number < number2 then
              table.insert(list, resultItem)
            end
          end
        end
        local result2 = #list > 0 and pick(list) or nil
        if not result2 then
          window:Notify({
            Title = label .. ' failed',
            Content = 'No other open server found',
            Type = 'Warning',
            Duration = 4,
          })
          return
        end
        window:Notify({
          Title = label,
          Content = string.format(
            'Joining a server with %d/%d players',
            result2.playing,
            result2.maxPlayers
          ),
          Icon = 'server',
          Duration = 3,
        })
        local ok, result3 = pcall(function()
          TeleportService:TeleportToPlaceInstance(game.PlaceId, result2.id, LocalPlayer)
        end)
        if not ok then
          window:Notify({ Title = label .. ' failed', Content = tostring(result3), Type = 'Error', Duration = 4 })
        end
      end)
    end
    -- Window:ServerHop(): Server hop.
    function Window:ServerHop()
      hopServer(self, 'Desc', function(servers)
        return servers[math.random(1, #servers)]
      end, 'Server hop')
    end
    -- Window:JoinLowestServer(): Join lowest server.
    function Window:JoinLowestServer()
      hopServer(self, 'Asc', function(list)
        table.sort(list, function(left, right)
          return left.playing < right.playing
        end)
        return list[1]
      end, 'Lowest server')
    end
    -- Window:CopyToClipboard(text, message): Copy to clipboard.
  end
  function Window:CopyToClipboard(text, message)
    local result = copyToClipboard(text)
    self:Notify({
      Title = result and 'Copied' or 'Clipboard unavailable',
      Content = result and (message or tostring(text)) or 'Your executor has no setclipboard',
      Type = result and 'Success' or 'Error',
      Icon = result and 'clipboard-check' or nil,
      Duration = 2.5,
    })
    return result
  end
  -- Window:_homeCard(parent, order): (internal) Home card.
  function Window:_homeCard(parent, order)
    local infoCard = createInfoCard(parent, 0, order)
    infoCard.AutomaticSize = Enum.AutomaticSize.Y
    addPadding(infoCard, 16, 16, 14, 14)
    create('UIListLayout', { SortOrder = Enum.SortOrder.LayoutOrder, Parent = infoCard })
    return infoCard
  end
  -- Window:_homeCaption(parent, text, order): (internal) Home caption.
  function Window:_homeCaption(parent, text, order)
    return createLabel({
      Size = UDim2.new(1, 0, 0, 22),
      Text = string.upper(text),
      TextSize = 10,
      TextColor3 = Theme.Muted,
      TextYAlignment = Enum.TextYAlignment.Top,
      LayoutOrder = order,
      Parent = parent,
    })
  end
  -- Window:_homeChip(parent, order, icon, text, color): (internal) Home chip.
  function Window:_homeChip(parent, order, icon, text, color)
    local button = create(
      'TextButton',
      {
        Size = UDim2.fromOffset(0, 24),
        AutomaticSize = Enum.AutomaticSize.X,
        BackgroundColor3 = Theme.Surface3,
        BackgroundTransparency = 0.2,
        BorderSizePixel = 0,
        Text = '',
        AutoButtonColor = false,
        LayoutOrder = order,
        Parent = parent,
      }
    )
    addCorner(button, UDim.new(0, 6))
    local stroke = addStroke(button)
    addPadding(button, 8, 9)
    create(
      'UIListLayout',
      {
        FillDirection = Enum.FillDirection.Horizontal,
        VerticalAlignment = Enum.VerticalAlignment.Center,
        SortOrder = Enum.SortOrder.LayoutOrder,
        Padding = UDim.new(0, 6),
        Parent = button,
      }
    )
    local image = create(
      'ImageLabel',
      {
        Size = UDim2.fromOffset(12, 12),
        BackgroundTransparency = 1,
        ImageColor3 = color or Theme.Muted,
        ScaleType = Enum.ScaleType.Fit,
        LayoutOrder = 1,
        Parent = button,
      }
    )
    setIcon(image, icon)
    local label = createLabel({
      Size = UDim2.new(0, 0, 1, 0),
      AutomaticSize = Enum.AutomaticSize.X,
      Text = text,
      TextSize = 12,
      TextColor3 = color or Theme.Muted,
      TextTruncate = Enum.TextTruncate.None,
      LayoutOrder = 2,
      Parent = button,
    })
    return button, label, image, stroke
  end
  -- Window:_homeToggleChip(parent, order, icon, text, enabled, callback): (internal) Home toggle chip.
  function Window:_homeToggleChip(parent, order, icon, text, enabled, callback)
    local current, current2, current3, current4 = self:_homeChip(parent, order, icon, text)
    local flag = enabled == true
    local function animate(duration)
      tween(
        current,
        {
          BackgroundColor3 = flag and Theme.Accent or Theme.Surface3,
          BackgroundTransparency = flag and 0.85 or 0.2,
        },
        duration
      )
      tween(
        current4,
        { Color = flag and Theme.Accent or Theme.Stroke, Transparency = flag and 0.6 or 0 },
        duration
      )
      tween(current2, { TextColor3 = flag and Theme.Accent or Theme.Muted }, duration)
      tween(current3, { ImageColor3 = flag and Theme.Accent or Theme.Muted }, duration)
    end
    animate(0)
    current.MouseButton1Click:Connect(function()
      flag = not flag
      animate(0.2)
      safeCall(callback, flag)
    end)
    return current
  end
  -- Window:_homeProfile(parent, parent2, order): (internal) Home profile.
  function Window:_homeProfile(parent, parent2, order)
    local infoCard = createInfoCard(parent, 140, order)
    infoCard.ClipsDescendants = true
    local image = create(
      'ImageLabel',
      {
        AnchorPoint = Vector2.new(1, 1),
        Position = UDim2.new(1, -16, 1, 0),
        Size = UDim2.fromOffset(140, 140),
        BackgroundTransparency = 1,
        Image = 'rbxthumb://type=AvatarBust&id=' .. tostring(LocalPlayer.UserId) .. '&w=420&h=420',
        ScaleType = Enum.ScaleType.Fit,
        Parent = infoCard,
      }
    )
    create(
      'UIGradient',
      {
        Transparency = NumberSequence.new({
          NumberSequenceKeypoint.new(0, 1),
          NumberSequenceKeypoint.new(0.45, 0),
          NumberSequenceKeypoint.new(1, 0),
        }),
        Parent = image,
      }
    )
    local image2 = create(
      'ImageLabel',
      {
        AnchorPoint = Vector2.new(0.5, 0.5),
        Position = UDim2.fromScale(0.6, 0.55),
        Size = UDim2.fromOffset(40, 40),
        BackgroundTransparency = 1,
        ImageColor3 = Theme.Muted,
        ImageTransparency = 1,
        ScaleType = Enum.ScaleType.Fit,
        Parent = image,
      }
    )
    setIcon(image2, 'user')
    self:_trackAvatar(image, image2)
    local size = UDim2.new(1, -190, 0, 0)
    createLabel({
      Position = UDim2.fromOffset(22, 20),
      Size = size + UDim2.fromOffset(0, 14),
      Text = string.upper(parent2.Welcome or 'Welcome back'),
      TextSize = 10,
      TextColor3 = Theme.Muted,
      Parent = infoCard,
    })
    local label = createLabel({
      Position = UDim2.fromOffset(22, 35),
      Size = size + UDim2.fromOffset(0, 32),
      TextSize = 26,
      FontFace = Fonts.Bold,
      Parent = infoCard,
    })
    self:_trackName(label, 'Display')
    local label2 = createLabel({
      Position = UDim2.fromOffset(22, 67),
      Size = size + UDim2.fromOffset(0, 16),
      TextSize = 13,
      FontFace = Fonts.Regular,
      TextColor3 = Theme.Muted,
      Parent = infoCard,
    })
    self:_trackName(label2, 'User')
    local function fitProfile()
      local width = infoCard.AbsoluteSize.X / math.max(self.Scale.Scale, 0.01)
      local narrow = width < 365
      image.Size = narrow and UDim2.fromOffset(88, 88) or UDim2.fromOffset(140, 140)
      image.AnchorPoint = Vector2.new(1, 0)
      image.Position = UDim2.new(1, narrow and -4 or -16, 0, narrow and 7 or 0)
      for _, child in ipairs(infoCard:GetChildren()) do
        if child:IsA('TextLabel') then
          child.Size = UDim2.new(1, narrow and -116 or -190, 0, child.Size.Y.Offset)
        end
      end
    end
    infoCard:GetPropertyChangedSignal('AbsoluteSize'):Connect(fitProfile)
    task.defer(fitProfile)
    local frame = create(
      'Frame',
      {
        Position = UDim2.new(0, 22, 1, -38),
        Size = UDim2.new(1, -44, 0, 24),
        BackgroundTransparency = 1,
        Parent = infoCard,
      }
    )
    create(
      'UIListLayout',
      {
        FillDirection = Enum.FillDirection.Horizontal,
        Wraps = true,
        VerticalAlignment = Enum.VerticalAlignment.Top,
        SortOrder = Enum.SortOrder.LayoutOrder,
        Padding = UDim.new(0, 6),
        Parent = frame,
      }
    )
    local tier = parent2.Tier ~= false and 'Free'
    if tier then
      local current, current2, instance =
        self:_homeChip(frame, 1, parent2.TierIcon or self._logoIcon, tostring(tier), Theme.Accent)
      current.Active = false
      current2.FontFace = Fonts.Bold
      instance.Size = UDim2.fromOffset(13, 13)
      self.TierLabel = current2
      self:_updateTier()
    end
    local instance, instance2 = self:_homeChip(frame, 2, 'clock', '')
    instance.Active = false
    instance.Visible = false
    self:_homeToggleChip(frame, 3, 'eye-off', 'Name', self._hideName, function(value)
      self:SetHideName(value)
    end)
    self:_homeToggleChip(frame, 4, 'user-x', 'Avatar', self._hideAvatar, function(value)
      self:SetHideAvatar(value)
    end)
    local chips = frame:FindFirstChildOfClass('UIListLayout')
    local function fitChips()
      local height = math.max(24, chips.AbsoluteContentSize.Y / math.max(self.Scale.Scale, 0.01))
      infoCard.Size = UDim2.new(1, 0, 0, height + 116)
      frame.Size = UDim2.new(1, -44, 0, height)
      frame.Position = UDim2.fromOffset(22, 102)
    end
    chips:GetPropertyChangedSignal('AbsoluteContentSize'):Connect(fitChips)
    task.defer(fitChips)
    return function()
      local expiry = parent2.Expiry
      if type(expiry) == 'function' then
        local ok, result = pcall(expiry)
        expiry = ok and result or nil
      end
      if type(expiry) == 'number' then
        local remaining = expiry - os.time()
        instance2.Text = remaining > 0 and (formatDuration(remaining) .. ' left') or 'Expired'
      elseif expiry ~= nil then
        instance2.Text = tostring(expiry)
      end
      instance.Visible = instance2.Text ~= ''
    end
  end
  -- Window:_homeGraph(parent, order, icon, text, arg): (internal) Home graph.
  function Window:_homeGraph(parent, order, icon, text, arg)
    local frame =
      create('Frame', { BackgroundTransparency = 1, LayoutOrder = order, Parent = parent })
    local iconHolder = createIcon(frame, icon, Theme.Muted, UDim2.new(0, 0, 0, 7))
    iconHolder.Size = UDim2.fromOffset(12, 12)
    createLabel({
      Position = UDim2.fromOffset(18, 0),
      Size = UDim2.new(1, -18, 0, 14),
      Text = string.upper(text),
      TextSize = 10,
      TextColor3 = Theme.Muted,
      Parent = frame,
    })
    local label = createLabel({
      Position = UDim2.fromOffset(0, 16),
      Size = UDim2.new(1, 0, 0, 28),
      Text = '\226\128\166',
      TextSize = 24,
      FontFace = Fonts.Bold,
      RichText = true,
      Parent = frame,
    })
    local frame2 = create(
      'Frame',
      {
        Position = UDim2.fromOffset(0, 50),
        Size = UDim2.new(1, 0, 0, 26),
        BackgroundTransparency = 1,
        Parent = frame,
      }
    )
    create(
      'UIListLayout',
      {
        FillDirection = Enum.FillDirection.Horizontal,
        VerticalAlignment = Enum.VerticalAlignment.Bottom,
        SortOrder = Enum.SortOrder.LayoutOrder,
        Padding = UDim.new(0, 2),
        Parent = frame2,
      }
    )
    local barCount = 16
    local list, list2 = {}, {}
    for i = 1, barCount do
      local frame3 = create(
        'Frame',
        {
          Size = UDim2.new(1 / barCount, -2, 0, 2),
          BackgroundColor3 = Theme.Surface3,
          BorderSizePixel = 0,
          LayoutOrder = i,
          Parent = frame2,
        }
      )
      addCorner(frame3, UDim.new(0, 2))
      list[i] = frame3
    end
    local function animate(sample, arg2)
      table.insert(list2, sample)
      if #list2 > barCount then
        table.remove(list2, 1)
      end
      local peak = arg or 1
      for index, item in ipairs(list2) do
        peak = math.max(peak, item)
      end
      local offset = barCount - #list2
      for index, item in ipairs(list) do
        local entry = list2[index - offset]
        local flag = index == barCount
        local amount = entry and math.max(entry / peak, 0.08) or 0
        tween(
          item,
          {
            Size = UDim2.new(1 / barCount, -2, amount, entry and 0 or 2),
            BackgroundColor3 = (flag and arg2) or (entry and Theme.Muted or Theme.Surface3),
            BackgroundTransparency = flag and 0 or (entry and 0.6 or 0),
          },
          0,
          Enum.EasingStyle.Quint
        )
      end
    end
    return label, animate
  end
  -- Window:_homeFigure(parent, order, text): (internal) Home figure.
  function Window:_homeFigure(parent, order, text)
    local frame =
      create('Frame', { BackgroundTransparency = 1, LayoutOrder = order, Parent = parent })
    local label = createLabel({
      Size = UDim2.new(1, -8, 0, 20),
      Text = '\226\128\166',
      TextSize = 15,
      FontFace = Fonts.Bold,
      RichText = true,
      Parent = frame,
    })
    createLabel({
      Position = UDim2.fromOffset(0, 21),
      Size = UDim2.new(1, -8, 0, 14),
      Text = string.upper(text),
      TextSize = 10,
      TextColor3 = Theme.Muted,
      Parent = frame,
    })
    return label
  end
  -- Window:_homeAction(parent, order, icon, text, callback): (internal) Home action.
  function Window:_homeAction(parent, order, icon, text, callback)
    local button = create(
      'TextButton',
      {
        BackgroundColor3 = Theme.Surface3,
        BackgroundTransparency = 0.5,
        BorderSizePixel = 0,
        Text = '',
        AutoButtonColor = false,
        ClipsDescendants = true,
        LayoutOrder = order,
        Parent = parent,
      }
    )
    addCorner(button, UDim.new(0, 8))
    local stroke = addStroke(button)
    local image = create(
      'ImageLabel',
      {
        AnchorPoint = Vector2.new(0.5, 0),
        Position = UDim2.new(0.5, 0, 0, 11),
        Size = UDim2.fromOffset(16, 16),
        BackgroundTransparency = 1,
        ImageColor3 = Theme.Text,
        ScaleType = Enum.ScaleType.Fit,
        Parent = button,
      }
    )
    setIcon(image, icon)
    createLabel({
      Position = UDim2.new(0, 4, 0, 32),
      Size = UDim2.new(1, -8, 0, 14),
      Text = text,
      TextSize = 11,
      TextColor3 = Theme.Muted,
      TextXAlignment = Enum.TextXAlignment.Center,
      Parent = button,
    })
    button.MouseEnter:Connect(function()
      tween(button, { BackgroundTransparency = 0 }, 0.15, Enum.EasingStyle.Quint)
      tween(stroke, { Color = Theme.StrokeHover }, 0.15)
      tween(image, { ImageColor3 = Theme.Accent }, 0.15)
    end)
    button.MouseLeave:Connect(function()
      tween(button, { BackgroundTransparency = 0.5 }, 0.25, Enum.EasingStyle.Quint)
      tween(stroke, { Color = Theme.Stroke }, 0.25)
      tween(image, { ImageColor3 = Theme.Text }, 0.25)
    end)
    button.MouseButton1Click:Connect(function()
      playRipple(button)
      safeCall(callback)
    end)
    return button
  end
  -- Window:_homeGame(parent, order): (internal) Home game.
  function Window:_homeGame(parent, order)
    local card = self:_homeCard(parent, order)
    local frame = create(
      'Frame',
      { Size = UDim2.new(1, 0, 0, 46), BackgroundTransparency = 1, LayoutOrder = 1, Parent = card }
    )
    local image = create(
      'ImageLabel',
      {
        Size = UDim2.fromOffset(44, 44),
        BackgroundColor3 = Theme.Surface3,
        BorderSizePixel = 0,
        Image = 'rbxthumb://type=GameIcon&id=' .. tostring(game.GameId) .. '&w=150&h=150',
        Parent = frame,
      }
    )
    addCorner(image, UDim.new(0, 10))
    addStroke(image)
    local label = createLabel({
      Position = UDim2.fromOffset(56, 3),
      Size = UDim2.new(1, -56, 0, 20),
      Text = 'Loading',
      TextSize = 15,
      FontFace = Fonts.Bold,
      Parent = frame,
    })
    local label2 = createLabel({
      Position = UDim2.fromOffset(56, 24),
      Size = UDim2.new(1, -56, 0, 16),
      Text = '',
      TextSize = 12,
      FontFace = Fonts.Regular,
      TextColor3 = Theme.Muted,
      Parent = frame,
    })
    local current = nil
    task.spawn(function()
      local placeInfo2 = getPlaceInfo()
      label.Text = placeInfo2 and placeInfo2.Name or getGameName()
      current = placeInfo2 and type(placeInfo2.Creator) == 'table' and placeInfo2.Creator.Name
        or nil
    end)
    local frame2 = create(
      'Frame',
      {
        Size = UDim2.new(1, 0, 0, 0),
        AutomaticSize = Enum.AutomaticSize.Y,
        BackgroundTransparency = 1,
        LayoutOrder = 2,
        Parent = card,
      }
    )
    addPadding(frame2, 0, 0, 12, 0)
    create(
      'UIGridLayout',
      {
        CellPadding = UDim2.fromOffset(6, 6),
        CellSize = UDim2.new(0.25, -5, 0, 54),
        SortOrder = Enum.SortOrder.LayoutOrder,
        Parent = frame2,
      }
    )
    self:_homeAction(frame2, 1, 'refresh-cw', 'Rejoin', function()
      self:Rejoin()
    end)
    self:_homeAction(frame2, 2, 'shuffle', 'Hop', function()
      self:ServerHop()
    end)
    self:_homeAction(frame2, 3, 'users', 'Lowest', function()
      self:JoinLowestServer()
    end)
    self:_homeAction(frame2, 4, 'copy', 'Job ID', function()
      self:CopyToClipboard(game.JobId, 'Job ID')
    end)
    createLabel({
      Size = UDim2.new(1, 0, 0, 26),
      Text = 'Job ' .. shortenId(game.JobId) .. '  \194\183  Place ' .. tostring(game.PlaceId),
      TextSize = 11,
      FontFace = Fonts.Regular,
      TextColor3 = Theme.Muted,
      TextYAlignment = Enum.TextYAlignment.Bottom,
      LayoutOrder = 3,
      Parent = card,
    })
    return function()
      local text = #Players:GetPlayers() .. '/' .. Players.MaxPlayers .. ' players'
      label2.Text = current and ('by ' .. current .. '  \194\183  ' .. text) or text
    end
  end
  -- Window:_homeLink(parent, order, icon, title, desc, icon2, callback): (internal) Home link.
  function Window:_homeLink(parent, order, icon, title, desc, icon2, callback)
    local frame = create(
      'Frame',
      { Size = UDim2.new(1, 0, 0, 46), BackgroundTransparency = 1, LayoutOrder = order, Parent = parent }
    )
    create(
      'Frame',
      {
        Name = 'Rule',
        Size = UDim2.new(1, 0, 0, 1),
        BackgroundColor3 = Theme.Stroke,
        BorderSizePixel = 0,
        Parent = frame,
      }
    )
    local iconHolder = createIcon(frame, icon, Theme.Accent, UDim2.new(0, 0, 0.5, 0))
    iconHolder.Size = UDim2.fromOffset(16, 16)
    local label = createLabel({
      Position = UDim2.fromOffset(28, 6),
      Size = UDim2.new(1, -68, 0, 18),
      Text = title,
      TextSize = 13,
      Parent = frame,
    })
    local label2 = createLabel({
      Position = UDim2.fromOffset(28, 24),
      Size = UDim2.new(1, -68, 0, 15),
      Text = desc,
      TextSize = 12,
      FontFace = Fonts.Regular,
      TextColor3 = Theme.Muted,
      Parent = frame,
    })
    local button = create(
      'TextButton',
      {
        AnchorPoint = Vector2.new(1, 0.5),
        Position = UDim2.new(1, 0, 0.5, 0),
        Size = UDim2.fromOffset(30, 30),
        BackgroundColor3 = Theme.Surface3,
        BackgroundTransparency = 0.5,
        BorderSizePixel = 0,
        Text = '',
        AutoButtonColor = false,
        Parent = frame,
      }
    )
    addCorner(button, UDim.new(0, 8))
    local stroke = addStroke(button)
    local image = create(
      'ImageLabel',
      {
        AnchorPoint = Vector2.new(0.5, 0.5),
        Position = UDim2.fromScale(0.5, 0.5),
        Size = UDim2.fromOffset(14, 14),
        BackgroundTransparency = 1,
        ImageColor3 = Theme.Muted,
        ScaleType = Enum.ScaleType.Fit,
        Parent = button,
      }
    )
    setIcon(image, icon2)
    button.MouseEnter:Connect(function()
      tween(button, { BackgroundTransparency = 0 }, 0.15, Enum.EasingStyle.Quint)
      tween(stroke, { Color = Theme.StrokeHover }, 0.15)
      tween(image, { ImageColor3 = Theme.Accent }, 0.15)
    end)
    button.MouseLeave:Connect(function()
      tween(button, { BackgroundTransparency = 0.5 }, 0.25, Enum.EasingStyle.Quint)
      tween(stroke, { Color = Theme.Stroke }, 0.25)
      tween(image, { ImageColor3 = Theme.Muted }, 0.25)
    end)
    button.MouseButton1Click:Connect(function()
      safeCall(callback)
    end)
    return frame, label, label2
  end
  -- Window:_homeLinks(parent, links, order): (internal) Home links.
  function Window:_homeLinks(parent, links, order)
    local list = {}
    if links.Discord then
      table.insert(
        list,
        {
          Icon = links.DiscordIcon or 'message-circle',
          Title = links.DiscordTitle or 'Community',
          Text = links.Discord,
        }
      )
    end
    if links.Website then
      table.insert(
        list,
        { Icon = links.WebsiteIcon or 'globe', Title = links.WebsiteTitle or 'Website', Text = links.Website }
      )
    end
    for index, item in ipairs(links.Links or {}) do
      table.insert(list, item)
    end
    local features = links.Features
    if #list == 0 and features == false then
      return nil, function() end
    end
    local card = self:_homeCard(parent, order)
    self:_homeCaption(card, 'Links', 0)
    for index, item in ipairs(list) do
      local flag = type(item.Callback) == 'function'
      self:_homeLink(
        card,
        index,
        item.Icon or 'link',
        item.Title or '',
        item.Text or '',
        flag and 'arrow-up-right' or 'copy',
        function()
          if not self:_allow(nil, false, item.Locked) then return end
          if flag then
            safeCall(item.Callback)
          else
            self:CopyToClipboard(item.Copy or item.Text, item.Title)
          end
        end
      )
    end
    local callback = function() end
    if features ~= false then
      if type(features) == 'table' then
        self._featuresTitle = features.Title
        self._features = features.List or (#features > 0 and features or nil)
      end
      local _, _, instance = self:_homeLink(
        card,
        100,
        type(features) == 'table' and features.Icon or 'list-checks',
        type(features) == 'table' and features.Title or 'Feature list',
        '',
        'chevron-right',
        function()
          self:ShowFeatures()
        end
      )
      local revision = -1
      callback = function()
        if revision == self._featureRevision then return end
        revision = self._featureRevision
        local desc = type(features) == 'table' and features.Desc
        instance.Text = desc or (self:_featureSummary())
      end
      task.defer(callback)
    end
    local current = nil
    for index, child in ipairs(card:GetChildren()) do
      if
        child:IsA('Frame')
        and child:FindFirstChild('Rule')
        and (not current or child.LayoutOrder < current.LayoutOrder)
      then
        current = child
      end
    end
    if current then
      current.Rule.Visible = false
    end
    return card, callback
  end
  -- Window:_homeExecutor(parent, options, order): (internal) Home executor.
  function Window:_homeExecutor(parent, options, order)
    local frame = create(
      'Frame',
      { Size = UDim2.new(1, 0, 0, 26), BackgroundTransparency = 1, LayoutOrder = order, Parent = parent }
    )
    local current, current2, current3 = isExecutorSupported(options)
    local frame2 = create(
      'Frame',
      {
        AnchorPoint = Vector2.new(0, 0.5),
        Position = UDim2.new(0, 4, 0.5, 0),
        Size = UDim2.fromOffset(7, 7),
        BackgroundColor3 = current2 and Theme.Success or Theme.Warning,
        BorderSizePixel = 0,
        Parent = frame,
      }
    )
    addCorner(frame2, UDim.new(1, 0))
    local frame3 = create(
      'Frame',
      {
        Position = UDim2.fromOffset(18, 0),
        Size = UDim2.new(1, -170, 1, 0),
        BackgroundTransparency = 1,
        ClipsDescendants = true,
        Parent = frame,
      }
    )
    create(
      'UIListLayout',
      {
        FillDirection = Enum.FillDirection.Horizontal,
        VerticalAlignment = Enum.VerticalAlignment.Center,
        SortOrder = Enum.SortOrder.LayoutOrder,
        Padding = UDim.new(0, 8),
        Parent = frame3,
      }
    )
    createLabel({
      Size = UDim2.new(0, 0, 1, 0),
      AutomaticSize = Enum.AutomaticSize.X,
      Text = current,
      TextSize = 12,
      TextTruncate = Enum.TextTruncate.None,
      LayoutOrder = 1,
      Parent = frame3,
    })
    createLabel({
      Size = UDim2.new(0, 0, 1, 0),
      AutomaticSize = Enum.AutomaticSize.X,
      Text = current3,
      TextSize = 12,
      FontFace = Fonts.Regular,
      TextColor3 = current2 and Theme.Muted or Theme.Warning,
      TextTruncate = Enum.TextTruncate.None,
      LayoutOrder = 2,
      Parent = frame3,
    })
    local frame4 = create(
      'Frame',
      {
        AnchorPoint = Vector2.new(1, 0.5),
        Position = UDim2.new(1, -2, 0.5, 0),
        Size = UDim2.fromOffset(0, 22),
        AutomaticSize = Enum.AutomaticSize.X,
        BackgroundTransparency = 1,
        Parent = frame,
      }
    )
    create(
      'UIListLayout',
      {
        FillDirection = Enum.FillDirection.Horizontal,
        VerticalAlignment = Enum.VerticalAlignment.Center,
        SortOrder = Enum.SortOrder.LayoutOrder,
        Padding = UDim.new(0, 6),
        Parent = frame4,
      }
    )
    createLabel({
      Size = UDim2.new(0, 0, 1, 0),
      AutomaticSize = Enum.AutomaticSize.X,
      Text = isTouchDevice and 'Tap the pill or' or 'Hide with',
      TextSize = 12,
      FontFace = Fonts.Regular,
      TextColor3 = Theme.Muted,
      TextTruncate = Enum.TextTruncate.None,
      LayoutOrder = 1,
      Parent = frame4,
    })
    local frame5 = create(
      'Frame',
      {
        Size = UDim2.fromOffset(0, 20),
        AutomaticSize = Enum.AutomaticSize.X,
        BackgroundColor3 = Theme.Surface3,
        BorderSizePixel = 0,
        LayoutOrder = 2,
        Parent = frame4,
      }
    )
    addCorner(frame5, UDim.new(0, 5))
    addStroke(frame5)
    addPadding(frame5, 6, 6)
    self._keyChipLabel = createLabel({
      Size = UDim2.new(0, 0, 1, 0),
      AutomaticSize = Enum.AutomaticSize.X,
      Text = keyName(self.Keybind),
      TextSize = 11,
      FontFace = Fonts.Bold,
      TextTruncate = Enum.TextTruncate.None,
      Parent = frame5,
    })
  end
  Window._featureKinds = {
    Toggle = true,
    Slider = true,
    Dropdown = true,
    Input = true,
    Keybind = true,
    ColorPicker = true,
    Stepper = true,
    Button = true,
    ButtonRow = true,
    OrderList = true,
  }
  -- Window:_featureGroups(): (internal) Feature groups.
  function Window:_featureGroups()
    local list, data = {}, {}
    for index, tab in ipairs(self.Tabs) do
      if tab ~= self.Home and tab._userVisible ~= false then
        local state = { Name = tab.Name, Icon = tab._iconName, Items = {} }
        for index2, item in ipairs(tab._subTabs or { tab }) do
          local current = item._isSubTab and item or nil
          local function addFeature(name, control, arg, arg2)
            if type(name) ~= 'string' or name == '' then
              return
            end
            local state2 = {
              Name = name,
              Kind = control._type == 'ButtonRow' and 'Button' or control._type,
              Path = arg2,
              Result = { Tab = tab, Sub = current, Target = control, Group = arg },
            }
            table.insert(state.Items, state2)
            data[string.lower(name)] = data[string.lower(name)] or state2
          end
          local function refresh(arg, arg2, arg3)
            if
              arg._destroyed
              or not self._featureKinds[arg._type]
              or (arg._isShown and not arg:_isShown())
            then
              return
            end
            if arg._type == 'ButtonRow' and arg.Buttons then
              for index3, button in ipairs(arg.Buttons) do
                addFeature(button.Label.Text, arg, arg2, arg3)
              end
            else
              addFeature(arg._searchName, arg, arg2, arg3)
            end
          end
          if not item._noSearch then
            for index3, item2 in ipairs(item._items or {}) do
              refresh(item2, nil, current and current.Name or nil)
            end
            for index3, item2 in ipairs(item._groupboxes or {}) do
              if item2._userVisible ~= false and not item2._manager then
                for index4, entry in ipairs(item2._items) do
                  refresh(
                    entry,
                    item2,
                    current and (current.Name .. '  \226\128\186  ' .. item2.Name) or item2.Name
                  )
                end
              end
            end
          end
        end
        if #state.Items > 0 then
          table.insert(list, state)
        end
      end
    end
    local features = self._features
    if type(features) ~= 'table' then
      return list
    end
    local function normalizeFeature(options)
      if type(options) ~= 'table' then
        options = { Name = options }
      end
      local text = tostring(options.Name or options.Title or options[1] or '')
      local entry = data[string.lower(text)]
      return {
        Name = text,
        Desc = options.Desc or options.Description,
        Tag = options.Tag,
        Icon = options.Icon,
        Kind = entry and entry.Kind,
        Path = entry and entry.Path,
        Result = entry and entry.Result,
        Callback = options.Callback,
        _lock = options.Locked,
      }
    end
    local list2, current = {}, nil
    for index, feature in ipairs(features) do
      if type(feature) == 'table' and type(feature.Items) == 'table' then
        local state = {
          Name = tostring(feature.Name or feature.Title or 'Features'),
          Icon = feature.Icon,
          Items = {},
        }
        for index2, entry in ipairs(feature.Items) do
          table.insert(state.Items, normalizeFeature(entry))
        end
        table.insert(list2, state)
      else
        if not current then
          current = { Name = self._featuresTitle or 'Features', Items = {} }
          table.insert(list2, current)
        end
        table.insert(current.Items, normalizeFeature(feature))
      end
    end
    return list2
  end
  -- Window:_featureSummary(): (internal) Feature summary.
  function Window:_featureSummary()
    local groups = self:_featureGroups()
    local counter = 0
    for index, currentItem in ipairs(groups) do
      counter = counter + (#currentItem.Items)
    end
    local text = counter .. (counter == 1 and ' feature' or ' features')
    if type(self._features) ~= 'table' and #groups > 0 then
      text = text .. (' across ' .. #groups .. (#groups == 1 and ' tab' or ' tabs'))
    end
    return text, groups, counter
  end
  -- Window:ShowFeatures(): Show features.
  function Window:ShowFeatures()
    if self._dialog then
      self._dialog.Close()
    end
    local current, current2, current3 = self:_featureSummary()
    local inset = 16
    local buttonHeight = isTouchDevice and 44 or 38
    local body = self.Body
    local button = create(
      'TextButton',
      {
        Size = UDim2.fromScale(1, 1),
        BackgroundColor3 = Color3.new(0, 0, 0),
        BackgroundTransparency = 1,
        Text = '',
        AutoButtonColor = false,
        ZIndex = 40,
        Parent = body,
      }
    )
    local group = create(
      'CanvasGroup',
      {
        AnchorPoint = Vector2.new(0.5, 0.5),
        Position = UDim2.new(0.5, 0, 0.5, 10),
        Size = UDim2.fromOffset(420, 460),
        BackgroundColor3 = Theme.Background,
        BorderSizePixel = 0,
        GroupTransparency = 1,
        Active = true,
        Parent = button,
      }
    )
    addCorner(group, UDim.new(0, 12))
    local stroke = addStroke(group, Theme.Stroke, 1)
    local scale = create('UIScale', { Scale = 0.94, Parent = group })
    local function onSignal()
      local scale2 = self.Scale.Scale
      local size = body.AbsoluteSize / scale2
      group.Size = UDim2.fromOffset(math.min(440, size.X - 24), math.min(480, size.Y - 24))
    end
    onSignal()
    local connection = body:GetPropertyChangedSignal('AbsoluteSize'):Connect(onSignal)
    local iconHolder =
      createIcon(group, 'list-checks', Theme.Accent, UDim2.new(0, inset, 0, inset + 10))
    iconHolder.Size = UDim2.fromOffset(18, 18)
    createLabel({
      Position = UDim2.fromOffset(inset + 28, inset),
      Size = UDim2.new(1, -(inset * 2 + 28 + 36), 0, 18),
      Text = self._featuresTitle or 'Features',
      TextSize = 15,
      Parent = group,
    })
    createLabel({
      Position = UDim2.fromOffset(inset + 28, inset + 19),
      Size = UDim2.new(1, -(inset * 2 + 28 + 36), 0, 14),
      Text = current,
      TextSize = 12,
      FontFace = Fonts.Regular,
      TextColor3 = Theme.Muted,
      Parent = group,
    })
    local button2 = create(
      'TextButton',
      {
        AnchorPoint = Vector2.new(1, 0),
        Position = UDim2.new(1, -(inset - 6), 0, inset - 6),
        Size = isTouchDevice and UDim2.fromOffset(40, 40) or UDim2.fromOffset(32, 32),
        BackgroundColor3 = Theme.Surface3,
        BackgroundTransparency = 1,
        Text = '',
        AutoButtonColor = false,
        Parent = group,
      }
    )
    addCorner(button2, UDim.new(0, 8))
    local image = create(
      'ImageLabel',
      {
        AnchorPoint = Vector2.new(0.5, 0.5),
        Position = UDim2.fromScale(0.5, 0.5),
        Size = UDim2.fromOffset(16, 16),
        BackgroundTransparency = 1,
        ImageColor3 = Theme.Muted,
        ScaleType = Enum.ScaleType.Fit,
        Parent = button2,
      }
    )
    setIcon(image, 'x')
    if image.Image == '' then
      Util.dispose(image)
      createLabel({
        Size = UDim2.fromScale(1, 1),
        Text = '\195\151',
        TextSize = 20,
        TextColor3 = Theme.Muted,
        TextXAlignment = Enum.TextXAlignment.Center,
        Parent = button2,
      })
    end
    button2.MouseEnter:Connect(function()
      tween(button2, { BackgroundTransparency = 0.5 }, 0.12)
    end)
    button2.MouseLeave:Connect(function()
      tween(button2, { BackgroundTransparency = 1 }, 0.2)
    end)
    local counter = inset + 44
    local frame = create(
      'Frame',
      {
        Position = UDim2.fromOffset(inset, counter),
        Size = UDim2.new(1, -inset * 2, 0, isTouchDevice and 36 or 32),
        BackgroundColor3 = Theme.Surface,
        BorderSizePixel = 0,
        Parent = group,
      }
    )
    addCorner(frame, UDim.new(0, 7))
    local stroke2 = addStroke(frame)
    local _, icon = createIcon(frame, 'search', Theme.Muted, UDim2.new(0, 10, 0.5, 0))
    icon.Parent.Size = UDim2.fromOffset(14, 14)
    local textBox = create(
      'TextBox',
      {
        Position = UDim2.fromOffset(32, 0),
        Size = UDim2.new(1, -40, 1, 0),
        BackgroundTransparency = 1,
        Text = '',
        PlaceholderText = 'Search features',
        PlaceholderColor3 = Theme.Muted,
        TextColor3 = Theme.Text,
        TextSize = 13,
        FontFace = Fonts.Regular,
        TextXAlignment = Enum.TextXAlignment.Left,
        TextTruncate = Enum.TextTruncate.AtEnd,
        ClearTextOnFocus = false,
        Parent = frame,
      }
    )
    textBox.Focused:Connect(function()
      tween(stroke2, { Color = Theme.StrokeHover }, 0.15)
      tween(icon, { ImageColor3 = Theme.Accent }, 0.15)
    end)
    textBox.FocusLost:Connect(function()
      tween(stroke2, { Color = Theme.Stroke }, 0.2)
      tween(icon, { ImageColor3 = Theme.Muted }, 0.2)
    end)
    counter = counter + ((isTouchDevice and 36 or 32) + 10)
    local scroll = create(
      'ScrollingFrame',
      {
        Position = UDim2.fromOffset(inset, counter),
        Size = UDim2.new(1, -inset * 2 + 6, 1, -(counter + inset - 4)),
        BackgroundTransparency = 1,
        BorderSizePixel = 0,
        ScrollBarThickness = isTouchDevice and 4 or 3,
        ScrollBarImageColor3 = Theme.Accent,
        ScrollBarImageTransparency = 0.4,
        ScrollingDirection = Enum.ScrollingDirection.Y,
        CanvasSize = UDim2.new(),
        Parent = group,
      }
    )
    local frame2 = create(
      'Frame',
      {
        Size = UDim2.new(1, -10, 0, 0),
        AutomaticSize = Enum.AutomaticSize.Y,
        BackgroundTransparency = 1,
        Parent = scroll,
      }
    )
    local layout = create(
      'UIListLayout',
      { SortOrder = Enum.SortOrder.LayoutOrder, Padding = UDim.new(0, 2), Parent = frame2 }
    )
    layout:GetPropertyChangedSignal('AbsoluteContentSize'):Connect(function()
      scroll.CanvasSize = UDim2.fromOffset(0, layout.AbsoluteContentSize.Y / self.Scale.Scale + 4)
    end)
    local label = createLabel({
      Size = UDim2.new(1, 0, 0, 60),
      Text = current3 == 0 and 'No features yet' or 'No matches',
      TextSize = 13,
      FontFace = Fonts.Regular,
      TextColor3 = Theme.Muted,
      TextXAlignment = Enum.TextXAlignment.Center,
      LayoutOrder = 0,
      Visible = current3 == 0,
      Parent = frame2,
    })
    local state = { _featureList = true }
    local flag = false
    local current4 = nil
    function state.Close()
      if flag then
        return
      end
      flag = true
      if self._dialog == state then
        self._dialog = nil
      end
      connection:Disconnect()
      if current4 then
        task.defer(current4)
      end
      if textBox:IsFocused() then
        textBox:ReleaseFocus()
      end
      tween(button, { BackgroundTransparency = 1 }, 0.18)
      tween(
        group,
        { Position = UDim2.new(0.5, 0, 0.5, 8), GroupTransparency = 1 },
        0.18,
        Enum.EasingStyle.Quint
      )
      tween(scale, { Scale = 0.96 }, 0.18, Enum.EasingStyle.Quint)
      tween(stroke, { Transparency = 1 }, 0.12)
      task.delay(0.2, function()
        Util.dispose(button)
      end)
    end
    local list = {}
    local counter2 = 0
    for index, currentItem in ipairs(current2) do
      counter2 = counter2 + (1)
      local frame3 = create(
        'Frame',
        { Size = UDim2.new(1, 0, 0, 30), BackgroundTransparency = 1, LayoutOrder = counter2, Parent = frame2 }
      )
      local iconHolder3 =
        createIcon(frame3, currentItem.Icon or 'layout-grid', Theme.Accent, UDim2.new(0, 2, 0, 18))
      iconHolder3.Size = UDim2.fromOffset(14, 14)
      createLabel({
        Position = UDim2.fromOffset(24, 10),
        Size = UDim2.new(1, -70, 0, 16),
        Text = string.upper(currentItem.Name),
        TextSize = 11,
        TextColor3 = Theme.Muted,
        Parent = frame3,
      })
      local label2 = createLabel({
        AnchorPoint = Vector2.new(1, 0),
        Position = UDim2.new(1, -4, 0, 10),
        Size = UDim2.new(0, 40, 0, 16),
        Text = tostring(#currentItem.Items),
        TextSize = 11,
        TextColor3 = Theme.Muted,
        TextXAlignment = Enum.TextXAlignment.Right,
        Parent = frame3,
      })
      local state2 = { Header = frame3, Count = label2, Rows = {} }
      for index2, entry in ipairs(currentItem.Items) do
        counter2 = counter2 + (1)
        local target = entry.Result and (entry.Result.Target or entry.Result.Sub or entry.Result.Tab)
        if not self:_allow(target, true, entry._lock) then entry.Tag = 'Locked' end
        local desc = entry.Desc or entry.Path
        local flag2 = entry.Result ~= nil or type(entry.Callback) == 'function'
        local button3 = create(
          'TextButton',
          {
            Size = UDim2.new(1, 0, 0, desc and buttonHeight + 4 or buttonHeight - 4),
            BackgroundColor3 = Theme.Surface2,
            BackgroundTransparency = 1,
            BorderSizePixel = 0,
            Text = '',
            AutoButtonColor = false,
            LayoutOrder = counter2,
            Parent = frame2,
          }
        )
        addCorner(button3, UDim.new(0, 8))
        local iconHolder4 = createIcon(
          button3,
          entry.Icon or self._searchIcons[entry.Kind] or 'check',
          Theme.Muted,
          UDim2.new(0, 10, 0.5, 0)
        )
        iconHolder4.Size = UDim2.fromOffset(14, 14)
        local rightInset = 12 + (flag2 and 22 or 0)
        local frame4
        if entry.Tag then
          frame4 = create(
            'Frame',
            {
              AnchorPoint = Vector2.new(1, 0.5),
              Position = UDim2.new(1, -(flag2 and 30 or 10), 0.5, 0),
              Size = UDim2.fromOffset(0, 20),
              AutomaticSize = Enum.AutomaticSize.X,
              BackgroundColor3 = Theme.Accent,
              BackgroundTransparency = 0.85,
              BorderSizePixel = 0,
              Parent = button3,
            }
          )
          addCorner(frame4, UDim.new(0, 5))
          addPadding(frame4, 7, 7)
          createLabel({
            Size = UDim2.new(0, 0, 1, 0),
            AutomaticSize = Enum.AutomaticSize.X,
            Text = tostring(entry.Tag),
            TextSize = 11,
            TextColor3 = Theme.Accent,
            TextTruncate = Enum.TextTruncate.None,
            Parent = frame4,
          })
        end
        local label3 = createLabel({
          Position = UDim2.fromOffset(34, desc and 5 or 0),
          Size = UDim2.new(1, -(34 + rightInset), 0, desc and 18 or buttonHeight - 4),
          Text = entry.Name,
          TextSize = 13,
          Parent = button3,
        })
        local label4
        if desc then
          label4 = createLabel({
            Position = UDim2.fromOffset(34, 23),
            Size = UDim2.new(1, -(34 + rightInset), 0, 14),
            Text = desc,
            TextSize = 11,
            FontFace = Fonts.Regular,
            TextColor3 = Theme.Muted,
            Parent = button3,
          })
        end
        if frame4 then
          local function onSignal2()
            local size = 34 + rightInset + frame4.AbsoluteSize.X / self.Scale.Scale + 8
            label3.Size = UDim2.new(1, -size, 0, label3.Size.Y.Offset)
            if label4 then
              label4.Size = UDim2.new(1, -size, 0, 14)
            end
          end
          frame4:GetPropertyChangedSignal('AbsoluteSize'):Connect(onSignal2)
          task.defer(onSignal2)
        end
        if flag2 then
          local image2 = create(
            'ImageLabel',
            {
              AnchorPoint = Vector2.new(1, 0.5),
              Position = UDim2.new(1, -10, 0.5, 0),
              Size = UDim2.fromOffset(14, 14),
              BackgroundTransparency = 1,
              ImageColor3 = Theme.Muted,
              ImageTransparency = 0.4,
              ScaleType = Enum.ScaleType.Fit,
              Parent = button3,
            }
          )
          setIcon(image2, 'arrow-up-right')
        end
        local isTap = createTapGuard(button3, function()
          return scroll
        end)
        button3.MouseEnter:Connect(function()
          if not isTouchInput() then
            tween(button3, { BackgroundTransparency = 0.3 }, 0.12)
          end
        end)
        button3.MouseLeave:Connect(function()
          tween(button3, { BackgroundTransparency = 1 }, 0.2)
        end)
        button3.MouseButton1Click:Connect(function()
          if not flag2 or not isTap() then
            return
          end
          if not self:_allow(target, false, entry._lock) then return end
          state.Close()
          if entry.Result then
            self:_revealResult(entry.Result)
          end
          safeCall(entry.Callback)
        end)
        table.insert(
          state2.Rows,
          { Frame = button3, Key = string.lower(entry.Name .. ' ' .. (desc or '')) }
        )
      end
      table.insert(list, state2)
    end
    textBox:GetPropertyChangedSignal('Text'):Connect(function()
      local text = string.lower(textBox.Text)
      local flag2 = false
      for index, item in ipairs(list) do
        local counter3 = 0
        for index2, row in ipairs(item.Rows) do
          local flag3 = text == '' or string.find(row.Key, text, 1, true) ~= nil
          row.Frame.Visible = flag3
          if flag3 then
            counter3 = counter3 + (1)
          end
        end
        item.Header.Visible = counter3 > 0
        item.Count.Text = tostring(counter3)
        flag2 = flag2 or counter3 > 0
      end
      label.Visible = not flag2
      scroll.CanvasPosition = Vector2.zero
    end)
    button2.MouseButton1Click:Connect(state.Close)
    button.MouseButton1Click:Connect(state.Close)
    current4 = self:_listen('Began', function(input)
      if input.KeyCode == Enum.KeyCode.Escape then
        state.Close()
      end
    end)
    self._dialog = state
    tween(button, { BackgroundTransparency = 0.45 }, 0.25)
    tween(
      group,
      { Position = UDim2.fromScale(0.5, 0.5), GroupTransparency = 0 },
      0.3,
      Enum.EasingStyle.Quint
    )
    tween(scale, { Scale = 1 }, 0.4, Enum.EasingStyle.Back)
    return state
  end
  -- Window:_homeStats(parent, options, order, _unused): (internal) Home stats.
  -- Only request frame timing for the currently visible stats panel.
  function Util.fpsMeter()
    local function read() return Stats.FrameTime end
    return function(active)
      if not active then return 0 end
      local ok, seconds = pcall(read)
      if ok and type(seconds) == 'number' and seconds > 0 then
        return math.floor(1 / seconds + 0.5)
      end
      return 0
    end
  end
  function Window:_homeStats(parent, options, order, _unused)
    local stats = type(options.Stats) == 'table' and options.Stats or { 'Players', 'Execs', 'Session', 'FPS', 'Ping' }
    local card = self:_homeCard(parent, order)
    local frame = create(
      'Frame',
      { Size = UDim2.new(1, 0, 0, 76), BackgroundTransparency = 1, LayoutOrder = 1, Parent = card }
    )
    create(
      'UIGridLayout',
      {
        CellPadding = UDim2.fromOffset(24, 0),
        CellSize = UDim2.new(0.5, -12, 0, 76),
        SortOrder = Enum.SortOrder.LayoutOrder,
        Parent = frame,
      }
    )
    local frame2 = create(
      'Frame',
      {
        Size = UDim2.new(1, 0, 0, 1),
        BackgroundColor3 = Theme.Stroke,
        BorderSizePixel = 0,
        LayoutOrder = 2,
        Parent = card,
      }
    )
    local frame3 = create(
      'Frame',
      {
        Size = UDim2.new(1, 0, 0, 0),
        AutomaticSize = Enum.AutomaticSize.Y,
        BackgroundTransparency = 1,
        LayoutOrder = 3,
        Parent = card,
      }
    )
    addPadding(frame3, 0, 0, 12, 0)
    local grid = create(
      'UIGridLayout',
      {
        CellPadding = UDim2.fromOffset(0, 8),
        CellSize = UDim2.new(0.25, 0, 0, 36),
        SortOrder = Enum.SortOrder.LayoutOrder,
        Parent = frame3,
      }
    )
    local state, state2 = {}, {}
    local counter, counter2 = 0, 0
    for index, stat in ipairs(stats) do
      local entry = statDefinitions[stat]
      if entry and not state[stat] then
        if stat == 'FPS' or stat == 'Ping' then
          counter = counter + (1)
          state[stat], state2[stat] =
            self:_homeGraph(frame, index, entry[1], entry[2], stat == 'FPS' and 60 or 100)
        else
          counter2 = counter2 + (1)
          state[stat] = self:_homeFigure(frame3, index, entry[2])
        end
      end
    end
    frame.Visible = counter > 0
    frame3.Visible = counter2 > 0
    frame2.Visible = counter > 0 and counter2 > 0
    if counter == 0 then
      addPadding(frame3, 0, 0, 0, 0)
    end
    local function onSignal()
      local size = frame3.AbsoluteSize.X / self.Scale.Scale
      local amount = math.clamp(counter2, 1, size >= 440 and 5 or 3)
      grid.CellSize = UDim2.new(1 / amount, 0, 0, 36)
    end
    frame3:GetPropertyChangedSignal('AbsoluteSize'):Connect(onSignal)
    task.defer(onSignal)
    if state.Executor then
      state.Executor.Text = getExecutorName()
    end
    if state.Game then
      state.Game.Text = 'Loading'
      task.spawn(function()
        state.Game.Text = getGameName()
      end)
    end
    if state.Region then
      state.Region.Text = 'Loading'
      fetchPublicIpInfo(function(region)
        state.Region.Text = region
      end)
    end
    if state.Execs then
      local executionCount = readExecutionCount(options.StatsFolder or self.ConfigFolder)
      state.Execs.Text = executionCount and tostring(executionCount) or '\226\128\148'
    end
    if state.Friends then
      local data = {}
      local function task2()
        local counter3 = 0
        for index, item in ipairs(Players:GetPlayers()) do
          if item ~= LocalPlayer then
            local entry = data[item.UserId]
            if entry == nil then
              local ok, result = pcall(function()
                return LocalPlayer:IsFriendsWith(item.UserId)
              end)
              entry = ok and result == true
              data[item.UserId] = entry
            end
            if entry then
              counter3 = counter3 + (1)
            end
          end
        end
        state.Friends.Text = tostring(counter3)
      end
      task.spawn(task2)
      table.insert(
        self._connections,
        Players.PlayerAdded:Connect(function()
          task.spawn(task2)
        end)
      )
      table.insert(
        self._connections,
        Players.PlayerRemoving:Connect(function()
          task.defer(task2)
        end)
      )
    end
    local session = state.Session or state.Uptime
    local now = self._sessionStart
    local flag = options.StatColors ~= false
    local function animate(gui, color)
      if flag and gui.TextColor3 ~= color then
        tween(gui, { TextColor3 = color }, 0.3)
      end
    end
    return function()
      if state.FPS then
        local counter3 = self._statusFPS(true)
        state.FPS.Text = tostring(counter3)
        animate(state.FPS, Library._healthColor(counter3, 50, 30))
        state2.FPS(counter3, Library._healthColor(counter3, 50, 30))
      end
      if state.Ping then
        local ok, result = pcall(function()
          return math.floor(LocalPlayer:GetNetworkPing() * 1000)
        end)
        result = ok and result or 0
        state.Ping.Text = result .. 'ms'
        animate(state.Ping, Library._healthColor(result, 90, 180, true))
        state2.Ping(result, Library._healthColor(result, 90, 180, true))
      end
      if state.Players then
        state.Players.Text = #Players:GetPlayers() .. '/' .. Players.MaxPlayers
      end
      if session then
        session.Text = formatDuration(os.clock() - now)
      end
      if state.Time then
        local ok, clockText = pcall(os.date, options.TimeFormat or '%H:%M')
        state.Time.Text = ok and type(clockText) == 'string' and clockText or os.date('%H:%M')
      end
      if state.ServerAge then
        state.ServerAge.Text = formatDuration(workspace.DistributedGameTime)
      end
      if state.Memory then
        local ok, result = pcall(function()
          return Stats:GetTotalMemoryUsageMb()
        end)
        state.Memory.Text = ok and string.format('%d MB', result) or '\226\128\148'
        animate(state.Memory, ok and Library._healthColor(result, 1500, 3000, true) or Theme.Text)
      end
    end, function()
      self._statusFPS(false)
    end
  end
  do
    local function buildHomeContent(container, options)
      local list = container.List
      if type(options.Content) == 'string' then
        local infoCard = createInfoCard(list, 0, 1)
        infoCard.AutomaticSize = Enum.AutomaticSize.Y
        addPadding(infoCard, 16, 16, 14, 16)
        createLabel({
          Size = UDim2.new(1, 0, 0, 0),
          AutomaticSize = Enum.AutomaticSize.Y,
          Text = options.Content,
          TextSize = 13,
          FontFace = Fonts.Regular,
          TextColor3 = Theme.Muted,
          TextWrapped = true,
          TextTruncate = Enum.TextTruncate.None,
          TextYAlignment = Enum.TextYAlignment.Top,
          Parent = infoCard,
        })
      end
      if type(options.Entries) == 'table' then
        for index, entry in ipairs(options.Entries) do
          local infoCard = createInfoCard(list, 0, index + 1)
          infoCard.AutomaticSize = Enum.AutomaticSize.Y
          addPadding(infoCard, 16, 16, 14, 16)
          create(
            'UIListLayout',
            { SortOrder = Enum.SortOrder.LayoutOrder, Padding = UDim.new(0, 6), Parent = infoCard }
          )
          local frame = create(
            'Frame',
            { Size = UDim2.new(1, 0, 0, 20), BackgroundTransparency = 1, LayoutOrder = 1, Parent = infoCard }
          )
          createLabel({
            Size = UDim2.new(1, -90, 1, 0),
            Text = entry.Title or entry.Version or 'Update',
            TextSize = 15,
            Parent = frame,
          })
          if entry.Date or entry.Tag then
            local frame2 = create(
              'Frame',
              {
                AnchorPoint = Vector2.new(1, 0.5),
                Position = UDim2.new(1, 0, 0.5, 0),
                Size = UDim2.fromOffset(0, 20),
                AutomaticSize = Enum.AutomaticSize.X,
                BackgroundColor3 = Theme.Surface,
                BorderSizePixel = 0,
                Parent = frame,
              }
            )
            addCorner(frame2, UDim.new(0, 5))
            addStroke(frame2)
            addPadding(frame2, 8, 8)
            createLabel({
              Size = UDim2.new(0, 0, 1, 0),
              AutomaticSize = Enum.AutomaticSize.X,
              Text = entry.Tag or entry.Date,
              TextSize = 11,
              TextColor3 = Theme.Muted,
              TextTruncate = Enum.TextTruncate.None,
              Parent = frame2,
            })
          end
          local content = entry.Content or entry.Body
          if type(entry.Changes) == 'table' then
            content = '\226\128\162 ' .. table.concat(entry.Changes, '\n\226\128\162 ')
          end
          if content then
            createLabel({
              Size = UDim2.new(1, 0, 0, 0),
              AutomaticSize = Enum.AutomaticSize.Y,
              Text = content,
              TextSize = 13,
              FontFace = Fonts.Regular,
              TextColor3 = Theme.Muted,
              TextWrapped = true,
              TextTruncate = Enum.TextTruncate.None,
              TextYAlignment = Enum.TextYAlignment.Top,
              LayoutOrder = 2,
              Parent = infoCard,
            })
          end
        end
      end
      if type(options.Build) == 'function' then
        safeCall(options.Build, container, list)
      else
        container._noSearch = true
      end
    end
    -- Window:_buildHome(options): (internal) Build home.
    function Window:_buildHome(options)
      self._hideName = options.HideName == true
      self._hideAvatar = options.HideAvatar == true
      self:_renderIdentity(true)
      local homeTab = self:Tab({
        Name = options.Name or 'Home',
        Desc = options.Desc,
        Icon = options.Icon or 'house',
        PageTitle = options.Title or 'Home',
      })
      homeTab._order = 100
      self.Home = homeTab
      local pages = options.Pages or options.Tabs
      local page = homeTab
      if type(pages) == 'table' and #pages > 0 then
        page = homeTab:SubTab({
          Name = options.OverviewName or 'Overview',
          Icon = options.TabIcon or 'layout-grid',
        })
      end
      page._noSearch = true
      page._order = 100
      local list = page.List
      local profile = self:_homeProfile(list, options, 1)
      page._order = 1
      self:_homeSettings(page)
      page._order = 100
      local current, current2 = self:_homeStats(list, options, 10, homeTab)
      local frame = create(
        'Frame',
        {
          Size = UDim2.new(1, 0, 0, 0),
          AutomaticSize = Enum.AutomaticSize.Y,
          BackgroundTransparency = 1,
          LayoutOrder = 11,
          Parent = list,
        }
      )
      local layout = create(
        'UIListLayout',
        { SortOrder = Enum.SortOrder.LayoutOrder, Padding = UDim.new(0, 10), Parent = frame }
      )
      local function createFrame(order)
        local frame2 = create(
          'Frame',
          {
            Size = UDim2.new(1, 0, 0, 0),
            AutomaticSize = Enum.AutomaticSize.Y,
            BackgroundTransparency = 1,
            LayoutOrder = order,
            Parent = frame,
          }
        )
        create('UIListLayout', { SortOrder = Enum.SortOrder.LayoutOrder, Parent = frame2 })
        return frame2
      end
      local frame2, frame3 = createFrame(1), createFrame(2)
      local game2 = self:_homeGame(frame2, 1)
      local current3, current4 = self:_homeLinks(frame3, options, 1)
      if not current3 then
        Util.dispose(frame3)
      end
      local function onSignal()
        local flag = current3 ~= nil and frame.AbsoluteSize.X / self.Scale.Scale >= 540
        layout.FillDirection = flag and Enum.FillDirection.Horizontal or Enum.FillDirection.Vertical
        local size = flag and UDim2.new(0.5, -5, 0, 0) or UDim2.new(1, 0, 0, 0)
        frame2.Size = size
        if current3 then
          frame3.Size = size
        end
      end
      frame:GetPropertyChangedSignal('AbsoluteSize'):Connect(onSignal)
      task.defer(onSignal)
      self:_homeExecutor(list, options, 12)
      if type(pages) == 'table' then
        for index, page2 in ipairs(pages) do
          buildHomeContent(
            homeTab:SubTab({ Name = page2.Name or page2.Title or 'Page', Icon = page2.Icon }),
            page2
          )
        end
      end
      local function tickHome()
        self._homeTimer = nil
        if self._destroyed or not self._homeActive then return end
        current()
        profile()
        game2()
        current4()
        if self._homeActive and not self._destroyed then
          self._homeTimer = task.delay(1, tickHome)
        end
      end
      self._refreshHome = function()
        local active = self.Open and self._introStarted and not self.Minimized
          and self.CurrentTab == homeTab and (page == homeTab or homeTab.CurrentSubTab == page)
        if active == self._homeActive then return end
        self._homeActive = active
        Util.cancel(self, '_homeTimer')
        if active then self._homeTimer = task.defer(tickHome) else current2() end
      end
      self:_refreshHome()
      return homeTab
    end
  end

  ------------------------------------------------------------------------------
  -- TABS & NAVIGATION
  ------------------------------------------------------------------------------
  -- Window:Tab(options, icon): Adds a sidebar tab and returns its Container. Options: Name, Icon, Desc, PageTitle, EmptyText.
  function Window:Tab(options, icon)
    options = normalizeOptions(options, { Title = 'Name', Description = 'Desc' })
    if icon ~= nil and options.Icon == nil then
      options.Icon = icon
    end
    local proxy =
      setmetatable({ Name = options.Name or 'Tab', Window = self, _order = 0 }, Container)
    local button = create(
      'TextButton',
      {
        Size = UDim2.new(1, 0, 0, TAB_HEIGHT),
        BackgroundColor3 = Theme.Surface3,
        BackgroundTransparency = 1,
        Text = '',
        AutoButtonColor = false,
        LayoutOrder = #self.Tabs + 1,
        Parent = self._tabStack,
      }
    )
    addCorner(button, UDim.new(0, 7))
    local stroke = addStroke(button, Theme.Stroke, 1)
    stroke.Enabled = false
    proxy._button = button
    local flag = options.Icon ~= nil
    if flag then
      local image = create(
        'ImageLabel',
        {
          AnchorPoint = Vector2.new(0.5, 0.5),
          Position = UDim2.new(0, 20, 0.5, 0),
          Size = UDim2.fromOffset(16, 16),
          BackgroundTransparency = 1,
          ImageColor3 = Theme.Muted,
          ScaleType = Enum.ScaleType.Fit,
          Parent = button,
        }
      )
      setIcon(image, options.Icon)
      if image:GetAttribute('CustomIcon') then
        image.ImageTransparency = 0.4
      end
      proxy._icon = image
    end
    proxy._label = createLabel({
      Position = UDim2.fromOffset(flag and 38 or 14, 0),
      Size = UDim2.new(1, flag and -46 or -22, 1, 0),
      Text = proxy.Name,
      TextSize = 13,
      TextColor3 = Theme.Muted,
      Parent = button,
    })
    if options.Badge ~= nil then proxy:SetBadge(options.Badge) end
    self:_bindAccess(proxy, nil, options.Locked, button, 'tab')
    local frame = create(
      'Frame',
      {
        Name = proxy.Name,
        Size = UDim2.fromScale(1, 1),
        BackgroundTransparency = 1,
        Visible = false,
        Parent = self.Content,
      }
    )
    proxy._page = frame
    local iconInset = 24
    if flag then
      local iconHolder = createIcon(frame, options.Icon, Theme.Accent, UDim2.new(0, 24, 0, 32))
      iconHolder.Size = UDim2.fromOffset(20, 20)
      iconInset = 54
    end
    proxy._titleX = iconInset
    proxy._title = createLabel({
      Position = UDim2.fromOffset(iconInset, 20),
      Size = UDim2.new(1, -iconInset, 0, 24),
      Text = options.PageTitle or proxy.Name,
      TextSize = 22,
      Parent = frame,
    })
    if options.Desc then
      proxy._desc = createLabel({
        Position = UDim2.fromOffset(iconInset, 44),
        Size = UDim2.new(1, -iconInset, 0, 16),
        Text = options.Desc,
        TextSize = 13,
        FontFace = Fonts.Regular,
        TextColor3 = Theme.Muted,
        Parent = frame,
      })
    end
    local headerHeight = options.Desc and 70 or 58
    proxy._headerBottom = headerHeight
    proxy._iconName = options.Icon
    createScrollPage(
      proxy,
      frame,
      headerHeight,
      options.Icon or 'layout-grid',
      options.EmptyText or 'Nothing here yet'
    )
    local scale = create('UIScale', { Parent = button })
    local function onSignal()
      tween(scale, { Scale = 1 }, 0.3, Enum.EasingStyle.Quint)
    end
    button.MouseEnter:Connect(function()
      if self.CurrentTab ~= proxy and not isTouchInput() then
        tween(button, { BackgroundTransparency = 0.75 }, 0.2, Enum.EasingStyle.Quint)
        tween(proxy._label, { TextColor3 = Theme.Text }, 0.2)
        if proxy._icon then
          setIconColor(proxy._icon, Theme.Text, true, 0.2)
        end
      end
    end)
    button.MouseLeave:Connect(function()
      onSignal()
      if self.CurrentTab ~= proxy then
        tween(button, { BackgroundTransparency = 1 }, 0.3, Enum.EasingStyle.Quint)
        tween(proxy._label, { TextColor3 = Theme.Muted }, 0.3)
        if proxy._icon then
          setIconColor(proxy._icon, Theme.Muted, false, 0.3)
        end
      end
    end)
    button.MouseButton1Down:Connect(function()
      tween(scale, { Scale = 0.97 }, 0.15, Enum.EasingStyle.Quint)
    end)
    button.MouseButton1Up:Connect(onSignal)
    local isTap = createTapGuard(button, function()
      return self.TabList
    end)
    button.MouseButton1Click:Connect(function()
      onSignal()
      if isTap() then
        self:SelectTab(proxy)
      end
    end)
    proxy._stroke = stroke
    self:_fitTitle(proxy)
    if not self._introStarted then
      button.Visible = false
    end
    table.insert(self.Tabs, proxy)
    if not self._selectPending and not self.CurrentTab and self:_allow(proxy, true) then
      self._selectPending = true
      task.defer(function()
        self._selectPending = nil
        if self._destroyed then return end
        if not self.CurrentTab then
          self:SelectTab(proxy)
        end
      end)
    end
    return proxy
  end
  Window.CreateTab = Window.Tab
  -- Window:CloudConfigs(options): Cloud configs.
  function Window:CloudConfigs(options)
    options = normalizeOptions(options, { Title = 'Name', Description = 'Desc' })
    local window = self
    local tab = self:Tab({
      Name = options.Name or 'Cloud',
      Desc = options.Desc,
      Icon = options.Icon or 'cloud',
      Locked = options.Locked,
      PageTitle = options.PageTitle,
    })
    tab._noSearch = true
    tab.List.Visible = false
    if tab._empty then
      Util.dispose(tab._empty)
      tab._empty = nil
    end
    local value = 116
    local buttonHeight = isTouchDevice and 36 or 32
    local chipHeight = isTouchDevice and 30 or 26
    local list = { 'Popular', 'New', 'Top', 'Installs' }
    local state =
      { Popular = 'Popular', New = 'Newest', Top = 'Top rated', Installs = 'Most installed' }
    local list2 = { 'All', 'Favorites', 'Mine', 'Installed' }
    local value2 = 40
    local amount = math.max(math.floor(tonumber(options.DescriptionLimit) or 300), 20)
    local amount2 = math.max(math.floor(tonumber(options.PageSize) or 20), 1)
    local tags = type(options.Tags) == 'table' and options.Tags or {}
    local amount3 = math.max(math.floor(tonumber(options.MaxTags) or 3), 0)
    local text = tostring(options.StreamerName or 'Darksoul User')
    local state2: DynamicState = { Tab = tab }
    local list3, data = {}, {}
    local map = {}
    local flag, counter, counter2 = false, 0, 0
    local flag2 = false
    local state3 = { Search = '', Sort = 'Popular', Filter = 'All', Tag = nil }
    local state4, current = {}, nil
    local state5: DynamicState, current2, counter3 = {}, nil, 0
    local current3 = window:_readConfigSettings()
    local cloudFavorites = type(current3.CloudFavorites) == 'table' and current3.CloudFavorites
      or {}
    local cloudInstalled = type(current3.CloudInstalled) == 'table' and current3.CloudInstalled
      or {}
    if table.find(list, current3.CloudSort) then
      state3.Sort = current3.CloudSort
    elseif table.find(list, options.Sort) then
      state3.Sort = options.Sort
    end
    local function saveSetting(key, value3)
      window:_writeConfigSettings({ [key] = value3 })
    end
    local function notify(success, title, content)
      window:Notify({ Title = title, Content = content, Type = success and 'Success' or 'Error', Duration = 3 })
    end
    local function isNameHidden()
      return window._hideName == true
    end
    local function compute(code)
      local payload = type(code) == 'string' and window:DecodeConfig(code)
      if not payload then
        return nil
      end
      local counter4 = 0
      for key in pairs(payload) do
        counter4 = counter4 + (1)
      end
      return counter4
    end
    local function compute2(number)
      number = math.max(math.floor(tonumber(number) or 0), 0)
      if number >= 1e6 then
        return (('%.1f'):format(number / 1e6):gsub('%.0$', '')) .. 'm'
      elseif number >= 1e3 then
        return (('%.1f'):format(number / 1e3):gsub('%.0$', '')) .. 'k'
      end
      return tostring(number)
    end
    local function timeAgo(timestamp)
      timestamp = tonumber(timestamp)
      if not timestamp then
        return nil
      end
      local seconds = os.time() - timestamp
      if seconds < 60 then
        return 'just now'
      elseif seconds < 3600 then
        return math.floor(seconds / 60) .. 'm ago'
      elseif seconds < 86400 then
        return math.floor(seconds / 3600) .. 'h ago'
      elseif seconds < 604800 then
        return math.floor(seconds / 86400) .. 'd ago'
      elseif seconds < 2592000 then
        return math.floor(seconds / 604800) .. 'w ago'
      end
      return os.date('%d %b %Y', timestamp)
    end
    local function compute3(text2)
      return (
        text2
          :gsub('&', '&amp;')
          :gsub('<', '&lt;')
          :gsub('>', '&gt;')
          :gsub('"', '&quot;')
          :gsub("'", '&apos;')
      )
    end
    local function highlight(text2)
      local text3 = string.lower(state3.Search)
      if text3 == '' then
        return compute3(text2)
      end
      local text4 = string.lower(text2)
      local result = colorToHex6(Theme.Accent)
      local list4, searchFrom = {}, 1
      while true do
        local first, last = string.find(text4, text3, searchFrom, true)
        if not first then
          break
        end
        table.insert(list4, compute3(text2:sub(searchFrom, first - 1)))
        table.insert(
          list4,
          ('<font color="#%s"><b>%s</b></font>'):format(result, compute3(text2:sub(first, last)))
        )
        searchFrom = last + 1
      end
      table.insert(list4, compute3(text2:sub(searchFrom)))
      return table.concat(list4)
    end
    local function refresh(entry)
      if type(entry) ~= 'table' then
        return nil
      end
      local text2 = entry.Id ~= nil and tostring(entry.Id) or HttpService:GenerateGUID(false)
      local entry2 = data[text2] or { Id = text2 }
      for key, item in pairs(entry) do
        if key ~= 'Id' then
          entry2[key] = item
        end
      end
      entry2.Name = tostring(entry2.Name or 'Untitled')
      entry2.Author = tostring(entry2.Author or 'Unknown')
      entry2.Description = entry2.Description ~= nil and tostring(entry2.Description) or ''
      local list4 = {}
      for index, item in ipairs(type(entry2.Tags) == 'table' and entry2.Tags or {}) do
        table.insert(list4, tostring(item))
      end
      entry2.Tags = list4
      entry2.Installs = tonumber(entry2.Installs) or 0
      entry2.Likes = tonumber(entry2.Likes) or 0
      entry2.Updated = tonumber(entry2.Updated or entry2.Created)
      entry2.Liked = entry2.Liked == true
      if type(entry2.Code) ~= 'string' or entry2.Code == '' then
        entry2.Code = nil
      end
      entry2.Count = tonumber(entry2.Count) or compute(entry2.Code)
      entry2.Mine = entry2.Mine == true
        or tonumber(entry2.AuthorId) == LocalPlayer.UserId
        or tonumber(entry2.OwnerId) == LocalPlayer.UserId
      data[text2] = entry2
      return entry2
    end
    local function copyEntry(options2)
      return {
        Id = options2.Id,
        Name = options2.Name,
        Description = options2.Description,
        Author = options2.Author,
        AuthorId = options2.AuthorId,
        Tags = table.clone(options2.Tags),
        Installs = options2.Installs,
        Likes = options2.Likes,
        Liked = options2.Liked,
        Updated = options2.Updated,
        Code = options2.Code,
        Count = options2.Count,
        Folder = options2.Folder,
        Mine = options2.Mine,
      }
    end
    local function compute4(options2)
      local result = copyEntry(options2)
      result.Code = nil
      result.Liked = nil
      return result
    end
    local function compute5(entry)
      local entry2 = cloudInstalled[entry.Id]
      if type(entry2) ~= 'table' then
        return nil
      end
      if
        entry.Updated
        and tonumber(entry2.Updated)
        and entry.Updated > tonumber(entry2.Updated)
      then
        return 'Update'
      end
      return 'Installed'
    end
    local function compute6(entry)
      return type(entry.Folder) == 'string' and entry.Folder ~= window.ConfigFolder
    end
    local function createTextButton(arg, icon, arg2, arg3, arg4)
      local button = create(
        'TextButton',
        {
          Size = UDim2.fromOffset(arg3, arg3),
          BackgroundColor3 = Theme.Surface2,
          BackgroundTransparency = arg4 and 1 or 0,
          Text = '',
          AutoButtonColor = false,
          Parent = arg,
        }
      )
      addCorner(button, UDim.new(0, 8))
      if not arg4 then
        bindHoverStroke(button, addStroke(button))
      end
      local image = create(
        'ImageLabel',
        {
          AnchorPoint = Vector2.new(0.5, 0.5),
          Position = UDim2.fromScale(0.5, 0.5),
          Size = UDim2.fromOffset(15, 15),
          BackgroundTransparency = 1,
          ImageColor3 = Theme.Muted,
          ScaleType = Enum.ScaleType.Fit,
          Parent = button,
        }
      )
      setIcon(image, icon)
      if image.Image == '' then
        Util.dispose(image)
        image = createLabel({
          Size = UDim2.fromScale(1, 1),
          Text = arg2,
          TextSize = 15,
          TextColor3 = Theme.Muted,
          TextXAlignment = Enum.TextXAlignment.Center,
          TextTruncate = Enum.TextTruncate.None,
          Parent = button,
        })
      end
      return button, image
    end
    local function animate(instance, instance2)
      tween(instance, { BackgroundColor3 = Theme.Accent, BackgroundTransparency = 0.12 }, 0)
      tween(instance2, { TextColor3 = Theme.AccentDark }, 0)
      instance2.FontFace = Fonts.Bold
    end
    local function clear(parent)
      for index, child in ipairs(parent:GetChildren()) do
        if child:IsA('GuiObject') then
          Util.dispose(child)
        end
      end
    end
    local function createTextButton2(arg, arg2, arg3, arg4)
      local button = create(
        'TextButton',
        {
          Size = UDim2.fromOffset(0, chipHeight),
          AutomaticSize = Enum.AutomaticSize.X,
          BackgroundColor3 = Theme.Surface2,
          Text = '',
          AutoButtonColor = false,
          LayoutOrder = arg3,
          Parent = arg,
        }
      )
      button:SetAttribute('NoDrag', true)
      addCorner(button, UDim.new(1, 0))
      local stroke = addStroke(button)
      addPadding(button, 12, 12)
      local label = createLabel({
        Size = UDim2.new(0, 0, 1, 0),
        AutomaticSize = Enum.AutomaticSize.X,
        Text = arg2,
        TextSize = 12,
        TextColor3 = Theme.Muted,
        TextTruncate = Enum.TextTruncate.None,
        Parent = button,
      })
      local state6 = { Button = button, Label = label }
      function state6.Set(active, silent)
        local duration = silent and 0 or 0.15
        tween(button, { BackgroundColor3 = active and Theme.Accent or Theme.Surface2 }, duration)
        tween(label, { TextColor3 = active and Theme.AccentDark or Theme.Muted }, duration)
        tween(stroke, { Transparency = active and 1 or 0 }, duration)
      end
      if arg4 then
        button.MouseButton1Click:Connect(arg4)
      else
        button.Active = false
      end
      return state6
    end
    local function helper(arg, arg2, arg3)
      local label = createLabel({
        Size = UDim2.fromOffset(0, 18),
        AutomaticSize = Enum.AutomaticSize.X,
        BackgroundColor3 = Theme.Surface3,
        BackgroundTransparency = 0.2,
        Text = arg2,
        TextSize = 11,
        TextColor3 = Theme.Muted,
        TextXAlignment = Enum.TextXAlignment.Center,
        TextTruncate = Enum.TextTruncate.None,
        LayoutOrder = arg3,
        Parent = arg,
      })
      addCorner(label, UDim.new(0, 5))
      addPadding(label, 7, 7)
      return label
    end
    local function createUIListLayout(arg, arg2, arg3)
      return create(
        'UIListLayout',
        {
          FillDirection = Enum.FillDirection.Horizontal,
          VerticalAlignment = Enum.VerticalAlignment.Center,
          SortOrder = Enum.SortOrder.LayoutOrder,
          Padding = UDim.new(0, arg2),
          Wraps = arg3 == true,
          Parent = arg,
        }
      )
    end
    local function createUIListLayout2(parent, arg)
      return create(
        'UIListLayout',
        { SortOrder = Enum.SortOrder.LayoutOrder, Padding = UDim.new(0, arg), Parent = parent }
      )
    end
    local function helper2(arg, arg2, arg3, arg4, arg5, arg6)
      return createLabel({
        Size = UDim2.new(1, 0, 0, 0),
        AutomaticSize = Enum.AutomaticSize.Y,
        Text = arg2,
        TextSize = arg3,
        FontFace = arg6 or Fonts.Regular,
        TextColor3 = arg4 or Theme.Text,
        TextWrapped = true,
        TextTruncate = Enum.TextTruncate.None,
        TextYAlignment = Enum.TextYAlignment.Top,
        LayoutOrder = arg5,
        Parent = arg,
      })
    end
    local function createScrollingFrame(arg, arg2)
      local scroll = create(
        'ScrollingFrame',
        {
          Size = UDim2.fromScale(1, 1),
          BackgroundTransparency = 1,
          BorderSizePixel = 0,
          ScrollBarThickness = 3,
          ScrollBarImageColor3 = Theme.Accent,
          ScrollBarImageTransparency = 0.4,
          ScrollingDirection = Enum.ScrollingDirection.Y,
          AutomaticCanvasSize = Enum.AutomaticSize.Y,
          CanvasSize = UDim2.new(),
          Visible = arg2 ~= false,
          Parent = arg,
        }
      )
      scroll:SetAttribute('NoDrag', true)
      return scroll
    end
    local function createFrame(arg, arg2, arg3, arg4, arg5)
      local flag3 = arg4 > buttonHeight
      local frame = create(
        'Frame',
        {
          Size = UDim2.new(1, 0, 0, arg4),
          BackgroundColor3 = Theme.Surface,
          BorderSizePixel = 0,
          ClipsDescendants = true,
          LayoutOrder = arg2,
          Parent = arg,
        }
      )
      addCorner(frame, UDim.new(0, 8))
      local stroke = addStroke(frame)
      local textBox = create(
        'TextBox',
        {
          Position = UDim2.fromOffset(10, flag3 and 8 or 0),
          Size = UDim2.new(1, -20, 1, flag3 and -24 or 0),
          BackgroundTransparency = 1,
          Text = '',
          PlaceholderText = arg3,
          PlaceholderColor3 = Theme.Muted,
          TextColor3 = Theme.Text,
          TextSize = 13,
          FontFace = Fonts.Regular,
          TextXAlignment = Enum.TextXAlignment.Left,
          TextYAlignment = flag3 and Enum.TextYAlignment.Top or Enum.TextYAlignment.Center,
          MultiLine = flag3,
          TextWrapped = flag3,
          ClearTextOnFocus = false,
          Parent = frame,
        }
      )
      local label = flag3
        and createLabel({
          AnchorPoint = Vector2.new(1, 1),
          Position = UDim2.new(1, -10, 1, -4),
          Size = UDim2.fromOffset(0, 14),
          AutomaticSize = Enum.AutomaticSize.X,
          Text = '',
          TextSize = 11,
          FontFace = Fonts.Regular,
          TextColor3 = Theme.Muted,
          TextTruncate = Enum.TextTruncate.None,
          Parent = frame,
        })
      textBox.Focused:Connect(function()
        tween(stroke, { Color = Theme.StrokeHover }, 0.15)
      end)
      textBox.FocusLost:Connect(function()
        tween(stroke, { Color = Theme.Stroke }, 0.2)
      end)
      textBox:GetPropertyChangedSignal('Text'):Connect(function()
        local text2 = textBox.Text
        local chars = utf8.len(text2) or #text2
        if arg5 and chars > arg5 then
          local chars2 = utf8.offset(text2, arg5 + 1)
          textBox.Text = chars2 and text2:sub(1, chars2 - 1) or text2:sub(1, arg5)
          return
        end
        if label then
          label.Text = arg5 and (chars .. '/' .. arg5) or ''
        end
      end)
      if label and arg5 then
        label.Text = '0/' .. arg5
      end
      return textBox, stroke
    end
    local function compute7(text2)
      text2 = trim((tostring(text2 or ''):gsub('[\\/:%*%?"<>|]', '')))
      if text2 == '' then
        text2 = 'Cloud config'
      end
      local current4, counter4 = text2, 2
      while window:ConfigExists(current4) do
        current4 = ('%s (%d)'):format(text2, counter4)
        counter4 = counter4 + (1)
      end
      return current4
    end
    local headerBottom = tab._headerBottom
    local frame = create(
      'Frame',
      {
        Position = UDim2.fromOffset(23, headerBottom - 1),
        Size = UDim2.new(1, -46, 1, -(headerBottom + 14)),
        BackgroundTransparency = 1,
        ClipsDescendants = true,
        Parent = tab._page,
      }
    )
    for index, item in ipairs({ 'Browse', 'Detail', 'Publish' }) do
      state4[item] = create(
        'Frame',
        { Size = UDim2.fromScale(1, 1), BackgroundTransparency = 1, Visible = false, Parent = frame }
      )
      addPadding(state4[item], 1, 1, 1, 1)
    end
    local function animate2(gui)
      if current == gui then
        return
      end
      local current4 = current
      current = gui
      if current4 then
        current4.Visible = false
      end
      local value3 = gui == state4.Browse and -24 or 24
      gui.Position = UDim2.fromOffset(value3, 0)
      gui.Visible = true
      tween(gui, { Position = UDim2.fromOffset(0, 0) }, 0.3, Enum.EasingStyle.Quint)
    end
    local browse = state4.Browse
    local frame2 = create(
      'Frame',
      { Size = UDim2.new(1, 0, 0, buttonHeight), BackgroundTransparency = 1, Parent = browse }
    )
    local button, buttonStroke = createSmallButton(
      frame2,
      'Publish',
      {
        AnchorPoint = Vector2.new(1, 0),
        Position = UDim2.fromScale(1, 0),
        Size = UDim2.new(0, 0, 1, 0),
        AutomaticSize = Enum.AutomaticSize.X,
      },
      function()
        state2:OpenPublish()
      end
    )
    animate(button, buttonStroke)
    button.Visible = type(options.OnPublish) == 'function'
    local instance, current4 = createTextButton(frame2, 'refresh-cw', 'R', buttonHeight)
    instance.AnchorPoint = Vector2.new(1, 0)
    local frame3 = create(
      'Frame',
      {
        Size = UDim2.new(1, -(buttonHeight + 8), 1, 0),
        BackgroundColor3 = Theme.Surface2,
        BorderSizePixel = 0,
        Parent = frame2,
      }
    )
    addCorner(frame3, UDim.new(0, 8))
    local stroke = addStroke(frame3)
    local iconHolder, icon = createIcon(frame3, 'search', Theme.Muted, UDim2.new(0, 10, 0.5, 0))
    iconHolder.Size = UDim2.fromOffset(14, 14)
    local textBox = create(
      'TextBox',
      {
        Position = UDim2.fromOffset(32, 0),
        Size = UDim2.new(1, -62, 1, 0),
        BackgroundTransparency = 1,
        Text = '',
        PlaceholderText = options.SearchPlaceholder
          or (isTouchDevice and 'Search configs...' or 'Search configs...   ( / )'),
        PlaceholderColor3 = Theme.Muted,
        TextColor3 = Theme.Text,
        TextSize = 13,
        FontFace = Fonts.Regular,
        TextXAlignment = Enum.TextXAlignment.Left,
        ClearTextOnFocus = false,
        ClipsDescendants = true,
        Parent = frame3,
      }
    )
    local textButton = createTextButton(frame3, 'x', 'x', 24, true)
    textButton.AnchorPoint = Vector2.new(1, 0.5)
    textButton.Position = UDim2.new(1, -4, 0.5, 0)
    textButton.Visible = false
    local current5
    local counter4 = 0
    local cloudRecent = type(current3.CloudRecent) == 'table' and current3.CloudRecent or {}
    local frame4 = create(
      'Frame',
      {
        Position = UDim2.fromOffset(0, buttonHeight + 4),
        Size = UDim2.new(1, 0, 0, 0),
        AutomaticSize = Enum.AutomaticSize.Y,
        BackgroundColor3 = Theme.Surface2,
        BorderSizePixel = 0,
        Visible = false,
        ZIndex = 5,
        Parent = browse,
      }
    )
    addCorner(frame4, UDim.new(0, 8))
    addStroke(frame4)
    addPadding(frame4, 6, 6, 6, 6)
    createUIListLayout2(frame4, 2)
    local function helper3(value3)
      value3 = trim(value3)
      if #value3 < 2 then
        return
      end
      for i = #cloudRecent, 1, -1 do
        if string.lower(cloudRecent[i]) == string.lower(value3) then
          table.remove(cloudRecent, i)
        end
      end
      table.insert(cloudRecent, 1, value3)
      while #cloudRecent > 6 do
        table.remove(cloudRecent)
      end
      saveSetting('CloudRecent', cloudRecent)
    end
    local function createFrame2(arg)
      arg = arg and #cloudRecent > 0 and textBox.Text == ''
      if arg == frame4.Visible then
        return
      end
      frame4.Visible = arg
      if not arg then
        return
      end
      clear(frame4)
      local frame5 = create(
        'Frame',
        { Size = UDim2.new(1, 0, 0, 20), BackgroundTransparency = 1, LayoutOrder = 0, Parent = frame4 }
      )
      createLabel({
        Position = UDim2.fromOffset(8, 0),
        Size = UDim2.new(1, -60, 1, 0),
        Text = 'Recent searches',
        TextSize = 11,
        TextColor3 = Theme.Muted,
        Parent = frame5,
      })
      local button2 = create(
        'TextButton',
        {
          AnchorPoint = Vector2.new(1, 0),
          Position = UDim2.new(1, -6, 0, 0),
          Size = UDim2.fromOffset(0, 20),
          AutomaticSize = Enum.AutomaticSize.X,
          BackgroundTransparency = 1,
          Text = 'Clear',
          TextSize = 11,
          FontFace = Fonts.Medium,
          TextColor3 = Theme.Accent,
          AutoButtonColor = false,
          Parent = frame5,
        }
      )
      button2.MouseButton1Down:Connect(function()
        cloudRecent = {}
        saveSetting('CloudRecent', cloudRecent)
        createFrame2(false)
      end)
      for index, cloudRecentItem in ipairs(cloudRecent) do
        local button3 = create(
          'TextButton',
          {
            Size = UDim2.new(1, 0, 0, isTouchDevice and 32 or 28),
            BackgroundColor3 = Theme.Surface3,
            BackgroundTransparency = 1,
            Text = '',
            AutoButtonColor = false,
            LayoutOrder = index,
            Parent = frame4,
          }
        )
        addCorner(button3, UDim.new(0, 6))
        local iconHolder2 = createIcon(button3, 'history', Theme.Muted, UDim2.new(0, 8, 0.5, 0))
        iconHolder2.Size = UDim2.fromOffset(13, 13)
        createLabel({
          Position = UDim2.fromOffset(28, 0),
          Size = UDim2.new(1, -34, 1, 0),
          Text = cloudRecentItem,
          TextSize = 13,
          FontFace = Fonts.Regular,
          Parent = button3,
        })
        button3.MouseEnter:Connect(function()
          tween(button3, { BackgroundTransparency = 0.5 }, 0.1)
        end)
        button3.MouseLeave:Connect(function()
          tween(button3, { BackgroundTransparency = 1 }, 0.15)
        end)
        button3.MouseButton1Down:Connect(function()
          counter4 = counter4 + (1)
          textBox.Text = cloudRecentItem
          state3.Search = cloudRecentItem
          helper3(cloudRecentItem)
          createFrame2(false)
          textBox:ReleaseFocus()
          current5(false)
        end)
      end
    end
    local function onSignal()
      local scale = window.Scale.Scale
      local size = button.Visible and (button.AbsoluteSize.X / scale + 8) or 0
      instance.Position = UDim2.new(1, -size, 0, 0)
      frame3.Size = UDim2.new(1, -(size + buttonHeight + 8), 1, 0)
      frame4.Size = UDim2.new(1, -(size + buttonHeight + 8), 0, 0)
    end
    button:GetPropertyChangedSignal('AbsoluteSize'):Connect(onSignal)
    task.defer(onSignal)
    local frame5 = create(
      'Frame',
      {
        Position = UDim2.fromOffset(0, buttonHeight + 7),
        Size = UDim2.new(1, 0, 0, chipHeight + 2),
        BackgroundTransparency = 1,
        Parent = browse,
      }
    )
    local button2 = create(
      'TextButton',
      {
        AnchorPoint = Vector2.new(1, 0),
        Position = UDim2.new(1, -1, 0, 1),
        Size = UDim2.fromOffset(0, chipHeight),
        AutomaticSize = Enum.AutomaticSize.X,
        BackgroundColor3 = Theme.Surface2,
        Text = '',
        AutoButtonColor = false,
        Parent = frame5,
      }
    )
    addCorner(button2, UDim.new(1, 0))
    bindHoverStroke(button2, addStroke(button2))
    addPadding(button2, 10, 12)
    createUIListLayout(button2, 6)
    local iconHolder2 = createIcon(button2, 'arrow-down-up', Theme.Accent, UDim2.new())
    iconHolder2.Size = UDim2.fromOffset(13, 13)
    local label = createLabel({
      Size = UDim2.new(0, 0, 1, 0),
      AutomaticSize = Enum.AutomaticSize.X,
      Text = state[state3.Sort],
      TextSize = 12,
      TextTruncate = Enum.TextTruncate.None,
      LayoutOrder = 2,
      Parent = button2,
    })
    local scroll = create(
      'ScrollingFrame',
      {
        Size = UDim2.new(1, -120, 1, 0),
        BackgroundTransparency = 1,
        BorderSizePixel = 0,
        ScrollBarThickness = 0,
        ScrollingDirection = Enum.ScrollingDirection.X,
        AutomaticCanvasSize = Enum.AutomaticSize.X,
        CanvasSize = UDim2.new(),
        Parent = frame5,
      }
    )
    scroll:SetAttribute('NoDrag', true)
    createUIListLayout(scroll, 6)
    addPadding(scroll, 1, 1, 1, 1)
    local function onSignal2()
      local size = button2.AbsoluteSize.X / window.Scale.Scale
      scroll.Size = UDim2.new(1, -(size + 8), 1, 0)
    end
    button2:GetPropertyChangedSignal('AbsoluteSize'):Connect(onSignal2)
    task.defer(onSignal2)
    local value3 = buttonHeight + 8 + chipHeight + 10
    local scrollingFrame = createScrollingFrame(browse)
    scrollingFrame.Position = UDim2.fromOffset(0, value3)
    scrollingFrame.Size = UDim2.new(1, 0, 1, -value3)
    addPadding(scrollingFrame, 1, 6, 1, 12)
    createUIListLayout2(scrollingFrame, 10)
    local frame6 = create(
      'Frame',
      { Size = UDim2.new(1, 0, 0, 16), BackgroundTransparency = 1, LayoutOrder = 0, Parent = scrollingFrame }
    )
    local label2 = createLabel({
      Size = UDim2.new(1, -100, 1, 0),
      Text = '',
      RichText = true,
      TextSize = 12,
      FontFace = Fonts.Regular,
      TextColor3 = Theme.Muted,
      Parent = frame6,
    })
    local button3 = create(
      'TextButton',
      {
        AnchorPoint = Vector2.new(1, 0),
        Position = UDim2.fromScale(1, 0),
        Size = UDim2.fromOffset(0, 16),
        AutomaticSize = Enum.AutomaticSize.X,
        BackgroundTransparency = 1,
        Text = 'Clear filters',
        TextSize = 12,
        FontFace = Fonts.Medium,
        TextColor3 = Theme.Accent,
        AutoButtonColor = false,
        Visible = false,
        Parent = frame6,
      }
    )
    local current6
    local function helper4()
      return state3.Search ~= '' or state3.Tag ~= nil or state3.Filter ~= 'All'
    end
    local function updateText(arg)
      local list4 = {}
      if state3.Filter ~= 'All' then
        table.insert(list4, 'in ' .. state3.Filter)
      end
      if state3.Tag then
        table.insert(list4, 'tagged ' .. compute3(state3.Tag))
      end
      if state3.Search ~= '' then
        table.insert(
          list4,
          ('matching <font color="#%s">"%s"</font>'):format(
            colorToHex6(Theme.Accent),
            compute3(state3.Search)
          )
        )
      end
      local text2 = #list4 > 0 and (' ' .. table.concat(list4, ', ')) or ''
      if arg or (flag2 and #list3 == 0) then
        label2.Text = 'Searching' .. text2 .. '...'
      else
        local count = #list3
        label2.Text = ('%d%s config%s%s'):format(
          count,
          flag and '+' or '',
          (count == 1 and not flag) and '' or 's',
          text2
        )
      end
      button3.Visible = helper4()
    end
    local current7 = nil
    local function animate3(arg)
      flag2 = arg
      if arg and not current7 then
        current4.Rotation = 0
          current7 = tween(current4, { Rotation = 360 }, 0.9, Enum.EasingStyle.Linear)
      elseif not arg and current7 then
        current7:Cancel()
        current7 = nil
        tween(current4, { Rotation = 360 }, 0.35, Enum.EasingStyle.Quint)
      end
      updateText()
    end
    local frame7 = create(
      'Frame',
      {
        Size = UDim2.new(1, 0, 0, 0),
        AutomaticSize = Enum.AutomaticSize.Y,
        BackgroundTransparency = 1,
        LayoutOrder = 1,
        Parent = scrollingFrame,
      }
    )
    local grid = create(
      'UIGridLayout',
      {
        CellSize = UDim2.new(1, 0, 0, value),
        CellPadding = UDim2.fromOffset(8, 8),
        SortOrder = Enum.SortOrder.LayoutOrder,
        Parent = frame7,
      }
    )
    local function onSignal3()
      local size = scrollingFrame.AbsoluteSize.X / window.Scale.Scale
      local value4 = size >= 620 and 2 or 1
      grid.CellSize = UDim2.new(1 / value4, -(value4 - 1) * 8 / value4, 0, value)
    end
    scrollingFrame:GetPropertyChangedSignal('AbsoluteSize'):Connect(onSignal3)
    task.defer(onSignal3)
    local smallButton = createSmallButton(
      scrollingFrame,
      'Load more',
      { Size = UDim2.new(1, 0, 0, 32), LayoutOrder = 2, Visible = false },
      function()
        state2:LoadMore()
      end
    )
    local frame8 = create(
      'Frame',
      {
        Size = UDim2.new(1, 0, 0, 180),
        BackgroundTransparency = 1,
        Visible = false,
        LayoutOrder = 3,
        Parent = scrollingFrame,
      }
    )
    local list4 = {}
    local function createFrame3(arg)
      for i = 1, arg do
        local frame9 = create(
          'Frame',
          {
            BackgroundColor3 = Theme.Surface2,
            BorderSizePixel = 0,
            LayoutOrder = 100000 + #list4,
            Parent = frame7,
          }
        )
        addCorner(frame9, UDim.new(0, 10))
        addStroke(frame9)
        for index, item in ipairs({ { 14, 0.45 }, { 36, 0.3 }, { 58, 0.8 }, { 76, 0.6 } }) do
          local frame10 = create(
            'Frame',
            {
              Position = UDim2.fromOffset(14, item[1]),
              Size = UDim2.new(item[2], -14, 0, index == 1 and 14 or 10),
              BackgroundColor3 = Theme.Surface3,
              BorderSizePixel = 0,
              Parent = frame9,
            }
          )
          addCorner(frame10, UDim.new(0, 4))
          frame10.BackgroundTransparency = 0.3
        end
        table.insert(list4, frame9)
      end
    end
    local function clear2()
      for index, item in ipairs(list4) do
        Util.dispose(item)
      end
      list4 = {}
    end
    local function helper5(arg, arg2)
      clear(frame8)
      frame8.Visible = arg ~= nil
      if not arg then
        return
      end
      local instance2, instance3 =
        createEmptyState(frame8, arg == 'error' and 'cloud-off' or 'search-x', arg2)
      instance2.Size = UDim2.fromOffset(280, 70)
      instance2.Position = UDim2.new(0.5, 0, 0, 60)
      instance3.TextWrapped = true
      instance3.TextTruncate = Enum.TextTruncate.None
      instance3.Size = UDim2.new(1, 0, 0, 32)
      if arg == 'error' or helper4() then
        createSmallButton(
          frame8,
          arg == 'error' and 'Try again' or 'Clear filters',
          {
            AnchorPoint = Vector2.new(0.5, 0),
            Position = UDim2.new(0.5, 0, 0, 132),
            Size = UDim2.fromOffset(0, 30),
            AutomaticSize = Enum.AutomaticSize.X,
          },
          function()
            if arg == 'error' then
              state2:Refresh()
            else
              current6()
            end
          end
        )
      end
      updateText()
    end
    local current8, current9, current10
    local function animate4(options2)
      local record = options2.Record
      options2.Title.Text = highlight(record.Name)
      local list5 = { 'by ' .. record.Author }
      local result = timeAgo(record.Updated)
      if result then
        table.insert(list5, result)
      end
      if record.Count then
        table.insert(list5, record.Count .. (record.Count == 1 and ' setting' or ' settings'))
      end
      options2.Meta.Text = table.concat(list5, '  \194\183  ')
      options2.Desc.Text = record.Description ~= '' and highlight(record.Description)
        or 'No description'
      options2.Desc.TextTransparency = record.Description ~= '' and 0.2 or 0.55
      options2.Likes.Text = compute2(record.Likes)
      options2.Installs.Text = compute2(record.Installs)
      tween(options2.Heart, { ImageColor3 = record.Liked and Theme.Accent or Theme.Muted }, 0.15)
      local result2 = compute5(record)
      local text2, accent
      if result2 == 'Update' then
        text2, accent = 'UPDATE', Theme.Accent
      elseif result2 == 'Installed' then
        text2, accent = 'INSTALLED', Theme.Success
      elseif record.Mine then
        text2, accent = 'YOURS', Theme.Accent
      elseif compute6(record) then
        text2, accent = 'OTHER SCRIPT', Theme.Warning
      end
      options2.Badge.Visible = text2 ~= nil
      if text2 then
        options2.Badge.Text = text2
        tween(options2.Badge, { TextColor3 = accent, BackgroundColor3 = accent }, 0)
      end
      options2.Star.Visible = cloudFavorites[record.Id] ~= nil
      options2.InstallText.Text = result2 == 'Update' and 'Update'
        or (result2 == 'Installed' and 'Reinstall' or 'Install')
      clear(options2.TagRow)
      for index, tag in ipairs(record.Tags) do
        if index > 3 then
          helper(options2.TagRow, '+' .. (#record.Tags - 3), index)
          break
        end
        helper(options2.TagRow, tag, index)
      end
    end
    local function createTextButton3(arg, arg2)
      local button4 = create(
        'TextButton',
        {
          BackgroundColor3 = Theme.Surface2,
          BorderSizePixel = 0,
          Text = '',
          AutoButtonColor = false,
          LayoutOrder = arg2,
          Parent = frame7,
        }
      )
      button4:SetAttribute('NoDrag', true)
      addCorner(button4, UDim.new(0, 10))
      bindHoverStroke(button4, addStroke(button4))
      addPadding(button4, 14, 14, 12, 12)
      local state6 = { Record = arg, Frame = button4 }
      state6.Title = createLabel({
        Size = UDim2.new(1, -110, 0, 18),
        RichText = true,
        TextSize = 14,
        FontFace = Fonts.Bold,
        Parent = button4,
      })
      local frame9 = create(
        'Frame',
        {
          AnchorPoint = Vector2.new(1, 0),
          Position = UDim2.fromScale(1, 0),
          Size = UDim2.fromOffset(0, 18),
          AutomaticSize = Enum.AutomaticSize.X,
          BackgroundTransparency = 1,
          Parent = button4,
        }
      )
      local uiListLayout = createUIListLayout(frame9, 6)
      uiListLayout.HorizontalAlignment = Enum.HorizontalAlignment.Right
      state6.Star = createLabel({
        Size = UDim2.fromOffset(14, 18),
        Text = '\226\152\133',
        TextSize = 13,
        TextColor3 = Theme.Accent,
        TextXAlignment = Enum.TextXAlignment.Center,
        TextTruncate = Enum.TextTruncate.None,
        LayoutOrder = 1,
        Parent = frame9,
      })
      state6.Badge = createLabel({
        Size = UDim2.fromOffset(0, 17),
        AutomaticSize = Enum.AutomaticSize.X,
        BackgroundTransparency = 0.85,
        TextSize = 10,
        FontFace = Fonts.Bold,
        TextXAlignment = Enum.TextXAlignment.Center,
        TextTruncate = Enum.TextTruncate.None,
        LayoutOrder = 2,
        Parent = frame9,
      })
      addCorner(state6.Badge, UDim.new(0, 5))
      addPadding(state6.Badge, 6, 6)
      state6.Meta = createLabel({
        Position = UDim2.fromOffset(0, 20),
        Size = UDim2.new(1, 0, 0, 16),
        TextSize = 12,
        FontFace = Fonts.Regular,
        TextColor3 = Theme.Muted,
        Parent = button4,
      })
      state6.Desc = createLabel({
        Position = UDim2.fromOffset(0, 41),
        RichText = true,
        Size = UDim2.new(1, 0, 0, 30),
        TextSize = 12,
        FontFace = Fonts.Regular,
        TextWrapped = true,
        TextYAlignment = Enum.TextYAlignment.Top,
        Parent = button4,
      })
      local frame10 = create(
        'Frame',
        {
          AnchorPoint = Vector2.new(0, 1),
          Position = UDim2.fromScale(0, 1),
          Size = UDim2.new(1, 0, 0, 26),
          BackgroundTransparency = 1,
          Parent = button4,
        }
      )
      state6.TagRow = create(
        'Frame',
        { Size = UDim2.new(1, -190, 1, 0), BackgroundTransparency = 1, ClipsDescendants = true, Parent = frame10 }
      )
      createUIListLayout(state6.TagRow, 4)
      local button5, buttonStroke2 = createSmallButton(
        frame10,
        'Install',
        { AnchorPoint = Vector2.new(1, 0.5), Position = UDim2.new(1, 0, 0.5, 0), Size = UDim2.fromOffset(
          76,
          26
        ) },
        function()
          current9(arg)
        end
      )
      animate(button5, buttonStroke2)
      state6.InstallText = buttonStroke2
      local frame11 = create(
        'Frame',
        {
          AnchorPoint = Vector2.new(1, 0.5),
          Position = UDim2.new(1, -86, 0.5, 0),
          Size = UDim2.fromOffset(0, 20),
          AutomaticSize = Enum.AutomaticSize.X,
          BackgroundTransparency = 1,
          Parent = frame10,
        }
      )
      createUIListLayout(frame11, 4)
      local function helper6(icon2, arg3)
        local iconHolder3, icon3 = createIcon(frame11, icon2, Theme.Muted, UDim2.new())
        iconHolder3.Size = UDim2.fromOffset(12, 12)
        iconHolder3.LayoutOrder = arg3
        local label3 = createLabel({
          Size = UDim2.fromOffset(0, 20),
          AutomaticSize = Enum.AutomaticSize.X,
          TextSize = 12,
          TextColor3 = Theme.Muted,
          TextTruncate = Enum.TextTruncate.None,
          LayoutOrder = arg3 + 1,
          Parent = frame11,
        })
        return label3, icon3
      end
      state6.Likes, state6.Heart = helper6('heart', 1)
      create(
        'Frame',
        { Size = UDim2.fromOffset(4, 1), BackgroundTransparency = 1, LayoutOrder = 3, Parent = frame11 }
      )
      state6.Installs = helper6('download', 4)
      local isTap = createTapGuard(button4, function()
        return scrollingFrame
      end)
      button4.MouseButton1Click:Connect(function()
        if isTap() then
          if state3.Search ~= '' then
            helper3(state3.Search)
          end
          current8(arg)
        end
      end)
      map[arg.Id] = state6
      animate4(state6)
      return state6
    end
    local function clear3()
      for key, entry in pairs(map) do
        Util.dispose(entry.Frame)
      end
      map = {}
      for index, item in ipairs(list3) do
        createTextButton3(item, index)
      end
    end
    local function refresh2()
      local cloudInstalled2 = state3.Filter == 'Favorites' and cloudFavorites or cloudInstalled
      local text2 = string.lower(state3.Search)
      local list5 = {}
      for key, cloudInstalledItem in pairs(cloudInstalled2) do
        local record = state3.Filter == 'Favorites' and cloudInstalledItem
          or (type(cloudInstalledItem) == 'table' and cloudInstalledItem.Record)
        if type(record) == 'table' then
          record = table.clone(record)
          record.Id = key
          local result = refresh(record)
          local position = text2 == ''
            or string.find(string.lower(result.Name), text2, 1, true)
            or string.find(string.lower(result.Description), text2, 1, true)
          if position and state3.Tag then
            position = table.find(result.Tags, state3.Tag) ~= nil
          end
          if position then
            table.insert(list5, result)
          end
        end
      end
      table.sort(list5, function(left, right)
        if state3.Sort == 'New' then
          return (left.Updated or 0) > (right.Updated or 0)
        elseif state3.Sort == 'Installs' then
          return left.Installs > right.Installs
        end
        return left.Likes > right.Likes
      end)
      return list5
    end
    local function helper6()
      if state3.Filter == 'Favorites' then
        return [[No favorites yet. Open a config and press Favorite to keep it here.]]
      elseif state3.Filter == 'Installed' then
        return 'Nothing installed from the cloud yet'
      elseif state3.Filter == 'Mine' then
        return "You haven't published anything yet"
      elseif state3.Search ~= '' or state3.Tag then
        return 'No configs match your search'
      end
      return tostring(options.EmptyText or 'No configs shared yet. Be the first!')
    end
    function current5(arg)
      if not window:_allow(tab, true) then return end
      counter2 = counter2 + (1)
      local counter5 = counter2
      if state3.Filter == 'Favorites' or state3.Filter == 'Installed' then
        animate3(false)
        clear2()
        list3 = refresh2()
        flag = false
        clear3()
        smallButton.Visible = false
        helper5(#list3 == 0 and 'empty' or nil, helper6())
        return
      end
      if type(options.OnFetch) ~= 'function' then
        clear3()
        helper5(#list3 == 0 and 'empty' or nil, helper6())
        return
      end
      if arg then
        if not flag then
          return
        end
        counter = counter + (1)
      else
        counter = 1
        list3 = {}
        clear3()
        scrollingFrame.CanvasPosition = Vector2.zero
      end
      animate3(true)
      clear2()
      createFrame3(arg and 2 or 4)
      smallButton.Visible = false
      helper5(nil)
      local state6 = {
        Search = state3.Search,
        Sort = state3.Sort,
        Filter = state3.Filter,
        Tag = state3.Tag,
        Page = counter,
        PageSize = amount2,
        Folder = window.ConfigFolder,
        UserId = LocalPlayer.UserId,
      }
      task.spawn(function()
        local current11, current12, current13 = safeCallSync(function()
          return options.OnFetch(state6)
        end)
        if window._destroyed or counter5 ~= counter2 then
          return
        end
        animate3(false)
        clear2()
        if not current11 or type(current12) ~= 'table' then
          if arg then
            counter = counter - (1)
          end
          if not current11 then
            warn('[Darksoul UI] cloud OnFetch error: ' .. tostring(current12))
          end
          flag = arg and flag or false
          smallButton.Visible = false
          helper5(
            'error',
            not current11 and 'Could not load configs'
              or tostring(current13 or 'Could not load configs')
          )
          return
        end
        flag = current13 == true
        local data2 = {}
        for index, item in ipairs(list3) do
          data2[item] = true
        end
        for index, currentItem in ipairs(current12) do
          local result = refresh(currentItem)
          if result and not data2[result] then
            data2[result] = true
            table.insert(list3, result)
            createTextButton3(result, #list3)
          end
        end
        smallButton.Visible = flag
        helper5(#list3 == 0 and 'empty' or nil, helper6())
      end)
    end
    scrollingFrame:GetPropertyChangedSignal('CanvasPosition'):Connect(function()
      if not flag or flag2 then
        return
      end
      local scale = window.Scale.Scale
      local value4 = scrollingFrame.AbsoluteCanvasSize.Y / scale
        - scrollingFrame.AbsoluteWindowSize.Y / scale
        - scrollingFrame.CanvasPosition.Y
      if value4 < 160 then
        current5(true)
      end
    end)
    local map2, map3 = {}, {}
    local function updateText2(arg)
      for key, entry in pairs(map2) do
        entry.Set(state3.Filter == key, arg)
      end
      for key, entry in pairs(map3) do
        entry.Set(state3.Tag == key, arg)
      end
      label.Text = state[state3.Sort]
    end
    for index, item in ipairs(list2) do
      if not (item == 'Mine' and options.MineFilter == false) then
        map2[item] = createTextButton2(scroll, item, index, function()
          if state3.Filter ~= item then
            state3.Filter = item
            updateText2()
            current5(false)
          end
        end)
      end
    end
    if #tags > 0 then
      create(
        'Frame',
        {
          Size = UDim2.fromOffset(1, 16),
          BackgroundColor3 = Theme.Stroke,
          BorderSizePixel = 0,
          LayoutOrder = 10,
          Parent = scroll,
        }
      )
    end
    for index, tag in ipairs(tags) do
      tag = tostring(tag)
      map3[tag] = createTextButton2(scroll, tag, 10 + index, function()
        state3.Tag = state3.Tag ~= tag and tag or nil
        updateText2()
        current5(false)
      end)
    end
    button2.MouseButton1Click:Connect(function()
      local index = table.find(list, state3.Sort) or 1
      state3.Sort = list[index % #list + 1]
      saveSetting('CloudSort', state3.Sort)
      updateText2()
      current5(false)
    end)
    function current6()
      counter4 = counter4 + (1)
      textBox.Text = ''
      state3.Search, state3.Tag, state3.Filter = '', nil, 'All'
      updateText2()
      current5(false)
    end
    button3.MouseButton1Click:Connect(current6)
    textBox:GetPropertyChangedSignal('Text'):Connect(function()
      textButton.Visible = textBox.Text ~= ''
      createFrame2(textBox:IsFocused())
      counter4 = counter4 + (1)
      local counter5 = counter4
      local text2 = trim(textBox.Text)
      if text2 ~= state3.Search then
        updateText(true)
      end
      task.delay(0.35, function()
        text2 = trim(textBox.Text)
        if counter5 == counter4 and text2 ~= state3.Search then
          state3.Search = text2
          current5(false)
        end
      end)
    end)
    textBox.Focused:Connect(function()
      tween(stroke, { Color = Theme.Accent }, 0.15)
      tween(icon, { ImageColor3 = Theme.Accent }, 0.15)
      createFrame2(true)
    end)
    textBox.FocusLost:Connect(function(enterPressed)
      tween(stroke, { Color = Theme.Stroke }, 0.2)
      tween(icon, { ImageColor3 = Theme.Muted }, 0.2)
      helper3(textBox.Text)
      task.delay(0.15, function()
        if not textBox:IsFocused() then
          createFrame2(false)
        end
      end)
      if enterPressed then
        counter4 = counter4 + (1)
        local text2 = trim(textBox.Text)
        if text2 ~= state3.Search then
          state3.Search = text2
          current5(false)
        end
      end
    end)
    textButton.MouseButton1Click:Connect(function()
      counter4 = counter4 + (1)
      textBox.Text = ''
      if state3.Search ~= '' then
        state3.Search = ''
        current5(false)
      end
    end)
    window:_listen('Began', function(input, gameProcessed)
      if gameProcessed or input.KeyCode ~= Enum.KeyCode.Slash then
        return
      end
      if
        window.Open and not window.Minimized
        and window.CurrentTab == tab
        and current == state4.Browse
        and not UserInputService:GetFocusedTextBox()
      then
        task.defer(function()
          textBox:CaptureFocus()
          textBox.Text = textBox.Text:gsub('/$', '')
        end)
      end
    end, state2)
    instance.MouseButton1Click:Connect(function()
      state2:Refresh()
    end)
    local function helper7(options2, arg, arg2)
      if options2.Code then
        arg(options2.Code)
        return
      end
      local function helper8(arg3)
        if arg2 then
          arg2(arg3)
        else
          notify(false, 'Could not load config', arg3)
        end
      end
      if type(options.OnFetchCode) ~= 'function' then
        helper8('This config has no code')
        return
      end
      task.spawn(function()
        local current11, current12, current13 = safeCallSync(function()
          return options.OnFetchCode(copyEntry(options2))
        end)
        if current11 and type(current12) == 'string' and current12 ~= '' then
          options2.Code = current12
          options2.Count = options2.Count or compute(current12)
          arg(current12)
        else
          helper8(
            tostring(current13 or (not current11 and 'the request failed') or 'no code came back')
          )
        end
      end)
    end
    function current9(options2)
      if options2._busy then
        return
      end
      options2._busy = true
      helper7(options2, function(code)
        options2._busy = nil
        local current11, current12 = window:DecodeConfig(code)
        if not current11 then
          notify(false, 'Install failed', 'The config code is invalid')
          return
        end
        local counter5 = 0
        for key in pairs(current11) do
          counter5 = counter5 + (1)
        end
        local entry = cloudInstalled[options2.Id]
        local current13 = nil
        if hasFileApi() then
          current13 = type(entry) == 'table'
              and type(entry.Name) == 'string'
              and window:ConfigExists(entry.Name)
              and entry.Name
            or compute7(options2.Name)
        end
        local flag3 = current12.Folder and current12.Folder ~= window.ConfigFolder
        local function helper8(arg)
          local current14 = arg and current13 or nil
          local current15, current16 = window:ImportConfig(code, current14, true)
          if not current15 then
            notify(false, 'Install failed', tostring(current16))
            return
          end
          cloudInstalled[options2.Id] = {
            Updated = options2.Updated or os.time(),
            Name = current14,
            At = os.time(),
            Record = compute4(options2),
          }
          saveSetting('CloudInstalled', cloudInstalled)
          options2.Installs = options2.Installs + (1)
          current10(options2)
          notify(
            true,
            'Config installed',
            current14 and ('Saved as ' .. current14) or 'Applied to your current settings'
          )
          if options.OnInstall then
            task.spawn(safeCall, options.OnInstall, copyEntry(options2), current14)
          end
        end
        local text2 = ('%s by %s changes %d setting%s.'):format(
          options2.Name,
          options2.Author,
          counter5,
          counter5 == 1 and '' or 's'
        )
        if flag3 then
          text2 = text2 .. ((' It was made for %s, so only matching settings apply.'):format(
            current12.Folder
          ))
        end
        if current13 then
          text2 = text2 .. ((" Install also saves it as %s; Apply only doesn't."):format(current13))
        end
        local list5 = { { Title = 'Cancel' } }
        table.insert(list5, {
          Title = 'Apply only',
          Variant = not current13 and 'Primary' or nil,
          Callback = function()
            helper8(false)
          end,
        })
        if current13 then
          table.insert(list5, {
            Title = 'Install',
            Variant = 'Primary',
            Callback = function()
              helper8(true)
            end,
          })
        end
        window:Dialog({
          Title = compute5(options2) == 'Update' and 'Update config' or 'Install config',
          Content = text2,
          Icon = flag3 and 'triangle-alert' or 'download',
          Buttons = list5,
        })
      end, function(arg)
        options2._busy = nil
        notify(false, 'Could not load config', arg)
      end)
    end
    local function helper8(options2)
      if type(options.OnLike) ~= 'function' or options2._liking then
        return
      end
      local flag3 = not options2.Liked
      options2.Liked = flag3
      options2.Likes = math.max(options2.Likes + (flag3 and 1 or -1), 0)
      options2._liking = true
      current10(options2)
      task.spawn(function()
        local current11, current12, current13 = safeCallSync(function()
          return options.OnLike(copyEntry(options2), flag3)
        end)
        options2._liking = nil
        if not current11 or current12 == false then
          options2.Liked = not flag3
          options2.Likes = math.max(options2.Likes + (flag3 and -1 or 1), 0)
          current10(options2)
          notify(false, 'Like not saved', tostring(current13 or 'Try again in a moment'))
        end
      end)
    end
    local function notify2(options2)
      local flag3 = cloudFavorites[options2.Id] == nil
      cloudFavorites[options2.Id] = flag3 and compute4(options2) or nil
      saveSetting('CloudFavorites', cloudFavorites)
      current10(options2)
      window:Notify({
        Title = flag3 and 'Added to favorites' or 'Removed from favorites',
        Content = options2.Name,
        Icon = 'star',
        Duration = 2,
      })
    end
    local function clear4(arg)
      local index = table.find(list3, arg)
      if index then
        table.remove(list3, index)
      end
      data[arg.Id] = nil
      local entry = map[arg.Id]
      if entry then
        Util.dispose(entry.Frame)
        map[arg.Id] = nil
      end
      if #list3 == 0 and not flag2 then
        helper5('empty', helper6())
      end
    end
    local function helper9(options2)
      window:Confirm({
        Title = 'Delete config',
        Content = ([[Remove %s from the cloud? People who installed it keep their copy.]]):format(
          options2.Name
        ),
        Icon = 'trash-2',
        ConfirmText = 'Delete',
        Callback = function()
          task.spawn(function()
            local current11, current12, current13 = safeCallSync(function()
              return options.OnDelete(copyEntry(options2))
            end)
            if not current11 or current12 == false then
              notify(false, 'Delete failed', tostring(current13 or 'Try again in a moment'))
              return
            end
            cloudFavorites[options2.Id] = nil
            saveSetting('CloudFavorites', cloudFavorites)
            clear4(options2)
            animate2(state4.Browse)
            notify(true, 'Config deleted', options2.Name)
          end)
        end,
      })
    end
    local function refresh3(options2)
      local reportReasons = type(options.ReportReasons) == 'table' and options.ReportReasons
        or { 'Broken', 'Spam', 'Inappropriate' }
      local list5 = { { Title = 'Cancel' } }
      for index, reportReason in ipairs(reportReasons) do
        table.insert(list5, {
          Title = tostring(reportReason),
          Callback = function()
            task.spawn(function()
              local current11, current12 = safeCallSync(function()
                return options.OnReport(copyEntry(options2), tostring(reportReason))
              end)
              local flag3 = current11 and current12 ~= false
              notify(
                flag3,
                flag3 and 'Report sent' or 'Report failed',
                flag3 and 'Thanks for letting us know' or 'Try again in a moment'
              )
            end)
          end,
        })
      end
      window:Dialog({
        Title = 'Report config',
        Content = ("What's wrong with %s?"):format(options2.Name),
        Icon = 'flag',
        Buttons = list5,
      })
    end
    local scrollingFrame2 = createScrollingFrame(state4.Detail)
    addPadding(scrollingFrame2, 1, 8, 1, 16)
    createUIListLayout2(scrollingFrame2, 10)
    local function refresh4(control)
      local value4 = type(control) == 'table' and control.Value or nil
      if value4 == nil then
        return 'None'
      elseif type(value4) == 'boolean' then
        return value4 and 'On' or 'Off'
      elseif type(value4) == 'number' then
        return (('%.2f'):format(value4):gsub('%.?0+$', ''))
      elseif type(value4) == 'table' then
        if type(value4.Hex) == 'string' then
          return '#' .. string.upper(value4.Hex)
        elseif type(value4.Colors) == 'table' then
          local name = type(value4.Name) == 'string' and value4.Name or 'Custom'
          if type(value4.Background) == 'string' and value4.Background ~= '' then
            name = name .. (', image')
          end
          return name
        end
        local list5 = {}
        for index, entry in ipairs(value4) do
          list5[index] = tostring(entry)
        end
        return #list5 > 0 and table.concat(list5, ', ') or 'None'
      end
      return tostring(value4)
    end
    local function compute8(control)
      local ok, result = pcall(
        HttpService.JSONEncode,
        HttpService,
        type(control) == 'table' and control.Value or nil
      )
      return ok and result or tostring(control)
    end
    local function animate5()
      local current11 = current2
      if not current11 or not state5.Meta then
        return
      end
      state5.Title.Text = current11.Name
      local list5 = { 'by ' .. current11.Author }
      local result = timeAgo(current11.Updated)
      if result then
        table.insert(list5, 'updated ' .. result)
      end
      if compute6(current11) then
        table.insert(list5, 'made for ' .. current11.Folder)
      end
      state5.Meta.Text = table.concat(list5, '  \194\183  ')
      state5.Stats.Text = ('%s like%s  \194\183  %s install%s'):format(
        compute2(current11.Likes),
        current11.Likes == 1 and '' or 's',
        compute2(current11.Installs),
        current11.Installs == 1 and '' or 's'
      )
      if state5.BuiltFor ~= current11 or state5.BuiltMine ~= current11.Mine then
        state5.BuiltFor, state5.BuiltMine = current11, current11.Mine
        local actions = state5.Actions
        clear(actions)
        local counter5 = 0
        local function animate6(text2, arg, onClick)
          counter5 = counter5 + (1)
          local button4, buttonStroke2 = createSmallButton(
            actions,
            text2,
            { Size = UDim2.new(0, 0, 0, 30), AutomaticSize = Enum.AutomaticSize.X, LayoutOrder = counter5 },
            onClick
          )
          buttonStroke2.TextSize = 13
          if arg == 'Primary' then
            animate(button4, buttonStroke2)
          elseif arg == 'Danger' then
            tween(buttonStroke2, { TextColor3 = Theme.Error }, 0)
          end
          return buttonStroke2
        end
        state5.InstallLabel = animate6('Install', 'Primary', function()
          current9(current11)
        end)
        if type(options.OnLike) == 'function' then
          state5.LikeLabel = animate6('Like', nil, function()
            helper8(current11)
          end)
        end
        state5.FavoriteLabel = animate6('Favorite', nil, function()
          notify2(current11)
        end)
        animate6('Copy code', nil, function()
          helper7(current11, function(text2)
            window:CopyToClipboard(text2, 'Config code')
          end)
        end)
        if current11.Mine then
          if type(options.OnUpdate) == 'function' then
            animate6('Edit', nil, function()
              state2:OpenPublish(current11)
            end)
          end
          if type(options.OnDelete) == 'function' then
            animate6('Delete', 'Danger', function()
              helper9(current11)
            end)
          end
        elseif type(options.OnReport) == 'function' then
          animate6('Report', 'Danger', function()
            refresh3(current11)
          end)
        end
      end
      local result2 = compute5(current11)
      state5.InstallLabel.Text = result2 == 'Update' and 'Update'
        or (result2 == 'Installed' and 'Reinstall' or 'Install')
      if state5.LikeLabel then
        state5.LikeLabel.Text = (current11.Liked and 'Liked' or 'Like')
          .. '  \194\183  '
          .. compute2(current11.Likes)
      end
      state5.FavoriteLabel.Text = cloudFavorites[current11.Id] and 'Favorited' or 'Favorite'
    end
    local function createFrame4(options2, arg)
      local function updateText3(arg2)
        if counter3 == arg then
          state5.Summary.Text = arg2
        end
      end
      helper7(options2, function(code)
        if counter3 ~= arg then
          return
        end
        local current11 = window:DecodeConfig(code)
        if not current11 then
          updateText3('The config code is invalid')
          return
        end
        local result = collectControlValues(window)
        local list5 = {}
        local counter5 = 0
        for key, currentItem in pairs(current11) do
          local entry = window.Flags[key]
          local flag3 = entry ~= nil
          local flag4 = flag3 and compute8(currentItem) ~= compute8(result[key])
          if flag4 then
            counter5 = counter5 + (1)
          end
          table.insert(
            list5,
            {
              Name = entry and entry._searchName ~= '' and entry._searchName or key,
              Value = refresh4(currentItem),
              Known = flag3,
              Changed = flag4,
              Rank = flag4 and 0 or (flag3 and 1 or 2),
            }
          )
        end
        table.sort(list5, function(left, right)
          if left.Rank ~= right.Rank then
            return left.Rank < right.Rank
          end
          return string.lower(left.Name) < string.lower(right.Name)
        end)
        options2.Count = #list5
        state5.Summary.Text = counter5 == 0
            and ('%d settings, all the same as yours'):format(#list5)
          or ('%d settings, %d different from yours'):format(#list5, counter5)
        clear(state5.Rows)
        for index, item in ipairs(list5) do
          if index > 150 then
            helper2(state5.Rows, ('and %d more'):format(#list5 - 150), 12, Theme.Muted, index)
            break
          end
          local frame9 = create(
            'Frame',
            {
              Size = UDim2.new(1, 0, 0, 30),
              BackgroundColor3 = Theme.Surface2,
              BackgroundTransparency = item.Changed and 0 or 0.5,
              BorderSizePixel = 0,
              LayoutOrder = index,
              Parent = state5.Rows,
            }
          )
          addCorner(frame9, UDim.new(0, 7))
          if item.Changed then
            local frame10 = create(
              'Frame',
              {
                AnchorPoint = Vector2.new(0, 0.5),
                Position = UDim2.new(0, 10, 0.5, 0),
                Size = UDim2.fromOffset(6, 6),
                BackgroundColor3 = Theme.Accent,
                BorderSizePixel = 0,
                Parent = frame9,
              }
            )
            addCorner(frame10, UDim.new(1, 0))
          end
          createLabel({
            Position = UDim2.fromOffset(24, 0),
            Size = UDim2.new(0.55, -24, 1, 0),
            Text = item.Known and item.Name or (item.Name .. '  (not in this script)'),
            TextSize = 12,
            TextColor3 = item.Known and Theme.Text or Theme.Muted,
            Parent = frame9,
          })
          createLabel({
            AnchorPoint = Vector2.new(1, 0),
            Position = UDim2.new(1, -10, 0, 0),
            Size = UDim2.new(0.45, -10, 1, 0),
            Text = item.Value,
            TextSize = 12,
            FontFace = Fonts.Regular,
            TextColor3 = item.Changed and Theme.Accent or Theme.Muted,
            TextXAlignment = Enum.TextXAlignment.Right,
            Parent = frame9,
          })
        end
        if map[options2.Id] then
          animate4(map[options2.Id])
        end
      end, updateText3)
    end
    function current8(options2)
      current2 = options2
      counter3 = counter3 + (1)
      local counter5 = counter3
      clear(scrollingFrame2)
      state5 = {}
      scrollingFrame2.CanvasPosition = Vector2.zero
      createSmallButton(
        scrollingFrame2,
        'Back',
        { Size = UDim2.new(0, 0, 0, 28), AutomaticSize = Enum.AutomaticSize.X, LayoutOrder = 1 },
        function()
          animate2(state4.Browse)
        end
      )
      state5.Title = helper2(scrollingFrame2, options2.Name, 20, Theme.Text, 2, Fonts.Bold)
      state5.Meta = helper2(scrollingFrame2, '', 12, Theme.Muted, 3)
      if options2.Description ~= '' then
        helper2(scrollingFrame2, options2.Description, 13, Theme.Text, 4)
      end
      if #options2.Tags > 0 then
        local frame9 = create(
          'Frame',
          {
            Size = UDim2.new(1, 0, 0, 0),
            AutomaticSize = Enum.AutomaticSize.Y,
            BackgroundTransparency = 1,
            LayoutOrder = 5,
            Parent = scrollingFrame2,
          }
        )
        createUIListLayout(frame9, 4, true)
        for index, tag in ipairs(options2.Tags) do
          helper(frame9, tag, index)
        end
      end
      state5.Stats = helper2(scrollingFrame2, '', 12, Theme.Muted, 6)
      state5.Actions = create(
        'Frame',
        {
          Size = UDim2.new(1, 0, 0, 0),
          AutomaticSize = Enum.AutomaticSize.Y,
          BackgroundTransparency = 1,
          LayoutOrder = 7,
          Parent = scrollingFrame2,
        }
      )
      createUIListLayout(state5.Actions, 6, true)
      create(
        'Frame',
        {
          Size = UDim2.new(1, 0, 0, 1),
          BackgroundColor3 = Theme.Stroke,
          BorderSizePixel = 0,
          LayoutOrder = 8,
          Parent = scrollingFrame2,
        }
      )
      helper2(scrollingFrame2, 'Settings', 14, Theme.Text, 9, Fonts.Bold)
      state5.Summary = helper2(scrollingFrame2, 'Loading settings...', 12, Theme.Muted, 10)
      state5.Rows = create(
        'Frame',
        {
          Size = UDim2.new(1, 0, 0, 0),
          AutomaticSize = Enum.AutomaticSize.Y,
          BackgroundTransparency = 1,
          LayoutOrder = 11,
          Parent = scrollingFrame2,
        }
      )
      createUIListLayout2(state5.Rows, 4)
      animate5()
      animate2(state4.Detail)
      createFrame4(options2, counter5)
    end
    function current10(arg)
      local entry = map[arg.Id]
      if entry then
        animate4(entry)
      end
      if current2 == arg and current == state4.Detail then
        animate5()
      end
    end
    local state6 = { Mode = 'Publish', Record = nil, Source = false, Tags = {}, Busy = false }
    local scrollingFrame3 = createScrollingFrame(state4.Publish)
    addPadding(scrollingFrame3, 1, 8, 1, 16)
    createUIListLayout2(scrollingFrame3, 8)
    createSmallButton(
      scrollingFrame3,
      'Back',
      { Size = UDim2.new(0, 0, 0, 28), AutomaticSize = Enum.AutomaticSize.X, LayoutOrder = 1 },
      function()
        animate2(state6.Mode == 'Edit' and state6.Record and state4.Detail or state4.Browse)
      end
    )
    local result = helper2(scrollingFrame3, 'Publish a config', 20, Theme.Text, 2, Fonts.Bold)
    helper2(scrollingFrame3, 'Name', 12, Theme.Muted, 3)
    local frame9 = createFrame(scrollingFrame3, 4, 'What is it for?', buttonHeight, value2)
    helper2(scrollingFrame3, 'Description', 12, Theme.Muted, 5)
    local frame10 =
      createFrame(scrollingFrame3, 6, 'What does it do, and how should people use it?', 90, amount)
    local result2 = helper2(scrollingFrame3, 'Tags', 12, Theme.Muted, 7)
    local frame11 = create(
      'Frame',
      {
        Size = UDim2.new(1, 0, 0, 0),
        AutomaticSize = Enum.AutomaticSize.Y,
        BackgroundTransparency = 1,
        LayoutOrder = 8,
        Parent = scrollingFrame3,
      }
    )
    createUIListLayout(frame11, 6, true)
    result2.Visible = #tags > 0 and amount3 > 0
    frame11.Visible = result2.Visible
    helper2(scrollingFrame3, 'Settings to share', 12, Theme.Muted, 9)
    local frame12 = create(
      'Frame',
      {
        Size = UDim2.new(1, 0, 0, 0),
        AutomaticSize = Enum.AutomaticSize.Y,
        BackgroundTransparency = 1,
        LayoutOrder = 10,
        Parent = scrollingFrame3,
      }
    )
    createUIListLayout(frame12, 6, true)
    local result3 = helper2(scrollingFrame3, '', 12, Theme.Muted, 11)
    local result4 = helper2(scrollingFrame3, '', 12, Theme.Muted, 12)
    local result5 = helper2(scrollingFrame3, '', 12, Theme.Error, 13)
    result5.Visible = false
    local frame13 = create(
      'Frame',
      { Size = UDim2.new(1, 0, 0, 32), BackgroundTransparency = 1, LayoutOrder = 14, Parent = scrollingFrame3 }
    )
    createUIListLayout(frame13, 6)
    local button4, buttonStroke2 = createSmallButton(
      frame13,
      'Publish',
      { Size = UDim2.new(0, 0, 1, 0), AutomaticSize = Enum.AutomaticSize.X, LayoutOrder = 1 },
      function()
        state2:_submit()
      end
    )
    animate(button4, buttonStroke2)
    createSmallButton(
      frame13,
      'Cancel',
      { Size = UDim2.new(0, 0, 1, 0), AutomaticSize = Enum.AutomaticSize.X, LayoutOrder = 2 },
      function()
        animate2(state6.Mode == 'Edit' and state6.Record and state4.Detail or state4.Browse)
      end
    )
    local map4 = {}
    local function updateText3()
      for key, entry in pairs(map4) do
        entry.Set(table.find(state6.Tags, key) ~= nil)
      end
      result2.Text = amount3 > 0 and ('Tags  (%d/%d)'):format(#state6.Tags, amount3) or 'Tags'
    end
    for index, tag in ipairs(tags) do
      tag = tostring(tag)
      map4[tag] = createTextButton2(frame11, tag, index, function()
        local index2 = table.find(state6.Tags, tag)
        if index2 then
          table.remove(state6.Tags, index2)
        elseif #state6.Tags < amount3 then
          table.insert(state6.Tags, tag)
        else
          notify(false, 'Too many tags', ('Pick up to %d'):format(amount3))
        end
        updateText3()
      end)
    end
    local function helper10(arg)
      if state6.Source == 'Keep' then
        return nil, state6.Record and state6.Record.Count
      elseif state6.Source then
        local current11, current12 = window:ExportConfig(state6.Source)
        if not current11 then
          return nil, nil, current12
        end
        return current11, compute(current11)
      end
      local ok, result6 = pcall(
        encodeConfigPayload,
        window,
        arg ~= '' and arg or 'Cloud config',
        collectControlValues(window)
      )
      if not ok then
        return nil, nil, 'could not encode your settings'
      end
      return result6, compute(result6)
    end
    local map5 = {}
    local function updateText4()
      for key, entry in pairs(map5) do
        entry.Set(key == (state6.Source or '*current'))
      end
      local _, current12, current13 = helper10(trim(frame9.Text))
      if current13 then
        result3.Text = tostring(current13)
      elseif state6.Source == 'Keep' then
        result3.Text = 'Keeps the settings already published'
          .. (current12 and (' (' .. current12 .. ')') or '')
      else
        result3.Text = ('%d setting%s from %s'):format(
          current12 or 0,
          current12 == 1 and '' or 's',
          state6.Source or 'your current settings'
        )
      end
    end
    local function refresh5()
      clear(frame12)
      map5 = {}
      local counter5 = 0
      local function helper11(arg, arg2)
        counter5 = counter5 + (1)
        map5[arg] = createTextButton2(frame12, arg2, counter5, function()
          state6.Source = arg ~= '*current' and arg or false
          updateText4()
        end)
      end
      if state6.Mode == 'Edit' then
        helper11('Keep', 'Keep published settings')
      end
      helper11('*current', 'Current settings')
      for index, item in ipairs(window:ListConfigs()) do
        helper11(item, item)
      end
      updateText4()
    end
    local function updateText5(value4)
      result5.Text = tostring(value4)
      result5.Visible = true
    end
    function state2:OpenPublish(value4)
      local entry = type(value4) == 'table' and value4.Id and data[value4.Id] or nil
      if entry then
        state6.Mode, state6.Record = 'Edit', entry
        state6.Source = 'Keep'
        state6.Tags = table.clone(entry.Tags)
        frame9.Text = entry.Name
        frame10.Text = entry.Description
      elseif state6.Mode == 'Edit' then
        state6.Mode, state6.Record, state6.Source, state6.Tags = 'Publish', nil, false, {}
        frame9.Text = ''
        frame10.Text = ''
      end
      result.Text = entry and 'Edit config' or 'Publish a config'
      buttonStroke2.Text = entry and 'Save changes' or 'Publish'
      result5.Visible = false
      local result6 = isNameHidden()
      result4.Text = result6 and ('Your name is hidden, so you publish as ' .. text)
        or ('You publish as ' .. LocalPlayer.DisplayName)
      updateText3()
      refresh5()
      scrollingFrame3.CanvasPosition = Vector2.zero
      animate2(state4.Publish)
    end
    frame9:GetPropertyChangedSignal('Text'):Connect(function()
      result5.Visible = false
    end)
    function state2:_submit()
      if state6.Busy then
        return
      end
      local text2 = trim(frame9.Text)
      if text2 == '' then
        updateText5('Give your config a name')
        return
      end
      local current11, current12, current13 = helper10(text2)
      if current13 then
        updateText5(current13)
        return
      end
      if state6.Source ~= 'Keep' and (current12 or 0) == 0 then
        updateText5('There are no settings to share')
        return
      end
      local record = state6.Mode == 'Edit' and state6.Record or nil
      local onUpdate = record and options.OnUpdate or options.OnPublish
      if type(onUpdate) ~= 'function' then
        updateText5(record and "Editing isn't available" or "Publishing isn't available")
        return
      end
      local result6 = isNameHidden()
      local state7 = {
        Name = text2,
        Description = trim(frame10.Text),
        Tags = table.clone(state6.Tags),
        Code = current11,
        Count = current12,
        Folder = window.ConfigFolder,
        Author = result6 and text or LocalPlayer.DisplayName,
        AuthorId = not result6 and LocalPlayer.UserId or nil,
        OwnerId = LocalPlayer.UserId,
        Streamer = result6,
      }
      state6.Busy = true
      buttonStroke2.Text = record and 'Saving...' or 'Publishing...'
      result5.Visible = false
      task.spawn(function()
        local current14, current15, current16 = safeCallSync(function()
          if record then
            return onUpdate(copyEntry(record), state7)
          end
          return onUpdate(state7)
        end)
        state6.Busy = false
        buttonStroke2.Text = record and 'Save changes' or 'Publish'
        if not current14 or current15 == false then
          if not current14 then
            warn('[Darksoul UI] cloud publish error: ' .. tostring(current15))
          end
          updateText5(
            current14 and current16 and tostring(current16) or 'Something went wrong, try again'
          )
          return
        end
        local copy = table.clone(state7)
        copy.Code = current11 or (record and record.Code)
        copy.Updated = os.time()
        if type(current15) == 'table' then
          for key, currentItem in pairs(current15) do
            copy[key] = currentItem
          end
        end
        if record then
          copy.Id = record.Id
          refresh(copy)
          if cloudFavorites[record.Id] then
            cloudFavorites[record.Id] = compute4(record)
            saveSetting('CloudFavorites', cloudFavorites)
          end
          current10(record)
          notify(true, 'Config updated', text2)
          current8(record)
        else
          frame9.Text = ''
          frame10.Text = ''
          state6.Tags = {}
          state6.Source = false
          if type(current15) == 'table' then
            copy.Mine = true
            local result7 = refresh(copy)
            if state3.Filter == 'All' or state3.Filter == 'Mine' then
              table.insert(list3, 1, result7)
              clear3()
              helper5(nil)
            end
            notify(true, 'Config published', text2)
            current8(result7)
          else
            notify(true, 'Config published', text2)
            animate2(state4.Browse)
            current5(false)
          end
        end
      end)
    end
    function state2:Refresh()
      current5(false)
    end
    function state2:LoadMore()
      if not flag2 then
        current5(true)
      end
    end
    function state2:SetConfigs(value4, arg)
      counter2 = counter2 + (1)
      animate3(false)
      clear2()
      list3 = {}
      for index, item in ipairs(type(value4) == 'table' and value4 or {}) do
        local result6 = refresh(item)
        if result6 then
          table.insert(list3, result6)
        end
      end
      flag = arg == true
      clear3()
      smallButton.Visible = flag
      helper5(#list3 == 0 and 'empty' or nil, helper6())
    end
    function state2:AddConfigs(options2, arg)
      counter2 = counter2 + (1)
      animate3(false)
      clear2()
      for index, item in ipairs(type(options2) == 'table' and options2 or {}) do
        local result6 = refresh(item)
        if result6 and not table.find(list3, result6) then
          table.insert(list3, result6)
          createTextButton3(result6, #list3)
        end
      end
      flag = arg == true
      smallButton.Visible = flag
      helper5(#list3 == 0 and 'empty' or nil, helper6())
    end
    function state2:UpdateConfig(value4, value5)
      local entry = data[tostring(value4)]
      if entry and type(value5) == 'table' then
        local copy = table.clone(value5)
        copy.Id = entry.Id
        refresh(copy)
        current10(entry)
      end
    end
    function state2:RemoveConfig(value4)
      local entry = data[tostring(value4)]
      if entry then
        clear4(entry)
        if current2 == entry and current == state4.Detail then
          animate2(state4.Browse)
        end
      end
    end
    function state2:SetLoading(value4)
      counter2 = counter2 + (1)
      animate3(value4 == true)
      clear2()
      if flag2 then
        createFrame3(4)
        helper5(nil)
      end
    end
    function state2:SetError(value4)
      counter2 = counter2 + (1)
      animate3(false)
      clear2()
      helper5(value4 and 'error' or nil, tostring(value4 or ''))
    end
    function state2:Open(value4)
      if not window:_allow(tab) then return end
      local entry = data[tostring(value4)]
      if entry then
        window:SelectTab(tab)
        current8(entry)
      end
    end
    function state2:Back()
      animate2(state4.Browse)
    end
    function state2:GetQuery()
      return table.clone(state3)
    end
    function state2:GetFavorites()
      local list5 = {}
      for key, cloudFavorite in pairs(cloudFavorites) do
        local copy = table.clone(cloudFavorite)
        copy.Id = key
        table.insert(list5, copy)
      end
      return list5
    end
    function state2:GetInstalled()
      local list5 = {}
      for key, cloudInstalledItem in pairs(cloudInstalled) do
        table.insert(
          list5,
          {
            Id = key,
            Name = cloudInstalledItem.Name,
            Updated = cloudInstalledItem.Updated,
            Record = cloudInstalledItem.Record,
          }
        )
      end
      return list5
    end
    updateText2(true)
    animate2(state4.Browse)
    local flag3 = false
    local function onSignal4()
      if not flag3 and tab._page.Visible and window:_allow(tab, true) then
        flag3 = true
        current5(false)
      end
    end
    tab._page:GetPropertyChangedSignal('Visible'):Connect(onSignal4)
    if type(options.OnFetch) ~= 'function' then
      flag3 = true
      helper5('empty', helper6())
    else
      task.defer(onSignal4)
    end
    return state2
  end
  Window.CreateCloudConfigs = Window.CloudConfigs
  Window.CloudConfig = Window.CloudConfigs
  Window.CreateCloudConfig = Window.CloudConfigs
  -- Badges are optional and must leave enough space for the tab title.
  function Container:SetBadge(value)
    if not self._button or not self._label then return false end
    if value == false or value == '' then value = nil end
    self._badgeValue = value
    if value == nil then
      if self._badge then self._badge.Visible = false end
      if self._plainLabelSize then self._label.Size = self._plainLabelSize end
      return true
    end
    if not self._badge then
      self._plainLabelSize = self._label.Size
      self._badge = createLabel({
        Name = 'Badge', Size = UDim2.fromOffset(36, 18),
        AnchorPoint = Vector2.new(1, 0.5), Position = UDim2.new(1, -6, 0.5, 0),
        TextSize = 11, TextColor3 = Theme.Accent, TextXAlignment = Enum.TextXAlignment.Center,
        LayoutOrder = 3, BackgroundColor3 = Theme.Surface3, BackgroundTransparency = 0.1,
        Parent = self._button,
      })
      addCorner(self._badge, UDim.new(0, 5))
    end
    self._badge.Text = tostring(value)
    self._badge.Visible = true
    if not self._isSubTab then
      local size = self._plainLabelSize
      self._label.Size = UDim2.new(size.X.Scale, size.X.Offset - 40, size.Y.Scale, size.Y.Offset)
    end
    return true
  end
  function Container:GetBadge()
    return self._badgeValue
  end
  -- Window:Dialog(options): Opens a modal dialog. Options: Title, Content, Icon, Buttons, CloseOnBackdrop, OnCancel.
  function Window:Dialog(options)
    options = normalizeOptions(options, { Text = 'Content', Message = 'Content' })
    if self._dialog then
      self._dialog.Close()
    end
    local value = 300
    local value2 = 18
    local button = create(
      'TextButton',
      {
        Size = UDim2.fromScale(1, 1),
        BackgroundColor3 = Color3.new(0, 0, 0),
        BackgroundTransparency = 1,
        Text = '',
        AutoButtonColor = false,
        ZIndex = 40,
        Parent = self.Body,
      }
    )
    local frame = create(
      'Frame',
      {
        AnchorPoint = Vector2.new(0.5, 0.5),
        Position = UDim2.new(0.5, 0, 0.5, 10),
        Size = UDim2.fromOffset(value, 120),
        BackgroundColor3 = Theme.Background,
        BackgroundTransparency = 1,
        BorderSizePixel = 0,
        ZIndex = 41,
        Parent = button,
      }
    )
    addCorner(frame, UDim.new(0, 10))
    local stroke = addStroke(frame, Theme.Stroke, 1)
    local scale = create('UIScale', { Scale = 0.94, Parent = frame })
    local list = {}
    local value3 = 0
    if options.Icon then
      local iconHolder, icon =
        createIcon(frame, options.Icon, Theme.Accent, UDim2.new(0, value2, 0, value2 + 9))
      icon.ImageTransparency = 1
      iconHolder.ZIndex = 42
      icon.ZIndex = 42
      table.insert(list, { icon, 'ImageTransparency', 0 })
      value3 = 24
    end
    local label = createLabel({
      Position = UDim2.fromOffset(value2 + value3, value2),
      Size = UDim2.new(1, -(value2 * 2 + value3), 0, 18),
      Text = options.Title or 'Are you sure?',
      TextSize = 15,
      TextTransparency = 1,
      ZIndex = 42,
      Parent = frame,
    })
    table.insert(list, { label, 'TextTransparency', 0 })
    local value4 = 0
    if options.Content then
      local label2 = createLabel({
        Position = UDim2.fromOffset(value2, value2 + 24),
        Size = UDim2.new(1, -value2 * 2, 0, 0),
        AutomaticSize = Enum.AutomaticSize.Y,
        Text = options.Content,
        TextSize = 13,
        FontFace = Fonts.Regular,
        TextColor3 = Theme.Muted,
        TextWrapped = true,
        TextTransparency = 1,
        TextTruncate = Enum.TextTruncate.None,
        TextYAlignment = Enum.TextYAlignment.Top,
        ZIndex = 42,
        Parent = frame,
      })
      table.insert(list, { label2, 'TextTransparency', 0 })
      value4 = math.max(label2.TextBounds.Y, 16) + 6
      label2:GetPropertyChangedSignal('TextBounds'):Connect(function()
        local textSize = math.max(label2.TextBounds.Y, 16) + 6
        if textSize ~= value4 then
          value4 = textSize
          frame.Size = UDim2.fromOffset(value, value2 + 24 + value4 + 12 + 34 + value2)
          local buttonRow = frame:FindFirstChild('ButtonRow')
          if buttonRow then
            buttonRow.Position = UDim2.fromOffset(value2, value2 + 24 + value4 + 12)
          end
        end
      end)
    end
    local buttonRow = create(
      'Frame',
      {
        Name = 'ButtonRow',
        Position = UDim2.fromOffset(value2, value2 + 24 + value4 + 12),
        Size = UDim2.new(1, -value2 * 2, 0, 34),
        BackgroundTransparency = 1,
        ZIndex = 42,
        Parent = frame,
      }
    )
    create(
      'UIListLayout',
      {
        FillDirection = Enum.FillDirection.Horizontal,
        HorizontalAlignment = Enum.HorizontalAlignment.Right,
        SortOrder = Enum.SortOrder.LayoutOrder,
        Padding = UDim.new(0, 8),
        Parent = buttonRow,
      }
    )
    frame.Size = UDim2.fromOffset(value, value2 + 24 + value4 + 12 + 34 + value2)
    local state = {}
    local flag = false
    function state.Close()
      if flag then
        return
      end
      flag = true
      if self._dialog == state then
        self._dialog = nil
      end
      tween(button, { BackgroundTransparency = 1 }, 0.18)
      tween(
        frame,
        { BackgroundTransparency = 1, Position = UDim2.new(0.5, 0, 0.5, 8) },
        0.18,
        Enum.EasingStyle.Quint
      )
      tween(scale, { Scale = 0.96 }, 0.18, Enum.EasingStyle.Quint)
      tween(stroke, { Transparency = 1 }, 0.12)
      for index, item in ipairs(list) do
        tween(item[1], { [item[2]] = 1 }, 0.12)
      end
      task.delay(0.2, function()
        Util.dispose(button)
      end)
    end
    for index, item in ipairs(options.Buttons or {}) do
      local flag2 = item.Variant == 'Primary'
      local button2 = create(
        'TextButton',
        {
          Size = UDim2.fromOffset(0, 34),
          AutomaticSize = Enum.AutomaticSize.X,
          BackgroundColor3 = flag2 and Theme.Accent or Theme.Surface2,
          BackgroundTransparency = 1,
          BorderSizePixel = 0,
          Text = '',
          AutoButtonColor = false,
          ClipsDescendants = true,
          LayoutOrder = index,
          ZIndex = 43,
          Parent = buttonRow,
        }
      )
      addCorner(button2, UDim.new(0, 7))
      local stroke2 = addStroke(button2, flag2 and Theme.Accent or Theme.Stroke, 1)
      addPadding(button2, 14, 14)
      local label2 = createLabel({
        Size = UDim2.new(0, 0, 1, 0),
        AutomaticSize = Enum.AutomaticSize.X,
        Text = item.Title or item.Name or 'OK',
        TextSize = 13,
        TextColor3 = flag2 and Theme.AccentDark or Theme.Text,
        TextXAlignment = Enum.TextXAlignment.Center,
        TextTransparency = 1,
        ZIndex = 44,
        Parent = button2,
      })
      local value5 = flag2 and 0.12 or 0
      local value6 = flag2 and 0.4 or 0
      table.insert(list, { button2, 'BackgroundTransparency', value5 })
      table.insert(list, { stroke2, 'Transparency', value6 })
      table.insert(list, { label2, 'TextTransparency', 0 })
      button2.MouseEnter:Connect(function()
        if flag then
          return
        end
        if flag2 then
          tween(button2, { BackgroundTransparency = 0 }, 0.12)
          tween(stroke2, { Transparency = 0 }, 0.12)
        else
          tween(stroke2, { Color = Theme.StrokeHover }, 0.12)
        end
      end)
      button2.MouseLeave:Connect(function()
        if flag then
          return
        end
        if flag2 then
          tween(button2, { BackgroundTransparency = value5 }, 0.2)
          tween(stroke2, { Transparency = value6 }, 0.2)
        else
          tween(stroke2, { Color = Theme.Stroke }, 0.2)
        end
      end)
      button2.MouseButton1Click:Connect(function()
        state.Close()
        safeCall(item.Callback)
      end)
    end
    if options.CloseOnBackdrop ~= false then
      button.MouseButton1Click:Connect(function()
        state.Close()
        safeCall(options.OnCancel)
      end)
    end
    self._dialog = state
    tween(button, { BackgroundTransparency = 0.45 }, 0.25)
    tween(
      frame,
      { BackgroundTransparency = 0, Position = UDim2.fromScale(0.5, 0.5) },
      0.3,
      Enum.EasingStyle.Quint
    )
    tween(stroke, { Transparency = 0 }, 0.25)
    tween(scale, { Scale = 1 }, 0.4, Enum.EasingStyle.Back)
    for index, item in ipairs(list) do
      tween(item[1], { [item[2]] = item[3] }, 0.25)
    end
    return state
  end
  -- Window:Confirm(options): Opens a confirm dialog. Options: Title, Content, ConfirmText, CancelText, Callback, OnCancel.
  function Window:Confirm(options)
    options = normalizeOptions(options, { Text = 'Content', Message = 'Content' })
    return self:Dialog({
      Title = options.Title or 'Are you sure?',
      Content = options.Content,
      Icon = options.Icon,
      OnCancel = options.OnCancel,
      Buttons = {
        { Title = options.CancelText or 'Cancel', Callback = options.OnCancel },
        { Title = options.ConfirmText or 'Confirm', Variant = 'Primary', Callback = options.Callback },
      },
    })
  end

  ------------------------------------------------------------------------------
  -- INPUT LISTENERS & POPUPS
  ------------------------------------------------------------------------------
  function Window:_listen(event, callback, owner)
    if self._destroyed then return function() end end
    local function writable()
      local list = self._inputListeners[event]
      if self._dispatching[list] then
        list = table.clone(list)
        self._inputListeners[event] = list
      end
      return list
    end
    table.insert(writable(), callback)
    if event == 'Render' and not self._renderConnection then
      self._renderConnection = RunService.RenderStepped:Connect(self._renderDispatch)
    end
    local function disconnect()
      local list = writable()
      local i = table.find(list, callback)
      if i then table.remove(list, i) end
      if event == 'Render' and #list == 0 and self._renderConnection then
        self._renderConnection:Disconnect()
        self._renderConnection = nil
      end
    end
    if owner then
      owner._listeners = owner._listeners or {}
      table.insert(owner._listeners, disconnect)
    end
    return disconnect
  end

  function Window:_refreshActivity()
    if self._destroyed then return end
    if self._popLayer then self._popLayer.Visible = self.Open and not self.Minimized end
    if self._refreshHome then self._refreshHome() end
    for viewport, refresh in pairs(self._viewports) do
      if not viewport._destroyed then refresh() end
    end
  end
  -- Window:_indicatorY(arg): (internal) Indicator y.
  function Window:_indicatorY(arg)
    local tabStack = self._tabStack
    return (arg._button.AbsolutePosition.Y - tabStack.AbsolutePosition.Y) / self.Scale.Scale
      + tabStack.Position.Y.Offset
  end
  -- Window:_placeIndicator(arg): (internal) Place indicator.
  function Window:_placeIndicator(arg)
    local indicator = self.Indicator
    local current = self:_indicatorY(arg)
    if not indicator.Visible then
      indicator.Visible = true
      indicator.Position = UDim2.fromOffset(8, current)
      indicator.BackgroundTransparency = 1
      tween(indicator, { BackgroundTransparency = 0.35 }, 0.3)
    end
    tween(indicator, { Position = UDim2.fromOffset(8, current) }, 0.45, Enum.EasingStyle.Quint)
  end
  -- Window:_overflowHint(arg, gui, arg2, arg3, arg4): (internal) Overflow hint.
  function Window:_overflowHint(arg, gui, arg2, arg3, arg4)
    local frame = create(
      'Frame',
      {
        AnchorPoint = gui.AnchorPoint,
        Position = gui.Position,
        Size = gui.Size,
        BackgroundTransparency = 1,
        ZIndex = 3,
        Parent = arg,
      }
    )
    local function onSignal()
      frame.Position = gui.Position
      frame.Size = gui.Size
      frame.Visible = gui.Visible
    end
    for index, item in ipairs({ 'Position', 'Size', 'Visible' }) do
      gui:GetPropertyChangedSignal(item):Connect(onSignal)
    end
    local function compute(vector)
      return arg3 and vector.Y or vector.X
    end
    local function helper()
      return self.Scale and self.Scale.Scale or 1
    end
    local function animate(arg5)
      local value = compute(gui.AbsoluteWindowSize) / helper()
      local amount = math.max(compute(gui.AbsoluteCanvasSize) / helper() - value, 0)
      local amount2 = math.clamp(compute(gui.CanvasPosition) + arg5 * value * 0.75, 0, amount)
      tween(
        gui,
        { CanvasPosition = arg3 and Vector2.new(0, amount2) or Vector2.new(amount2, 0) },
        0.35,
        Enum.EasingStyle.Quint
      )
    end
    local map = {}
    for index, item in ipairs({ -1, 1 }) do
      local flag = item > 0
      local frame2 = create(
        'Frame',
        {
          AnchorPoint = arg3 and Vector2.new(0, flag and 1 or 0) or Vector2.new(flag and 1 or 0, 0),
          Position = arg3 and UDim2.fromScale(0, flag and 1 or 0)
            or UDim2.fromScale(flag and 1 or 0, 0),
          Size = arg3 and UDim2.new(1, 0, 0, 34) or UDim2.new(0, 48, 1, 0),
          BackgroundColor3 = arg4,
          BackgroundTransparency = 1,
          BorderSizePixel = 0,
          Visible = false,
          Parent = frame,
        }
      )
      create(
        'UIGradient',
        {
          Rotation = arg3 and (flag and 270 or 90) or (flag and 180 or 0),
          Transparency = NumberSequence.new({
            NumberSequenceKeypoint.new(0, 0),
            NumberSequenceKeypoint.new(0.4, 0.2),
            NumberSequenceKeypoint.new(1, 1),
          }),
          Parent = frame2,
        }
      )
      local size = arg3 and UDim2.new(0.5, 0, flag and 1 or 0, flag and -5 or 5)
        or UDim2.new(flag and 1 or 0, flag and -2 or 2, 0.5, 0)
      local button = create(
        'TextButton',
        {
          AnchorPoint = arg3 and Vector2.new(0.5, flag and 1 or 0)
            or Vector2.new(flag and 1 or 0, 0.5),
          Position = size,
          Size = UDim2.fromOffset(0, 20),
          AutomaticSize = Enum.AutomaticSize.X,
          BackgroundColor3 = Theme.Surface3,
          BackgroundTransparency = 1,
          BorderSizePixel = 0,
          Text = '',
          AutoButtonColor = false,
          Visible = false,
          ZIndex = 2,
          Parent = frame,
        }
      )
      addCorner(button, UDim.new(1, 0))
      local stroke = addStroke(button, Theme.Stroke, 1)
      addPadding(button, 7, 7)
      create(
        'UIListLayout',
        {
          FillDirection = Enum.FillDirection.Horizontal,
          VerticalAlignment = Enum.VerticalAlignment.Center,
          SortOrder = Enum.SortOrder.LayoutOrder,
          Padding = UDim.new(0, 3),
          Parent = button,
        }
      )
      local image = create(
        'ImageLabel',
        {
          Size = UDim2.fromOffset(12, 12),
          BackgroundTransparency = 1,
          ImageColor3 = Theme.Accent,
          ImageTransparency = 1,
          ScaleType = Enum.ScaleType.Fit,
          LayoutOrder = 1,
          ZIndex = 2,
          Parent = button,
        }
      )
      setIcon(
        image,
        arg3 and (flag and 'chevron-down' or 'chevron-up')
          or (flag and 'chevron-right' or 'chevron-left')
      )
      local text = 'ImageTransparency'
      if image.Image == '' then
        Util.dispose(image)
        image = createLabel({
          Size = UDim2.fromOffset(10, 20),
          Text = '\226\128\186',
          TextSize = 16,
          TextColor3 = Theme.Accent,
          TextTransparency = 1,
          TextXAlignment = Enum.TextXAlignment.Center,
          TextTruncate = Enum.TextTruncate.None,
          Rotation = arg3 and (flag and 90 or -90) or (flag and 0 or 180),
          LayoutOrder = 1,
          ZIndex = 2,
          Parent = button,
        })
        text = 'TextTransparency'
      end
      local label = createLabel({
        Size = UDim2.new(0, 0, 1, 0),
        AutomaticSize = Enum.AutomaticSize.X,
        Text = '',
        TextSize = 11,
        TextColor3 = Theme.Text,
        TextTransparency = 1,
        TextTruncate = Enum.TextTruncate.None,
        Visible = false,
        LayoutOrder = 2,
        ZIndex = 2,
        Parent = button,
      })
      button.MouseEnter:Connect(function()
        if not isTouchInput() then
          tween(stroke, { Color = Theme.StrokeHover }, 0.12)
        end
      end)
      button.MouseLeave:Connect(function()
        tween(stroke, { Color = Theme.Stroke }, 0.2)
      end)
      button.MouseButton1Click:Connect(function()
        animate(item)
      end)
      map[item] = {
        Direction = item,
        Fade = frame2,
        Chip = button,
        Stroke = stroke,
        Arrow = image,
        ArrowFade = text,
        Count = label,
        Home = size,
        Shown = false,
        Generation = 0,
      }
    end
    local function animate2(arg5, arg6)
      if arg5.Shown == arg6 then
        return
      end
      arg5.Shown = arg6
      arg5.Generation = arg5.Generation + (1)
      local value = arg5.Home
        + (
          arg3 and UDim2.fromOffset(0, arg5.Direction * 6) or UDim2.fromOffset(
            arg5.Direction * 6,
            0
          )
        )
      local value2 = arg6 and 0 or 1
      if arg6 then
        arg5.Fade.Visible = true
        arg5.Chip.Visible = true
        arg5.Chip.Position = value
        tween(
          arg5.Chip,
          { Position = arg5.Home, BackgroundTransparency = 0.08 },
          0.3,
          Enum.EasingStyle.Quint
        )
      else
        tween(
          arg5.Chip,
          { Position = value, BackgroundTransparency = 1 },
          0.2,
          Enum.EasingStyle.Quint
        )
        local generation = arg5.Generation
        task.delay(0.21, function()
          if arg5.Generation == generation then
            arg5.Fade.Visible = false
            arg5.Chip.Visible = false
          end
        end)
      end
      tween(arg5.Fade, { BackgroundTransparency = value2 }, 0.2)
      tween(arg5.Stroke, { Transparency = value2 }, 0.2)
      tween(arg5.Arrow, { [arg5.ArrowFade] = value2 }, 0.2)
      tween(arg5.Count, { TextTransparency = value2 }, 0.2)
    end
    local function onSignal2()
      local result = compute(gui.AbsoluteWindowSize)
      local value = (compute(gui.AbsoluteCanvasSize) - result) / helper()
      local result2 = compute(gui.CanvasPosition)
      local result3 = compute(gui.AbsolutePosition)
      local counter, counter2 = 0, 0
      for index, child in ipairs(arg2:GetChildren()) do
        if child:IsA('GuiObject') and child.Visible and compute(child.AbsoluteSize) > 0 then
          local size = compute(child.AbsolutePosition) + compute(child.AbsoluteSize) / 2 - result3
          if size < 0 then
            counter = counter + (1)
          elseif size > result then
            counter2 = counter2 + (1)
          end
        end
      end
      for key, entry in pairs(map) do
        local counter3 = key < 0 and counter or counter2
        entry.Count.Text = tostring(counter3)
        entry.Count.Visible = counter3 > 0
        animate2(entry, value > 1 and (key < 0 and result2 > 1 or key > 0 and result2 < value - 1))
      end
    end
    for index, item in ipairs({ 'CanvasPosition', 'AbsoluteCanvasSize', 'AbsoluteWindowSize' }) do
      gui:GetPropertyChangedSignal(item):Connect(onSignal2)
    end
    task.defer(onSignal2)
  end
  -- Window:_scrollTabIntoView(arg): (internal) Scroll tab into view.
  function Window:_scrollTabIntoView(arg)
    local tabList = self.TabList
    local scale: number = self.Scale.Scale
    local position: number = (arg._button.AbsolutePosition.Y - tabList.AbsolutePosition.Y) / scale
      + tabList.CanvasPosition.Y
    local size: number = position + arg._button.AbsoluteSize.Y / scale
    local value: number = tabList.AbsoluteWindowSize.Y / scale
    local y: number = tabList.CanvasPosition.Y
    if position - 8 < y then
      y = position - 8
    elseif size + 8 > y + value then
      y = size + 8 - value
    else
      return
    end
    tween(
      tabList,
      { CanvasPosition = Vector2.new(0, math.max(0, y)) },
      0.35,
      Enum.EasingStyle.Quint
    )
  end
  -- Window:_closePopups(): (internal) Close popups.
  function Window:_closePopups()
    if self._closePopup then
      self._closePopup()
    end
  end
  -- Window:_popoutLayer(): (internal) Popout layer.
  function Window:_popoutLayer()
    if self._popLayer then
      return self._popLayer
    end
    local popOuts = create(
      'Frame',
      { Name = 'PopOuts', Size = UDim2.fromScale(1, 1), BackgroundTransparency = 1, ZIndex = 20, Parent = self.Gui }
    )
    local scale = create('UIScale', { Parent = popOuts })
    self._popLayer = popOuts
    self._popPanels = {}
    local function syncLayer()
      local amount = math.max(self.Scale.Scale, 0.05)
      if math.abs(scale.Scale - amount) > 1e-4 then
        scale.Scale = amount
        popOuts.Size = UDim2.fromScale(1 / amount, 1 / amount)
      end
      popOuts.Visible = self.Open and not self.Minimized and not self._destroyed
    end
    table.insert(self._connections, self.Scale:GetPropertyChangedSignal('Scale'):Connect(syncLayer))
    syncLayer()
    return popOuts
  end
  -- Window:_popupHost(arg): (internal) Popup host.
  function Window:_popupHost(arg)
    local popLayer = self._popLayer
    if popLayer and arg and arg:IsDescendantOf(popLayer) then
      return popLayer
    end
    return self.Body
  end
  -- Window:_overPopout(point): (internal) Over popout.
  function Window:_overPopout(point)
    local popLayer = self._popLayer
    if not popLayer or not popLayer.Visible then
      return false
    end
    for index, popPanel in ipairs(self._popPanels) do
      if popPanel.Parent and popPanel.Visible and isPointInside(point, popPanel) then
        return true
      end
    end
    return false
  end
  -- Window:_fade(arg, duration): (internal) Fade.
  function Window:_fade(arg, duration)
    -- The panel already sits under Root. Keep it there when the intro fade is disabled.
    if arg == 0 and self._skipIntroFade then
      return
    end
    local fader, body = self._fader, self.Body
    self._fadeGeneration = (self._fadeGeneration or 0) + 1
    local fadeGeneration = self._fadeGeneration
    if body.Parent ~= fader then
      fader.GroupTransparency = self._bodyAlpha
      body.Parent = fader
    end
    fader.Visible = true
    self._bodyAlpha = arg
    tween(fader, { GroupTransparency = arg }, duration)
    task.delay(duration + 0.03, function()
      if not self._destroyed and self._fadeGeneration == fadeGeneration and arg <= 0 then
        body.Parent = self.Root
        fader.Visible = false
      end
    end)
  end
  -- Window:SelectTab(arg): Select tab.
  function Window:SelectTab(arg)
    if self._destroyed or type(arg) ~= 'table' or arg.Window ~= self or not arg._page then return end
    if not self:_allow(arg) then return end
    if self.CurrentTab == arg then
      return
    end
    local currentTab = self.CurrentTab
    self:_resetSearch()
    self:_closePopups()
    self.CurrentTab = arg
    self:_refreshActivity()
    self:_settleTransition()
    local value = (self._transitionGeneration or 0) + 1
    self._transitionGeneration = value
    if currentTab then
      tween(currentTab._label, { TextColor3 = Theme.Muted }, 0.3)
      if currentTab._icon then
        setIconColor(currentTab._icon, Theme.Muted, false, 0.3)
      end
      local outLayer = self._outLayer
      currentTab._page.Parent = outLayer
      self._outPage = currentTab._page
      outLayer.GroupTransparency = 0
      outLayer.Position = UDim2.fromOffset(0, 0)
      outLayer.Visible = true
      tween(
        outLayer,
        { GroupTransparency = 1, Position = UDim2.fromOffset(0, -6) },
        0.2,
        Enum.EasingStyle.Quint
      )
      task.delay(0.2, function()
        if not self._destroyed and self._transitionGeneration == value then
          self:_settleOut()
        end
      end)
    end
    tween(arg._button, { BackgroundTransparency = 1 }, 0.2)
    tween(arg._stroke, { Transparency = 1 }, 0.2)
    tween(arg._label, { TextColor3 = Theme.Text }, 0.3)
    if arg._icon then
      setIconColor(arg._icon, Theme.Text, true, 0.3)
    end
    self:_placeIndicator(arg)
    self:_scrollTabIntoView(arg)
    local page = arg._page
    page.Position = UDim2.fromOffset(0, 0)
    page.Visible = true
    page.Parent = self._inLayer
    self._inPage = page
    popIn(self._inLayer)
    task.delay(0.24, function()
      if not self._destroyed and self._transitionGeneration == value then
        self:_settleIn()
      end
    end)
  end
  -- Window:_settleOut(): (internal) Settle out.
  function Window:_settleOut()
    local outPage = self._outPage
    if outPage then
      outPage.Parent = self.Content
      outPage.Visible = false
      self._outPage = nil
    end
    self._outLayer.Visible = false
  end
  -- Window:_settleIn(): (internal) Settle in.
  function Window:_settleIn()
    local inPage = self._inPage
    if inPage then
      inPage.Parent = self.Content
      inPage.Position = UDim2.fromOffset(0, 0)
      self._inPage = nil
    end
    self._inLayer.Visible = false
  end
  -- Window:_settleTransition(): (internal) Settle transition.
  function Window:_settleTransition()
    self:_settleOut()
    self:_settleIn()
  end

  --------------------------------------------------------------------------
  -- Static dimming and the optional Christmas header
  --------------------------------------------------------------------------
  function Window:_buildBackdrop(options)
    self._backdrop = create('Frame', {
      Name = 'Backdrop', Size = UDim2.fromScale(1, 1), BackgroundColor3 = Color3.new(),
      BackgroundTransparency = 1, Visible = false, BorderSizePixel = 0, ZIndex = 0, Parent = self.Gui,
    })
    self._backdropEnabled = options.Enabled ~= false
    self._backdropDim = options.Dim ~= false
    self._backdropTint = math.clamp(Util.finite(options.Tint, 0.32), 0, 1)
    self.WeatherMode, self.Weather = 'UI', 'None'
    self._snowCount = math.clamp(math.floor(Util.finite(options.Density, 1) * 5), 0, 8)
    self._snowSpeed = math.clamp(Util.finite(options.Speed, 1), 0.25, 2)
  end
  function Window:_clearFestive()
    if not self._festive then return end
    for _, animation in ipairs(self._flakes) do
      animation:Cancel()
      animation:Destroy()
    end
    self._flakes = nil
    Util.releaseTree(self._festive)
    self._festive:Destroy()
    self._festive = nil
    self._brandTitle.Size = UDim2.new(1, -68, 0, 18)
    if self._brandVersion then self._brandVersion.Size = UDim2.new(1, -68, 0, 14) end
  end
  function Window:_festiveHeader()
    if self._festive then return end
    local header = create('Frame', {
      Name = 'Christmas', Size = UDim2.new(1, 0, 0, HEADER_HEIGHT - 1),
      BackgroundTransparency = 1, ClipsDescendants = true, Active = false,
      Parent = self.Sidebar, ZIndex = 2,
    })
    self._festive, self._flakes = header, {}
    self._brandTitle.Size = UDim2.new(1, -89, 0, 18)
    if self._brandVersion then self._brandVersion.Size = UDim2.new(1, -89, 0, 14) end
    -- Reserve space for a small snowman beside the title.
    local function piece(x, y, w, h, color, round)
      local part = create('Frame', {
        Position = UDim2.new(1, x, 0, y), Size = UDim2.fromOffset(w, h),
        BorderSizePixel = 0, BackgroundColor3 = color, Parent = header,
      })
      if round then addCorner(part, UDim.new(1, 0)) end
    end
    piece(-28, 31, 18, 16, Theme.Text, true)
    piece(-26, 20, 14, 14, Theme.Text, true)
    piece(-27, 31, 16, 3, Theme.Accent)
    piece(-23, 25, 2, 2, Theme.Background)
    piece(-17, 25, 2, 2, Theme.Background)
    piece(-25, 15, 12, 6, Theme.Accent)
    piece(-28, 20, 18, 2, Theme.Accent)
    if not self._snowEnabled then return end
    for i = 1, (self._snowCount or 5) do
      local x = (i * 0.617) % 1
      local flake = createLabel({
        Name = 'Snowflake', Text = utf8.char(0x2744), TextColor3 = Theme.Text,
        Position = UDim2.new(x, -5, 0, -12), Size = UDim2.fromOffset(12, 12),
        TextSize = 9 + i % 3, TextTransparency = 0.38, Parent = header,
      })
      -- Stay in the narrow margin above the title. No Lua frame loop.
      local animation = TweenService:Create(flake, TweenInfo.new(
        (2.4 + i * 0.35) / (self._snowSpeed or 1), Enum.EasingStyle.Linear,
        Enum.EasingDirection.In, -1, false, (i - 1) * 0.22
      ), { Position = UDim2.new(x, 5, 0, 9), TextTransparency = 1 })
      table.insert(self._flakes, animation)
      animation:Play()
    end
  end
  function Window:_refreshBackdrop()
    local show = self._introStarted and self.Open and not self.Minimized and not self._destroyed
    if self._backdrop then
      self._backdrop.Visible = show and self._backdropEnabled and self._backdropDim or false
      self._backdrop.BackgroundTransparency = 1 - self._backdropTint
    end
    local christmas = Library.ThemeName == 'Christmas'
    self.Weather = christmas and self._snowEnabled and 'Snow' or 'None'
    if show and christmas then self:_festiveHeader() else self:_clearFestive() end
  end
  function Window:SetBackdrop(value)
    self._backdropEnabled = value ~= false
    self:_refreshBackdrop()
  end
  function Window:SetBackdropTint(value)
    self._backdropTint = math.clamp(Util.finite(value, 0.32), 0, 1)
    self:_refreshBackdrop()
  end
  function Window:SetDim(value)
    self._backdropDim = value ~= false
    self:_refreshBackdrop()
  end
  function Window:SetChristmasSnow(value)
    value = value == true
    if self._snowEnabled == value then return end
    self._snowEnabled = value
    self:_clearFestive()
    self:_refreshBackdrop()
    self:_syncTheme()
    self:_remember({ ChristmasSnow = value })
  end
  -- Compatibility entry points. Legacy screen-wide effects are retired.
  function Window:SetWeatherMode() self.WeatherMode = 'UI' end
  function Window:SetWeather(value) self:SetChristmasSnow(tostring(value):lower() == 'snow') end
  function Window:SetWeatherDensity(value)
    self._snowCount = math.clamp(math.floor(Util.finite(value, 1) * 5), 0, 8)
    self:_clearFestive()
    self:_refreshBackdrop()
  end
  function Window:SetWeatherSpeed(value)
    self._snowSpeed = math.clamp(Util.finite(value, 1), 0.25, 2)
    self:_clearFestive()
    self:_refreshBackdrop()
  end

  ------------------------------------------------------------------------------
  -- MINIMIZED "ISLAND"
  ------------------------------------------------------------------------------
  do
    local IslandLayout = {
      Top = 8,
      Width = isTouchDevice and 205 or 196,
      Height = isTouchDevice and 36 or 32,
      Wide = 340,
      Radius = 34,
      Pinned = 6,
    }
    -- createMinimizeGhost(window, position, size, radius): Creates the morphing ghost used when minimizing.
    local function createMinimizeGhost(window, position, size, radius)
      if window._ghost then
        Util.dispose(window._ghost)
      end
      local frame = create(
        'Frame',
        {
          Position = UDim2.fromOffset(position.X, position.Y),
          Size = UDim2.fromOffset(size.X, size.Y),
          BackgroundColor3 = Theme.Background,
          BackgroundTransparency = 1,
          BorderSizePixel = 0,
          ZIndex = 29,
          Parent = window.Gui,
        }
      )
      local current = Library._fixedCorner(frame, UDim.new(0, radius))
      local stroke = addStroke(frame, Theme.Stroke, 1)
      window._ghost = frame
      return frame, stroke, current
    end
    -- animateMinimizeGhost(ghost, corner, position, size, radius, duration): Tweens the ghost to a new rect and radius.
    local function animateMinimizeGhost(ghost, corner, position, size, radius, duration)
      tween(
        ghost,
        { Position = UDim2.fromOffset(position.X, position.Y), Size = UDim2.fromOffset(size.X, size.Y) },
        duration,
        Enum.EasingStyle.Quint
      )
      tween(corner, { CornerRadius = UDim.new(0, radius) }, duration, Enum.EasingStyle.Quint)
    end
    -- fadeOutMinimizeGhost(window, ghost, stroke, duration): Fades out and removes the ghost.
    local function fadeOutMinimizeGhost(window, ghost, stroke, duration)
      tween(ghost, { BackgroundTransparency = 1 }, duration, Enum.EasingStyle.Quad)
      tween(stroke, { Transparency = 1 }, duration, Enum.EasingStyle.Quad)
      task.delay(duration + 0.02, function()
        if window._ghost == ghost then
          window._ghost = nil
        end
        Util.dispose(ghost)
      end)
    end
    -- Window:_buildMiniBar(): (internal) Build mini bar.
    function Window:_buildMiniBar()
      if self.MiniBar then
        return self.MiniBar
      end
      local gui = self.Gui
      local island = create(
        'CanvasGroup',
        {
          Name = 'Island',
          AnchorPoint = Vector2.new(0.5, 0),
          Position = UDim2.new(0.5, 0, 0, IslandLayout.Top),
          Size = UDim2.fromOffset(IslandLayout.Width, IslandLayout.Height),
          BackgroundColor3 = Theme.Background,
          BorderSizePixel = 0,
          GroupTransparency = 1,
          Visible = false,
          ZIndex = 30,
          Parent = gui,
        }
      )
      local current = Library._fixedCorner(island, UDim.new(0, IslandLayout.Height / 2))
      local scale = create('UIScale', { Parent = island })
      self._miniScale = scale
      local function baseScale()
        local view = gui.AbsoluteSize
        return math.max(0.01, math.min(self._fitScale or 1,
          (view.X - 18) / IslandLayout.Wide, (view.Y - 18) / 400))
      end
      self._miniOrb = island
      local function createCanvasGroup(arg)
        return create(
          'CanvasGroup',
          {
            Name = arg,
            AnchorPoint = Vector2.new(0.5, 0),
            Position = UDim2.fromScale(0.5, 0),
            Size = UDim2.new(0, IslandLayout.Wide, 0, 400),
            BackgroundTransparency = 1,
            GroupTransparency = 1,
            Parent = island,
          }
        )
      end
      local compact = create(
        'CanvasGroup',
        {
          Name = 'Compact',
          Size = UDim2.fromScale(1, 1),
          BackgroundColor3 = Theme.Surface2,
          BorderSizePixel = 0,
          Parent = island,
        }
      )
      local frame = create(
        'Frame',
        {
          AnchorPoint = Vector2.new(0, 0.5),
          Position = UDim2.new(0, 5, 0.5, 0),
          Size = UDim2.fromOffset(IslandLayout.Height - 10, IslandLayout.Height - 10),
          BackgroundColor3 = Theme.Accent,
          BackgroundTransparency = 0.82,
          BorderSizePixel = 0,
          Parent = compact,
        }
      )
      addCorner(frame, UDim.new(1, 0))
      local image = create(
        'ImageLabel',
        {
          AnchorPoint = Vector2.new(0.5, 0.5),
          Position = UDim2.fromScale(0.5, 0.5),
          Size = UDim2.fromOffset(16, 16),
          BackgroundTransparency = 1,
          ImageColor3 = Theme.Accent,
          ScaleType = Enum.ScaleType.Fit,
          Parent = frame,
        }
      )
      setIcon(image, self._logoIcon, true)
      self._islandLogo = image
      createLabel({
        AnchorPoint = Vector2.new(0, 0.5),
        Position = UDim2.new(0, IslandLayout.Height + 2, 0.5, 0),
        Size = UDim2.new(1, -IslandLayout.Height - 2 - 84, 0, 18),
        Text = self.Title,
        TextSize = 13,
        FontFace = Fonts.Bold,
        TextColor3 = Theme.Text,
        Parent = compact,
      })
      local frame2 = create(
        'Frame',
        {
          AnchorPoint = Vector2.new(1, 0.5),
          Position = UDim2.new(1, -14, 0.5, 0),
          Size = UDim2.fromOffset(0, 18),
          AutomaticSize = Enum.AutomaticSize.X,
          BackgroundTransparency = 1,
          Parent = compact,
        }
      )
      create(
        'UIListLayout',
        {
          FillDirection = Enum.FillDirection.Horizontal,
          HorizontalAlignment = Enum.HorizontalAlignment.Right,
          VerticalAlignment = Enum.VerticalAlignment.Center,
          SortOrder = Enum.SortOrder.LayoutOrder,
          Padding = UDim.new(0, 7),
          Parent = frame2,
        }
      )
      local frame4 = create(
        'Frame',
        {
          Size = UDim2.fromOffset(6, 6),
          BackgroundColor3 = Theme.Accent,
          BorderSizePixel = 0,
          LayoutOrder = -1,
          Parent = frame2,
        }
      )
      addCorner(frame4, UDim.new(1, 0))
      local label3 = createLabel({
        Size = UDim2.fromOffset(0, 18),
        AutomaticSize = Enum.AutomaticSize.X,
        Name = 'SessionTime', Text = '00:00:00',
        TextSize = 12,
        FontFace = Fonts.Bold,
        TextColor3 = Theme.Text,
        TextTruncate = Enum.TextTruncate.None,
        LayoutOrder = 0,
        Parent = frame2,
      })
      local canvasGroup = createCanvasGroup('Expanded')
      local frame5 = create(
        'Frame',
        {
          Position = UDim2.fromOffset(16, 14),
          Size = UDim2.new(1, -32, 0, 0),
          AutomaticSize = Enum.AutomaticSize.Y,
          BackgroundTransparency = 1,
          Parent = canvasGroup,
        }
      )
      create(
        'UIListLayout',
        { SortOrder = Enum.SortOrder.LayoutOrder, Padding = UDim.new(0, 8), Parent = frame5 }
      )
      local frame6 = create(
        'Frame',
        { Size = UDim2.new(1, 0, 0, 48), BackgroundTransparency = 1, LayoutOrder = 1, Parent = frame5 }
      )
      local image2 = create(
        'ImageLabel',
        {
          Size = UDim2.fromOffset(48, 48),
          BackgroundColor3 = Theme.Surface2,
          BorderSizePixel = 0,
          Image = 'rbxthumb://type=AvatarHeadShot&id='
            .. tostring(LocalPlayer.UserId)
            .. '&w=150&h=150',
          Parent = frame6,
        }
      )
      addCorner(image2, UDim.new(0, 12))
      local image3 = create(
        'ImageLabel',
        {
          AnchorPoint = Vector2.new(0.5, 0.5),
          Position = UDim2.fromScale(0.5, 0.5),
          Size = UDim2.fromOffset(20, 20),
          BackgroundTransparency = 1,
          ImageColor3 = Theme.Muted,
          ImageTransparency = 1,
          ScaleType = Enum.ScaleType.Fit,
          Parent = image2,
        }
      )
      setIcon(image3, 'user')
      self:_trackAvatar(image2, image3)
      local label4 = createLabel({
        Position = UDim2.fromOffset(60, 5),
        Size = UDim2.new(1, -150, 0, 20),
        TextSize = 15,
        FontFace = Fonts.Bold,
        TextColor3 = Theme.Text,
        Parent = frame6,
      })
      self:_trackName(label4, 'Display')
      local label5 = createLabel({
        Position = UDim2.fromOffset(60, 26),
        Size = UDim2.new(1, -150, 0, 15),
        Text = '',
        TextSize = 12,
        FontFace = Fonts.Regular,
        TextColor3 = Theme.Muted,
        Parent = frame6,
      })
      task.spawn(function()
        label5.Text = getGameName()
      end)
      local label6 = createLabel({
        AnchorPoint = Vector2.new(1, 0),
        Position = UDim2.new(1, 0, 0, 3),
        Size = UDim2.fromOffset(90, 24),
        Name = 'SessionTime', Text = '00:00:00',
        TextSize = 18,
        FontFace = Fonts.Bold,
        TextColor3 = Theme.Text,
        TextXAlignment = Enum.TextXAlignment.Right,
        Parent = frame6,
      })
      createLabel({
        AnchorPoint = Vector2.new(1, 0),
        Position = UDim2.new(1, 0, 0, 27),
        Size = UDim2.fromOffset(90, 14),
        Text = 'session',
        TextSize = 11,
        FontFace = Fonts.Regular,
        TextColor3 = Theme.Muted,
        TextXAlignment = Enum.TextXAlignment.Right,
        Parent = frame6,
      })
      local frame7 = create(
        'Frame',
        { Size = UDim2.new(1, 0, 0, 42), BackgroundTransparency = 1, LayoutOrder = 2, Parent = frame5 }
      )
      local function createFrame(arg, arg2)
        local frame8 = create(
          'Frame',
          { Position = arg, Size = UDim2.new(0.5, -10, 1, 0), BackgroundTransparency = 1, Parent = frame7 }
        )
        local label7 = createLabel({
          Size = UDim2.new(1, -70, 0, 24),
          Text = '',
          TextSize = 20,
          FontFace = Fonts.Bold,
          TextColor3 = Theme.Text,
          RichText = true,
          Parent = frame8,
        })
        createLabel({
          AnchorPoint = Vector2.new(1, 0),
          Position = UDim2.new(1, 0, 0, 6),
          Size = UDim2.fromOffset(70, 14),
          Text = arg2,
          TextSize = 10,
          TextColor3 = Theme.Muted,
          TextXAlignment = Enum.TextXAlignment.Right,
          Parent = frame8,
        })
        local frame9 = create(
          'Frame',
          {
            AnchorPoint = Vector2.new(0, 1),
            Position = UDim2.new(0, 0, 1, -4),
            Size = UDim2.new(1, 0, 0, 3),
            BackgroundColor3 = Theme.Surface2,
            BorderSizePixel = 0,
            Parent = frame8,
          }
        )
        addCorner(frame9, UDim.new(1, 0))
        local frame10 = create(
          'Frame',
          { Size = UDim2.fromScale(0, 1), BackgroundColor3 = Theme.Success, BorderSizePixel = 0, Parent = frame9 }
        )
        addCorner(frame10, UDim.new(1, 0))
        return frame10, label7
      end
      local current3, instance = createFrame(UDim2.fromScale(0, 0), 'FRAME RATE')
      local current4, instance2 = createFrame(UDim2.new(0.5, 10, 0, 0), 'PING')
      local frame8 = create(
        'Frame',
        { Size = UDim2.new(1, 0, 0, 30), BackgroundTransparency = 1, LayoutOrder = 3, Parent = frame5 }
      )
      create(
        'UIListLayout',
        {
          FillDirection = Enum.FillDirection.Horizontal,
          VerticalAlignment = Enum.VerticalAlignment.Center,
          SortOrder = Enum.SortOrder.LayoutOrder,
          Padding = UDim.new(0, 8),
          Parent = frame8,
        }
      )
      local function createFrame2(arg, arg2, arg3)
        local frame9 = create(
          'Frame',
          {
            Size = UDim2.fromOffset(0, 30),
            AutomaticSize = Enum.AutomaticSize.X,
            BackgroundColor3 = Theme.Surface2,
            BorderSizePixel = 0,
            LayoutOrder = arg,
            Parent = frame8,
          }
        )
        addCorner(frame9, UDim.new(1, 0))
        addPadding(frame9, 14, 14)
        create(
          'UIListLayout',
          {
            FillDirection = Enum.FillDirection.Horizontal,
            VerticalAlignment = Enum.VerticalAlignment.Center,
            SortOrder = Enum.SortOrder.LayoutOrder,
            Padding = UDim.new(0, 7),
            Parent = frame9,
          }
        )
        createLabel({
          Size = UDim2.new(0, 0, 1, 0),
          AutomaticSize = Enum.AutomaticSize.X,
          Text = arg2,
          TextSize = 12,
          FontFace = Fonts.Regular,
          TextColor3 = Theme.Muted,
          TextTruncate = Enum.TextTruncate.None,
          LayoutOrder = 1,
          Parent = frame9,
        })
        return createLabel({
          Size = UDim2.new(0, 0, 1, 0),
          AutomaticSize = Enum.AutomaticSize.X,
          Text = '',
          TextSize = 12,
          FontFace = Fonts.Bold,
          TextColor3 = arg3 or Theme.Text,
          TextTruncate = Enum.TextTruncate.None,
          LayoutOrder = 2,
          Parent = frame9,
        })
      end
      local frame9 = createFrame2(1, 'Players')
      local frame11 = createFrame2(3, 'Tab')
      local frame12 = create(
        'Frame',
        { Size = UDim2.new(1, 0, 0, 0), AutomaticSize = Enum.AutomaticSize.Y,
          BackgroundTransparency = 1, Visible = false, LayoutOrder = 4, Parent = frame5 }
      )
      create(
        'UIListLayout',
        { SortOrder = Enum.SortOrder.LayoutOrder, Padding = UDim.new(0, 2), Parent = frame12 }
      )
      local activeNames = createLabel({
        Name = 'ActiveFeatures', Size = UDim2.new(1, 0, 0, 16), LayoutOrder = 5,
        TextSize = 12, TextColor3 = Theme.Muted, Parent = frame5, Visible = false,
      })
      local label8 = createLabel({
        Size = UDim2.new(1, 0, 0, 14),
        TextSize = 11,
        FontFace = Fonts.Regular,
        TextColor3 = Theme.Muted,
        LayoutOrder = 6,
        Parent = frame5,
      })
      local text = 'Compact'
      local function animate()
        local elapsed = math.max(0, math.floor(os.clock() - self._sessionStart))
        local clock = string.format('%02d:%02d:%02d', math.floor(elapsed / 3600),
          math.floor(elapsed / 60) % 60, elapsed % 60)
        label3.Text, label6.Text = clock, clock
        if text ~= 'Expanded' then return end
        local value = self._statusFPS(true)
        tween(frame4, { BackgroundColor3 = Library._healthColor(value, 50, 30) }, 0.4)
        local text = '<font size="12" color="#' .. Theme.Muted:ToHex() .. '"> %s</font>'
        instance.Text = value .. string.format(text, 'fps')
        tween(
          current3,
          {
            Size = UDim2.fromScale(math.clamp(value / 60, 0.05, 1), 1),
            BackgroundColor3 = Library._healthColor(value, 50, 30),
          },
          0.4,
          Enum.EasingStyle.Quint
        )
        local ok, result = pcall(function()
          return math.floor(LocalPlayer:GetNetworkPing() * 1000)
        end)
        result = ok and result or 0
        instance2.Text = result .. string.format(text, 'ms')
        tween(
          current4,
          {
            Size = UDim2.fromScale(math.clamp(1 - (result - 40) / 360, 0.05, 1), 1),
            BackgroundColor3 = Library._healthColor(result, 90, 180, true),
          },
          0.4,
          Enum.EasingStyle.Quint
        )
        frame9.Text = #Players:GetPlayers() .. '/' .. Players.MaxPlayers
        local currentTab = self.CurrentTab
        frame11.Text = currentTab and utf8.len(currentTab.Name) and
          currentTab.Name:sub(1, (utf8.offset(currentTab.Name, 15) or (#currentTab.Name + 1)) - 1) or '-'
      end
      local canvasGroup2 = createCanvasGroup('Activity')
      local frame13 = create(
        'Frame',
        {
          Position = UDim2.fromOffset(16, 13),
          Size = UDim2.new(1, -32, 0, 0),
          AutomaticSize = Enum.AutomaticSize.Y,
          BackgroundTransparency = 1,
          Parent = canvasGroup2,
        }
      )
      local frame14 = create(
        'Frame',
        {
          Size = UDim2.fromOffset(34, 34),
          BackgroundColor3 = Theme.Accent,
          BackgroundTransparency = 0.85,
          BorderSizePixel = 0,
          Parent = frame13,
        }
      )
      addCorner(frame14, UDim.new(1, 0))
      local image4 = create(
        'ImageLabel',
        {
          AnchorPoint = Vector2.new(0.5, 0.5),
          Position = UDim2.fromScale(0.5, 0.5),
          Size = UDim2.fromOffset(17, 17),
          BackgroundTransparency = 1,
          ImageColor3 = Theme.Accent,
          ScaleType = Enum.ScaleType.Fit,
          Parent = frame14,
        }
      )
      local frame15 = create(
        'Frame',
        {
          Position = UDim2.fromOffset(46, 0),
          Size = UDim2.new(1, -46, 0, 0),
          AutomaticSize = Enum.AutomaticSize.Y,
          BackgroundTransparency = 1,
          Parent = frame13,
        }
      )
      create(
        'UIListLayout',
        { SortOrder = Enum.SortOrder.LayoutOrder, Padding = UDim.new(0, 1), Parent = frame15 }
      )
      local label9 = createLabel({
        Size = UDim2.new(1, 0, 0, 18),
        TextSize = 14,
        FontFace = Fonts.Bold,
        LayoutOrder = 1,
        Parent = frame15,
      })
      local label10 = createLabel({
        Size = UDim2.new(1, 0, 0, 0),
        AutomaticSize = Enum.AutomaticSize.Y,
        TextSize = 12,
        FontFace = Fonts.Regular,
        TextColor3 = Theme.Muted,
        TextWrapped = true,
        TextTruncate = Enum.TextTruncate.None,
        TextYAlignment = Enum.TextYAlignment.Top,
        MaxVisibleGraphemes = 140,
        LayoutOrder = 2,
        Parent = frame15,
      })
      local button = create(
        'TextButton',
        {
          Size = UDim2.fromScale(1, 1),
          BackgroundTransparency = 1,
          Text = '',
          AutoButtonColor = false,
          ZIndex = 10,
          Parent = island,
        }
      )
      local map = { Compact = compact, Expanded = canvasGroup, Activity = canvasGroup2 }
      local counter2 = 0
      local tween2, tween3
      local flag, flag2 = false, false
      local counter3 = 0
      local current5, current6, flag3, flag4 = nil, nil, false, false
      local counter4 = 0
      local flag5 = false
      local function helper(arg)
        if arg == 'Expanded' then
          return Vector2.new(IslandLayout.Wide, math.floor(frame5.AbsoluteSize.Y / math.max(scale.Scale, 0.01) + 28 + 0.5)),
            IslandLayout.Radius
        elseif arg == 'Activity' then
          return Vector2.new(
            IslandLayout.Wide,
            math.floor(math.max(frame13.AbsoluteSize.Y / math.max(scale.Scale, 0.01), 34) + 26 + 0.5)
          ),
            IslandLayout.Radius
        end
        return Vector2.new(IslandLayout.Width, IslandLayout.Height), IslandLayout.Height / 2
      end
      local saved = self:_readConfigSettings().IslandPosition
      if type(saved) == 'table' then
        local x, y = Util.finite(saved.X), Util.finite(saved.Y)
        if x and y then
          self._islandAnchor = Vector2.new(math.clamp(x, 0, 1), math.clamp(y, 0, 1))
        end
      end
      local current7
      local function helper2()
        local absoluteSize = gui.AbsoluteSize
        local islandAnchor = self._islandAnchor
        if not islandAnchor then
          return Vector2.new(absoluteSize.X / 2, IslandLayout.Top)
        end
        return Vector2.new(islandAnchor.X * absoluteSize.X, islandAnchor.Y * absoluteSize.Y)
      end
      local function compute(vector, arg)
        local absoluteSize = gui.AbsoluteSize
        vector *= baseScale()
        local result = arg or helper2()
        local value2 = 6
        local amount = math.clamp(
          result.X,
          vector.X / 2 + value2,
          math.max(absoluteSize.X - vector.X / 2 - value2, vector.X / 2 + value2)
        )
        local amount2 =
          math.clamp(result.Y, value2, math.max(absoluteSize.Y - vector.Y - value2, value2))
        return Vector2.new(amount, amount2)
      end
      local function animate2(vector, duration, arg)
        local result = compute(vector)
        if current7 then
          current7:Cancel()
          current7 = nil
        end
        if duration and duration > 0 then
          current7 = tween(
            island,
            { Position = UDim2.fromOffset(result.X, result.Y) },
            duration,
            arg or Enum.EasingStyle.Quint
          )
        else
          island.Position = UDim2.fromOffset(result.X, result.Y)
        end
      end
      self._fitIsland = function()
        tween(scale, { Scale = baseScale() }, 0)
        if island.Visible then animate2(Vector2.new(island.Size.X.Offset, island.Size.Y.Offset), 0) end
      end
      self._fitIsland()
      self._islandReset = function()
        self._islandAnchor = nil
        if island.Visible then
          animate2(Vector2.new(island.Size.X.Offset, island.Size.Y.Offset), 0.35)
        end
      end
      local function animate3(arg, arg2)
        local current8, current9 = helper(arg)
        local flag6 = arg ~= text
        text = arg
        if flag6 then
          if text == 'Expanded' then animate() else self._statusFPS(false) end
        end
        counter2 = counter2 + (1)
        local counter5 = counter2
        local vector = Vector2.new(island.Size.X.Offset, island.Size.Y.Offset)
        local flag7 = current8.X > vector.X + 1 or current8.Y > vector.Y + 1
        local value2 = arg2 and 0 or (flag7 and 0.5 or 0.38)
        if tween2 then
          tween2:Cancel()
        end
        if tween3 then
          tween3:Cancel()
        end
        animate2(current8, value2)
        tween2 = tween(
          island,
          { Size = UDim2.fromOffset(current8.X, current8.Y) },
          value2,
          Enum.EasingStyle.Quint
        )
        tween3 =
          tween(current, { CornerRadius = UDim.new(0, current9) }, value2, Enum.EasingStyle.Quint)
        if flag6 and not arg2 and not flag2 and not flag3 then
          scale.Scale = baseScale() * (flag7 and 0.97 or 1.01)
          tween(scale, { Scale = baseScale() * 1 }, flag7 and 0.55 or 0.4, Enum.EasingStyle.Back)
        end
        if not flag6 and not arg2 then
          local entry = map[arg]
          if entry.GroupTransparency > 0 then
            tween(entry, { GroupTransparency = 0 }, 0.22, Enum.EasingStyle.Quad)
          end
          if entry ~= compact and entry.Position ~= UDim2.fromScale(0.5, 0) then
            tween(entry, { Position = UDim2.fromScale(0.5, 0) }, 0.32, Enum.EasingStyle.Quint)
          end
          return
        end
        for key, entry in pairs(map) do
          if key ~= arg then
            tween(entry, { GroupTransparency = 1 }, arg2 and 0 or 0.14, Enum.EasingStyle.Quad)
          end
        end
        local entry = map[arg]
        if arg2 then
          entry.GroupTransparency = 0
          if entry ~= compact then
            entry.Position = UDim2.fromScale(0.5, 0)
          end
        else
          if entry ~= compact then
            entry.Position = UDim2.new(0.5, 0, 0, 6)
          end
          task.delay(0.1, function()
            if counter2 == counter5 then
              tween(entry, { GroupTransparency = 0 }, 0.22, Enum.EasingStyle.Quad)
              if entry ~= compact then
                tween(entry, { Position = UDim2.fromScale(0.5, 0) }, 0.32, Enum.EasingStyle.Quint)
              end
            end
          end)
        end
      end
      local function helper3()
        if flag and not isTouchDevice and not flag3 then
          animate3('Expanded')
        elseif flag5 then
          animate3('Activity')
        elseif self.IslandStyle == 'Always Show' and not flag3 then
          self:_refreshMini()
          animate3('Expanded')
        else
          animate3('Compact')
        end
      end
      self._islandSettle = function()
        if self.Minimized and island.Visible and not flag3 then
          helper3()
        end
      end
      function self:_miniLand()
        flag, flag5 = false, false
        counter4 = counter4 + (1)
        scale.Scale = baseScale() * 1
        animate3('Compact', true)
        local vector = Vector2.new(IslandLayout.Width, IslandLayout.Height)
        local result = compute(vector)
        vector *= baseScale()
        return Vector2.new(result.X - vector.X / 2, result.Y), vector
      end
      button.MouseEnter:Connect(function()
        if isTouchInput() or flag3 then
          return
        end
        flag = true
        counter3 = counter3 + (1)
        local counter5 = counter3
        if text == 'Expanded' then
          return
        end
        if not flag2 then
          tween(scale, { Scale = baseScale() * 1.04 }, 0.18, Enum.EasingStyle.Quint)
        end
        task.delay(0.12, function()
          if counter3 == counter5 and flag and self.Minimized and not flag3 then
            self:_refreshMini()
            animate3('Expanded')
          end
        end)
      end)
      button.MouseLeave:Connect(function()
        flag = false
        counter3 = counter3 + (1)
        local counter5 = counter3
        if not flag2 then
          tween(scale, { Scale = baseScale() * 1 }, 0.25, Enum.EasingStyle.Quint)
        end
        task.delay(text == 'Expanded' and 0.28 or 0.1, function()
          if counter3 == counter5 and not flag and self.Minimized then
            helper3()
          end
        end)
      end)
      button.InputBegan:Connect(function(input)
        if not isPressInput(input) then
          return
        end
        flag2 = true
        flag4 = false
        tween(scale, { Scale = baseScale() * 0.95 }, 0.12, Enum.EasingStyle.Quad)
        if not self._islandLocked then
          current5 = Vector2.new(input.Position.X, input.Position.Y)
          current6 = compute(Vector2.new(IslandLayout.Width, IslandLayout.Height))
        end
      end)
      self:_listen('Changed', function(input)
        if not current5 or not isMoveInput(input) or not self.Minimized then
          return
        end
        local position = Vector2.new(input.Position.X, input.Position.Y) - current5
        if not flag3 then
          if position.Magnitude < (isTouchDevice and 10 or 6) then
            return
          end
          flag3, flag4 = true, true
          flag = false
          animate3('Compact')
          tween(scale, { Scale = baseScale() * 1.06 }, 0.2, Enum.EasingStyle.Quint)
        end
        local result =
          compute(Vector2.new(IslandLayout.Width, IslandLayout.Height), current6 + position)
        local absoluteSize = gui.AbsoluteSize
        self._islandAnchor =
          Vector2.new(result.X / math.max(absoluteSize.X, 1), result.Y / math.max(absoluteSize.Y, 1))
        if current7 then
          current7:Cancel()
          current7 = nil
        end
        island.Position = UDim2.fromOffset(result.X, result.Y)
      end)
      table.insert(
        self._connections,
        UserInputService.InputEnded:Connect(function(input)
          if not isPressInput(input) then
            return
          end
          current5 = nil
          if flag2 then
            flag2 = false
            tween(scale, { Scale = baseScale() * 1 }, 0.35, Enum.EasingStyle.Back)
          end
          if flag3 then
            flag3 = false
            local vector = Vector2.new(gui.AbsoluteSize.X / 2, IslandLayout.Top)
            local result = compute(Vector2.new(IslandLayout.Width, IslandLayout.Height))
            if (result - vector).Magnitude < 28 then
              self._islandAnchor = nil
              animate2(
                Vector2.new(IslandLayout.Width, IslandLayout.Height),
                0.35,
                Enum.EasingStyle.Back
              )
            end
            local islandAnchor = self._islandAnchor
            self:_writeConfigSettings({
              IslandPosition = islandAnchor and { X = islandAnchor.X, Y = islandAnchor.Y } or false,
            })
            flag = not isTouchInput() and isPointInside(getMousePosition(), island)
            task.delay(0.1, function()
              if self.Minimized and not flag3 then
                helper3()
              end
            end)
          end
        end)
      )
      button.MouseButton1Click:Connect(function()
        if flag4 then
          flag4 = false
          return
        end
        if self.Minimized then
          self:Restore()
        end
      end)
      self._miniUnhover = function()
        flag, flag2, flag5 = false, false, false
        current5, flag3 = nil, false
        counter4 = counter4 + (1)
        scale.Scale = baseScale() * 1
        task.delay(0.15, function()
          if not self._destroyed and not self.Minimized then
            animate3('Compact', true)
          end
        end)
      end
      self._islandActivity = function(options)
        if not self.Minimized or not island.Visible then
          return
        end
        local entry = notificationColors[options.Type] or Theme.Accent
        label9.Text = tostring(options.Title or 'Notification')
        label9.TextColor3 = notificationColors[options.Type] or Theme.Text
        label10.Text = tostring(options.Content or '')
        label10.Visible = label10.Text ~= ''
        local icon = options.Icon
        if icon == nil then
          icon = ({ Success = 'circle-check', Warning = 'triangle-alert', Error = 'circle-x' })[options.Type]
            or 'bell'
        end
        setIcon(image4, icon)
        if not image4:GetAttribute('CustomIcon') then
          image4.ImageColor3 = entry
        end
        frame14.BackgroundColor3 = entry
        flag5 = true
        counter4 = counter4 + (1)
        local counter5 = counter4
        task.defer(function()
          if counter4 == counter5 and not flag and not flag3 then
            animate3('Activity')
            scale.Scale = baseScale() * 0.96
            tween(scale, { Scale = baseScale() * 1 }, 0.4, Enum.EasingStyle.Back)
          end
        end)
        task.delay(math.clamp(tonumber(options.Duration) or 3, 1.5, 5), function()
          if counter4 == counter5 then
            flag5 = false
            if self.Minimized and not flag then
              helper3()
            end
          end
        end)
      end
      local data = {}
      function self:_refreshMini()
        animate()
        if text ~= 'Expanded' and not flag and self.IslandStyle ~= 'Always Show' then return end
        if self._activeNamesDirty then
          self._activeNamesDirty = false
          local names = {}
          for _, control in pairs(self.Flags) do
            if control._type == 'Toggle' and control.Value == true and control._searchName ~= '' then
              table.insert(names, control._searchName)
            end
          end
          table.sort(names)
          activeNames.Visible = #names > 0
          activeNames.Text = table.concat(names, '  ' .. utf8.char(0xB7) .. '  ')
        end
        local keyText = typeof(self.Keybind) == 'EnumItem' and keyName(self.Keybind)
        label8.Text = isTouchDevice and 'Tap to open'
          or (keyText and ('Click or press ' .. keyText .. ' to open') or 'Click to open')
        local list4 = {}
        for index, pinnedItem in ipairs(self._pinned) do
          if (not pinnedItem._isShown or pinnedItem:_isShown()) and #list4 < IslandLayout.Pinned then
            table.insert(list4, pinnedItem)
          end
        end
        frame12.Visible = #list4 > 0
        for i = 1, math.max(#list4, #data) do
          local entry = list4[i]
          local entry2 = data[i]
          if entry then
            if not entry2 then
              local frame16 = create(
                'Frame',
                { Size = UDim2.new(1, 0, 0, 18), BackgroundTransparency = 1, LayoutOrder = i, Parent = frame12 }
              )
              entry2 = {
                Frame = frame16,
                Key = createLabel({
                  Size = UDim2.new(0.5, -4, 1, 0),
                  TextSize = 12,
                  FontFace = Fonts.Regular,
                  TextColor3 = Theme.Muted,
                  RichText = true,
                  Parent = frame16,
                }),
                Value = createLabel({
                  AnchorPoint = Vector2.new(1, 0),
                  Position = UDim2.fromScale(1, 0),
                  Size = UDim2.new(0.5, -4, 1, 0),
                  TextSize = 12,
                  TextXAlignment = Enum.TextXAlignment.Right,
                  RichText = true,
                  Parent = frame16,
                }),
              }
              data[i] = entry2
            end
            entry2.Frame.Visible = true
            entry2.Key.Text = Library._rich(entry.Name)
            entry2.Value.Text = entry:Text()
            local text2 = entry._shownColor and entry._shownColor() or Theme.Text
            if entry2.Value.TextColor3 ~= text2 then
              tween(entry2.Value, { TextColor3 = text2 }, 0.2)
            end
          elseif entry2 then
            entry2.Frame.Visible = false
          end
        end
        if text == 'Expanded' and (flag or self.IslandStyle == 'Always Show') then
          task.defer(function()
            if
              text == 'Expanded'
              and (flag or self.IslandStyle == 'Always Show')
              and self.Minimized
            then
              local result = helper('Expanded')
              if math.abs(result.Y - island.Size.Y.Offset) > 1 then
                animate3('Expanded')
              end
            end
          end)
        end
      end
      self._islandScale = baseScale
      self.MiniBar = island
      self.Island = island
      return island
    end
    -- Window:Minimize(): Minimizes the window into the island.
    function Window:Minimize()
      if self.Minimized or not self._introStarted or not self.Open or self._destroyed then
        return
      end
      self.Minimized = true
      self:_hideTooltip()
      if self.OpenButton then self.OpenButton.Visible = false end
      self:_refreshActivity()
      self._minimizeGeneration = (self._minimizeGeneration or 0) + 1
      local minimizeGeneration = self._minimizeGeneration
      self:_closePopups()
      self:_refreshToggleButton()
      self:_refreshBackdrop()
      local instance = self:_buildMiniBar()
      self:_refreshMini()
      local gui = self.Gui
      local position = self.Root.AbsolutePosition - gui.AbsolutePosition
      local absoluteSize = self.Root.AbsoluteSize
      local value = 1
      if self._ghost then
        position = self._ghost.AbsolutePosition - gui.AbsolutePosition
        absoluteSize = self._ghost.AbsoluteSize
        value = self._ghost.BackgroundTransparency
      end
      local ghost, ghostCorner, ghostStroke =
        createMinimizeGhost(self, position, absoluteSize, Library._radius(10))
      ghost.BackgroundTransparency = value
      ghostCorner.Transparency = value
      tween(ghost, { BackgroundTransparency = 0 }, 0.11, Enum.EasingStyle.Quad)
      tween(ghostCorner, { Transparency = 0 }, 0.11, Enum.EasingStyle.Quad)
      tween(self.Scale, { Scale = (self._fitScale or 1) * 0.985 }, 0.11, Enum.EasingStyle.Quad)
      tween(self.Shadow, { ImageTransparency = 1 }, 0.2)
      instance.Visible = true
      instance.GroupTransparency = 1
      task.delay(0.11, function()
        if self._minimizeGeneration ~= minimizeGeneration or self._destroyed then
          return
        end
        self.Root.Visible = false
        self.Scale.Scale = self._fitScale or 1
        local current, current2 = self:_miniLand(position + absoluteSize / 2)
        animateMinimizeGhost(ghost, ghostStroke, current, current2, math.floor(current2.Y / 2), 0.36)
        task.delay(0.3, function()
          if self._minimizeGeneration ~= minimizeGeneration or self._destroyed then
            return
          end
          self._miniScale.Scale = self._islandScale() * 0.9
          tween(self._miniScale, { Scale = self._islandScale() }, 0.3, Enum.EasingStyle.Quint)
          tween(instance, { GroupTransparency = 0 }, 0.18, Enum.EasingStyle.Quad)
          if self._islandLogo then
            self._islandLogo.Rotation = 0
            tween(self._islandLogo, { Rotation = 360 }, 0.5, Enum.EasingStyle.Quad)
          end
          fadeOutMinimizeGhost(self, ghost, ghostCorner, 0.2)
          if self.IslandStyle == 'Always Show' then
            task.delay(0.22, function()
              if not self._destroyed and self._minimizeGeneration == minimizeGeneration and self._islandSettle then
                self._islandSettle()
              end
            end)
          end
        end)
      end)
      local function tickIsland()
        self._islandTimer = nil
        if self._destroyed or not self.Minimized or self._minimizeGeneration ~= minimizeGeneration then return end
        self:_refreshMini()
        self._islandTimer = task.delay(1, tickIsland)
      end
      self._islandTimer = task.delay(1, tickIsland)
    end
    -- Window:Restore(): Restores the window from the island.
    function Window:Restore()
      if not self.Minimized or self._destroyed then
        return
      end
      self.Minimized = false
      Util.cancel(self, '_islandTimer')
      self._statusFPS(false)
      if self.OpenButton then self.OpenButton.Visible = true end
      self:_refreshActivity()
      self._minimizeGeneration = (self._minimizeGeneration or 0) + 1
      local minimizeGeneration = self._minimizeGeneration
      self:_refreshToggleButton()
      self:_refreshBackdrop(true)
      local gui = self.Gui
      local miniBar = self.MiniBar
      local fitScale = self._fitScale or 1
      local size = self:GetSize() * fitScale
      local size2 = self.Root.AbsolutePosition + self.Root.AbsoluteSize / 2 - gui.AbsolutePosition
      local value = size2 - size / 2
      local value2, size3 = value, size
      local value3 = 1
      if self._ghost then
        value2 = self._ghost.AbsolutePosition - gui.AbsolutePosition
        size3 = self._ghost.AbsoluteSize
        value3 = self._ghost.BackgroundTransparency
      elseif miniBar and miniBar.Visible then
        value2 = self._miniOrb.AbsolutePosition - gui.AbsolutePosition
        size3 = self._miniOrb.AbsoluteSize
      end
      if miniBar and miniBar.Visible then
        if self._miniUnhover then
          self._miniUnhover()
        end
        tween(miniBar, { GroupTransparency = 1 }, 0.12, Enum.EasingStyle.Quad)
        task.delay(0.12, function()
          if self._minimizeGeneration == minimizeGeneration then
            miniBar.Visible = false
          end
        end)
      end
      local ghost, ghostCorner, ghostStroke =
        createMinimizeGhost(self, value2, size3, math.floor(math.min(size3.X, size3.Y) / 2))
      ghost.BackgroundTransparency = value3
      ghostCorner.Transparency = value3
      tween(ghost, { BackgroundTransparency = 0 }, 0.1, Enum.EasingStyle.Quad)
      tween(ghostCorner, { Transparency = 0 }, 0.1, Enum.EasingStyle.Quad)
      animateMinimizeGhost(ghost, ghostStroke, value, size, Library._radius(10), 0.4)
      tween(self.Shadow, { ImageTransparency = self._shadowRest }, 0.45)
      task.delay(0.3, function()
        if self._minimizeGeneration ~= minimizeGeneration or self._destroyed then
          return
        end
        tween(self.Scale, { Scale = self._fitScale or fitScale }, 0)
        self.BodyStroke.Transparency = 0
        self.Root.Visible = true
        self:_clampToScreen(true)
      end)
      task.delay(0.4, function()
        if self._ghost == ghost and self._minimizeGeneration == minimizeGeneration then
          fadeOutMinimizeGhost(self, ghost, ghostCorner, 0.22)
        end
      end)
    end
    -- Window:SetIslandDraggable(value): Sets island draggable.
    function Window:SetIslandDraggable(value)
      self._islandLocked = value == false
    end
    -- Window:ResetIslandPosition(): Reset island position.
    function Window:ResetIslandPosition()
      self._islandAnchor = nil
      if self._islandReset then
        self._islandReset()
      end
      self:_writeConfigSettings({ IslandPosition = false })
    end
    -- Window:SetMinimized(value): Sets minimized.
    function Window:SetMinimized(value)
      if value then
        self:Minimize()
      else
        self:Restore()
      end
    end
    -- Every normal toggle, including the left Ctrl alias, uses one island.
    function Window:Toggle(visible)
      if self._destroyed or not self._introStarted then return end
      if visible == nil then visible = self.Minimized or not self.Open end
      if not self.Open then
        if visible then self:SetVisible(true) end
      else
        self:SetMinimized(not visible)
      end
    end
    -- Explicit full hiding is still available for host scripts.
    function Window:SetVisible(arg)
      if self._destroyed then return end
      if not self._introStarted then
        return
      end
      if self.Minimized then
        if arg ~= false then
          self:Restore()
        end
        return
      end
      if arg == nil then
        arg = not self.Open
      end
      if arg == self.Open then
        return
      end
      self.Open = arg
      self:_refreshActivity()
      self:_refreshToggleButton()
      self:_refreshBackdrop(arg)
      self._minimizeGeneration = (self._minimizeGeneration or 0) + 1
      local minimizeGeneration = self._minimizeGeneration
      local gui = self.Gui
      local fitScale = self._fitScale or 1
      local size = self:GetSize() * fitScale
      local size2 = self.Root.AbsolutePosition + self.Root.AbsoluteSize / 2 - gui.AbsolutePosition
      local value = size * 0.94
      local position, absoluteSize, backgroundTransparency
      if self._ghost then
        position = self._ghost.AbsolutePosition - gui.AbsolutePosition
        absoluteSize = self._ghost.AbsoluteSize
        backgroundTransparency = self._ghost.BackgroundTransparency
      end
      if arg then
        local ghost, ghostCorner, ghostStroke = createMinimizeGhost(
          self,
          position or size2 - value / 2,
          absoluteSize or value,
          Library._radius(10)
        )
        ghost.BackgroundTransparency = backgroundTransparency or 1
        ghostCorner.Transparency = backgroundTransparency or 1
        tween(ghost, { BackgroundTransparency = 0 }, 0.12, Enum.EasingStyle.Quad)
        tween(ghostCorner, { Transparency = 0 }, 0.12, Enum.EasingStyle.Quad)
        animateMinimizeGhost(ghost, ghostStroke, size2 - size / 2, size, Library._radius(10), 0.3)
        tween(self.Shadow, { ImageTransparency = self._shadowRest }, 0.3)
        task.delay(0.2, function()
          if self._minimizeGeneration ~= minimizeGeneration or self._destroyed then
            return
          end
          self.Scale.Scale = fitScale
          self.BodyStroke.Transparency = 0
          self.Root.Visible = true
        end)
        task.delay(0.3, function()
          if self._ghost == ghost and self._minimizeGeneration == minimizeGeneration then
            fadeOutMinimizeGhost(self, ghost, ghostCorner, 0.18)
          end
        end)
      else
        self:_closePopups()
        local position2 = position or self.Root.AbsolutePosition - gui.AbsolutePosition
        local absoluteSize2 = absoluteSize or self.Root.AbsoluteSize
        local ghost, ghostCorner, ghostStroke =
          createMinimizeGhost(self, position2, absoluteSize2, Library._radius(10))
        ghost.BackgroundTransparency = backgroundTransparency or 1
        ghostCorner.Transparency = backgroundTransparency or 1
        tween(ghost, { BackgroundTransparency = 0 }, 0.08, Enum.EasingStyle.Quad)
        tween(ghostCorner, { Transparency = 0 }, 0.08, Enum.EasingStyle.Quad)
        tween(self.Shadow, { ImageTransparency = 1 }, 0.16)
        task.delay(0.08, function()
          if self._minimizeGeneration ~= minimizeGeneration or self._destroyed then
            return
          end
          self.Root.Visible = false
          animateMinimizeGhost(ghost, ghostStroke, size2 - value / 2, value, Library._radius(10), 0.2)
          fadeOutMinimizeGhost(self, ghost, ghostCorner, 0.16)
        end)
      end
    end
  end
  -- Window:SetKeepOnScreen(value): Sets keep on screen.
  function Window:SetKeepOnScreen(value)
    self.KeepOnScreen = value ~= false
    if self.KeepOnScreen then
      self:_clampToScreen()
    end
  end
  -- Window:SetKeybind(value): Sets keybind.
  function Window:SetKeybind(value)
    local key = Util.key(value)
    if not key then return false end
    self.Keybind = key
    if self._keyChipLabel then
      self._keyChipLabel.Text = keyName(key)
    end
    return true
  end

  ------------------------------------------------------------------------------
  -- NOTIFICATIONS & TEARDOWN
  ------------------------------------------------------------------------------
  -- Window:Notify(options): Shows a notification. Options: Title, Content, Type (Success / Warning / Error), Duration, Icon.
  function Window:Notify(options)
    if self._destroyed then return end
    options = normalizeOptions(options, { Text = 'Content', Message = 'Content', Image = 'Icon' })
    if self.Minimized and self._islandActivity then
      self._islandActivity(options)
    end
    local duration = math.clamp(Util.finite(options.Duration, 4), 0.1, 300)
    local entry = notificationColors[options.Type] or Theme.Text
    self._notifyOrder = self._notifyOrder + 1
    local frame = create(
      'Frame',
      {
        Size = UDim2.new(1, 0, 0, 0),
        BackgroundTransparency = 1,
        LayoutOrder = self._notifyOrder,
        Parent = self.NotifyHolder,
      }
    )
    local frame2 = create(
      'Frame',
      {
        Position = UDim2.fromOffset(320, 0),
        Size = UDim2.new(1, 0, 0, 0),
        AutomaticSize = Enum.AutomaticSize.Y,
        BackgroundTransparency = 1,
        Parent = frame,
      }
    )
    local image = create(
      'ImageLabel',
      {
        Position = UDim2.fromOffset(-20, -20),
        Size = UDim2.new(1, 40, 1, 40),
        BackgroundTransparency = 1,
        Image = Assets.Shadow,
        ImageColor3 = Color3.new(0, 0, 0),
        ImageTransparency = 1,
        ScaleType = Enum.ScaleType.Slice,
        SliceCenter = Rect.new(49, 49, 450, 450),
        ZIndex = 0,
        Parent = frame2,
      }
    )
    local group = create(
      'CanvasGroup',
      {
        Size = UDim2.new(1, 0, 0, 0),
        AutomaticSize = Enum.AutomaticSize.Y,
        BackgroundColor3 = Theme.Background,
        BorderSizePixel = 0,
        GroupTransparency = 1,
        Parent = frame2,
      }
    )
    addCorner(group, UDim.new(0, 10))
    local stroke = addStroke(group, Theme.Stroke)
    createTopHighlight(group)
    local frame3 = create(
      'Frame',
      {
        Size = UDim2.new(1, 0, 0, 0),
        AutomaticSize = Enum.AutomaticSize.Y,
        BackgroundTransparency = 1,
        Parent = group,
      }
    )
    addPadding(frame3, 16, 16, 14, 24)
    local value = 0
    if options.Icon then
      createIcon(
        frame3,
        options.Icon,
        entry == Theme.Text and Theme.Accent or entry,
        UDim2.new(0, 0, 0, 8)
      )
      value = 24
    end
    createLabel({
      Position = UDim2.fromOffset(value, 0),
      Size = UDim2.new(1, -28 - value, 0, 16),
      Text = options.Title or 'Notification',
      TextSize = 14,
      TextColor3 = entry,
      Parent = frame3,
    })
    local button = create(
      'TextButton',
      {
        AnchorPoint = Vector2.new(1, 0),
        Position = UDim2.new(1, 6, 0, -5),
        Size = UDim2.fromOffset(24, 24),
        BackgroundTransparency = 1,
        Text = '\195\151',
        TextColor3 = Theme.Muted,
        TextSize = 22,
        FontFace = Fonts.Bold,
        AutoButtonColor = false,
        Parent = frame3,
      }
    )
    button.MouseEnter:Connect(function()
      tween(button, { TextColor3 = Theme.Text }, 0.15)
    end)
    button.MouseLeave:Connect(function()
      tween(button, { TextColor3 = Theme.Muted }, 0.2)
    end)
    if options.Content then
      createLabel({
        Position = UDim2.fromOffset(value, 21),
        Size = UDim2.new(1, -value, 0, 0),
        AutomaticSize = Enum.AutomaticSize.Y,
        Text = options.Content,
        TextSize = 13,
        FontFace = Fonts.Regular,
        TextColor3 = Theme.Muted,
        TextWrapped = true,
        TextTruncate = Enum.TextTruncate.None,
        TextYAlignment = Enum.TextYAlignment.Top,
        Parent = frame3,
      })
    end
    local frame4 = create(
      'Frame',
      {
        AnchorPoint = Vector2.new(0, 1),
        Position = UDim2.new(0, 16, 1, -8),
        Size = UDim2.new(1, -32, 0, 3),
        BackgroundColor3 = Theme.Surface3,
        BorderSizePixel = 0,
        Parent = group,
      }
    )
    addCorner(frame4, UDim.new(1, 0))
    local frame5 = create(
      'Frame',
      { Size = UDim2.fromScale(1, 1), BackgroundColor3 = Theme.Accent, BorderSizePixel = 0, Parent = frame4 }
    )
    addCorner(frame5, UDim.new(1, 0))
    task.defer(function()
      if frame.Parent then
        tween(
          frame,
          { Size = UDim2.new(1, 0, 0, group.AbsoluteSize.Y / self._toastScale.Scale) },
          0.3,
          Enum.EasingStyle.Quint
        )
      end
    end)
    tween(frame2, { Position = UDim2.fromOffset(0, 0) }, 0.5, Enum.EasingStyle.Back)
    tween(group, { GroupTransparency = 0 }, 0.3)
    tween(image, { ImageTransparency = 0.6 }, 0.4)
    tween(frame5, { Size = UDim2.fromScale(0, 1) }, duration, Enum.EasingStyle.Linear)
    local dismissTask
    local flag = false
    local function task2()
      if flag then
        return
      end
      flag = true
      if dismissTask then
        task.cancel(dismissTask)
        dismissTask = nil
      end
      if self._destroyed or not frame.Parent then return end
      for index, toast in ipairs(self._toasts) do
        if toast == task2 then
          table.remove(self._toasts, index)
          break
        end
      end
      tween(frame2, { Position = UDim2.fromOffset(320, 0) }, 0.3, Enum.EasingStyle.Quint)
      tween(group, { GroupTransparency = 1 }, 0.2)
      tween(stroke, { Transparency = 1 }, 0.15)
      tween(image, { ImageTransparency = 1 }, 0.2)
      task.delay(0.22, function()
        frame.ClipsDescendants = true
        tween(frame, { Size = UDim2.new(1, 0, 0, -4) }, 0.22, Enum.EasingStyle.Quint)
        task.delay(0.24, function()
          Util.releaseTree(frame)
          frame:Destroy()
        end)
      end)
    end
    dismissTask = task.delay(duration, function()
      dismissTask = nil
      task2()
    end)
    button.MouseButton1Click:Connect(task2)
    table.insert(self._toasts, task2)
    while #self._toasts > self.MaxNotifications do
      local removed = table.remove(self._toasts, 1)
      removed()
    end
    return { Dismiss = task2 }
  end
  -- Window:Destroy(): Destroys this window.
  function Window:Destroy()
    if self._destroyed then
      return
    end
    self:_flushAppearance()
    self._destroyed = true
    self:_cancelValidation()
    self._minimizeGeneration = (self._minimizeGeneration or 0) + 1
    self._backgroundGeneration = (self._backgroundGeneration or 0) + 1
    for _, hook in ipairs(self._themeHooks) do
      local i = table.find(Library._themeListeners, hook)
      if i then table.remove(Library._themeListeners, i) end
    end
    table.clear(self._themeHooks)
    Util.cancel(self, '_homeTimer')
    Util.cancel(self, '_islandTimer')
    if self._statusFPS then self._statusFPS(false) end
    self:_clearFestive()
    for key, entry in pairs(self.Flags) do
      Util.releaseFlag(self, key, entry)
    end
    table.clear(self._pendingFlags)
    table.clear(self._configListeners)
    if self._workspaceListeners then table.clear(self._workspaceListeners) end
    for _, dismiss in ipairs(table.clone(self._toasts or {})) do dismiss() end
    if self._toasts then table.clear(self._toasts) end
    for control in pairs(self._ownedControls) do
      control._destroyed = true
      for _, disconnect in ipairs(control._listeners or {}) do pcall(disconnect) end
      control._listeners = {}
    end
    table.clear(self._ownedControls)
    table.clear(self._scaleControls)
    table.clear(self._presetControls)
    table.clear(self._snowControls)
    -- Keep the short-lived ripple pool only while another window is active.
    if #Library.Windows == 1 then
      for _, ripple in ipairs(ripplePool) do Util.dispose(ripple) end
      table.clear(ripplePool)
    end
    for index, window in ipairs(Library.Windows) do
      if window == self then
        table.remove(Library.Windows, index)
        break
      end
    end
    for index, connection in ipairs(self._connections) do
      pcall(function()
        connection:Disconnect()
      end)
    end
    self._connections = {}
    self._inputListeners = { Began = {}, Changed = {}, Ended = {}, Render = {} }
    if self._renderConnection then
      self._renderConnection:Disconnect()
      self._renderConnection = nil
    end
    table.clear(self._viewports)
    table.clear(self._accessItems)
    table.clear(self._keyInputs)
    table.clear(self._controls)
    table.clear(self._pinned)
    local gui = self.Gui
    local flag = false
    local function task2()
      if flag then
        return
      end
      flag = true
      -- Drop references held by color, callback and radius registries.
      Util.releaseTree(gui)
      if self._externalDestroy then return end
      if not pcall(gui.Destroy, gui) then
        pcall(function()
          gui.Enabled = false
        end)
      end
    end
    if self._externalDestroy then
      task2()
      return
    end
    local ok, result = pcall(function()
      if self._dialog then
        self._dialog.Close()
      end
      self:_closePopups()
      local fitScale = self._fitScale or 1
      tween(self.Scale, { Scale = fitScale * 0.92 }, 0.22, Enum.EasingStyle.Quint)
      self:_fade(1, 0.2)
      tween(self.BodyStroke, { Transparency = 1 }, 0.12)
      tween(self.Shadow, { ImageTransparency = 1 }, 0.2)
      if self.MiniBar and self.MiniBar.Visible then
        tween(self.MiniBar, { GroupTransparency = 1 }, 0.18)
      end
      if self._backdrop then self._backdrop.Visible = false end
      for _, item in pairs({ self.ToggleButton, self.OpenButton }) do
        if typeof(item) == 'Instance' and item:IsA('GuiObject') then
          tween(item, { Size = UDim2.fromOffset(0, 0) }, 0.2, Enum.EasingStyle.Quint)
        end
      end
    end)
    if not ok then
      warn(
        [[[Darksoul UI] unload animation failed, removing the window directly: ]]
          .. tostring(result)
      )
      task2()
      return
    end
    task.delay(0.24, task2)
  end
  Window.Unload = Window.Destroy
  -- Library:Destroy(): Destroys every window and cleans up.
  function Library:Destroy()
    for i = #Library.Windows, 1, -1 do
      local entry = Library.Windows[i]
      if entry then
        entry:Destroy()
      end
    end
    for _, frame in ipairs(ripplePool) do frame:Destroy() end
    table.clear(ripplePool)
    table.clear(tweenInfoCache)
  end
  Library.Unload = Library.Destroy


  return Library
end)()
return DarksoulUI
