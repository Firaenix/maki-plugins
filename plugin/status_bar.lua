local Core = require("status_bar_core")

local okOpts, rawOpts = pcall(maki.api.register_options, {
  status_bar_style = {
    default = Core.DEFAULT_STYLE,
    desc = "Status bar preset: icons, minimal, or text (restores built-in bar).",
  },
  status_bar_separator = {
    default = Core.DEFAULT_SEPARATOR,
    desc = "Separator drawn between status bar items.",
  },
  status_bar_truncate_prefix = {
    default = Core.DEFAULT_TRUNCATE_PREFIX,
    desc = "Prefix shown when a flexible status bar item is truncated.",
  },
  status_bar_hide = {
    default = "",
    desc = "Comma-separated built-in segment kinds to omit from the plugin status bar.",
  },
  status_bar_full_width = {
    default = Core.DEFAULT_FULL_WIDTH,
    min = 0,
    desc = "Minimum terminal width for the full status bar tier.",
  },
  status_bar_medium_width = {
    default = Core.DEFAULT_MEDIUM_WIDTH,
    min = 0,
    desc = "Minimum terminal width for the medium status bar tier.",
  },
  status_bar_compact_width = {
    default = Core.DEFAULT_COMPACT_WIDTH,
    min = 0,
    desc = "Minimum terminal width for the compact status bar tier.",
  },
  status_bar_cost_precision = {
    default = Core.DEFAULT_COST_PRECISION,
    min = 0,
    desc = "Decimal places for cost figures (0 to 4).",
  },
  status_bar_strip_provider = {
    default = true,
    desc = "Strip provider prefix from the model identifier in the status bar.",
  },
})

if not okOpts then
  maki.log.warn("status_bar: register_options failed: " .. tostring(rawOpts))
  rawOpts = {}
end

local currentOpts = {}
for k, v in pairs(rawOpts) do
  currentOpts[k] = v
end

local function apply()
  if type(maki.ui.status_bar) ~= "function" then
    return false, "maki.ui.status_bar is unavailable in this maki build"
  end
  local layout, cfg = Core.build_layout(currentOpts)
  local ok, err = pcall(maki.ui.status_bar, layout)
  if not ok then
    maki.log.warn("status_bar: failed to apply layout: " .. tostring(err))
    return false, tostring(err)
  end
  return true, cfg
end

apply()

maki.api.register_command({
  name = "/status-bar",
  description = "Switch or inspect the plugin status bar preset (icons | minimal | text)",
  handler = function(args)
    local arg = type(args) == "table" and (args.args or args[1] or "") or tostring(args or "")
    local style, err = Core.parse_style_arg(arg)
    if err then
      maki.notify("status-bar: " .. err, "warn")
      return
    end
    if not style then
      local cfg = Core.normalize_options(currentOpts)
      maki.notify(
        string.format(
          "status-bar: style=%s sep=%q tiers=%d/%d/%d/0",
          cfg.style,
          cfg.separator,
          cfg.full_width,
          cfg.medium_width,
          cfg.compact_width
        ),
        "info"
      )
      return
    end
    currentOpts.status_bar_style = style
    local ok, res = apply()
    if not ok then
      maki.notify("status-bar: " .. tostring(res), "warn")
      return
    end
    maki.notify("status-bar: " .. res.style, "info")
  end,
})
