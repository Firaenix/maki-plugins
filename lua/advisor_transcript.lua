-- Transcript rendering for the advisor plugin, and what each call sends to an
-- advisor session (prepare). No maki calls, so tests/advisor_spec.lua
-- runs it under plain luau.

local M = {}

M.RESULT_BYTES = 4096
M.INPUT_BYTES = 2048

-- Head and tail of {s}, so both a command's start and its final error survive.
function M.clip(s, limit)
  if #s <= limit then
    return s
  end
  local head = math.floor(limit * 0.6)
  local tail = limit - head
  return s:sub(1, head)
    .. string.format("\n[… %d bytes clipped …]\n", #s - limit)
    .. s:sub(#s - tail + 1)
end

local function result_text(content)
  if type(content) == "string" then
    return content
  end
  if type(content) ~= "table" then
    return ""
  end
  local parts = {}
  for _, b in ipairs(content) do
    if type(b) == "table" then
      if b.type == "text" then
        parts[#parts + 1] = b.text or ""
      elseif b.type == "image" then
        parts[#parts + 1] = "[image]"
      end
    elseif type(b) == "string" then
      parts[#parts + 1] = b
    end
  end
  return table.concat(parts, "\n")
end

local function encoded(encode, v)
  local ok, s = pcall(encode, v)
  return ok and s or "?"
end

-- One message as text, or nil when nothing in it is worth sending. {names}
-- maps tool_use ids to tool names so a result says which call it answers.
-- {opts.own_advice} = "ref" stands in for the advisor's own earlier results,
-- which an ongoing advisor session already holds.
function M.render_message(msg, opts, names)
  local encode = opts.encode or tostring
  if msg.kind == "context_update" then
    return "## context update\n" .. encoded(encode, msg.facts or {})
  end
  local content = msg.content
  if type(content) == "string" then
    content = { { type = "text", text = content } }
  end
  local out = {}
  local label = msg.role == "assistant" and "executor" or "user"
  if msg.kind == "observation" then
    label = "observation"
  end
  for _, b in ipairs(content or {}) do
    if b.type == "text" and b.text and b.text ~= "" then
      out[#out + 1] = b.text
    elseif b.type == "tool_use" then
      names[b.id or ""] = b.name
      local input = M.clip(encoded(encode, b.input or {}), opts.input_bytes or M.INPUT_BYTES)
      out[#out + 1] = string.format("[tool call %s] %s", tostring(b.name), input)
    elseif b.type == "tool_result" then
      label = msg.role == "user" and "tool results" or label
      local name = names[b.tool_use_id or ""] or "tool"
      local body
      if name == "advisor" and opts.own_advice == "ref" then
        body = "(your advice, above)"
      else
        body = M.clip(result_text(b.content), opts.result_bytes or M.RESULT_BYTES)
      end
      out[#out + 1] =
        string.format("[result of %s%s]\n%s", tostring(name), b.is_error and ", error" or "", body)
    elseif b.type == "image" then
      out[#out + 1] = "[image]"
    end
  end
  if #out == 0 then
    return nil
  end
  return "## " .. label .. "\n" .. table.concat(out, "\n\n")
end

local function is_task(msg)
  if msg.role ~= "user" or (msg.kind and msg.kind ~= "turn") then
    return false
  end
  if type(msg.content) == "string" then
    return true
  end
  for _, b in ipairs(type(msg.content) == "table" and msg.content or {}) do
    if b.type == "text" then
      return true
    end
  end
  return false
end

-- Rendered messages from index {from} on, as { text, task } entries.
function M.render_parts(messages, from, opts, names)
  local parts = {}
  local seen_task = false
  for i = from or 1, #(messages or {}) do
    local msg = messages[i]
    local text = M.render_message(msg, opts, names)
    if text then
      local task = not seen_task and is_task(msg)
      seen_task = seen_task or task
      parts[#parts + 1] = { text = text, task = task }
    end
  end
  return parts
end

-- {parts} joined within {budget} chars. Over budget, keeps the newest
-- messages, plus the first user request when {keep_task}, and says how many
-- it left out.
function M.fit(parts, budget, keep_task)
  budget = budget or math.huge
  local total = 0
  for _, p in ipairs(parts) do
    total = total + #p.text + 2
  end
  local texts = {}
  if total <= budget then
    for i, p in ipairs(parts) do
      texts[i] = p.text
    end
    return table.concat(texts, "\n\n"), 0
  end
  local task_at = 0
  if keep_task then
    for i, p in ipairs(parts) do
      if p.task then
        task_at = i
        break
      end
    end
  end
  local used = task_at > 0 and (#parts[task_at].text + 2) or 0
  local first_kept = #parts + 1
  for i = #parts, task_at + 1, -1 do
    if used + #parts[i].text + 2 > budget then
      break
    end
    used = used + #parts[i].text + 2
    first_kept = i
  end
  if task_at > 0 then
    texts[#texts + 1] = parts[task_at].text
  end
  local omitted = first_kept - task_at - 1
  if omitted > 0 then
    texts[#texts + 1] = string.format("[… %d earlier messages omitted …]", omitted)
  end
  for i = first_kept, #parts do
    texts[#texts + 1] = parts[i].text
  end
  return table.concat(texts, "\n\n"), omitted
end

function M.render_transcript(messages, opts)
  opts = opts or {}
  local parts = M.render_parts(messages, 1, opts, {})
  return M.fit(parts, opts.budget, true)
end

-- Stands for the message a call ended on, to spot a transcript that changed
-- underneath the advisor session (compaction, rewind). Carries the tool call
-- ids: two advisor calls render the same text, so after a compaction a later
-- call could otherwise pass for the one the session last saw.
function M.fingerprint(msg, opts)
  if not msg then
    return ""
  end
  local ids = {}
  for _, b in ipairs(type(msg.content) == "table" and msg.content or {}) do
    if type(b) == "table" and (b.id or b.tool_use_id) then
      ids[#ids + 1] = tostring(b.id or b.tool_use_id)
    end
  end
  local text = M.render_message(msg, { encode = opts.encode, own_advice = "ref" }, {}) or ""
  return table.concat(ids, ",") .. "\n" .. text
end

local function copy(t)
  local out = {}
  for k, v in pairs(t or {}) do
    out[k] = v
  end
  return out
end

-- What this call sends. {chat} is the chat's advisor session state
-- ({ sent, fp, chars, names }, nil before the first call). Returns a plan
-- whose `mode` is:
-- - "delta": only the messages since the last call, while the session still
--   matches the transcript and has room;
-- - "resync": the transcript shrank or changed underneath the session
--   (compaction, rewind), so the whole current view goes into the same
--   session, which keeps its memory of the work and its own advice;
-- - "fresh": a new session with the whole (fitted) transcript.
-- opts: encode, result_bytes, input_bytes, send_budget, session_budget.
function M.prepare(chat, messages, opts)
  local n = #messages
  local session_budget = opts.session_budget or math.huge
  local reason
  if not chat or not chat.sent then
    reason = "first call"
  elseif n < chat.sent then
    reason = "transcript shrank"
  elseif M.fingerprint(messages[chat.sent], opts) ~= chat.fp then
    reason = "transcript changed"
  else
    local names = copy(chat.names)
    local delta_opts = copy(opts)
    delta_opts.own_advice = "ref"
    local parts = M.render_parts(messages, chat.sent + 1, delta_opts, names)
    local text, omitted = M.fit(parts, opts.send_budget, false)
    if chat.chars + #text <= session_budget then
      return {
        mode = "delta",
        fresh = false,
        text = text,
        omitted = omitted,
        state = {
          sent = n,
          fp = M.fingerprint(messages[n], opts),
          chars = chat.chars + #text,
          names = names,
        },
      }
    end
    reason = "advisor session full"
  end
  local resync = chat and chat.sent and reason ~= "advisor session full"
  local names = {}
  local full_opts = copy(opts)
  full_opts.own_advice = resync and "ref" or nil
  local parts = M.render_parts(messages, 1, full_opts, names)
  local text, omitted = M.fit(parts, opts.send_budget, true)
  if resync and chat.chars + #text <= session_budget then
    return {
      mode = "resync",
      fresh = false,
      reason = reason,
      text = text,
      omitted = omitted,
      state = {
        sent = n,
        fp = M.fingerprint(messages[n], opts),
        chars = chat.chars + #text,
        names = names,
      },
    }
  end
  if resync then
    -- No room to resync: start over, this time with the advice in full.
    reason = reason .. ", advisor session full"
    names = {}
    parts = M.render_parts(messages, 1, opts, names)
    text, omitted = M.fit(parts, opts.send_budget, true)
  end
  return {
    mode = "fresh",
    fresh = true,
    reason = reason,
    text = text,
    omitted = omitted,
    state = { sent = n, fp = M.fingerprint(messages[n], opts), chars = #text, names = names },
  }
end

return M
