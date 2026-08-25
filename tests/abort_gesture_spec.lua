local Chat = require("pi.sessions.chat")
local Manager = require("pi.sessions.manager")
local Pi = require("pi")

local TAB = 874

---@return pi.Chat
local function new_chat()
    return Chat.new(TAB, "side", {
        send = function()
            return true
        end,
    }, "abort-gesture")
end

---@param chat pi.Chat
local function delete_chat_buffers(chat)
    chat:set_retrying(false)
    chat:_disarm_abort_esc()
    pcall(vim.api.nvim_buf_delete, chat._history:buf(), { force = true })
    pcall(vim.api.nvim_buf_delete, chat._prompt:buf(), { force = true })
end

---@param buf integer
---@param mode string
---@return table?
local function esc_mapping(buf, mode)
    for _, mapping in ipairs(vim.api.nvim_buf_get_keymap(buf, mode)) do
        if mapping.lhs == "<Esc>" then
            return mapping
        end
    end
    return nil
end

describe("public abort gesture", function()
    local original_get
    local original_get_mode
    local original_cmd
    local chat

    before_each(function()
        original_get = Manager.get
        original_get_mode = vim.api.nvim_get_mode
        original_cmd = vim.cmd
        chat = new_chat()
    end)

    after_each(function()
        Manager.get = original_get
        vim.api.nvim_get_mode = original_get_mode
        vim.cmd = original_cmd
        delete_chat_buffers(chat)
    end)

    it("delegates to the active chat", function()
        local calls = 0
        chat.abort_gesture = function()
            calls = calls + 1
        end
        Manager.get = function()
            return { chat = chat }
        end

        Pi.abort_gesture()

        assert.are.equal(1, calls)
    end)

    it("is a no-op without an active chat", function()
        Manager.get = function()
            return nil
        end

        assert.has_no.errors(function()
            Pi.abort_gesture()
        end)
    end)

    it("uses the established timer-backed handler", function()
        local calls = 0
        chat._handle_abort_esc = function()
            calls = calls + 1
        end
        vim.api.nvim_get_mode = function()
            return { mode = "n" }
        end

        chat:abort_gesture()

        assert.are.equal(1, calls)
    end)

    it("leaves insert mode synchronously and advances the gesture", function()
        local commands = {}
        vim.api.nvim_get_mode = function()
            return { mode = "i" }
        end
        vim.cmd = function(command)
            commands[#commands + 1] = command
        end
        chat._streaming = true

        chat:abort_gesture()

        assert.are.same({ "stopinsert" }, commands)
        assert.is_not_nil(chat._abort_esc_at)
    end)
end)

describe("abort gesture mappings", function()
    local chat

    before_each(function()
        chat = new_chat()
    end)

    after_each(function()
        delete_chat_buffers(chat)
    end)

    it("use separate plain prompt mappings with mode-specific descriptions", function()
        chat:_set_keymaps()

        local insert = assert(esc_mapping(chat:prompt_buf(), "i"))
        local normal = assert(esc_mapping(chat:prompt_buf(), "n"))

        assert.are.equal(0, insert.expr)
        assert.are.equal(0, normal.expr)
        assert.are.equal(insert.callback, normal.callback)
        assert.are.equal("Leave insert (double-<Esc> aborts π)", insert.desc)
        assert.are.equal("Double-<Esc> aborts π", normal.desc)
    end)
end)

describe("abort actions", function()
    local original_get

    before_each(function()
        original_get = Manager.get
    end)

    after_each(function()
        Manager.get = original_get
    end)

    it("immediate abort remains separate from the timed gesture", function()
        local sent = {}
        Manager.get = function()
            return {
                rpc = {
                    is_running = function()
                        return true
                    end,
                    send = function(_, command)
                        sent[#sent + 1] = command
                    end,
                },
                attention = { pending = {} },
            }
        end

        Pi.abort()

        assert.are.same({ { type = "abort" } }, sent)
    end)
end)
