// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Meltype Contributors

// 端末内 Zenzai (zenz-v3.2-xsmall) を llama.cpp で推論し、llama-server の /completion と同じ形で答える。
// iOS の Keyboard Extension は別プロセスを起動できないので、同じプロセスの中で HTTP の入口を作る。
// Meltype.Core (NativeAOT) の ZenzaiConverter が使う JSON は、プロンプト・n_predict・stream だけの小さな部分である。

#include "CMeltypeZenzai.h"
#include "llama.h"

#include <arpa/inet.h>
#include <atomic>
#include <cerrno>
#include <cmath>
#include <cstdint>
#include <cstdio>
#include <cstring>
#include <mutex>
#include <netinet/in.h>
#include <poll.h>
#include <string>
#include <sys/socket.h>
#include <sys/types.h>
#include <thread>
#include <unistd.h>
#include <vector>

namespace
{
    constexpr int32_t kContextSize = 512;
    // 計算のバッファ (n_ubatch) を 512 にすると計算用のバッファが約 17 MB になる。32 なら約 1.1 MiB で、
    // キーボード拡張のメモリ上限に余裕を残す。プロンプトの計算も 128 と大きく変わらない (Linux での計測で長文変換 152→162ms)。
    constexpr int32_t kUBatch = 32;
    constexpr int32_t kDefaultPredict = 96;
    constexpr int32_t kMaxPredict = 256;
    constexpr int32_t kThreads = 2;
    constexpr size_t kMaxRequestBytes = 64 * 1024;

    struct Server
    {
        std::mutex lifecycle;
        llama_model* model = nullptr;
        llama_context* ctx = nullptr;
        const llama_vocab* vocab = nullptr;
        int listen_fd = -1;
        int wake_read_fd = -1;
        int wake_write_fd = -1;
        int32_t port = 0;
        std::string model_path;
        std::thread loop;
        std::atomic<bool> running{false};
    };

    Server g_server;
    std::mutex g_error_mutex;
    char g_last_error[512] = {0};
    bool g_backend_initialized = false;

    void set_error(const char* message)
    {
        std::lock_guard<std::mutex> lock(g_error_mutex);
        std::snprintf(g_last_error, sizeof(g_last_error), "%s", message ? message : "");
    }

    void clear_error()
    {
        std::lock_guard<std::mutex> lock(g_error_mutex);
        g_last_error[0] = '\0';
    }

    bool send_all(int fd, const char* data, size_t length)
    {
        while (length > 0)
        {
            int flags = 0;
#ifdef MSG_NOSIGNAL
            flags |= MSG_NOSIGNAL;
#endif
            const ssize_t written = ::send(fd, data, length, flags);
            if (written < 0)
            {
                if (errno == EINTR) continue;
                return false;
            }
            if (written == 0) return false;
            data += written;
            length -= static_cast<size_t>(written);
        }
        return true;
    }

    bool send_text(int fd, const std::string& text) { return send_all(fd, text.data(), text.size()); }

    // ---- 小さな JSON の読み取り ----

    struct Request
    {
        std::string prompt;
        int32_t n_predict = kDefaultPredict;
        bool has_prompt = false;
    };

    void skip_ws(const std::string& s, size_t& i)
    {
        while (i < s.size() && (s[i] == ' ' || s[i] == '\t' || s[i] == '\r' || s[i] == '\n')) ++i;
    }

    bool append_utf8(std::string& out, uint32_t cp)
    {
        if (cp <= 0x7F) out.push_back(static_cast<char>(cp));
        else if (cp <= 0x7FF)
        {
            out.push_back(static_cast<char>(0xC0 | (cp >> 6)));
            out.push_back(static_cast<char>(0x80 | (cp & 0x3F)));
        }
        else if (cp <= 0xFFFF)
        {
            out.push_back(static_cast<char>(0xE0 | (cp >> 12)));
            out.push_back(static_cast<char>(0x80 | ((cp >> 6) & 0x3F)));
            out.push_back(static_cast<char>(0x80 | (cp & 0x3F)));
        }
        else
        {
            out.push_back(static_cast<char>(0xF0 | (cp >> 18)));
            out.push_back(static_cast<char>(0x80 | ((cp >> 12) & 0x3F)));
            out.push_back(static_cast<char>(0x80 | ((cp >> 6) & 0x3F)));
            out.push_back(static_cast<char>(0x80 | (cp & 0x3F)));
        }
        return true;
    }

