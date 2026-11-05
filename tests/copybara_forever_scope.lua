-- Lua 5.1; read-only scope normalization for the Forever reload proposal.
-- The existing dev.2/dev.3 exact comparisons remain in the UI suite.
-- Compare against the owner's unchanged 8907023 checkout before normalizing.
local function replaceOnce(text, before, after)
   local first, last = text:find(before, 1, true)
   assert(first, "missing scope anchor")
   assert(not text:find(before, last + 1, true), "ambiguous scope anchor")
   return text:sub(1, first - 1) .. after .. text:sub(last + 1)
end

local function region(text, first, last)
   local start = assert(text:find(first, 1, true), "missing region start")
   local finish = assert(text:find(last, start + #first, true), "missing region end")
   assert(not text:find(first, start + #first, true), "ambiguous region start")
   return text:sub(start, finish - 1)
end

return function(actual, pinned)
   local detector = [[function private.forever()
   if type(GetBuildInfo) ~= "function" then return false end
   local ok, _, _, _, interface = pcall(GetBuildInfo)
   return ok and finite(interface) and interface >= 16000 and interface < 20000
end

]]
   actual = replaceOnce(actual, detector, "")
   actual = replaceOnce(actual, "private.stage = {}\n", "")

   -- Only these runtime regions are authorized by this proposal.
   -- Everything between them, including codecs, validators, options and
   -- capture/save bodies, must still match the current pinned source exactly.
   for _, anchors in ipairs({
      {"function Copybara:LoadConfig(config, boundary)", "private.preflight = {}"},
      {"local function transaction(self, config, before, after)",
         "function Copybara:GetCopyAllStatus()"},
      {"function Copybara:QueueAutomaticCopy()", "local popupKey = "},
      {"function private.confirm(self, text, accept, refresh)",
         "function Copybara:RequestCopyAll(enabled, refresh)"},
      {"function Copybara:RequestCopyAll(enabled, refresh)",
         "function Copybara:RequestRestoreAutomatic(refresh)"},
      {"function Copybara:RequestRestoreAutomatic(refresh)", "function Options:Setter"},
   }) do
      local oldStart = anchors[1]
      if oldStart == "function private.confirm(self, text, accept, refresh)" then
         oldStart = "local function confirm(self, text, accept, refresh)"
      end
      actual = replaceOnce(actual, region(actual, anchors[1], anchors[2]),
         region(pinned, oldStart, anchors[2]))
   end
   assert(actual == pinned,
      "Forever revision changed source outside the authorized runtime regions")
   return pinned
end
