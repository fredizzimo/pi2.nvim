--- Window integration for a session-owned prompt buffer.

---@class pi.ChatPromptView: pi.ChatPromptViewSink
---@field _prompt pi.ChatPrompt
---@field _win integer?
---@field _override_win integer?
---@field _layout pi.LayoutMode
---@field _zen boolean
---@field _resume_insert? "eol"|"bol"|"mid"
---@field _statusline pi.StatusLineView
---@field _autocmds integer[]
local PromptView = {}
PromptView.__index = PromptView

local Config = require("pi.config")
local Highlights = require("pi.ui.highlights")
local StatusLineView = require("pi.ui.chat.statusline_view")

PromptView.HEIGHT = 5
PromptView.MAX_HEIGHT = 15

local editor_foldcolumn = vim.wo.foldcolumn

---@param win integer
---@return integer
local function window_text_rows(win)
    local info = vim.fn.getwininfo(win)
    if info and info[1] then
        return info[1].height
    end
    local height = vim.api.nvim_win_get_height(win)
    if vim.wo[win].winbar ~= "" then
        height = height - 1
    end
    return math.max(height, 1)
end

---@param mode string?
---@return boolean
local function is_visual_mode(mode)
    local first = mode and mode:sub(1, 1) or ""
    return first == "v" or first == "V" or first == "\22"
end

---@param prompt pi.ChatPrompt
---@param tab pi.TabId
---@return pi.ChatPromptView
function PromptView.new(prompt, tab)
    local self = setmetatable({}, PromptView)
    self._prompt = prompt
    self._win = nil
    self._override_win = nil
    self._zen = false
    self._statusline = StatusLineView.new(prompt:buf(), tab, prompt:statusline(), function()
        return self:_active_win()
    end)
    self._autocmds = {}

    self._autocmds[#self._autocmds + 1] = vim.api.nvim_create_autocmd("BufLeave", {
        buffer = prompt:buf(),
        callback = function()
            vim.cmd("stopinsert")
        end,
    })

    self._autocmds[#self._autocmds + 1] = vim.api.nvim_create_autocmd("ModeChanged", {
        buffer = prompt:buf(),
        callback = function()
            local ev = vim.v.event or {}
            if not is_visual_mode(ev.old_mode) or is_visual_mode(ev.new_mode) then
                return
            end
            vim.schedule(function()
                self:refresh()
            end)
        end,
    })

    self._autocmds[#self._autocmds + 1] = vim.api.nvim_create_autocmd("WinResized", {
        callback = function()
            local win = self:_active_win()
            if not win then
                return
            end
            for _, resized_win in ipairs(vim.v.event.windows) do
                if resized_win == win then
                    self:_render_statusline()
                    return
                end
            end
        end,
    })

    return self
end

---@return pi.ChatPrompt
function PromptView:prompt()
    return self._prompt
end

---@return "eol"|"bol"|"mid"|nil
function PromptView:resume_insert()
    return self._resume_insert
end

---@param position? "eol"|"bol"|"mid"
function PromptView:set_resume_insert(position)
    self._resume_insert = position
end

---@return integer
function PromptView:buf()
    return self._prompt:buf()
end

---@return integer?
function PromptView:_panel_win()
    if self._win and vim.api.nvim_win_is_valid(self._win) then
        return self._win
    end
    return nil
end

---@return integer?
function PromptView:_active_win()
    if self._override_win and vim.api.nvim_win_is_valid(self._override_win) then
        return self._override_win
    end
    return self:_panel_win()
end

function PromptView:_render_statusline()
    self._statusline:render()
    self:_reset_view_if_content_fits()
end

function PromptView:_reset_view_if_content_fits()
    local win = self:_active_win()
    if not win then
        return
    end
    if vim.api.nvim_win_text_height(win, {}).all > window_text_rows(win) then
        return
    end
    vim.api.nvim_win_call(win, function()
        vim.fn.winrestview({ topline = 1, skipcol = 0 })
    end)
end

---@param tab pi.TabId
function PromptView:set_tab(tab)
    self._statusline:set_tab(tab)
end

function PromptView:attach()
    self._prompt:set_view(self)
    self._prompt:statusline():set_view(self._statusline)
    self:refresh()
end