    int hex_digit(char c)
    {
        if (c >= '0' && c <= '9') return c - '0';
        if (c >= 'a' && c <= 'f') return c - 'a' + 10;
        if (c >= 'A' && c <= 'F') return c - 'A' + 10;
        return -1;
    }

    bool parse_json_string(const std::string& s, size_t& i, std::string& out)
    {
        if (i >= s.size() || s[i] != '"') return false;
        ++i;
        out.clear();
        while (i < s.size())
        {
            const unsigned char c = static_cast<unsigned char>(s[i++]);
            if (c == '"') return true;
            if (c == '\\')
            {
                if (i >= s.size()) return false;
                const char esc = s[i++];
                switch (esc)
                {
                case '"': out.push_back('"'); break;
                case '\\': out.push_back('\\'); break;
                case '/': out.push_back('/'); break;
                case 'b': out.push_back('\b'); break;
                case 'f': out.push_back('\f'); break;
                case 'n': out.push_back('\n'); break;
                case 'r': out.push_back('\r'); break;
                case 't': out.push_back('\t'); break;
                case 'u':
                {
                    if (i + 4 > s.size()) return false;
                    uint32_t cp = 0;
                    for (int k = 0; k < 4; ++k)
                    {
                        const int digit = hex_digit(s[i + k]);
                        if (digit < 0) return false;
                        cp = (cp << 4) | static_cast<uint32_t>(digit);
                    }
                    i += 4;
                    if (cp >= 0xD800 && cp <= 0xDBFF && i + 6 <= s.size() && s[i] == '\\' && s[i + 1] == 'u')
                    {
                        uint32_t low = 0;
                        bool valid = true;
                        for (int k = 0; k < 4; ++k)
                        {
                            const int digit = hex_digit(s[i + 2 + k]);
                            if (digit < 0) { valid = false; break; }
                            low = (low << 4) | static_cast<uint32_t>(digit);
                        }
                        if (valid && low >= 0xDC00 && low <= 0xDFFF)
                        {
                            cp = 0x10000 + ((cp - 0xD800) << 10) + (low - 0xDC00);
                            i += 6;
                        }
                    }
                    append_utf8(out, cp);
                    break;
                }
                default: return false;
                }
            }
            else
            {
                out.push_back(static_cast<char>(c));
            }
        }
        return false;
    }

    bool skip_json_value(const std::string& s, size_t& i);

    bool skip_json_object(const std::string& s, size_t& i)
    {
        if (i >= s.size() || s[i] != '{') return false;
        ++i;
        skip_ws(s, i);
        if (i < s.size() && s[i] == '}') { ++i; return true; }
        while (i < s.size())
        {
            std::string key;
            if (!parse_json_string(s, i, key)) return false;
            skip_ws(s, i);
            if (i >= s.size() || s[i] != ':') return false;
            ++i;
            skip_ws(s, i);
            if (!skip_json_value(s, i)) return false;
            skip_ws(s, i);
            if (i < s.size() && s[i] == ',') { ++i; skip_ws(s, i); continue; }
            if (i < s.size() && s[i] == '}') { ++i; return true; }
            return false;
        }
        return false;
    }

    bool skip_json_array(const std::string& s, size_t& i)
    {
        if (i >= s.size() || s[i] != '[') return false;
        ++i;
        skip_ws(s, i);
        if (i < s.size() && s[i] == ']') { ++i; return true; }
        while (i < s.size())
        {
            skip_ws(s, i);
            if (!skip_json_value(s, i)) return false;
            skip_ws(s, i);
            if (i < s.size() && s[i] == ',') { ++i; continue; }
            if (i < s.size() && s[i] == ']') { ++i; return true; }
            return false;
        }
        return false;
    }

    bool skip_json_value(const std::string& s, size_t& i)
    {
        if (i >= s.size()) return false;
        if (s[i] == '"')
        {
            std::string ignored;
            return parse_json_string(s, i, ignored);
        }
        if (s[i] == '{') return skip_json_object(s, i);
        if (s[i] == '[') return skip_json_array(s, i);
        const size_t start = i;
        while (i < s.size() && s[i] != ',' && s[i] != '}' && s[i] != ']' && s[i] != ' ' && s[i] != '\t' && s[i] != '\r' && s[i] != '\n') ++i;
        return i > start;
    }

