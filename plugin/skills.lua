local Core = require("skills_core")
local TICK_MS = 200
local aliases = {}
local usageText = "/skills [list | stats | info <id> | refresh | run <id> [args]]"

local function usage(s)
  local name = (s.short or s.name):lower()
  local bound = aliases[name]
  if bound and bound.name == s.name and bound.path == s.path then
    return "/" .. name
  end
  return "/skills run " .. s.name
end

local function shorten(path)
  local home = maki.uv.os_homedir()
  if home and path:sub(1, #home) == home then
    return "~" .. path:sub(#home + 1)
  end
  return path
end

local function one_line(s)
  return (s or ""):gsub("%s+", " "):gsub("^%s+", ""):gsub("%s+$", "")
end

local function build_lines(skills)
  local sorted = {}
  for _, s in pairs(skills) do
    sorted[#sorted + 1] = s
  end
  table.sort(sorted, function(a, b)
    return a.name < b.name
  end)

  local lines = {}
  if #sorted == 0 then
    lines[1] = { { "No skills discovered.", "muted" } }
    lines[2] = { { "", "muted" } }
    lines[3] = { { "Drop a SKILL.md under any of:", "muted" } }
    for _, rel in ipairs({ ".agents/skills", ".claude/skills" }) do
      lines[#lines + 1] = { { "  ~/" .. rel .. "/<name>/SKILL.md", "muted" } }
    end
    return lines, 60, math.max(6, #lines + 2)
  end

  -- Two-column layout: name (bold) then description (dim), with the
  -- source path on a following dim line for skills that have descriptions.
  local name_w = 0
  for _, s in ipairs(sorted) do
    local w = maki.ui.display_width(s.name)
    if w > name_w then
      name_w = w
    end
  end
  name_w = math.min(name_w, 32)

  local desc_w_max = 0
  for _, s in ipairs(sorted) do
    local desc = one_line(s.description)
    local w = maki.ui.display_width(desc)
    if w > desc_w_max then
      desc_w_max = w
    end
  end

  local tsize = maki.ui.terminal_size()
  local avail = math.max(40, tsize.cols - 6) - name_w - 3
  local desc_w = math.min(desc_w_max, math.max(20, avail))

  local function pad(s, w)
    local dw = maki.ui.display_width(s)
    if dw >= w then
      return s
    end
    return s .. string.rep(" ", w - dw)
  end

  for _, s in ipairs(sorted) do
    local desc = one_line(s.description)
    if maki.ui.display_width(desc) > desc_w then
      desc = maki.ui.truncate_text(desc, desc_w - 1).head .. "…"
    end
    lines[#lines + 1] = {
      { pad(s.name, name_w), "identifier" },
      { "  ", "muted" },
      { desc, "muted" },
    }
    lines[#lines + 1] = {
      { string.rep(" ", name_w + 2), "muted" },
      { usage(s) .. "  " .. shorten(s.path), "path" },
    }
  end

  local width = math.min(tsize.cols - 4, name_w + 3 + desc_w + 2)
  local height = math.min(tsize.rows - 4, #lines + 2)
  return lines, math.min(tsize.cols - 4, math.max(90, width)), math.max(6, height)
end

local function panel(title, lines, width, height)
  local buf = maki.ui.buf()
  buf:set_lines(lines)
  local win = maki.ui.open_win(buf, {
    title = title,
    border = "rounded",
    width = width,
    height = height,
    footer = { { "q", "close" } },
  })

  while true do
    local ev = win:recv(TICK_MS)
    if not ev or ev.type == "close" then
      break
    end
    if ev.type == "key" and (ev.key == "q" or ev.key == "<Esc>") then
      break
    end
  end
  win:close()
end

local function refresh()
  local job, err = maki.fn.jobstart({ "skills-sync", "sync" })
  if not job then
    return nil, err
  end
  local res, failure = maki.fn.jobwait(job, 60000)
  if not res or res.exit_code ~= 0 then
    return nil, failure or "Sync failed; check skills-sync status."
  end
  return true
end

local function command(opts, bound)
  local op, id, args = opts.args:match("^%s*(%S*)%s*(%S*)%s*(.*)$")
  if bound then
    op, id, args = "run", bound.name, opts.args
  end
  if op == "refresh" and id == "" then
    local ok, err = refresh()
    if not ok then
      return maki.notify(err, "error")
    end
    op = "stats"
  end
  local session = opts.session or maki.session.current()
  local live = session and maki.session.read({ session = session })
  if not live or not live.cwd then
    return maki.notify("No live session", "error")
  end
  local result, err = Core.discover(live.cwd)
  if not result then
    return maki.notify(err, "error")
  end
  local skills, state = result.skills, result.state
  local count = 0
  for _ in pairs(skills) do
    count += 1
  end
  if (op == "" or op == "list") and id == "" then
    return panel("Skills (" .. count .. ")", build_lines(skills))
  end
  local age = state and maki.ui.humantime(math.max(0, maki.uv.gettimeofday() - state.fetched_at)) .. " ago"
    or "missing/invalid catalogue; use /skills refresh"
  local lines = {}
  local function line(text)
    table.insert(lines, { { text, "text" } })
  end
  if op == "stats" and id == "" then
    line(string.format("%d skills: %d local/builtin, %d hub", count, count - result.active, result.active))
    if result.native_hub then
      line("Hub: native MCP skills active (mcphub skills = true); hub-* launchers skipped.")
    else
      line("Hub: " .. age)
      if state then
        line(string.format("%d total, %d published, %d omitted, %d duplicates",
          state.total, #state.skills, state.omitted, state.duplicates))
        line(string.format("Cross-client estimate: %d/%d tokens", state.estimated_tokens, state.budget))
      end
    end
    line("Use /reload to rebuild shortcuts; new sessions see the updated catalogue.")
  elseif (op == "info" and args == "" or op == "run") and id ~= "" then
    local s = skills[id]
    if bound then
      local name = (bound.short or bound.name):lower()
      local listed = maki.api.list_commands and maki.api.list_commands() or nil
      if listed then
        local matches = 0
        for _, cmd in ipairs(listed) do
          if cmd.name:lower() == "/" .. name then
            matches += 1
          end
        end
        if matches ~= 1 then
          return maki.notify("Shortcut changed; check /skills list and /reload.", "error")
        end
      end
      if Core.shortcuts(skills, nil)[name] ~= s then
        return maki.notify("Shortcut changed; check /skills list and /reload.", "error")
      end
    end
    if not s or (bound and s.path ~= bound.path) then
      return maki.notify("Skill missing or changed; check /skills list and /reload.", "error")
    end
    if op == "run" then
      local sent, problem = Core.run(maki, session, live.cwd, s, args)
      if not sent then
        maki.notify(problem, "error")
      elseif sent == "queued" then
        maki.notify("Skill queued: " .. id)
      end
      return
    end
    line(id .. "  " .. shorten(s.path))
    line(one_line(s.description))
    line(usage(s) .. " [args]")
    if usage(s):match("^/skills run") then
      line("No shortcut: conflict, unsafe name or /reload required.")
    end
    if s.short then
      line("Hub: " .. age)
    end
  else
    return maki.notify(usageText, "warn")
  end
  local size = maki.ui.terminal_size()
  panel("Skills: " .. op, lines, math.min(size.cols - 4, 100), math.min(size.rows - 4, #lines + 2))
end

Core.setup()
maki.api.register_command({
  name = "/skills",
  description = usageText,
  nargs = "*",
  handler = command,
})

local function register()
  local result = Core.discover()
  if not result then
    return
  end
  aliases = Core.shortcuts(result.skills, maki.api.list_commands and maki.api.list_commands() or nil)
  for name, bound in pairs(aliases) do
    pcall(maki.api.register_command, {
      name = "/" .. name,
      description = "Skill: " .. one_line(bound.description),
      nargs = "*",
      handler = function(opts)
        command(opts, bound)
      end,
    })
  end
end

maki.defer_fn(register, 100)
maki.api.create_autocmd({ "SessionCwdChanged", "SessionFocusChanged" }, {
  callback = function()
    Core.discover()
  end,
})
