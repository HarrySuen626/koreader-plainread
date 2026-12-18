local DataStorage = require("datastorage")
local json = require("json")
local Transport = require("plainread_transport")

local M = { default_model = "deepseek-flash" }
local dir = DataStorage:getSettingsDir()
local path = dir .. "/plainread_settings.json"

local function read(name)
    local f = io.open(name, "rb")
    if not f then return {} end
    local raw = f:read(131073)
    f:close()
    if not raw or #raw > 131072 then return {} end
    local ok, data = pcall(json.decode, raw)
    return ok and type(data) == "table" and data or {}
end

local function strip(s)
    return type(s) == "string" and s:match("^%s*(.-)%s*$") or ""
end

function M.cleanKey(value)
    value = strip(value)
    if #value >= 12 and #value <= 256 and value:match("^sk%-%w[%w_%-]*$") then return value end
    return nil
end

function M.cleanModel(model)
    model = strip(model)
    if #model <= 80 and model:match("^[%w_%.%-]+$") then return model end
    return nil
end

function M.load()
    local cfg = read(path)
    return {
        language = cfg.language == "en" and "en" or "zh",
        complete_sentence = cfg.complete_sentence ~= false,
        api_key = M.cleanKey(cfg.api_key),
        model = M.cleanModel(cfg.model) or M.default_model,
        provider = cfg.provider == "openai" and "openai" or "deepseek",
        openai_key = M.cleanKey(cfg.openai_key),
        openai_model = Transport.validOpenAIModel(cfg.openai_model) and cfg.openai_model or "gpt-5.4-mini",
    }
end

function M.save(cfg)
    local safe = {
        language = cfg.language == "en" and "en" or "zh",
        complete_sentence = cfg.complete_sentence ~= false,
        api_key = M.cleanKey(cfg.api_key),
        model = M.cleanModel(cfg.model) or M.default_model,
        provider = cfg.provider == "openai" and "openai" or "deepseek",
        openai_key = M.cleanKey(cfg.openai_key),
        openai_model = Transport.validOpenAIModel(cfg.openai_model) and cfg.openai_model or "gpt-5.4-mini",
    }
    local encoded, result = pcall(json.encode, safe)
    if not encoded then return false end
    local tmp = path .. ".tmp"
    local f = io.open(tmp, "wb")
    if not f then return false end
    local wrote = f:write(result)
    local closed = f:close()
    if not wrote or not closed or not os.rename(tmp, path) then
        os.remove(tmp)
        return false
    end
    return true
end

function M.importLocalDeepSeekKey()
    -- Explicit opt-in, read only: no old plugin dependency and no arbitrary file execution.
    local provider = "DeepSeek (官方)"
    -- Old builds may fall back to the KOReader working directory.
    for _, location in ipairs({
        dir .. "/aireadingassistant_settings.json",
        "./aireadingassistant_settings.json",
    }) do
        local legacy = read(location)
        local key = type(legacy.provider_keys) == "table" and M.cleanKey(legacy.provider_keys[provider]) or nil
        if not key and legacy.current_provider == provider then key = M.cleanKey(legacy.api_key) end
        if key then return key end
    end
    return nil
end

return M
