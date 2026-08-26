--- Transitional view-side controller for a Chat presentation.

---@class pi.ChatView
---@field _tab pi.TabId
---@field _layout pi.ChatLayout
---@field _layouts table<pi.TabId, pi.ChatLayout>
---@field _layout_mode pi.LayoutMode
---@field _history pi.ChatHistory
---@field _history_view pi.ChatHistoryView
---@field _history_views table<pi.TabId, pi.ChatHistoryView>
---@field _prompt pi.ChatPrompt
---@field _prompt_view pi.ChatPromptView
---@field _prompt_views table<pi.TabId, pi.ChatPromptView>
---@field _attachments pi.ChatAttachments
---@field _zen pi.Zen
---@field _augroup integer
local ChatView = {}
ChatView.__index = ChatView

local Config = require("pi.config")
local Layout = require("pi.ui.chat.layout")
local HistoryView = require("pi.ui.chat.history_view")
local PromptView = require("pi.ui.chat.prompt_view")
local Zen = require("pi.ui.chat.zen")
local Window = require("pi.ui.chat.window")

---@param tab pi.TabId
---@param mode pi.LayoutMode
---@param history pi.ChatHistory
---@param prompt pi.ChatPrompt
---@param attachments pi.ChatAttachments
---@return pi.ChatView
function ChatView.new(tab, mode, history, prompt, attachments)
    local self = setmetatable({}, ChatView)
    self._tab = tab
    self._layout_mode = mode
    self._history = history
    self._history_view = HistoryView.new(history)
    self._history_views = { [tab] = self._history_view }
    self._prompt = prompt
    self._prompt_view = PromptView.new(prompt, tab)
    self._prompt_views = { [tab] = self._prompt_view }
    self._history_view:attach()
    self._prompt_view:attach()
    self._attachments = attachments
    self._layout = Layout.new(mode, self._history_view, self._prompt_view, attachments)
    self._layouts = { [tab] = self._layout }
    self._zen = Zen.new(self._prompt_view)
    self._augroup = Window.create_augroup("View")
    self:_set_window_autocmds()
    return self
end

function ChatView:_set_window_autocmds()
    local hbuf = self._history:buf()
    local pbuf = self._prompt:buf()

    -- Auto-redirect when entering history from outside in side layout only.
    vim.api.nvim_create_autocmd("WinEnter", {
        group = self._augroup,
        buffer = hbuf,
        callback = function()
            if self:layout() == "float" then
                return
            end

            local prev = vim.fn.win_getid(vim.fn.winnr("#"))
            if self._prompt_view:owns_win(prev) then
                return
            end

            local entered_win = vim.api.nvim_get_current_win()
            vim.schedule(function()
                if
                    self:layout() ~= "float"
                    and vim.api.nvim_get_current_win() == entered_win
                    and self._history_view:owns_win(entered_win)
                then
                    self._prompt_view:focus()
                end
            end)
        end,
    })

    -- Restore prompt insert mode and dispatch view-entry reactions only while
    -- this presentation still owns the current window.
    vim.api.nvim_create_autocmd("WinEnter", {
        group = self._augroup,
        buffer = pbuf,
        callback = function()
            vim.schedule(function()
                if vim.api.nvim_get_current_buf() ~= pbuf then
                    return
                end
                require("pi.attention").dismiss_notification(self:tab())
                self:_auto_dispatch_attention_on_prompt_focus()
                if vim.api.nvim_get_current_buf() ~= pbuf then
                    return
                end
                if Config.options.prompt.auto_insert == false then
                    self._prompt_view:set_resume_insert(nil)
                elseif vim.api.nvim_get_mode().mode ~= "i" then
                    local resume = self._prompt_view:resume_insert()
                    if resume then
                        self._prompt_view:set_resume_insert(nil)
                        if resume == "eol" then
                            vim.cmd("startinsert!")
                        elseif resume == "mid" then
                            -- Mid-line: move cursor right to undo the
                            -- InsertLeave left-shift, then enter insert.
                            vim.cmd("normal! l")
                            vim.cmd("startinsert")
                        else
                            -- bol: InsertLeave doesn't shift at col 0.
                            vim.cmd("startinsert")
                        end
                    else
                        vim.cmd("startinsert")
                    end
                end
            end)
        end,
    })
