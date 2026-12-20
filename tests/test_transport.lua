-- Run from repository root: luajit tests/test_transport.lua
local transport = dofile("plainread.koplugin/plainread_transport.lua")

local placeholder_key = "test-credential"
local messages = {
    { role = "system", content = "Return JSON", excluded = "not-sent" },
    { role = "user", content = "Example passage." },
}

local function fixture(opts)
    opts = opts or {}
    local host = opts.host or (opts.openai and "api.openai.com" or "api.deepseek.com")
    local state = { clock = 0, sends = 0, closes = 0, encoded = false, decoded = false }
    local raw = {
        settimeout = function(_, secs)
            assert(secs > 0 and secs <= 12)
            return 1
        end,
        connect = function(_, name, port)
            assert(name == host and port == 443)
            return 1
        end,
        close = function() state.closes = state.closes + 1; return 1 end,
    }
    local cert = { extensions = function()
        return { ["2.5.29.17"] = { dNSName = opts.names or { host } } }
    end }
    local tls = {
        getpeercertificate = function() return cert end,
        settimeout = raw.settimeout,
        close = raw.close,
        sni = function(_, name) assert(name == host) end,
        dohandshake = function()
            if opts.handshake_error then return nil, opts.handshake_error end
            return true
        end,
        send = function(_, bytes) state.sends = state.sends + 1; return #bytes end,
        receive = function(_, count) return ("x"):rep(count) end,
    }
    return {
        socket = {
            gettime = function() return state.clock end,
            tcp = function() return raw end,
        },
        trust_bundle = function()
            if not opts.no_ca then return "mock-trusted-ca.pem" end
        end,
        ssl = {
            wrap = function(sock, params)
                assert(sock == raw and params.verify == "peer" and params.cafile == "mock-trusted-ca.pem")
                return tls
            end,
        },
        json = {
            encode = function(body)
                state.encoded = body
                return "mock-request-json"
            end,
            decode = function(body)
                state.decoded = body
                if opts.invalid_json then error(placeholder_key) end
                local choice = {
                    finish_reason = opts.finish_reason or "stop",
                    message = { reasoning_content = "NEVER-RETURN-THIS" },
                }
                if not opts.only_reasoning then choice.message.content = opts.content or '{"answer":"plain"}' end
                return { choices = { choice } }
            end,
        },
        ltn12 = { source = { string = function(body)
            return function() return body end
        end } },
        http = { request = function(req)
            assert(req.url == "https://" .. host .. (opts.path or (opts.openai and "/v1/chat/completions" or "/chat/completions")))
            assert(req.method == "POST" and req.redirect == false)
            assert(req.headers.authorization == "Bearer " .. placeholder_key)
            assert(req.source() == "mock-request-json")
            local conn = req.create()
            assert(conn:settimeout())
            local ok, why = conn:connect(opts.peer or host, 443)
            if not ok then return nil, why end
            assert(conn:send("mock HTTP wire bytes"))
            if opts.big_numeric_read then return conn:receive(500000) end
            if opts.delay then state.clock = state.clock + opts.delay end
            local result, err = req.sink(opts.large and ("x"):rep(512 * 1024) or "mock reply")
            if not result then return nil, err end
            assert(req.sink(nil))
            if opts.throw then error(placeholder_key) end
            return 1, opts.status or 200
        end },
    }, state
end

local function perform(opts)
    local deps, state = fixture(opts)
    local result, err = transport.request(placeholder_key, nil, messages, deps)
    return result, err, state
end

local result, err, state = perform()
assert(result == '{"answer":"plain"}' and not err and state.sends == 1 and state.closes == 1)
assert(state.encoded.model == "deepseek-flash" and state.encoded.stream == false)
assert(state.encoded.thinking.type == "disabled" and state.encoded.response_format.type == "json_object")
assert(not state.encoded.messages[1].excluded and state.encoded.messages[2].content == messages[2].content)
assert(not result:find("NEVER-RETURN-THIS", 1, true))

