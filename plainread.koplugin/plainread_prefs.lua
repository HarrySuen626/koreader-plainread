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
    if #model <= 100 and model:match("^[%w._%-%+/:]+$") then return model end
end

function M.cleanCredential(value)
    value = strip(value)
    if #value >= 8 and #value <= 256 and value:match("^[%w._%-]+$") then return value end
end

function M.cleanName(value)
    value = strip(value)
    if #value > 0 and #value <= 72 and not value:find("%c") then return value end
end

function M.cleanEndpoint(value)
    local parsed = Transport.parseEndpoint(strip(value))
    if parsed then return "https://" .. parsed.host .. parsed.path end
end

local function models(list, validate)
    local result, seen = {}, {}
    for _, value in ipairs(type(list) == "table" and list or {}) do
        if #result >= 32 then break end
        if validate(value) and not seen[value] then
            result[#result+1] = value
            seen[value] = true
        end
    end
    return result
end

local function normalize(cfg)
    local custom = {}
    for _, item in ipairs(type(cfg.custom_providers) == "table" and cfg.custom_providers or {}) do
        if #custom >= 12 then break end
        if type(item) == "table" then
            local name, url = M.cleanName(item.name), M.cleanEndpoint(item.url)
            local selected = M.cleanModel(item.model)
            local profile = item.profile
            if name and url and selected
                and (profile == "openai" or profile == "deepseek" or profile == "plain") then
                local list = models(item.models, M.cleanModel)
                local found = false
                for _, value in ipairs(list) do if value == selected then found = true end end
                if not found then table.insert(list, 1, selected) end
                if #list > 32 then table.remove(list) end
                custom[#custom+1] = { name = name, url = url, profile = profile,
                    key = M.cleanCredential(item.key), model = selected, models = list }
            end
        end
    end
    local provider = cfg.provider
    local index = type(provider) == "string" and tonumber(provider:match("^custom:(%d+)$"))
    if provider ~= "openai" and provider ~= "deepseek" and not (index and custom[index]) then
        provider = "deepseek"
    end
    return {
        language = cfg.language == "en" and "en" or "zh",
        complete_sentence = cfg.complete_sentence ~= false,
        api_key = M.cleanKey(cfg.api_key),
        model = M.cleanModel(cfg.model) or M.default_model,
        provider = provider,
        openai_key = M.cleanKey(cfg.openai_key),
        openai_model = Transport.validOpenAIModel(cfg.openai_model) and cfg.openai_model or "gpt-5.4-mini",
        openai_models = models(cfg.openai_models, Transport.validOpenAIModel),
        luna_tier = cfg.luna_tier == "fast" and "fast" or (cfg.luna_tier == "default" and "default" or "auto"),
        deepseek_models = models(cfg.deepseek_models, M.cleanModel),
        custom_providers = custom,
    }
end

function M.load()
    return normalize(read(path))
end

function M.save(cfg)
    local safe = normalize(cfg)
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
