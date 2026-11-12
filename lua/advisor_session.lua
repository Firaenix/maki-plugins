-- Advisor sessions and accounting for plugin/advisor.lua.
--
-- Spend is tracked per chat session (subagents' calls count toward their
-- chat). Conversations with the advisor are per caller: the main agent of a
-- chat keeps one background advisor session across calls, fed only what is
-- new (Transcript.prepare); a subagent, or a run without a live chat (maki -p, ACP,
-- SDK), gets a session tied to the tool call, so each of its calls starts
-- fresh.

local Core = require("advisor_core")
local Prompts = require("advisor_prompts")
local Transcript = require("advisor_transcript")

local M = {}

local TIMEOUT_MS = 240 * 1000

local chats = {}
local convs = {}

function M.chat(sid)
  local key = sid or "?"
  chats[key] = chats[key] or { turn = 0, calls = 0, input = 0, output = 0 }
  return chats[key]
end

function M.conv(key)
  convs[key] = convs[key] or { sessions = 0 }
  return convs[key]
end

function M.drop(conv)
  local sess = conv.sess
  conv.sess, conv.sent_state = nil, nil
  if sess then
    -- Closing waits for a prompt still in flight; never hold the caller on it.
    maki.async.run(function()
      sess:close()
    end)
  end
end

function M.drop_all()
  for _, conv in pairs(convs) do
    M.drop(conv)
  end
end

function M.forget(sid)
  chats[sid] = nil
  for key, conv in pairs(convs) do
    if conv.sid == sid then
      M.drop(conv)
      convs[key] = nil
    end
  end
end

function M.new_turn(sid)
  M.chat(sid).turn = 0
end

-- Same race as automode's: whichever of {fn} and the timer settles first wins.
local function within(ms, fn)
  return maki.async.await(1, function(settle)
    local settled, timer = false, nil
    local function once(...)
      if not settled then
        settled = true
        if timer then
          timer:stop()
        end
        settle(...)
      end
    end
    timer = maki.defer_fn(function()
      once(nil, "timed out after " .. ms .. "ms")
    end, ms)
    maki.async.run(function()
      once(fn())
    end, function(err)
      if err then
        once(nil, tostring(err))
      end
    end)
  end)
end

-- ctx:messages (fork API) reads the caller's own transcript, a subagent's
-- included. nil on a maki without it.
function M.ctx_messages(ctx)
  local ok, fn = pcall(function()
    return ctx.messages
  end)
  return ok and type(fn) == "function" and fn or nil
end

local function open(ctx, conv, model, background)
  local executor = maki.agent.system_prompt(ctx, { prompt_id = "system", instructions = true })
  local opts = {
    model_spec = model,
    system = Prompts.system(executor, Core.SYSTEM_BYTES),
    name = "advisor",
    mcp = false,
    -- Thinking bills as output at the advisor's rates; capped at the chat's.
    thinking = "medium",
  }
  local sess, err
  if background and not conv.no_background then
    opts.session, opts.scope = conv.sid, "session"
    sess, err = maki.agent.session(opts)
    opts.session, opts.scope = nil, nil
    if not sess and tostring(err):find("not live", 1, true) then
      conv.no_background = true
    end
  end
  if not sess and (not background or conv.no_background) then
    sess, err = maki.agent.session(ctx, opts)
  end
  if not sess then
    return nil, err
  end
  conv.sess, conv.sess_model = sess, model
  conv.sessions = conv.sessions + 1
  return sess
end

local function unavailable(why)
  return {
    llm_output = "advisor unavailable (" .. why .. "); continue without advice.",
    is_error = true,
  }
end
M.unavailable = unavailable

