--- Authoritative session statusline state.

--- Display model for the busy (spinner) component, pushed by ChatHistory.
---@class pi.StatusLineBusy
---@field frame string Current spinner frame
---@field text string Status text (e.g. "Working…")
---@field elapsed string Pre-formatted elapsed time (" 12s", "" under 1s)
---@field thinking boolean Whether the model is currently thinking

---@class pi.StatusLineState
---@field model_id string?
---@field model_context_window integer?
---@field model_reasoning boolean
---@field thinking_level string?
---@field context_tokens integer?
---@field total_input integer
---@field total_output integer
---@field total_cache_read integer
---@field total_cache_write integer
---@field total_cost number
---@field auto_compaction boolean
---@field extensions table<string, string> Extension status values set via setStatus
---@field busy pi.StatusLineBusy? Busy/spinner display model (nil = idle)
---@field abort_hint string? Transient "press <Esc> again to abort" hint
---@field aborted_notice string? Transient "Aborted" confirmation
---@field queue_count integer Number of pending (steer/follow-up) queue entries

---@class pi.StatusLineRenderSink
---@field render fun(self: pi.StatusLineRenderSink)

---@class pi.StatusLine
---@field _state pi.StatusLineState
---@field _view pi.StatusLineRenderSink?
local StatusLine = {}
StatusLine.__index = StatusLine

---@return pi.StatusLineState
local function new_state()
    return {
        model_id = nil,
        model_context_window = nil,
        model_reasoning = false,
        thinking_level = nil,
        context_tokens = nil,
        total_input = 0,
        total_output = 0,
        total_cache_read = 0,
        total_cache_write = 0,
        total_cost = 0,
        auto_compaction = false,
        extensions = {},
        busy = nil,
        abort_hint = nil,
        aborted_notice = nil,
        queue_count = 0,
    }
end

---@return pi.StatusLine
function StatusLine.new()
    local self = setmetatable({}, StatusLine)
    self._state = new_state()
    self._view = nil
    return self
end

---@return pi.StatusLineState
function StatusLine:state()
    return self._state
end

---@param view pi.StatusLineRenderSink?
function StatusLine:set_view(view)
    self._view = view
    self:render()
end

--- Notify the optional active renderer that authoritative state changed.
function StatusLine:render()
    if self._view then
        self._view:render()
    end
end

--- Update model, thinking level, auto-compaction from get_state response.
---@param data table
function StatusLine:update_state(data)
    local s = self._state
    local model = data.model
    if model then
        s.model_id = model.id
        s.model_context_window = model.contextWindow
        s.model_reasoning = model.reasoning == true
    else
        s.model_id = nil
        s.model_context_window = nil
        s.model_reasoning = false
    end
    s.thinking_level = data.thinkingLevel
    if data.autoCompactionEnabled ~= nil then
        s.auto_compaction = data.autoCompactionEnabled
    end
    self:render()
end

--- Accumulate usage from one assistant message.
---@param usage table
function StatusLine:add_usage(usage)
    if not usage or (usage.input or 0) <= 0 then
        return
    end
    local s = self._state
    s.total_input = s.total_input + (usage.input or 0)
    s.total_output = s.total_output + (usage.output or 0)
    s.total_cache_read = s.total_cache_read + (usage.cacheRead or 0)
    s.total_cache_write = s.total_cache_write + (usage.cacheWrite or 0)
    local cost = type(usage.cost) == "table" and (usage.cost.total or 0) or 0
    s.total_cost = s.total_cost + cost
    s.context_tokens = (usage.input or 0) + (usage.output or 0) + (usage.cacheRead or 0) + (usage.cacheWrite or 0)
    self:render()
end

function StatusLine:reset_usage()
    local s = self._state
    s.context_tokens = nil
    s.total_input = 0
    s.total_output = 0
    s.total_cache_read = 0
    s.total_cache_write = 0
    s.total_cost = 0
    self:render()
end

---@param key string
---@param value string?
function StatusLine:set_extension_status(key, value)
    self._state.extensions[key] = value
    self:render()
end

---@param busy pi.StatusLineBusy?
function StatusLine:set_busy(busy)
    self._state.busy = busy
    self:render()
end

---@param text string
function StatusLine:set_abort_hint(text)
    self._state.abort_hint = text
    self:render()
end

function StatusLine:clear_abort_hint()
    if self._state.abort_hint == nil then
        return
    end
    self._state.abort_hint = nil
    self:render()
end

---@param text string
function StatusLine:set_aborted_notice(text)
    self._state.aborted_notice = text
    self:render()
end

function StatusLine:clear_aborted_notice()
    if self._state.aborted_notice == nil then
        return
    end
    self._state.aborted_notice = nil
    self:render()
end

---@param count integer
function StatusLine:set_queue_count(count)
    self._state.queue_count = count
    self:render()
end

return StatusLine
