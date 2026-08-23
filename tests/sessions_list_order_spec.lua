-- The global live-session registry has one workflow-neutral creation order.
-- Tab insertion and :tabmove only rearrange views; neither operation reorders
-- live session objects. These specs drive the real manager against stubbed RPC.

local Config = require("pi.config")
local Rpc = require("pi.rpc")
local Sessions = require("pi.sessions.manager")

Config.setup({})

local real_rpc = { start = Rpc.start, stop = Rpc.stop, send = Rpc.send }

local function install_stub()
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
        if not cmd.id then
            cmd.id = self._tab .. ":" .. self._req_id
            self._req_id = self._req_id + 1
        end
        if callback then
            vim.schedule(function()
                callback({ type = "response", success = true, data = {} })
            end)
        end
        return true
    end
end

local function restore_stub()
    Rpc.start = real_rpc.start
    Rpc.stop = real_rpc.stop
    Rpc.send = real_rpc.send
end

--- Tabpage handles in current visual order.
local function visual_tabs()
    return vim.api.nvim_list_tabpages()
end

--- Tab handles of Sessions.list(), in listing order.
local function listed_tabs()
    local tabs = {}
    for _, session in ipairs(Sessions.list()) do
        tabs[#tabs + 1] = session.last_active_tab
    end
    return tabs
end

describe("global sessions list order", function()
    local start_tab

    before_each(function()
        install_stub()
        start_tab = vim.api.nvim_get_current_tabpage()
    end)

    after_each(function()
        Sessions.shutdown()
        for _, tab in ipairs(visual_tabs()) do
            if tab ~= start_tab and vim.api.nvim_tabpage_is_valid(tab) then
                vim.api.nvim_set_current_tabpage(tab)
                vim.cmd("tabclose!")
            end
        end
        vim.api.nvim_set_current_tabpage(start_tab)
        restore_stub()
    end)

    it("lists sessions in creation order", function()
        local expected = {}
        expected[#expected + 1] = assert(Sessions.get_or_create()).last_active_tab
        vim.cmd("tabnew")
        expected[#expected + 1] = assert(Sessions.get_or_create()).last_active_tab
        vim.cmd("tabnew")
        expected[#expected + 1] = assert(Sessions.get_or_create()).last_active_tab

        assert.are.same(expected, listed_tabs())
    end)

    it("keeps creation order when a new tab is inserted mid-list", function()
        local expected = {}
        expected[#expected + 1] = assert(Sessions.get_or_create()).last_active_tab
        vim.cmd("tabnew")
        expected[#expected + 1] = assert(Sessions.get_or_create()).last_active_tab

        vim.cmd("tabfirst")
        vim.cmd("tabnew")
        expected[#expected + 1] = assert(Sessions.get_or_create()).last_active_tab

        assert.are.same(expected, listed_tabs())
    end)

    it("keeps creation order after :tabmove", function()
        local expected = {}
        expected[#expected + 1] = assert(Sessions.get_or_create()).last_active_tab
        vim.cmd("tabnew")
        expected[#expected + 1] = assert(Sessions.get_or_create()).last_active_tab
        vim.cmd("tabnew")
        expected[#expected + 1] = assert(Sessions.get_or_create()).last_active_tab

        vim.cmd("tabfirst")
        vim.cmd("tabnext 3")
        vim.cmd("tabmove 0")

        assert.are.same(expected, listed_tabs())
    end)
end)
