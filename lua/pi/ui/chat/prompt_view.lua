--- Window integration for a session-owned prompt buffer.

---@class pi.ChatPromptView: pi.ChatPromptViewSink
---@field _prompt pi.ChatPrompt
---@field _win integer?
---@field _layout pi.LayoutMode
---@field _zen boolean
---@field _resume_insert? "eol"|"bol"|"mid"
---@field _statusline pi.StatusLineView
local PromptView = {}
PromptView.__index = PromptView

local Config = require("pi.config")
local StatusLineView = require("pi.ui.chat.statusline_view")

PromptView.HEIGHT = 5
PromptView.MAX_HEIGHT = 15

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
    self._zen = false
    self._statusline = StatusLineView.new(prompt:buf(), tab, prompt:statusline(), function()
        return self:win()
    end)

    vim.api.nvim_create_autocmd("BufLeave", {
        buffer = prompt:buf(),
        callback = function()
            vim.cmd("stopinsert")
        end,
    })

    -- Visual-mode delete-all (e.g. ggVGx) can leave the statusline extmark
    -- visually stale until after the mode switch completes. Re-render once
    -- when leaving Visual mode instead of syncing on every line change.
    vim.api.nvim_create_autocmd("ModeChanged", {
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

    -- Re-render status line padding when the window is resized externally
    -- (e.g. <C-w>+, split drag). Without this, padding stays stale until
    -- the next text change.
    vim.api.nvim_create_autocmd("WinResized", {
        callback = function()
            local win = self:win()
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

--- Re-render the prompt statusline and reset wrapped scrolling when the
--- whole prompt fits again. Neovim can leave stale skipcol/topline state
--- after a wrapped line splits before the statusline extmark is moved.
function PromptView:_render_statusline()
    self._statusline:render()
    self:_reset_view_if_content_fits()
end

function PromptView:_reset_view_if_content_fits()
    local win = self:win()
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

--- Attach this concrete view as the prompt and statusline's active sink.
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

---@param win integer?
function PromptView:set_win(win)
    self._win = win
    self:_render_statusline()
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

function PromptView:refresh()
    self:resize()
    self:_render_statusline()
end

function PromptView:resize()
    if self._zen then
        return
    end
    local win = self:win()
    if not win then
        return
    end
    local visual_lines = vim.api.nvim_win_text_height(win, {}).all
    -- Subtract status line virt_lines (padding + status) so padding doesn't
    -- prevent the window from shrinking. Add 1 back for the status line itself.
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

---@return integer?
function PromptView:win()
    if self._win and vim.api.nvim_win_is_valid(self._win) then
        return self._win
    end
    return nil
end

---@param cb? fun()
function PromptView:focus(cb)
    local win = self:win()
    if not win then
        return
    end
    local already_focused = vim.api.nvim_get_current_win() == win
    vim.api.nvim_set_current_win(win)
    vim.schedule(function()
        -- WinEnter owns auto-insert when focus moves into the prompt. If the
        -- prompt was already current, no WinEnter fires, so request it here.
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
    local win = self:win()
    if not win then
        return
    end
    local row = math.max(#lines, 1)
    local col = #(lines[row] or "")
    pcall(vim.api.nvim_win_set_cursor, win, { row, col })
end

---@return integer
function PromptView:content_height()
    local buf = self._prompt:buf()
    if not vim.api.nvim_buf_is_valid(buf) then
        return PromptView.HEIGHT
    end
    local line_count = vim.api.nvim_buf_line_count(buf) + 1 -- +1 for status line
    local target_height = math.max(PromptView.HEIGHT, math.min(line_count, PromptView.MAX_HEIGHT))
    local win = self:win()
    if win and vim.wo[win].winbar ~= "" then
        target_height = target_height + 1
    end
    return target_height
end

return PromptView
