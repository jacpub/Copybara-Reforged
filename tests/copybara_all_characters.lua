-- Lua 5.1: lua tests/copybara_all_characters.lua .
-- Actual core, settings view, bundled AceGUI and codecs; mocked native timing.
-- Synthetic characters only. No writes, processes, network or client claims.
local root = assert(arg[1], "repository root required")
local oldArg = arg
arg = {root .. "/Copybara/Copybara.lua", "", "ui-fixture", root}
local H = assert(loadfile(root .. "/tests/copybara_bridge_mock.lua"))()
arg = oldArg
local same, clone = H.same, H.clone
local total = 0
local function test(name, fn)
   local ok, why = pcall(fn)
   assert(ok, name .. ": " .. tostring(why))
   total = total + 1
   print("PASS [" .. name .. "]")
end
local function vendor(path)
   local e = {
      assert=assert, error=error, pcall=pcall, pairs=pairs, ipairs=ipairs,
      next=next, type=type, tostring=tostring, tonumber=tonumber,
      select=select, unpack=unpack, getmetatable=getmetatable,
      setmetatable=setmetatable, rawget=rawget, rawset=rawset,
      string=string, table=table, math=math, print=print,
   }
   e._G = e
   local chunk = assert(loadfile(path))
   return setfenv(chunk, e)()