function PromptView:detach()
    self._prompt:set_view(nil)
    self._prompt:statusline():set_view(nil)
    self._statusline:destroy()
end

function PromptView:destroy()
    self:close()
    self._statusline:destroy()
    for _, autocmd in ipairs(self._autocmds) do
        pcall(vim.api.nvim_del_autocmd, autocmd)
    end
    self._autocmds = {}
end

---@return boolean
function PromptView:is_visible()
    return self:_panel_win() ~= nil
end

---@param win integer?
---@return boolean
function PromptView:owns_win(win)
    return win ~= nil and (self._win == win or self._override_win == win)
end

--- Adopt the current window for direct component integration tests.
function PromptView:use_current_win()
    self._win = vim.api.nvim_get_current_win()
    self:_render_statusline()
end

---@param height integer
---@param winbar boolean
---@param title string
function PromptView:open_side(height, winbar, title)
    self._win = vim.api.nvim_open_win(self:buf(), false, { split = "below", win = 0, height = height })
    local win = self._win
    vim.wo[win].wrap = true
    vim.wo[win].linebreak = true
    vim.wo[win].signcolumn = "no"
    vim.wo[win].foldcolumn = editor_foldcolumn
    vim.wo[win].foldenable = false
    vim.wo[win].list = false
    vim.wo[win].conceallevel = 2
    vim.wo[win].winfixbuf = true
    vim.wo[win].winfixwidth = true
    vim.wo[win].winfixheight = true
    vim.wo[win].virtualedit = "onemore"
    vim.wo[win].concealcursor = "nvic"
    vim.wo[win].number = false
    vim.wo[win].relativenumber = false
    vim.wo[win].cursorline = false
    if winbar then
        self:set_winbar(title, "PiChatPromptWinbarTitle")
    end
    self:set_layout("side")
end

---@param config vim.api.keyset.win_config
function PromptView:open_float(config)
    self._win = vim.api.nvim_open_win(self:buf(), false, config)
    local win = self._win
    vim.wo[win].wrap = true
    vim.wo[win].linebreak = true
    vim.wo[win].signcolumn = "no"
    vim.wo[win].foldcolumn = editor_foldcolumn
    vim.wo[win].foldenable = false
    vim.wo[win].list = false
    vim.wo[win].conceallevel = 2
    vim.wo[win].winfixbuf = true
    vim.wo[win].winfixheight = true
    vim.wo[win].virtualedit = "onemore"
    vim.wo[win].concealcursor = "nvic"
    vim.wo[win].number = false
    vim.wo[win].relativenumber = false
    vim.wo[win].cursorline = false
    vim.wo[win].winbar = ""
    vim.wo[win].winhighlight = Highlights.CHAT_PROMPT_WINHIGHLIGHT
    self:set_layout("float")
end

function PromptView:close()
    local win = self:_panel_win()
    if win then
        vim.api.nvim_win_close(win, false)
    end
    self._win = nil
    self:_render_statusline()
end

function PromptView:clear_winbar()
    local win = self:_panel_win()
    if win then
        vim.wo[win].winbar = ""
    end
end

---@param fn fun()
function PromptView:with_panel_win(fn)
    local win = self:_panel_win()
    if win then
        vim.api.nvim_win_call(win, fn)
    end
end

---@param winhighlight string
---@param title? string
function PromptView:set_chrome(winhighlight, title)
    local win = self:_panel_win()
    if not win then
        return
    end
    vim.wo[win].winhighlight = winhighlight
    if title then
        pcall(vim.api.nvim_win_set_config, win, { title = title, title_pos = "center" })
    end
end

---@param title string
---@param title_hl string
function PromptView:set_winbar(title, title_hl)
    local win = self:_panel_win()
    if win then
        vim.wo[win].winbar = "%#PiChatPromptWinbar#%=%#" .. title_hl .. "# " .. title .. " %#PiChatPromptWinbar#%="
    end
end

---@param mode pi.LayoutMode
function PromptView:set_layout(mode)
    self._layout = mode
    self:_render_statusline()
end

---@param zen boolean
function PromptView:set_zen(zen)
    self._zen = zen
end

---@param win integer
function PromptView:use_override_win(win)
    self._override_win = win
    self:_render_statusline()
end

function PromptView:clear_override_win()
    self._override_win = nil
    self:_render_statusline()
