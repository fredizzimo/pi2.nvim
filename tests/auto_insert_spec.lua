local Chat = require("pi.sessions.chat")
local Config = require("pi.config")
local Manager = require("pi.sessions.manager")
local Pi = require("pi")

local TAB = 947

---@return pi.Chat
local function new_chat()
    return Chat.new(TAB, "side", {
        send = function()
            return true
        end,
    }, "auto-insert")
end

---@param chat pi.Chat
local function delete_chat(chat)
    chat:view():hide()
    pcall(vim.api.nvim_buf_delete, chat._attachments:buf(), { force = true })
    pcall(vim.api.nvim_buf_delete, chat._history:buf(), { force = true })
    pcall(vim.api.nvim_buf_delete, chat._prompt:buf(), { force = true })
end

---@param chat pi.Chat
local function show_chat(chat)
    chat:view():show()
    vim.wait(100)
end

local function panel_win(buf)
    for _, win in ipairs(vim.api.nvim_list_wins()) do
        if vim.api.nvim_win_get_buf(win) == buf then
            return win
        end
    end
    return nil
end

---@param commands string[]
---@return fun(command: string)
local function record_insert_commands(commands)
    local original = vim.cmd
    return function(command)
        if command == "startinsert" or command == "startinsert!" then
            commands[#commands + 1] = command
            return
        end
        original(command)
    end
end

describe("automatic prompt insert mode", function()
    local original_prompt
    local original_cmd
    local original_get
    local original_get_mode
    local chat
    local commands

    before_each(function()
        original_prompt = Config.options.prompt
        original_cmd = vim.cmd
        original_get = Manager.get
        original_get_mode = vim.api.nvim_get_mode
        commands = {}
    end)

    after_each(function()
        Manager.get = original_get
        vim.api.nvim_get_mode = original_get_mode
        vim.cmd = original_cmd
        if chat then
            delete_chat(chat)
        end
        Config.options.prompt = original_prompt
    end)

    it("is enabled by default", function()
        Config.setup()

        assert.is_true(Config.options.prompt.auto_insert)
    end)

    it("keeps pending insert restoration when the prompt is already in insert mode", function()
        Config.options.prompt = vim.tbl_deep_extend("force", {}, original_prompt, { auto_insert = true })
        chat = new_chat()
        local editor_win = vim.api.nvim_get_current_win()
        show_chat(chat)
        local prompt_win = assert(panel_win(chat:prompt_buf()))
        vim.api.nvim_set_current_win(editor_win)
        chat:view():prompt_view():set_resume_insert("eol")
        vim.api.nvim_get_mode = function()
            return { mode = "i" }
        end
        vim.cmd = record_insert_commands(commands)

        vim.api.nvim_set_current_win(prompt_win)
        vim.wait(100)

        assert.are.same({}, commands)
        assert.are.equal("eol", chat:view():prompt_view():resume_insert())
    end)

    local scenarios = {
        {
            name = "prompt focus follows the configured insert behavior",
            enabled_commands = { "startinsert" },
            run = function()
                chat = new_chat()
                show_chat(chat)
                vim.cmd = record_insert_commands(commands)

                chat:view():focus_prompt()
            end,
        },
        {
            name = "prompt WinEnter restoration follows the configured insert behavior",
            enabled_commands = { "startinsert!" },
            run = function()
                chat = new_chat()
                local editor_win = vim.api.nvim_get_current_win()
                show_chat(chat)
                local prompt_win = assert(panel_win(chat:prompt_buf()))
                vim.api.nvim_set_current_win(editor_win)
                chat:view():prompt_view():set_resume_insert("eol")
                vim.cmd = record_insert_commands(commands)

                vim.api.nvim_set_current_win(prompt_win)
            end,
        },
        {
            name = "history redirection follows the configured insert behavior",
            enabled_commands = { "startinsert" },
            run = function()
                chat = new_chat()
                local editor_win = vim.api.nvim_get_current_win()
                show_chat(chat)
                local history_win = assert(panel_win(chat._history:buf()))
                vim.api.nvim_set_current_win(editor_win)
                vim.cmd = record_insert_commands(commands)

                vim.api.nvim_set_current_win(history_win)
            end,
        },
        {
            name = "attachment focus restoration follows the configured insert behavior",
            enabled_commands = { "startinsert" },
            run = function()
                chat = new_chat()
                show_chat(chat)
                vim.cmd = record_insert_commands(commands)

                chat:view():refresh_attachments()
            end,
        },
        {
            name = "zen entry follows the configured insert behavior",
            enabled_commands = { "startinsert" },
            run = function()
                chat = new_chat()
                show_chat(chat)
                vim.cmd = record_insert_commands(commands)

                chat:view():zen_toggle()
            end,
        },
        {
            name = "clipboard attachment follows the configured insert behavior",
            enabled_commands = {},
            run = function()
                chat = new_chat()
                show_chat(chat)
                chat.attach_from_clipboard = function()
                    return true
                end
                Manager.get = function()
                    return { chat = chat }
                end
                vim.cmd = record_insert_commands(commands)

                assert.is_true(Pi.paste_image())
            end,
        },
    }

    for _, context in ipairs({
        { name = "when automatic insert mode is enabled", auto_insert = true },
        { name = "when automatic insert mode is disabled", auto_insert = false },
    }) do
        local insert_context = context
        describe(insert_context.name, function()
            before_each(function()
                Config.options.prompt = vim.tbl_deep_extend(
                    "force",
                    {},
                    original_prompt,
                    { auto_insert = insert_context.auto_insert }
                )
            end)

            for _, value in ipairs(scenarios) do
                local scenario = value
                it(scenario.name, function()
                    scenario.run()
                    vim.wait(100)

                    local expected = insert_context.auto_insert and scenario.enabled_commands or {}
                    assert.are.same(expected, commands)
                end)
            end
        end)
    end
end)
