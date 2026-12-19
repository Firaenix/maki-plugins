-- Pure helpers for plugin/titler.lua: title detection, reply parsing, pane
-- labels and the naming prompt. No maki calls, so tests/titler_spec.lua runs
-- them under plain luau.

local M = {}

M.DEFAULT_TITLE = "New session"
M.MAX_WORDS = 4
M.MAX_PANE_LABEL = 40
M.MAX_MESSAGE_BYTES = 1500

M.SYSTEM = table.concat({
  "You name work in a terminal. Reply with exactly two lines and nothing else:",
  "session: <2-4 lowercase words naming the task of this chat>",
  "tab: <2-4 lowercase words naming the shared topic of every pane in this terminal tab>",
}, "\n")

-- Collapse whitespace and control characters the way maki's normalize_title does.
local function normalize(text)
  return ((text or ""):gsub("[%s%c]+", " ")):match("^ ?(.-) ?$")
end

-- True while {title} is still maki's own for a session whose first user message
-- is {first}: the default, or that message cut short with an ellipsis. A
-- /rename'd or already-named session fails this, so it keeps its name.
function M.is_auto_title(title, first)
  if title == nil or title == "" or title == M.DEFAULT_TITLE then
    return true
  end
  if not first then
    return false
  end
  local norm = normalize(first)
  local stem = title:gsub("…$", "")
  if stem == title then
    return title == norm
  end
  return norm:sub(1, #stem) == stem
end

-- 2-4 lowercase words joined by hyphens, or nil when {text} has no words.
function M.slug(text)
  local words = {}
  for w in (text or ""):lower():gmatch("%w+") do
    words[#words + 1] = w
    if #words == M.MAX_WORDS then
      break
    end
  end
  return #words > 0 and table.concat(words, "-") or nil
end

-- Reads the model's `session:` and `tab:` lines. A reply with neither key
-- names the session with its first non-empty line.
function M.parse_reply(reply)
  local out = {}
  for line in (reply or ""):gmatch("[^\n]+") do
    local key, value = line:match("^%s*%**(%a+)%**%s*:%s*(.-)%s*$")
    key = key and key:lower()
    if key == "session" or key == "tab" then
      out[key] = M.slug(value)
    end
  end
  if not out.session and not out.tab then
    out.session = M.slug((reply or ""):match("[^\n]*%S[^\n]*"))
  end
  return out
end

-- Text of a message's text blocks, or nil.
local function text_of(msg)
  local parts = {}
  for _, block in ipairs(msg.content or {}) do
    if block.type == "text" and block.text then
      parts[#parts + 1] = block.text
    end
  end
  return #parts > 0 and table.concat(parts, "\n") or nil
end

-- First and latest user-typed messages of a transcript (maki.session.messages
-- shape), skipping observations and hidden nudges.
function M.user_texts(messages)
  local first, latest
  for _, msg in ipairs(messages or {}) do
    if
      msg.role == "user"
      and (msg.kind == nil or msg.kind == "turn")
      and msg.display_text ~= ""
    then
      local text = text_of(msg)
      if text and text:match("%S") then
        first = first or text
        latest = text
      end
    end
  end
  return first, latest
end

local function clip(text, max)
  text = normalize(text)
  if #text <= max then
    return text
  end
  local cut = text:sub(1, max - 3)
  -- Back off to a UTF-8 boundary so the label never ends mid-character.
  while #cut > 0 and cut:byte(#cut) >= 0x80 and cut:byte(#cut) < 0xC0 do
    cut = cut:sub(1, -2)
  end
  if #cut > 0 and cut:byte(#cut) >= 0xC0 then
    cut = cut:sub(1, -2)
  end
  return cut .. "…"
end

-- A shell prompt title (zsh/bash default `user@host:path`) means the pane is
-- idle; anything else is the command a shell's preexec put there.
local function idle_dir(title)
  return title and title:match("^[^%s@]+@[^%s:]+:%s*(.+)$")
end

local SHELLS =
  { zsh = true, bash = true, fish = true, sh = true, dash = true, nu = true, login = true }

-- `sleep` from `/bin/sleep`, `zsh` from a login shell's `-zsh`.
function M.program_name(process)
  if not process or process == "" then
    return nil
  end
  return ((process:match("([^/]+)$") or process):gsub("^%-", ""))
end

-- Label for one pane, from what Rex reports about it: an agent's program
-- status first, else the running command (the shell's title, then the
-- foreground program), else the idle shell's directory.
-- {pane} = { status = {app, title}?, title = string?, process = string?, cwd = string? }
function M.pane_label(pane)
  local st = pane.status
  if st and st.app then
    local topic = st.title and st.title ~= "" and st.title or nil
    return clip(topic and (st.app .. " · " .. topic) or st.app, M.MAX_PANE_LABEL)
  end
  local title = pane.title or ""
  local dir = idle_dir(title)
  if dir then
    return clip(dir, M.MAX_PANE_LABEL)
  end
  if title:match("%S") then
    return clip(title, M.MAX_PANE_LABEL)
  end
  local prog = M.program_name(pane.process)
  if prog and not SHELLS[prog] then
    return clip(prog, M.MAX_PANE_LABEL)
  end
  if pane.cwd then
    return clip(pane.cwd:match("([^/]+)/?$") or pane.cwd, M.MAX_PANE_LABEL)
  end
  return pane.process
end

-- One line per pane for the naming prompt.
local function describe_pane(pane)
  local bits = {}
  if pane.self then
    bits[#bits + 1] = "this chat"
  end
  local st = pane.status
  if st and st.app then
    bits[#bits + 1] = st.app .. (st.title and (": " .. st.title) or "")
    if st.msg then
      bits[#bits + 1] = st.msg
    end
  elseif pane.title and pane.title ~= "" then
    bits[#bits + 1] = pane.title
  elseif pane.process then
    bits[#bits + 1] = pane.process
  end
  if pane.cwd then
    bits[#bits + 1] = "in " .. pane.cwd
  end
  return "- " .. table.concat(bits, "; ")
end

function M.build_prompt(first, latest, panes, tab_label)
  local out = {
    "First message of this chat:",
    clip(first or "", M.MAX_MESSAGE_BYTES),
  }
  if latest and latest ~= first then
    out[#out + 1] = ""
    out[#out + 1] = "Latest message:"
    out[#out + 1] = clip(latest, M.MAX_MESSAGE_BYTES)
  end
  if panes and #panes > 0 then
    out[#out + 1] = ""
    out[#out + 1] = "Panes in this terminal tab"
      .. (tab_label and tab_label ~= "" and (' (now labelled "' .. tab_label .. '")') or "")
      .. ":"
    for _, pane in ipairs(panes) do
      out[#out + 1] = describe_pane(pane)
    end
  end
  return table.concat(out, "\n")
end

-- Labels Rex gives on its own, which the plugin may replace without asking:
-- `shell` for a pane, `Window <id suffix>` for a tab, and any label this
-- plugin set before.
function M.is_default_pane_label(label, ours)
  return label == nil or label == "" or label == "shell" or label == ours
end

function M.is_default_tab_label(label, ours)
  return label == nil or label == "" or label:match("^Window %x+$") ~= nil or label == ours
end

return M