end
local base = root .. "/Copybara/External/EmbeddedLibs/"
local serializer = assert(vendor(base .. "LibSerialize/LibSerialize.lua"))
local deflate = assert(vendor(base .. "LibDeflate/LibDeflate.lua"))
local function fresh(saved, id, host, interface)
   local s = H.build("modern", false)
   local e = s.E
   if saved then
      for k in pairs(s.saved) do s.saved[k] = nil end
      for k, v in pairs(saved) do s.saved[k] = clone(v) end
   end
   s.id, s.loggedIn, s.combat = id or "Player-1-00000001", true, false
   s.queue, s.events = {}, {}
   e.GetBuildInfo = function()
      return "mock", "mock", "mock", interface or 120105
   end
   e.UnitGUID = function() return s.id end
   e.IsLoggedIn = function() return s.loggedIn end
   e.InCombatLockdown = function() return s.combat end
   e.C_Timer = {After = function(delay, fn)
      assert(delay == 0)
      s.queue[#s.queue + 1] = fn
   end}
   e.StaticPopupDialogs = {}
   e.StaticPopup_Visible = function() return s.popup ~= nil end
   e.StaticPopup_Show = function(key, text, _, data)
      s.popup = {key=key, text=text, data=data, shown=true,
         dialog=e.StaticPopupDialogs[key]}
      return s.popup
   end
   s.libs.LibSerialize, s.libs.LibDeflate = serializer, deflate
   s.beforeInitialize = function(a)
      function a:RegisterEvent(event, method) s.events[event] = method end
   end
   if host then s.ui.configureHost(host) end
   -- The fixture's post-initialize assertion still observes logout registration.
   s.registered = true
   s.start()
   for i = 1, 10 do e["ChatFrame" .. i].isInitialized = 1 end
   if not saved then
      s.saved.profiles.Source.chatConfig = s.a:GetConfig()
      s.saved.profiles.Source.chatConfig[1].name = "Frozen source"
      s.saved.profileKeys = {A="Current", B="Current"}
   end
   function s.fire(event)
      local method = assert(s.events[event], "unregistered event")
      s.a[method](s.a, event)
   end
   function s.drain()
      local queue = s.queue
      s.queue = {}
      for _, fn in ipairs(queue) do fn() end
   end
   function s.answer(kind)
      local popup = assert(s.popup)
      local dialog = popup.dialog
      if kind == "accept" then
         s.inAccept = true
         dialog.OnAccept(popup, popup.data)
         s.inAccept = false
      elseif kind == "cancel" or kind == "escape" then
         assert(dialog.hideOnEscape)
         dialog.OnCancel(popup, popup.data)
      end
      -- Native acceptance precedes hide. Completing an old request must
      -- not clear a replacement request opened by its callback.
      popup.shown = false
      if s.popup == popup then s.popup = nil end
      dialog.OnHide(popup)
   end
   function s.enable()
      s.a:RequestCopyAll(true)
      s.answer("accept")
   end
   function s.reloads() return #H.calls(s, "ReloadUI") end
   function s.record() return s.saved.copyAll.characters[s.id] end
   function s.unpack(text)
      local bytes = assert(deflate:DecodeForPrint(text:sub(11)))
      local ok, value = serializer:Deserialize(assert(deflate:DecompressDeflate(bytes)))
      assert(ok)
      return value
   end
   return s
end

if arg[2] == "reload-fixture" then
   return {fresh=fresh, H=H}
end

test("default-off upgrade and unchanged export/profile data", function()
   local s = fresh()
   local before = clone(s.saved)
   local text = s.a:GetExportString()
   local enabled = s.a:GetCopyAllStatus()
   assert(not enabled and s.saved.copyAll == nil)
   s.fire("PLAYER_LOGIN"); s.drain()
   same(s.saved, before, "default-off mutated saved data")
   assert(s.a:GetExportString() == text and #s.calls == 0)
end)

for _, action in ipairs({"cancel", "close", "escape"}) do
   test(action .. " preserves saved data, native calls, source and editor", function()
      local s = fresh()
      local input = s.a.Options.constructor.args.transmitInputBox
      input.set({}, "untouched editor")
      local before, calls = clone(s.saved), clone(s.calls)
      s.a:RequestCopyAll(true)
      assert(s.popup.text:find('"Source"', 1, true))
      s.answer(action); s.drain()
      same(s.saved, before, "cancel persisted data")
      same(s.calls, calls, "cancel called native setters")
      assert(input.get() == "untouched editor")
   end)
end

test("frozen source, success before reload, shared and unseen characters", function()
   local s = fresh()
   s.a:RequestCopyAll(true)
   s.saved.profiles.Source.chatConfig[1].name = "Edited later"
   s.saved.profiles.Source = nil
   s.saved.profiles.Current.selectedCharacter = "Other"
   s.answer("accept")
   local job = s.saved.copyAll.job
   assert(s.unpack(job.preset)[1].name == "Frozen source")
   s.E.ReloadUI = function()
      assert(s.record().generation == job.generation, "acknowledgement too late")
      s.calls[#s.calls + 1] = {name="ReloadUI", id=0}
   end
   s.drain()
   assert(s.reloads() == 1)
   assert(s.unpack(s.record().backup.preset)[1].name == "Window 1")
   local saved = clone(s.saved)
   local again = fresh(saved, s.id)
   again.fire("PLAYER_LOGIN"); again.drain()
   assert(#again.calls == 0)
   for _, id in ipairs({"Player-1-00000002", "Player-1-00000003"}) do
      local other = fresh(saved, id)
      other.fire("PLAYER_LOGIN"); other.drain()
      assert(other.reloads() == 1 and other.record().generation == job.generation)
      assert(other.saved.profiles.Current.selectedCharacter == "Other")
   end
   assert(saved.copyAll.characters["Player-1-00000002"] == nil)
end)

test("native initialization, login and combat boundaries", function()
   local s = fresh()
   s.E.ChatFrame10.isInitialized = nil
   s.enable(); s.drain()
   assert(#s.calls == 0 and s.record() == nil)
   s.loggedIn = false
   s.E.ChatFrame10.isInitialized = 1
   s.fire("UPDATE_CHAT_WINDOWS"); s.drain()
   assert(#s.calls == 0)
   s.loggedIn, s.combat = true, true
   s.fire("PLAYER_LOGIN"); s.drain()
   assert(#s.calls == 0 and s.record() == nil)
   s.combat = false
   s.fire("PLAYER_REGEN_ENABLED"); s.drain()
   assert(s.reloads() == 1)
   s.fire("UPDATE_FLOATING_CHAT_WINDOWS"); s.drain()
   assert(s.reloads() == 1 and #s.queue == 0)
end)

test("disable cancels queued work; replacement generation applies once", function()
   local s = fresh()
   s.enable()
   local first = s.saved.copyAll.serial
   s.a:RequestCopyAll(false); s.answer("cancel")
   assert(s.saved.copyAll.job ~= nil)
   s.a:RequestCopyAll(false); s.answer("accept")
   s.drain()
   assert(#s.calls == 0 and s.saved.copyAll.job == nil)
   s.enable(); s.drain()
   assert(s.saved.copyAll.serial == first + 1 and s.reloads() == 1)
   s.a:RequestCopyAll(false); s.answer("accept")
   s.enable(); s.drain()
   assert(s.saved.copyAll.serial == first + 2 and s.reloads() == 2)
   s.fire("PLAYER_LOGIN"); s.drain()
   assert(s.reloads() == 2)
end)

test("stale popup cannot replace a newer generation", function()
   local s = fresh()
   s.enable()
   s.a:RequestCopyAll(false)
   local popup = s.popup
   s.saved.copyAll.serial = s.saved.copyAll.serial + 1
   s.saved.copyAll.job.generation = s.saved.copyAll.serial
   s.answer("accept")
   assert(s.saved.copyAll.job ~= nil and popup ~= nil)
   s.drain()
   assert(#s.calls == 0)
end)

test("malformed persisted state and native preflight fail without writes", function()
   local initial = fresh()
   initial.enable()
   local saved = clone(initial.saved)
   for _, bad in ipairs({false, {}, {version=0}, {version=1,serial=1,characters={}}}) do
      local copy = clone(saved)
      copy.copyAll = bad
      local s = fresh(copy)
      s.fire("PLAYER_LOGIN"); s.drain()
      assert(#s.calls == 0)
   end
   for index, alter in ipairs({
      function(s) s.saved.copyAll.job.preset = "!COPYBARA:!!!" end,
      function(s) s.E.ChatFrame10.AddChannel = false end,
      function(s) s.E.UIParent = nil end,
      function(s)
         s.E.ChatFrame10.GetParent = function() return s.E.ChatFrame1 end
         s.saved.profiles.Source.chatConfig[1].parentName = "ChatFrame1"
         s.saved.copyAll.job.preset = s.a:GetExportString()
      end,
      function(s) s.E.ChatFrame1.SetParent = false end,
   }) do
      local s = fresh(saved)
      alter(s)
      s.fire("PLAYER_LOGIN"); s.drain()
      assert(#s.calls == 0 and s.record() == nil, "preflight case " .. index)
      s.fire("UPDATE_CHAT_WINDOWS"); s.drain()
      assert(#s.calls == 0)
   end
end)

test("partial failure retains original backup; later login retries; confirmed restore", function()
   local s = fresh()
   s.E.SetChatWindowSavedPosition = function() error("synthetic native failure") end
   s.enable(); s.drain()
   assert(s.reloads() == 0 and s.record().generation == nil)
   local backup = s.record().backup.preset
   local retry = fresh(s.saved)
   retry.fire("PLAYER_LOGIN"); retry.drain()
   assert(retry.reloads() == 1 and retry.record().backup.preset == backup)
   local before = clone(retry.saved)
   retry.a:RequestRestoreAutomatic(); retry.answer("escape")
   same(retry.saved, before, "restore cancellation changed data")
   retry.combat = true
   retry.a:RequestRestoreAutomatic(); retry.answer("accept")
   assert(retry.reloads() == 1 and retry.saved.copyAll.job ~= nil)
   retry.combat = false
   retry.a:RequestRestoreAutomatic(); retry.answer("accept")
   assert(retry.reloads() == 2 and retry.saved.copyAll.job == nil)
   assert(retry.record().backup.preset == backup)
end)

test("missing confirmation, identity and readiness fail safely; manual apply remains manual", function()
   for _, api in ipairs({"StaticPopupDialogs", "StaticPopup_Show", "StaticPopup_Visible",
      "UnitGUID", "IsLoggedIn", "InCombatLockdown", "C_Timer"}) do
      local s = fresh()
      s.E[api] = nil
      local before = clone(s.saved)
      s.a:RequestCopyAll(true); s.drain()
      same(s.saved, before, "missing API changed data")
      assert(#s.calls == 0 and not s.popup)
   end
   local s = fresh()
   s.a:LoadConfig(s.saved.profiles.Source.chatConfig)
   assert(s.reloads() == 1 and s.saved.copyAll == nil)
end)

test("real AceDB upgrade, shared profiles and logout preserve account job", function()
   local function actualDB(saved, character)
      local lib, onLogout = {}, nil
      local e = {
         assert=assert, error=error, type=type, pairs=pairs, next=next,
         setmetatable=setmetatable, rawget=rawget, rawset=rawset,
         tostring=tostring, string=string, table=table,
         GetRealmName=function() return "Realm" end,
         UnitName=function() return character end,
         UnitClass=function() return "Mage", "MAGE" end,
         UnitRace=function() return "Human", "Human" end,
         UnitFactionGroup=function() return "Alliance" end,
         GetLocale=function() return "enUS" end,
         GetCurrentRegion=function() return 1 end,
         CreateFrame=function() return {
            RegisterEvent=function() end,
            SetScript=function(_, _, fn) onLogout=fn end,
         } end,
         LibStub={NewLibrary=function() return lib end, GetLibrary=function() end},
      }
      e._G=e
      setfenv(assert(loadfile(base .. "AceDB-3.0/AceDB-3.0.lua")), e)()
      return lib:New(saved, {profile={}}, "Current"), function() onLogout({}, "PLAYER_LOGOUT") end
   end
   local s = fresh()
   s.saved.profileKeys = {["A - Realm"]="Current", ["B - Realm"]="Current"}
   local profiles, keys = clone(s.saved.profiles), clone(s.saved.profileKeys)
   local db, logout = actualDB(s.saved, "A")
   s.a.DB, s.a.Options.DB = db, db
   assert(rawget(db, "sv") == s.saved and db:GetCurrentProfile() == "Current")
   s.enable(); s.drain()
   local preset, backup = s.saved.copyAll.job.preset, s.record().backup.preset
   s.a:SaveConfig(); logout()
   assert(s.reloads() == 1 and s.record().generation == s.saved.copyAll.serial)
   same(s.saved.profiles.Source, profiles.Source, "real DB changed the source snapshot")
   assert(s.saved.copyAll.job.preset == preset and s.record().backup.preset == backup,
      "normal logout changed frozen preset or backup")
   same(s.saved.profileKeys, keys, "real DB changed existing profile mappings")
   local second = fresh(s.saved, "Player-1-00000002")
   local secondDB, secondLogout = actualDB(second.saved, "B")
   second.a.DB, second.a.Options.DB = secondDB, secondDB
   second.fire("PLAYER_LOGIN"); second.drain(); second.a:SaveConfig(); secondLogout()
   assert(second.reloads() == 1 and second.record().generation == second.saved.copyAll.serial)
   assert(second.saved.copyAll.characters[s.id].generation == second.record().generation)
   assert(second.saved.copyAll.job.preset == preset, "shared-profile logout changed the preset")
   same(second.saved.profileKeys, keys, "shared profile was used as character identity")
end)

test("missing selection or source cannot enable copying", function()
   for _, remove in ipairs({
      function(s) s.saved.profiles.Current.selectedCharacter = nil end,
      function(s) s.saved.profiles.Source.chatConfig = nil end,
   }) do
      local s = fresh()
      remove(s)
      local before = clone(s.saved)
      s.a:RequestCopyAll(true)
      same(s.saved, before, "invalid source changed saved data")
      assert(not s.popup and #s.calls == 0)
   end
end)

test("timer failure preserves pending job for a later event", function()
   local s = fresh()
   local after = s.E.C_Timer.After
   s.E.C_Timer.After = function() error("synthetic unavailable timer") end
   s.enable()
   assert(s.saved.copyAll.job and #s.calls == 0 and s.record() == nil)
   s.E.C_Timer.After = after
   s.fire("PLAYER_LOGIN"); s.drain()
   assert(s.reloads() == 1 and s.record().generation == s.saved.copyAll.serial)
end)

for _, host in ipairs({"opaque", "transparent"}) do
   test("owned settings controls on " .. host .. " host", function()
      local s = fresh(nil, nil, host)
      local panel = s.a.optionsFrame
      panel:SetSize(680, 660); panel:Show()
      local all
      for _, node in ipairs(s.ui.nodes) do
         if node.parent == s.ui.content(panel) and node.kind == "CheckButton" then all = node end
      end
      assert(all and not all:GetChecked())
      local editor = s.ui.instances.MultiLineEditBox
      editor:SetText("editor stays")
      all:SetChecked(true); s.ui.fire(all, "OnClick")
      assert(not all:GetChecked() and s.popup)
      s.answer("escape")
      assert(not all:GetChecked() and editor:GetText() == "editor stays")
      all:SetChecked(true); s.ui.fire(all, "OnClick")
      s.answer("accept")
      assert(all:GetChecked())
      s.drain()
      panel:Hide(); panel:Show()
      assert(s.ui.button(panel, "Restore backup"):IsEnabled())
      same(s.ui.errors, {}, "widget error")
   end)
end
for _, host in ipairs({"opaque", "transparent"}) do
   for _, height in ipairs({400, 480, 526, 600, 660, 810}) do
      test("scrolling layout " .. host .. " height " .. height, function()
         local s = fresh(nil, nil, host)
         local canvas = s.a.optionsFrame
         canvas:SetSize(680, height); canvas:Show()
         local content = s.ui.content(canvas)
         assert(content ~= canvas and content:GetWidth() == 652)
         assert(content:GetHeight() == math.max(660, height))
         local scroll = content:GetParent()
         assert(scroll:GetParent() == canvas and scroll.template == "UIPanelScrollFrameTemplate")
         local editor = s.ui.instances.MultiLineEditBox
         local top = -editor.frame.points[1][5]
         local bottom = editor.frame.points[2][5]
         assert(content:GetHeight() - top - bottom >= 134, "editor has no usable height")
         assert(s.ui.button(canvas, "Restore backup") and s.ui.button(canvas, "Apply"))
         local count = #s.ui.nodes
         canvas:Hide(); canvas:SetSize(720, height); canvas:Show()
         assert(#s.ui.nodes == count and content:GetWidth() == 692)
         same(s.ui.errors, {}, "layout caused widget error")
      end)
   end
end
print("All-character cases: " .. total .. "; mocked timing, no client acceptance.")
