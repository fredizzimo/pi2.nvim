---@class pi.ChatAttachmentsView
---@field _attachments pi.ChatAttachments
---@field _win integer?
---@field _on_change fun()?
local AttachmentsView = {}
AttachmentsView.__index = AttachmentsView

local Config = require("pi.config")
local Ft = require("pi.filetypes")
local Highlights = require("pi.ui.highlights")

--- Low z-index so other floats naturally sit on top.
local FLOAT_ZINDEX = 10

-- Capture editor options to inherit in π windows.
local editor_foldcolumn = vim.wo.foldcolumn

---@param attachments pi.ChatAttachments
---@return pi.ChatAttachmentsView
function AttachmentsView.new(attachments)
    local self = setmetatable({}, AttachmentsView)
    self._attachments = attachments
    self._win = nil
    self._on_change = nil
    attachments:add_view(self)

    local buf = attachments:buf()
    vim.keymap.set("n", "dd", function()
        require("pi").remove_attachment()
    end, { buffer = buf, desc = "Remove π attachment" })
    vim.keymap.set("n", "x", function()
        require("pi").remove_attachment()
    end, { buffer = buf, desc = "Remove π attachment" })
    vim.bo[buf].filetype = Ft.attachments

    return self
end

---@return integer?
function AttachmentsView:_valid_win()
    if self._win and vim.api.nvim_win_is_valid(self._win) then
        return self._win
    end
    return nil
end

--- Remove the attachment on this view's cursor row.
function AttachmentsView:remove_under_cursor()
    local win = self:_valid_win()
    if not win then
        return
    end
    local row = vim.api.nvim_win_get_cursor(win)[1]
    self._attachments:remove(row)
end

---@return integer
function AttachmentsView:count()
    return self._attachments:count()
end

---@return boolean
function AttachmentsView:is_visible()
    return self:_valid_win() ~= nil
end

---@param win integer?
---@return boolean
function AttachmentsView:owns_win(win)
    return win ~= nil and self._win == win
end

function AttachmentsView:focus()
    local win = self:_valid_win()
    if win then
        vim.api.nvim_set_current_win(win)
    end
end

---@param after_win integer
function AttachmentsView:open_side(after_win)
    local prev_win = vim.api.nvim_get_current_win()
    vim.api.nvim_set_current_win(after_win)
    vim.cmd("belowright " .. self:count() .. "split")
    self._win = vim.api.nvim_get_current_win()
    vim.api.nvim_win_set_buf(self._win, self._attachments:buf())
    vim.wo[self._win].winfixheight = true
    vim.wo[self._win].winfixwidth = true
    vim.wo[self._win].signcolumn = "no"
    vim.wo[self._win].foldcolumn = editor_foldcolumn
    vim.wo[self._win].winfixbuf = true
    vim.wo[self._win].wrap = false
    vim.wo[self._win].concealcursor = "nvic"
    vim.wo[self._win].number = false
    vim.wo[self._win].relativenumber = false
    vim.wo[self._win].cursorline = false
    vim.api.nvim_set_current_win(prev_win)
end

---@param col integer
---@param row integer
---@param width integer
---@param border string|string[]
function AttachmentsView:open_float(col, row, width, border)
    local max_height = vim.o.lines - vim.o.cmdheight - 1 - row - 2
    if max_height < 1 then
        return
    end
    self._win = vim.api.nvim_open_win(self._attachments:buf(), false, {
        relative = "editor",
        width = width,
        height = math.min(self:count(), max_height),
        col = col,
        row = row,
        style = "minimal",
        border = border,
        zindex = FLOAT_ZINDEX,
        title = " " .. Config.options.panels.attachments.title .. " ",
        title_pos = "center",
    })
    vim.wo[self._win].winfixheight = true
    vim.wo[self._win].signcolumn = "yes"
    vim.wo[self._win].winfixbuf = true
    vim.wo[self._win].wrap = false
    vim.wo[self._win].winhighlight = Highlights.CHAT_ATTACHMENTS_WINHIGHLIGHT
    vim.wo[self._win].concealcursor = "nvic"
    vim.wo[self._win].number = false
    vim.wo[self._win].relativenumber = false
    vim.wo[self._win].cursorline = false
end

---@param row integer
---@param col integer
---@param width integer
---@param height integer
function AttachmentsView:set_float_geometry(row, col, width, height)
    local win = self:_valid_win()
    if win then
        vim.api.nvim_win_set_config(win, { relative = "editor", row = row, col = col, width = width, height = height })
    end
end

function AttachmentsView:refresh_side_chrome()
    local win = self:_valid_win()
    if not win then
        return
    end
    local side_cfg = Config.resolve_side_layout()
    if side_cfg.panels.attachments.winbar then
        local title = Config.options.panels.attachments.title
        vim.wo[win].winbar = "%#PiChatAttachmentsWinbar#%=%#PiChatAttachmentsWinbarTitle# "
            .. title
            .. " %#PiChatAttachmentsWinbar#%="
    end
end

function AttachmentsView:resize_side()
    local win = self:_valid_win()
    if not win then
        return
    end
    local height = self:count() + 1
    if vim.wo[win].winbar ~= "" then
        height = height + 1
    end
    vim.api.nvim_win_set_height(win, height)
end

---@return integer
function AttachmentsView:height()
    local win = self:_valid_win()
    return win and vim.api.nvim_win_get_height(win) or 0
end

---@param height integer
function AttachmentsView:set_height(height)
    local win = self:_valid_win()
    if win and height > 0 then
        vim.api.nvim_win_set_height(win, height)
    end
end

function AttachmentsView:clear_winbar()
    local win = self:_valid_win()
    if win then
        vim.wo[win].winbar = ""
    end
end

--- Close the owned window, moving focus away first when needed.
function AttachmentsView:close()
    local win = self:_valid_win()
    if not win then
        self._win = nil
        return
    end
    if vim.api.nvim_get_current_win() == win then
        vim.cmd("wincmd p")
        if vim.api.nvim_get_current_win() == win then
            vim.cmd("wincmd w")
        end
    end
    vim.api.nvim_win_close(win, false)
    self._win = nil
end

---@param fn fun()
function AttachmentsView:set_on_change(fn)
    self._on_change = fn
end

function AttachmentsView:refresh()
    if self._on_change then
        self._on_change()
    end
end

return AttachmentsView
