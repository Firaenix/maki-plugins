local M = {}

M.DEFAULT_STYLE = "icons"
M.DEFAULT_SEPARATOR = " · "
M.DEFAULT_TRUNCATE_PREFIX = "…"
M.DEFAULT_FULL_WIDTH = 120
M.DEFAULT_MEDIUM_WIDTH = 84
M.DEFAULT_COMPACT_WIDTH = 56
M.DEFAULT_COST_PRECISION = 2

M.ICONS = {
  build = "\u{eb6d}",
  plan = "\u{eab3}",
  bash = "\u{ea85}",
  paused = "\u{ead1}",
  branch = "\u{ea68}",
  thinking = "\u{ea61}",
  fast = "\u{f0e7}",
  workflow = "\u{ea77}",
  restricted = "\u{ea75}",
  yolo = "\u{ea6c}",
}

local function parse_csv_set(raw)
  local set = {}
  if type(raw) ~= "string" then
    return set
  end
  for token in raw:gmatch("[^,]+") do
    local trimmed = token:gsub("^%s+", ""):gsub("%s+$", ""):lower()
    if trimmed ~= "" then
      set[trimmed] = true
    end
  end
  return set
end

local function is_hidden(hidden, kind)
  if kind == "restricted" or kind == "yolo" then
    return false
  end
  return hidden[kind] == true
end

