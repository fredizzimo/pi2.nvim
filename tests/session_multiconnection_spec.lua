-- Multi-connection session transitions retain the current RPC/Chat and activate
-- a separately owned session in the same tab. Omitting new_connection keeps the
-- established in-place behavior.

local Config = require("pi.config")
local Dialog = require("pi.ui.dialog")
local History = require("pi.sessions.history")
local Rpc = require("pi.rpc")
local Sessions = require("pi.sessions.manager")

Config.setup({})

local real_rpc = { start = Rpc.start, stop = Rpc.stop, send = Rpc.send }
local real_confirm = Dialog.confirm
local real_history_list = History.list
local real_select = vim.ui.select

local next_job_id = 1000
local sent = {}
local stopped = {}
local responders = {}
local history_sessions = {}
local selected_index = 1

local function install_stubs()
    next_job_id = 1000
    sent = {}
    stopped = {}
    responders = {}
    history_sessions = {}
    selected_index = 1

    Rpc.start = function(self)
        next_job_id = next_job_id + 1
        self._job_id = next_job_id
        return true
    end
    Rpc.stop = function(self)
        stopped[#stopped + 1] = self
        self._job_id = nil
        self._pending = {}
    end
    Rpc.send = function(self, cmd, callback)
        if not self._job_id then
            return false
        end
        sent[#sent + 1] = { rpc = self, cmd = vim.deepcopy(cmd) }
        local responder = responders[cmd.type]
        if callback and responder then
            local response = responder(cmd, self)
            vim.schedule(function()
                callback(response)
            end)
        end
        return true
    end

    responders.get_commands = function()
        return { type = "response", success = true, data = { commands = {} } }
    end
    responders.get_state = function()
        return {
            type = "response",
            success = true,
            data = {
                sessionFile = "/sessions/current.jsonl",
                messageCount = 0,
                pendingMessageCount = 0,
            },
        }
    end
    responders.abort = function()
        return { type = "response", success = true }
    end
    responders.new_session = function()
        return { type = "response", success = true, data = { cancelled = false } }
    end
    responders.switch_session = function()
        return { type = "response", success = true, data = { cancelled = false } }
    end
    responders.get_messages = function()
        return { type = "response", success = true, data = { messages = {} } }
    end

    Dialog.confirm = function(_, callback)
        callback(true)
    end
    History.list = function()
        return history_sessions
    end
    vim.ui.select = function(items, _, callback)
        callback(items[selected_index])
    end
end

local function restore_stubs()
    -- Drain nested switch/get_messages callbacks before deleting Chat buffers.
    vim.wait(100, function()
        return false
    end)
    while Sessions.get() do
        Sessions.stop()
    end
    Rpc.start = real_rpc.start
    Rpc.stop = real_rpc.stop
    Rpc.send = real_rpc.send
    Dialog.confirm = real_confirm
    History.list = real_history_list
    vim.ui.select = real_select
end

local function wait_or_fail(predicate, message)
    assert(vim.wait(3000, predicate, 10), message)
end

local function commands_for(rpc, type_)
    local out = {}
    for _, entry in ipairs(sent) do
        if entry.rpc == rpc and entry.cmd.type == type_ then
            out[#out + 1] = entry.cmd
        end
    end
    return out
end

local function command_index(rpc, type_)
    for index, entry in ipairs(sent) do
        if entry.rpc == rpc and entry.cmd.type == type_ then
            return index
        end
    end
    return nil
end

local function make_busy(session)
    session.chat._streaming = true
end

local function observe_visibility(session)
    session.hidden = 0
    session.shown = 0
    local view = session.chat:view()
    view.hide = function()
        session.hidden = session.hidden + 1
    end
    view.ensure_shown_and_focus_prompt = function()
        session.shown = session.shown + 1
    end
end

describe("multi-connection session lifecycle", function()
    before_each(function()
        install_stubs()
    end)

    after_each(function()
        restore_stubs()
    end)

    it("confirmed busy new session still aborts before replacing in place", function()
        local source = assert(Sessions.get_or_create())
        make_busy(source)

        Sessions.new_session()

        wait_or_fail(function()
            return command_index(source.rpc, "new_session") ~= nil
        end, "new_session was not sent")
        assert.is_true(command_index(source.rpc, "abort") < command_index(source.rpc, "new_session"))
        assert.are.equal(source, Sessions.get())
        assert.are.equal(1, #Sessions.list())
    end)

    it("resume without an option switches the foreground session in place", function()
        history_sessions = { { path = "/sessions/resume.jsonl", timestamp = "2026-01-01", first_message = "resume" } }
        local source = assert(Sessions.get_or_create())

        Sessions.resume_session()

        wait_or_fail(function()
            return #commands_for(source.rpc, "switch_session") == 1
        end, "switch_session was not sent")
        assert.are.equal(source, Sessions.get())
        assert.are.equal(1, #Sessions.list())
        assert.are.equal("/sessions/resume.jsonl", commands_for(source.rpc, "switch_session")[1].sessionPath)
    end)

    it("continue without an option reuses an eligible empty foreground session", function()
        history_sessions = {
            { path = "/sessions/previous.jsonl", timestamp = "2026-01-01", first_message = "previous" },
        }
        local source = assert(Sessions.get_or_create())

        Sessions.continue_session()

        wait_or_fail(function()
            return #commands_for(source.rpc, "switch_session") == 1
        end, "continue did not switch the empty session")
        assert.are.equal(source, Sessions.get())
        assert.are.equal(1, #Sessions.list())
        assert.are.equal("/sessions/previous.jsonl", commands_for(source.rpc, "switch_session")[1].sessionPath)
    end)

    it("a fresh new connection preserves a busy source and activates a second RPC and Chat", function()
        local source = assert(Sessions.get_or_create())
        make_busy(source)
        observe_visibility(source)

        Sessions.new_session({ new_connection = true })

        wait_or_fail(function()
            return Sessions.get() ~= source
        end, "new connection was not activated")
        local target = assert(Sessions.get())
        assert.is_not.equal(source.id, target.id)
        assert.is_not.equal(source.rpc, target.rpc)
        assert.is_not.equal(source.chat, target.chat)
        assert.are.equal(0, #commands_for(source.rpc, "abort"))
        assert.is_true(source.rpc:is_running())
        assert.are.equal(1, source.hidden)
        assert.are.equal(2, #Sessions.list())
    end)

    it("resume on a new connection preserves a busy source and activates the resumed target", function()
        history_sessions = { { path = "/sessions/resume.jsonl", timestamp = "2026-01-01", first_message = "resume" } }
        local source = assert(Sessions.get_or_create())
        make_busy(source)
        observe_visibility(source)

        Sessions.resume_session({ new_connection = true })

        wait_or_fail(function()
            return Sessions.get() ~= source
        end, "resumed connection was not activated")
        local target = assert(Sessions.get())
        assert.are.equal(0, #commands_for(source.rpc, "abort"))
        assert.are.equal(0, #commands_for(source.rpc, "switch_session"))
        assert.are.equal("/sessions/resume.jsonl", commands_for(target.rpc, "switch_session")[1].sessionPath)
        assert.is_true(source.rpc:is_running())
        assert.are.equal(1, source.hidden)
        assert.are.equal(2, #Sessions.list())
    end)

    it("continue on a new connection preserves a busy source and activates the previous session", function()
        history_sessions = {
            { path = "/sessions/current.jsonl", timestamp = "2026-01-02", first_message = "current" },
            { path = "/sessions/previous.jsonl", timestamp = "2026-01-01", first_message = "previous" },
        }
        local source = assert(Sessions.get_or_create())
        make_busy(source)
        observe_visibility(source)

        Sessions.continue_session({ new_connection = true })

        wait_or_fail(function()
            return Sessions.get() ~= source
        end, "continued connection was not activated")
        local target = assert(Sessions.get())
        assert.are.equal(0, #commands_for(source.rpc, "abort"))
        assert.are.equal(0, #commands_for(source.rpc, "switch_session"))
        assert.are.equal("/sessions/previous.jsonl", commands_for(target.rpc, "switch_session")[1].sessionPath)
        assert.is_true(source.rpc:is_running())
        assert.are.equal(1, source.hidden)
        assert.are.equal(2, #Sessions.list())
    end)

    it("stop removes only the foreground session and activates the most recently used retained session", function()
        local first = assert(Sessions.get_or_create())
        observe_visibility(first)
        Sessions.new_session({ new_connection = true })
        wait_or_fail(function()
            return Sessions.get() ~= first
        end, "second session was not activated")
        local second = assert(Sessions.get())
        observe_visibility(second)
        Sessions.new_session({ new_connection = true })
        wait_or_fail(function()
            return Sessions.get() ~= second
        end, "third session was not activated")
        local third = assert(Sessions.get())
        observe_visibility(third)

        assert.is_true(Sessions.activate(first))
        assert.is_true(Sessions.activate(third))
        Sessions.stop()

        assert.are.equal(first, Sessions.get())
        assert.is_false(third.rpc:is_running())
        assert.is_true(first.rpc:is_running())
        assert.is_true(second.rpc:is_running())
        assert.are.equal(2, #Sessions.list())
        assert.are.equal(2, first.shown) -- explicit activation, then fallback activation
    end)
end)
