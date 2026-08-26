--- Session-owned prompt buffer and input state.

---@class pi.ChatPrompt
---@field _buf integer
---@field _statusline pi.StatusLine
---@field _attachments pi.ChatAttachments
---@field _tab pi.TabId
---@field _bash_mode boolean
---@field _on_bash_mode_change fun(is_bash: boolean)?
---@field _on_view_change fun()?
local Prompt = {}
Prompt.__index = Prompt

local Ft = require("pi.filetypes")
local Config = require("pi.config")
local Keys = require("pi.keys")
local Decorators = require("pi.ui.chat.decorators")
local Draft = require("pi.draft")
local Paste = require("pi.paste")
local StatusLine = require("pi.ui.chat.statusline")

---@param tab pi.TabId
---@param attachments pi.ChatAttachments
---@param defer_filetype? boolean
---@return pi.ChatPrompt
function Prompt.new(tab, attachments, defer_filetype)
    local self = setmetatable({}, Prompt)
    self._attachments = attachments
    self._tab = tab
    self._bash_mode = false
    self._on_bash_mode_change = nil
    self._on_view_change = nil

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

    self._statusline = StatusLine.new(self._buf, tab, function()
        return nil
    end)

    vim.api.nvim_create_autocmd({ "TextChanged", "TextChangedI" }, {
        buffer = self._buf,
        callback = function()
            self:_refresh_bash_mode()
            self:_notify_view_change()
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

---@param cb fun()
function Prompt:set_on_view_change(cb)
    self._on_view_change = cb
end

function Prompt:_notify_view_change()
    if self._on_view_change then
        self._on_view_change()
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

---@return string
function Prompt:text()
    if not self._buf or not vim.api.nvim_buf_is_valid(self._buf) then
        return ""
    end
    local lines = vim.api.nvim_buf_get_lines(self._buf, 0, -1, false)
    return vim.fn.trim(table.concat(lines, "\n"))
end

function Prompt:clear_text()
    if self._buf and vim.api.nvim_buf_is_valid(self._buf) then
        vim.api.nvim_buf_set_lines(self._buf, 0, -1, false, { "" })
        self:_refresh_bash_mode()
        self:_notify_view_change()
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
        self:_notify_view_change()
        self:_save_draft()
    end
end

--- Anchor unsent-draft persistence to a workspace cwd. Called by the session
--- manager right after the chat is created, once the cwd is known. Restores a
--- draft saved before a restart (at most once per process) from this
--- workspace's draft file — never from another project's.
---@param cwd string
function Prompt:set_workspace(cwd)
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
        self:_notify_view_change()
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
