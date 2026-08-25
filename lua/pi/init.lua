--- Pi public API.

---@class Pi
local M = {}

local Config = require("pi.config")

local is_initialized = false

---@param chat pi.Chat
---@param mode? pi.LayoutMode
local function show_chat(chat, mode)
    local view = chat:view()
    if mode and view:layout() ~= mode then
        view:set_layout(mode)
        view:focus_prompt()
    else
        view:ensure_shown_and_focus_prompt()
    end
end

---@param opts? pi.Options
function M.setup(opts)
    Config.setup(opts)

    if is_initialized then
        return
    end

    is_initialized = true

    vim.treesitter.language.register("markdown", require("pi.filetypes").history)
    require("pi.ui.highlights").setup()
    require("pi.attention").setup_autocmds()
    require("pi.sessions.manager").setup_autocmds()
    require("pi.commands").setup()
    require("pi.ui.winfix").setup()
    require("pi.paste").setup()
end

--- Show the chat and focus the prompt. Creates a session if none exists.
---@param opts? pi.SessionCreateOpts
function M.show(opts)
    local Sessions = require("pi.sessions.manager")
    local existing = Sessions.get()
    if existing then
        show_chat(existing.chat, opts and opts.layout or nil)
        return
    end

    local session = Sessions.get_or_create(opts)
    if session then
        session.chat:view():ensure_shown_and_focus_prompt()
    end
end

--- Toggle the chat. If a layout is given and the chat is visible in another
--- layout, switch to that layout instead of hiding. Creates a session if none exists.
---@param opts? pi.SessionCreateOpts
function M.toggle(opts)
    local Sessions = require("pi.sessions.manager")
    local existing = Sessions.get()
    if not existing then
        local session = Sessions.get_or_create(opts)
        if session then
            session.chat:view():ensure_shown_and_focus_prompt()
        end
        return
    end

    local requested_layout = opts and opts.layout or nil
    local view = existing.chat:view()
    if view:is_visible() then
        if requested_layout and view:layout() ~= requested_layout then
            view:set_layout(requested_layout)
            view:focus_prompt()
        else
            view:hide()
        end
        return
    end

    show_chat(existing.chat, requested_layout)
end

--- Continue the most recent session for the current cwd.
---@param opts? pi.SessionCreateOpts
function M.continue_session(opts)
    require("pi.sessions.manager").continue_session(opts)
end

--- Show a picker to resume a past session.
---@param opts? pi.SessionCreateOpts
function M.resume_session(opts)
    require("pi.sessions.manager").resume_session(opts)
end

--- Toggle chat visibility. No-op if no session exists.
function M.toggle_chat()
    local session = require("pi.sessions.manager").get()
    if not session then
        return
    end
    session.chat:view():toggle()
end

--- Toggle between side and float layout. No-op if no session exists.
--- If given, callback runs after pi has switched layouts, focused the new
--- prompt window, and requested insert mode.
---@param cb? fun(layout: pi.LayoutMode)
function M.toggle_layout(cb)
    local session = require("pi.sessions.manager").get()
    if not session then
        return
    end
    local view = session.chat:view()
    if cb then
        view:toggle_layout(function()
            cb(view:layout())
        end)
    else
        view:toggle_layout()
    end
end

--- Check whether the chat is currently visible.
---@return boolean
function M.is_visible()
    local session = require("pi.sessions.manager").get()
    return session ~= nil and session.chat:view():is_visible()
end

--- Return the current chat layout mode.
--- Returns nil if no session is active.
---@return pi.LayoutMode?
function M.layout()
    local session = require("pi.sessions.manager").get()
    if not session then
        return nil
    end
    return session.chat:view():layout()
end

--- Advance the active chat's timer-backed double-Escape abort gesture.
--- Unlike abort(), the first call only arms the gesture while the agent is
--- streaming or auto-retrying; a second call within the configured timeout
--- aborts. When called from insert mode, it also leaves insert synchronously.
function M.abort_gesture()
    local session = require("pi.sessions.manager").get()
    if session then
        session.chat:abort_gesture()
    end
end

--- Submit the active prompt.
function M.submit()
    local session = require("pi.sessions.manager").get()
    if session then
        session.chat:submit()
    end
