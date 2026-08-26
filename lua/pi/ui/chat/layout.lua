--- Chat layout — stack creation, positioning, and coordination.

---@alias pi.ChatLayoutMode pi.LayoutMode|"zen"

---@class pi.ChatLayout
---@field _mode pi.ChatLayoutMode
---@field _previous_mode pi.LayoutMode?
---@field _tab integer? Tab the side windows live in (captured on show)
---@field _augroup integer
---@field _history pi.ChatHistoryView
---@field _prompt pi.ChatPromptView
---@field _attachments pi.ChatAttachmentsView
---@field _backdrop pi.ChatBackdropView
---@field _has_attention boolean
---@field _bash_mode boolean
---@field _bound_zen_keys { lhs: string, modes: string[], saved: table<string, table?> }[]
local Layout = {}
Layout.__index = Layout

local Config = require("pi.config")
local AttachmentsView = require("pi.ui.chat.attachments_view")
local BackdropView = require("pi.ui.chat.backdrop_view")
local PromptView = require("pi.ui.chat.prompt_view")
local Highlights = require("pi.ui.highlights")
local Keys = require("pi.keys")
local Window = require("pi.ui.chat.window")

---@param buf integer
---@param mode string
---@param lhs string
---@return table?
local function get_buf_mapping(buf, mode, lhs)
    for _, map in ipairs(vim.api.nvim_buf_get_keymap(buf, mode)) do
        if map.lhs == lhs then
            return map
        end
    end
    return nil
end

---@param mode pi.LayoutMode
---@param history pi.ChatHistoryView
---@param prompt pi.ChatPromptView
---@param attachments pi.ChatAttachments
---@return pi.ChatLayout
function Layout.new(mode, history, prompt, attachments)
    local self = setmetatable({}, Layout)
    self._mode = mode
    self._previous_mode = nil
    self._tab = nil
    self._history = history
    self._prompt = prompt
    self._attachments = AttachmentsView.new(attachments)
    self._backdrop = BackdropView.new()
    self._attachments:set_on_change(function()
        self:refresh_attachments()
    end)
    self._has_attention = false
    self._bash_mode = false
    self._bound_zen_keys = {}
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
    if self._mode == "zen" or not self._prompt:is_visible() then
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
    if self._mode == "zen" and self._prompt:was_closed(closed_win) then
        vim.schedule(function()
            if self._mode == "zen" then
                self:exit_zen()
            end
        end)
        return
    end
    if self._mode ~= "side" then
        return
    end
    if
        self._history:owns_win(closed_win)
        or self._prompt:was_closed(closed_win)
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
    if self._mode == "zen" or not self._prompt:is_visible() then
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

