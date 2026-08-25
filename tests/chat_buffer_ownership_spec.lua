local Chat = require("pi.sessions.chat")

local function new_chat(tab, session_key)
    return Chat.new(tab, "side", {
        send = function()
            return true
        end,
    }, session_key)
end

local function delete_buffers(chat)
    pcall(vim.api.nvim_buf_delete, chat._attachments:buf(), { force = true })
    pcall(vim.api.nvim_buf_delete, chat._history:buf(), { force = true })
    pcall(vim.api.nvim_buf_delete, chat:prompt_buf(), { force = true })
end

describe("chat buffer ownership", function()
    it("a chat requires a session key", function()
        local ok, err = pcall(new_chat, vim.api.nvim_get_current_tabpage(), nil)

        assert.is_false(ok)
        assert.is_truthy(tostring(err):find("session_key", 1, true))
    end)

    it("creating another chat leaves existing chat buffers intact", function()
        local tab = vim.api.nvim_get_current_tabpage()
        local first = new_chat(tab, "first")
        local second = new_chat(tab, "second")

        assert.is_true(vim.api.nvim_buf_is_valid(first._history:buf()))
        assert.is_true(vim.api.nvim_buf_is_valid(first:prompt_buf()))
        assert.is_not.equal(first._history:buf(), second._history:buf())
        assert.is_not.equal(first:prompt_buf(), second:prompt_buf())

        delete_buffers(first)
        delete_buffers(second)
    end)
end)
