--- Chat layout — stack creation, positioning, and coordination.

---@class pi.ChatLayout
---@field _mode pi.LayoutMode
---@field _tab integer? Tab the side windows live in (captured on show)
---@field _augroup integer
---@field _history pi.ChatHistoryView
---@field _prompt pi.ChatPromptView
---@field _attachments pi.ChatAttachmentsView
---@field _has_attention boolean
---@field _bash_mode boolean
local Layout = {}
Layout.__index = Layout

local Config = require("pi.config")
local AttachmentsView = require("pi.ui.chat.attachments_view")
local PromptView = require("pi.ui.chat.prompt_view")
local Highlights = require("pi.ui.highlights")
local Window = require("pi.ui.chat.window")

local FLOAT_ZINDEX = 10

---@param mode pi.LayoutMode
---@param history pi.ChatHistoryView
---@param prompt pi.ChatPromptView
---@param attachments pi.ChatAttachments
---@return pi.ChatLayout
function Layout.new(mode, history, prompt, attachments)
    local self = setmetatable({}, Layout)
    self._mode = mode
    self._tab = nil
    self._history = history
    self._prompt = prompt
    self._attachments = AttachmentsView.new(attachments)
    self._attachments:set_on_change(function()
        self:refresh_attachments()
    end)
    self._has_attention = false
    self._bash_mode = false
    self._augroup = Window.create_augroup("Layout")

    vim.api.nvim_create_autocmd("WinClosed", {
        group = self._augroup,
        desc = "pi: re-normalize side column heights after a window closes",
        callback = function(ev)
            self:_on_win_closed(tonumber(ev.file), vim.api.nvim_get_current_tabpage())
        end,
    })

    return self
end

---@param has_attention boolean
function Layout:refresh_prompt_attention(has_attention)
    self._has_attention = has_attention
    self:_refresh_prompt_chrome()
end

---@param is_bash boolean
function Layout:set_bash_mode(is_bash)
    if self._bash_mode == is_bash then
        return
    end
    self._bash_mode = is_bash
    self:_refresh_prompt_chrome()
end

---@return boolean
function Layout:bash_mode()
    return self._bash_mode
end

function Layout:_refresh_prompt_chrome()
    if not self._prompt:is_visible() then
        return
    end
    local prompt_cfg = Config.options.panels.prompt
    local title = (self._bash_mode and (prompt_cfg.bash_title or "bash")) or prompt_cfg.title
    if self._mode == "float" then
        local winhighlight = Highlights.CHAT_PROMPT_WINHIGHLIGHT
        if self._bash_mode then
            winhighlight = Highlights.CHAT_PROMPT_BASH_WINHIGHLIGHT
        elseif self._has_attention then
            winhighlight = Highlights.CHAT_PROMPT_ATTENTION_WINHIGHLIGHT
        end
        self._prompt:set_chrome(winhighlight, " " .. title .. " ")
        return
    end
    if Config.resolve_side_layout().panels.prompt.winbar then
        local title_hl = "PiChatPromptWinbarTitle"
        if self._bash_mode then
            title_hl = "PiChatPromptWinbarBashTitle"
        elseif self._has_attention then
            title_hl = "PiChatPromptWinbarAttentionTitle"
        end
        self._prompt:set_winbar(title, title_hl)
    end
end

---@param closed_win integer?
---@param closed_tab integer
function Layout:_on_win_closed(closed_win, closed_tab)
    if self._tab and closed_tab ~= self._tab then
        return
    end
    if self._mode ~= "side" then
        return
    end
    if
        self._history:owns_win(closed_win)
        or self._prompt:owns_win(closed_win)
        or self._attachments:owns_win(closed_win)
    then
        return
    end
    vim.schedule(function()
        if self._tab ~= closed_tab or self._mode ~= "side" or not self:is_visible() then
            return
        end
        self:_normalize_side_heights()
    end)
end

function Layout:_normalize_side_heights()
    if not self._history:is_visible() or not self._prompt:is_visible() then
        return
    end
    local target_attachments_height = self._attachments:height()
    self._history:maximize_height()
    self._prompt:set_height(self._prompt:content_height())
    self._attachments:set_height(target_attachments_height)
end

---@param target_width? integer
---@param target_height? integer
---@param float_cfg? pi.FloatLayout
function Layout:_reposition_float_stack(target_width, target_height, float_cfg)
    if not self:is_visible() then
        return
    end
    float_cfg = float_cfg or Config.resolve_float_layout()
    local ui_width = vim.o.columns
    local ui_height = vim.o.lines - vim.o.cmdheight - 1
    local border = float_cfg.border or "rounded"
    local width = target_width or self._history:width()
    local prompt_height = self._prompt:height()
    local attach_count = self._attachments:count()
    local history_height = self._history:height()
    if target_height then
        history_height = target_height - prompt_height - 1
        if attach_count > 0 then
            history_height = history_height - attach_count - 2
        end
        history_height = math.max(3, history_height)
    end

    local total = history_height + 2 + prompt_height + 2
    if attach_count > 0 then
        total = total + attach_count + 2
    end
    local overhead = total - history_height
    if total > ui_height then
        history_height = math.max(3, ui_height - overhead)
        total = history_height + overhead
    end
    if total > ui_height and attach_count > 0 then
        total = total - attach_count - 2
        attach_count = 0
        self._attachments:close()
    end

    local col = math.floor((ui_width - width) / 2)
    local row = math.max(0, math.floor((ui_height - total) / 2))
    self._history:set_float_geometry(row, col, width, history_height)
    local prompt_row = row + history_height + 2
    self._prompt:set_float_geometry(prompt_row, col, width)
    if attach_count > 0 then
        local attach_row = prompt_row + prompt_height + 2
        if self._attachments:is_visible() then
            self._attachments:set_float_geometry(attach_row, col, width, attach_count)
        else
            self._attachments:open_float(col, attach_row, width, border)
        end
    end
