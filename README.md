# 轻读翻译 · PlainRead for KOReader

在 KOReader 里划词读原文。中文版直接给自然译文；英文版用简单英文改写原句，不出中文夹注，也不讨论提示词。两套提示词彼此独立，结果依次显示原文、翻译或改写、语境词汇（含 IPA 音标和词性）以及必要的语法。

## 使用

1. 把发行 ZIP 内的 `plainread.koplugin` 文件夹放到 KOReader 用户数据目录的 `plugins/`，退出并重开 KOReader。可与旧 AI 阅读助手同时安装，不会覆盖它。
2. 在「轻读翻译设置 → 输出语言」选中文或 English，保存为设备默认。选中句子后点「轻读翻译」直接运行，不再重复选择。词典弹窗的「轻读词典」共用这项设置。支持文本定位的 EPUB 等书籍会从书中补齐原句：划词翻译处理完整句子；轻读词典显示所在原句，仍只解释所选词。没有可靠原句（例如扫描 PDF）时只处理所选文字。可在设置中关闭「自动补齐原句」。
3. 初次使用可以手动填官方 DeepSeek API Key；之前用过 AI 阅读助手的，也可在设备上点「沿用本机旧助手的 DeepSeek Key」。导入为只读操作，不执行旧插件或写回旧配置。默认模型是 `deepseek-flash`，可在「轻读翻译设置」改。

4. 在「轻读翻译设置 → 服务商」选 DeepSeek、OpenAI，或添加其他兼容服务商。OpenAI 预置 GPT-5.4 mini（默认）、nano 和 GPT-6 Luna。到「当前服务商的模型与密钥 → 模型」切换或添加模型 ID，再回到设置即可看到新条目。
5. 自定义服务商需要独立的 API Key 和完整 HTTPS Chat Completions 地址，例如 \`https://example.com/v1/chat/completions\`。只支持受信证书的 HTTPS 域名，不跟随重定向。按服务商文档选 OpenAI 式、DeepSeek 式或通用兼容模式；前两者发出关闭思考参数，通用模式仅适用于明知无需关闭思考的非推理模型。使用 OpenAI GPT 模型时，模型需支持 \`reasoning_effort=none\`。添加服务商不会自动切换过去，已有语言和密钥设置会保留。

6. 在 OpenAI 的「当前服务商的模型与密钥 → Luna 服务档位」可选跟随项目、普通或 Fast（按 Fast 计费）。该选项只改变官方 OpenAI GPT-6 Luna 的请求，不影响其他模型或项目设置。

应用只在你主动点翻译时，把所选文字（开启自动补齐时也包括从书中提取的所在原句）和相应提示词发给当前服务商。只添加你信任的服务商。不会上传整本书、其它页面内容、阅读进度、批注、词典历史，也没有遥测。API Key 存在设备的 `settings/plainread_settings.json`，不要把该文件纳入 Git 或通过共享文件夹传给别人。

目标基线：KOReader v2026.07.2（Android）。旧版若没有新版词典按钮 API，划词入口仍可用，词典按钮不会被强行注入。其它设备或版本需要单独验证。

## 维护

- `plainread_sentence.lua`：按选区位置提取原句；无法可靠定位时回退到选区。
- `plainread_language.lua`：中英文提示词、结构化响应和排版。
- `plainread_transport.lua`：官方与自定义 Chat Completions 请求，只读取正文结果；错误不显示服务端原始回复。
- `plainread_prefs.lua`：设备本地语言、模型和凭据，不依赖旧助手。
- `main.lua`：划词入口、词典入口、设置和结果窗口。

安装 LuaJIT 测试桥接后运行测试。测试不联网，不使用真实 Key：

    python -m pip install lupa==2.8
    python scripts/test.py

打包：

    python scripts/package.py

测试用例和发布包都不包含个人设置。升级时只替换新插件目录；回退时禁用「轻读翻译」，原助手仍可照常使用。