---@param prompt_buf integer
---@return { row: integer, col: integer, width: integer, height: integer, ui_width: integer }
local function zen_geometry(prompt_buf)
    local tabline_height = 0
    if vim.o.showtabline == 2 or (vim.o.showtabline == 1 and #vim.api.nvim_list_tabpages() > 1) then
        tabline_height = 1
    end
    local statusline_height = 0
    if vim.o.laststatus == 2 or vim.o.laststatus == 3 or (vim.o.laststatus == 1 and #vim.api.nvim_list_wins() > 1) then
        statusline_height = 1
    end
    local ui_width = vim.o.columns
    local configured_width = Config.options.zen and Config.options.zen.width or nil
    local textwidth = vim.bo[prompt_buf].textwidth
    local width = math.min(configured_width or (textwidth > 0 and textwidth or 80), ui_width)
    return {
        row = tabline_height,
        col = math.floor((ui_width - width) / 2),
        width = width,
        height = vim.o.lines - vim.o.cmdheight - tabline_height - statusline_height,
        ui_width = ui_width,
    }
end

function Layout:_open_in_zen_layout()
    local geometry = zen_geometry(self._prompt:buf())
    self._backdrop:open(geometry.row, geometry.ui_width, geometry.height)
    self._prompt:open_zen(geometry.row, geometry.col, geometry.width, geometry.height)
end

function Layout:_open_in_float_layout()
    local float_cfg = Config.resolve_float_layout()
    local width, total_height = resolve_float_size(float_cfg)
    local history_height = total_height - PromptView.HEIGHT - 1
    local col = math.floor((vim.o.columns - width) / 2)
    local row = math.floor((vim.o.lines - vim.o.cmdheight - 1 - total_height) / 2)
    local border = float_cfg.border or "rounded"
    local user_win = float_cfg.win or {}
    self._history:open_float(row, col, width, history_height, border, Config.options.panels.history.title, user_win)
    self._prompt:open_float(
        row + history_height + 2,
        col,
        width,
        PromptView.HEIGHT,
        border,
        Config.options.panels.prompt.title,
        user_win
    )
end

function Layout:on_resize()
    if not self:is_visible() then
        return
    end
    if self._mode == "zen" then
        local geometry = zen_geometry(self._prompt:buf())
        self._backdrop:set_geometry(geometry.row, geometry.ui_width, geometry.height)
        self._prompt:set_float_geometry(geometry.row, geometry.col, geometry.width)
        self._prompt:set_height(geometry.height)
    elseif self._mode == "float" then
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
    if self._mode == "zen" then
        self:_open_in_zen_layout()
    elseif self._mode == "float" then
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
    self._backdrop:close()
    self._attachments:clear_winbar()
    self._prompt:clear_winbar()
    self._history:clear_winbar()
    self._attachments:close()
    self._prompt:close()
    self._history:close()
end

function Layout:destroy()
    self:_unbind_zen_keys()
    if self._mode == "zen" then
        self._mode = self._previous_mode or "side"
        self._previous_mode = nil
    end
    self:hide()
    self._backdrop:destroy()
    pcall(vim.api.nvim_del_augroup_by_id, self._augroup)
end

---@return pi.LayoutMode
function Layout:mode()
    return (self._mode == "zen" and self._previous_mode or self._mode) --[[@as pi.LayoutMode]]
end

---@return boolean
function Layout:is_zen()
    return self._mode == "zen"
end

---@param mode pi.LayoutMode
function Layout:set_mode(mode)
    local prompt_cursor = self._prompt:cursor()
    if self._mode == "zen" then
        self:_unbind_zen_keys()
        self._previous_mode = nil
    end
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

function Layout:_bind_zen_keys()
    local zen_keys = Config.options.zen and Config.options.zen.keys or nil
    if not zen_keys then
        return
    end
    local buf = self._prompt:buf()
    local default_modes = { "n", "i" }
    self._bound_zen_keys = {}
    for _, key in ipairs(Keys.resolve(zen_keys.exit)) do
        local lhs = Keys.lhs(key)
        local modes = Keys.modes(key, default_modes)
        local saved = {}
        for _, mode in ipairs(modes) do
            saved[mode] = get_buf_mapping(buf, mode, lhs)
        end
        Keys.bind(buf, key, function()
            self:exit_zen()
        end, { modes = default_modes, nowait = true, desc = "Exit π zen mode" })
        self._bound_zen_keys[#self._bound_zen_keys + 1] = { lhs = lhs, modes = modes, saved = saved }
    end
end

function Layout:_unbind_zen_keys()
    local buf = self._prompt:buf()
    if not vim.api.nvim_buf_is_valid(buf) then
        self._bound_zen_keys = {}
        return
    end
    for _, entry in ipairs(self._bound_zen_keys) do
        for _, mode in ipairs(entry.modes) do
            pcall(vim.keymap.del, mode, entry.lhs, { buffer = buf })
            local previous = entry.saved[mode]
            if previous then
                pcall(vim.keymap.set, mode, entry.lhs, previous.callback or previous.rhs or "", {
                    buffer = buf,
                    silent = previous.silent == 1,
                    nowait = previous.nowait == 1,
                    expr = previous.expr == 1,
                    noremap = previous.noremap == 1,
                    desc = previous.desc,
                })
            end
        end
    end
    self._bound_zen_keys = {}
end

function Layout:enter_zen()
    if self._mode == "zen" then
        return
    end
    local cursor = self._prompt:cursor()
    self:hide()
    self._previous_mode = self._mode --[[@as pi.LayoutMode]]
    self._mode = "zen"
    self:_bind_zen_keys()
    self:show()
    if cursor then
        self._prompt:set_cursor(cursor)
    end
    if Config.options.prompt.auto_insert ~= false then
        vim.cmd("startinsert")
    end
end

function Layout:exit_zen()
    if self._mode ~= "zen" then
        return
    end
    local cursor = self._prompt:cursor()
    local previous_mode = self._previous_mode or "side"
    self._mode = previous_mode
    self._previous_mode = nil
    self:_unbind_zen_keys()
    self:hide()
    self:show()
    self._prompt:resize()
    if self._attachments:count() > 0 then
        self:refresh_attachments()
    end
    if cursor then
        self._prompt:set_cursor(cursor)
    end
    self._prompt:focus()
end

function Layout:toggle()
    local mode = self._mode == "zen" and self._previous_mode or self._mode
    self:set_mode(mode == "side" and "float" or "side")
end

---@return boolean
function Layout:is_visible()
    if self._mode == "zen" then
        return self._prompt:is_visible()
    end
    return self._history:is_visible() and self._prompt:is_visible()
end

---@return pi.ChatAttachmentsView
function Layout:attachments_view()
    return self._attachments
end

return Layout
