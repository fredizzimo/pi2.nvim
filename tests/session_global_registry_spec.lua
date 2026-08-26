-- Live sessions are global objects while tabs are independent views. A tab may
-- select any live session regardless of cwd, multiple tabs may select the same
-- session, and closing the last view must leave an orphan available to select.

local Config = require("pi.config")
local Rpc = require("pi.rpc")
local Sessions = require("pi.sessions.manager")

Config.setup({ prompt = { auto_insert = false } })

local real_rpc = { start = Rpc.start, stop = Rpc.stop, send = Rpc.send }
local start_tab
local created_tabs
local stopped

local function install_stubs()
    created_tabs = {}
    stopped = {}

    Rpc.start = function(self)
        self._job_id = 1000 + #created_tabs
        return true
    end
    Rpc.stop = function(self)
        stopped[self] = true
        self._job_id = nil
        self._pending = {}
    end
    Rpc.send = function(self, cmd, callback)
        if not self._job_id then
            return false
        end
        local responses = {
            get_commands = { type = "response", success = true, data = { commands = {} } },
            get_state = { type = "response", success = true, data = {} },
        }
        if callback and responses[cmd.type] then
            local response = responses[cmd.type]
            vim.schedule(function()
                callback(response)
            end)
        end
        return true
    end
end

