-- Ctrl+h/j/k/l moves between Neovim windows, and from Neovim's edge to the Haro pane on that side.
-- Haro leaves these keys to Neovim while it runs in the focused pane.
-- Outside Haro it maps nothing, so another plugin's mappings of these keys stay.
-- Load it from your config: dofile("<this file>")

local pane = vim.env.HARO_PANE_ID
if pane == nil or pane == "" then
  return
end

local server = vim.env.HARO_SERVER_BIN
if server == nil or server == "" then
  server = "haro-server"
end

local function navigate(key, direction)
  local before = vim.api.nvim_get_current_win()
  vim.cmd("wincmd " .. key)
  if vim.api.nvim_get_current_win() ~= before then
    return
  end
  vim.fn.jobstart({ server, "focus", direction, "--pane", pane })
end

for key, direction in pairs({ h = "left", j = "down", k = "up", l = "right" }) do
  vim.keymap.set("n", "<C-" .. key .. ">", function()
    navigate(key, direction)
  end, { silent = true, desc = "Window or Haro pane " .. direction })
end
