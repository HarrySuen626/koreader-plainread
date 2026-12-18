local _ = require("gettext")
local InputContainer = require("ui/widget/container/inputcontainer")
local ButtonDialog = require("ui/widget/buttondialog")
local InputDialog = require("ui/widget/inputdialog")
local InfoMessage = require("ui/widget/infomessage")
local TextViewer = require("ui/widget/textviewer")
local UIManager = require("ui/uimanager")
local NetworkMgr = require("ui/network/manager")

local Lang = require("plainread_language")
local Sentence = require("plainread_sentence")
local Prefs = require("plainread_prefs")
local Transport = require("plainread_transport")

local PlainRead = InputContainer:new{
    name = "plainread",
    is_doc_only = true,
}

local function notice(text)
    UIManager:show(InfoMessage:new{ text = text, timeout = 4 })
end

local function tidy(text)
    return type(text) == "string" and text:match("^%s*(.-)%s*$") or ""
end

function PlainRead:init()
    self.prefs = Prefs.load()
    if self.ui.menu then self.ui.menu:registerToMainMenu(self) end
    if self.ui.highlight and self.ui.highlight.addToHighlightDialog then
        self.ui.highlight:addToHighlightDialog("11_plainread_translate", function(highlight)
            return {
                text = _("轻读翻译"),
                callback = function()
                    local selected = highlight.selected_text
                    local text = selected and selected.text
                    self:runSelection(text, "passage", selected)
                end,
            }
        end)
    end
    if self.ui.dictionary and self.ui.dictionary.addToDictButtons then
        self.ui.dictionary:addToDictButtons{
            id = "plainread_dictionary",
            text = _("轻读词典"),
            conditional = true,
            callback = function(popup)
                local selected = popup.highlight and popup.highlight.selected_text
                self:runSelection(popup.word or popup.lookupword, "word", selected)
            end,
        }
    end
end

function PlainRead:savePreference(key, value)
    local previous = self.prefs[key]
    self.prefs[key] = value
    if Prefs.save(self.prefs) then return true end
    self.prefs[key] = previous
    notice(_("没有保存设置。请检查 KOReader 数据目录是否可写。"))
    return false
end

function PlainRead:runSelection(text, kind, selection)
    text = tidy(text)
    if text == "" then notice(_("请先选中文字。")); return end
    if #text > 6000 then notice(_("这段文字太长，请少选一些。")); return end
    local original
    if self.prefs.complete_sentence ~= false and selection and tidy(selection.text) == text then
        original = Sentence.fromSelection(self.ui.document, selection, text)
    end
    self:translate(text, self.prefs.language, kind, original)
end

function PlainRead:translate(text, language, kind, original)
    if self.request_running then notice(_("正在处理上一段。")); return end
    local provider = self.prefs.provider or "deepseek"
    local key, model = self.prefs.api_key, self.prefs.model
    if provider == "openai" then
        key, model = self.prefs.openai_key, self.prefs.openai_model
        if not key then
            self:enterSetting("openai_key", function() self:translate(text, language, kind, original) end)
            return
        end
    elseif not key then
        self:setupKey(text, language, kind, original)
        return
    end
    NetworkMgr:runWhenOnline(function()
        if self.request_running then return end
        self.request_running = true
        local en = language == "en"
        local waiting = InfoMessage:new{ text = en and "Looking it up…" or _("正在解读…") }
        UIManager:show(waiting)
        UIManager:nextTick(function()
            local ok, content, safe_error, status = pcall(Transport.request, key, model, Lang.messages(text, language, kind, original), nil, provider)
            self.request_running = nil
            UIManager:close(waiting)
            if not ok or not content then
                -- Only show known static errors from the transport; never display raw server text.
                local message = en and "The request failed. Check the connection and provider settings." or _("请求失败，请检查网络和服务商设置。")
                if tonumber(status) == 401 then message = en and "The provider did not accept the API key." or _("服务商拒绝了 API Key，请检查设置。") end
                if tonumber(status) == 429 then message = en and "The provider is rate-limiting requests. Try again shortly." or _("请求太频繁，稍后再试。") end
                notice(message)
                return
            end
            local result = Lang.render(content, language, kind, original or text, original and text)
            if not result then
                notice(en and "The reply was not in the expected format. Please retry." or _("返回格式不符，请重试。"))
                return
            end
            UIManager:show(TextViewer:new{
                title = en and "PlainRead · English" or _("轻读翻译 · 中文"),
                text = result,
                justified = false,
            })
        end)
    end)
end

