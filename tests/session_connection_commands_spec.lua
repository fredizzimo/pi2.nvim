-- Session-transition commands accept connection=new and forward the same
-- new_connection option exposed by the Lua API.

describe("session connection command flags", function()
    local real_pi
    local real_commands
    local real_create_user_command
    local callbacks
    local completions
    local calls

    before_each(function()
        callbacks = {}
        completions = {}
        calls = {}
        real_pi = package.loaded["pi"]
        real_commands = package.loaded["pi.commands"]
        real_create_user_command = vim.api.nvim_create_user_command

        package.loaded["pi"] = {
            toggle = function() end,
            continue_session = function(opts)
                calls.continue_opts = opts
            end,
            resume_session = function(opts)
                calls.resume_opts = opts
            end,
            new_session = function(opts)
                calls.new_opts = opts
            end,
        }
        vim.api.nvim_create_user_command = function(name, callback, opts)
            callbacks[name] = callback
            completions[name] = opts.complete
        end
        package.loaded["pi.commands"] = nil
        require("pi.commands").setup()
    end)

    after_each(function()
        package.loaded["pi"] = real_pi
        package.loaded["pi.commands"] = real_commands
        vim.api.nvim_create_user_command = real_create_user_command
    end)

    it("PiNewSession forwards connection=new", function()
        callbacks.PiNewSession({ args = "connection=new" })

        assert.are.same({ new_connection = true }, calls.new_opts)
    end)

    it("PiResume combines layout and connection options", function()
        callbacks.PiResume({ args = "layout=float connection=new" })

        assert.are.same({ layout = "float", new_connection = true }, calls.resume_opts)
    end)

    it("PiContinue keeps the default in-place when connection is omitted", function()
        callbacks.PiContinue({ args = "layout=side" })

        assert.are.same({ layout = "side" }, calls.continue_opts)
    end)

    it("session commands complete connection=new", function()
        assert.is_true(vim.tbl_contains(completions.PiNewSession("connection=", "", 0), "connection=new"))
        assert.is_true(vim.tbl_contains(completions.PiResume("connection=", "", 0), "connection=new"))
        assert.is_true(vim.tbl_contains(completions.PiContinue("connection=", "", 0), "connection=new"))
    end)
end)