    bool parse_int(const std::string& s, size_t& i, int32_t& value)
    {
        skip_ws(s, i);
        bool negative = false;
        if (i < s.size() && s[i] == '-') { negative = true; ++i; }
        const size_t start = i;
        int64_t result = 0;
        while (i < s.size() && s[i] >= '0' && s[i] <= '9')
        {
            result = result * 10 + (s[i] - '0');
            if (result > 100000000) return false;
            ++i;
        }
        if (i == start) return false;
        value = static_cast<int32_t>(negative ? -result : result);
        return true;
    }

    bool parse_request(const std::string& body, Request& request)
    {
        size_t i = 0;
        skip_ws(body, i);
        if (i >= body.size() || body[i] != '{') return false;
        ++i;
        skip_ws(body, i);
        if (i < body.size() && body[i] == '}') return false;
        while (i < body.size())
        {
            std::string key;
            if (!parse_json_string(body, i, key)) return false;
            skip_ws(body, i);
            if (i >= body.size() || body[i] != ':') return false;
            ++i;
            skip_ws(body, i);
            if (key == "prompt")
            {
                if (!parse_json_string(body, i, request.prompt)) return false;
                request.has_prompt = true;
            }
            else if (key == "n_predict")
            {
                if (!parse_int(body, i, request.n_predict)) return false;
            }
            else
            {
                if (!skip_json_value(body, i)) return false;
            }
            skip_ws(body, i);
            if (i < body.size() && body[i] == ',') { ++i; skip_ws(body, i); continue; }
            if (i < body.size() && body[i] == '}') { ++i; return request.has_prompt; }
            return false;
        }
        return false;
    }

    bool parse_http_request(int fd, std::string& body, std::string& method, std::string& path)
    {
        std::string buffer;
        char chunk[4096];
        size_t header_end = std::string::npos;
        while (header_end == std::string::npos)
        {
            if (buffer.size() > 16 * 1024) return false;
            const ssize_t n = ::recv(fd, chunk, sizeof(chunk), 0);
            if (n <= 0)
            {
                if (n < 0 && errno == EINTR) continue;
                return false;
            }
            buffer.append(chunk, static_cast<size_t>(n));
            header_end = buffer.find("\r\n\r\n");
        }
        header_end += 4;
        const std::string header = buffer.substr(0, header_end);
        const size_t line_end = header.find("\r\n");
        if (line_end == std::string::npos) return false;
        {
            const std::string first = header.substr(0, line_end);
            const size_t first_space = first.find(' ');
            const size_t second_space = first_space == std::string::npos ? std::string::npos : first.find(' ', first_space + 1);
            if (first_space == std::string::npos || second_space == std::string::npos) return false;
            method = first.substr(0, first_space);
            path = first.substr(first_space + 1, second_space - first_space - 1);
        }
        size_t content_length = 0;
        size_t pos = line_end + 2;
        while (pos < header_end)
        {
            const size_t end = header.find("\r\n", pos);
            if (end == std::string::npos || end > header_end) break;
            const std::string line = header.substr(pos, end - pos);
            pos = end + 2;
            const size_t colon = line.find(':');
            if (colon == std::string::npos) continue;
            std::string name = line.substr(0, colon);
            for (char& c : name)
                if (c >= 'A' && c <= 'Z') c = static_cast<char>(c - 'A' + 'a');
            if (name != "content-length") continue;
            std::string value = line.substr(colon + 1);
            while (!value.empty() && (value.front() == ' ' || value.front() == '\t')) value.erase(value.begin());
            try { content_length = static_cast<size_t>(std::stoul(value)); }
            catch (...) { return false; }
        }
        if (content_length > kMaxRequestBytes) return false;
        const size_t request_end = header_end + content_length;
        while (buffer.size() < request_end)
        {
            const ssize_t n = ::recv(fd, chunk, sizeof(chunk), 0);
            if (n <= 0)
            {
                if (n < 0 && errno == EINTR) continue;
                return false;
            }
            buffer.append(chunk, static_cast<size_t>(n));
            if (buffer.size() > kMaxRequestBytes + 16 * 1024) return false;
        }
        body = buffer.substr(header_end, content_length);
        return true;
    }