end

--- Submit the active prompt as a follow-up.
function M.submit_follow_up()
    local session = require("pi.sessions.manager").get()
    if session then
        session.chat:submit_follow_up()
    end
end

--- Recall the previous prompt-history entry.
---@return boolean changed
function M.prompt_history_previous()
    local session = require("pi.sessions.manager").get()
    return session ~= nil and session.chat:history_prev() or false
end

--- Recall the next prompt-history entry.
---@return boolean changed
function M.prompt_history_next()
    local session = require("pi.sessions.manager").get()
    return session ~= nil and session.chat:history_next() or false
end

--- Toggle the expandable history block under the cursor.
---@return boolean changed
function M.toggle_history_block()
    local session = require("pi.sessions.manager").get()
    return session ~= nil and session.chat:toggle_block_under_cursor() or false
end

--- Remove the attachment under the cursor.
function M.remove_attachment()
    local session = require("pi.sessions.manager").get()
    if session then
        session.chat:remove_attachment_under_cursor()
    end
end

--- Abort the current agent operation.
function M.abort()
    local session = require("pi.sessions.manager").get()
    if session and session.rpc:is_running() then
        require("pi.attention").clear_session(session)
        session.rpc:send({ type = "abort" })
    end
end

--- Abort a running direct bash command (! prefix).
function M.abort_bash()
    local session = require("pi.sessions.manager").get()
    if session and session.rpc:is_running() then
        session.rpc:send({ type = "abort_bash" })
    end
end

--- Cancel an in-progress auto-retry backoff (the "Retrying…" state). Only
--- takes effect while the core is between retry attempts; the retry is
--- cancelled and the failed turn ends. Sent by the double-<Esc> abort gesture
--- during the retry window.
function M.abort_retry()
    local session = require("pi.sessions.manager").get()
    if session and session.rpc:is_running() then
        session.rpc:send({ type = "abort_retry" })
    end
end

--- Stop the process and close the chat.
function M.stop()
    require("pi.sessions.manager").stop()
end

--- Open the next queued π attention request.
---@return boolean opened
function M.attention()
    return require("pi.attention").open_next()
end

--- Count active attention requests globally.
--- The tab argument is retained for compatibility and does not filter the count.
---@param tab? pi.TabId|0
---@return integer
function M.attention_count(tab)
    return require("pi.attention").count(tab)
end

--- Count active attention requests globally.
---@return integer
function M.attention_total()
    return require("pi.attention").total_count()
end

--- Return a snapshot of the current attention state.
---@param current_tab? pi.TabId|0
---@return pi.AttentionState
function M.attention_state(current_tab)
    return require("pi.attention").state(current_tab)
end

---@param tab? pi.TabId|0
---@return boolean
function M.has_attention(tab)
    return require("pi.attention").has_attention(tab)
end

--- Start a new conversation in place, or retain the current one on another connection.
---@param opts? pi.SessionCreateOpts
function M.new_session(opts)
    require("pi.sessions.manager").new_session(opts)
end

--- Navigate the session tree (:PiTree): pick a past conversation point and
--- move the session leaf to it, optionally summarizing the abandoned branch.
function M.tree()
    require("pi.tree").open()
end

--- Toggle the sessions overview list (:PiSessions): a live list of all
--- active sessions with their display name and status (busy/idle/attention).
--- One shared buffer; each tab opens its own window on it.
function M.sessions()
    require("pi.ui.sessions").toggle()
end

--- Review every file changed by the current session (:PiDiff): a floating
--- window with the combined `git diff` of the session's changed files.
--- Untracked files render as full-file additions; <CR>/o jumps to the file
--- and line under the cursor, q closes.
function M.diff_review()
    require("pi.ui.diff_review").open()
end

--- Open the session-list row under the cursor.
function M.session_list_open()
    require("pi.ui.sessions").open_under_cursor()
end

--- Rename the session-list row under the cursor.
function M.session_list_rename()
    require("pi.ui.sessions").rename_under_cursor()
end

--- Refresh session-list names and redraw.
function M.session_list_refresh()
    require("pi.ui.sessions").refresh()
end

--- Close the session list in the current tab.
function M.session_list_close()
    require("pi.ui.sessions").close()
