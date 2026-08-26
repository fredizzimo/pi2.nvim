-- Attention belongs to global sessions, not tabs. Opening a queued request
-- navigates to the session's last active tab when possible and otherwise
-- attaches the session to the current tab before presenting the request.

local Attention = require("pi.attention")
local Dialog = require("pi.ui.dialog")

local real_confirm
local real_manager
local start_tab
local created_tabs

local function new_tab()
    vim.cmd("tabnew")
    local tab = vim.api.nvim_get_current_tabpage()
    created_tabs[#created_tabs + 1] = tab
    return tab
end

local function close_tab(tab)
    if not vim.api.nvim_tabpage_is_valid(tab) then
        return
    end
    vim.api.nvim_set_current_tabpage(tab)
    vim.cmd("tabclose")
end

local function fake_session(tab)
    local opened = 0
    local session = {
        id = "session-1",
        last_active_tab = tab,
        attention = { pending = {} },
        rpc = {
            is_running = function()
                return true
            end,
            send = function()
                return true
            end,
        },
        chat = {
            has_draft = function()
                return false
            end,
            render_statusline = function() end,
            view = function()
                return {
                    has_prompt_focus = function()
                        return false
                    end,
                    refresh_prompt_attention = function() end,
                }
            end,
        },
    }
    session.opened = function()
        return opened
    end
    session.open = function()
        opened = opened + 1
        return true
    end
    return session
end

local function install_manager(session)
    local selected = {} ---@type table<integer, table>
    package.loaded["pi.sessions.manager"] = {
        list = function()
            return { session }
        end,
        get = function(tab)
            return selected[tab or vim.api.nvim_get_current_tabpage()]
        end,
        activate = function(target)
            selected[vim.api.nvim_get_current_tabpage()] = target
            target.last_active_tab = vim.api.nvim_get_current_tabpage()
            return true
        end,
    }
    return selected
end

local function queue_request(session)
    session.attention.pending = {
        {
            id = "request-1",
            seq = 1,
            kind = "confirm",
            open = session.open,
        },
    }
end

describe("global session attention routing", function()
    before_each(function()
        start_tab = vim.api.nvim_get_current_tabpage()
        created_tabs = {}
        real_confirm = Dialog.confirm
        real_manager = package.loaded["pi.sessions.manager"]
    end)

    after_each(function()
        package.loaded["pi.sessions.manager"] = real_manager
        Dialog.confirm = real_confirm
        vim.api.nvim_set_current_tabpage(start_tab)
        for i = #created_tabs, 1, -1 do
            close_tab(created_tabs[i])
        end
    end)

    it("counts a session request globally from every tab", function()
        local session_tab = new_tab()
        local session = fake_session(session_tab)
        install_manager(session)
        queue_request(session)
        local other_tab = new_tab()

        assert.are.equal(1, Attention.count(session_tab))
        assert.are.equal(1, Attention.count(other_tab))
        assert.are.equal(1, Attention.total_count())
    end)

    it("opens an immediate floating request without leaving zen", function()
        local session = fake_session(start_tab)
        local selected = install_manager(session)
        selected[start_tab] = session
        local order = {}
        session.chat.view = function()
            return {
                has_prompt_focus = function()
                    return true
                end,
                refresh_prompt_attention = function() end,
            }
        end
        Dialog.confirm = function()
            order[#order + 1] = "open"
        end

        assert.is_true(Attention.present(session, { id = "immediate", method = "confirm", title = "Confirm" }))

        assert.are.same({ "open" }, order)
    end)

    it("switches to the session's last active tab before opening a request", function()
        local session_tab = new_tab()
        local session = fake_session(session_tab)
        local selected = install_manager(session)
        selected[session_tab] = session
        queue_request(session)
        new_tab()

        assert.is_true(Attention.open_next())

        assert.are.equal(session_tab, vim.api.nvim_get_current_tabpage())
        assert.are.equal(1, session.opened())
    end)

    it("selects an orphaned session in the current tab when its last tab is gone", function()
        local dead_tab = new_tab()
        local session = fake_session(dead_tab)
        local selected = install_manager(session)
        queue_request(session)
        vim.api.nvim_set_current_tabpage(start_tab)
        close_tab(dead_tab)

        assert.is_true(Attention.open_next())

        assert.are.equal(start_tab, vim.api.nvim_get_current_tabpage())
        assert.are.equal(session, selected[start_tab])
        assert.are.equal(start_tab, session.last_active_tab)
        assert.are.equal(1, session.opened())
    end)
end)
