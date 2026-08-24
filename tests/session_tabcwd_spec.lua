local Config = require("pi.config")
local Rpc = require("pi.rpc")
local Sessions = require("pi.sessions.manager")

Config.setup({ prompt = { auto_insert = false } })

local real_rpc = { start = Rpc.start, stop = Rpc.stop, send = Rpc.send }
local start_tab
local created_tab

local function normalized(path)
    return vim.fs.normalize(vim.fn.fnamemodify(path, ":p"))
end

describe("session tab-local cwd", function()
    before_each(function()
        start_tab = vim.api.nvim_get_current_tabpage()
        Rpc.start = function(self)
            self._job_id = 999
            return true
        end
        Rpc.stop = function(self)
            self._job_id = nil
            self._pending = {}
        end
        Rpc.send = function()
            return true
        end
    end)

    after_each(function()
        Sessions.stop()
        vim.api.nvim_set_current_tabpage(start_tab)
        if created_tab and vim.api.nvim_tabpage_is_valid(created_tab) then
            vim.api.nvim_set_current_tabpage(created_tab)
            vim.cmd("tabclose")
        end
        created_tab = nil
        Rpc.start = real_rpc.start
        Rpc.stop = real_rpc.stop
        Rpc.send = real_rpc.send
    end)

    it("captures normalized tab-local cwd and ignores window-local cwd", function()
        local root = vim.fn.tempname()
        local tab_dir = root .. "/tab/../tab"
        local local_dir = root .. "/window"
        vim.fn.mkdir(root .. "/tab", "p")
        vim.fn.mkdir(local_dir, "p")
        vim.cmd("tabnew")
        created_tab = vim.api.nvim_get_current_tabpage()
        vim.cmd("tcd " .. vim.fn.fnameescape(tab_dir))
        vim.cmd("lcd " .. vim.fn.fnameescape(local_dir))

        local session = assert(Sessions.get_or_create())

        assert.are.equal(normalized(root .. "/tab"), session.cwd)
        assert.are.equal(session.cwd, session.rpc._cwd)
    end)
end)