end

--- Toggle help for the current session-list window.
function M.session_list_toggle_help()
    require("pi.ui.sessions").toggle_help()
end

--- Jump to the file under the cursor in either session diff-review pane.
function M.diff_review_jump()
    require("pi.ui.diff_review").jump_under_cursor()
end

--- Scroll the session diff-review pane.
---@param keys "<C-f>"|"<C-b>"|"<C-d>"|"<C-u>"
function M.diff_review_scroll(keys)
    require("pi.ui.diff_review")._scroll_diff(keys)
end

--- Close the session diff review.
function M.diff_review_close()
    require("pi.ui.diff_review").close()
end

--- Toggle thinking block visibility.
function M.toggle_thinking()
    local session = require("pi.sessions.manager").get()
    if session then
        require("pi.thinking").toggle(session)
    end
end

--- Toggle the startup block between compact and expanded.
function M.toggle_startup_details()
    local session = require("pi.sessions.manager").get()
    if session then
        session.chat:toggle_startup_block(false)
    end
end

--- Toggle all expandable history blocks.
---@return boolean changed
function M.toggle_history_blocks()
    local session = require("pi.sessions.manager").get()
    if not session then
        return false
    end
    return session.chat:toggle_history_blocks()
end

--- Cycle to the next thinking level.
function M.cycle_thinking_level()
    local session = require("pi.sessions.manager").get()
    if not session or not session.rpc:is_running() then
        require("pi.notify").warn("No active session")
        return
    end
    require("pi.thinking").cycle(session)
end

--- Select a thinking level from a picker.
function M.select_thinking_level()
    local session = require("pi.sessions.manager").get()
    if not session or not session.rpc:is_running() then
        require("pi.notify").warn("No active session")
        return
    end
    require("pi.thinking").select(session)
end

--- Cycle to the next model.
--- If `models` is configured, cycles within the resolved subset.
function M.cycle_model()
    local session = require("pi.sessions.manager").get()
    if not session or not session.rpc:is_running() then
        require("pi.notify").warn("No active session")
        return
    end
    require("pi.models").cycle(session)
end

--- Select a model from configured models (or all if none configured).
--- Uses Dialog.select for the curated list.
function M.select_model()
    local session = require("pi.sessions.manager").get()
    if not session or not session.rpc:is_running() then
        require("pi.notify").warn("No active session")
        return
    end
    require("pi.models").select(session)
end

--- Select a model from all available models using vim.ui.select (searchable).
function M.select_model_all()
    local session = require("pi.sessions.manager").get()
    if not session or not session.rpc:is_running() then
        require("pi.notify").warn("No active session")
        return
    end
    require("pi.models").select_all(session)
end

--- Send an @-mention to the prompt.
--- With no args or command args: mentions current buffer (with visual selection if any).
--- With a loc table: mentions the given path and optional line range.
---@param args? table|{ path: string, start_line?: integer, end_line?: integer }
---@param opts? { focus?: boolean } default: focus = true
function M.send_mention(args, opts)
    local Mentions = require("pi.ui.chat.mentions")
    if args and args.path then
        Mentions.send(args, opts)
    else
        Mentions.send_current(args, opts)
    end
end

--- Attach an image file to the prompt.
---@param path string
---@return boolean
function M.attach_image(path)
    local session = require("pi.sessions.manager").get()
    if session then
        return session.chat:attach_image(path)
    end
    return false
end

--- Paste an image from clipboard as an attachment.
---@return boolean
function M.paste_image()
    local session = require("pi.sessions.manager").get()
    if session then
        local in_prompt = vim.bo.filetype == require("pi.filetypes").prompt
        local cursor = in_prompt and vim.api.nvim_win_get_cursor(0) or nil
        local ok = session.chat:attach_from_clipboard()
        if ok and cursor then
            vim.schedule(function()
                pcall(vim.api.nvim_win_set_cursor, 0, cursor)
                if Config.options.prompt.auto_insert ~= false then
                    vim.cmd("startinsert")
                end
            end)
        end
        return ok
    end
    return false
end

