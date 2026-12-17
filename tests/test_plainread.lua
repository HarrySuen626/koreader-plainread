local function stub(name, value)
    package.preload[name] = function() return value end
end
local responses = {
    good = {
        result = "I went out into the strong wind.",
        words = {{term="gale", meaning="a very strong wind", ipa="/ɡeɪl/", pos="noun"}},
        grammar = "After breakfast sets the time.",
        reasoning_content = "Never render this",
    },
    meta = {result="The output language rule overrides the task."},
    zh = {result="我走进了狂风。", words={}},
    bad = {result=7},
}
stub("json", {
    decode=function(s) if not responses[s] then error("Malformed response") end; return responses[s] end,
})
local L = require("plainread_language")
local en = L.messages("I ventured out into the gale.", "en", "passage")
local ch = L.messages("I ventured out into the gale.", "zh", "passage")
assert(en[1].content:find("simpler, idiomatic English", 1, true))
assert(not en[1].content:find("流畅地翻译", 1, true))
assert(ch[1].content:find("流畅地翻译", 1, true))
assert(not ch[1].content:find("simpler, idiomatic English", 1, true))
assert(en[2].content == ch[2].content)
assert(L.render("good", "en", "passage"):find("^Plain English\nI went out"))
assert(not L.render("good", "en", "passage"):find("Never render",1,true))
assert(L.render("zh", "zh", "passage") == "中文翻译\n我走进了狂风。")
assert(L.render("good", "en", "word"):find("^Definition\n"))
assert(L.render("meta", "en", "passage") == nil)
assert(L.render("raw unstructured text", "en", "passage") == nil)
assert(L.render("bad", "en", "passage") == nil)

local noop = function() end
local class = { new=function(_, t) return t end }
stub("gettext", function(x) return x end)
stub("ui/widget/container/inputcontainer", class)
stub("ui/widget/buttondialog", class)
stub("ui/widget/inputdialog", class)
stub("ui/widget/infomessage", class)
stub("ui/widget/textviewer", class)
local view, dialog, request
local calls = 0
local persisted = "zh"
stub("ui/uimanager", {
    show=function(_,x) if x.buttons then dialog = x elseif x.title then view = x end end,
    nextTick=function(_,cb) cb() end,
    close=noop,
})
stub("ui/network/manager", {runWhenOnline=function(_,cb) cb() end})
stub("plainread_prefs", {
    load=function() return {language=persisted, api_key="fixture-only", model="fixture"} end,
    save=function(cfg) persisted=cfg.language; return true end,
})
stub("plainread_transport", {request=function(_,_,messages)
    calls=calls+1
    request=messages
    return messages[1].content:find("流畅地翻译",1,true) and "zh" or "good"
end})
local app=require("main")
local highlight_cb, dict_cb
local hi={selected_text={text="I ventured out into the gale."},
    addToHighlightDialog=function(_,id,cb) assert(id=="11_plainread_translate"); highlight_cb=cb end}
app.ui={highlight=hi, dictionary={addToDictButtons=function(_, item) dict_cb=item.callback end}}
app:init()
highlight_cb(hi).callback()
assert(calls==1 and not dialog and app.prefs.language=="zh")
assert(view.text=="原文\nI ventured out into the gale.\n\n中文翻译\n我走进了狂风。")
local menu = {}
app:addToMainMenu(menu)
local options = menu.plainread.sub_item_table[1].sub_item_table
assert(options[1].checked_func() and not options[2].checked_func())
options[2].callback({updateItems=function() end})
assert(calls==1 and persisted=="en" and options[2].checked_func())
highlight_cb(hi).callback()
assert(calls==2 and not dialog)
assert(request[2].content==hi.selected_text.text and view.title=="PlainRead · English")
assert(view.text:find("Original\nI ventured out into the gale.",1,true))
assert(view.text:find("/ɡeɪl/",1,true) and view.text:find("noun",1,true))
assert(view.text:find("Grammar",1,true))
app:init()
assert(app.prefs.language=="en")
dict_cb({word="gale"})
assert(calls==3 and request[1].content:find("English dictionary",1,true))
assert(view.text:find("Original\ngale\n\nDefinition",1,true))
options[1].callback()
highlight_cb(hi).callback()
assert(calls==4 and app.prefs.language=="zh" and options[1].checked_func())
assert(view.text:find("中文翻译",1,true))
