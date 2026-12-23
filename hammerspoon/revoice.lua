-- revoice Hammerspoon hotkeys
-- ⌃⇧Z : rewrite selected text (auto style by app; Claude → Codex → Kimi → Ollama, or REWRITE_BACKEND)
-- ⌃⇧E : rewrite selected text with a custom instruction (prompt box)
-- ⌃⇧1 : rewrite in Founder style (direct, decisive)
-- ⌃⇧2 : rewrite in Casual style (relaxed, friendly)
-- ⌃⇧3 : rewrite in Professional style (polished business)
-- ⌃⇧4 : rewrite in Concise style (half the words)
-- ⌃⇧R : one-press context-aware reply from the screen and selected text
-- ⌃⇧P : turn a selected rough request into a useful AI prompt
-- ⌃⇧A : answer a selected question (or enter one) using context
--
-- The rewrite streams into a glowing orb HUD, then lands in a preview:
--   ⏎ paste it · R regenerate · 1–4 re-run in a style · esc keep original
--
-- Style prompts are editable files in ~/.revoice/styles/
-- Requires the revoice CLI (see ../README.md).

local CLI = os.getenv("HOME") .. "/.revoice/bin/revoice.js"

local function findNode()
  for _, p in ipairs({ "/opt/homebrew/bin/node", "/usr/local/bin/node", "/usr/bin/node" }) do
    if hs.fs.attributes(p) then return p end
  end
  local out = hs.execute("command -v node", true)
  if out then
    out = out:gsub("%s+$", "")
    if out ~= "" and hs.fs.attributes(out) then return out end
  end
  return nil
end

-- Hammerspoon runs with a bare PATH (/usr/bin:/bin:...), so the CLI would not
-- find `codex`/`claude` installed via npm/nvm/volta. Resolve the user's login
-- shell PATH once and hand it to every CLI task.
local shellPath
local function taskEnv()
  if not shellPath then
    local out = hs.execute("echo -n \"$PATH\"", true)
    shellPath = (out and out:gsub("%s+$", "") or "")
    if shellPath == "" then shellPath = os.getenv("PATH") or "/usr/bin:/bin" end
    for _, extra in ipairs({ "/opt/homebrew/bin", "/usr/local/bin", os.getenv("HOME") .. "/.local/bin" }) do
      if not shellPath:find(extra, 1, true) then shellPath = shellPath .. ":" .. extra end
    end
  end
  local env = { PATH = shellPath, HOME = os.getenv("HOME") }
  for _, k in ipairs({ "USER", "LANG", "TMPDIR", "SHELL" }) do
    if os.getenv(k) then env[k] = os.getenv(k) end
  end
  return env
end

-- context awareness: pick a tone from the frontmost app for plain ⌃⇧Z ------
-- (override or extend in ~/.revoice/app-styles.json:
--   { "com.tinyspeck.slackmacgap": "casual", "com.apple.mail": "professional" })
local DEFAULT_APP_STYLES = {
  ["com.tinyspeck.slackmacgap"] = "casual",   -- Slack
  ["com.hnc.Discord"] = "casual",             -- Discord
  ["net.whatsapp.WhatsApp"] = "casual",       -- WhatsApp
  ["com.apple.MobileSMS"] = "casual",         -- Messages
  ["ru.keepcoder.Telegram"] = "casual",       -- Telegram
  ["com.apple.mail"] = "professional",        -- Mail
  ["com.microsoft.Outlook"] = "professional", -- Outlook
  ["com.readdle.smartemail-Mac"] = "professional", -- Spark
}

local function loadAppStyles()
  local path = os.getenv("HOME") .. "/.revoice/app-styles.json"
  if hs.fs.attributes(path) then
    local ok, custom = pcall(hs.json.read, path)
    if ok and type(custom) == "table" then
      local merged = {}
      for k, v in pairs(DEFAULT_APP_STYLES) do merged[k] = v end
      for k, v in pairs(custom) do merged[k] = v end
      return merged
    end
  end
  return DEFAULT_APP_STYLES
end

local function styleForFrontmostApp()
  local app = hs.application.frontmostApplication()
  local bundle = app and app:bundleID()
  if not bundle then return nil end
  local style = loadAppStyles()[bundle]
  if style == "" then return nil end -- explicit "use the voice guide"
  return style
end

-- ✨ liquid-glass HUD: frosted glass pill over drifting aurora blobs, with a
-- glowing orb, sparkles, and a live stream tail (hs.webview + CSS glass) ----
local ORB_MESSAGES = {
  "reading your vibe…",
  "borrowing your voice…",
  "tuning the words…",
  "making it sound like you…",
  "spinning up sentences…",
  "distilling the point…",
}

-- safely embed a Lua string as a JS string literal
local function jsStr(s)
  return hs.json.encode(s or "") or '""'
end

local function htmlEscape(s)
  return (s or ""):gsub("&", "&amp;"):gsub("<", "&lt;"):gsub(">", "&gt;")
end

