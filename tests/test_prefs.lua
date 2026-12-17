local files = {}
package.preload.datastorage = function()
    return {getSettingsDir=function() return "/fixture/settings" end}
end
package.preload.json = function()
    return {decode=function(raw)
        if raw == "official" then return {current_provider="DeepSeek (官方)", api_key="sk-synthetic-only"} end
        if raw == "unrelated" then return {current_provider="Other provider", api_key="sk-must-not-import"} end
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