-- One advisor call. {opts}: model, max_per_turn, budget (0 = none),
-- messages (the caller's transcript), sid, key (conversation key), sub
-- (a subagent caller).
function M.consult(ctx, opts)
  local chat = M.chat(opts.sid)
  local conv = M.conv(opts.key)
  conv.sid = opts.sid
  if conv.busy then
    return unavailable("another advisor call is still running")
  end
  local count = opts.sub and (conv.calls or 0) or chat.turn
  if count >= opts.max_per_turn then
    return unavailable(
      "max_uses_exceeded: "
        .. opts.max_per_turn
        .. (opts.sub and " calls this task" or " calls this turn")
    )
  end
  if opts.budget > 0 and chat.input + chat.output >= opts.budget then
    return unavailable(
      "budget spent: " .. Core.format_tokens(opts.budget) .. " advisor tokens this chat"
    )
  end

  if conv.sess and conv.sess_model ~= opts.model then
    M.drop(conv)
  end
  local info = maki.model.info(opts.model)
  local window = info and info.context_window
  local background = not opts.sub
  local plan = Transcript.prepare(conv.sess and conv.sent_state or nil, opts.messages, {
    encode = maki.json.encode,
    send_budget = Core.budget(window, Core.SEND_TOKENS),
    session_budget = Core.budget(window, Core.SESSION_TOKENS),
  })
  if plan.fresh then
    M.drop(conv)
    local _, err = open(ctx, conv, opts.model, background)
    if err then
      return unavailable(tostring(err))
    end
  end
  local request = Prompts.request(plan)
  if maki.text and maki.text.to_utf8 then
    request = maki.text.to_utf8(request)
  end

  conv.busy = true
  chat.turn = chat.turn + 1
  chat.calls = chat.calls + 1
  conv.calls = (conv.calls or 0) + 1
  local sess = conv.sess
  local answer, perr = within(TIMEOUT_MS, function()
    return sess:prompt(request)
  end)
  conv.busy = false
  if answer then
    chat.input = chat.input + (tonumber(answer.input_tokens) or 0)
    chat.output = chat.output + (tonumber(answer.output_tokens) or 0)
  end
  local text = answer and answer.text and answer.text:match("^%s*(.-)%s*$") or ""
  if perr or text == "" then
    -- A cut-short prompt leaves the session's history in doubt.
    M.drop(conv)
    return unavailable(perr or "advisor returned no text")
  end

  plan.state.chars = plan.state.chars + #request - #plan.text + #text
  conv.sent_state = plan.state
  if conv.no_background or not background then
    M.drop(conv)
  end
  chat.last = text

  local notes = { string.format("%d words", Core.word_count(text)) }
  if plan.mode == "delta" then
    notes[#notes + 1] = "continued"
  elseif plan.mode == "resync" then
    notes[#notes + 1] = "resynced: " .. plan.reason
  else
    notes[#notes + 1] = "new session: " .. plan.reason
  end
  if plan.omitted > 0 then
    notes[#notes + 1] = plan.omitted .. " msgs omitted"
  end
  notes[#notes + 1] = Core.format_tokens(chat.input + chat.output) .. " this chat"
  return {
    llm_output = text,
    format = "markdown",
    annotation = table.concat(notes, " · "),
  }
end

-- Status lines for /advisor status.
function M.describe(sid, opts)
  local chat = M.chat(sid)
  local conv = convs[sid or "?"]
  local lines = {}
  lines[#lines + 1] = string.format(
    "calls: %d this turn, %d this chat · max %d per turn",
    chat.turn,
    chat.calls,
    opts.max_per_turn
  )
  local spent = chat.input + chat.output
  local cost = ""
  local p = opts.pricing
  if p and p.input and p.output then
    -- Input counts cache reads at the full rate, so this is an upper bound.
    cost = string.format(
      " · ≤$%.2f at list price",
      (chat.input * p.input + chat.output * p.output) / 1e6
    )
  end
  lines[#lines + 1] = string.format(
    "spent: %s in, %s out%s · budget %s",
    Core.format_tokens(chat.input),
    Core.format_tokens(chat.output),
    cost,
    opts.budget > 0 and (Core.format_tokens(spent) .. "/" .. Core.format_tokens(opts.budget))
      or "off"
  )
  local sent = conv and conv.sent_state
  lines[#lines + 1] = (conv and conv.sess and sent)
      and string.format(
        "session: open, ~%s tokens held · %d opened",
        Core.format_tokens(sent.chars / Core.CHARS_PER_TOKEN),
        conv.sessions
      )
    or string.format("session: none open · %d opened", conv and conv.sessions or 0)
  if chat.last then
    lines[#lines + 1] = "last: " .. Transcript.clip(chat.last, 300)
  end
  return lines
end

return M