-- shared liquid-glass CSS: aurora blobs behind a backdrop-blurred glass card
-- with a luminous border and a specular top highlight
local GLASS_CSS = [[
*{margin:0;padding:0;box-sizing:border-box}
html,body{background:transparent;overflow:hidden;height:100%;
  font-family:-apple-system,BlinkMacSystemFont,sans-serif;
  -webkit-font-smoothing:antialiased}
.scene{position:fixed;inset:0;border-radius:26px;overflow:hidden}
.blobs{position:absolute;inset:-45%}
.blob{position:absolute;width:65%;height:85%;border-radius:50%;
  filter:blur(30px);opacity:.9}
.b1{background:radial-gradient(circle,#7c5cff 0%,transparent 68%);
  animation:drift1 7s ease-in-out infinite}
.b2{background:radial-gradient(circle,#2ee6ff 0%,transparent 68%);right:0;
  animation:drift2 9s ease-in-out infinite}
.b3{background:radial-gradient(circle,#ff6ad5 0%,transparent 68%);
  left:28%;top:28%;animation:drift3 11s ease-in-out infinite}
@keyframes drift1{50%{transform:translate(28%,18%) scale(1.25)}}
@keyframes drift2{50%{transform:translate(-24%,14%) scale(.85)}}
@keyframes drift3{50%{transform:translate(14%,-18%) scale(1.2)}}
.glass{position:absolute;inset:0;border-radius:26px;
  background:linear-gradient(135deg,rgba(255,255,255,.18),rgba(255,255,255,.05));
  -webkit-backdrop-filter:blur(24px) saturate(1.8);
  backdrop-filter:blur(24px) saturate(1.8);
  border:1px solid rgba(255,255,255,.38);
  box-shadow:inset 0 1px 0 rgba(255,255,255,.5),
    inset 0 -1px 0 rgba(255,255,255,.08),
    0 8px 32px rgba(20,10,60,.35)}
.glass::before{content:"";position:absolute;top:1px;left:8%;right:38%;
  height:46%;border-radius:26px 26px 60% 60%;pointer-events:none;
  background:linear-gradient(rgba(255,255,255,.3),transparent)}
]]

local function hudHTML(message)
  return [[<!DOCTYPE html><html><head><meta charset="utf-8"><style>
]] .. GLASS_CSS .. [[
.glass{display:flex;align-items:center;gap:16px;padding:0 20px}
.orbwrap{position:relative;flex:none;width:40px;height:40px}
.orb{position:absolute;inset:3px;border-radius:50%;
  background:radial-gradient(circle at 32% 28%,#fff 0%,#cdb6ff 30%,#8a63ff 62%,#4b2fd6 100%);
  box-shadow:0 0 18px 5px rgba(150,110,255,.8),
    inset 0 0 8px rgba(255,255,255,.65);
  animation:breathe 1.7s ease-in-out infinite}
@keyframes breathe{50%{transform:scale(1.16);
  box-shadow:0 0 28px 9px rgba(150,110,255,.95),
    inset 0 0 10px rgba(255,255,255,.8)}}
.orb.done{background:radial-gradient(circle at 32% 28%,#fff 0%,#a6f5c8 30%,#3fd98a 62%,#14a35c 100%);
  box-shadow:0 0 26px 9px rgba(80,230,150,.85),inset 0 0 10px rgba(255,255,255,.8);
  animation:pop .4s ease-out forwards}
@keyframes pop{0%{transform:scale(.9)}55%{transform:scale(1.45)}100%{transform:scale(1.1)}}
.sp{position:absolute;color:#fff;font-size:10px;
  text-shadow:0 0 6px rgba(200,170,255,.9);opacity:0;
  animation:twinkle 2.4s linear infinite}
.sp1{top:-6px;left:16px;animation-delay:0s}
.sp2{top:14px;left:-8px;animation-delay:.8s}
.sp3{top:28px;left:38px;animation-delay:1.6s}
@keyframes twinkle{0%,100%{opacity:0;transform:scale(.4) rotate(0deg)}
  50%{opacity:.95;transform:scale(1.1) rotate(180deg)}}
.txt{min-width:0;flex:1}
#status{color:#fff;font-size:15px;font-weight:600;
  text-shadow:0 1px 8px rgba(30,10,80,.5);white-space:nowrap;
  overflow:hidden;text-overflow:ellipsis}
#stream{color:rgba(255,255,255,.78);font-size:12px;margin-top:3px;
  white-space:nowrap;overflow:hidden;text-shadow:0 1px 4px rgba(30,10,80,.4)}
</style></head><body><div class="scene">
<div class="blobs"><div class="blob b1"></div><div class="blob b2"></div><div class="blob b3"></div></div>
<div class="glass">
  <div class="orbwrap"><div class="orb" id="orb"></div>
    <span class="sp sp1">✦</span><span class="sp sp2">✧</span><span class="sp sp3">⋆</span>
  </div>
  <div class="txt"><div id="status">]] .. htmlEscape(message) .. [[</div><div id="stream"></div></div>
</div></div>
<script>
function setStatus(t){document.getElementById('status').textContent=t}
function setStream(t){document.getElementById('stream').textContent=t}
function pop(){document.getElementById('orb').className='orb done';setStatus('ready ✓')}
</script></body></html>]]
end

local hud = { wv = nil, timer = nil, watchdog = nil, streamText = "", styleLabel = nil }

local function hudStop()
  if hud.watchdog then hud.watchdog:stop(); hud.watchdog = nil end
  if hud.timer then hud.timer:stop(); hud.timer = nil end
  if hud.wv then hud.wv:delete(false, 0.15); hud.wv = nil end
  hud.streamText = ""
end

local W = 480

local function hudStart(styleLabel)
  hudStop()
  hud.styleLabel = styleLabel
  local screen = hs.screen.mainScreen():frame()
  local h = 68
  local msg = ORB_MESSAGES[math.random(#ORB_MESSAGES)]
  if styleLabel then msg = styleLabel .. " · " .. msg end
  hud.wv = hs.webview.new({
    x = screen.x + (screen.w - W) / 2,
    y = screen.y + screen.h * 0.12,
    w = W, h = h,
  })
  hud.wv:windowStyle({ "borderless" })
  hud.wv:transparent(true)
  hud.wv:allowTextEntry(false)
  hud.wv:level(hs.canvas.windowLevels.overlay)
  hud.wv:html(hudHTML(msg))
  hud.wv:show(0.15)

  -- rotate the playful status line while we wait
  hud.timer = hs.timer.doEvery(4, function()
    if not hud.wv then return end
    local m = ORB_MESSAGES[math.random(#ORB_MESSAGES)]
    if hud.styleLabel then m = hud.styleLabel .. " · " .. m end
    hud.wv:evaluateJavaScript("setStatus(" .. jsStr(m) .. ")")
  end)
  hud.watchdog = hs.timer.doAfter(90, hudStop)
end

-- live tail of the streaming rewrite under the status line
local function hudStream(chunk)
  if not hud.wv then return end
  hud.streamText = hud.streamText .. chunk
  local tail = hud.streamText:gsub("%s+", " ")
  if #tail > 62 then
    local cut = tail:sub(-61)
    -- never start mid-UTF-8-character: drop leading continuation bytes
    cut = cut:gsub("^[\128-\191]+", "")
    tail = "…" .. cut
  end
  hud.wv:evaluateJavaScript("setStream(" .. jsStr(tail) .. ")")
end

-- satisfying "pop" when the rewrite lands
local function hudPop()
  if not hud.wv then return end
  if hud.timer then hud.timer:stop(); hud.timer = nil end
  local wv = hud.wv
  wv:evaluateJavaScript("pop()")
  hs.timer.doAfter(0.45, function()
    if hud.wv == wv then hudStop() end
  end)
end
------------------------------------------------------------------------------

local function restoreClipboard(oldClipboard)
  if oldClipboard then
    hs.pasteboard.setContents(oldClipboard)
  else
    hs.pasteboard.clearContents()
  end
end

local function getSelection()
  local old = hs.pasteboard.getContents()
  hs.pasteboard.clearContents()
  local count = hs.pasteboard.changeCount()
  hs.eventtap.keyStroke({ "cmd" }, "c")
  for _ = 1, 25 do
    if hs.pasteboard.changeCount() ~= count then break end
    hs.timer.usleep(10000)
  end
  local sel = hs.pasteboard.getContents()
  return sel, old
end

-- record the history outcome for the learning loop; andThen (optional) runs
-- after the mark is persisted so a follow-up rewrite sees it in its prompt
local function markLast(outcome, andThen)
  local node = findNode()
  if not node then
    if andThen then andThen() end
    return
  end
  local task = hs.task.new(node, function()
    if andThen then andThen() end
  end, { CLI, "--mark-last", outcome })
  if task then task:setEnvironment(taskEnv()) end
  if task and task:start() then return end
  if andThen then andThen() end
end

-- rewrite preview popover: a liquid-glass card ---------------------------------
local function previewHTML(result, title, flags, usedSources)
  local flagHTML = ""
  if flags and #flags > 0 then
    local chips = {}
    for _, f in ipairs(flags) do chips[#chips + 1] = '<span class="flag">⚑ ' .. htmlEscape(f) .. '</span>' end
    flagHTML = '<div class="flags">' .. table.concat(chips) .. '</div>'
  end
  local usedHTML = ""
  if usedSources and #usedSources > 0 then
    local sources = {}
    for _, source in ipairs(usedSources) do sources[#sources + 1] = htmlEscape(source) end
    usedHTML = '<div class="used">used: ' .. table.concat(sources, " · ") .. '</div>'
  end
  return [[<!DOCTYPE html><html><head><meta charset="utf-8"><style>
]] .. GLASS_CSS .. [[
.glass{display:flex;flex-direction:column;padding:16px 20px 12px}
.title{color:#b8ffd9;font-size:13px;font-weight:700;flex:none;
  text-shadow:0 0 10px rgba(80,230,150,.55);margin-bottom:8px}
.body{color:rgba(255,255,255,.96);font-size:14px;line-height:1.45;
  flex:1;min-height:0;overflow:hidden;white-space:pre-wrap;
  word-wrap:break-word;text-shadow:0 1px 4px rgba(30,10,80,.35)}
.flags{flex:none;display:flex;flex-wrap:wrap;gap:6px;margin-top:10px}
.flag{color:#ffe3a3;font-size:11px;padding:3px 10px;border-radius:999px;
  background:rgba(255,190,70,.16);border:1px solid rgba(255,200,90,.45)}
.used{color:rgba(255,255,255,.5);font-size:10px;flex:none;margin-top:8px}
.hints{flex:none;display:flex;gap:8px;margin-top:10px}
.chip{color:rgba(255,255,255,.85);font-size:11px;padding:3px 10px;
  border-radius:999px;background:rgba(255,255,255,.12);
  border:1px solid rgba(255,255,255,.22)}
</style></head><body><div class="scene">
<div class="blobs"><div class="blob b1"></div><div class="blob b2"></div><div class="blob b3"></div></div>
<div class="glass">
  <div class="title">✨ ]] .. htmlEscape(title) .. [[</div>
  <div class="body">]] .. htmlEscape(result) .. [[</div>]] .. flagHTML .. usedHTML .. [[

  <div class="hints">
    <span class="chip">⏎ paste</span><span class="chip">R regenerate</span>
    <span class="chip">1–4 restyle</span><span class="chip">esc keep original</span>
  </div>
</div></div></body></html>]]
end

local preview = { wv = nil, modal = nil, watchdog = nil, tap = nil }
local rewriteActive = false

-- reply mode: snapshot the frontmost window to a temp PNG (nil if the
-- snapshot fails, e.g. Screen Recording permission not granted yet)
local function captureFrontmostWindow()
  local win = hs.window.frontmostWindow()
  if not win then return nil end
  local ok, img = pcall(function() return win:snapshot() end)
  if not ok or not img then return nil end
  local size = img:size()
  if size and size.w > 1800 then
    img = img:setSize({ w = 1800, h = size.h * 1800 / size.w })
  end
  local dir = os.getenv("HOME") .. "/.revoice/tmp"
  hs.fs.mkdir(dir)
  local file = string.format("%s/reply-%d.png", dir, math.floor(hs.timer.secondsSinceEpoch() * 1000))
  if not img:saveToFile(file) then return nil end
  return file
end

local function previewClose()
  if preview.watchdog then preview.watchdog:stop(); preview.watchdog = nil end
  if preview.tap then preview.tap:stop(); preview.tap = nil end
  if preview.modal then preview.modal:exit(); preview.modal = nil end
  if preview.wv then preview.wv:delete(false, 0.15); preview.wv = nil end
end

local menubarRefresh -- forward decl (defined with the menu bar below)

local doRewrite -- forward decl

local function previewShow(result, ctx)
  previewClose()
  local screen = hs.screen.mainScreen():frame()
  local w = math.min(560, screen.w - 80)
  -- estimate the card height from the text (still measure with hs.canvas)
  local styled = hs.styledtext.new(result, {
    font = { name = ".AppleSystemUIFont", size = 14 },
    color = { white = 1, alpha = 0.95 },
  })
  local measure = hs.canvas.new({ x = 0, y = 0, w = w - 40, h = 10 })
  local textH = measure:minimumTextSize(styled).h
  measure:delete()
  local flags = ctx.flags or {}
  local usedSources = ctx.usedSources or {}
  local h = math.min(math.max(textH * 1.1 + 96, 150), screen.h * 0.6)
    + 36 * math.ceil(#flags / 2) + (#usedSources > 0 and 20 or 0)
  local mode = ctx.extra and (ctx.extra.mode or (ctx.extra.reply and "reply"))
  local title = mode == "reply" and "reply ready"
    or mode == "ask" and "answer ready"
    or mode == "prompt" and "prompt ready"
    or "rewrite ready"
  if ctx.style and ctx.style ~= "" then title = title .. " · " .. ctx.style end
  if ctx.via then title = title .. " · " .. ctx.via end
  if ctx.codexTimedOut then title = title .. " (Codex timed out)" end
  preview.wv = hs.webview.new({
    x = screen.x + (screen.w - w) / 2,
    y = screen.y + screen.h * 0.12,
    w = w, h = h,
  })
  preview.wv:windowStyle({ "borderless" })
  preview.wv:transparent(true)
  preview.wv:allowTextEntry(false)
  preview.wv:level(hs.canvas.windowLevels.overlay)
  preview.wv:html(previewHTML(result, title, flags, usedSources))
  preview.wv:show(0.15)

  preview.modal = hs.hotkey.modal.new()
  preview.modal:bind({}, "return", function()
    previewClose()
    if ctx.targetWindow and ctx.targetWindow ~= hs.window.frontmostWindow() then
      ctx.targetWindow:focus()
      hs.timer.usleep(300000)
    end
    if ctx.extra and ctx.extra.image then os.remove(ctx.extra.image) end
    hs.pasteboard.setContents(result)
    local pasteCount = hs.pasteboard.changeCount()
    hs.eventtap.keyStroke({ "cmd" }, "v")
    hs.timer.doAfter(2, function()
      if hs.pasteboard.changeCount() == pasteCount then
        restoreClipboard(ctx.oldClipboard)
      end
    end)
    markLast("accepted")
    if menubarRefresh then menubarRefresh() end
  end)
  preview.modal:bind({}, "escape", function()
    previewClose()
    restoreClipboard(ctx.oldClipboard)
    if ctx.extra and ctx.extra.image then os.remove(ctx.extra.image) end
    markLast("rejected")
    hs.alert.show("kept your original", 1)
  end)
  preview.modal:bind({}, "r", function()
    previewClose()
    markLast("rejected", function()
      doRewrite(ctx.sel, ctx.oldClipboard, ctx.instruction, ctx.style, ctx.targetWindow, ctx.extra)
    end)
  end)
  local STYLE_KEYS = { "founder", "casual", "professional", "concise" }
  for i, style in ipairs(STYLE_KEYS) do
    preview.modal:bind({}, tostring(i), function()
      previewClose()
      markLast("rejected", function()
        doRewrite(ctx.sel, ctx.oldClipboard, ctx.instruction, style, ctx.targetWindow, ctx.extra)
      end)
    end)
  end
  preview.modal:enter()

  -- the modal binds plain keys system-wide, so bail out the moment the user
  -- types anything else: close the preview and give them their keys back
  local HANDLED = {}
  for _, k in ipairs({ "return", "escape", "r", "1", "2", "3", "4" }) do
    HANDLED[hs.keycodes.map[k]] = true
  end
  preview.tap = hs.eventtap.new({ hs.eventtap.event.types.keyDown }, function(ev)
    local f = ev:getFlags()
    local hasMod = f.cmd or f.ctrl or f.alt or f.shift or f.fn
    if not HANDLED[ev:getKeyCode()] or hasMod then
      previewClose()
      restoreClipboard(ctx.oldClipboard)
    end
    return false
  end)
  preview.tap:start()

  -- never leave the popover (and its key bindings) up forever
  preview.watchdog = hs.timer.doAfter(45, function()
    previewClose()
    restoreClipboard(ctx.oldClipboard)
  end)
end

-- remove stale reply-mode screenshots (regenerate/restyle from the preview
-- re-run the CLI with the same file, so only sweep ones older than 2 minutes;
-- accept/reject delete their own file immediately)
local function cleanupReplyImages()
  local dir = os.getenv("HOME") .. "/.revoice/tmp"
  local ok, iter, dirObj = pcall(hs.fs.dir, dir)
  if not ok or not iter then return end
  local cutoff = hs.timer.secondsSinceEpoch() - 120
  for name in iter, dirObj do
    if name:match("^reply%-%d+%.png$") then
      local path = dir .. "/" .. name
      local attrs = hs.fs.attributes(path)
      if attrs and attrs.modification < cutoff then os.remove(path) end
    end
  end
end

-- extra (optional): { reply = true, image = "/path.png", context = "text being replied to" }
doRewrite = function(sel, oldClipboard, instruction, style, targetWindow, extra)
  local node = findNode()
  if not node then
    restoreClipboard(oldClipboard)
    hs.alert.show("revoice: node not found — brew install node", 4)
    return
  end

  targetWindow = targetWindow or hs.window.frontmostWindow()
  local mode = extra and (extra.mode or (extra.reply and "reply"))
  local hudLabel = style
  if mode then hudLabel = style and (style .. " " .. mode) or mode end
  hudStart(hudLabel)

  local args = { CLI, "--stream", "--log-history" }
  if instruction and instruction ~= "" then
    table.insert(args, "--instruction")
    table.insert(args, instruction)
  end
  if style and style ~= "" then
    table.insert(args, "--style")
    table.insert(args, style)
  end
  if mode == "reply" then
    table.insert(args, "--reply")
    if extra.image and hs.fs.attributes(extra.image) then
      table.insert(args, "--image")
      table.insert(args, extra.image)
    end
    if extra.context and extra.context ~= "" then
      table.insert(args, "--context")
      table.insert(args, extra.context)
    end
  elseif mode == "prompt" then
    table.insert(args, "--prompt")
  elseif mode == "ask" then
    table.insert(args, "--ask")
  end
  if extra and extra.app and extra.app ~= "" then
    table.insert(args, "--app")
    table.insert(args, extra.app)
  end
  if extra and extra.windowTitle and extra.windowTitle ~= "" then
    table.insert(args, "--window-title")
    table.insert(args, extra.windowTitle)
  end

  local collected, collectedErr = "", ""
  local task = hs.task.new(node, function(exitCode, stdOut, stdErr)
    rewriteActive = false
    -- guard against a final callback that re-delivers the full buffer
    if stdOut and stdOut ~= "" and stdOut ~= collected then
      collected = collected .. stdOut
    end
    collectedErr = collectedErr .. (stdErr or "")
    local result = collected:gsub("^%s+", ""):gsub("%s+$", "")
    if exitCode == 0 and result ~= "" then
      hudPop()
      local via = collectedErr:match("via:(%w+)")
      local flags = {}
      for f in collectedErr:gmatch("flag:([^\n]+)") do flags[#flags + 1] = f end
      local usedSources, seenSources = {}, {}
      for source in collectedErr:gmatch("context:([%w%-]+)") do
        if not seenSources[source] then
          seenSources[source] = true
          usedSources[#usedSources + 1] = source
        end
      end
      previewShow(result, {
        flags = flags,
        usedSources = usedSources,
        sel = sel,
        oldClipboard = oldClipboard,
        instruction = instruction,
        style = style,
        via = via,
        codexTimedOut = collectedErr:match("fallback:codex%-timeout[\r\n]") ~= nil,
        targetWindow = targetWindow,
        extra = extra,
      })
      if menubarRefresh then menubarRefresh() end
    else
      hudStop()
      restoreClipboard(oldClipboard)
      local err = collectedErr
      err = err:gsub("context:[%w%-]+[^\n]*\n", "")
      err = err:gsub("context:[%w%-]+[^\n]*$", "")
      err = err:gsub("^%s+", ""):gsub("%s+$", "")
      if not err or err == "" then err = "unknown error" end
      local failureLabel = mode == "reply" and "Reply" or mode == "ask" and "Ask" or mode == "prompt" and "Prompt" or "Rewrite"
      hs.alert.show(failureLabel .. " failed: " .. err, 4)
    end
    if mode == "reply" then
      cleanupReplyImages()
      hs.timer.doAfter(125, cleanupReplyImages)
    end
  end, function(_, stdOut, stdErr)
    if stdOut and stdOut ~= "" then
      collected = collected .. stdOut
      hudStream(stdOut)
    end
    if stdErr and stdErr ~= "" then collectedErr = collectedErr .. stdErr end
    return true
  end, args)
  if not task then
    hudStop()
    restoreClipboard(oldClipboard)
    hs.alert.show("revoice: failed to launch CLI", 4)
    return
  end
  task:setEnvironment(taskEnv())
  task:setInput(sel or "")
  rewriteActive = true
  if not task:start() then
    rewriteActive = false
    hudStop()
    restoreClipboard(oldClipboard)
    hs.alert.show("revoice: failed to launch CLI", 4)
    return
  end
  task:closeInput()
end

local function withSelection(fn)
  local sel, oldClipboard = getSelection()
  if not sel or sel == "" then
    hs.alert.show("revoice: no text selected")
    restoreClipboard(oldClipboard)
    return
  end
  fn(sel, oldClipboard)
end

local function currentWindowContext(targetWindow)
  local app = hs.application.frontmostApplication()
  local name, title = "", ""
  if app then pcall(function() name = app:name() or "" end) end
  if targetWindow then pcall(function() title = targetWindow:title() or "" end) end
  return name or "", title or ""
end

local function runSelectedMode(mode)
  local targetWindow = hs.window.frontmostWindow()
  local app, title = currentWindowContext(targetWindow)
  local sel, old = getSelection()
  if mode == "ask" and (not sel or sel == "") then
    local ok, question = hs.dialog.textPrompt(
      "Ask with context",
      "What would you like to know?",
      "", "Ask", "Cancel"
    )
    if ok ~= "Ask" then restoreClipboard(old); return end
    sel = question or ""
  elseif not sel or sel == "" then
    restoreClipboard(old)
    hs.alert.show("revoice: no text selected")
    return
  end
  doRewrite(sel, old, nil, nil, targetWindow, {
    mode = mode, app = app, windowTitle = title,
  })
end

-- ⌃⇧Z: default rewrite, tone auto-picked from the frontmost app
hs.hotkey.bind({ "ctrl", "shift" }, "z", function()
  local style = styleForFrontmostApp()
  withSelection(function(sel, old) doRewrite(sel, old, nil, style) end)
end)

-- ⌃⇧1–4: explicit style hotkeys
local STYLES = { "founder", "casual", "professional", "concise" }
for i, style in ipairs(STYLES) do
  hs.hotkey.bind({ "ctrl", "shift" }, tostring(i), function()
    withSelection(function(sel, old) doRewrite(sel, old, nil, style) end)
  end)
end

hs.hotkey.bind({ "ctrl", "shift" }, "e", function()
  withSelection(function(sel, old)
    local ok, instruction = hs.dialog.textPrompt(
      "Rewrite with instruction",
      "How should the selected text be rewritten?",
      "", "Rewrite", "Cancel"
    )
    if ok == "Rewrite" then
      doRewrite(sel, old, instruction, nil)
    else
      restoreClipboard(old)
    end
  end)
end)

hs.hotkey.bind({ "ctrl", "shift" }, "p", function()
  runSelectedMode("prompt")
end)

hs.hotkey.bind({ "ctrl", "shift" }, "a", function()
  runSelectedMode("ask")
end)

local function oneTapReply()
  if rewriteActive then return end
  local targetWindow = hs.window.frontmostWindow()
  local style = styleForFrontmostApp()
  local app, title = currentWindowContext(targetWindow)
  local image = captureFrontmostWindow()
  local sel, old = getSelection()
  if not image and (not sel or sel == "") then
    restoreClipboard(old)
    hs.alert.show("revoice: couldn't screenshot the window — allow Screen Recording for Hammerspoon, or select the message first", 5)
    return
  end
  if targetWindow then targetWindow:focus() end
  doRewrite(sel or "", old, nil, style, targetWindow, {
    mode = "reply", reply = true, image = image, app = app, windowTitle = title,
  })
end

-- ⌃⇧R: selected text is optional reply notes; the screen and selection supply context.
hs.hotkey.bind({ "ctrl", "shift" }, "r", function()
  oneTapReply()
end)

local floatingEnabled = true
if hs.settings and type(hs.settings.get) == "function" then
  local setting = hs.settings.get("revoice.floatingButton")
  if setting ~= nil then floatingEnabled = setting end
end
local floatingButton, floatingFrame

local function hideFloatingButton()
  if floatingButton then
    floatingButton:delete(0)
    floatingButton = nil
    floatingFrame = nil
  end
end

local function axValue(element, name)
  local ok, value = pcall(function() return element:attributeValue(name) end)
  return ok and value or nil
end

local function rectTable(frame)
  if not frame then return nil end
  if type(frame) == "table" then
    if frame.x and frame.y and frame.w and frame.h then return frame end
    if frame.origin and frame.size then
      return { x = frame.origin.x, y = frame.origin.y, w = frame.size.w, h = frame.size.h }
    end
  end
  local ok, rect = pcall(function() return frame:asTable() end)
  if ok and rect then return rectTable(rect) end
  local okX, x = pcall(function() return frame.x end)
  local okY, y = pcall(function() return frame.y end)
  local okW, w = pcall(function() return frame.w end)
  local okH, h = pcall(function() return frame.h end)
  if okX and okY and okW and okH and x and y and w and h then
    return { x = x, y = y, w = w, h = h }
  end
  return nil
end

local function appIsExcluded(app)
  if not app then return true end
  local name, bundle = "", ""
  pcall(function() name = app:name() or "" end)
  pcall(function() bundle = app:bundleID() or "" end)
  local value = (name .. " " .. bundle):lower()
  for _, excluded in ipairs({ "terminal", "iterm", "visual studio code", "com.microsoft.vscode", "cursor", "hammerspoon", "revoice" }) do
    if value:find(excluded, 1, true) then return true end
  end
  return false
end

local function focusedTextBox()
  if not hs.axuielement or type(hs.axuielement.systemWideElement) ~= "function" then return nil end
  local ok, system = pcall(hs.axuielement.systemWideElement)
  if not ok or not system then return nil end
  local focused = axValue(system, "AXFocusedUIElement")
  if not focused then return nil end
  local role = axValue(focused, "AXRole")
  local editable = axValue(focused, "AXEditableAncestor")
  local textRoles = {
    AXTextArea = true, AXTextField = true, AXComboBox = true, AXSearchField = true,
  }
  if not textRoles[role] and not editable then return nil end
  return focused
end

local function pointInFrame(point, frame)
  if not point or not frame then return false end
  return point.x >= frame.x and point.x <= frame.x + frame.w
    and point.y >= frame.y and point.y <= frame.y + frame.h
end

local function showFloatingButton(focused, clickPoint)
  hideFloatingButton()
  local screen = hs.screen.mainScreen():frame()
  local frame = rectTable(axValue(focused, "AXFrame"))
  if frame and frame.w <= screen.w * 0.8 and frame.h <= screen.h * 0.8 then
    floatingFrame = {
      x = frame.x + frame.w - 58,
      y = frame.y + frame.h - 58,
      w = 28,
      h = 28,
    }
  else
    local point = clickPoint or (hs.mouse and hs.mouse.absolutePosition and hs.mouse.absolutePosition())
      or { x = screen.x, y = screen.y }
    floatingFrame = { x = point.x + 12, y = point.y + 12, w = 28, h = 28 }
  end
  floatingFrame.x = math.max(screen.x, math.min(floatingFrame.x, screen.x + screen.w - 28))
  floatingFrame.y = math.max(screen.y, math.min(floatingFrame.y, screen.y + screen.h - 28))
  floatingButton = hs.canvas.new(floatingFrame)
  floatingButton:appendElements({
    {
      type = "circle", action = "strokeAndFill",
      frame = { x = 0, y = 0, w = 28, h = 28 },
      fillColor = { red = 0.16, green = 0.13, blue = 0.28, alpha = 0.9 },
      strokeColor = { white = 1, alpha = 0.8 }, strokeWidth = 1,
    },
    {
      type = "text", text = "✍️", textSize = 15, textAlignment = "center",
      textColor = { white = 1 }, frame = { x = 0, y = 1, w = 28, h = 26 },
    },
  })
  if floatingButton.clickActivating then floatingButton:clickActivating(false) end
  if floatingButton.level then
    floatingButton:level((hs.canvas.windowLevels and hs.canvas.windowLevels.floating) or hs.canvas.windowLevels.overlay)
  end
  if floatingButton.mouseCallback then
    floatingButton:mouseCallback(function(_, message)
      if message == "mouseUp" or message == "mouseUpOutside" then
        hideFloatingButton()
        oneTapReply()
      end
    end)
  end
  floatingButton:show()
end

local mouseUpType = hs.eventtap and hs.eventtap.event and hs.eventtap.event.types
  and hs.eventtap.event.types.leftMouseUp
local keyDownType = hs.eventtap and hs.eventtap.event and hs.eventtap.event.types
  and hs.eventtap.event.types.keyDown
if hs.eventtap and type(hs.eventtap.new) == "function" and mouseUpType and keyDownType then
  local floatingTap = hs.eventtap.new({ mouseUpType, keyDownType }, function(event)
    local eventType = event:getType()
    if eventType == keyDownType then
      local escape = hs.keycodes and hs.keycodes.map and (hs.keycodes.map.escape or hs.keycodes.map.esc)
      if escape and event:getKeyCode() == escape then hideFloatingButton() end
      return false
    end
    local clickPoint = hs.mouse and hs.mouse.absolutePosition and hs.mouse.absolutePosition()
    if floatingFrame and pointInFrame(clickPoint, floatingFrame) then return false end
    if not floatingEnabled or appIsExcluded(hs.application.frontmostApplication()) then
      hideFloatingButton()
      return false
    end
    hs.timer.doAfter(0.15, function()
      local focused = focusedTextBox()
      local frame = focused and rectTable(axValue(focused, "AXFrame"))
      if focused and (not frame or pointInFrame(clickPoint, frame)) then
        showFloatingButton(focused, clickPoint)
      else
        hideFloatingButton()
      end
    end)
    return false
  end)
  floatingTap:start()
end

if hs.application and hs.application.watcher and type(hs.application.watcher.new) == "function" then
  local watcher = hs.application.watcher.new(function()
    hideFloatingButton()
  end)
  watcher:start()
end

local function setFloatingEnabled(enabled)
  floatingEnabled = enabled
  if hs.settings and type(hs.settings.set) == "function" then
    hs.settings.set("revoice.floatingButton", enabled)
  end
  if not enabled then hideFloatingButton() end
  if menubarRefresh then menubarRefresh() end
end

-- menu bar: recent rewrites, styles, voice sync -------------------------------
local menubar = hs.menubar.new()

local function readRecentHistory()
  local path = os.getenv("HOME") .. "/.revoice/history.jsonl"
  local f = io.open(path, "r")
  if not f then return {} end
  local lines = {}
  for line in f:lines() do
    if line ~= "" then table.insert(lines, line) end
  end
  f:close()
  local entries = {}
  for i = #lines, math.max(#lines - 7, 1), -1 do
    local ok, e = pcall(hs.json.decode, lines[i])
    if ok and e and e.rewrite then table.insert(entries, e) end
  end
  return entries
end

-- backend picker: edits REWRITE_BACKEND in ~/.revoice/env (the CLI reads it on every run) ----
local ENV_FILE = os.getenv("HOME") .. "/.revoice/env"
local BACKEND_OPTIONS = {
  { id = "",       label = "Auto (claude → codex → openai → kimi → ollama)" },
  { id = "claude", label = "Claude (Claude Code CLI)" },
  { id = "codex",  label = "Codex / GPT-6 Astra (ChatGPT subscription)" },
  { id = "openai", label = "OpenAI API (paid per token, fast)" },
  { id = "kimi",   label = "Kimi" },
  { id = "ollama", label = "Ollama (local)" },
}

local function readEnvLines()
  local f = io.open(ENV_FILE, "r")
  if not f then return {} end
  local lines = {}
  for line in f:lines() do lines[#lines + 1] = line end
  f:close()
  return lines
end

local function backendAssignment(line)
  return line:match("^%s*REWRITE_BACKEND%s*=%s*(.*)$") or line:match("^%s*export%s+REWRITE_BACKEND%s*=%s*(.*)$")
end

-- same rules as the CLI: last assignment wins, quotes and trailing comments stripped
local function currentBackend()
  local cur = ""
  for _, line in ipairs(readEnvLines()) do
    local v = backendAssignment(line)
    if v then
      local quoted = v:match('^"(.-)"') or v:match("^'(.-)'")
      if quoted then v = quoted else v = (v:gsub("%s+#.*$", "")) end
      cur = (v:gsub("^%s+", ""):gsub("%s+$", ""))
    end
  end
  return cur
end

local function setBackend(id)
  local kept = {}
  for _, line in ipairs(readEnvLines()) do
    if not backendAssignment(line) then kept[#kept + 1] = line end
  end
  while #kept > 0 and kept[#kept] == "" do kept[#kept] = nil end
  if id ~= "" then kept[#kept + 1] = "REWRITE_BACKEND=" .. id end
  hs.fs.mkdir(os.getenv("HOME") .. "/.revoice")
  -- the file also holds API keys: write a sibling temp file and rename it over, so a
  -- failed write can never leave the real file truncated
  local isNew = io.open(ENV_FILE, "r") == nil
  local tmp = ENV_FILE .. ".tmp"
  local f = io.open(tmp, "w")
  local ok = f ~= nil
  if ok then ok = f:write(#kept > 0 and (table.concat(kept, "\n") .. "\n") or "") ~= nil end
  if f then ok = f:close() and ok end
  if ok then ok = os.rename(tmp, ENV_FILE) end
  if not ok then
    os.remove(tmp)
    hs.alert.show("revoice: couldn't update " .. ENV_FILE .. " — settings left unchanged", 4)
    return
  end
  if isNew then hs.execute("chmod 600 " .. ENV_FILE) end
  hs.alert.show("backend: " .. (id == "" and "auto" or id), 1.5)
  if menubarRefresh then menubarRefresh() end
end

local function runDoctor()
  local node = findNode()
  if not node then hs.alert.show("revoice: node not found — brew install node", 4); return end
  local task = hs.task.new(node, function(exitCode, stdOut, stdErr)
    local report = (stdOut or "") .. (stdErr or "")
    if report == "" then report = "doctor exited " .. tostring(exitCode) .. " with no output" end
    hs.dialog.blockAlert("revoice doctor", report, "OK")
  end, { CLI, "--doctor" })
  task:setEnvironment(taskEnv())
  task:start()
end

local function runContextAction(args, label)
  local node = findNode()
  if not node then hs.alert.show("revoice: node not found — brew install node", 4); return end
  local task = hs.task.new(node, function(exitCode, stdOut, stdErr)
    local result = (stdOut or ""):gsub("%s+$", "")
    if result == "" then result = (stdErr or ""):gsub("%s+$", "") end
    if result == "" then result = label .. (exitCode == 0 and " complete" or " failed") end
    hs.alert.show(result, 4)
  end, args)
  if not task then hs.alert.show("revoice: failed to launch CLI", 4); return end
  task:setEnvironment(taskEnv())
  task:setInput("")
  if task:start() then task:closeInput()
  else hs.alert.show("revoice: failed to launch CLI", 4) end
end

local function rememberNote()
  local ok, note = hs.dialog.textPrompt(
    "Remember for future replies",
    "What should Revoice remember?",
    "", "Remember", "Cancel"
  )
  if ok == "Remember" and note and note ~= "" then
    runContextAction({ CLI, "--remember", note }, "remember")
  end
end

local function syncZoeyContext()
  runContextAction({ CLI, "--sync-context" }, "sync")
end

local function buildMenu()
  local items = {}
  local recents = readRecentHistory()
  if #recents == 0 then
    table.insert(items, { title = "No rewrites yet — select text and hit ⌃⇧Z", disabled = true })
  else
    table.insert(items, { title = "Recent rewrites (click to copy)", disabled = true })
    for _, e in ipairs(recents) do
      local label = e.rewrite:gsub("%s+", " ")
      if #label > 60 then label = label:sub(1, 57) .. "…" end
      local mark = e.outcome == "accepted" and "✓ " or (e.outcome == "rejected" and "✗ " or "· ")
      table.insert(items, {
        title = mark .. label,
        fn = function()
          hs.pasteboard.setContents(e.rewrite)
          hs.alert.show("copied ✓", 1)
        end,
      })
    end
  end
  table.insert(items, { title = "-" })
  local cur = currentBackend()
  local picker = {}
  for _, o in ipairs(BACKEND_OPTIONS) do
    table.insert(picker, { title = o.label, checked = (cur == o.id), fn = function() setBackend(o.id) end })
  end
  table.insert(items, { title = "Backend: " .. (cur == "" and "auto" or cur), menu = picker })
  table.insert(items, { title = "Run doctor", fn = runDoctor })
  table.insert(items, { title = "-" })
  table.insert(items, {
    title = "Floating button",
    checked = floatingEnabled,
    fn = function() setFloatingEnabled(not floatingEnabled) end,
  })
  table.insert(items, { title = "Remember…", fn = rememberNote })
  table.insert(items, { title = "Sync Zoey context", fn = syncZoeyContext })
  table.insert(items, { title = "-" })
  table.insert(items, {
    title = "Edit voice samples",
    fn = function() hs.execute("touch ~/.revoice/voice-samples.txt && open -e ~/.revoice/voice-samples.txt", true) end,
  })
  table.insert(items, {
    title = "Edit rewrite prompt",
    fn = function() hs.execute("open -e ~/.revoice/prompt.txt", true) end,
  })
  table.insert(items, {
    title = "Hotkeys: ⌃⇧Z rewrite · ⌃⇧E instruct · ⌃⇧1–4 styles",
    disabled = true,
  })
  return items
end

menubarRefresh = function()
  if menubar then menubar:setMenu(buildMenu) end
end

if menubar then
  menubar:setTitle("✍️")
  menubar:setTooltip("revoice")
  menubar:setMenu(buildMenu)
end
