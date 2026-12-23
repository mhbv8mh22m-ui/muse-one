import Foundation
import Security
import SwiftUI

/// 助手连接配置：连接方式 / 服务商 / 服务器 / 接口 / 模型。
/// 密钥只存钥匙串（旧版 UserDefaults 里的 aiKey 首次读取时迁移并清除），
/// 不进 iCloud 同步、不进公开仓库。
enum AIConnection {
    static let enabledKey = "assistantEnabled"
    static let methodKey = "aiConnectionMethod"   // apiKey | local
    static let providerKey = "aiProvider"         // deepseek|qwen|openai|gemini|custom
    static let interfaceKey = "aiInterface"       // chat | responses

    struct Provider: Identifiable, Equatable {
        var id: String
        var name: String
        var server: String
        var model: String
        var interfaceKind: String
    }

    static let providers: [Provider] = [
        Provider(id: "deepseek", name: "DeepSeek",
                 server: "https://api.deepseek.com",
                 model: "deepseek-chat", interfaceKind: "chat"),
        Provider(id: "qwen", name: "通义千问 Qwen",
                 server: "https://dashscope.aliyuncs.com/compatible-mode/v1",
                 model: "qwen-plus", interfaceKind: "chat"),
        Provider(id: "openai", name: "OpenAI",
                 server: "https://api.openai.com/v1",
                 model: "gpt-4o-mini", interfaceKind: "responses"),
        Provider(id: "gemini", name: "Gemini",
                 server: "https://generativelanguage.googleapis.com/v1beta/openai",
                 model: "gemini-2.0-flash", interfaceKind: "chat"),
        Provider(id: "custom", name: "自定义",
                 server: "", model: "", interfaceKind: "chat"),
    ]

    static func provider(id: String) -> Provider {
        providers.first { $0.id == id } ?? providers[providers.count - 1]
    }

    /// 已保存的完整接口地址 → 服务器地址（去掉接口后缀）。
    static func serverBase(fromEndpoint endpoint: String) -> String {
        var value = endpoint.trimmingCharacters(in: .whitespacesAndNewlines)
        for suffix in ["/chat/completions", "/responses"] where value.hasSuffix(suffix) {
            value = String(value.dropLast(suffix.count))
            break
        }
        while value.hasSuffix("/") { value = String(value.dropLast()) }
        return value
    }

    /// 服务器地址 + 接口类型 → 完整请求地址。
    /// DeepSeek 官方 Chat 地址不带 /v1，Responses 带 /v1，两种填法都认。
    static func endpoint(server: String, interfaceKind: String) -> String {
        var base = server.trimmingCharacters(in: .whitespacesAndNewlines)
        while base.hasSuffix("/") { base = String(base.dropLast()) }
        if base.hasSuffix("/chat/completions") || base.hasSuffix("/responses") {
            return base
        }
        let suffix = interfaceKind == "responses" ? "/responses" : "/chat/completions"
        if base.contains("api.deepseek.com") {
            if interfaceKind == "responses" {
                return base.hasSuffix("/v1") ? base + suffix
                    : base + "/v1" + suffix
            }
            if base.hasSuffix("/v1") {
                base = String(base.dropLast(3))
            }
            return base + suffix
        }
        return base + suffix
    }

    static func isValidServer(_ server: String) -> Bool {
        guard let url = URL(string: server.trimmingCharacters(
                in: .whitespacesAndNewlines)),
              let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https",
              url.host != nil else { return false }
        return true
    }

    /// 当前保存的连接（聊天/翻译/测试共用）。
    static var savedEndpoint: String {
        let stored = UserDefaults.standard.string(forKey: "aiEndpoint")
            ?? AIModelPreset.recommended.endpoint
        let kind = UserDefaults.standard.string(forKey: interfaceKey) ?? "chat"
        // 旧存档是完整地址且与接口类型一致时原样用；
        // 接口类型改过则按服务器地址重拼。
        if (kind == "responses") == stored.hasSuffix("/responses") {
            return stored
        }
        return endpoint(server: serverBase(fromEndpoint: stored),
                        interfaceKind: kind)
    }

    static var savedModel: String {
        UserDefaults.standard.string(forKey: "aiModel")
            ?? AIModelPreset.recommended.model
    }

    static var savedInterfaceKind: String {
        UserDefaults.standard.string(forKey: interfaceKey) ?? "chat"
    }

    static var usesAPIKey: Bool {
        (UserDefaults.standard.string(forKey: methodKey) ?? "apiKey") != "local"
    }

