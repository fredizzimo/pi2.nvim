local Chat = require("pi.sessions.chat")
local Config = require("pi.config")
local Mentions = require("pi.ui.chat.mentions")
local Sessions = require("pi.sessions.manager")

Config.setup({})

---@param mode pi.LayoutMode
---@return pi.Chat
local function new_chat(mode)
    return Chat.new(vim.api.nvim_get_current_tabpage(), mode, {
        send = function()
            return true
        end,
    }, "chat-view-focus")
end

---@param chat pi.Chat
local function delete_chat(chat)
    chat:view():hide()
    pcall(vim.api.nvim_buf_delete, chat._attachments:buf(), { force = true })
    pcall(vim.api.nvim_buf_delete, chat._history:buf(), { force = true })
    pcall(vim.api.nvim_buf_delete, chat._prompt:buf(), { force = true })
end

local function new_editor_win()
    vim.cmd("new")
    return vim.api.nvim_get_current_win()
end

local function prompt_win(chat)
    for _, win in ipairs(vim.api.nvim_list_wins()) do
        if vim.api.nvim_win_get_buf(win) == chat:prompt_buf() then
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

describe("chat view focus", function()
    local alternate_win
    local chat
    local editor_win
    local original_cmd
    local original_get_or_create
    local original_prompt

    before_each(function()
        original_cmd = vim.cmd
        original_get_or_create = Sessions.get_or_create
        original_prompt = Config.options.prompt
        Config.options.prompt = vim.tbl_deep_extend("force", {}, original_prompt, { auto_insert = true })
        alternate_win = vim.api.nvim_get_current_win()
        editor_win = new_editor_win()
    end)

    after_each(function()
        Config.options.prompt = original_prompt
        Sessions.get_or_create = original_get_or_create
        vim.cmd = original_cmd
        if chat then
            delete_chat(chat)
        end
        if editor_win and vim.api.nvim_win_is_valid(editor_win) then
            pcall(vim.api.nvim_win_close, editor_win, true)
        end
    end)

    for _, value in ipairs({ "side", "float" }) do
        local mode = value

        it("showing the " .. mode .. " chat does not enter its windows", function()
            chat = new_chat(mode)
            local commands = {}
            vim.cmd = record_insert_commands(commands)

            chat:view():show()
            vim.wait(100)

            assert.are.equal(editor_win, vim.api.nvim_get_current_win())
            assert.are.equal(alternate_win, vim.fn.win_getid(vim.fn.winnr("#")))
            assert.is_true(chat:view():is_visible())
            assert.are.same({}, commands)
        end)

        it("showing and focusing the " .. mode .. " chat enters insert mode once", function()
            chat = new_chat(mode)
            local commands = {}
            vim.cmd = record_insert_commands(commands)

            chat:view():show_and_focus()
            vim.wait(100)

            assert.are.equal(prompt_win(chat), vim.api.nvim_get_current_win())
            assert.are.same({ "startinsert" }, commands)
        end)
    end

    it("focusing an already current prompt enters insert mode once", function()
        chat = new_chat("side")
        chat:view():show()
        local win = prompt_win(chat)
        assert.is_not_nil(win)
        vim.api.nvim_set_current_win(win)
        vim.wait(100)
        local commands = {}
        vim.cmd = record_insert_commands(commands)

        chat:view():focus_prompt()
        vim.wait(100)

        assert.are.same({ "startinsert" }, commands)
    end)

    it("a no-focus mention preserves the active window regardless of chat visibility", function()
        local path = vim.fn.tempname()
        vim.fn.writefile({ "mention target" }, path)
        chat = new_chat("side")
        Sessions.get_or_create = function()
            return { chat = chat }
        end

        for _, initially_visible in ipairs({ false, true }) do
            if initially_visible then
                chat:view():show()
                vim.api.nvim_set_current_win(editor_win)
            end

            Mentions.send({ path = path }, { focus = false })
            vim.wait(100)

            assert.are.equal(editor_win, vim.api.nvim_get_current_win())
            assert.is_true(chat:view():is_visible())
            chat:view():hide()
        end

        os.remove(path)
    end)
end)
