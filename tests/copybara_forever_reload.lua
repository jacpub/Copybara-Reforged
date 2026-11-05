-- Lua 5.1: lua tests/copybara_forever_reload.lua .
-- Actual core/view/AceGUI/codecs through the existing fixture.
-- Synthetic native click/timer timing only; no actual-client acceptance.
local root = assert(arg[1], "repository root required")
local savedArg = arg
arg = {root, "reload-fixture"}
local F = assert(loadfile(root .. "/tests/copybara_all_characters.lua"))()
arg = savedArg
local H, fresh = F.H, F.fresh
local total = 0

local function test(name, fn)
   local ok, why = pcall(fn)
   assert(ok, name .. ": " .. tostring(why))
   total = total + 1
   print("PASS [" .. name .. "]")
end

local function scene(saved, id, interface)
   local s = fresh(saved, id, nil, interface or 16001)
   local nativeReload = s.E.ReloadUI
   s.E.ReloadUI = function()
      assert(s.inAccept, "Forever reload escaped the genuine accept callback")
      assert(s.popup and s.popup.shown, "popup hid before reload request")
      assert(#H.calls(s, "SetParent") == 0, "chat work preceded reload")
      if s.beforeReload then s.beforeReload() end
      nativeReload()
   end
   return s
end

local function resetCalls(s)
   s.calls = {}
end

local function assertUnchanged(s, saved, calls)
   H.same(s.saved, saved, "rejected/cancelled operation changed saved data")
   H.same(s.calls, calls or {}, "rejected/cancelled operation called native work")
end

local function invoke(s, route)
   local args = s.a.Options.constructor.args
   if route == "apply" then
      args.copy.func({})
   elseif route == "import" then
      args.transmitInputBox.set({}, s.a:GetExportString())
      s.a:ImportConfigString()
   else
      s.a:LoadConfig(s.saved.profiles.Source.chatConfig)
   end
end

local function applied(s, name)
   assert(s.reloads() == 1, "expected exactly one reload")
   assert(s.calls[1].name == "ReloadUI", "reload was not first native operation")
   assert(#H.calls(s, "SetParent") == 10, "incomplete permanent-window application")
   assert(H.calls(s, "SetChatWindowName", 1)[1].args[1] == name,
      "staged configuration changed")
end

for _, route in ipairs({"apply", "import", "direct"}) do
   test(route .. ": confirm before copy, reload before work", function()
      local s = scene()
      local saved = H.clone(s.saved)
      invoke(s, route)
      assert(s.popup and #s.calls == 0, "manual route copied before confirmation")
      s.drain()
      assert(#s.calls == 0, "timer applied a manual request")
      local popup = s.popup
      s.answer("accept")
      applied(s, "Frozen source")
      H.same(s.saved, saved, "manual route changed profiles or automatic state")
      popup.dialog.OnAccept(popup, popup.data)
      assert(s.reloads() == 1, "completed accept was replayable")
   end)

   for _, action in ipairs({"cancel", "escape", "close"}) do
      test(route .. ": " .. action .. " has no mutation or chat output", function()
         local s = scene()
         invoke(s, route)
         local saved, calls, messages = H.clone(s.saved), H.clone(s.calls),
            H.clone(s.messages)
         s.answer(action)
         s.drain()
         assertUnchanged(s, saved, calls)
         H.same(s.messages, messages, "cancellation printed chat output")
      end)
   end

   for _, cut in ipairs({
      {"combat", function(s) s.combat = true end},
      {"logged-out", function(s) s.loggedIn = false end},
      {"not-initialized", function(s) s.E.ChatFrame10.isInitialized = nil end},
      {"missing-reload", function(s) s.E.ReloadUI = nil end},
      {"missing-frame-method", function(s) s.E.ChatFrame10.AddChannel = nil end},
      {"missing-setter", function(s) s.E.SetChatWindowColor = nil end},
      {"unsafe-parent", function(s) s.E.UIParent = nil end},
   }) do
      test(route .. ": accept rechecks " .. cut[1], function()
         local s = scene()
         invoke(s, route)
         cut[2](s)
         local saved = H.clone(s.saved)
         s.answer("accept")
         assertUnchanged(s, saved)
      end)
   end
end

for _, change in ipairs({
   {"selection", function(s) s.saved.profiles.Current.selectedCharacter = "Other" end},
   {"profile", function(s) s.current = "Other" end},
   {"source-identity", function(s)
      s.saved.profiles.Source = H.clone(s.saved.profiles.Source)
   end},
   {"source-content", function(s)
      s.saved.profiles.Source.chatConfig[1].name = "Changed"
   end},
   {"source-config-identity", function(s)
      s.saved.profiles.Source.chatConfig = H.clone(s.saved.profiles.Source.chatConfig)
   end},
}) do
   test("Apply rejects stale " .. change[1], function()
      local s = scene()
      invoke(s, "apply")
      change[2](s)
      local saved = H.clone(s.saved)
      s.answer("accept")
      assertUnchanged(s, saved)
   end)
end

test("Import rejects a changed exact input buffer", function()
   local s = scene()
   invoke(s, "import")
   s.a.Options.constructor.args.transmitInputBox.set({}, "!COPYBARA:changed")
   local saved = H.clone(s.saved)
   s.answer("accept")
   assertUnchanged(s, saved)
end)

test("invalid import never opens a confirmation", function()
   local s = scene()
   local saved = H.clone(s.saved)
   s.a.Options.constructor.args.transmitInputBox.set({}, "!COPYBARA:!!!")
   s.a:ImportConfigString()
   assert(not s.popup)
   assertUnchanged(s, saved)
end)

test("serialized boundary-shaped fields do not authorize application", function()
   local s = scene()
   local config = H.clone(s.saved.profiles.Source.chatConfig)
   config[1].reload = true
   config[1].confirmed = true
   config[1].before = true
   config[1].after = true
   s.a:LoadConfig(config, {before=function() error("untrusted callback") end})
   assert(not s.popup and #s.calls == 0)
   s.a:LoadConfig(config)
   assert(s.popup and #s.calls == 0)
   local popup = s.popup
   popup.dialog.OnAccept(popup, {accept=function() error("untrusted data") end})
   assert(#s.calls == 0 and s.popup == popup)
   s.answer("accept")
   applied(s, "Frozen source")
end)

test("automatic event stages a prompt, never an event/timer reload", function()
   local s = scene()
   s.enable()
   assert(s.saved.copyAll.job and #s.calls == 0 and not s.record())
   for i = 1, 5 do s.fire("UPDATE_CHAT_WINDOWS") end
   assert(#s.queue == 1, "repeat events queued duplicate timers")
   s.drain()
   assert(s.popup and #s.calls == 0 and not s.record())
   local popup = s.popup
   for i = 1, 5 do
      s.fire("UPDATE_FLOATING_CHAT_WINDOWS")
      s.drain()
   end
   assert(s.popup == popup and #s.queue == 0 and #s.calls == 0)
   local job = s.saved.copyAll.job
   s.beforeReload = function()
      assert(not s.record(), "backup or acknowledgement preceded reload request")
   end
   s.answer("accept")
   applied(s, "Frozen source")
   assert(s.record().generation == job.generation)
   assert(s.unpack(s.record().backup.preset)[1].name == "Window 1")
   s.fire("PLAYER_LOGIN")
   s.drain()
   assert(not s.popup and s.reloads() == 1)
   local again = scene(s.saved, s.id)
   again.fire("PLAYER_LOGIN")
   again.drain()
   assert(not again.popup and #again.calls == 0, "same character copied twice")
   local other = scene(s.saved, "Player-1-00000002")
   other.fire("PLAYER_LOGIN")
   other.drain()
   assert(other.popup and #other.calls == 0 and not other.record())
   other.answer("accept")
   applied(other, "Frozen source")
   assert(other.record().generation == job.generation)
end)

test("automatic cancellation keeps job but changes no backup, settings or chat output", function()
   local s = scene()
   s.enable()
   s.drain()
   local saved, messages = H.clone(s.saved), H.clone(s.messages)
   s.answer("cancel")
   for i = 1, 4 do s.fire("UPDATE_CHAT_WINDOWS"); s.drain() end
   assertUnchanged(s, saved)
   H.same(s.messages, messages, "automatic cancellation printed output")
   assert(not s.popup and #s.queue == 0, "cancelled generation prompted repeatedly")
end)

test("automatic backup captures edits inside accept before reload and setters", function()
   local s = scene()
   local live = s.a:GetConfig()
   local captures = 0
   s.a.GetConfig = function()
      captures = captures + 1
      assert(s.inAccept and s.popup and s.popup.shown,
         "backup capture escaped the shown native accept callback")
      assert(#s.calls == 0 and not s.record(),
         "capture followed reload, mutation or backup persistence")
      return live
   end
   s.enable()
   s.drain()
   assert(s.popup and captures == 0, "backup froze at prompt creation")
   live[1].name = "Edited while confirmation is open"
   local saved = H.clone(s.saved)
   s.beforeReload = function()
      assert(captures == 1, "live backup was not captured before reload")
      H.same(s.saved, saved, "backup persisted before accepted reload request")
   end
   local setParent = s.E.ChatFrame1.SetParent
   s.E.ChatFrame1.SetParent = function(frame, parent)
      assert(s.reloads() == 1 and s.record().backup,
         "setter preceded accepted reload or backup persistence")
      assert(s.unpack(s.record().backup.preset)[1].name == live[1].name,
         "setter saw stale backup")
      return setParent(frame, parent)
   end
   s.answer("accept")
   applied(s, "Frozen source")
   assert(captures == 1)
   assert(s.unpack(s.record().backup.preset)[1].name ==
      "Edited while confirmation is open")
end)

for _, failure in ipairs({"nil", "throw", "invalid", "unauthorized-parent"}) do
   test("accept-time backup capture rejects " .. failure .. " without work", function()
      local s = scene()
      s.enable()
      s.drain()
      local live = s.a:GetConfig()
      local captures = 0
      s.a.GetConfig = function()
         captures = captures + 1
         assert(s.inAccept and #s.calls == 0 and not s.record())
         if failure == "nil" then return end
         if failure == "throw" then error("synthetic capture failure") end
         if failure == "invalid" then live[10].width = nil end
         if failure == "unauthorized-parent" then
            live[10].parentName = "MissingParent"
         end
         return live
      end
      local saved = H.clone(s.saved)
      s.answer("accept")
      assert(captures == 1)
      assertUnchanged(s, saved)
      for i = 1, 4 do s.fire("UPDATE_CHAT_WINDOWS"); s.drain() end
      assert(not s.popup and #s.queue == 0 and captures == 1,
         "displayed failed acceptance caused a prompt storm")
      assertUnchanged(s, saved)
   end)
end

for _, cut in ipairs({
   {"saved-state", function(s)
      s.saved.copyAll.job.source = "Changed during capture"
   end},
   {"identity", function(s) s.id = "Player-1-00000002" end},
   {"combat", function(s) s.combat = true end},
   {"readiness", function(s) s.E.ChatFrame10.isInitialized = nil end},
   {"setter-api", function(s) s.E.SetChatWindowColor = nil end},
   {"reload-api", function(s) s.E.ReloadUI = nil end},
}) do
   test("final read-only preflight rejects capture-time " .. cut[1], function()
      local s = scene()
      s.enable()
      s.drain()
      local live = s.a:GetConfig()
      local expected
      s.a.GetConfig = function()
         assert(s.inAccept and #s.calls == 0 and not s.record())
         cut[2](s)
         expected = H.clone(s.saved)
         return live
      end
      s.answer("accept")
      assert(expected, "accept did not reach capture")
      assertUnchanged(s, expected)
   end)
end

test("failed reload request never persists the captured backup or calls setters", function()
   local s = scene()
   s.enable()
   s.drain()
   local saved = H.clone(s.saved)
   local requests = 0
   s.E.ReloadUI = function()
      requests = requests + 1
      assert(s.inAccept and s.popup.shown and not s.record() and #s.calls == 0)
      error("synthetic rejected reload request")
   end
   s.answer("accept")
   assert(requests == 1)
   assertUnchanged(s, saved)
end)

test("overlapping manual popup leaves automatic confirmation retryable", function()
   local s = scene()
   s.enable()
   invoke(s, "apply")
   local manual = assert(s.popup)
   local saved = H.clone(s.saved)
   for i = 1, 4 do
      s.fire("UPDATE_CHAT_WINDOWS")
      s.drain()
      assert(s.popup == manual, "automatic request replaced the manual popup")
      assertUnchanged(s, saved)
   end
   s.answer("cancel")
   assertUnchanged(s, saved)
   for i = 1, 5 do s.fire("UPDATE_CHAT_WINDOWS") end
   assert(#s.queue == 1, "retry events queued duplicate callbacks")
   s.drain()
   local automatic = assert(s.popup, "undisplayed automatic attempt was consumed")
   assert(automatic ~= manual and not s.record() and #s.calls == 0)
   s.answer("cancel")
   for i = 1, 5 do s.fire("UPDATE_CHAT_WINDOWS"); s.drain() end
   assert(not s.popup and #s.queue == 0, "real cancellation did not suppress storms")
   assertUnchanged(s, saved)
end)

for _, failure in ipairs({
   "StaticPopupDialogs", "StaticPopup_Show", "StaticPopup_Visible",
   "show-nil", "show-throw",
}) do
   test("undisplayed automatic " .. failure .. " retries on later events", function()
      local s = scene()
      s.enable()
      local dialogs, show, visible =
         s.E.StaticPopupDialogs, s.E.StaticPopup_Show, s.E.StaticPopup_Visible
      local showAttempts = 0
      if failure == "show-nil" or failure == "show-throw" then
         s.E.StaticPopup_Show = function()
            showAttempts = showAttempts + 1
            if failure == "show-throw" then error("synthetic show failure") end
            return nil
         end
      else
         s.E[failure] = nil
      end
      local saved = H.clone(s.saved)
      s.drain()
      for i = 1, 3 do s.fire("UPDATE_CHAT_WINDOWS"); s.drain() end
      assert(not s.popup and not s.record() and #s.queue == 0)
      assertUnchanged(s, saved)
      if failure == "show-nil" or failure == "show-throw" then
         assert(showAttempts == 4, "failed display consumed the automatic attempt")
      end
      s.E.StaticPopupDialogs = dialogs
      s.E.StaticPopup_Show = show
      s.E.StaticPopup_Visible = visible
      for i = 1, 5 do s.fire("UPDATE_FLOATING_CHAT_WINDOWS") end
      assert(#s.queue == 1)
      s.drain()
      local popup = assert(s.popup, "recovered popup API could not retry")
      for i = 1, 5 do s.fire("UPDATE_CHAT_WINDOWS"); s.drain() end
      assert(s.popup == popup and #s.queue == 0)
      assertUnchanged(s, saved)
      s.answer("cancel")
      for i = 1, 5 do s.fire("UPDATE_CHAT_WINDOWS"); s.drain() end
      assert(not s.popup and #s.queue == 0)
      assertUnchanged(s, saved)
   end)
end

for _, cut in ipairs({
   {"combat", function(s) s.combat = true end},
   {"readiness", function(s) s.E.ChatFrame10.isInitialized = nil end},
   {"missing-api", function(s) s.E.ChatFrame10.AddChannel = nil end},
   {"new-generation", function(s)
      s.saved.copyAll.serial = s.saved.copyAll.serial + 1
      s.saved.copyAll.job.generation = s.saved.copyAll.serial
   end},
   {"changed-preset", function(s)
      s.saved.copyAll.job.preset = "!COPYBARA:!!!"
   end},
   {"disabled", function(s) s.saved.copyAll.job = nil end},
}) do
   test("automatic accept rejects " .. cut[1], function()
      local s = scene()
      s.enable()
      s.drain()
      cut[2](s)
      local saved = H.clone(s.saved)
      s.answer("accept")
      assertUnchanged(s, saved)
   end)
end

test("Forever enable confirmation rejects stale source before saving a job", function()
   local s = scene()
   s.a:RequestCopyAll(true)
   s.saved.profiles.Source.chatConfig[1].name = "Changed"
   local saved = H.clone(s.saved)
   s.answer("accept")
   assertUnchanged(s, saved)
   assert(s.saved.copyAll == nil)
end)

test("first backup survives a failed native application and next-login retry", function()
   local s = scene()
   s.E.SetChatWindowSavedPosition = function() error("synthetic setter failure") end
   s.enable()
   s.drain()
   local live = s.a:GetConfig()
   live[1].name = "First accepted original"
   s.a.GetConfig = function() return live end
   s.answer("accept")
   assert(s.reloads() == 1, "Forever must request reload before native work")
   assert(s.record().backup and s.record().generation == nil)
   local backup = s.record().backup.preset
   assert(s.unpack(backup)[1].name == "First accepted original")
   for i = 1, 4 do s.fire("UPDATE_CHAT_WINDOWS"); s.drain() end
   assert(not s.popup and #s.queue == 0 and s.reloads() == 1,
      "partial failure prompted repeatedly in the same session")
   local retry = scene(s.saved, s.id)
   local recaptures = 0
   retry.a.GetConfig = function()
      recaptures = recaptures + 1
      error("must not replace the first same-generation backup")
   end
   retry.fire("PLAYER_LOGIN")
   retry.drain()
   assert(retry.popup and #retry.calls == 0)
   local saved = H.clone(retry.saved)
   retry.answer("cancel")
   assertUnchanged(retry, saved)
   assert(recaptures == 0)
   retry = scene(retry.saved, retry.id)
   retry.a.GetConfig = function()
      recaptures = recaptures + 1
      error("must not recapture partially applied live settings")
   end
   retry.fire("PLAYER_LOGIN")
   retry.drain()
   assert(retry.popup and #retry.calls == 0)
   retry.beforeReload = function()
      assert(retry.record().backup.preset == backup)
      assert(retry.record().generation == nil)
   end
   retry.answer("accept")
   applied(retry, "Frozen source")
   assert(retry.record().backup.preset == backup)
   assert(recaptures == 0, "partial-failure retry captured a replacement backup")
   assert(retry.record().generation == retry.saved.copyAll.serial)
end)

local function copied()
   local s = scene()
   s.enable()
   s.drain()
   s.answer("accept")
   resetCalls(s)
   return s
end

test("Restore requests reload before applying backup or disabling job", function()
   local s = copied()
   local backup = s.record().backup.preset
   s.beforeReload = function()
      assert(s.saved.copyAll.job, "restore disabled copying before reload")
      assert(s.record().backup.preset == backup)
   end
   s.a:RequestRestoreAutomatic()
   assert(s.popup and #s.calls == 0)
   s.answer("accept")
   applied(s, "Window 1")
   assert(s.saved.copyAll.job == nil and s.record().backup.preset == backup)
end)

test("Restore cancellation changes no chat output or data", function()
   local s = copied()
   s.a:RequestRestoreAutomatic()
   local saved, messages = H.clone(s.saved), H.clone(s.messages)
   s.answer("escape")
   assertUnchanged(s, saved)
   H.same(s.messages, messages, "restore cancellation printed output")
end)

for _, cut in ipairs({
   {"combat", function(s) s.combat = true end},
   {"readiness", function(s) s.E.ChatFrame10.isInitialized = nil end},
   {"missing-api", function(s) s.E.ReloadUI = nil end},
   {"backup", function(s) s.record().backup.preset = "!COPYBARA:!!!" end},
   {"generation", function(s)
      s.saved.copyAll.serial = s.saved.copyAll.serial + 1
      s.saved.copyAll.job.generation = s.saved.copyAll.serial
   end},
}) do
   test("Restore accept rejects stale " .. cut[1], function()
      local s = copied()
      s.a:RequestRestoreAutomatic()
      cut[2](s)
      local saved = H.clone(s.saved)
      s.answer("accept")
      assertUnchanged(s, saved)
   end)
end

for _, api in ipairs({
   "StaticPopupDialogs", "StaticPopup_Show", "StaticPopup_Visible",
   "IsLoggedIn", "InCombatLockdown", "ReloadUI",
}) do
   test("missing " .. api .. " prevents manual mutation", function()
      local s = scene()
      s.E[api] = nil
      local saved = H.clone(s.saved)
      invoke(s, "apply")
      assert(not s.popup)
      assertUnchanged(s, saved)
   end)
end

test("old callback completion does not erase a replacement popup", function()
   local s = scene()
   s.a:RequestCopyAll(true, function()
      if s.saved.copyAll and s.saved.copyAll.job then
         -- Model another native request taking the shared popup slot.
         s.popup = nil
         s.a:RequestCopyAll(false)
      end
   end)
   local old = s.popup
   s.answer("accept")
   assert(s.popup and s.popup ~= old and s.popup.shown,
      "old callback erased the replacement popup")
   assert(s.saved.copyAll.job and #s.calls == 0)
   s.answer("cancel")
   assert(s.saved.copyAll.job)
end)

for _, interface in ipairs({16000, 16001, 19999}) do
   test("Forever interface " .. interface .. " requires confirmation", function()
      local s = scene(nil, nil, interface)
      invoke(s, "apply")
      assert(s.popup and #s.calls == 0)
      s.answer("accept")
      applied(s, "Frozen source")
   end)
end

for _, interface in ipairs({15999, 20000, 120105}) do
   test("non-Forever interface " .. interface .. " retains original ordering", function()
      local s = fresh(nil, nil, nil, interface)
      invoke(s, "apply")
      assert(not s.popup and s.reloads() == 1)
      assert(s.calls[1].name == "SetParent")
      assert(s.calls[#s.calls].name == "ReloadUI")
   end)
end

print("Forever reload cases: " .. total .. "; UNRUN proposal, mocked timing only.")
