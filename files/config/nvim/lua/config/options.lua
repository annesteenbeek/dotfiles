-- Options are automatically loaded before lazy.nvim startup
-- Default options that are always set: https://github.com/LazyVim/LazyVim/blob/main/lua/lazyvim/config/options.lua
-- Add any additional options here

-- Clipboard over SSH/herdr: yanks go to the Mac's clipboard via OSC 52.
-- LazyVim turns clipboard sync off when SSH_CONNECTION is set, and herdr panes
-- don't always carry it, so set both explicitly on headless Linux (no X/Wayland).
-- Paste reads nvim's own register: OSC 52 reads are slow or blocked in most
-- terminals. To paste from the Mac, use Cmd+V (terminal paste).
if vim.fn.has("mac") == 0 and not vim.env.DISPLAY and not vim.env.WAYLAND_DISPLAY then
  vim.opt.clipboard = "unnamedplus"
  local osc52 = require("vim.ui.clipboard.osc52")
  local function paste()
    return { vim.fn.split(vim.fn.getreg(""), "\n"), vim.fn.getregtype("") }
  end
  vim.g.clipboard = {
    name = "OSC 52",
    copy = { ["+"] = osc52.copy("+"), ["*"] = osc52.copy("*") },
    paste = { ["+"] = paste, ["*"] = paste },
  }
end
