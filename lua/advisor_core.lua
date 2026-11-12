-- Pure parts of the advisor plugin: limits, the advisor >= main pairing check,
-- token budgets and command parsing. No maki calls, so tests/advisor_spec.lua
-- runs it under plain luau. Rendering lives in advisor_transcript, prompt text
-- in advisor_prompts.

local M = {}

M.SYSTEM_BYTES = 16384
M.CHARS_PER_TOKEN = 3.5
M.RESERVE_TOKENS = 16000
M.DEFAULT_CONTEXT = 200000
-- Most transcript a single call sends, and most an advisor session holds
-- before it starts over: past that, cached reads still add up.
M.SEND_TOKENS = 50000
M.SESSION_TOKENS = 150000
-- Advisor tokens (input, cache reads included, plus output) a chat may spend.
M.DEFAULT_BUDGET = 1000000

-- Claude Code's pairing table (code.claude.com/docs/en/advisor), as one rank
-- per model: an advisor must rank at or above the main model. Haiku 4.5 can
-- call an advisor but cannot be one.
local RANKS = {
  ["haiku:4.5"] = 1,
  ["sonnet:4.6"] = 2,
  ["opus:4.6"] = 3,
  ["sonnet:5.0"] = 4,
  ["haiku:5.5"] = 4,
  ["opus:4.7"] = 5,
  ["opus:4.8"] = 5,
  ["sonnet:5.5"] = 6,
  ["opus:5.0"] = 7,
  ["opus:5.5"] = 7,
  ["fable:5.0"] = 8,
  ["fable:5.1"] = 9,
  ["fable:5.2"] = 10,
}
local NOT_ADVISOR = { ["haiku:4.5"] = true }
local FAMILIES = { "haiku", "sonnet", "opus", "fable", "mythos" }

-- "cliproxy/claude-opus-5-5[1m]" -> "opus:5.5"; nil for anything else.
function M.model_key(spec)
  if type(spec) ~= "string" then
    return nil
  end
  local id = spec:lower():match("([^/]+)$")
  for _, family in ipairs(FAMILIES) do
    local major, minor = id:match(family .. "%-(%d+)%-(%d%d?)%f[%D]")
    if not major then
      major = id:match(family .. "%-(%d+)%f[%D]")
    end
    -- One or two digits: a dated suffix such as -20251001 is no version.
    if major and #major <= 2 then
      local fam = family == "mythos" and "fable" or family
      return fam .. ":" .. tonumber(major) .. "." .. tonumber(minor or "0")
    end
  end
  return nil
end

function M.rank(spec)
  local key = M.model_key(spec)
  return key and RANKS[key] or nil, key
end

-- (ok, reason). An unrecognised model on either side passes with a reason,
-- so non-Claude pairings stay usable; Claude Code refuses those outright.
function M.can_advise(advisor_spec, main_spec)
  local a, akey = M.rank(advisor_spec)
  if akey and NOT_ADVISOR[akey] then
    return false, advisor_spec .. " cannot act as an advisor"
  end
  local m = M.rank(main_spec)
  if not a or not m then
    return true, "pairing unknown (" .. (a and main_spec or advisor_spec) .. " not in the table)"
  end
  if a < m then
    return false, advisor_spec .. " ranks below the main model " .. main_spec
  end
  return true, nil
end

function M.parse_args(args)
  local text = (args or ""):match("^%s*(.-)%s*$")
  if text == "" then
    return { cmd = "pick" }
  end
  local word, rest = text:match("^(%S+)%s*(.*)$")
  word = word:lower()
  if word == "off" or word == "none" then
    return { cmd = "off" }
  elseif word == "status" then
    return { cmd = "status" }
  elseif word == "max" then
    local n = tonumber(rest)
    if not n or n < 1 or n % 1 ~= 0 then
      return { cmd = "error", err = "usage: /advisor max <calls per turn, >= 1>" }
    end
    return { cmd = "max", n = n }
  elseif word == "budget" then
    if rest:lower() == "off" then
      return { cmd = "budget", n = 0 }
    end
    local n = M.parse_tokens(rest)
    if not n then
      return { cmd = "error", err = "usage: /advisor budget <tokens per chat, e.g. 500k, 2m>|off" }
    end
    return { cmd = "budget", n = n }
  end
  if rest ~= "" then
    return { cmd = "error", err = "usage: /advisor [status|off|max <n>|budget <n>|<model spec>]" }
  end
  return { cmd = "set", spec = text }
end

-- "500k" -> 500000, "2m" -> 2000000, "1200" -> 1200; nil for anything else.
function M.parse_tokens(s)
  local num, unit = (s or ""):lower():match("^%s*([%d%.]+)%s*([km]?)%s*$")
  local n = tonumber(num)
  if not n or n <= 0 then
    return nil
  end
  local scale = unit == "k" and 1e3 or unit == "m" and 1e6 or 1
  return math.floor(n * scale)
end

function M.format_tokens(n)
  n = tonumber(n) or 0
  if n >= 1e6 then
    return string.format("%.1fM", n / 1e6)
  elseif n >= 1e3 then
    return string.format("%.0fk", n / 1e3)
  end
  return tostring(math.floor(n))
end

-- Chars of {tokens} that fit an advisor with {context_window} tokens.
function M.budget(context_window, tokens)
  local window = tonumber(context_window) or M.DEFAULT_CONTEXT
  local cap = math.max(math.min(window - M.RESERVE_TOKENS, tokens or math.huge), 8000)
  return math.floor(cap * M.CHARS_PER_TOKEN)
end

function M.word_count(s)
  local n = 0
  for _ in (s or ""):gmatch("%S+") do
    n = n + 1
  end
  return n
end

return M