function PlainRead:setupKey(text, language, kind, original)
    local dialog
    local function resume()
        if text then self:translate(text, language, kind, original) end
    end
    dialog = ButtonDialog:new{
        title = _("轻读翻译需要 DeepSeek API Key"),
        buttons = {
            { { text = _("沿用本机旧助手的 DeepSeek Key"), callback = function()
                UIManager:close(dialog)
                local key = Prefs.importLocalDeepSeekKey()
                if key and self:savePreference("api_key", key) then
                    notice(_("已导入本机 DeepSeek Key，旧插件没有改动。"))
                    resume()
                elseif not key then
                    notice(_("没有找到可导入的官方 DeepSeek Key，可以手动输入。"))
                end
            end } },
            { { text = _("手动输入"), callback = function() UIManager:close(dialog); self:enterSetting("api_key", resume) end } },
            { { text = _("取消"), callback = function() UIManager:close(dialog) end } },
        },
    }
    UIManager:show(dialog)
end

function PlainRead:enterSetting(which, after)
    local key = which == "api_key" or which == "openai_key"
    local dialog
    dialog = InputDialog:new{
        title = which == "openai_key" and _("设置 OpenAI API Key") or (key and _("设置 DeepSeek API Key") or _("设置 DeepSeek 模型")),
        input = key and "" or self.prefs.model,
        text_type = key and "password" or nil,
        buttons = { {
            { text = _("取消"), id = "close", callback = function() UIManager:close(dialog) end },
            { text = _("保存"), callback = function()
                local validate = key and Prefs.cleanKey or Prefs.cleanModel
                local valid = validate(dialog:getInputText())
                if not valid then notice(key and _("请输入有效的 API Key。") or _("请输入有效模型名称。")); return end
                if self:savePreference(which, valid) then
                    UIManager:close(dialog)
                    if after then after() end
                end
            end },
        } },
    }
    UIManager:show(dialog)
    dialog:onShowKeyboard()
end

local function choices(plugin, setting, values)
    local entries = {}
    for _, item in ipairs(values) do
        local value, label = item[1], item[2]
        entries[#entries + 1] = {
            text = label, radio = true,
            checked_func = function() return plugin.prefs[setting] == value end,
            callback = function(touchmenu)
                if plugin.prefs[setting] ~= value then plugin:savePreference(setting, value) end
                if touchmenu and touchmenu.updateItems then touchmenu:updateItems() end
            end,
        }
    end
    return entries
end

function PlainRead:addToMainMenu(menu)
    menu.plainread = {
        text = _("轻读翻译设置"),
        sorting_hint = "more_tools",
        sub_item_table = {
            {
                text_func = function()
                    return self.prefs.language == "en" and _("输出语言：English") or _("输出语言：中文")
                end,
                sub_item_table = {
                    {
                        text = _("中文：翻译与中文释义"),
                        checked_func = function() return self.prefs.language == "zh" end,
                        radio = true,
                        callback = function(touchmenu)
                            if self.prefs.language ~= "zh" then self:savePreference("language", "zh") end
                            if touchmenu and touchmenu.updateItems then touchmenu:updateItems() end
                        end,
                    },
                    {
                        text = _("English：全英文改写和释义"),
                        checked_func = function() return self.prefs.language == "en" end,
                        radio = true,
                        callback = function(touchmenu)
                            if self.prefs.language ~= "en" then self:savePreference("language", "en") end
                            if touchmenu and touchmenu.updateItems then touchmenu:updateItems() end
                        end,
                    },
                },
            },
            {
                text = _("自动补齐原句（将整句发给当前服务商）"),
                checked_func = function() return self.prefs.complete_sentence ~= false end,
                callback = function(touchmenu)
                    self:savePreference("complete_sentence", self.prefs.complete_sentence == false)
                    if touchmenu and touchmenu.updateItems then touchmenu:updateItems() end
                end,
            },
            {
                text_func = function()
                    return self.prefs.provider == "openai" and _("服务商：OpenAI") or _("服务商：DeepSeek")
                end,
                sub_item_table = choices(self, "provider", { {"deepseek", "DeepSeek"}, {"openai", "OpenAI"} }),
            },
            {
                text_func = function() return self.prefs.openai_key and _("OpenAI API Key：已配置") or _("OpenAI API Key：未配置") end,
                callback = function() self:enterSetting("openai_key") end,
            },
            {
                text_func = function() return _("OpenAI 模型：") .. (self.prefs.openai_model or "gpt-5.4-mini") end,
                sub_item_table = choices(self, "openai_model", { {"gpt-5.4-mini", "GPT-5.4 mini"}, {"gpt-5.4-nano", "GPT-5.4 nano"} }),
            },
            {
                text_func = function() return self.prefs.api_key and _("DeepSeek API Key：已配置") or _("DeepSeek API Key：未配置") end,
                callback = function() self:enterSetting("api_key") end,
            },
            { text = _("从本机旧助手导入官方 DeepSeek Key"), callback = function() self:setupKey() end },
            {
                text_func = function() return _("DeepSeek 模型：") .. self.prefs.model end,
                callback = function() self:enterSetting("model") end,
            },
        },
    }
end

return PlainRead
