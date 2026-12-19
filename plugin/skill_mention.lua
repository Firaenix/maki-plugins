if not maki.api.set_slot or not maki.ui.input_edit then
  return
end

local SkillsCore = require("skills_core")
local Mention = require("skill_mention_core")

local CACHE_TTL = 10
local local_cache = {}

local function local_skills(cwd)
  local key = cwd or ""
  local now = maki.uv.gettimeofday()
  local cached = local_cache[key]
  if cached and now - cached.at < CACHE_TTL then
    return cached.items
  end
  local ok, items = pcall(SkillsCore.list, cwd)
  items = ok and type(items) == "table" and items or {}
  local_cache[key] = { items = items, at = now }
  return items
end

local function mcp_skills()
  if not maki.mcp or not maki.mcp.list_skills then
    return {}
  end
  local ok, items = pcall(maki.mcp.list_skills)
  return ok and type(items) == "table" and items or {}
end

maki.api.set_slot("completion.sources", function(prev, sources)
  table.insert(sources, {
    trigger = "/",
    name = "skills",
    complete = function(query, ctx)
      if ctx and ctx.cancelled and ctx.cancelled() then
        return {}
      end
      if type(query) == "string" and query:find("/", 1, true) then
        return {}
      end
      local cwd = ctx and ctx.cwd or nil
      local entries = Mention.collect(local_skills(cwd), mcp_skills())
      return Mention.complete(query, entries)
    end,
  })
  return prev(sources)
end)

maki.api.create_autocmd({ "SessionCwdChanged", "SessionFocusChanged" }, {
  callback = function()
    local_cache = {}
  end,
})
