-- A single request to the selected provider. Never log the selection, key, or provider response.
local Transport = {
    default_model = "deepseek-flash",
}

local providers = {
    deepseek = { host = "api.deepseek.com", path = "/chat/completions", model = "deepseek-flash" },
    openai = { host = "api.openai.com", path = "/v1/chat/completions", model = "gpt-5.4-mini" },
}
function Transport.validOpenAIModel(model)
    return type(model) == "string" and #model <= 100
        and (model:match("^gpt%-[%w._-]+$") ~= nil)
end

function Transport.parseEndpoint(url)
    if type(url) ~= "string" or #url > 300 then return nil end
    local host, path = url:match("^https://([%w.%-]+)(/[%w/_.%-]+)$")
    if not host or not path:match("/chat/completions$") or path:find("..", 1, true)
        or not host:match("^%w") or not host:match("%.[%a][%a%d%-]+$") or host:find("..", 1, true) then return nil end
    for label in host:gmatch("[^.]+") do
        if #label > 63 or not label:match("^%w") or not label:match("%w$") then return nil end
    end
    return { host = host:lower(), path = path }
end

local block_seconds, total_seconds = 12, 35
local response_limit, input_limit = 256 * 1024, 40 * 1024

local errors = {
    key = "请先设置 服务商 API 密钥。",
    input = "没有可发送的内容，或选区太长。",
    model = "服务商 模型名称无效。",
    config = "无法准备 服务商 请求。",
    ca = "找不到可信证书。请升级 KOReader 后再试。",
    tls = "无法验证 服务商 的连接。请检查设备日期和网络。",
    timeout = "等待 服务商 超时，请重试。",
    network = "无法连接服务商，请检查网络后重试。",
    response = "服务商 未返回有效内容，请重试。",
    large = "服务商 返回的内容太大。",
    unfinished = "服务商 没有完成回答，请缩短选区后重试。",
}

local function trustBundle()
    for _, path in ipairs({
        "data/ca-bundle.crt",
        "/etc/ssl/certs/ca-certificates.crt",
        "/etc/ssl/cert.pem",
    }) do
        local file = io.open(path, "rb")
        if file then
            local nonempty = file:read(1)
            file:close()
            if nonempty then return path end
        end
    end
end

-- LuaSec in KOReader 2026.07.2 checks the CA chain, not the requested name.
-- Require a DNS SAN match (no CN fallback). A wildcard covers a single label.
local function certificateNamesHost(cert, host)
    if not cert then return false end
    local extensions = cert:extensions()
    local san = extensions and extensions["2.5.29.17"]
    if type(san) ~= "table" or type(san.dNSName) ~= "table" then return false end
    local wildcard = "*." .. host:match("^[^.]+%.(.+)$")
    for _, dns in ipairs(san.dNSName) do
        if type(dns) == "string" then
            dns = dns:lower()
            if dns == host or dns == wildcard then return true end
        end
    end
    return false
end

