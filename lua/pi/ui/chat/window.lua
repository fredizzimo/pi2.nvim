--- Shared lifecycle helpers for chat windows.

local M = {}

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

return M
