--- Transitional view-side controller for a Chat presentation.

---@class pi.ChatView
---@field _tab pi.TabId
---@field _layout pi.ChatLayout
---@field _layouts table<pi.TabId, pi.ChatLayout>
---@field _layout_mode pi.LayoutMode
---@field _history pi.ChatHistory
---@field _prompt pi.ChatPrompt
---@field _attachments pi.ChatAttachments
---@field _zen pi.Zen
local ChatView = {}
ChatView.__index = ChatView

local Config = require("pi.config")
local Layout = require("pi.ui.chat.layout")
local Zen = require("pi.ui.chat.zen")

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
    self._prompt = prompt
    self._attachments = attachments
    self._layout = Layout.new(mode, history, prompt, attachments)
    self._layouts = { [tab] = self._layout }
    self._zen = Zen.new(prompt)
    return self
end

---@param tab pi.TabId
---@return pi.ChatLayout
function ChatView:_layout_for(tab)
    local layout = self._layouts[tab]
    if not layout then
        layout = Layout.new(self._layout_mode, self._history, self._prompt, self._attachments)
        self._layouts[tab] = layout
    end
    return layout
end

---@param tab pi.TabId
function ChatView:select(tab)
    self._tab = tab
    self._layout = self:_layout_for(tab)
    self._history:set_win(self._layout:history_win())
    self._prompt:set_win(self._layout:prompt_win())
end

---@param tab pi.TabId
function ChatView:detach(tab)
    local layout = self._layouts[tab]
    if not layout then
        return
    end
    layout:hide()
    self._layouts[tab] = nil
    if self._tab == tab then
        local attached_tab = next(self._layouts)
        if attached_tab then
            self:select(attached_tab)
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
    if not self._layout:show() then
        self:refresh_prompt_attention()
        return
    end
    if opts and opts.loading then
        self:show_loading()
    else
        self._history:show_loading_startup()
    end
    self:refresh_prompt_attention()
    self._prompt:focus()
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
        self._prompt:focus(cb)
    end)
end

function ChatView:ensure_shown_and_focus_prompt()
    self:show()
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
    for _, layout in pairs(self._layouts) do
        layout:hide()
    end
end

function ChatView:on_resize()
    self._layout:on_resize()
    self:refresh_prompt_attention()
end

---@param cb? fun()
function ChatView:toggle_layout(cb)
    self._prompt._resume_insert = nil
    self._layout:toggle()
    self:refresh_prompt_attention()

    -- Preserve the insertion point across the window rebuild. InsertLeave
    -- shifts a normal-mode cursor left except at column zero.
    local pwin = self:prompt_win()
    if pwin then
        local cur = vim.api.nvim_win_get_cursor(pwin)
        local line = vim.api.nvim_buf_get_lines(vim.api.nvim_win_get_buf(pwin), cur[1] - 1, cur[1], false)[1] or ""
        local last_col = math.max(0, #line - 1)
        if cur[2] >= last_col then
            self._prompt._resume_insert = "eol"
        elseif cur[2] == 0 then
            self._prompt._resume_insert = "bol"
        else
            self._prompt._resume_insert = "mid"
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

---@return integer?
function ChatView:history_win()
    return self._layout:history_win()
end

---@return integer?
function ChatView:prompt_win()
    return self._layout:prompt_win()
end

---@return integer?
function ChatView:attachments_win()
    return self._layout:attachments_win()
end

---@return "history"|"prompt"|"attachments"|nil
function ChatView:focus_kind()
    local current_win = vim.api.nvim_get_current_win()
    for _, panel in ipairs({
        { kind = "history", win = self:history_win() },
        { kind = "prompt", win = self:prompt_win() },
        { kind = "attachments", win = self:attachments_win() },
    }) do
        if panel.win == current_win then
            return panel.kind
        end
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
    local panels = vim.tbl_filter(function(panel)
        return panel.win ~= nil
    end, {
        { kind = "history", win = self:history_win() },
        { kind = "prompt", win = self:prompt_win() },
        { kind = "attachments", win = self:attachments_win() },
    })
    for index, panel in ipairs(panels) do
        if panel.kind == current_kind then
            local target = panels[index + offset]
            if not target then
                return false
            end
            vim.api.nvim_set_current_win(target.win)
            return true
        end
    end
    return false
end

function ChatView:focus_history()
    local win = self:history_win()
    if win then
        vim.api.nvim_set_current_win(win)
    end
end

function ChatView:focus_attachments()
    local win = self:attachments_win()
    if win then
        vim.api.nvim_set_current_win(win)
    end
end

---@return boolean
function ChatView:has_prompt_focus()
    return self:focus_kind() == "prompt"
end

function ChatView:toggle()
    if self:is_visible() then
        self:hide()
    else
        self:ensure_shown_and_focus_prompt()
    end
end

function ChatView:zen_toggle()
    if not self:is_visible() then
        self:ensure_shown_and_focus_prompt()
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
