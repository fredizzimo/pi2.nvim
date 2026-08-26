--- Decorative full-editor backdrop for Zen mode.

---@class pi.ChatBackdropView
---@field _buf integer
---@field _win integer?
local BackdropView = {}
BackdropView.__index = BackdropView

local Window = require("pi.ui.chat.window")

---@return pi.ChatBackdropView
function BackdropView.new()
    local self = setmetatable({}, BackdropView)
    self._buf = vim.api.nvim_create_buf(false, true)
    vim.bo[self._buf].buftype = "nofile"
    vim.bo[self._buf].bufhidden = "hide"
    self._win = nil
    return self
end

---@param row integer
---@param width integer
---@param height integer
function BackdropView:open(row, width, height)
    self._win = Window.open(self._buf, {
        mode = "float",
        profile = "backdrop",
        row = row,
        col = 0,
        width = width,
        height = height,
        border = "none",
        config = { zindex = 40, focusable = false },
        window_options = { winhighlight = "NormalFloat:PiZenBackdrop" },
    })
end

---@param row integer
---@param width integer
---@param height integer
function BackdropView:set_geometry(row, width, height)
    if self._win and vim.api.nvim_win_is_valid(self._win) then
        vim.api.nvim_win_set_config(self._win, {
            relative = "editor",
            row = row,
            col = 0,
            width = width,
            height = height,
        })
    end
end

function BackdropView:close()
    local win = self._win
    self._win = nil
    if win and vim.api.nvim_win_is_valid(win) then
        vim.api.nvim_win_close(win, true)
    end
end

function BackdropView:destroy()
    self:close()
    if vim.api.nvim_buf_is_valid(self._buf) then
        vim.api.nvim_buf_delete(self._buf, { force = true })
    end
end

return BackdropView
