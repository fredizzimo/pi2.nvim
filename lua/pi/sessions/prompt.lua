--- Session-owned prompt buffer and input state.

---@class pi.ChatPrompt
---@field _buf integer
---@field _statusline pi.StatusLine
---@field _attachments pi.ChatAttachments
---@field _bash_mode boolean
---@field _on_bash_mode_change fun(is_bash: boolean)?
---@field _history pi.PromptHistoryStore?
---@field _history_nav pi.PromptHistoryNav?
---@field _cwd string?
---@field _last_applied_text string?
---@field _view pi.ChatPromptViewSink
local Prompt = {}
Prompt.__index = Prompt

local Ft = require("pi.filetypes")
local Config = require("pi.config")
local Keys = require("pi.keys")
local Decorators = require("pi.ui.chat.decorators")
local Draft = require("pi.draft")
local Paste = require("pi.paste")
local StatusLine = require("pi.sessions.statusline")
local PromptHistory = require("pi.prompt_history")

---@class pi.ChatPromptViewSink
---@field refresh fun(self: pi.ChatPromptViewSink)
---@field move_cursor_to_end fun(self: pi.ChatPromptViewSink, lines: string[])

---@type pi.ChatPromptViewSink
local detached_view = {
    refresh = function() end,
    move_cursor_to_end = function() end,
}

---@param _tab pi.TabId Transitional creation tab; retained until Chat creation no longer takes UI state.
---@param attachments pi.ChatAttachments
---@param defer_filetype? boolean
---@return pi.ChatPrompt
function Prompt.new(_tab, attachments, defer_filetype)
    local self = setmetatable({}, Prompt)
    self._attachments = attachments
    self._bash_mode = false
    self._on_bash_mode_change = nil
    self._history = nil
    self._history_nav = nil
    self._cwd = nil
    self._last_applied_text = nil

    self._buf = vim.api.nvim_create_buf(false, true)
    vim.bo[self._buf].buftype = "nofile"
    vim.bo[self._buf].swapfile = false
    vim.bo[self._buf].bufhidden = "hide"
    -- Let the single global paste handler (pi.paste) route dropped image file
    -- paths to this prompt's attachments. It only acts inside a π prompt buffer.
    Paste.register(self._buf, self._attachments)

    -- Unsent-draft persistence: keep saving the current text (debounced). The
    -- restore of a pre-restart draft is deferred to set_workspace(), because
    -- drafts are scoped per workspace and the cwd is only known after the
    -- session manager anchors the chat.
    local draft_cfg = Config.options.prompt and Config.options.prompt.draft
    if draft_cfg and draft_cfg.enabled ~= false then
        local save_timer = assert(vim.uv.new_timer())
        vim.api.nvim_create_autocmd({ "TextChanged", "TextChangedI" }, {
            buffer = self._buf,
            callback = function()
                save_timer:stop()
                save_timer:start(
                    300,
                    0,
                    vim.schedule_wrap(function()
                        self:_save_draft()
                    end)
                )
            end,
        })
        vim.api.nvim_create_autocmd("BufWipeout", {
            buffer = self._buf,
            once = true,
            callback = function()
                save_timer:stop()
                save_timer:close()
            end,
        })
    end

    vim.bo[self._buf].completefunc = "v:lua.require'pi.completion.omnifunc'.completefunc"
    Decorators.attach(self._buf)
    Keys.bind_wrapped_line_navigation(self._buf)

    self._statusline = StatusLine.new()
    self._view = detached_view

    vim.api.nvim_create_autocmd({ "TextChanged", "TextChangedI" }, {
        buffer = self._buf,
        callback = function()
            self:_refresh_bash_mode()
            self:_refresh_view()
            self:_reset_history_on_manual_edit()
        end,
    })

    if not defer_filetype then
        self:finalize_filetype()
    end
    return self
end

--- Assign the final filetype after Chat has installed all built-in mappings.
--- User FileType autocmds then get normal last-write precedence.
function Prompt:finalize_filetype()
    vim.bo[self._buf].filetype = Ft.prompt
end

---@return integer
function Prompt:buf()
    return self._buf
end

---@return pi.StatusLine
function Prompt:statusline()
    return self._statusline
end

---@param cb fun(is_bash: boolean)
function Prompt:set_on_bash_mode_change(cb)
    self._on_bash_mode_change = cb
end

--- Set the active prompt view sink. Prompt state remains valid while detached.
---@param view pi.ChatPromptViewSink?
function Prompt:set_view(view)
    self._view = view or detached_view
end

function Prompt:_refresh_view()
    self._view:refresh()
end

--- Get this prompt's history store, honoring config and workspace scope.
---@return pi.PromptHistoryStore?
function Prompt:_history_store()
    local cfg = Config.options.prompt and Config.options.prompt.history
    if not cfg or cfg.enabled == false then
        return nil
    end
    if not self._history then
        self._history = PromptHistory.get_for_workspace(self._cwd, { max = cfg.max })
    end
    return self._history
end

--- Get this prompt's independent readline navigation cursor.
---@return pi.PromptHistoryNav?
function Prompt:_nav()
    local store = self:_history_store()
    if not store then
        return nil
    end
    if not self._history_nav then
        self._history_nav = PromptHistory.Nav.new(store)
    end
    return self._history_nav
end

