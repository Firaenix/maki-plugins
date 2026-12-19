local th = require("./th")
local Core = require("../lua/status_bar_core")
local case, eq, same = th.case, th.eq, th.same

local function kinds_of(items)
  local out = {}
  for _, item in ipairs(items) do
    out[#out + 1] = type(item) == "table" and item.kind or item
  end
  return out
end

local function has_kind(items, target)
  for _, item in ipairs(items) do
    local kind = type(item) == "table" and item.kind or item
    if kind == target then
      return true
    end
  end
  return false
end

case("default icons preset emits four responsive tiers with safety badges in every tier", function()
  local layout, cfg = Core.build_layout({})
  eq(cfg.style, "icons")
  eq(layout.separator, Core.DEFAULT_SEPARATOR)
  eq(layout.truncate_prefix, Core.DEFAULT_TRUNCATE_PREFIX)
  eq(#layout.tiers, 4)
  eq(layout.tiers[1].min_width, Core.DEFAULT_FULL_WIDTH)
  eq(layout.tiers[2].min_width, Core.DEFAULT_MEDIUM_WIDTH)
  eq(layout.tiers[3].min_width, Core.DEFAULT_COMPACT_WIDTH)
  eq(layout.tiers[4].min_width, 0)

  for _, tier in ipairs(layout.tiers) do
    eq(has_kind(tier.right, "restricted"), true)
    eq(has_kind(tier.right, "yolo"), true)
    eq(has_kind(tier.right, "context"), true)
  end

  eq(has_kind(layout.tiers[1].right, "subsidy"), true)
  eq(has_kind(layout.tiers[1].right, "global_cost"), true)
  eq(has_kind(layout.tiers[2].right, "subsidy"), false)
  eq(has_kind(layout.tiers[3].right, "cwd"), false)
  eq(has_kind(layout.tiers[4].right, "model"), false)
end)

case("text and off presets return nil to restore the built-in bar", function()
  local textLayout, textCfg = Core.build_layout({ status_bar_style = "text" })
  eq(textLayout, nil)
  eq(textCfg.style, "text")

  local offLayout, offCfg = Core.build_layout({ status_bar_style = "off" })
  eq(offLayout, nil)
  eq(offCfg.style, "off")
end)

case("minimal preset emits two sparse tiers", function()
  local layout, cfg = Core.build_layout({ status_bar_style = "minimal" })
  eq(cfg.style, "minimal")
  eq(#layout.tiers, 2)
  same(kinds_of(layout.tiers[1].right), { "model", "restricted", "yolo", "context", "cost" })
  same(kinds_of(layout.tiers[2].right), { "restricted", "yolo", "context" })
end)

case("hide option omits optional segments but never removes restricted or yolo", function()
  local layout = Core.build_layout({
    status_bar_hide = "cwd, subsidy, global_cost, restricted, yolo",
  })
  for _, tier in ipairs(layout.tiers) do
    eq(has_kind(tier.right, "cwd"), false)
    eq(has_kind(tier.right, "subsidy"), false)
    eq(has_kind(tier.right, "global_cost"), false)
    eq(has_kind(tier.right, "restricted"), true)
    eq(has_kind(tier.right, "yolo"), true)
  end
end)

case("custom separator, widths, precision, and strip_provider propagate", function()
  local layout = Core.build_layout({
    status_bar_separator = " | ",
    status_bar_truncate_prefix = "..",
    status_bar_full_width = 140,
    status_bar_medium_width = 96,
    status_bar_compact_width = 64,
    status_bar_cost_precision = 3,
    status_bar_strip_provider = false,
  })
  eq(layout.separator, " | ")
  eq(layout.truncate_prefix, "..")
  eq(layout.tiers[1].min_width, 140)
  eq(layout.tiers[2].min_width, 96)
  eq(layout.tiers[3].min_width, 64)

  local foundModel, foundCost = nil, nil
  for _, item in ipairs(layout.tiers[1].right) do
    if item.kind == "model" then
      foundModel = item
    elseif item.kind == "cost" then
      foundCost = item
    end
  end
  eq(foundModel.strip_provider, false)
  eq(foundCost.precision, 3)
end)

case("parse_style_arg validates preset names", function()
  local s1, e1 = Core.parse_style_arg("  MINIMAL ")
  eq(s1, "minimal")
  eq(e1, nil)

  local s2, e2 = Core.parse_style_arg("")
  eq(s2, nil)
  eq(e2, nil)

  local s3, e3 = Core.parse_style_arg("bogus")
  eq(s3, nil)
  eq(type(e3), "string")
end)

th.report()