--- Manually compact conversation context.
---@param custom_instructions? string optional instructions to guide compaction
function M.compact(custom_instructions)
    local Notify = require("pi.notify")
    local session = require("pi.sessions.manager").get()
    if not session or not session.rpc:is_running() then
        Notify.warn("No active session")
        return
    end
    if session.chat:is_streaming() then
        Notify.warn("Cannot compact while streaming")
        return
    end
    if session.chat:is_compacting() then
        Notify.warn("Compaction is already running")
        return
    end

    session.chat:set_compacting(true)
    session.chat:set_status({ type = "compaction" })

    ---@type table
    local cmd = { type = "compact" }
    if custom_instructions and custom_instructions ~= "" then
        cmd.customInstructions = custom_instructions
    end

    local sent = session.rpc:send(cmd, function(res)
        vim.schedule(function()
            if not res.success then
                session.chat:set_compacting(false)
                session.chat:set_status(nil)
                Notify.error("Compaction failed: " .. (res.error or "unknown error"))
            end
        end)
    end)
    if not sent then
        session.chat:set_compacting(false)
        session.chat:set_status(nil)
    end
end

--- Toggle automatic context compaction.
--- Reads the backend's current setting via get_state, then sends
--- set_auto_compaction with the inverted value. On success the statusline is
--- refreshed so its `compaction` component (`(auto)`) reflects the new state.
--- Session-level state is held by the backend, so there is no new config
--- option. Silent no-op when there is no active session.
function M.toggle_auto_compaction()
    local Sessions = require("pi.sessions.manager")
    local session = Sessions.get()
    if not session or not session.rpc:is_running() then
        return
    end
    session.rpc:send({ type = "get_state" }, function(res)
        if not res.success or not res.data or res.data.autoCompactionEnabled == nil then
            return
        end
        local enabled = not res.data.autoCompactionEnabled
        session.rpc:send({ type = "set_auto_compaction", enabled = enabled }, function(res2)
            if not res2.success then
                vim.schedule(function()
                    require("pi.notify").error("Toggle auto compaction failed: " .. (res2.error or "unknown error"))
                end)
                return
            end
            vim.schedule(function()
                Sessions.refresh_state(session)
            end)
        end)
    end)
end

--- Set or show the session display name.
--- With no argument, shows the current name. With a name, sets it.
---@param name? string session name to set (nil to show current)
function M.set_session_name(name)
    local Notify = require("pi.notify")
    local Dialog = require("pi.ui.dialog")
    local session = require("pi.sessions.manager").get()
    if not session or not session.rpc:is_running() then
        Notify.warn("No active session")
        return
    end

    if name and name ~= "" then
        session.rpc:send({ type = "set_session_name", name = name }, function(res)
            vim.schedule(function()
                if res.success then
                    Notify.info("Session name set: " .. name)
                else
                    Notify.error("Failed to set session name: " .. (res.error or "unknown error"))
                end
            end)
        end)
        return
    end

    -- No name provided — prompt for one, pre-filling with current name
    session.rpc:send({ type = "get_state" }, function(res)
        vim.schedule(function()
            if not res.success then
                Notify.error("Failed to get session state")
                return
            end
            Dialog.input({
                title = "Session Name",
                default = res.data and res.data.sessionName or "",
            }, function(value)
                if value and value ~= "" then
                    M.set_session_name(value)
                end
            end)
        end)
    end)
end

--- Toggle RPC debug logging.
function M.toggle_debug()
    require("pi.rpc").toggle_debug()
end

