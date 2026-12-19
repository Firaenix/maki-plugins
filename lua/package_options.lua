-- Maki allows one register_options call per package and validates the whole
-- plugins["maki-plugins"] table against that single call, so a second call from
-- another entry file rejects the first one's options and fails the load. Every
-- option this package accepts is therefore declared here, once, and each plugin
-- reads the merged result through get().

local RemoteCore = require("remote_core")
local StatusBarCore = require("status_bar_core")

local M = {}

local resolved = nil

local function specs()
  return {
    remote_commands_allow = {
      default = RemoteCore.DEFAULT_COMMANDS_ALLOW,
      desc = "Comma-separated slash commands (no /) a maki-hub may list and run here.",
    },
    status_bar_style = {
      default = StatusBarCore.DEFAULT_STYLE,
      desc = "Status bar preset: icons, minimal, or text (restores the built-in bar).",
    },
    status_bar_separator = {
      default = StatusBarCore.DEFAULT_SEPARATOR,
      desc = "Separator drawn between status bar items.",
    },
    status_bar_truncate_prefix = {
      default = StatusBarCore.DEFAULT_TRUNCATE_PREFIX,
      desc = "Prefix shown when a flexible status bar item is truncated.",
    },
    status_bar_hide = {
      default = "",
      desc = "Comma-separated built-in segment kinds to omit from the plugin status bar.",
    },
    status_bar_full_width = {
      default = StatusBarCore.DEFAULT_FULL_WIDTH,
      min = 0,
      desc = "Minimum terminal width for the full status bar tier.",
    },
    status_bar_medium_width = {
      default = StatusBarCore.DEFAULT_MEDIUM_WIDTH,
      min = 0,
      desc = "Minimum terminal width for the medium status bar tier.",
    },
    status_bar_compact_width = {
      default = StatusBarCore.DEFAULT_COMPACT_WIDTH,
      min = 0,
      desc = "Minimum terminal width for the compact status bar tier.",
    },
    status_bar_cost_precision = {
      default = StatusBarCore.DEFAULT_COST_PRECISION,
      min = 0,
      desc = "Decimal places for cost figures (0 to 4).",
    },
    status_bar_strip_provider = {
      default = true,
      desc = "Strip the provider prefix from the model identifier in the status bar.",
    },
  }
end

-- Never nil: a rejected declaration leaves every plugin on its defaults rather
-- than taking the package down with it.
function M.get()
  if resolved then
    return resolved
  end
  local ok, opts = pcall(maki.api.register_options, specs())
  if not ok then
    maki.log.warn("package_options: register_options failed: " .. tostring(opts))
    opts = {}
  end
  resolved = opts
  return resolved
end

return M
