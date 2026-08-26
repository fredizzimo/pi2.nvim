--- Window integration for a session-owned chat history buffer.

---@class pi.ChatHistoryView: pi.ChatHistoryViewSink
---@field _history pi.ChatHistory
---@field _win integer?
---@field _scroll_scheduled boolean
---@field _auto_follow boolean whether streaming pins the window to the bottom
---@field _pending_cursor integer[]? landing spot of the last programmatic cursor move
---@field _cursor_moved_autocmd integer
local HistoryView = {}
HistoryView.__index = HistoryView

local Config = require("pi.config")
local Ft = require("pi.filetypes")
local Highlights = require("pi.ui.highlights")
local Render = require("pi.ui.render")

local DEFAULT_SCROLL_LINES = 15
local FLOAT_ZINDEX = 10
local editor_foldcolumn = vim.wo.foldcolumn

-- CursorMoved watchers for the auto-follow state, one per history buffer.
local follow_group = vim.api.nvim_create_augroup("PiHistoryScrollFollow", { clear = false })

---@param history pi.ChatHistory
---@return pi.ChatHistoryView
function HistoryView.new(history)
    local self = setmetatable({}, HistoryView)
    self._history = history
    self._win = nil
    self._scroll_scheduled = false
    self._auto_follow = true
    self._pending_cursor = nil

    self._cursor_moved_autocmd = vim.api.nvim_create_autocmd("CursorMoved", {
        group = follow_group,
        buffer = history:buf(),
        callback = function()
            self:_on_cursor_moved()
        end,
    })

    return self
end

---@return integer
function HistoryView:buf()
    return self._history:buf()
end

--- Attach this concrete view as the history model's active sink.
function HistoryView:attach()
    self._history:set_view(self)
end

function HistoryView:detach()
    self._history:set_view(nil)
end

function HistoryView:destroy()
    self:close()
    pcall(vim.api.nvim_del_autocmd, self._cursor_moved_autocmd)
end

---@return integer?
function HistoryView:_valid_win()
    if self._win and vim.api.nvim_win_is_valid(self._win) then
        return self._win
    end
    return nil
end

---@return boolean
function HistoryView:is_visible()
    return self:_valid_win() ~= nil
end

---@param win integer?
---@return boolean
function HistoryView:owns_win(win)
    return win ~= nil and self._win == win
end

function HistoryView:_reset_window_state()
    self._auto_follow = true
    self._pending_cursor = nil
end

--- Adopt the current window for direct component integration tests.
function HistoryView:use_current_win()
    self._win = vim.api.nvim_get_current_win()
end

---@param width integer
---@param winbar boolean
---@param title string
function HistoryView:open_side(width, winbar, title)
    self._win = vim.api.nvim_open_win(self:buf(), false, {
        split = Config.resolve_side_layout().position == "left" and "left" or "right",
        win = -1,
        width = width,
    })
    local win = self._win
    vim.wo[win].wrap = true
    vim.wo[win].linebreak = true
    vim.wo[win].signcolumn = "no"
    vim.wo[win].foldcolumn = editor_foldcolumn
    vim.wo[win].foldenable = false
    vim.wo[win].list = false
    vim.wo[win].conceallevel = Render.engine() == "builtin" and 0 or 2
    vim.wo[win].winfixbuf = true
    vim.wo[win].winfixwidth = true
    vim.wo[win].concealcursor = "nvic"
    vim.wo[win].number = false
    vim.wo[win].relativenumber = false
    vim.wo[win].cursorline = false
    if winbar then
        vim.wo[win].winbar = "%#PiChatHistoryWinbar#%=%#PiChatHistoryWinbarTitle# "
            .. title
            .. " %#PiChatHistoryWinbar#%="
    end
end

---@param config vim.api.keyset.win_config
function HistoryView:open_float(config)
    self._win = vim.api.nvim_open_win(
        self:buf(),
        false,
        vim.tbl_deep_extend("force", {
            style = "minimal",
            zindex = FLOAT_ZINDEX,
        }, config)
    )
    local win = self._win
    vim.wo[win].wrap = true
    vim.wo[win].linebreak = true
    vim.wo[win].signcolumn = "no"
    vim.wo[win].foldcolumn = editor_foldcolumn
    vim.wo[win].foldenable = false
    vim.wo[win].list = false
    vim.wo[win].conceallevel = Render.engine() == "builtin" and 0 or 2
    vim.wo[win].winfixbuf = true
    vim.wo[win].concealcursor = "nvic"
    vim.wo[win].number = false
    vim.wo[win].relativenumber = false
    vim.wo[win].cursorline = false
    vim.wo[win].winbar = ""
    vim.wo[win].winhighlight = Highlights.CHAT_HISTORY_WINHIGHLIGHT
end

function HistoryView:clear_winbar()
    local win = self:_valid_win()
    if win then
        vim.wo[win].winbar = ""
    end
