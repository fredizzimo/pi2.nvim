--- Shared lifecycle and window creation for chat panels.

local M = {}

local FLOAT_ZINDEX = 10
local editor_foldcolumn = vim.wo.foldcolumn
local group_counter = 0
local group_generation = tostring(vim.uv.hrtime())

---@param owner string
---@return integer
function M.create_augroup(owner)
    group_counter = group_counter + 1
    return vim.api.nvim_create_augroup(
        "PiChat" .. owner .. "_" .. group_generation .. "_" .. group_counter,
        { clear = true }
    )
end

---@type table<string, any>
local PANEL_OPTIONS = {
    winfixbuf = true,
    concealcursor = "nvic",
    number = false,
    relativenumber = false,
    cursorline = false,
}

---@type table<string, any>
local TEXT_OPTIONS = {
    wrap = true,
    linebreak = true,
    signcolumn = "no",
    foldcolumn = editor_foldcolumn,
    foldenable = false,
    list = false,
}

---@alias pi.ChatWindowMode "side"|"float"
---@alias pi.ChatWindowProfile "text"|"attachments"|"backdrop"

---@class pi.ChatWindowOpts
---@field mode pi.ChatWindowMode
---@field profile pi.ChatWindowProfile
---@field enter? boolean
---@field position? "left"|"right"|"above"|"below"
---@field win? integer
---@field width? integer
---@field height? integer
---@field row? integer
---@field col? integer
---@field border? string|string[]
---@field title? string
---@field config? vim.api.keyset.win_config
---@field window_options? table<string, any>

---@param options table<string, any>
---@param overrides? table<string, any>
---@return table<string, any>
local function merge_options(options, overrides)
    return vim.tbl_extend("force", {}, options, overrides or {})
end

---@param opts pi.ChatWindowOpts
---@return vim.api.keyset.win_config
local function window_config(opts)
    if opts.mode == "side" then
        return vim.tbl_extend("force", {
            split = assert(opts.position, "side chat windows require a position"),
            win = opts.win or 0,
            width = opts.width,
            height = opts.height,
        }, opts.config or {})
    end

    return vim.tbl_extend("force", {
        relative = "editor",
        width = opts.width,
        height = opts.height,
        row = assert(opts.row, "float chat windows require a row"),
        col = assert(opts.col, "float chat windows require a column"),
        style = "minimal",
        border = opts.border or "rounded",
        zindex = FLOAT_ZINDEX,
        title = opts.title and (" " .. opts.title .. " ") or nil,
        title_pos = opts.title and "center" or nil,
    }, opts.config or {})
end

--- Open and configure an owned chat window.
---@param buf integer
---@param opts pi.ChatWindowOpts
---@return integer
function M.open(buf, opts)
    local win = vim.api.nvim_open_win(buf, opts.enter or false, window_config(opts))
    local options = PANEL_OPTIONS
    if opts.profile == "text" then
        options = merge_options(options, TEXT_OPTIONS)
    elseif opts.profile == "attachments" then
        options = merge_options(options, { wrap = false })
    elseif opts.profile == "backdrop" then
        options = merge_options(options, { wrap = false, winblend = 50 })
    end
    options = merge_options(options, opts.window_options)
    for name, value in pairs(options) do
        vim.api.nvim_set_option_value(name, value, { win = win })
    end
    return win
end

return M
