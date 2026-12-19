local Core = require("status_bar_core")

local currentOpts = {}
for k, v in pairs(require("package_options").get()) do
  currentOpts[k] = v
end

local unavailable = false

local function apply()
  if type(maki.ui.status_bar) ~= "function" then
    if not unavailable then
      unavailable = true
      maki.log.warn("status_bar: maki.ui.status_bar is unavailable in this maki build")
    end
    return false, "maki.ui.status_bar is unavailable in this maki build"
  end
  local layout, cfg = Core.build_layout(currentOpts)
  local ok, err = pcall(maki.ui.status_bar, layout)
  if not ok then
    maki.log.warn("status_bar: failed to apply layout: " .. tostring(err))
    return false, tostring(err)
  end
  maki.log.info(
    string.format(
      "status_bar: applied %s layout, %d tiers, separator %q",
      cfg.style,
      layout and #layout.tiers or 0,
      cfg.separator
    )
  )
  return true, cfg
end

apply()

maki.api.register_command({
  name = "/status-bar",
  description = "Switch or inspect the plugin status bar preset (icons | minimal | text)",
  nargs = "?",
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