local function filter_items(items, hidden)
  local out = {}
  for _, item in ipairs(items) do
    local kind = type(item) == "table" and item.kind or item
    if type(kind) ~= "string" or not is_hidden(hidden, kind) then
      out[#out + 1] = item
    end
  end
  return out
end

local function mode_icons()
  return {
    build = M.ICONS.build,
    plan = M.ICONS.plan,
    bash = M.ICONS.bash,
  }
end

local function icon_tiers(cfg)
  local hidden = parse_csv_set(cfg.hide)
  local precision = cfg.cost_precision
  local strip_provider = cfg.strip_provider
  local full_w = cfg.full_width
  local med_w = cfg.medium_width
  local compact_w = cfg.compact_width

  return {
    {
      min_width = full_w,
      left = filter_items({
        { kind = "mode", icons = mode_icons(), format = "default" },
        { kind = "chat_name", style = "status_dim" },
        { kind = "auto_scroll", icon = M.ICONS.paused, format = "icon_only", style = "status_dim" },
      }, hidden),
      right = filter_items({
        {
          kind = "cwd",
          icon = M.ICONS.branch,
          format = "full",
          min_width = 10,
          style = "status_dim",
        },
        {
          kind = "model",
          strip_provider = strip_provider,
          min_width = 8,
          style = "status_dim",
        },
        { kind = "thinking", icon = M.ICONS.thinking, format = "short", style = "status_dim" },
        { kind = "fast", icon = M.ICONS.fast, format = "icon_only", style = "status_dim" },
        { kind = "workflow", icon = M.ICONS.workflow, format = "icon_only", style = "status_dim" },
        {
          kind = "restricted",
          icon = M.ICONS.restricted,
          format = "icon_only",
          style = "status_dim",
        },
        { kind = "plugins" },
        { kind = "yolo", icon = M.ICONS.yolo, format = "icon_only" },
        { kind = "context", format = "short" },
        { kind = "cost", precision = precision },
        { kind = "subsidy", format = "short", precision = precision, style = "status_dim" },
        { kind = "global_cost", precision = precision },
      }, hidden),
    },
    {
      min_width = med_w,
      left = filter_items({
        { kind = "mode", icons = mode_icons(), format = "icon_only" },
        { kind = "chat_name", max_width = 14, style = "status_dim" },
        { kind = "auto_scroll", icon = M.ICONS.paused, format = "icon_only", style = "status_dim" },
      }, hidden),
      right = filter_items({
        {
          kind = "cwd",
          icon = M.ICONS.branch,
          format = "short",
          min_width = 8,
          style = "status_dim",
        },
        {
          kind = "model",
          strip_provider = strip_provider,
          min_width = 8,
          style = "status_dim",
        },
        { kind = "thinking", icon = M.ICONS.thinking, format = "short", style = "status_dim" },
        { kind = "fast", icon = M.ICONS.fast, format = "icon_only", style = "status_dim" },
        { kind = "workflow", icon = M.ICONS.workflow, format = "icon_only", style = "status_dim" },
        {
          kind = "restricted",
          icon = M.ICONS.restricted,
          format = "icon_only",
          style = "status_dim",
        },
        { kind = "plugins" },
        { kind = "yolo", icon = M.ICONS.yolo, format = "icon_only" },
        { kind = "context", format = "percent" },
        { kind = "cost", precision = precision },
      }, hidden),
    },
    {
      min_width = compact_w,
      left = filter_items({
        { kind = "mode", icons = mode_icons(), format = "icon_only" },
        { kind = "auto_scroll", icon = M.ICONS.paused, format = "icon_only", style = "status_dim" },
      }, hidden),
      right = filter_items({
        {
          kind = "model",
          strip_provider = strip_provider,
          min_width = 8,
          style = "status_dim",
        },
        { kind = "thinking", icon = M.ICONS.thinking, format = "icon_only", style = "status_dim" },
        { kind = "fast", icon = M.ICONS.fast, format = "icon_only", style = "status_dim" },
        { kind = "workflow", icon = M.ICONS.workflow, format = "icon_only", style = "status_dim" },
        {
          kind = "restricted",
          icon = M.ICONS.restricted,
          format = "icon_only",
          style = "status_dim",
        },
        { kind = "yolo", icon = M.ICONS.yolo, format = "icon_only" },
        { kind = "context", format = "percent" },
        { kind = "cost", precision = precision },
      }, hidden),
    },
    {
      min_width = 0,
      left = filter_items({
        { kind = "mode", icons = mode_icons(), format = "icon_only" },
        { kind = "auto_scroll", icon = M.ICONS.paused, format = "icon_only", style = "status_dim" },
      }, hidden),
      right = filter_items({
        {
          kind = "restricted",
          icon = M.ICONS.restricted,
          format = "icon_only",
          style = "status_dim",
        },
        { kind = "yolo", icon = M.ICONS.yolo, format = "icon_only" },
        { kind = "context", format = "percent" },
      }, hidden),
    },
  }
end

local function minimal_tiers(cfg)
  local hidden = parse_csv_set(cfg.hide)
  local precision = cfg.cost_precision
  local strip_provider = cfg.strip_provider

  return {
    {
      min_width = cfg.compact_width,
      left = filter_items({
        { kind = "mode", icons = mode_icons(), format = "icon_only" },
        { kind = "auto_scroll", icon = M.ICONS.paused, format = "icon_only", style = "status_dim" },
      }, hidden),
      right = filter_items({
        {
          kind = "model",
          strip_provider = strip_provider,
          min_width = 8,
          style = "status_dim",
        },
        {
          kind = "restricted",
          icon = M.ICONS.restricted,
          format = "icon_only",
          style = "status_dim",
        },
        { kind = "yolo", icon = M.ICONS.yolo, format = "icon_only" },
        { kind = "context", format = "percent" },
        { kind = "cost", precision = precision },
      }, hidden),
    },
    {
      min_width = 0,
      left = filter_items({
        { kind = "mode", icons = mode_icons(), format = "icon_only" },
      }, hidden),
      right = filter_items({
        {
          kind = "restricted",
          icon = M.ICONS.restricted,
          format = "icon_only",
          style = "status_dim",
        },
        { kind = "yolo", icon = M.ICONS.yolo, format = "icon_only" },
        { kind = "context", format = "percent" },
      }, hidden),
    },
  }
end

function M.normalize_options(opts)
  opts = opts or {}
  local style = type(opts.status_bar_style) == "string" and opts.status_bar_style:lower()
    or M.DEFAULT_STYLE
  if style ~= "icons" and style ~= "minimal" and style ~= "text" and style ~= "off" then
    style = M.DEFAULT_STYLE
  end

  local precision = tonumber(opts.status_bar_cost_precision)
  if not precision then
    precision = M.DEFAULT_COST_PRECISION
  end
  precision = math.max(0, math.min(4, math.floor(precision)))

  local full_w = tonumber(opts.status_bar_full_width) or M.DEFAULT_FULL_WIDTH
  local med_w = tonumber(opts.status_bar_medium_width) or M.DEFAULT_MEDIUM_WIDTH
  local compact_w = tonumber(opts.status_bar_compact_width) or M.DEFAULT_COMPACT_WIDTH

  local strip_provider = opts.status_bar_strip_provider
  if strip_provider == nil then
    strip_provider = true
  end

  return {
    style = style,
    separator = type(opts.status_bar_separator) == "string" and opts.status_bar_separator
      or M.DEFAULT_SEPARATOR,
    truncate_prefix = type(opts.status_bar_truncate_prefix) == "string"
        and opts.status_bar_truncate_prefix
      or M.DEFAULT_TRUNCATE_PREFIX,
    hide = type(opts.status_bar_hide) == "string" and opts.status_bar_hide or "",
    full_width = math.max(0, math.floor(full_w)),
    medium_width = math.max(0, math.floor(med_w)),
    compact_width = math.max(0, math.floor(compact_w)),
    cost_precision = precision,
    strip_provider = strip_provider == true,
  }
end

function M.build_layout(opts)
  local cfg = M.normalize_options(opts)
  if cfg.style == "text" or cfg.style == "off" then
    return nil, cfg
  end

  local tiers = cfg.style == "minimal" and minimal_tiers(cfg) or icon_tiers(cfg)
  return {
    separator = cfg.separator,
    truncate_prefix = cfg.truncate_prefix,
    tiers = tiers,
  },
    cfg
end

function M.parse_style_arg(raw)
  local trimmed = (raw or ""):gsub("^%s+", ""):gsub("%s+$", ""):lower()
  if trimmed == "" then
    return nil
  end
  if trimmed == "icons" or trimmed == "minimal" or trimmed == "text" or trimmed == "off" then
    return trimmed
  end
  return nil, "unknown style '" .. trimmed .. "' (expected icons, minimal, or text)"
end

return M