local function new_tab(cwd)
    vim.cmd("tabnew")
    local tab = vim.api.nvim_get_current_tabpage()
    created_tabs[#created_tabs + 1] = tab
    vim.cmd("tcd " .. vim.fn.fnameescape(cwd))
    return tab
end

local function close_tab(tab)
    if not vim.api.nvim_tabpage_is_valid(tab) then
        return
    end
    vim.api.nvim_set_current_tabpage(tab)
    vim.cmd("tabclose")
    Sessions.cleanup()
end

local function restore_stubs()
    vim.api.nvim_set_current_tabpage(start_tab)
    for i = #created_tabs, 1, -1 do
        close_tab(created_tabs[i])
    end
    if Sessions.shutdown then
        Sessions.shutdown()
    end
    Rpc.start = real_rpc.start
    Rpc.stop = real_rpc.stop
    Rpc.send = real_rpc.send
end

local function normalized(path)
    return vim.fs.normalize(vim.fn.fnamemodify(path, ":p"))
end

describe("global live-session registry", function()
    before_each(function()
        start_tab = vim.api.nvim_get_current_tabpage()
        install_stubs()
    end)

    after_each(function()
        restore_stubs()
    end)

    it("selects a session created in another cwd without changing its cwd", function()
        local root = vim.fn.tempname()
        local first_dir = root .. "/first"
        local second_dir = root .. "/second"
        vim.fn.mkdir(first_dir, "p")
        vim.fn.mkdir(second_dir, "p")
        local first_tab = new_tab(first_dir)
        local session = assert(Sessions.get_or_create())
        local second_tab = new_tab(second_dir)

        assert.is_true(Sessions.activate(session))

        assert.are.equal(session, Sessions.get())
        assert.are.equal(normalized(first_dir), session.cwd)
        assert.are.equal(
            normalized(second_dir),
            normalized(vim.fn.getcwd(-1, vim.api.nvim_tabpage_get_number(second_tab)))
        )
        assert.is_true(vim.api.nvim_tabpage_is_valid(first_tab))
    end)

    it("allows one session to be selected and displayed in multiple tabs", function()
        local first_tab = new_tab(vim.fn.getcwd())
        local session = assert(Sessions.get_or_create())
        session.chat:view():show()
        local prompt_buf = session.chat:prompt_buf()
        local first_prompt_win = assert(vim.fn.win_findbuf(prompt_buf)[1])
        local second_tab = new_tab(vim.fn.getcwd())

        assert.is_true(Sessions.activate(session))
        local second_prompt_win
        for _, win in ipairs(vim.fn.win_findbuf(prompt_buf)) do
            if vim.api.nvim_win_get_tabpage(win) == second_tab then
                second_prompt_win = win
                break
            end
        end
        assert.is_not_nil(second_prompt_win)

        assert.are.equal(session, Sessions.get(first_tab))
        assert.are.equal(session, Sessions.get(second_tab))
        assert.is_not.equal(first_prompt_win, second_prompt_win)
        assert.are.equal(first_tab, vim.api.nvim_win_get_tabpage(first_prompt_win))
        assert.are.equal(second_tab, vim.api.nvim_win_get_tabpage(second_prompt_win))
        assert.are.equal(session.chat:prompt_buf(), vim.api.nvim_win_get_buf(first_prompt_win))
        assert.are.equal(session.chat:prompt_buf(), vim.api.nvim_win_get_buf(second_prompt_win))
    end)

    it("records the most recent tab where a session was activated", function()
        local first_tab = new_tab(vim.fn.getcwd())
        local session = assert(Sessions.get_or_create())
        local second_tab = new_tab(vim.fn.getcwd())

        assert.is_true(Sessions.activate(session))

        assert.are.equal(second_tab, session.last_active_tab)
        assert.is_nil(session.tab)
        assert.are.equal(session, Sessions.get(first_tab))
        assert.are.equal(session, Sessions.get(second_tab))
    end)

    it("keeps an orphan alive and globally listed after its last tab closes", function()
        local owner_tab = new_tab(vim.fn.getcwd())
        local session = assert(Sessions.get_or_create())
        vim.api.nvim_set_current_tabpage(start_tab)

        close_tab(owner_tab)

        assert.is_nil(Sessions.get())
        assert.same({ session }, Sessions.list())
        assert.is_true(session.rpc:is_running())
        assert.is_nil(stopped[session.rpc])
    end)

    it("lists every live session once in stable creation order across tabs and cwds", function()
        local root = vim.fn.tempname()
        vim.fn.mkdir(root .. "/one", "p")
        vim.fn.mkdir(root .. "/two", "p")
        new_tab(root .. "/one")
        local first = assert(Sessions.get_or_create())
        new_tab(root .. "/two")
        local second = assert(Sessions.get_or_create())
        assert.is_true(Sessions.activate(first))

        assert.same({ first, second }, Sessions.list())
    end)

    it("keeps the selected session when tab-local cwd changes", function()
        local root = vim.fn.tempname()
        vim.fn.mkdir(root .. "/before", "p")
        vim.fn.mkdir(root .. "/after", "p")
        new_tab(root .. "/before")
        local session = assert(Sessions.get_or_create())

        vim.cmd("tcd " .. vim.fn.fnameescape(root .. "/after"))
        Sessions.cleanup()

        assert.are.equal(session, Sessions.get())
        assert.are.equal(normalized(root .. "/before"), session.cwd)
    end)

    it("uses fixed internal buffer names independent of the backend session title", function()
        new_tab(vim.fn.getcwd())
        local session = assert(Sessions.get_or_create())
        local history_name = "pi://history/" .. session.id
        local prompt_name = "pi://prompt/" .. session.id
        local history_buf = session.chat._history:buf()
        local prompt_buf = session.chat:prompt_buf()

        assert.are.equal(history_name, vim.api.nvim_buf_get_name(history_buf))
        assert.are.equal(prompt_name, vim.api.nvim_buf_get_name(prompt_buf))

        Sessions.handle_event(session, { type = "session_info_changed", name = "Refactor sessions" })

        assert.are.equal(history_name, vim.api.nvim_buf_get_name(history_buf))
        assert.are.equal(prompt_name, vim.api.nvim_buf_get_name(prompt_buf))
    end)

    it("rejects removed custom panel buffer name callbacks", function()
        local ok, err = pcall(Config.setup, {
            panels = {
                history = {
                    name = function()
                        return "history"
                    end,
                },
            },
        })

        assert.is_false(ok)
        assert.is_truthy(tostring(err):find("panels.history.name", 1, true))
    end)
end)
