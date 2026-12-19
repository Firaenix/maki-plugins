local th = require("./th")
local Core = require("../lua/skills_core")
local case, eq, same = th.case, th.eq, th.same
local home = "/home/user"
local tool = "mcphub__mcphub_get_skill"
local uri = "skill://mcphub/ab-12/foo/SKILL.md"

local function fixture()
  local row = { name = "foo", id = "hub-foo", uri = uri, description = "Use this for foo", tokens = 10 }
  local state = {
    version = 1, fetched_at = 12, budget = 1500, estimated_tokens = 10,
    source = "https://mcp.firaenix.tech/mcp/all",
    total = 1, omitted = 0, duplicates = 0, skills = { row },
  }
  local skill = {
    name = row.id, description = row.description, location = home .. "/.agents/skills/hub-foo/SKILL.md",
    content = "\nDiscover the qualified `mcphub_get_skill` with `uri` set to `" .. uri .. "`.",
  }
  return { [row.id] = skill }, state, skill
end

case("only a managed launcher loads the qualified MCP tool, lazily by URI", function()
  local skills, state, skill = fixture()
  local calls = 0
  local agent = {
    callable_tools = function()
      return { { name = tool, source = "mcp" } }
    end,
    call_tool = function(ctx, name, input, opts)
      eq(opts.expected_mcp_url, state.source)
      calls += 1
      eq(ctx, "live")
      eq(name, tool)
      same(input, { uri = uri })
      return "marker"
    end,
  }
  local response = { uri = uri, content = "marker" }
  Core.merge(skills, home, state, agent, function() return response end, 13)
  eq(calls, 0)
  eq(skill.location, uri)
  eq(skill.resolve("live"), "marker")
  eq(calls, 1)
  local ref = "skill://mcphub/ab-12/foo/guide.md"
  response.files = { { uri = ref }, { uri = uri }, { uri = "skill://mcphub/ab-12/bar/guide.md" } }
  local content = skill.resolve("live")
  eq(content:sub(-#ref), ref)
  eq(content:find("SKILL.md", 1, true), nil)
  response.uri = "unexpected"
  eq(skill.resolve("live"), nil)
  response = {}
  eq(skill.resolve("live"), nil)
  agent.call_tool = function() return nil, "denied" end
  local body, err = skill.resolve("live")
  eq(body, nil)
  eq(err, "denied")
  agent.callable_tools = function() return { { name = tool, source = "local" } } end
  eq(skill.resolve("live"), nil)
end)

case("local precedence and stale or invalid catalogue", function()
  local skills, state = fixture()
  local localSkill = { name = "foo", location = "/project/.maki/skills/foo/SKILL.md" }
  skills.foo = localSkill
  Core.merge(skills, home, state, nil, nil, 13)
  same(skills, { foo = localSkill })
  local others, _, skill = fixture()
  skill.location = "/project/.agents/skills/hub-foo/SKILL.md"
  Core.merge(others, home, state, nil, nil, 13)
  eq(skill.resolve, nil)
  local expired = fixture()
  Core.merge(expired, home, state, nil, nil, state.fetched_at + 86400)
  same(expired, {})
  for _, broken in ipairs({ false, {}, { version = 2 }, { version = 1, skills = {} } }) do
    local stale = fixture()
    Core.merge(stale, home, broken)
    same(stale, {})
  end
end)

case("qualified duplicates have no ambiguous shortcut", function()
  local skills, state, first = fixture()
  local second = table.clone(first)
  second.name = "hub-foo-0123456789"
  second.location = home .. "/.agents/skills/" .. second.name .. "/SKILL.md"
  second.content = first.content:gsub("ab%-12", "ab-34")
  skills[second.name] = second
  local row = table.clone(state.skills[1])
  row.id, row.uri = second.name, uri:gsub("ab%-12", "ab-34")
  table.insert(state.skills, row)
  local _, active = Core.merge(skills, home, state, nil, nil, 13)
  eq(active, 2)
  same(Core.shortcuts(skills, {}), {})
  skills[first.name] = nil
  eq(Core.shortcuts(skills, {}).foo, second)
end)

case("shortcuts reject builtins, reserved commands, existing commands and unsafe names", function()
  local skills = {}
  for _, name in ipairs({
    "foo",
    "skills",
    "yolo",
    "trust",
    "packdel",
    "packupdate",
    "bad!",
    "user:x",
    "help",
    "reload",
    "custom",
  }) do
    skills[name] = { name = name }
  end
  same(Core.shortcuts(skills, nil), { foo = skills.foo, custom = skills.custom })
  same(Core.shortcuts(skills, { { name = "/CUSTOM" } }), { foo = skills.foo })
end)

case("explicit run waits for output and queues the exact arguments on the originating session", function()
  local s = { name = "hub-foo", path = uri }
  local args = [["two  words" ! /new $(foo)]]
  local out = uri .. "\n   1 | marker"
  local sent = 0
  local host = {
    agent = { call_tool = function(target, name, input)
      eq(target.session, "one")
      eq(name, "skill")
      same(input, { name = s.name, source = uri })
      return out
    end },
    json = { encode = function(data)
      same(data, { arguments = args, tool_output = out, skill = s.name })
      return "encoded"
    end },
    session = {
      read = function() return { cwd = "/repo" } end,
      prompt = function(text, target)
        eq(target.session, "one")
        eq(text:sub(-7), "encoded")
        sent += 1
        return "queued"
      end,
    },
  }
  local function run() return Core.run(host, "one", "/repo", s, args) end
  eq(run(), "queued")
  host.session.read = function() return { cwd = "/other" } end
  eq(run(), nil)
  host.agent.call_tool = function() return nil, "denied" end
  eq(run(), nil)
  host.agent.call_tool = function() error("old API") end
  eq(run(), nil)
  host.agent = nil
  eq(run(), nil)
  eq(sent, 1)
end)

case("native MCP skills mode drops managed hub launchers and preserves local skills", function()
  local skills, state = fixture()
  local localSkill = { name = "local-one", location = "/project/.maki/skills/local-one/SKILL.md", content = "body" }
  skills["local-one"] = localSkill
  local outState, active = Core.merge(skills, home, state, nil, nil, 13, true)
  eq(outState, nil)
  eq(active, 0)
  same(skills, { ["local-one"] = localSkill })
  same(Core.shortcuts(skills, nil), { ["local-one"] = localSkill })
end)

case("native_hub_enabled parses mcphub skills flag from mcp.toml", function()
  eq(Core.native_hub_enabled(nil), false)
  eq(Core.native_hub_enabled(""), false)
  eq(Core.native_hub_enabled([[
[mcp.mcphub]
enabled = true
skills = true
url = "https://mcp.firaenix.tech/mcp/all"
[mcp.mcphub.headers]
]]), true)
  eq(Core.native_hub_enabled([[
[mcp.mcphub]
skills = true
url = "https://mcp.firaenix.tech/mcp/all"
]]), true)
  eq(Core.native_hub_enabled([[
[mcp.mcphub]
enabled = false
skills = true
url = "https://mcp.firaenix.tech/mcp/all"
]]), false)
  eq(Core.native_hub_enabled([[
[mcp.mcphub]
enabled = true
skills = false
url = "https://mcp.firaenix.tech/mcp/all"
]]), false)
  eq(Core.native_hub_enabled([[
[mcp.mcphub]
enabled = true
skills = true
url = "https://other.example/mcp"
]]), false)
  eq(Core.native_hub_enabled([[
[mcp.other]
enabled = true
skills = true
[mcp.mcphub]
enabled = true
url = "https://mcp.firaenix.tech/mcp/all"
]]), false)
end)

th.report()