    std::string json_escape(const std::string& text)
    {
        static const char* const hex = "0123456789abcdef";
        std::string out;
        out.reserve(text.size() + 16);
        for (const unsigned char c : text)
        {
            switch (c)
            {
            case '"': out += "\\\""; break;
            case '\\': out += "\\\\"; break;
            case '\b': out += "\\b"; break;
            case '\f': out += "\\f"; break;
            case '\n': out += "\\n"; break;
            case '\r': out += "\\r"; break;
            case '\t': out += "\\t"; break;
            default:
                if (c < 0x20)
                {
                    out += "\\u00";
                    out.push_back(hex[c >> 4]);
                    out.push_back(hex[c & 0xF]);
                }
                else
                {
                    out.push_back(static_cast<char>(c));
                }
                break;
            }
        }
        return out;
    }

    // ---- クライアントが待つのをやめた (時間切れ・次の打鍵) か ----

    bool client_gone(int fd)
    {
        pollfd p{fd, POLLIN, 0};
        const int ready = ::poll(&p, 1, 0);
        if (ready <= 0) return false;
        char c = 0;
        const ssize_t n = ::recv(fd, &c, 1, MSG_PEEK);
        if (n == 0) return true;
        if (n < 0 && errno != EAGAIN && errno != EWOULDBLOCK && errno != EINTR) return true;
        return false;
    }

    // ---- 生成 ----

    bool generate(Server& server, const std::string& prompt, int32_t n_predict, int client_fd, std::string& output)
    {
        const llama_vocab* vocab = server.vocab;
        const int32_t needed = llama_tokenize(vocab, prompt.data(), static_cast<int32_t>(prompt.size()), nullptr, 0, false, true);
        if (needed == 0) return false;
        int32_t token_count = needed > 0 ? needed : -needed;
        std::vector<llama_token> tokens(static_cast<size_t>(token_count) + 1);
        token_count = llama_tokenize(vocab, prompt.data(), static_cast<int32_t>(prompt.size()), tokens.data(), static_cast<int32_t>(tokens.size()), false, true);
        if (token_count <= 0) return false;
        tokens.resize(static_cast<size_t>(token_count));
        if (token_count >= kContextSize)
        {
            set_error("prompt is too long");
            return false;
        }

        int32_t limit = n_predict;
        if (limit < 1) limit = kDefaultPredict;
        if (limit > kMaxPredict) limit = kMaxPredict;
        if (limit > kContextSize - token_count) limit = kContextSize - token_count;
        if (limit <= 0) return false;

        llama_memory_clear(llama_get_memory(server.ctx), true);
        if (llama_decode(server.ctx, llama_batch_get_one(tokens.data(), token_count)) != 0)
        {
            set_error("failed to decode prompt");
            return false;
        }

        const llama_token eos = llama_vocab_eos(vocab);
        const int32_t n_vocab = llama_vocab_n_tokens(vocab);
        output.clear();
        char piece[64];
        for (int32_t produced = 0; produced < limit; ++produced)
        {
            if (!server.running.load() || client_gone(client_fd)) return false;
            const float* logits = llama_get_logits_ith(server.ctx, -1);
            if (logits == nullptr) return false;
            llama_token best = 0;
            float best_value = -INFINITY;
            for (int32_t id = 0; id < n_vocab; ++id)
            {
                const float value = logits[id];
                if (value > best_value)
                {
                    best_value = value;
                    best = id;
                }
            }
            if (best == eos || llama_vocab_is_eog(vocab, best)) break;
            const int32_t piece_length = llama_token_to_piece(vocab, best, piece, static_cast<int32_t>(sizeof(piece)), 0, false);
            if (piece_length > 0)
            {
                if (static_cast<size_t>(piece_length) < sizeof(piece))
                    output.append(piece, static_cast<size_t>(piece_length));
                else
                {
                    std::vector<char> large(static_cast<size_t>(piece_length));
                    const int32_t again = llama_token_to_piece(vocab, best, large.data(), piece_length, 0, false);
                    if (again > 0) output.append(large.data(), static_cast<size_t>(again));
                }
            }
            if (llama_decode(server.ctx, llama_batch_get_one(&best, 1)) != 0)
            {
                set_error("failed to decode token");
                return false;
            }
        }
        return true;
    }

