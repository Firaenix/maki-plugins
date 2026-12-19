-- titler — topic titles for sessions, Rex tabs and panes.
--
-- Maki titles a session with its first message cut to 60 chars. Once per
-- session, while that title is still maki's own, this asks the weak tier for a
-- 2-4 word topic (`rex-pane-naming`). Inside Rex it also reads the tab this maki
-- runs in and every pane open there (agent program status, running command,
-- directory), feeds that to the same call as context, and labels the tab with
-- the shared topic and each pane with what it runs. Maki reports the session
-- title as OSC 7501 program status, so other agents in the tab see it too.
--
-- `/title` regenerates everything now, `/title <name>` sets it; the `set_titles`
-- tool lets the agent do either. Panes and tabs someone labelled by hand keep
-- their label, except this maki's own pane and tab when forced.

local Core = require("titler_core")

local REX_TIMEOUT_MS = 3000

local titled = {}
-- Forced runs per session, so an automatic run still waiting on its model
-- drops its answer when /title or set_titles renamed meanwhile.
local forced = {}
-- Labels this plugin set, so it may replace them again: block/window id -> label.
local ours = { panes = {}, tabs = {} }

local function rex(args)
  local argv = { "rex", "--timeout", "2s" }
  for _, a in ipairs(args) do
    argv[#argv + 1] = a
  end
  local job, err = maki.fn.jobstart(argv)
  if not job then
    return nil, err
  end
  local res, werr = maki.fn.jobwait(job, REX_TIMEOUT_MS)
  if not res then
    maki.fn.jobstop(job)
    return nil, werr
  end
  if res.exit_code ~= 0 then
    return nil, res.stderr
  end
  return res.stdout
end

local function rex_json(args)
  local out = rex(args)
  return out and maki.json.decode(out, { luanil = { object = true, array = true } })
end

local function rex_block()
  local block = maki.uv.os_getenv("REX_BLOCK") or ""
  if block == "" or not maki.fn.executable("rex") then
    return nil
  end
  return block
end

local function root_status(records)
  for _, rec in ipairs(records or {}) do
    if rec.id == nil and (rec.app or rec.effective_app) then
      return { app = rec.app or rec.effective_app, title = rec.title, msg = rec.msg }
    end
  end
  return nil
end

-- The tab {block} sits in and what each terminal pane in it is doing. Every
-- call names the session through {block}: the env's REX_BLOCK may be stale.
local function tab_snapshot(block)
  local info = rex_json({ "block", "inspect", "-s", block, block, "--json" })
  local wid = info and info.block and info.block.window_id
  local wins = wid and rex_json({ "window", "ls", "-s", block, "--json" })
  local win
  for _, w in ipairs(wins and wins.windows or {}) do
    if w.window_id == wid then
      win = w
    end
  end
  if not win then
    maki.log.warn("titler: no Rex tab for " .. block)
    return nil
  end
  -- `window ls` leaves a tab's blocks out until a client has laid it out.
  local listed = rex_json({ "block", "ls", "-s", block, "-w", wid, "--short=false", "--json" })
  local panes = {}
  for _, b in ipairs(listed and listed.blocks or {}) do
    if b.window_id == wid and (b.flavor or ""):find("terminal", 1, true) then
      local id = b.block_id
      local function call(method)
        return rex_json({ "block", "call", "-s", block, "-b", id, method, "{}" })
      end
      local t, ps, pr = call("title"), call("program_status"), call("process")
      local fg = pr and pr.foreground or {}
      panes[#panes + 1] = {
        id = id,
        label = b.label,
        self = id == block,
        title = t and t.title,
        status = root_status(ps and ps.records),
        process = fg.script or fg.argv0 or fg.name,
        cwd = fg.cwd,
      }
    end
  end
  return { window_id = wid, label = win.label, panes = panes, block = block }
end

local function ask(sid, prompt)
  local cur = maki.model.get()
  local weak = maki.model.tier("weak", cur and cur.provider)
  local sess, err = maki.agent.session({
    session = sid,
    name = "titler",
    thinking = "off",
    model_spec = weak and weak.spec,
    system = Core.SYSTEM,
  })
  if not sess then
    return nil, err
  end
  local r, perr = sess:prompt(maki.text.to_utf8(prompt))
  sess:close()
  if perr then
    return nil, perr
  end
  return Core.parse_reply(r.text)
end

local function label_rex(snap, tab, self_label, force)
  local done = {}
  for _, pane in ipairs(snap.panes) do
    local label = pane.self and self_label or Core.pane_label(pane)
    local may = (force and pane.self) or Core.is_default_pane_label(pane.label, ours.panes[pane.id])
    if label and label ~= pane.label and may then
      local _, err = rex({ "block", "rename", "-s", snap.block, pane.id, label })
      if err then
        maki.log.warn("titler: pane rename: " .. tostring(err))
      else
        ours.panes[pane.id] = label
        done[#done + 1] = "pane " .. label
      end
    end
  end
  local may_tab = force or Core.is_default_tab_label(snap.label, ours.tabs[snap.window_id])
  if tab and tab ~= snap.label and may_tab then
    local _, err = rex({ "window", "rename", "-s", snap.block, snap.window_id, tab })
    if err then
      maki.log.warn("titler: tab rename: " .. tostring(err))
    else
      ours.tabs[snap.window_id] = tab
      done[#done + 1] = "tab " .. tab
    end
  end
  return done
end

-- Names session {sid} and, inside Rex, its tab and panes. {opts}: session, tab,
-- pane (exact labels; the rest are generated), force (replace this maki's own
-- pane and tab labels even when set by hand), fallback (first-message text when
-- the transcript has none yet), auto (an automatic run, which a forced one
-- started meanwhile supersedes). Returns a list of what changed, or nil, err.
local function run(sid, opts)
  titled[sid] = true
  if opts.force then
    forced[sid] = (forced[sid] or 0) + 1
  end
  local gen = forced[sid]
  local block = rex_block()
  local snap = block and tab_snapshot(block)
  local session, tab = opts.session, opts.tab
  if not session or (snap and not tab) then
    local first, latest = Core.user_texts(maki.session.messages({ session = sid }))
    first = first or opts.fallback
    if not first then
      return nil, "nothing to name yet"
    end
    local prompt = Core.build_prompt(first, latest, snap and snap.panes, snap and snap.label)
    local named, err = ask(sid, prompt)
    if not named then
      return nil, err
    end
    session, tab = session or named.session, tab or named.tab
  end
  if opts.auto and forced[sid] ~= gen then
    return nil, "superseded by a forced rename"
  end
  tab = tab or session
  local done = {}
  if session then
    local _, err = maki.session.set_title({ id = sid, title = session })
    if err then
      return nil, err
    end
    done[#done + 1] = "session " .. session
  end
  if snap then
    local self_label = opts.pane or Core.pane_label({ status = { app = "maki", title = session } })
    for _, d in ipairs(label_rex(snap, tab, self_label, opts.force)) do
      done[#done + 1] = d
    end
  end
  maki.log.info("titler: " .. sid .. ": " .. table.concat(done, ", "))
  return done
end

local function live_title(sid)
  for _, s in ipairs(maki.session.live() or {}) do
    if s.id == sid then
      return s.title or ""
    end
  end
  return nil
end

maki.api.create_autocmd("TurnStart", {
  callback = function(ev)
    local sid, text = ev.data.session_id, ev.data.text
    if not sid or titled[sid] then
      return
    end
    titled[sid] = true
    -- Session and model roundtrips never return inside an autocmd dispatch.
    maki.async.spawn(function()
      local title = live_title(sid)
      local first = Core.user_texts(maki.session.messages({ session = sid }))
      first = first or text
      if not title or not first or not Core.is_auto_title(title, first) then
        return
      end
      local _, err = run(sid, { fallback = first, auto = true })
      if err then
        maki.log.warn("titler: " .. tostring(err))
      end
    end)
  end,
})

maki.api.register_command({
  name = "/title",
  description = "Rename this session, its Rex tab and panes: generate from the chat, or /title <name>",
  nargs = "*",
  handler = function(opts)
    local name = (opts.args or ""):match("^%s*(.-)%s*$")
    local sid = maki.session.current()
    maki.async.spawn(function()
      local exact = name ~= "" and name or nil
      local done, err = run(sid, { force = true, session = exact, tab = exact })
      if not done then
        maki.notify("titler: " .. tostring(err), "warn")
      else
        maki.ui.flash(table.concat(done, " · "))
      end
    end)
  end,
})

maki.api.register_tool({
  name = "set_titles",
  permission = "run",
  audiences = { "main" },
  description = "Rename this chat session and its Rex terminal tab and pane. They are named "
    .. "automatically on the first turn: call this only when the user asks or the topic has changed "
    .. "substantially. Omitted fields are generated from the chat and the tab's panes; pass one to set "
    .. "it exactly. Other panes in the tab still carrying Rex's default label get what they run.",
  schema = {
    type = "object",
    properties = {
      session = { type = "string", description = "Session title, 2-4 lowercase hyphenated words" },
      tab = { type = "string", description = "Tab label: the topic shared by the tab's panes" },
      pane = { type = "string", description = "This pane's label: what this agent is doing now" },
    },
  },
  handler = function(input, ctx)
    local done, err = run(ctx:session_id(), {
      force = true,
      session = input.session,
      tab = input.tab,
      pane = input.pane,
    })
    if not done then
      return { llm_output = "error: " .. tostring(err), is_error = true }
    end
    return { llm_output = #done > 0 and table.concat(done, "\n") or "nothing changed" }
  end,
})