-- LuaSocket handles HTTP framing, but receives our own socket factory. No
-- request data can be written until TLS and the hostname have been verified.
local function post(payload, key, deps, config)
    local host = config.host
    local endpoint = "https://" .. host .. config.path
    local deadline = deps.socket.gettime() + total_seconds
    local bundle = (deps.trust_bundle or trustBundle)()
    if not bundle then return nil, nil, "ca" end
    local connection, failure
    local chunks, bytes = {}, 0

    local function remaining()
        local left = deadline - deps.socket.gettime()
        if left <= 0 then failure = "timeout"; return nil, "timeout" end
        return math.min(block_seconds, left)
    end

    local function create()
        local raw, err = deps.socket.tcp()
        if not raw then return nil, err end
        local conn = { socket = raw, ready = false }
        connection = conn

        function conn:close()
            if self.socket then
                local sock = self.socket
                self.socket = nil
                return sock:close()
            end
            return 1
        end

        function conn:settimeout()
            -- Ignore LuaSocket HTTP's global timeout; do not mutate globals.
            local left, timeout = remaining()
            if not left then return nil, timeout end
            return self.socket:settimeout(left)
        end

        function conn:connect(name, port)
            if name ~= host or tonumber(port) ~= 443 then
                failure = "tls"
                return nil, "unexpected peer"
            end
            local ok, why = self.socket:connect(name, port)
            if not ok then return nil, why end

            local tls = deps.ssl.wrap(self.socket, {
                mode = "client",
                protocol = "any",
                options = { "all", "no_sslv2", "no_sslv3", "no_tlsv1", "no_tlsv1_1" },
                verify = "peer",
                cafile = bundle,
            })
            if not tls then failure = "tls"; return nil, "TLS setup failed" end
            self.socket = tls
            tls:sni(host)
            local ready, wait_error = self:settimeout()
            if not ready then return nil, wait_error end
            local handshake, handshake_error = tls:dohandshake()
            if not handshake then
                failure = (handshake_error == "timeout" or handshake_error == "wantread")
                    and "timeout" or "tls"
                return nil, "TLS handshake failed"
            end
            if not certificateNamesHost(tls:getpeercertificate(), host) then
                failure = "tls"
                return nil, "unexpected certificate name"
            end
            self.ready = true
            return 1
        end

        function conn:send(...)
            if not self.ready then return nil, "TLS required" end
            local ok, why = self:settimeout()
            if not ok then return nil, why end
            return self.socket:send(...)
        end

        function conn:receive(pattern, ...)
            if not self.ready then return nil, "TLS required" end
            if type(pattern) == "number" and pattern > response_limit then
                failure = "large"
                return nil, "oversized response"
            end
            local ok, why = self:settimeout()
            if not ok then return nil, why end
            return self.socket:receive(pattern, ...)
        end

        function conn:getfd() return self.socket:getfd() end
        function conn:dirty() return self.socket:dirty() end
        return conn
    end

    local function sink(chunk)
        if not remaining() then return nil, "timeout" end
        if chunk then
            bytes = bytes + #chunk
            if bytes > response_limit then
                failure = "large"
                return nil, "oversized response"
            end
            chunks[#chunks+1] = chunk
        end
        return 1
    end

    local ok, success, status = pcall(deps.http.request, {
        url = endpoint,
        method = "POST",
        redirect = false,
        create = create,
        source = deps.ltn12.source.string(payload),
        sink = sink,
        headers = {
            ["content-type"] = "application/json",
            ["content-length"] = tostring(#payload),
            ["accept"] = "application/json",
            ["authorization"] = "Bearer " .. key,
        },
    })
    if connection then pcall(connection.close, connection) end

    if failure then return nil, nil, failure end
    if not ok or not success or not connection or not connection.ready then
        return nil, nil, status == "timeout" and "timeout" or "network"
    end
    return table.concat(chunks), tonumber(status)
end

local function libraries()
    return {
        json = require("json"),
        socket = require("socket"),
        http = require("socket.http"),
        ssl = require("ssl"),
        ltn12 = require("ltn12"),
    }
end

local function send(key, model, messages, deps, provider, tier)
    provider = provider or "deepseek"
    local config = providers[provider]
    local profile = provider
    if type(provider) == "table" then
        config = Transport.parseEndpoint(provider.url)
        profile = provider.profile
        if profile ~= "openai" and profile ~= "deepseek" and profile ~= "plain" then
            return nil, errors.config
        end
    end
    if not config then return nil, errors.config end
    if type(key) ~= "string" then return nil, errors.key end
    key = key:match("^%s*(%S+)%s*$")
    if not key or #key > 256 or not key:match("^[%w._%-]+$") then
        return nil, errors.key
    end
    if model == nil or model == "" then model = config.model end
    if type(model) ~= "string" or #model > 100 or not model:match("^[%w._%-%+/:]+$") then
        return nil, errors.model
    end

    if provider == "openai" and not Transport.validOpenAIModel(model) then return nil, errors.model end

    if type(messages) ~= "table" or #messages < 2 or #messages > 8 then
        return nil, errors.input
    end
    local sanitized, input_bytes = {}, 0
    for _, message in ipairs(messages) do
        if type(message) ~= "table" or type(message.content) ~= "string"
            or (message.role ~= "system" and message.role ~= "user" and message.role ~= "assistant")
        then
            return nil, errors.input
        end
        input_bytes = input_bytes + #message.content
        if input_bytes > input_limit then return nil, errors.input end
        sanitized[#sanitized+1] = { role = message.role, content = message.content }
    end

    deps = deps or libraries()
    local body_params = {
        model = model,
        messages = sanitized,
        response_format = { type = "json_object" },
        stream = false,
    }
    if profile == "openai" then
        body_params.reasoning_effort = "none"
        body_params.max_completion_tokens = 2200
        body_params.store = false
        if provider == "openai" and model == "gpt-6-luna"
            and (tier == "fast" or tier == "default") then
            body_params.service_tier = tier
        end
    elseif profile == "deepseek" then
        body_params.thinking = { type = "disabled" }
        body_params.max_tokens = 2200
    else
        body_params.response_format = nil
        body_params.max_tokens = 2200
    end
    local payload = deps.json.encode(body_params)
    if type(payload) ~= "string" then return nil, errors.config end

    local body, status, failure = post(payload, key, deps, config)
    if failure then return nil, errors[failure] or errors.network end
    if status == 401 or status == 403 then return nil, "服务商 未接受密钥，请检查配置。", status end
    if status == 402 then return nil, "服务商 余额不足。", status end
    if status == 429 then return nil, "服务商 请求过于频繁，请稍候再试。", status end
    if status ~= 200 then return nil, "服务商 请求失败，请检查模型或稍后重试。", status end

    local ok, data = pcall(deps.json.decode, body)
    local choices = ok and type(data) == "table" and data.choices
    local choice = type(choices) == "table" and choices[1]
    if type(choice) ~= "table" then return nil, errors.response end
    if choice.finish_reason ~= nil and choice.finish_reason ~= "stop" then
        return nil, errors.unfinished
    end
    local msg = choice.message
    local content = type(msg) == "table" and msg.content
    if type(content) ~= "string" or not content:find("%S") then return nil, errors.response end
    -- reasoning_content is deliberately not read, displayed, or returned.
    return content
end

-- Pass a fourth argument of mocked libraries only in tests.
function Transport.request(key, model, messages, deps, provider, tier)
    local ok, content, err, status = pcall(send, key, model, messages, deps, provider, tier)
    if not ok then return nil, errors.config end
    return content, err, status
end

return Transport