end

function HistoryView:close()
    local win = self:_valid_win()
    if win then
        vim.api.nvim_win_close(win, false)
    end
    self._win = nil
    self:_reset_window_state()
end

function HistoryView:focus()
    local win = self:_valid_win()
    if win then
        vim.api.nvim_set_current_win(win)
    end
end

---@param fn fun()
function HistoryView:with_win(fn)
    local win = self:_valid_win()
    if win then
        vim.api.nvim_win_call(win, fn)
    end
end

function HistoryView:maximize_height()
    local win = self:_valid_win()
    if win then
        vim.api.nvim_win_call(win, function()
            vim.cmd("wincmd _")
        end)
    end
end

---@return integer
function HistoryView:height()
    local win = self:_valid_win()
    return win and vim.api.nvim_win_get_height(win) or 0
end

---@param height integer
function HistoryView:set_height(height)
    local win = self:_valid_win()
    if win then
        vim.api.nvim_win_set_height(win, height)
    end
end

---@param width integer
function HistoryView:set_width(width)
    local win = self:_valid_win()
    if win then
        vim.api.nvim_win_set_width(win, width)
    end
end

---@param row integer
---@param col integer
---@param width integer
---@param height integer
function HistoryView:set_float_geometry(row, col, width, height)
    local win = self:_valid_win()
    if win then
        vim.api.nvim_win_set_config(win, { relative = "editor", row = row, col = col, width = width, height = height })
    end
end

--- Run a buffer write while preserving the active history cursor. Buffer edits
--- can drag or clamp the cursor even when the user did not move it.
---@param fn fun()
function HistoryView:with_preserved_cursor(fn)
    local win = self:_valid_win()
    local restore ---@type integer[]?
    if win then
        local cursor_ok, pos = pcall(vim.api.nvim_win_get_cursor, win)
        if cursor_ok then
            restore = pos
        end
    end

    local ok, err = pcall(fn)
    if restore and win then
        pcall(vim.api.nvim_win_set_cursor, win, restore)
        local now_ok, now = pcall(vim.api.nvim_win_get_cursor, win)
        if now_ok and (now[1] ~= restore[1] or now[2] ~= restore[2]) then
            self._pending_cursor = now
        end
    end
    if not ok then
        error(err)
    end
end

---@return boolean
function HistoryView:should_auto_scroll()
    local win = self:_valid_win()
    if not win or not self._auto_follow then
        return false
    end
    local pending = self._pending_cursor
    if pending then
        local cursor = vim.api.nvim_win_get_cursor(win)
        if cursor[1] ~= pending[1] or cursor[2] ~= pending[2] then
            self._auto_follow = false
            self._pending_cursor = nil
            return false
        end
    end
    return true
end

function HistoryView:maybe_scroll()
    if not self:should_auto_scroll() or self._scroll_scheduled then
        return
    end
    self._scroll_scheduled = true
    vim.schedule(function()
        self._scroll_scheduled = false
        if self:should_auto_scroll() then
            self:scroll_to_bottom()
        end
    end)
end

function HistoryView:scroll_to_bottom()
    local win = self:_valid_win()
    if not win then
        return
    end
    vim.api.nvim_win_call(win, function()
        vim.cmd("normal! G0zb")
        local count = self._history:status_virt_line_count()
        if count > 0 then
            vim.cmd("normal! " .. count .. "\x05")
        end
    end)
    self._auto_follow = true
    self._pending_cursor = vim.api.nvim_win_get_cursor(win)
end

function HistoryView:_on_cursor_moved()
    local win = self:_valid_win()
    if not win or vim.api.nvim_get_current_win() ~= win then
        return
    end
    local cursor = vim.api.nvim_win_get_cursor(win)
    local pending = self._pending_cursor
    self._pending_cursor = nil
    if pending and cursor[1] == pending[1] and cursor[2] == pending[2] then
        return
    end
    self._auto_follow = cursor[1] >= vim.api.nvim_buf_line_count(self._history:buf())
end

---@param direction "up"|"down"
---@param lines? integer lines to scroll (default 15)
function HistoryView:scroll(direction, lines)
    local win = self:_valid_win()
    if not win then
        return
    end
    local count = lines or DEFAULT_SCROLL_LINES
    local key = direction == "up" and "\x19" or "\x05"
    vim.api.nvim_win_call(win, function()
        vim.cmd("normal! " .. count .. key)
    end)
    local cursor = vim.api.nvim_win_get_cursor(win)
    self._pending_cursor = cursor
    if direction == "up" then
        self._auto_follow = false
    elseif cursor[1] >= vim.api.nvim_buf_line_count(self._history:buf()) then
        self._auto_follow = true
    end
end

