local th = require("./th")
local Core = require("../lua/advisor_core")
local Prompts = require("../lua/advisor_prompts")
local Transcript = require("../lua/advisor_transcript")

local case, eq, same = th.case, th.eq, th.same

local function encode(v)
  if type(v) ~= "table" then
    return tostring(v)
  end
  local keys = {}
  for k in pairs(v) do
    keys[#keys + 1] = k
  end
  table.sort(keys)
  local parts = {}
  for _, k in ipairs(keys) do
    parts[#parts + 1] = k .. "=" .. tostring(v[k])
  end
  return "{" .. table.concat(parts, ",") .. "}"
end

local function user(text)
  return { role = "user", kind = "turn", content = { { type = "text", text = text } } }
end

-- Model keys and pairing

case("model_key reads family and version from a spec", function()
  eq(Core.model_key("cliproxy/claude-opus-5-5"), "opus:5.5")
  eq(Core.model_key("cliproxy/claude-opus-5"), "opus:5.0")
  eq(Core.model_key("anthropic/claude-haiku-4-5-20251001"), "haiku:4.5")
  eq(Core.model_key("claude-sonnet-5-20260301"), "sonnet:5.0")
  eq(Core.model_key("cliproxy/claude-fable-5-2[1m]"), "fable:5.2")
  eq(Core.model_key("cliproxy/claude-opus-5-5-1m"), "opus:5.5")
  eq(Core.model_key("claude-mythos-5-1"), "fable:5.1")
  eq(Core.model_key("openrouter/openai/gpt-6"), nil)
  eq(Core.model_key(nil), nil)
end)

case("can_advise follows Claude Code's pairing table", function()
  eq(Core.can_advise("x/claude-opus-5-5", "x/claude-opus-5"), true)
  eq(Core.can_advise("x/claude-fable-5-2", "x/claude-opus-5"), true)
  eq(Core.can_advise("x/claude-sonnet-5-5", "x/claude-opus-5"), false)
  eq(Core.can_advise("x/claude-sonnet-5-5", "x/claude-opus-4-8"), true)
  eq(Core.can_advise("x/claude-sonnet-5", "x/claude-opus-4-8"), false)
  eq(Core.can_advise("x/claude-opus-4-8", "x/claude-sonnet-5-5"), false)
  eq(Core.can_advise("x/claude-haiku-5-5", "x/claude-opus-4-6"), true)
  eq(Core.can_advise("x/claude-sonnet-4-6", "x/claude-opus-4-6"), false)
  eq(Core.can_advise("x/claude-fable-5", "x/claude-fable-5-1"), false)
  eq(Core.can_advise("x/claude-haiku-4-5", "x/claude-haiku-4-5"), false)
end)

case("an unknown model passes with a reason", function()
  local ok, reason = Core.can_advise("gufo/qwen3", "x/claude-opus-5")
  eq(ok, true)
  eq(reason ~= nil, true)
end)

-- Command parsing

case("parse_args covers every subcommand", function()
  same(Core.parse_args(""), { cmd = "pick" })
  same(Core.parse_args("  off "), { cmd = "off" })
  same(Core.parse_args("Status"), { cmd = "status" })
  same(Core.parse_args("max 2"), { cmd = "max", n = 2 })
  eq(Core.parse_args("max 0").cmd, "error")
  eq(Core.parse_args("max x").cmd, "error")
  same(
    Core.parse_args("cliproxy/claude-opus-5-5"),
    { cmd = "set", spec = "cliproxy/claude-opus-5-5" }
  )
  eq(Core.parse_args("a b").cmd, "error")
end)

-- Rendering

case("clip keeps head and tail", function()
  local s = string.rep("a", 50) .. string.rep("b", 50)
  local c = Transcript.clip(s, 20)
  eq(c:sub(1, 12), string.rep("a", 12))
  eq(c:sub(-8), string.rep("b", 8))
  eq(c:find("80 bytes clipped", 1, true) ~= nil, true)
  eq(Transcript.clip("short", 20), "short")
end)

case("render_transcript names calls, results and errors", function()
  local text = Transcript.render_transcript({
    user("fix the test"),
    {
      role = "assistant",
      kind = "turn",
      content = {
        { type = "thinking", thinking = "secret", signature = "sig" },
        { type = "text", text = "Looking." },
        { type = "tool_use", id = "t1", name = "bash", input = { command = "ls" } },
      },
    },
    {
      role = "user",
      kind = "turn",
      content = {
        { type = "tool_result", tool_use_id = "t1", content = "boom", is_error = true },
      },
    },
    { role = "user", kind = "context_update", facts = { mode = "plan" }, content = {} },
  }, { encode = encode })
  eq(text:find("## user\nfix the test", 1, true) ~= nil, true)
  eq(text:find("[tool call bash] {command=ls}", 1, true) ~= nil, true)
  eq(text:find("## tool results\n[result of bash, error]\nboom", 1, true) ~= nil, true)
  eq(text:find("## context update\n{mode=plan}", 1, true) ~= nil, true)
  eq(text:find("secret", 1, true), nil, "thinking is dropped")
end)

case("tool results are clipped and block content flattened", function()
  local text = Transcript.render_transcript({
    {
      role = "assistant",
      content = { { type = "tool_use", id = "r", name = "read", input = {} } },
    },
    {
      role = "user",
      content = {
        {
          type = "tool_result",
          tool_use_id = "r",
          content = { { type = "text", text = string.rep("x", 500) }, { type = "image" } },
        },
      },
    },
  }, { encode = encode, result_bytes = 100 })
  eq(text:find("bytes clipped", 1, true) ~= nil, true)
  eq(#text < 400, true)
end)

case("over budget keeps the task and the newest messages", function()
  local msgs = { user("THE TASK") }
  for i = 1, 20 do
    msgs[#msgs + 1] = {
      role = "assistant",
      content = { { type = "text", text = "step " .. i .. " " .. string.rep("z", 40) } },
    }
  end
  local text, omitted = Transcript.render_transcript(msgs, { encode = encode, budget = 300 })
  eq(text:find("THE TASK", 1, true) ~= nil, true)
  eq(text:find("step 20", 1, true) ~= nil, true)
  eq(text:find("step 1 ", 1, true), nil)
  eq(omitted > 0, true)
  eq(text:find(omitted .. " earlier messages omitted", 1, true) ~= nil, true)
  eq(#text <= 360, true)
end)

case("under budget nothing is omitted", function()
  local _, omitted = Transcript.render_transcript({ user("hi") }, { budget = 1000 })
  eq(omitted, 0)
end)

case("budget is capped by the window and the token limit", function()
  eq(Core.budget(200000), math.floor(184000 * 3.5))
  eq(Core.budget(200000, 50000), math.floor(50000 * 3.5))
  eq(Core.budget(30000, 50000), math.floor(14000 * 3.5))
  eq(Core.budget(nil), Core.budget(Core.DEFAULT_CONTEXT))
  eq(Core.budget(1000) > 0, true)
end)

-- Prompts

case("the executor prompt lands in the advisor's system prompt", function()
  local sys = Prompts.system("SYS", 100)
  eq(sys:find(Prompts.ADVISOR_SYSTEM, 1, true), 1)
  eq(sys:find("<executor_system_prompt>\nSYS\n</executor_system_prompt>", 1, true) ~= nil, true)
  eq(Prompts.system(nil, 100), Prompts.ADVISOR_SYSTEM)
  eq(#Prompts.system(string.rep("s", 500), 100) < #Prompts.ADVISOR_SYSTEM + 200, true)
end)

case("first and delta requests wrap the transcript and ask for brevity", function()
  local first = Prompts.first("T")
  eq(first:find("<transcript>\nT\n</transcript>", 1, true), 1)
  eq(first:find(Prompts.LENGTH_LINE, 1, true) ~= nil, true)
  eq(Prompts.delta("D"):find("New since your last advice", 1, true), 1)
end)

-- Per-chat advisor session

local OPTS = { encode = encode, send_budget = 100000, session_budget = 100000 }

local function assistant_call(id, name)
  return {
    role = "assistant",
    kind = "turn",
    content = { { type = "tool_use", id = id, name = name, input = {} } },
  }
end

local function result(id, text)
  return {
    role = "user",
    kind = "turn",
    content = { { type = "tool_result", tool_use_id = id, content = text } },
  }
end

case("the first call is fresh and sends everything", function()
  local msgs = { user("TASK"), assistant_call("a1", "advisor") }
  local plan = Transcript.prepare(nil, msgs, OPTS)
  eq(plan.fresh, true)
  eq(plan.reason, "first call")
  eq(plan.text:find("TASK", 1, true) ~= nil, true)
  eq(plan.state.sent, 2)
  eq(plan.state.names.a1, "advisor")
end)

case("a later call sends only new messages and refers to its own advice", function()
  local msgs = { user("TASK"), assistant_call("a1", "advisor") }
  local first = Transcript.prepare(nil, msgs, OPTS)
  msgs[#msgs + 1] = result("a1", "ADVICE TEXT")
  msgs[#msgs + 1] = user("NEXT STEP")
  local plan = Transcript.prepare(first.state, msgs, OPTS)
  eq(plan.fresh, false)
  eq(plan.text:find("TASK", 1, true), nil)
  eq(plan.text:find("ADVICE TEXT", 1, true), nil)
  eq(plan.text:find("[result of advisor]\n(your advice, above)", 1, true) ~= nil, true)
  eq(plan.text:find("NEXT STEP", 1, true) ~= nil, true)
  eq(plan.state.sent, 4)
  eq(plan.state.chars, first.state.chars + #plan.text)
end)

case("a fresh session after a reset includes earlier advice", function()
  local msgs = { user("TASK"), assistant_call("a1", "advisor"), result("a1", "ADVICE TEXT") }
  local plan = Transcript.prepare(nil, msgs, OPTS)
  eq(plan.text:find("ADVICE TEXT", 1, true) ~= nil, true)
end)

case("a shrunk or changed transcript resyncs the same session", function()
  local msgs = { user("TASK"), assistant_call("a1", "advisor"), result("a1", "ADVICE TEXT") }
  local first = Transcript.prepare(nil, msgs, OPTS)
  local shrunk = Transcript.prepare(first.state, { user("SUMMARY") }, OPTS)
  eq(shrunk.mode, "resync")
  eq(shrunk.fresh, false)
  eq(shrunk.reason, "transcript shrank")
  eq(shrunk.text, "## user\nSUMMARY")
  eq(shrunk.state.chars, first.state.chars + #shrunk.text)
  local changed = Transcript.prepare(first.state, {
    user("TASK"),
    assistant_call("a1", "advisor"),
    result("a1", "OTHER"),
    user("X"),
  }, OPTS)
  eq(changed.mode, "resync")
  eq(changed.reason, "transcript changed")
  eq(
    changed.text:find("(your advice, above)", 1, true) ~= nil,
    true,
    "advice is referenced, not resent"
  )
end)

case("a compaction that lands on another advisor call still resyncs", function()
  -- Same length, and the message at the old position is an advisor call too:
  -- only its id tells it apart from the one the session saw.
  local before = { user("TASK"), user("A"), user("B"), assistant_call("a1", "advisor") }
  local first = Transcript.prepare(nil, before, OPTS)
  local after = { user("SUMMARY"), user("NEXT"), user("C"), assistant_call("a2", "advisor") }
  local plan = Transcript.prepare(first.state, after, OPTS)
  eq(plan.mode, "resync")
  eq(plan.text:find("NEXT", 1, true) ~= nil, true)
end)
case("a resync with no room starts over with the advice in full", function()
  local msgs = { user("TASK"), assistant_call("a1", "advisor"), result("a1", "ADVICE TEXT") }
  local first = Transcript.prepare(nil, msgs, OPTS)
  local tight = { encode = encode, send_budget = 100000, session_budget = first.state.chars + 5 }
  local plan = Transcript.prepare(first.state, { user("TASK"), user("NEW") }, tight)
  eq(plan.mode, "fresh")
  eq(plan.reason, "transcript shrank, advisor session full")
  eq(plan.text:find("ADVICE TEXT", 1, true), nil, "the new view has no advice")
  eq(plan.state.chars, #plan.text)
end)

case("the first call is mode fresh", function()
  eq(Transcript.prepare(nil, { user("x") }, OPTS).mode, "fresh")
end)

-- Tokens and budget

case("parse_tokens and format_tokens", function()
  eq(Core.parse_tokens("500k"), 500000)
  eq(Core.parse_tokens("2M"), 2000000)
  eq(Core.parse_tokens("1.5m"), 1500000)
  eq(Core.parse_tokens("1200"), 1200)
  eq(Core.parse_tokens("lots"), nil)
  eq(Core.parse_tokens("0"), nil)
  eq(Core.format_tokens(1500000), "1.5M")
  eq(Core.format_tokens(42000), "42k")
  eq(Core.format_tokens(900), "900")
end)

case("parse_args reads a budget", function()
  same(Core.parse_args("budget 500k"), { cmd = "budget", n = 500000 })
  same(Core.parse_args("budget off"), { cmd = "budget", n = 0 })
  eq(Core.parse_args("budget much").cmd, "error")
end)

-- Hints

case("hint_for picks by main model family", function()
  local opus = Prompts.hint_for("opus:5.0", false)
  local sonnet = Prompts.hint_for("sonnet:5.5", false)
  local haiku = Prompts.hint_for("haiku:5.5", false)
  eq(opus:find("only when its judgement could change what you do", 1, true) ~= nil, true)
  eq(sonnet:find("Call advisor BEFORE substantive work", 1, true) ~= nil, true)
  eq(sonnet:find("Hard rule", 1, true), nil)
  eq(haiku:find("Hard rule", 1, true) ~= nil, true)
  eq(Prompts.hint_for(nil, false), opus, "unknown models get the needs-based hint")
  eq(Prompts.hint_for("opus:5.0", true):find("goal_complete", 1, true) ~= nil, true)
  eq(opus:find("goal_complete", 1, true), nil)
end)

case("request picks the wording by plan mode", function()
  eq(Prompts.request({ mode = "fresh", text = "T" }), Prompts.first("T"))
  eq(Prompts.request({ mode = "delta", text = "T" }), Prompts.delta("T"))
  local r = Prompts.request({ mode = "resync", text = "T", reason = "transcript shrank" })
  eq(r:find("compacted or rewound", 1, true), 1 + #"The executor's context was ")
end)

case("a full advisor session starts over", function()
  local msgs = { user("TASK") }
  local first = Transcript.prepare(nil, msgs, OPTS)
  msgs[2] = user(string.rep("y", 500))
  local tight = { encode = encode, send_budget = 100000, session_budget = first.state.chars + 100 }
  local plan = Transcript.prepare(first.state, msgs, tight)
  eq(plan.fresh, true)
  eq(plan.reason, "advisor session full")
  eq(plan.state.chars, #plan.text)
end)

case("an oversized delta keeps its newest messages", function()
  local msgs = { user("TASK") }
  local first = Transcript.prepare(nil, msgs, OPTS)
  for i = 1, 10 do
    msgs[#msgs + 1] = user("delta " .. i .. " " .. string.rep("q", 40))
  end
  local plan = Transcript.prepare(first.state, msgs, { encode = encode, send_budget = 200 })
  eq(plan.fresh, false)
  eq(plan.text:find("delta 10", 1, true) ~= nil, true)
  eq(plan.text:find("delta 1 ", 1, true), nil)
  eq(plan.omitted > 0, true)
end)

case("tool inputs are clipped", function()
  local msgs = {
    {
      role = "assistant",
      content = {
        {
          type = "tool_use",
          id = "w",
          name = "write",
          input = { content = string.rep("c", 5000) },
        },
      },
    },
  }
  local text = Transcript.render_transcript(msgs, { encode = encode, input_bytes = 300 })
  eq(#text < 500, true)
end)

th.report()
