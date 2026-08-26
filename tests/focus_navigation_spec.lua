local Chat = require("pi.sessions.chat")
local Config = require("pi.config")
local Manager = require("pi.sessions.manager")
local Pi = require("pi")

---@param mode pi.LayoutMode
---@return pi.Chat
local function new_chat(mode)
    local chat = Chat.new(vim.api.nvim_get_current_tabpage(), mode, {
        send = function()
            return true
        end,
    }, "focus-navigation-" .. mode)
    Manager.get = function()
        return { chat = chat }
    end
    return chat
end

---@param chat pi.Chat
local function delete_chat(chat)
    chat:view():hide()
    pcall(vim.api.nvim_buf_delete, chat._attachments:buf(), { force = true })
    pcall(vim.api.nvim_buf_delete, chat._history:buf(), { force = true })
    pcall(vim.api.nvim_buf_delete, chat._prompt:buf(), { force = true })
end

---@param chat pi.Chat
local function add_attachment(chat)
    chat._attachments:_add_item("image.png", "data", "image/png", 4)
end

---@param chat pi.Chat
---@return integer?
local function panel_win(buf)
    for _, win in ipairs(vim.api.nvim_list_wins()) do
        if vim.api.nvim_win_get_buf(win) == buf then
            return win
        end
    end
    return nil
end

local function attachments_win(chat)
    return panel_win(chat._attachments:buf())
end

---@param win integer
local function focus(win)
    vim.api.nvim_set_current_win(win)
    vim.wait(50)
end

---@param expected integer
local function assert_focused(expected)
    assert.are.equal(expected, vim.api.nvim_get_current_win())
end

describe("layout-aware chat focus navigation", function()
    local original_auto_insert
    local original_cmd
    local original_get
    local chat

    before_each(function()
        original_auto_insert = Config.options.prompt.auto_insert
        original_cmd = vim.cmd
        original_get = Manager.get
        Config.options.prompt.auto_insert = false
    end)

    after_each(function()
        Manager.get = original_get
        Config.options.prompt.auto_insert = original_auto_insert
        vim.cmd = original_cmd
        if chat then
            delete_chat(chat)
        end
    end)

    describe("in float layout", function()
        it("moves through every adjacent visible panel", function()
            chat = new_chat("float")
            chat:view():show()
            add_attachment(chat)
            local history = assert(panel_win(chat._history:buf()))
            local prompt = assert(panel_win(chat._prompt:buf()))
            local attachments = assert(attachments_win(chat))

            focus(history)
            Pi.focus_down()
            assert_focused(prompt)
            Pi.focus_down()
            assert_focused(attachments)
            Pi.focus_up()
            assert_focused(prompt)
            Pi.focus_up()
            assert_focused(history)
        end)

        it("uses only panels that are visible", function()
            chat = new_chat("float")
            chat:view():show()
            local history = assert(panel_win(chat._history:buf()))
            local prompt = assert(panel_win(chat._prompt:buf()))
            assert.is_nil(attachments_win(chat))

            focus(history)
            Pi.focus_down()
            assert_focused(prompt)
            Pi.focus_up()
            assert_focused(history)
        end)

        it("delegates to native navigation at the stack boundaries", function()
            chat = new_chat("float")
            chat:view():show()
            add_attachment(chat)
            local history = assert(panel_win(chat._history:buf()))
            local attachments = assert(attachments_win(chat))
            local commands = {}

            focus(history)
            vim.cmd = function(command)
                commands[#commands + 1] = command
            end
            Pi.focus_up()
            vim.cmd = original_cmd
            focus(attachments)
            vim.cmd = function(command)
                commands[#commands + 1] = command
            end
            Pi.focus_down()

            assert.are.same({ "wincmd k", "wincmd j" }, commands)
        end)
    end)

    it("delegates side layout navigation to native window commands", function()
        chat = new_chat("side")
        chat:view():show()
        local prompt = assert(panel_win(chat._prompt:buf()))
        local commands = {}

        focus(prompt)
        vim.cmd = function(command)
            commands[#commands + 1] = command
        end
        Pi.focus_up()
        Pi.focus_down()

        assert.are.same({ "wincmd k", "wincmd j" }, commands)
    end)

    it("delegates navigation outside the active chat panels", function()
        chat = new_chat("float")
        local editor = vim.api.nvim_get_current_win()
        chat:view():show()
        local commands = {}

        focus(editor)
        vim.cmd = function(command)
            commands[#commands + 1] = command
        end
        Pi.focus_up()
        Pi.focus_down()

        assert.are.same({ "wincmd k", "wincmd j" }, commands)
    end)

    it("delegates navigation without an active session", function()
        local commands = {}
        Manager.get = function()
            return nil
        end
        vim.cmd = function(command)
            commands[#commands + 1] = command
        end

        Pi.focus_up()
        Pi.focus_down()

        assert.are.same({ "wincmd k", "wincmd j" }, commands)
    end)
end)