result, err, state = perform({ names = { "*.deepseek.com" } })
assert(result and not err and state.sends == 1)
for _, options in ipairs({
    { names = { "*.com" } }, { names = { "api.deepseek.com.evil.invalid" } }, { names = {} },
    { names = { "api.deepseek.com\0.evil.invalid" } }, { peer = "proxy.invalid" },
    { handshake_error = "untrusted CA" }, { no_ca = true },
}) do
    result, err, state = perform(options)
    assert(not result and err and state.sends == 0, "credentials reached an unverified peer")
end

for _, options in ipairs({
    { status = 401 }, { status = 402 }, { status = 429 }, { status = 301 },
    { large = true }, { big_numeric_read = true }, { delay = 36 }, { throw = true },
    { invalid_json = true }, { only_reasoning = true }, { content = "  \n" }, { finish_reason = "length" },
}) do
    result, err, state = perform(options)
    assert(not result and err and not err:find(placeholder_key, 1, true))
    assert(state.closes == 1)
end

local deps
deps, state = fixture()
result, err = transport.request("bad\r\nInjected-Header: value", nil, messages, deps)
assert(not result and err and state.sends == 0 and not state.encoded)
result, err = transport.request(placeholder_key, nil, {
    messages[1], { role = "user", content = ("x"):rep(60 * 1024) },
}, deps)
assert(not result and err and state.sends == 0 and not state.encoded)
print("transport tests passed")

deps, state = fixture({ openai = true })
result, err = transport.request(placeholder_key, nil, messages, deps, "openai")
assert(result and not err and state.sends == 1)
assert(state.encoded.model == "gpt-5.4-mini" and state.encoded.reasoning_effort == "none")
assert(state.encoded.thinking == nil and state.encoded.store == false and state.encoded.max_completion_tokens == 2200)
assert(not transport.request(placeholder_key, "o3", messages, deps, "openai"))
deps, state = fixture({ openai = true, names = { "api.deepseek.com" } })
assert(not transport.request(placeholder_key, nil, messages, deps, "openai") and state.sends == 0)

deps, state = fixture({ openai = true })
result, err = transport.request(placeholder_key, "gpt-6-luna", messages, deps, "openai")
assert(result and state.encoded.model == "gpt-6-luna" and state.encoded.reasoning_effort == "none")

local custom = { url = "https://api.example.org/v1/chat/completions", profile = "openai" }
deps, state = fixture({ host = "api.example.org", path = "/v1/chat/completions" })
assert(transport.request(placeholder_key, "vendor/model:free", messages, deps, custom))
assert(state.encoded.model == "vendor/model:free" and state.encoded.reasoning_effort == "none")
custom.profile = "deepseek"
assert(transport.request(placeholder_key, "vendor/model", messages, deps, custom))
assert(state.encoded.thinking.type == "disabled" and not state.encoded.reasoning_effort)
custom.profile = "plain"
assert(transport.request(placeholder_key, "vendor/model", messages, deps, custom))
assert(not state.encoded.thinking and not state.encoded.reasoning_effort and not state.encoded.response_format)

for _, url in ipairs({
    "http://api.example.org/v1/chat/completions",
    "https://api.example.org@another.example.org/v1/chat/completions",
    "https://api.example.org:8443/v1/chat/completions",
    "https://api.example.org/v1/chat/completions?secret=bad",
    "https://api.example.org/v1/../chat/completions",
    "https://127.0.0.1/v1/chat/completions",
    "https://.example.org/v1/chat/completions",
}) do assert(not transport.parseEndpoint(url), url) end

for _, case in ipairs({
    {"gpt-6-luna", "fast", "fast"}, {"gpt-6-luna", "default", "default"},
    {"gpt-6-luna", "auto", false}, {"gpt-5.4-mini", "fast", false},
}) do
    deps, state = fixture({openai = true})
    assert(transport.request(placeholder_key, case[1], messages, deps, "openai", case[2]))
    assert((state.encoded.service_tier or false) == case[3])
    assert(state.encoded.reasoning_effort == "none")
end
