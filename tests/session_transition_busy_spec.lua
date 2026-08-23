-- Destructive session transitions must use one authoritative busy predicate.
-- A chat is busy while the agent streams, during retry backoff or compaction,
-- and while a direct bash command runs. :PiNewSession must confirm before
-- replacing any of those states, while an entirely idle chat proceeds directly.

local Config = require("pi.config")
local Dialog = require("pi.ui.dialog")
local Rpc = require("pi.rpc")
local Sessions = require("pi.sessions.manager")

Config.setup({})

local real_rpc = { start = Rpc.start, stop = Rpc.stop, send = Rpc.send }
local real_confirm = Dialog.confirm

local sent = {}
local confirmations = {}

local busy_states = {
    { name = "streaming", field = "_streaming" },
    { name = "retry backoff", field = "_retrying" },
    { name = "compaction", field = "_compacting" },
    { name = "direct bash", field = "_bash_running" },
}

local function install_stubs()
    sent = {}
    confirmations = {}

    Rpc.start = function(self)
        self._job_id = 999
        return true
    end
    Rpc.stop = function(self)
        self._job_id = nil
        self._pending = {}
    end
    Rpc.send = function(self, cmd, callback)
        if not self._job_id then
            return false
        end
        sent[#sent + 1] = vim.deepcopy(cmd)
        if callback and (cmd.type == "get_commands" or cmd.type == "get_state") then
            local response = cmd.type == "get_commands"
                    and { type = "response", success = true, data = { commands = {} } }
                or { type = "response", success = true, data = {} }
            vim.schedule(function()
                callback(response)
            end)
        end
        return true
    end

    Dialog.confirm = function(opts, callback)
        confirmations[#confirmations + 1] = opts
        callback(false)
    end
end

local function restore_stubs()
    Sessions.stop()
    Rpc.start = real_rpc.start
    Rpc.stop = real_rpc.stop
    Rpc.send = real_rpc.send
    Dialog.confirm = real_confirm
end

---@param type string
---@return table?
local function find_sent(type)
    for _, cmd in ipairs(sent) do
        if cmd.type == type then
            return cmd
        end
    end
    return nil
end

describe("destructive session transition busy state", function()
    before_each(function()
        install_stubs()
    end)

    after_each(function()
        restore_stubs()
    end)

    for _, state in ipairs(busy_states) do
        local fixture = state

        it(fixture.name .. " is busy", function()
            local session = assert(Sessions.get_or_create())
            session.chat[fixture.field] = true

            assert.is_true(session.chat:is_busy())
        end)

        it("new session confirms during " .. fixture.name, function()
            local session = assert(Sessions.get_or_create())
            session.chat[fixture.field] = true

            Sessions.new_session()

            assert.are.equal(1, #confirmations)
            assert.is_nil(find_sent("abort"), "cancellation must not abort")
        end)
    end

    it("an idle chat is not busy", function()
        local session = assert(Sessions.get_or_create())

        assert.is_false(session.chat:is_busy())
    end)

    it("new session proceeds directly while idle", function()
        Sessions.get_or_create()

        Sessions.new_session()

        assert.are.equal(0, #confirmations)
        assert.is_not_nil(find_sent("abort"))
    end)
end)