    void handle_client(Server& server, int fd)
    {
#ifdef SO_NOSIGPIPE
        const int one = 1;
        setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &one, sizeof(one));
#endif
        timeval timeout{5, 0};
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &timeout, sizeof(timeout));
        setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &timeout, sizeof(timeout));

        std::string body, method, path;
        if (!parse_http_request(fd, body, method, path) || method != "POST" || path != "/completion")
        {
            send_text(fd, "HTTP/1.1 404 Not Found\r\nContent-Length: 0\r\nConnection: close\r\n\r\n");
            ::close(fd);
            return;
        }
        Request request;
        if (!parse_request(body, request))
        {
            send_text(fd, "HTTP/1.1 400 Bad Request\r\nContent-Length: 0\r\nConnection: close\r\n\r\n");
            ::close(fd);
            return;
        }
        if (!send_text(fd, "HTTP/1.1 200 OK\r\nContent-Type: text/event-stream\r\nCache-Control: no-cache\r\nConnection: close\r\n\r\n"))
        {
            ::close(fd);
            return;
        }
        std::string output;
        if (!generate(server, request.prompt, request.n_predict, fd, output))
        {
            ::close(fd);
            return;
        }
        const std::string events = "data: {\"content\":\"" + json_escape(output) + "\",\"stop\":false}\n\ndata: {\"content\":\"\",\"stop\":true}\n\n";
        send_text(fd, events);
        ::close(fd);
    }

    void accept_loop(Server* server)
    {
        while (server->running.load())
        {
            pollfd fds[2] = {
                {server->listen_fd, POLLIN, 0},
                {server->wake_read_fd, POLLIN, 0},
            };
            const int ready = ::poll(fds, 2, 200);
            if (ready <= 0) continue;
            if (fds[1].revents != 0) break;
            if ((fds[0].revents & POLLIN) == 0) continue;
            const int client = ::accept(server->listen_fd, nullptr, nullptr);
            if (client < 0)
            {
                if (errno == EINTR) continue;
                if (!server->running.load()) break;
                continue;
            }
            handle_client(*server, client);
        }
    }

    void stop_locked()
    {
        if (g_server.running.exchange(false))
        {
            if (g_server.wake_write_fd >= 0)
            {
                const char c = 1;
                (void)::write(g_server.wake_write_fd, &c, 1);
            }
            if (g_server.loop.joinable()) g_server.loop.join();
        }
        if (g_server.ctx != nullptr)
        {
            llama_free(g_server.ctx);
            g_server.ctx = nullptr;
        }
        if (g_server.model != nullptr)
        {
            llama_model_free(g_server.model);
            g_server.model = nullptr;
        }
        g_server.vocab = nullptr;
        if (g_server.listen_fd >= 0) { ::close(g_server.listen_fd); g_server.listen_fd = -1; }
        if (g_server.wake_read_fd >= 0) { ::close(g_server.wake_read_fd); g_server.wake_read_fd = -1; }
        if (g_server.wake_write_fd >= 0) { ::close(g_server.wake_write_fd); g_server.wake_write_fd = -1; }
        g_server.port = 0;
        g_server.model_path.clear();
    }
}