    static var assistantEnabled: Bool {
        UserDefaults.standard.object(forKey: enabledKey) as? Bool ?? true
    }

    // MARK: 请求

    static func request(endpoint: String, apiKey: String,
                        interfaceKind: String, model: String,
                        system: String,
                        messages: [[String: String]],
                        stream: Bool,
                        timeout: TimeInterval = 60) -> URLRequest? {
        guard let url = URL(string: endpoint) else { return nil }
        var request = URLRequest(url: url, timeoutInterval: timeout)
        request.httpMethod = "POST"
        request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let body: [String: Any]
        if interfaceKind == "responses" {
            body = [
                "model": model,
                "instructions": system,
                "input": messages.map {
                    ["role": $0["role"] ?? "user",
                     "content": $0["content"] ?? ""]
                },
                "stream": stream,
            ]
        } else {
            var payload: [[String: String]] = []
            if !system.isEmpty {
                payload.append(["role": "system", "content": system])
            }
            payload += messages
            body = ["model": model, "messages": payload, "stream": stream]
        }
        request.httpBody = try? JSONSerialization.data(withJSONObject: body)
        return request
    }

    /// 非流式补全（测试连接、字幕翻译共用）。失败抛带状态码的错误。
    static func complete(endpoint: String, apiKey: String,
                         interfaceKind: String, model: String,
                         system: String, user: String,
                         timeout: TimeInterval = 60) async throws -> String {
        guard let request = request(
            endpoint: endpoint, apiKey: apiKey,
            interfaceKind: interfaceKind, model: model,
            system: system,
            messages: [["role": "user", "content": user]],
            stream: false, timeout: timeout) else {
            throw NSError(domain: "AIConnection", code: -1, userInfo: [
                NSLocalizedDescriptionKey: "服务器地址不对"])
        }
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await URLSession.shared.data(for: request)
        } catch let error as URLError where error.code == .timedOut {
            throw NSError(domain: "AIConnection", code: -3, userInfo: [
                NSLocalizedDescriptionKey:
                    "等了 \(Int(timeout)) 秒没回音，网络或服务器太慢，再试一次。"])
        } catch let error as URLError {
            throw NSError(domain: "AIConnection", code: error.code.rawValue,
                          userInfo: [NSLocalizedDescriptionKey:
                              "连不上服务器（\(error.localizedDescription)），检查网络和服务器地址。"])
        }
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard status == 200 else {
            throw NSError(domain: "AIConnection", code: status, userInfo: [
                NSLocalizedDescriptionKey:
                    statusMessage(status, detail: errorDetail(data))])
        }
        if let text = parseCompletion(data, interfaceKind: interfaceKind),
           !text.isEmpty {
            return text
        }
        throw NSError(domain: "AIConnection", code: -2, userInfo: [
            NSLocalizedDescriptionKey: "服务器回了，但没解析出文字，接口类型可能选错了"])
    }

    static func testConnection(endpoint: String, apiKey: String,
                               interfaceKind: String,
                               model: String) async throws {
        // 测试只等 20 秒：原先没超时，服务器不回音时界面
        // 一直转圈、看起来像点了没反应。
        _ = try await complete(
            endpoint: endpoint, apiKey: apiKey,
            interfaceKind: interfaceKind, model: model,
            system: "", user: "ping", timeout: 20)
    }

    /// 状态码说人话：401 密钥、402 余额、404 模型/地址最常见。
    static func statusMessage(_ status: Int, detail: String) -> String {
        let hint: String
        switch status {
        case 400: hint = "请求被拒，模型名或接口类型可能不对"
        case 401, 403: hint = "密钥不对或没权限，重新复制一遍密钥"
        case 402: hint = "账号余额不足，先去服务商充值"
        case 404: hint = "找不到这个模型或地址，检查模型名和服务器"
        case 429: hint = "请求太频繁或额度用完，稍后再试"
        case 500...599: hint = "服务商那边出问题，稍后再试"
        default: hint = "检查密钥、模型名和接口类型"
        }
        return "服务器回了 \(status)：\(hint)\(detail)"
    }

    private static func errorDetail(_ data: Data) -> String {
        guard let object = try? JSONSerialization.jsonObject(with: data)
                as? [String: Any] else { return "" }
        if let error = object["error"] as? [String: Any],
           let message = error["message"] as? String, !message.isEmpty {
            return "：\(message)"
        }
        if let message = object["message"] as? String, !message.isEmpty {
            return "：\(message)"
        }
        return ""
    }

    /// 解析非流式返回：Chat 的 choices / Responses 的 output_text。
    static func parseCompletion(_ data: Data,
                                interfaceKind: String) -> String? {
        guard let object = try? JSONSerialization.jsonObject(with: data)
                as? [String: Any] else { return nil }
        if interfaceKind == "responses" {
            if let text = object["output_text"] as? String { return text }
            var parts: [String] = []
            for item in object["output"] as? [[String: Any]] ?? [] {
                for content in item["content"] as? [[String: Any]] ?? [] {
                    if let text = content["text"] as? String {
                        parts.append(text)
                    }
                }
            }
            return parts.isEmpty ? nil : parts.joined()
        }
        let choices = object["choices"] as? [[String: Any]] ?? []
        let message = choices.first?["message"] as? [String: Any]
        return message?["content"] as? String
    }

    /// 解析流式一行 data: JSON 的增量文字（两种接口都认）。
    static func streamDelta(_ data: Data) -> String? {
        guard let object = try? JSONSerialization.jsonObject(with: data)
                as? [String: Any] else { return nil }
        // Responses: {"type":"response.output_text.delta","delta":"…"}
        if let type = object["type"] as? String,
           type == "response.output_text.delta",
           let delta = object["delta"] as? String {
            return delta
        }
        // Chat Completions: choices[0].delta.content
        let choices = object["choices"] as? [[String: Any]] ?? []
        let delta = choices.first?["delta"] as? [String: Any]
        return delta?["content"] as? String
    }
}

