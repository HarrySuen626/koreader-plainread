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
    elseif provider ~= "deepseek" then
        local index = tonumber(provider:match("^custom:(%d+)$"))
        local config = index and self.prefs.custom_providers[index]
        if not config then notice(_("找不到当前服务商。")); return end
        key, model, provider = config.key, config.model, config
        if not key then
            self:editProviderKey(index, function() self:translate(text, language, kind, original) end)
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
            local ok, content, safe_error, status = pcall(Transport.request, key, model, Lang.messages(text, language, kind, original), nil, provider, self.prefs.luna_tier)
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

local function copy(data)
    local result = {}
    for k, v in pairs(data) do result[k] = v end
    return result
end

local function refresh(menu)
    if menu and menu.updateItems then menu:updateItems() end
end

local function askInput(title, hint, validate, after, secret)
    local dialog
    dialog = InputDialog:new{
        title = title, input = "", input_hint = hint,
        text_type = secret and "password" or nil,
        buttons = { {
            { text = _("取消"), id = "close", callback = function() UIManager:close(dialog) end },
            { text = _("确认"), callback = function()
                local value = validate(dialog:getInputText())
                if not value then notice(_("格式无效，请检查输入。")); return end
                UIManager:close(dialog)
                after(value)
            end },
        } },
    }
    UIManager:show(dialog)
    dialog:onShowKeyboard()
end

function PlainRead:editProviderKey(index, after)
    local current = self.prefs.custom_providers[index]
    askInput(_("设置 API Key：") .. current.name, nil, Prefs.cleanCredential, function(key)
        local all = copy(self.prefs.custom_providers)
        all[index] = copy(all[index])
        all[index].key = key
        if self:savePreference("custom_providers", all) and after then after() end
    end, true)
end

function PlainRead:addProvider()
    if #self.prefs.custom_providers >= 12 then notice(_("最多可保存 12 个自定义服务商。")); return end
    askInput(_("新服务商名称"), _("例如：我的翻译服务"), Prefs.cleanName, function(name)
        askInput(_("HTTPS 接口地址"), "https://example.com/v1/chat/completions", Prefs.cleanEndpoint, function(url)
            local profile_dialog
            local function choose(profile)
                UIManager:close(profile_dialog)
                askInput(_("第一个模型的 ID"), _("填服务商文档里的模型 ID"), Prefs.cleanModel, function(model)
                    askInput(_("该服务商的独立 API Key"), nil, Prefs.cleanCredential, function(key)
                        local all = copy(self.prefs.custom_providers)
                        all[#all+1] = { name = name, url = url, profile = profile, key = key,
                            model = model, models = { model } }
                        if self:savePreference("custom_providers", all) then
                            notice(_("已添加；返回上一级重新打开服务商列表即可选择。"))
                        end
                    end, true)
                end)
            end
            profile_dialog = ButtonDialog:new{
                title = _("选择接口参数。通用兼容模式仅用于无需关闭思考的非推理模型。"),
                buttons = {
                    { { text = _("OpenAI 式：关闭思考"), callback = function() choose("openai") end } },
                    { { text = _("DeepSeek 式：关闭思考"), callback = function() choose("deepseek") end } },
                    { { text = _("通用兼容：不发送思考参数"), callback = function() choose("plain") end } },
                    { { text = _("取消"), callback = function() UIManager:close(profile_dialog) end } },
                },
            }
            UIManager:show(profile_dialog)
        end)
    end)
end

