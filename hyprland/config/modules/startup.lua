-- UWSM manages the graphical session and its activation environment.
-- Services belong to graphical-session.target and stop when the session ends.
-- Start only at login; the install helper reconciles services after a reload.
hl.env("XCURSOR_SIZE", "24")
hl.env("HYPRCURSOR_SIZE", "24")
-- Hyprland runs hyprland-dialog from PATH; the entry in bin asks in the pill.
local bin, path = require("modules.programs").bin .. ":", os.getenv("PATH")
if path:sub(1, #bin) ~= bin then hl.env("PATH", bin .. path) end
hl.on("hyprland.start", function()
    hl.exec_cmd(require("modules.programs").helper .. " session-start")
end)