---@param extmark_id integer?
function HistoryView:_scroll_to_agent_response(extmark_id)
    local win = self:_valid_win()
    if not win or not extmark_id then
        return
    end
    local pos = vim.api.nvim_buf_get_extmark_by_id(self._history:buf(), self._history:ns(), extmark_id, {})
    if not pos or #pos == 0 then
        return
    end
    vim.api.nvim_win_call(win, function()
        vim.api.nvim_win_set_cursor(win, { pos[1] + 1, 0 })
        vim.cmd("normal! zt")
    end)
    self._auto_follow = false
    self._pending_cursor = vim.api.nvim_win_get_cursor(win)
end

function HistoryView:scroll_to_first_agent_response()
    self:_scroll_to_agent_response(self._history:agent_response_extmark("first"))
end

function HistoryView:scroll_to_last_agent_response()
    self:_scroll_to_agent_response(self._history:agent_response_extmark("last"))
end

---@return integer history window width, or the detached fallback
function HistoryView:width()
    local win = self:_valid_win()
    return win and vim.api.nvim_win_get_width(win) or 80
end

---@return integer history text-area width, or the detached fallback
function HistoryView:text_width()
    local win = self:_valid_win()
    if not win then
        return 80
    end
    local info = vim.fn.getwininfo(win)
    if info and info[1] then
        return math.max(1, info[1].width - info[1].textoff)
    end
    return vim.api.nvim_win_get_width(win)
end

---@param indent_width integer
---@return integer available width for collapsed tool content; zero while detached
function HistoryView:collapse_width(indent_width)
    local win = self:_valid_win()
    if not win then
        return 0
    end
    local gutter_width = tonumber(vim.wo[win].foldcolumn) or 0
    return math.max(0, vim.api.nvim_win_get_width(win) - indent_width - gutter_width)
end

---@return integer? 0-indexed cursor row
function HistoryView:_cursor_row()
    local win = self:_valid_win()
    if not win then
        return nil
    end
    return vim.api.nvim_win_get_cursor(win)[1] - 1
end

---@return boolean toggled
function HistoryView:toggle_startup_block()
    local row = self:_cursor_row()
    return row ~= nil and self._history:toggle_startup_block_at(row) or false
end

---@return boolean toggled
function HistoryView:toggle_compaction_block()
    local row = self:_cursor_row()
    return row ~= nil and self._history:toggle_compaction_block_at(row) or false
end

---@return boolean toggled
function HistoryView:toggle_tool_block()
    local row = self:_cursor_row()
    return row ~= nil and self._history:toggle_tool_block_at(row) or false
end

---@return boolean toggled
function HistoryView:toggle_thinking_block()
    local row = self:_cursor_row()
    return row ~= nil and self._history:toggle_thinking_block_at(row) or false
end

local PI_PANEL_FILETYPES = {
    [Ft.history] = true,
    [Ft.prompt] = true,
    [Ft.attachments] = true,
    [Ft.dialog] = true,
    [Ft.sessions] = true,
}

local function resolve_file(candidate)
    if candidate == "" then
        return nil
    end
    local abs = vim.fn.fnamemodify(candidate, ":p")
    local stat = vim.uv.fs_stat(abs)
    return stat and stat.type == "file" and abs or nil
end

local function extract_path(line)
    local trimmed = vim.trim(line)
    if trimmed == "" then
        return nil, nil
    end
    local mention, lnum = trimmed:match("@(%S-)#L(%d+)")
    if mention and mention ~= "" then
        return mention, tonumber(lnum)
    end
    local plain_mention = trimmed:match("@(%S+)")
    if plain_mention then
        return plain_mention:gsub("[.,;:)]+$", ""), nil
    end
    local path, line_number = trimmed:match("^(%S+):(%d+)$")
    if path then
        return path, tonumber(line_number)
    end
    return trimmed, nil
end

---@return boolean
function HistoryView:goto_path_at_cursor()
    local win = self:_valid_win()
    if not win then
        return false
    end
    local row = vim.api.nvim_win_get_cursor(win)[1]
    local line = vim.api.nvim_buf_get_lines(self._history:buf(), row - 1, row, false)[1] or ""
    local candidate, lnum = extract_path(line)
    local abs = candidate and resolve_file(candidate) or nil
    if not abs then
        return false
    end

    local target
    for _, candidate_win in ipairs(vim.api.nvim_tabpage_list_wins(0)) do
        local buf = vim.api.nvim_win_get_buf(candidate_win)
        if not PI_PANEL_FILETYPES[vim.bo[buf].filetype] and not vim.wo[candidate_win].winfixbuf then
            target = candidate_win
            break
        end
    end
    if target then
        vim.api.nvim_set_current_win(target)
    else
        vim.cmd("botright vsplit")
    end
    vim.cmd("edit " .. vim.fn.fnameescape(abs))
    if lnum and lnum > 0 then
        pcall(vim.api.nvim_win_set_cursor, 0, { lnum, 0 })
    end
    return true
end

return HistoryView
