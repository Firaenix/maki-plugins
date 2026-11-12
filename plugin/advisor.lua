-- Advisor: a client-side take on Claude's advisor tool (advisor_20260301).
-- An agent calls a parameterless `advisor` tool when it is unsure; this
-- plugin forwards its conversation to a stronger, tool-less model and hands
-- the guidance back as the tool result. Works over any provider; pick the
-- model with /advisor. Sessions and accounting live in advisor_session.
--
-- The state file cannot be read while the plugin loads (maki.fs.read yields,
-- and a yield there fails across the loader's C boundary), so the tool is
-- always registered and everything model-facing follows the in-memory state,
-- restored right after load: with no model set, the description says the
-- tool is off and the prompt hints are empty.

local Core = require("advisor_core")
local Prompts = require("advisor_prompts")
local Session = require("advisor_session")
local model_select = require("model_select")
local Toast = require("maki.toast")

local DEFAULT_MAX_PER_TURN = 2

local statePath = maki.fs.joinpath(maki.env.state_dir(), "advisor.json")
local state = { model = nil, max_per_turn = DEFAULT_MAX_PER_TURN, budget = Core.DEFAULT_BUDGET }
-- Whether this maki has ctx:messages, which subagents need to send their own
-- transcript: nil until a call's ctx answers. Subagents see the tool while it
-- is nil, so a maki without the API costs at most one refused call.
local sub_api = nil
-- The last main model seen per turn, for the hint (which must not yield).
local main_key = nil
local has_goal = false

local restored = false

local function restore()
  if restored then
    return
  end
  restored = true
  has_goal = maki.api.get_tool("goal_complete") ~= nil
  local raw = maki.fs.read(statePath)
  if not raw then
    return
  end
  local ok, decoded = pcall(maki.json.decode, raw)
  if ok and type(decoded) == "table" then
    if type(decoded.model) == "string" and decoded.model ~= "" then
      state.model = decoded.model
    end
    local n = tonumber(decoded.max_per_turn)
    if n and n >= 1 then
      state.max_per_turn = math.floor(n)
    end
    local b = tonumber(decoded.budget)
    if b and b >= 0 then
      state.budget = math.floor(b)
    end
  end
end

local function save()
  maki.fs.write(
    statePath,
    maki.json.encode({
      model = state.model or maki.NIL,
      max_per_turn = state.max_per_turn,
      budget = state.budget,
    })
  )
end

local function main_spec(sid)
  local ok, m = pcall(maki.model.get, sid and { session = sid } or nil)
  return ok and m and m.spec or nil
end

-- A deferred callback may yield, and usually runs before the first prompt is
-- built; the autocmd catches a turn that starts sooner.
maki.defer_fn(restore, 0)
maki.api.create_autocmd({ "SessionFocusChanged", "TurnStart" }, {
  once = true,
  callback = restore,
})

maki.api.create_autocmd("TurnStart", {
  callback = function(ev)
    local sid = (ev.data or {}).session_id
    if sid then
      Session.new_turn(sid)
      local spec = main_spec(sid)
      if spec then
        main_key = Core.model_key(spec)
      end
    end
  end,
})

-- maki closes the chat's advisor sessions itself when the chat ends.
maki.api.create_autocmd("SessionEnd", {
  callback = function(ev)
    local sid = (ev.data or {}).session_id
    if sid then
      Session.forget(sid)
    end
  end,
})

local function consult(ctx)
  local sid = ctx:session_id()
  local audience = ctx:audience()
  local sub = audience ~= nil and audience ~= "main"
  local read = Session.ctx_messages(ctx)
  sub_api = read ~= nil

  -- The calling agent's own model; maki.model.get needs an interactive UI.
  local current = maki.agent.resolve_model(ctx)
  local main = current and current.spec or (not sub and main_spec(sid)) or nil
  if main then
    local ok, reason = Core.can_advise(state.model, main)
    if not ok then
      return Session.unavailable(reason)
    end
  end

  local messages, merr
  if read then
    messages, merr = read(ctx)
  elseif sub then
    return {
      llm_output = "The advisor is not available to subagents on this maki (it lacks ctx:messages). "
        .. "Do not call it again.",
      is_error = true,
    }
  else
    messages, merr = maki.session.messages({ session = sid })
  end
  if not messages then
    return Session.unavailable("cannot read transcript: " .. tostring(merr))
  end
  return Session.consult(ctx, {
    model = state.model,
    max_per_turn = state.max_per_turn,
    budget = state.budget,
    messages = messages,
    sid = sid,
    key = sub and ("task:" .. tostring(ctx:task_id())) or (sid or "?"),
    sub = sub,
  })
end

local OFF_DESCRIPTION = "Disabled: no advisor model is set. Do not call this tool."

maki.api.register_tool({
  name = "advisor",
  -- Not "all": that also reaches code_execution scripts ("interpreter"), which have no
  -- transcript of their own.
  audiences = { "main", "research_sub", "general_sub" },
  timeout = 300,
  description = OFF_DESCRIPTION,
  describe = function(dctx)
    local sub = type(dctx) == "table" and dctx.audience and dctx.audience ~= "main"
    if not state.model or (sub and sub_api == false) then
      return OFF_DESCRIPTION
    end
    return "Ask a stronger reviewer model ("
      .. state.model
      .. ") for a second opinion. Takes NO parameters: your conversation is forwarded "
      .. "automatically. Returns a plan, a correction, or a stop signal. Only call it when "
      .. "you are genuinely unsure: an ambiguous or high-stakes decision, when stuck, before "
      .. "changing approach, or before declaring a long task done. Not for routine work."
  end,
  schema = { type = "object", properties = {} },
  header = function()
    local buf = maki.ui.buf()
    buf:line({ { "Advising ", "dim" }, { state.model or "(off)", "tool" } })
    return buf
  end,
  handler = function(_input, ctx)
    restore()
    if not state.model then
      return {
        llm_output = "The advisor is off (the user enables it with /advisor). Do not call it again.",
        is_error = true,
      }
    end
    local ok, res = pcall(consult, ctx)
    if not ok then
      maki.log.warn("advisor: " .. tostring(res))
      return Session.unavailable(tostring(res))
    end
    return res
  end,
})

maki.api.register_prompt_hint({
  slot = "tool_usage",
  prompt = "system",
  content = function()
    return state.model and Prompts.hint_for(main_key, has_goal) or ""
  end,
})

maki.api.register_prompt_hint({
  slot = "tool_usage",
  prompt = { "research", "general" },
  content = function()
    return (state.model and sub_api ~= false) and Prompts.SUB_HINT or ""
  end,
})

local function apply(msg)
  save()
  Session.drop_all()
  Toast.show(msg, { title = "advisor" })
end

local function set_model(spec, session)
  if not maki.model.info(spec) then
    Toast.show("unknown model: " .. spec, { title = "advisor" })
    return
  end
  local ok, reason = Core.can_advise(spec, main_spec(session))
  if not ok then
    Toast.show(reason, { title = "advisor" })
    return
  end
  state.model = spec
  apply("advisor set to " .. spec .. (reason and (" · " .. reason) or ""))
end

local function pick(session)
  local main = main_spec(session)
  local eligible = {}
  for _, e in ipairs(model_select.catalog() or {}) do
    if not main or Core.can_advise(e.spec, main) then
      eligible[#eligible + 1] = e
    end
  end
  if #eligible == 0 then
    Toast.show("no model can advise " .. tostring(main), { title = "advisor" })
    return
  end
  local entry, err = model_select.pick({
    catalog = eligible,
    title = " Advisor model ",
    initial_spec = state.model,
  })
  if entry then
    set_model(entry.spec, session)
  elseif err ~= "cancelled" then
    Toast.show(err, { title = "advisor" })
  end
end

local function status(session)
  local lines = {}
  if not state.model then
    lines[1] = "off — /advisor to pick a model"
  else
    local main = main_spec(session)
    local ok, reason = Core.can_advise(state.model, main)
    lines[#lines + 1] = "model: " .. state.model
    lines[#lines + 1] = "main: "
      .. tostring(main)
      .. " · "
      .. (ok and (reason or "pairing ok") or ("inactive: " .. reason))
    lines[#lines + 1] = "subagents: "
      .. (
        sub_api and "on"
        or sub_api == false and "off (this maki lacks ctx:messages)"
        or "on, untested"
      )
    local info = maki.model.info(state.model)
    for _, line in
      ipairs(Session.describe(session, {
        max_per_turn = state.max_per_turn,
        budget = state.budget,
        pricing = info and info.pricing,
      }))
    do
      lines[#lines + 1] = line
    end
  end
  Toast.show(table.concat(lines, "\n"), { title = "advisor", timeout_secs = 12 })
end

maki.api.register_command({
  name = "/advisor",
  description = "Stronger model the agent consults when unsure: pick, <spec>, off, status, max <n>, budget <n|off>",
  nargs = "*",
  handler = function(cmd)
    restore()
    local session = cmd and cmd.session
    local parsed = Core.parse_args(cmd and cmd.args)
    if parsed.cmd == "pick" then
      pick(session)
    elseif parsed.cmd == "set" then
      set_model(parsed.spec, session)
    elseif parsed.cmd == "off" then
      if not state.model then
        Toast.show("already off", { title = "advisor" })
        return
      end
      state.model = nil
      apply("advisor off")
    elseif parsed.cmd == "max" then
      state.max_per_turn = parsed.n
      save()
      Toast.show("max " .. parsed.n .. " calls per turn", { title = "advisor" })
    elseif parsed.cmd == "budget" then
      state.budget = parsed.n
      save()
      Toast.show(
        parsed.n > 0 and ("budget " .. Core.format_tokens(parsed.n) .. " tokens per chat")
          or "budget off",
        { title = "advisor" }
      )
    elseif parsed.cmd == "status" then
      status(session)
    else
      Toast.show(parsed.err, { title = "advisor" })
    end
  end,
})