end

function Layout:refresh_attachments()
    if not self._prompt:is_visible() then
        return
    end
    local is_float = self._mode == "float"
    if self._attachments:count() == 0 then
        local was_visible = self._attachments:is_visible()
        self._attachments:close()
        self._prompt:make_current()
        if was_visible then
            if is_float then
                self:_reposition_float_stack()
            else
                self:_normalize_side_heights()
            end
        end
        return
    end

    if is_float then
        self:_reposition_float_stack()
    else
        if not self._attachments:is_visible() then
            self._prompt:with_panel_win(function()
                self._attachments:open_side(vim.api.nvim_get_current_win())
            end)
        end
        self._attachments:refresh_side_chrome()
        self._attachments:resize_side()
        self:_normalize_side_heights()
    end
end

---@param value number
---@param available integer
---@return integer
local function resolve_dimension(value, available)
    if value < 1 then
        return math.floor(available * value)
    end
    return math.floor(value)
end

---@return integer
local function resolve_side_width()
    return resolve_dimension(Config.resolve_side_layout().width, vim.o.columns)
end

---@param float_cfg? pi.FloatLayout
---@return integer width, integer total_height
local function resolve_float_size(float_cfg)
    float_cfg = float_cfg or Config.resolve_float_layout()
    return resolve_dimension(float_cfg.width, vim.o.columns),
        resolve_dimension(float_cfg.height, vim.o.lines - vim.o.cmdheight - 1)
end

function Layout:_open_in_side_layout()
    local side_cfg = Config.resolve_side_layout()
    local panels = side_cfg.panels
    self._history:open_side(resolve_side_width(), panels.history.winbar, Config.options.panels.history.title)
    self._history:with_win(function()
        local prompt_h = PromptView.HEIGHT + (panels.prompt.winbar and 1 or 0)
        self._prompt:open_side(prompt_h, panels.prompt.winbar, Config.options.panels.prompt.title)
    end)
end

function Layout:_open_in_float_layout()
    local float_cfg = Config.resolve_float_layout()
    local width, total_height = resolve_float_size(float_cfg)
    local history_height = total_height - PromptView.HEIGHT - 1
    local col = math.floor((vim.o.columns - width) / 2)
    local row = math.floor((vim.o.lines - vim.o.cmdheight - 1 - total_height) / 2)
    local border = float_cfg.border or "rounded"
    local user_win = float_cfg.win or {}
    self._history:open_float(vim.tbl_deep_extend("force", {
        relative = "editor",
        width = width,
        height = history_height,
        col = col,
        row = row,
        border = border,
        title = " " .. Config.options.panels.history.title .. " ",
        title_pos = "center",
    }, user_win))
    self._prompt:open_float(vim.tbl_deep_extend("force", {
        relative = "editor",
        width = width,
        height = PromptView.HEIGHT,
        col = col,
        row = row + history_height + 2,
        style = "minimal",
        border = border,
        zindex = FLOAT_ZINDEX,
        title = " " .. Config.options.panels.prompt.title .. " ",
        title_pos = "center",
    }, user_win))
end

function Layout:on_resize()
    if not self:is_visible() then
        return
    end
    if self._mode == "float" then
        local float_cfg = Config.resolve_float_layout()
        local width, total_height = resolve_float_size(float_cfg)
        self:_reposition_float_stack(width, total_height, float_cfg)
    else
        self._history:set_width(resolve_side_width())
    end
end

---@return boolean opened
function Layout:show()
    if self:is_visible() then
        return false
    end
    self._tab = vim.api.nvim_get_current_tabpage()
    if self._mode == "float" then
        self:_open_in_float_layout()
    else
        self:_open_in_side_layout()
    end
    if Config.options.sessions_list.auto_open then
        require("pi.ui.sessions").open()
    end
    return true
end

function Layout:hide()
    self._attachments:clear_winbar()
    self._prompt:clear_winbar()
    self._history:clear_winbar()
    self._attachments:close()
    self._prompt:close()
    self._history:close()
end

function Layout:destroy()
    self:hide()
    pcall(vim.api.nvim_del_augroup_by_id, self._augroup)
end

---@return pi.LayoutMode
function Layout:mode()
    return self._mode
end

---@param mode pi.LayoutMode
function Layout:set_mode(mode)
    local prompt_cursor = self._prompt:cursor()
    self:hide()
    self._mode = mode
    self:show()
    self._prompt:resize()
    if self._attachments:count() > 0 then
        self:refresh_attachments()
    end
    if prompt_cursor then
        self._prompt:set_cursor(prompt_cursor)
    end
end

function Layout:toggle()
    self:set_mode(self._mode == "side" and "float" or "side")
end

---@return boolean
function Layout:is_visible()
    return self._history:is_visible() and self._prompt:is_visible()
end

---@return pi.ChatAttachmentsView
function Layout:attachments_view()
    return self._attachments
end

return Layout
