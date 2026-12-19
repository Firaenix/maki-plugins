local th = require("./th")
local Core = require("../lua/titler_core")
local case, eq, same = th.case, th.eq, th.same

local Q = "how to get maki to name its sessions and have panes update their names in rex etc"

case("maki's own titles count as auto, named and renamed ones do not", function()
  eq(Core.is_auto_title("", Q), true)
  eq(Core.is_auto_title("New session", nil), true)
  eq(Core.is_auto_title("how to get maki to name its sessions and have panes update…", Q), true)
  eq(Core.is_auto_title("short q", " short\n q "), true)
  eq(Core.is_auto_title("rex-pane-naming", Q), false)
  eq(Core.is_auto_title("how", Q), false)
  eq(Core.is_auto_title("anything", nil), false)
end)

case("slug keeps at most four lowercase words", function()
  eq(Core.slug("Rex Pane Naming."), "rex-pane-naming")
  eq(Core.slug("maki session titles for rex panes"), "maki-session-titles-for")
  eq(Core.slug("  "), nil)
end)

case("parse_reply reads session and tab lines, else the first line", function()
  same(Core.parse_reply("session: rex pane naming\ntab: maki rex labels"), {
    session = "rex-pane-naming",
    tab = "maki-rex-labels",
  })
  same(Core.parse_reply("**Tab**: dotfiles cleanup"), { tab = "dotfiles-cleanup" })
  same(Core.parse_reply("\n Rex Pane Naming\nmore"), { session = "rex-pane-naming" })
  same(Core.parse_reply(""), {})
end)

case("user_texts skips observations and hidden nudges", function()
  local function msg(role, text, extra)
    local m = { role = role, kind = "turn", content = { { type = "text", text = text } } }
    for k, v in pairs(extra or {}) do
      m[k] = v
    end
    return m
  end
  local first, latest = Core.user_texts({
    msg("user", "first ask"),
    msg("assistant", "reply"),
    msg("user", "report", { kind = "observation" }),
    msg("user", "nudge", { display_text = "" }),
    msg("user", "second ask"),
  })
  eq(first, "first ask")
  eq(latest, "second ask")
  eq(Core.user_texts({}), nil)
end)

case("pane_label prefers agent status, then command, then idle directory", function()
  eq(
    Core.pane_label({ status = { app = "maki", title = "rex-pane-naming" } }),
    "maki · rex-pane-naming"
  )
  eq(Core.pane_label({ status = { app = "claude" } }), "claude")
  eq(Core.pane_label({ title = "cargo test -p foo" }), "cargo test -p foo")
  eq(Core.pane_label({ title = "firaenix@roark:~/.dotfiles" }), "~/.dotfiles")
  eq(Core.pane_label({ title = "", cwd = "/Users/x/proj/" }), "proj")
  eq(Core.pane_label({ process = "/bin/sleep", cwd = "/Users/x/proj" }), "sleep")
  eq(Core.pane_label({ process = "-zsh", cwd = "/Users/x/proj" }), "proj")
  eq(Core.pane_label({ process = "zsh" }), "zsh")
  eq(Core.program_name("-zsh"), "zsh")
  eq(Core.program_name(""), nil)
  local long = Core.pane_label({ status = { app = "maki", title = string.rep("é", 40) } })
  eq(#long <= Core.MAX_PANE_LABEL + 3, true)
  eq(long:sub(-3), "…")
end)

case("default labels may be replaced, hand-set ones may not", function()
  eq(Core.is_default_pane_label("shell", nil), true)
  eq(Core.is_default_pane_label("mine", "mine"), true)
  eq(Core.is_default_pane_label("logs", nil), false)
  eq(Core.is_default_tab_label("Window 1db2611f", nil), true)
  eq(Core.is_default_tab_label("MCP Skill Scanner", nil), false)
end)

case("build_prompt lists the chat and every pane", function()
  local p = Core.build_prompt("first", "latest", {
    { self = true, status = { app = "maki", title = "old" }, cwd = "/d" },
    { title = "cargo test" },
  }, "Window 1")
  eq(p:find("First message of this chat:\nfirst", 1, true) ~= nil, true)
  eq(p:find("Latest message:\nlatest", 1, true) ~= nil, true)
  eq(p:find('(now labelled "Window 1")', 1, true) ~= nil, true)
  eq(p:find("- this chat; maki: old; in /d", 1, true) ~= nil, true)
  eq(p:find("- cargo test", 1, true) ~= nil, true)
  eq(Core.build_prompt("same", "same", nil):find("Latest", 1, true), nil)
end)

th.report()
