-- titler — topic titles for new sessions.
--
-- Maki titles a session with its first message cut to 60 chars. On a session's
-- first turn this asks the weak tier for a 2-4 word topic and renames the session
-- to it, kebab-cased (`rex-pane-naming`). Maki already reports the title to the
-- terminal as OSC 7501 program status, so Rex and similar terminals pick it up
-- with no terminal call here, and it costs no system-prompt lines.

local DEFAULT_TITLE = "New session"
local MAX_INPUT_BYTES = 2000
local MAX_WORDS = 4
local SYSTEM = "Name the task in the user's message. "
  .. "Reply with only 2-4 lowercase words, no punctuation."

local titled = {}

-- True while the title is still maki's own: the default, or the first message
-- whitespace-normalised and cut short with an ellipsis (maki-storage title_from).
-- A resumed or /rename'd session fails this, so it keeps its name.
local function is_auto_title(title, text)
  if title == "" or title == DEFAULT_TITLE then
    return true
  end
  local norm = (text:gsub("[%s%c]+", " ")):match("^ ?(.-) ?$")
  local stem = title:gsub("…$", "")
  if stem == title then
    return title == norm
  end
  return norm:sub(1, #stem) == stem
end

local function topic_of(reply)
  local words = {}
  for w in (reply:match("[^\n]*%S[^\n]*") or ""):lower():gmatch("%w+") do
    words[#words + 1] = w
    if #words == MAX_WORDS then
      break
    end
  end
  return #words > 0 and table.concat(words, "-") or nil
end

local function live_title(sid)
  for _, s in ipairs(maki.session.live() or {}) do
    if s.id == sid then
      return s.title or ""
    end
  end
end

local function name_session(sid, text)
  local title = live_title(sid)
  if not title or not is_auto_title(title, text) then
    return
  end
  local cur = maki.model.get()
  local weak = maki.model.tier("weak", cur and cur.provider)
  local sess, err = maki.agent.session({
    session = sid,
    name = "titler",
    thinking = "off",
    model_spec = weak and weak.spec,
    system = SYSTEM,
  })
  if not sess then
    maki.log.warn("titler: " .. tostring(err))
    return
  end
  local r, perr = sess:prompt(maki.text.to_utf8(text:sub(1, MAX_INPUT_BYTES)))
  sess:close()
  local topic = not perr and r and topic_of(r.text)
  if not topic then
    maki.log.warn("titler: no topic: " .. tostring(perr))
    return
  end
  local _, serr = maki.session.set_title({ id = sid, title = topic })
  if serr then
    maki.log.warn("titler: " .. serr)
    return
  end
  maki.log.info("titler: " .. sid .. " -> " .. topic)
end

maki.api.create_autocmd("TurnStart", {
  callback = function(ev)
    local sid, text = ev.data.session_id, ev.data.text
    if not sid or titled[sid] or not text or not text:match("%S") then
      return
    end
    titled[sid] = true
    -- Session and model roundtrips never return inside an autocmd dispatch.
    maki.async.spawn(function()
      name_session(sid, text)
    end)
  end,
})
