local th = require("./th")
local Mention = require("../lua/skill_mention_core")
local case, eq, same = th.case, th.eq, th.same

local function trigger_find(text, cursor, triggers)
  local before = text:sub(1, cursor)
  local start = before:match("^.*%s()") or 1
  local typed = before:sub(start)
  local lead = typed:sub(1, 1)
  if lead == "" or not triggers:find(lead, 1, true) then
    return nil
  end
  return start - 1, typed:sub(2), lead
end

local function menu_allows(text, cursor)
  local start, query, trig = trigger_find(text, cursor, "@/")
  if not start or text:match("^%s*[/!]") then
    return nil
  end
  return start, query, trig
end

case("collect merges local and MCP skills, qualifying collisions", function()
  local entries = Mention.collect(
    {
      { name = "rex", description = "  Drive\nRex  " },
      { name = "review", description = "Local review" },
    },
    {
      { server = "mcphub", name = "review", description = "Hub review" },
      { server = "mcphub", name = "animate", description = "Build an animation" },
      { server = "a", name = "dup", description = "From A" },
      { server = "b", name = "dup", description = "From B" },
    }
  )
  same(entries, {
    { name = "a:dup", description = "From A" },
    { name = "animate", description = "Build an animation" },
    { name = "b:dup", description = "From B" },
    { name = "mcphub:review", description = "Hub review" },
    { name = "review", description = "Local review" },
    { name = "rex", description = "Drive Rex" },
  })
end)

case("complete ranks exact > prefix > substring > description and inserts /name", function()
  local entries = Mention.collect({}, {
    { server = "mcphub", name = "animate", description = "Motion design" },
    { server = "mcphub", name = "animate-expo", description = "Expo motion" },
    { server = "mcphub", name = "remove-animations", description = "Strip animate helpers" },
    { server = "mcphub", name = "choreograph", description = "Coordinate animate groups" },
  })
  local items = Mention.complete("animate", entries)
  same(items, {
    { text = "/animate", label = "Motion design", score = 4 },
    { text = "/animate-expo", label = "Expo motion", score = 3 },
    { text = "/choreograph", label = "Coordinate animate groups", score = 1 },
    { text = "/remove-animations", label = "Strip animate helpers", score = 1 },
  })
end)

case("complete returns all entries on empty query and nothing on path queries with /", function()
  local entries = Mention.collect({ { name = "rex", description = "Rex CLI" } }, {})
  same(Mention.complete("", entries), {
    { text = "/rex", label = "Rex CLI", score = 1 },
  })
  same(Mention.complete("usr/bin", entries), {})
  same(Mention.complete("a/b", entries), {})
end)

case("mid-message trigger rules skip line-start commands, src/foo, and /a/b", function()
  local entries = Mention.collect({ { name = "rex", description = "Rex CLI" } }, {})

  eq(menu_allows("/rex", 4), nil, "line-start / belongs to Rust command palette")
  eq(menu_allows("   /rex", 7), nil, "leading-whitespace / belongs to Rust command palette")
  eq(menu_allows("check src/foo", 13), nil, "src/foo is not at a word boundary")

  local start, query, trig = menu_allows("use /re", 7)
  eq(start, 4)
  eq(query, "re")
  eq(trig, "/")
  same(Mention.complete(query, entries), {
    { text = "/rex", label = "Rex CLI", score = 3 },
  })

  local pstart, pquery = menu_allows("look at /a/b", 12)
  eq(pstart, 8)
  eq(pquery, "a/b")
  same(Mention.complete(pquery, entries), {}, "/a/b query yields no skill rows")
end)

th.report()