end

---@param row integer
---@param col integer
---@param width integer
function PromptView:set_float_geometry(row, col, width)
    local win = self:_panel_win()
    if win then
        vim.api.nvim_win_set_config(win, { relative = "editor", row = row, col = col, width = width })
    end
end

---@return integer
function PromptView:height()
    local win = self:_panel_win()
    return win and vim.api.nvim_win_get_height(win) or 0
end

---@param height integer
function PromptView:set_height(height)
    local win = self:_panel_win()
    if win then
        vim.api.nvim_win_set_height(win, height)
    end
end

---@return integer[]?
function PromptView:cursor()
    local win = self:_active_win()
    return win and vim.api.nvim_win_get_cursor(win) or nil
end

---@param cursor integer[]
function PromptView:set_cursor(cursor)
    local win = self:_active_win()
    if not win then
        return
    end
    local line_count = vim.api.nvim_buf_line_count(self:buf())
    pcall(vim.api.nvim_win_set_cursor, win, { math.min(cursor[1], line_count), cursor[2] })
end

---@return integer?, integer?
function PromptView:cursor_position()
    local cursor = self:cursor()
    if cursor then
        return cursor[1], cursor[2]
    end
    return nil, nil
end

---@param text string
function PromptView:insert_at_cursor(text)
    local row, col = self:cursor_position()
    if not row then
        row = vim.api.nvim_buf_line_count(self:buf())
        local last_line = vim.api.nvim_buf_get_lines(self:buf(), row - 1, row, false)[1] or ""
        col = #last_line
    end
    col = col or 0
    local line = vim.api.nvim_buf_get_lines(self:buf(), row - 1, row, false)[1] or ""
    local before = col > 0 and line:sub(col, col) or ""
    local after = col < #line and line:sub(col + 1, col + 1) or ""
    local prefix = (before ~= "" and before ~= " ") and " " or ""
    local suffix = (after ~= " ") and " " or ""
    local insert = prefix .. text .. suffix
    vim.api.nvim_buf_set_text(self:buf(), row - 1, col, row - 1, col, { insert })
    self:set_cursor({ row, col + #insert })
end

function PromptView:refresh()
    self:resize()
    self:_render_statusline()
end

function PromptView:resize()
    if self._zen then
        return
    end
    local win = self:_active_win()
    if not win then
        return
    end
    local visual_lines = vim.api.nvim_win_text_height(win, {}).all
    local content_lines = visual_lines - self._statusline:virt_line_count() + 1
    local target_height = math.max(PromptView.HEIGHT, math.min(content_lines, PromptView.MAX_HEIGHT))
    if vim.wo[win].winbar ~= "" then
        target_height = target_height + 1
    end
    local current_height = vim.api.nvim_win_get_height(win)
    if target_height ~= current_height then
        if self._layout == "float" then
            vim.api.nvim_win_set_config(win, { height = target_height })
        else
            vim.api.nvim_win_set_height(win, target_height)
        end
    end
end

function PromptView:make_current()
    local win = self:_active_win()
    if win then
        vim.api.nvim_set_current_win(win)
    end
end

---@param cb? fun()
function PromptView:focus(cb)
    local win = self:_active_win()
    if not win then
        return
    end
    local already_focused = vim.api.nvim_get_current_win() == win
    self:make_current()
    vim.schedule(function()
        if already_focused and Config.options.prompt.auto_insert ~= false then
            vim.cmd("startinsert")
        end
        if cb then
            cb()
        end
    end)
end

---@param lines string[]
function PromptView:move_cursor_to_end(lines)
    local row = math.max(#lines, 1)
    local col = #(lines[row] or "")
    self:set_cursor({ row, col })
end

---@return integer
function PromptView:content_height()
    local buf = self._prompt:buf()
    if not vim.api.nvim_buf_is_valid(buf) then
        return PromptView.HEIGHT
    end
    local line_count = vim.api.nvim_buf_line_count(buf) + 1
    local target_height = math.max(PromptView.HEIGHT, math.min(line_count, PromptView.MAX_HEIGHT))
    local win = self:_active_win()
    if win and vim.wo[win].winbar ~= "" then
        target_height = target_height + 1
    end
    return target_height
end

return PromptView
