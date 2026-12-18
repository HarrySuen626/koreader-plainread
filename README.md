# 轻读翻译 · PlainRead for KOReader

在 KOReader 里划词读原文。中文版直接给自然译文；英文版用简单英文改写原句，不出中文夹注，也不讨论提示词。两套提示词彼此独立，结果依次显示原文、翻译或改写、语境词汇（含 IPA 音标和词性）以及必要的语法。

## 使用

1. 把发行 ZIP 内的 `plainread.koplugin` 文件夹放到 KOReader 用户数据目录的 `plugins/`，退出并重开 KOReader。可与旧 AI 阅读助手同时安装，不会覆盖它。
2. 在「轻读翻译设置 → 输出语言」选中文或 English，保存为设备默认。选中句子后点「轻读翻译」直接运行，不再重复选择。词典弹窗的「轻读词典」共用这项设置。支持文本定位的 EPUB 等书籍会从书中补齐原句：划词翻译处理完整句子；轻读词典显示所在原句，仍只解释所选词。没有可靠原句（例如扫描 PDF）时只处理所选文字。可在设置中关闭「自动补齐原句」。
3. 初次使用可以手动填官方 DeepSeek API Key；之前用过 AI 阅读助手的，也可在设备上点「沿用本机旧助手的 DeepSeek Key」。导入为只读操作，不执行旧插件或写回旧配置。默认模型是 `deepseek-flash`，可在「轻读翻译设置」改。

4. 在「轻读翻译设置 → 服务商」可切换 DeepSeek 或 OpenAI。选择 OpenAI 后填写独立的 OpenAI API Key，并可选 GPT-5.4 mini（默认）或 nano；OpenAI 请求显式设定 reasoning_effort 为 none，DeepSeek 仍关闭思考模式。切换服务商不会删除已有配置，也不会把一家的密钥发送到另一家。

应用只在你主动点翻译时，把所选文字（开启自动补齐时也包括从书中提取的所在原句）和相应提示词发给当前服务商的官方 API。不会上传整本书、其它页面内容、阅读进度、批注、词典历史，也没有遥测。API Key 存在设备的 `settings/plainread_settings.json`，不要把该文件纳入 Git 或通过共享文件夹传给别人。

目标基线：KOReader v2026.07.2（Android）。旧版若没有新版词典按钮 API，划词入口仍可用，词典按钮不会被强行注入。其它设备或版本需要单独验证。

## 维护

- `plainread_sentence.lua`：按选区位置提取原句；无法可靠定位时回退到选区。
- `plainread_language.lua`：中英文提示词、结构化响应和排版。
- `plainread_transport.lua`：官方 DeepSeek 或 OpenAI 请求，只读取正文结果；错误不显示服务端原始回复。
- `plainread_prefs.lua`：设备本地语言、模型和凭据，不依赖旧助手。
- `main.lua`：划词入口、词典入口、设置和结果窗口。

安装 LuaJIT 测试桥接后运行测试。测试不联网，不使用真实 Key：

    python -m pip install lupa==2.8
    python scripts/test.py

打包：

    python scripts/package.py

测试用例和发布包都不包含个人设置。升级时只替换新插件目录；回退时禁用「轻读翻译」，原助手仍可照常使用。