end

---@return boolean opened
function ChatView:_auto_dispatch_attention_on_prompt_focus()
    local attention_config = Config.options.attention
    if not attention_config or not attention_config.auto_open_on_prompt_focus then
        return false
    end
    if not self:has_prompt_focus() or self._prompt:text() ~= "" or self._attachments:count() > 0 then
        return false
    end
    return require("pi.attention").open_next_for_tab(self:tab())
end

---@return pi.ChatPromptView
function ChatView:prompt_view()
    return self._prompt_view
end

---@return pi.ChatHistoryView
function ChatView:history_view()
    return self._history_view
end

---@param tab pi.TabId
---@return pi.ChatLayout
function ChatView:_layout_for(tab)
    local layout = self._layouts[tab]
    if not layout then
        local history_view = HistoryView.new(self._history)
        local prompt_view = PromptView.new(self._prompt, tab)
        self._history_views[tab] = history_view
        self._prompt_views[tab] = prompt_view
        layout = Layout.new(self._layout_mode, history_view, prompt_view, self._attachments)
        self._layouts[tab] = layout
    end
    return layout
end

---@param tab pi.TabId
function ChatView:select(tab)
    if self._zen:is_active() then
        self._zen:exit()
    end
    self._tab = tab
    self._layout = self:_layout_for(tab)
    self._history_view = self._history_views[tab]
    self._prompt_view = self._prompt_views[tab]
    self._history_view:attach()
    self._prompt_view:set_tab(tab)
    self._prompt_view:attach()
    self._zen = Zen.new(self._prompt_view)
end

---@param tab pi.TabId
function ChatView:detach(tab)
    local layout = self._layouts[tab]
    if not layout then
        return
    end
    layout:destroy()
    self._history_views[tab]:destroy()
    self._prompt_views[tab]:destroy()
    self._layouts[tab] = nil
    self._history_views[tab] = nil
    self._prompt_views[tab] = nil
    if self._tab == tab then
        local attached_tab = next(self._layouts)
        if attached_tab then
            self:select(attached_tab)
        else
            self._history_view:detach()
            self._prompt_view:detach()
        end
    end
end

---@return pi.TabId
function ChatView:tab()
    return self._tab
end

---@class pi.ChatShowOpts
---@field loading? boolean Show "Loading session…" placeholder

---@param opts? pi.ChatShowOpts
function ChatView:show(opts)
    local opened = self._layout:show()
    if opened then
        if opts and opts.loading then
            self:show_loading()
        else
            self._history:show_loading_startup()
        end
    end
    self:refresh_prompt_attention()
end

--- Show a loading placeholder on the empty history buffer.
function ChatView:show_loading()
    local icon = " " .. Config.options.labels.agent_response .. " "
    self._history:show_loading_placeholder({
        {
            { icon, "PiAgentResponseLabel" },
            { "  Loading session…", "PiWelcomeHint" },
        },
    })
end

---@param cb? fun()
function ChatView:focus_prompt(cb)
    vim.schedule(function()
        self._prompt_view:focus(cb)
    end)
end

---@param opts? pi.ChatShowOpts
function ChatView:show_and_focus(opts)
    self:show(opts)
    self:focus_prompt()
end

function ChatView:hide()
    if self._zen:is_active() then
        self._zen:exit()
    end
    self._layout:hide()
end

function ChatView:hide_all()
    if self._zen:is_active() then
        self._zen:exit()
    end
    self._history_view:detach()
    self._prompt_view:detach()
    for tab, layout in pairs(self._layouts) do
        layout:destroy()
        self._history_views[tab]:destroy()
        self._prompt_views[tab]:destroy()
    end
    self._layouts = {}
    self._history_views = {}
    self._prompt_views = {}
    pcall(vim.api.nvim_del_augroup_by_id, self._augroup)
end

