local M = {}

local function one_line(s)
  return (s or ""):gsub("%s+", " "):gsub("^%s+", ""):gsub("%s+$", "")
end

local function match_score(name, desc, query)
  if query == "" then
    return 1
  end
  local q = query:lower()
  local n = name:lower()
  if n == q then
    return 4
  end
  if n:sub(1, #q) == q then
    return 3
  end
  if n:find(q, 1, true) then
    return 2
  end
  if desc:lower():find(q, 1, true) then
    return 1
  end
  return nil
end

function M.collect(local_skills, mcp_skills)
  local entries = {}
  local seen = {}

  for _, s in ipairs(local_skills or {}) do
    local raw = s.short or s.name
    if type(raw) == "string" and raw ~= "" then
      local key = raw:lower()
      if not seen[key] then
        seen[key] = true
        entries[#entries + 1] = {
          name = raw,
          description = one_line(s.description),
        }
      end
    end
  end

  local mcp_counts = {}
  for _, s in ipairs(mcp_skills or {}) do
    if type(s.name) == "string" and s.name ~= "" then
      local key = s.name:lower()
      mcp_counts[key] = (mcp_counts[key] or 0) + 1
    end
  end

  for _, s in ipairs(mcp_skills or {}) do
    if type(s.name) == "string" and s.name ~= "" then
      local key = s.name:lower()
      local short_free = mcp_counts[key] == 1 and not seen[key]
      local display = short_free and s.name or ((s.server or "") ~= "" and (s.server .. ":" .. s.name) or s.name)
      local dkey = display:lower()
      if not seen[dkey] then
        seen[dkey] = true
        entries[#entries + 1] = {
          name = display,
          description = one_line(s.description),
        }
      end
    end
  end

  table.sort(entries, function(a, b)
    return a.name:lower() < b.name:lower()
  end)

  return entries
end

function M.complete(query, entries)
  if type(query) ~= "string" or query:find("/", 1, true) then
    return {}
  end
  local items = {}
  for _, entry in ipairs(entries or {}) do
    local score = match_score(entry.name, entry.description, query)
    if score then
      items[#items + 1] = {
        text = "/" .. entry.name,
        label = entry.description ~= "" and entry.description or nil,
        score = score,
      }
    end
  end
  return items
end

return M
