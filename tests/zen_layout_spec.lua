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
    }, "zen-layout-" .. mode)
    Manager.get = function()
        return { chat = chat }
    end
    return chat
end

---@param buf integer
---@return integer[]
local function windows_for_buffer(buf)
    return vim.tbl_filter(function(win)
        return vim.api.nvim_win_get_buf(win) == buf
    end, vim.api.nvim_list_wins())
end

---@param buf integer
---@return integer
local function zen_window_for_buffer(buf)
    local win = vim.tbl_filter(function(candidate)
        return vim.api.nvim_win_get_buf(candidate) == buf
            and vim.wo[candidate].winhighlight:find("PiZen", 1, true) ~= nil
    end, vim.api.nvim_list_wins())[1]
    assert.is_not_nil(win)
    return win
end

---@param chat pi.Chat
local function delete_chat(chat)
    chat:view():hide_all()
    pcall(vim.api.nvim_buf_delete, chat._attachments:buf(), { force = true })
    pcall(vim.api.nvim_buf_delete, chat._history:buf(), { force = true })
    pcall(vim.api.nvim_buf_delete, chat._prompt:buf(), { force = true })
end

describe("zen chat layout", function()
    local chat
    local original_auto_insert
    local original_cmd
    local original_columns
    local original_get
    local original_zen

    before_each(function()
        original_auto_insert = Config.options.prompt.auto_insert
        original_cmd = vim.cmd
        original_columns = vim.o.columns
        original_get = Manager.get
        original_zen = Config.options.zen
        Config.options.prompt.auto_insert = false
    end)

    after_each(function()
        Manager.get = original_get
        Config.options.prompt.auto_insert = original_auto_insert
        Config.options.zen = original_zen
        vim.o.columns = original_columns
        vim.cmd = original_cmd
        if chat then
            delete_chat(chat)
        end
    end)

    for _, value in ipairs({ "side", "float" }) do
        local mode = value

        it("presents a centered prompt and backdrop from the " .. mode .. " layout and restores it", function()
            Config.options.zen = vim.tbl_deep_extend("force", {}, original_zen, { width = 37 })
            chat = new_chat(mode)
            chat:view():show_and_focus()
            chat._attachments:_add_item("image.png", "data", "image/png", 4)
            local prompt = assert(windows_for_buffer(chat:prompt_buf())[1])
            vim.api.nvim_win_set_cursor(prompt, { 1, 0 })

            chat:view():zen_toggle()

            local zen_prompt = zen_window_for_buffer(chat:prompt_buf())
            assert.is_true(chat:view():zen_active())
            assert.are.equal(mode, Pi.layout())
            local config = vim.api.nvim_win_get_config(zen_prompt)
            assert.are.equal("editor", config.relative)
            assert.are.equal(37, config.width)
            assert.are.equal(math.floor((vim.o.columns - 37) / 2), config.col)
            assert.are.equal(1, #vim.tbl_filter(function(win)
                return vim.wo[win].winhighlight:find("PiZenBackdrop", 1, true) ~= nil
            end, vim.api.nvim_list_wins()))

            chat:view():exit_zen()

            assert.are.equal(mode, Pi.layout())
            assert.are.equal(1, #windows_for_buffer(chat:prompt_buf()))
            assert.are.equal(1, #windows_for_buffer(chat._history:buf()))
            assert.are.equal(1, #windows_for_buffer(chat._attachments:buf()))
            assert.are.same({ 1, 0 }, chat:view():prompt_view():cursor())
        end)
    end

    for _, value in ipairs({
        { name = "textwidth", textwidth = 63, width = 63 },
        { name = "80-column default", textwidth = 0, width = 80 },
    }) do
        local case = value

        it("uses the " .. case.name .. " when zen width is unset", function()
            vim.o.columns = 120
            Config.options.zen = vim.deepcopy(original_zen)
            chat = new_chat("side")
            vim.bo[chat:prompt_buf()].textwidth = case.textwidth
            chat:view():show_and_focus()
            local prompt = assert(windows_for_buffer(chat:prompt_buf())[1])
            vim.api.nvim_set_current_win(prompt)

            chat:view():zen_toggle()

            local config = vim.api.nvim_win_get_config(zen_window_for_buffer(chat:prompt_buf()))
            assert.are.equal(case.width, config.width)
            assert.are.equal(math.floor((vim.o.columns - case.width) / 2), config.col)
        end)
    end

    it("restores mappings temporarily overridden by zen exit keys", function()
        Config.options.zen = vim.tbl_deep_extend("force", {}, original_zen, {
            keys = { exit = { { "<F12>", modes = "n" } } },
        })
        chat = new_chat("side")
        local buf = chat:prompt_buf()
        vim.keymap.set("n", "<F12>", "<Nop>", { buffer = buf, desc = "original mapping" })
        chat:view():show_and_focus()

        chat:view():zen_toggle()
        local zen_mapping = vim.fn.maparg("<F12>", "n", false, true)
        chat:view():exit_zen()
        local restored_mapping = vim.fn.maparg("<F12>", "n", false, true)

        assert.are.equal("Exit π zen mode", zen_mapping.desc)
        assert.are.equal("original mapping", restored_mapping.desc)
    end)

    it("recenters the configured zen width with the editor", function()
        Config.options.zen = vim.tbl_deep_extend("force", {}, original_zen, { width = 37 })
        chat = new_chat("float")
        chat:view():show_and_focus()
        chat:view():zen_toggle()
        local prompt = zen_window_for_buffer(chat:prompt_buf())

        vim.o.columns = original_columns - 2
        chat:view():on_resize()

        local config = vim.api.nvim_win_get_config(prompt)
        assert.are.equal(37, config.width)
        assert.are.equal(math.floor((vim.o.columns - 37) / 2), config.col)
    end)

    it("leaves zen before submitting", function()
        chat = new_chat("side")
        chat:view():show_and_focus()
        vim.api.nvim_buf_set_lines(chat:prompt_buf(), 0, -1, false, { "send from zen" })
        chat:view():zen_toggle()

        chat:submit()

        assert.is_false(chat:view():zen_active())
        assert.are.equal("side", chat:view():layout())
        assert.are.equal(1, #windows_for_buffer(chat._history:buf()))
    end)
end)