/// API 密钥钥匙串存储（本机、不云同步）。
enum AIKeyStore {
    private static let service = "com.liujie.muse.player.ai"
    private static let account = "apiKey"
    /// 独立自然语音密钥：聊天用 DeepSeek 时也能单独接 OpenAI/千问语音。
    private static let voiceAccount = "voiceApiKey"

    static func loadVoiceKey() -> String { read(account: voiceAccount) ?? "" }
    static func saveVoiceKey(_ key: String) {
        save(key, account: voiceAccount)
    }
    static func removeVoiceKey() { remove(account: voiceAccount) }

    static func load() -> String {
        if let saved = read() { return saved }
        // 迁移旧版明文存档，迁完清除。
        let legacy = UserDefaults.standard.string(forKey: "aiKey") ?? ""
        if !legacy.isEmpty {
            save(legacy)
            UserDefaults.standard.removeObject(forKey: "aiKey")
            return legacy
        }
        return ""
    }

    static func save(_ key: String) { save(key, account: account) }

    private static func save(_ key: String, account: String) {
        let trimmed = key.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { remove(account: account); return }
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
        SecItemDelete(query as CFDictionary)
        var item = query
        item[kSecValueData as String] = Data(trimmed.utf8)
        item[kSecAttrAccessible as String] =
            kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        SecItemAdd(item as CFDictionary, nil)
        if account == self.account {
            UserDefaults.standard.removeObject(forKey: "aiKey")
        }
    }

    static func remove() { remove(account: account) }

    private static func remove(account: String) {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
        SecItemDelete(query as CFDictionary)
        if account == self.account {
            UserDefaults.standard.removeObject(forKey: "aiKey")
        }
    }

    private static func read() -> String? { read(account: account) }

    private static func read(account: String) -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var result: AnyObject?
        guard SecItemCopyMatching(query as CFDictionary, &result)
                == errSecSuccess,
              let data = result as? Data,
              let value = String(data: data, encoding: .utf8),
              !value.isEmpty else { return nil }
        return value
    }
}

/// 右边缘左滑呼出助手（现在播放 / 发现，iOS）。
/// 只占最右一条窄边，不挡滚动和点按；助手关掉时不响应。
struct AssistantEdgeSwipe: ViewModifier {
    @EnvironmentObject private var store: Store
    @AppStorage(AIConnection.enabledKey) private var assistantEnabled = true
    @State private var showingAssistant = false

    func body(content: Content) -> some View {
        content
            #if os(iOS)
            .overlay(alignment: .trailing) {
                if assistantEnabled {
                    Color.clear
                        .frame(width: 22)
                        .contentShape(Rectangle())
                        .gesture(
                            DragGesture(minimumDistance: 24)
                                .onEnded { value in
                                    if value.translation.width < -48,
                                       abs(value.translation.height) < 70 {
                                        showingAssistant = true
                                    }
                                })
                        .accessibilityHidden(true)
                }
            }
            .sheet(isPresented: $showingAssistant) {
                AIChatView().environmentObject(store)
                    .blurredMenuBackground()
            }
            #endif
    }
}

extension View {
    func assistantEdgeSwipe() -> some View {
        modifier(AssistantEdgeSwipe())
    }
}
