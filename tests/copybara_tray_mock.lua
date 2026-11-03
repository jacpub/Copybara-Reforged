-- Run with Lua 5.1, repo root, and the inspected native AddonCompartment.lua.
-- Native frames/settings are mocks. This does not certify rendering or taint.
local root = assert(arg[1], "repository root required")
local nativePath = assert(arg[2], "inspected native AddonCompartment.lua required")
local function read(path)
   local f = assert(io.open(path, "rb"))
   local text = f:read("*a")
   f:close()
   return text
end
local toc = read(root .. "/Copybara/Copybara.toc")
local function metadata(key)
   return toc:match("## " .. key .. ": ([^\r\n]+)")
end
local callback = assert(metadata("AddonCompartmentFunc"))
local icon = assert(metadata("IconTexture"))
local cases = 0
local function test(name, fn)
   fn()
   cases = cases + 1
   print("PASS [" .. name .. "]")
end
local function scene()
   local calls = {}
   local env = {Addon = {optionsFrame = {categoryID = "Copybara Reforged"}}}
   env.Addon.LoadConfig = function() error("tray applied chat settings") end
   env.Addon.SaveConfig = function() error("tray captured chat settings") end
   local g = setmetatable({}, {__index = _G})
   g._G = g
   local chunk = assert(loadfile(root .. "/Copybara/SettingsUI.lua"))
   setfenv(chunk, g)("Copybara", env)
   g.Settings = {OpenToCategory = function(id) calls[#calls + 1] = {"modern", id} end}
   return g, env, calls
end
local function register(g, enabled)
   g.forceinsecure = function() end
   g.UnitName = function() return "Test Character" end
   g.Enum = {AddOnEnableState = {All = 2}}
   g.C_AddOns = {
      GetNumAddOns = function() return 1 end,
      GetAddOnEnableState = function() return enabled and 2 or 0 end,
      GetAddOnMetadata = function(_, key) return metadata(key) end,
      GetAddOnInfo = function() return "Copybara", metadata("Title"), "", true, nil, "INSECURE" end,
   }
   local chunk = assert(loadfile(nativePath))
   setfenv(chunk, g)()
   local frame = setmetatable({registeredAddons = {}}, {__index = g.AddonCompartmentMixin})
   frame.UpdateDisplay = function(self) self.updated = true end
   frame.UnregisterEvent = function(self, event) self.unregistered = event end
   frame:OnEvent("PLAYER_ENTERING_WORLD")
   assert(frame.unregistered == "PLAYER_ENTERING_WORLD" and frame.updated)
   return frame
end

test("native registration uses production metadata and icon", function()
   local g, _, calls = scene()
   local frame = register(g, true)
   assert(#frame.registeredAddons == 1)
   local entry = frame.registeredAddons[1]
   assert(entry.text == "Copybara Reforged" and entry.icon == icon)
   assert(icon == "Interface\\AddOns\\Copybara\\Media\\copybara-reforged-tray.tga")
   assert(#calls == 0, "registration opened settings")
   entry.func(nil, {buttonName = "LeftButton"})
   assert(#calls == 1 and calls[1][1] == "modern" and calls[1][2] == "Copybara Reforged")
   entry.func(nil, {buttonName = "RightButton"})
   assert(#calls == 2 and #frame.registeredAddons == 1, "click duplicated registration")
end)

test("disabled addon is not registered", function()
   local g = scene()
   assert(#register(g, false).registeredAddons == 0)
end)

test("legacy settings opener receives existing panel", function()
   local g, env, calls = scene()
   g.Settings = nil
   g.InterfaceOptionsFrame_OpenToCategory = function(panel) calls[#calls + 1] = {"legacy", panel} end
   g[callback]()
   assert(#calls == 1 and calls[1][2] == env.Addon.optionsFrame)
end)

test("modern opener takes precedence", function()
   local g, _, calls = scene()
   g.InterfaceOptionsFrame_OpenToCategory = function() error("unexpected legacy opener") end
   g[callback]()
   assert(#calls == 1 and calls[1][1] == "modern")
end)

test("missing compartment and settings APIs do not fail", function()
   local g, _, calls = scene()
   assert(g.AddonCompartmentFrame == nil)
   g.Settings = nil
   g.InterfaceOptionsFrame_OpenToCategory = nil
   g[callback]()
   assert(#calls == 0)
end)

test("unavailable modern opener falls back safely", function()
   local g, _, calls = scene()
   g.Settings.OpenToCategory = false
   g.InterfaceOptionsFrame_OpenToCategory = function() calls[#calls + 1] = {"legacy"} end
   g[callback]()
   assert(#calls == 1 and calls[1][1] == "legacy")
end)

test("pre-initialization click is harmless", function()
   local g, env, calls = scene()
   env.Addon = nil
   g[callback]()
   env.Addon = {}
   g[callback]()
   assert(#calls == 0)
end)

print("Tray cases: " .. cases .. "; failures: 0; offline only.")
