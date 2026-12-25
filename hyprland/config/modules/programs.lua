-- Keep shell quoting in one place for paths used by command keybindings.
local function quote(value)
    return "'" .. value:gsub("'", "'\\''") .. "'"
end
local configHome = os.getenv("XDG_CONFIG_HOME") or (os.getenv("HOME") .. "/.config")
local bin = configHome .. "/hypr/bin"
local helper = quote(bin .. "/dotfiles-desktop") .. " desktop"
return {
    bin = bin,
    terminal = "uwsm app -- ptyxis --new-window",
    fileManager = "uwsm app -- nautilus --new-window",
    menu = helper .. " launcher",
    helper = helper,
    capture = quote(bin .. "/dotfiles-desktop") .. " capture",
}