--- Leave history navigation when buffer text differs from the last recalled entry.
function Prompt:_reset_history_on_manual_edit()
    if not self._buf or not vim.api.nvim_buf_is_valid(self._buf) then
        return
    end
    local text = table.concat(vim.api.nvim_buf_get_lines(self._buf, 0, -1, false), "\n")
    if text == self._last_applied_text then
        return
    end
    local nav = self:_nav()
    if nav and nav:navigating() then
        nav:reset()
    end
end

---@return boolean
function Prompt:is_bash_mode()
    return self._bash_mode
end

--- Bash mode is active when the prompt text starts with "!" (leading
--- whitespace ignored), mirroring the pi TUI's editor behavior.
---@return boolean
function Prompt:_compute_bash_mode()
    if not self._buf or not vim.api.nvim_buf_is_valid(self._buf) then
        return false
    end
    local text = table.concat(vim.api.nvim_buf_get_lines(self._buf, 0, -1, false), "\n")
    return text:match("^%s*!") ~= nil
end

--- Recompute bash mode from the buffer text and notify on change. Called on
--- text changes; also invoked explicitly after programmatic edits since
--- TextChangedI is deferred and may not have fired yet (gotcha G4).
function Prompt:_refresh_bash_mode()
    local is_bash = self:_compute_bash_mode()
    if is_bash == self._bash_mode then
        return
    end
    self._bash_mode = is_bash
    if self._on_bash_mode_change then
        self._on_bash_mode_change(is_bash)
    end
end

--- Current prompt buffer text without trimming, used as the draft during history navigation.
---@return string
function Prompt:draft_text()
    if not self._buf or not vim.api.nvim_buf_is_valid(self._buf) then
        return ""
    end
    return table.concat(vim.api.nvim_buf_get_lines(self._buf, 0, -1, false), "\n")
end

---@return string
function Prompt:text()
    return vim.fn.trim(self:draft_text())
end

--- Record submitted text and leave history-navigation mode.
---@param text string
function Prompt:record_history(text)
    local store = self:_history_store()
    if store and text ~= "" then
        store:add(text)
    end
    if self._history_nav then
        self._history_nav:reset()
    end
end

---@return boolean
function Prompt:is_navigating_history()
    local nav = self:_nav()
    return nav ~= nil and nav:navigating()
end

--- Replace the prompt with a history or tree-navigation draft. The write is
--- scheduled because expression mappings cannot modify their buffer directly.
---@param text string
function Prompt:set_draft(text)
    local buf = self._buf
    if not buf or not vim.api.nvim_buf_is_valid(buf) then
        return
    end
    self._last_applied_text = text
    vim.schedule(function()
        if not vim.api.nvim_buf_is_valid(buf) then
            return
        end
        local lines = vim.split(text, "\n", { plain = true })
        vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
        self._view:move_cursor_to_end(lines)
    end)
end

--- Recall the previous (older) prompt into the prompt buffer.
---@return boolean handled
function Prompt:history_prev()
    local nav = self:_nav()
    if not nav then
        return false
    end
    local entry = nav:prev(self:draft_text())
    if entry == nil then
        return false
    end
    self:set_draft(entry)
    return true
end

--- Recall the next (newer) prompt, restoring the draft at the present.
---@return boolean handled
function Prompt:history_next()
    local nav = self:_nav()
    if not nav then
        return false
    end
    local entry = nav:next()
    if entry == nil then
        return false
    end
    self:set_draft(entry)
    return true
end

function Prompt:clear_text()
    if self._buf and vim.api.nvim_buf_is_valid(self._buf) then
        vim.api.nvim_buf_set_lines(self._buf, 0, -1, false, { "" })
        self:_refresh_bash_mode()
        self:_refresh_view()
    end
end

--- Replace the prompt contents (used to restore a submission that a pi
--- extension aborted, e.g. the vision fallback fast-fail).
---@param text string
function Prompt:set_text(text)
    if self._buf and vim.api.nvim_buf_is_valid(self._buf) then
        local lines = text == "" and { "" } or vim.split(text, "\n", { plain = true })
        vim.api.nvim_buf_set_lines(self._buf, 0, -1, false, lines)
        self:_refresh_bash_mode()
        self:_refresh_view()
        self:_save_draft()
    end
end

--- Anchor unsent-draft persistence to a workspace cwd. Called by the session
--- manager right after the chat is created, once the cwd is known. Restores a
--- draft saved before a restart (at most once per process) from this
--- workspace's draft file — never from another project's.
---@param cwd string
function Prompt:set_workspace(cwd)
    self._cwd = cwd
    Draft.set_workspace(cwd)
    local draft_cfg = Config.options.prompt and Config.options.prompt.draft
    if not draft_cfg or draft_cfg.enabled == false then
        return
    end
    if not self._buf or not vim.api.nvim_buf_is_valid(self._buf) then
        return
    end
    local draft = Draft.restore_once()
    if draft and draft ~= "" then
        vim.api.nvim_buf_set_lines(self._buf, 0, -1, false, vim.split(draft, "\n", { plain = true }))
        self:_refresh_bash_mode()
        self:_refresh_view()
    end
end

--- Persist the current prompt text as the unsent draft (empty text clears it).
--- Called (debounced) on text changes; exposed as a method so the save logic is
--- testable independent of the TextChanged event.
function Prompt:_save_draft()
    if not self._buf or not vim.api.nvim_buf_is_valid(self._buf) then
        return
    end
    local text = table.concat(vim.api.nvim_buf_get_lines(self._buf, 0, -1, false), "\n")
    Draft.save(vim.trim(text) == "" and "" or text)
end

return Prompt