function ChatView:on_resize()
    self._layout:on_resize()
    self:refresh_prompt_attention()
end

---@param cb? fun()
function ChatView:toggle_layout(cb)
    self._prompt_view:set_resume_insert(nil)
    self._layout:toggle()
    self:refresh_prompt_attention()

    -- Preserve the insertion point across the window rebuild. InsertLeave
    -- shifts a normal-mode cursor left except at column zero.
    local cur = self._prompt_view:cursor()
    if cur then
        local line = vim.api.nvim_buf_get_lines(self._prompt:buf(), cur[1] - 1, cur[1], false)[1] or ""
        local last_col = math.max(0, #line - 1)
        if cur[2] >= last_col then
            self._prompt_view:set_resume_insert("eol")
        elseif cur[2] == 0 then
            self._prompt_view:set_resume_insert("bol")
        else
            self._prompt_view:set_resume_insert("mid")
        end
    end

    self:focus_prompt(cb)
end

---@param mode pi.LayoutMode
function ChatView:set_layout(mode)
    self._layout_mode = mode
    self._layout:set_mode(mode)
    self:refresh_prompt_attention()
end

---@return pi.LayoutMode
function ChatView:layout()
    return self._layout:mode()
end

---@return boolean
function ChatView:is_visible()
    return self._layout:is_visible()
end

---@return "history"|"prompt"|"attachments"|nil
function ChatView:focus_kind()
    local current_win = vim.api.nvim_get_current_win()
    if self._history_view:owns_win(current_win) then
        return "history"
    end
    if self._prompt_view:owns_win(current_win) then
        return "prompt"
    end
    if self._layout:attachments_view():owns_win(current_win) then
        return "attachments"
    end
    return nil
end

---@param offset -1|1
---@return boolean handled
function ChatView:focus_relative(offset)
    if self:layout() ~= "float" then
        return false
    end
    local current_kind = self:focus_kind()
    if not current_kind then
        return false
    end
    local attachments = self._layout:attachments_view()
    local panels = vim.tbl_filter(function(panel)
        return panel.visible
    end, {
        {
            kind = "history",
            visible = self._history_view:is_visible(),
            focus = function()
                self._history_view:focus()
            end,
        },
        {
            kind = "prompt",
            visible = self._prompt_view:is_visible(),
            focus = function()
                self._prompt_view:focus()
            end,
        },
        {
            kind = "attachments",
            visible = attachments:is_visible(),
            focus = function()
                attachments:focus()
            end,
        },
    })
    for index, panel in ipairs(panels) do
        if panel.kind == current_kind then
            local target = panels[index + offset]
            if not target then
                return false
            end
            target.focus()
            return true
        end
    end
    return false
end

function ChatView:focus_history()
    self._history_view:focus()
end

function ChatView:focus_attachments()
    self._layout:attachments_view():focus()
end

--- Remove the attachment on the active attachment window's cursor row.
function ChatView:remove_attachment_under_cursor()
    self._layout:attachments_view():remove_under_cursor()
end

---@return boolean
function ChatView:has_prompt_focus()
    return self:focus_kind() == "prompt"
end

function ChatView:toggle()
    if self:is_visible() then
        self:hide()
    else
        self:show_and_focus()
    end
end

function ChatView:zen_toggle()
    if not self:is_visible() then
        self:show_and_focus()
    end
    self._zen:toggle()
end

---@return boolean
function ChatView:zen_active()
    return self._zen:is_active()
end

function ChatView:exit_zen()
    if self._zen:is_active() then
        self._zen:exit()
    end
end

---@param is_bash boolean
function ChatView:set_bash_mode(is_bash)
    for _, layout in pairs(self._layouts) do
        layout:set_bash_mode(is_bash)
    end
end

function ChatView:refresh_attachments()
    for _, layout in pairs(self._layouts) do
        layout:refresh_attachments()
    end
end

function ChatView:refresh_prompt_attention()
    local has_attention = require("pi.attention").has_attention
    for tab, layout in pairs(self._layouts) do
        layout:refresh_prompt_attention(has_attention(tab))
    end
end

return ChatView
