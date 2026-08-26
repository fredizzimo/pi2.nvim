local Attachments = require("pi.sessions.attachments")
local AttachmentsView = require("pi.ui.chat.attachments_view")
local Chat = require("pi.sessions.chat")
local Dialog = require("pi.ui.dialog")
local DiffReview = require("pi.ui.diff_review")
local Ft = require("pi.filetypes")
local Manager = require("pi.sessions.manager")
local Pi = require("pi")
local SessionList = require("pi.ui.sessions")

local group

---@param buf integer
---@param mode string
---@param lhs string
---@return table?
local function mapping(buf, mode, lhs)
    for _, map in ipairs(vim.api.nvim_buf_get_keymap(buf, mode)) do
        if map.lhs:lower() == lhs:lower() then
            return map
        end
    end
    return nil
end

---@param pattern string
---@param mode string
---@param lhs string
---@param desc string
local function override(pattern, mode, lhs, desc)
    vim.api.nvim_create_autocmd("FileType", {
        group = group,
        pattern = pattern,
        callback = function(args)
            vim.keymap.set(mode, lhs, "<Nop>", { buffer = args.buf, desc = desc })
        end,
    })
end

---@return pi.Chat
local function new_chat()
    return Chat.new(931, "side", {
        send = function()
            return true
        end,
    }, "builtin-keymaps")
end

---@param chat pi.Chat
local function delete_chat(chat)
    chat:_disarm_abort_esc()
    pcall(vim.api.nvim_buf_delete, chat._attachments:buf(), { force = true })
    pcall(vim.api.nvim_buf_delete, chat._history:buf(), { force = true })
    pcall(vim.api.nvim_buf_delete, chat._prompt:buf(), { force = true })
end

describe("built-in keymap precedence", function()
    before_each(function()
        group = vim.api.nvim_create_augroup("PiBuiltinKeymapsSpec", { clear = true })
        SessionList._reset()
        DiffReview._reset()
    end)

    after_each(function()
        pcall(vim.api.nvim_del_augroup_by_id, group)
        pcall(vim.keymap.del, "n", "<CR>")
        pcall(SessionList.close)
        SessionList._reset()
        DiffReview._reset()
        for _, buf in ipairs(vim.api.nvim_list_bufs()) do
            if vim.api.nvim_buf_is_valid(buf) and vim.bo[buf].filetype == Ft.dialog then
                pcall(vim.api.nvim_buf_delete, buf, { force = true })
            end
        end
    end)

    it("keeps prompt and history defaults unless their FileType mappings replace them", function()
        vim.keymap.set("n", "<CR>", "<Nop>", { desc = "global enter" })
        override(Ft.prompt, "n", "<CR>", "user prompt enter")
        override(Ft.history, "n", "<Tab>", "user history tab")

        local chat = new_chat()
        chat:_set_keymaps()

        assert.are.equal("user prompt enter", assert(mapping(chat:prompt_buf(), "n", "<CR>")).desc)
        assert.are.equal("Submit π prompt", assert(mapping(chat:prompt_buf(), "i", "<CR>")).desc)
        assert.are.equal("user history tab", assert(mapping(chat._history:buf(), "n", "<Tab>")).desc)
        delete_chat(chat)
    end)

    it("lets an attachments FileType mapping replace one removal key without removing the other default", function()
        override(Ft.attachments, "n", "x", "user attachment removal")

        local attachments = Attachments.new()
        AttachmentsView.new(attachments)

        assert.are.equal("user attachment removal", assert(mapping(attachments:buf(), "n", "x")).desc)
        assert.are.equal("Remove π attachment", assert(mapping(attachments:buf(), "n", "dd")).desc)
        pcall(vim.api.nvim_buf_delete, attachments:buf(), { force = true })
    end)

    it("lets a dialog FileType mapping replace multiline newline while preserving confirm", function()
        override(Ft.dialog, "i", "<S-CR>", "user dialog newline")

        Dialog.input({ title = "Test", multiline = true }, function() end)
        local buf = vim.api.nvim_get_current_buf()

        assert.are.equal("user dialog newline", assert(mapping(buf, "i", "<S-CR>")).desc)
        assert.is_not_nil(mapping(buf, "i", "<CR>"))
    end)

    it("lets a sessions FileType mapping replace refresh while preserving open", function()
        override(Ft.sessions, "n", "R", "user session refresh")
        local original_list = Manager.list
        Manager.list = function()
            return {}
        end

        SessionList.open()
        local buf = vim.api.nvim_get_current_buf()

        Manager.list = original_list
        assert.are.equal("user session refresh", assert(mapping(buf, "n", "R")).desc)
        assert.are.equal("Open this session", assert(mapping(buf, "n", "<CR>")).desc)
    end)

    it("lets FileType mappings replace list and diff review actions independently", function()
        override(Ft.diff_review, "n", "<C-f>", "user review scroll")
        override("diff", "n", "<CR>", "user diff jump")

        DiffReview.render({
            {
                path = "README.md",
                abs = vim.fn.fnamemodify("README.md", ":p"),
                deleted = false,
                status = "M",
                body = { "@@ -1 +1 @@", "-old", "+new" },
            },
        })
        local list_buf
        for _, buf in ipairs(vim.api.nvim_list_bufs()) do
            if vim.api.nvim_buf_is_valid(buf) and vim.api.nvim_buf_get_name(buf):match("pi://diff%-review%-files$") then
                list_buf = buf
                break
            end
        end
        assert.is_not_nil(list_buf)
        local diff_win = DiffReview._float_win()
        assert.is_not_nil(diff_win)
        local diff_buf = vim.api.nvim_win_get_buf(diff_win)

        assert.are.equal("user review scroll", assert(mapping(list_buf, "n", "<C-f>")).desc)
        assert.are.equal("user diff jump", assert(mapping(diff_buf, "n", "<CR>")).desc)
        assert.are.equal("Close diff review", assert(mapping(diff_buf, "n", "q")).desc)
    end)
end)

describe("semantic built-in mapping actions", function()
    local original_get

    before_each(function()
        original_get = Manager.get
    end)

    after_each(function()
        Manager.get = original_get
    end)

    it("are available through stable public Lua functions", function()
        local calls = {}
        local prompt = setmetatable({}, {
            __index = function(_, name)
                return function()
                    calls[#calls + 1] = name
                    return true
                end
            end,
        })
        local view = setmetatable({}, {
            __index = function(_, name)
                return function()
                    calls[#calls + 1] = name
                    return true
                end
            end,
        })
        Manager.get = function()
            return {
                chat = setmetatable({}, {
                    __index = function(_, name)
                        return function()
                            if name == "prompt" then
                                return prompt
                            elseif name == "view" then
                                return view
                            end
                            calls[#calls + 1] = name
                            return true
                        end
                    end,
                }),
            }
        end

        Pi.submit()
        Pi.submit_follow_up()
        Pi.prompt_history_previous()
        Pi.prompt_history_next()
        Pi.toggle_history_block()
        Pi.remove_attachment()

        assert.are.same({
            "submit",
            "submit_follow_up",
            "history_prev",
            "history_next",
            "toggle_block_under_cursor",
            "remove_attachment_under_cursor",
        }, calls)
    end)
end)