--- Show the current session's stats dashboard (:PiSessionStats): identity,
--- message counts, token usage (with cache split), per-model cost breakdown
--- (via get_entries, port of the TUI's getUsageCostBreakdown), cache re-billed
--- waste, and context-window usage with a threshold-colored bar.
--- Silent no-op without an active session; a failed get_entries degrades to
--- the session-stats-only view.
function M.session_stats()
    local Sessions = require("pi.sessions.manager")
    local session = Sessions.get()
    if not session or not session.rpc:is_running() then
        return
    end

    local Stats = require("pi.stats")
    local Dialog = require("pi.ui.dialog")
    local Notify = require("pi.notify")

    local stats ---@type table?
    local breakdown ---@type pi.StatsCostEntry[]?
    local cache_waste ---@type pi.StatsCacheWaste?

    local function try_show()
        if stats == nil or breakdown == nil or cache_waste == nil then
            return
        end
        local rendered = Stats.render_stats(stats, breakdown, cache_waste)
        vim.schedule(function()
            Dialog.info({
                title = "Pi Session Stats",
                lines = rendered.lines,
                highlights = rendered.highlights,
            })
        end)
    end

    session.rpc:send({ type = "get_session_stats" }, function(res)
        vim.schedule(function()
            if not res.success then
                Notify.error("Failed to get session stats: " .. (res.error or "unknown error"))
                return
            end
            stats = res.data
            try_show()
        end)
    end)

    session.rpc:send({ type = "get_entries" }, function(res)
        vim.schedule(function()
            local entries = res.success and res.data and res.data.entries or {}
            breakdown = Stats.get_usage_cost_breakdown(entries)
            cache_waste = Stats.compute_cache_waste(entries)
            try_show()
        end)
    end)
end

--- Scroll the chat history by a number of lines.
--- Can be called from the prompt buffer to scroll without leaving it.
---@param direction "up"|"down"
---@param lines? integer lines to scroll (default 15)
function M.scroll_chat_history(direction, lines)
    local session = require("pi.sessions.manager").get()
    if session then
        session.chat:scroll_history(direction, lines)
    end
end

--- Scroll the chat history to the bottom (most recent message).
function M.scroll_chat_history_to_bottom()
    local session = require("pi.sessions.manager").get()
    if session then
        session.chat:scroll_history_to_bottom()
    end
end

--- Scroll the chat history to the first agent response in the latest user turn.
function M.scroll_chat_history_to_first_agent_response()
    local session = require("pi.sessions.manager").get()
    if session then
        session.chat:scroll_history_to_first_agent_response()
    end
end

--- Scroll the chat history to the last agent response in the latest user turn.
function M.scroll_chat_history_to_last_agent_response()
    local session = require("pi.sessions.manager").get()
    if session then
        session.chat:scroll_history_to_last_agent_response()
    end
end

--- Focus the chat history window.
function M.focus_chat_history()
    local session = require("pi.sessions.manager").get()
    if session then
        session.chat:view():focus_history()
    end
end

--- Open the file referenced on the chat-history line under the cursor in an
--- editor window (never a π panel). Handles tool path lines, @mentions with an
--- optional #L<line>, and path:line. Returns true when a file was opened.
---@return boolean
function M.goto_file_under_cursor()
    local session = require("pi.sessions.manager").get()
    if session then
        return session.chat:goto_path_at_cursor()
    end
    return false
end

--- Focus the chat prompt window.
function M.focus_chat_prompt()
    local session = require("pi.sessions.manager").get()
    if session then
        session.chat:view():focus_prompt()
    end
end

--- Focus the chat attachments window.
function M.focus_chat_attachments()
    local session = require("pi.sessions.manager").get()
    if session then
        session.chat:view():focus_attachments()
    end
end

--- Focus the previous visible float-chat panel, falling back to native window navigation.
function M.focus_up()
    local session = require("pi.sessions.manager").get()
    if not session or not session.chat:view():focus_relative(-1) then
        vim.cmd("wincmd k")
    end
end

--- Focus the next visible float-chat panel, falling back to native window navigation.
function M.focus_down()
    local session = require("pi.sessions.manager").get()
    if not session or not session.chat:view():focus_relative(1) then
        vim.cmd("wincmd j")
    end
end

--- Invoke an extension command on the current session.
--- Accepts with or without leading "/" (e.g. "toggle-auto-accept" or "/toggle-auto-accept").
---@param command string
function M.invoke(command)
    local session = require("pi.sessions.manager").get()
    if not session or not session.rpc:is_running() then
        require("pi.notify").warn("No active session")
        return
    end
    if command:sub(1, 1) ~= "/" then
        command = "/" .. command
    end
    session.rpc:send({ type = "prompt", message = command })
end

--- Return the list of file paths modified by edit/write tools during the current session.
--- Returns an empty table if no session is active or no files have been changed.
---@return string[]
function M.changed_files()
    local session = require("pi.sessions.manager").get()
    if not session then
        return {}
    end
    return vim.tbl_keys(session.changed_files)
end

return M
