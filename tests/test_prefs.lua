local files = {}
package.preload.datastorage = function()
    return {getSettingsDir=function() return "/fixture/settings" end}
end
package.preload.json = function()
    return {decode=function(raw)
        if raw == "official" then return {current_provider="DeepSeek (官方)", api_key="sk-synthetic-only"} end
        if raw == "unrelated" then return {current_provider="Other provider", api_key="sk-must-not-import"} end
        if raw == "providers" then
            return { language = "en", complete_sentence = false, provider = "custom:1",
                openai_key = "sk-fixture-only", openai_model = "gpt-6-luna",
                openai_models = {"gpt-6-luna", "bad model", "gpt-6-luna"},
                custom_providers = {{ name = "Test", model = "vendor/model",
                    key = "fixture-api-key", url = "https://api.example.org/v1/chat/completions",
                    profile = "openai", models = {"vendor/other"} }} }
        end
        error("bad JSON")
    end}
end
local real_open=io.open
io.open=function(name, mode)
    assert(mode=="rb")
    local value=files[name]
    if not value then return nil end
    return {read=function() return value end, close=function() end}
end
local p=require("plainread_prefs")
assert(p.load().language=="zh" and p.load().api_key==nil)
files["/fixture/settings/aireadingassistant_settings.json"]="unrelated"
assert(p.importLocalDeepSeekKey()==nil)
files["./aireadingassistant_settings.json"]="official"
assert(p.importLocalDeepSeekKey()=="sk-synthetic-only")
files["/fixture/settings/aireadingassistant_settings.json"]="official"
files["./aireadingassistant_settings.json"]=nil
assert(p.importLocalDeepSeekKey()=="sk-synthetic-only")
io.open=real_open

io.open=function(name, mode)
    assert(mode=="rb")
    if name == "/fixture/settings/plainread_settings.json" then
        return {read=function() return "providers" end, close=function() end}
    end
end
local migrated=p.load()
assert(migrated.provider=="custom:1" and migrated.openai_model=="gpt-6-luna")
assert(migrated.openai_key=="sk-fixture-only" and migrated.complete_sentence==false and migrated.language=="en")
assert(#migrated.openai_models==1 and migrated.custom_providers[1].models[1]=="vendor/model")
assert(migrated.custom_providers[1].key=="fixture-api-key")
io.open=real_open