extern "C"
{
    int32_t cmeltype_zenzai_server_start(const char* model_path)
    {
        if (model_path == nullptr || model_path[0] == '\0')
        {
            set_error("model path is empty");
            return 0;
        }
        std::lock_guard<std::mutex> lifecycle(g_server.lifecycle);
        if (g_server.running.load() && g_server.model_path == model_path) return g_server.port;
        stop_locked();
        clear_error();

        if (!g_backend_initialized)
        {
            llama_backend_init();
            g_backend_initialized = true;
        }

        llama_model_kv_override overrides[2];
        std::memset(overrides, 0, sizeof(overrides));
        overrides[0].tag = LLAMA_KV_OVERRIDE_TYPE_STR;
        std::snprintf(overrides[0].key, sizeof(overrides[0].key), "%s", "tokenizer.ggml.pre");
        std::snprintf(overrides[0].val_str, sizeof(overrides[0].val_str), "%s", "gpt-2");
        overrides[1].tag = LLAMA_KV_OVERRIDE_TYPE_INT;
        overrides[1].key[0] = '\0';

        llama_model_params model_params = llama_model_default_params();
        model_params.n_gpu_layers = 0;
        model_params.kv_overrides = overrides;
        model_params.load_mode = LLAMA_LOAD_MODE_MMAP;
        llama_model* model = llama_model_load_from_file(model_path, model_params);
        if (model == nullptr)
        {
            set_error("failed to load model");
            return 0;
        }

        llama_context_params context_params = llama_context_default_params();
        context_params.n_ctx = static_cast<uint32_t>(kContextSize);
        context_params.n_batch = static_cast<uint32_t>(kContextSize);
        context_params.n_ubatch = static_cast<uint32_t>(kUBatch);
        context_params.n_threads = kThreads;
        context_params.n_threads_batch = kThreads;
        context_params.no_perf = true;
        // KV キャッシュを Q8_0 にすると F16 (約 6 MiB) から約 3.2 MiB に減る。V を量子化するときは Flash Attention が要る。
        // Q4_0 にするとさらに約 1.5 MiB 減るが、変換の質が落ちるおそれがあるので Q8_0 にする。
        context_params.type_k = GGML_TYPE_Q8_0;
        context_params.type_v = GGML_TYPE_Q8_0;
        context_params.flash_attn_type = LLAMA_FLASH_ATTN_TYPE_ENABLED;
        llama_context* ctx = llama_init_from_model(model, context_params);
        if (ctx == nullptr)
        {
            llama_model_free(model);
            set_error("failed to initialize context");
            return 0;
        }

        int listen_fd = ::socket(AF_INET, SOCK_STREAM, 0);
        if (listen_fd < 0)
        {
            llama_free(ctx);
            llama_model_free(model);
            set_error("failed to create socket");
            return 0;
        }
        const int reuse = 1;
        setsockopt(listen_fd, SOL_SOCKET, SO_REUSEADDR, &reuse, sizeof(reuse));
        sockaddr_in address;
        std::memset(&address, 0, sizeof(address));
        address.sin_family = AF_INET;
        address.sin_addr.s_addr = htonl(INADDR_LOOPBACK);
        address.sin_port = 0;
        if (::bind(listen_fd, reinterpret_cast<sockaddr*>(&address), sizeof(address)) != 0 || ::listen(listen_fd, 8) != 0)
        {
            ::close(listen_fd);
            llama_free(ctx);
            llama_model_free(model);
            set_error("failed to bind server socket");
            return 0;
        }
        sockaddr_in bound;
        socklen_t bound_length = sizeof(bound);
        if (::getsockname(listen_fd, reinterpret_cast<sockaddr*>(&bound), &bound_length) != 0)
        {
            ::close(listen_fd);
            llama_free(ctx);
            llama_model_free(model);
            set_error("failed to read server port");
            return 0;
        }
        const int32_t port = ntohs(bound.sin_port);

        int wake_pipe[2] = {-1, -1};
        if (::pipe(wake_pipe) != 0)
        {
            ::close(listen_fd);
            llama_free(ctx);
            llama_model_free(model);
            set_error("failed to create wake pipe");
            return 0;
        }

        g_server.model = model;
        g_server.ctx = ctx;
        g_server.vocab = llama_model_get_vocab(model);
        g_server.listen_fd = listen_fd;
        g_server.wake_read_fd = wake_pipe[0];
        g_server.wake_write_fd = wake_pipe[1];
        g_server.port = port;
        g_server.model_path = model_path;
        g_server.running = true;
        try
        {
            g_server.loop = std::thread(accept_loop, &g_server);
        }
        catch (...)
        {
            g_server.running = false;
            ::close(wake_pipe[0]);
            ::close(wake_pipe[1]);
            g_server.wake_read_fd = -1;
            g_server.wake_write_fd = -1;
            stop_locked();
            set_error("failed to start server thread");
            return 0;
        }
        return port;
    }

    int32_t cmeltype_zenzai_server_running(void)
    {
        std::lock_guard<std::mutex> lifecycle(g_server.lifecycle);
        return g_server.running.load() ? 1 : 0;
    }

    void cmeltype_zenzai_server_stop(void)
    {
        std::lock_guard<std::mutex> lifecycle(g_server.lifecycle);
        stop_locked();
    }

    const char* cmeltype_zenzai_last_error(void)
    {
        std::lock_guard<std::mutex> lock(g_error_mutex);
        return g_last_error;
    }
}