local function modelMenu(plugin, id, index)
    local prefs = plugin.prefs
    local custom = index and prefs.custom_providers[index]
    local setting = id == "openai" and "openai_model" or "model"
    local list_key = id == "openai" and "openai_models" or "deepseek_models"
    local values = id == "openai" and {
        {"gpt-5.4-mini", "GPT-5.4 mini"}, {"gpt-5.4-nano", "GPT-5.4 nano"}, {"gpt-6-luna", "GPT-6 Luna"},
    } or (custom and {} or {{Prefs.default_model, Prefs.default_model}})
    local function current()
        return index and plugin.prefs.custom_providers[index].model or plugin.prefs[setting]
    end
    local function persist(value, add)
        if custom then
            local all = copy(plugin.prefs.custom_providers)
            local entry = copy(all[index])
            entry.model = value
            if add then
                if #entry.models >= 32 then notice(_("已达到模型数量上限。")); return end
                entry.models = copy(entry.models)
                entry.models[#entry.models+1] = value
            end
            all[index] = entry
            return plugin:savePreference("custom_providers", all)
        end
        if add then
            if #plugin.prefs[list_key] >= 32 then notice(_("已达到模型数量上限。")); return end
            local list = copy(plugin.prefs[list_key])
            list[#list+1] = value
            if not plugin:savePreference(list_key, list) then return end
        end
        return plugin:savePreference(setting, value)
    end
    local seen, entries = {}, {}
    local function entry(value, label)
        if not value or seen[value] then return end
        seen[value] = true
        entries[#entries+1] = {
            text = label, radio = true,
            checked_func = function() return current() == value end,
            callback = function(menu) if current() ~= value then persist(value) end; refresh(menu) end,
        }
    end
    for _, pair in ipairs(values) do entry(pair[1], pair[2]) end
    for _, value in ipairs(custom and custom.models or prefs[list_key]) do entry(value, value) end
    entry(current(), current())
    entries[#entries+1] = {
        text = _("添加模型…"),
        callback = function(menu)
            local validate = id == "openai" and function(value)
                value = Prefs.cleanModel(value)
                if Transport.validOpenAIModel(value) then return value end
            end or Prefs.cleanModel
            askInput(_("添加模型 ID"), _("以服务商文档为准"), validate, function(value)
                if persist(value, not seen[value]) then
                    refresh(menu)
                    notice(_("已选中该模型；重新打开菜单可看到新条目。"))
                end
            end)
        end,
    }
    return entries
end

function PlainRead:providerName()
    local id = self.prefs.provider
    if id == "openai" then return "OpenAI" end
    local index = tonumber(id:match("^custom:(%d+)$"))
    return index and self.prefs.custom_providers[index].name or "DeepSeek"
end

function PlainRead:providerMenu()
    local entries = {}
    local function option(id, name)
        entries[#entries+1] = { text = name, radio = true,
            checked_func = function() return self.prefs.provider == id end,
            callback = function(menu)
                if self.prefs.provider ~= id then self:savePreference("provider", id) end
                refresh(menu)
            end,
        }
    end
    option("deepseek", "DeepSeek")
    option("openai", "OpenAI")
    for i, provider in ipairs(self.prefs.custom_providers) do option("custom:" .. i, provider.name) end
    entries[#entries+1] = { text = _("添加服务商…"), callback = function() self:addProvider() end }
    return entries
end

function PlainRead:modelSettings()
    local id = self.prefs.provider
    local index = tonumber(id:match("^custom:(%d+)$"))
    local custom = index and self.prefs.custom_providers[index]
    local which = id == "openai" and "openai_key" or "api_key"
    local items = {
        {
            text_func = function()
                local model = index and self.prefs.custom_providers[index].model
                    or (id == "openai" and self.prefs.openai_model or self.prefs.model)
                return _("模型：") .. model
            end,
            sub_item_table_func = function() return modelMenu(self, id, index) end,
        },
        {
            text_func = function()
                local key = index and self.prefs.custom_providers[index].key or (not index and self.prefs[which])
                return key and _("API Key：已配置") or _("API Key：未配置")
            end,
            callback = function()
                if custom then self:editProviderKey(index) else self:enterSetting(which) end
            end,
        },
    }
    if id == "openai" then
        local labels = { auto = _("跟随项目"), default = _("普通"), fast = _("Fast（付费）") }
        items[#items+1] = {
            text_func = function() return _("Luna 服务档位：") .. (labels[self.prefs.luna_tier] or labels.auto) end,
            sub_item_table_func = function()
                local entries = {}
                for _, tier in ipairs({ "auto", "default", "fast" }) do
                    local value = tier
                    entries[#entries+1] = {
                        text = labels[value], radio = true,
                        checked_func = function() return self.prefs.luna_tier == value end,
                        callback = function(menu)
                            if self.prefs.luna_tier ~= value then self:savePreference("luna_tier", value) end
                            refresh(menu)
                        end,
                    }
                end
                return entries
            end,
        }
    end
    if id == "deepseek" then
        items[#items+1] = { text = _("从本机旧助手导入官方 DeepSeek Key"), callback = function() self:setupKey() end }
    end
    return items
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
                text_func = function() return _("服务商：") .. self:providerName() end,
                sub_item_table_func = function() return self:providerMenu() end,
            },
            {
                text = _("当前服务商的模型与密钥"),
                sub_item_table_func = function() return self:modelSettings() end,
            },
        },
    }
end

return PlainRead
