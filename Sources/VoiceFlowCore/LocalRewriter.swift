import Foundation

/// When to use the on-device model.
public enum LocalAIMode: String, Codable, CaseIterable, Sendable, Identifiable {
    case off
    /// Only when Claude can't be reached (offline) or isn't set up, and for apps marked "no cloud AI".
    case fallback
    /// Always, so text never leaves the Mac.
    case always
    public var id: String { rawValue }
    public var label: String {
        switch self {
        case .off: return "Off"
        case .fallback: return "When offline, and for apps marked “no cloud AI”"
        case .always: return "Always (nothing goes to the cloud)"
        }
    }
}

public enum LocalAIError: Error, LocalizedError, Equatable {
    case unreachable(String)
    case noModel
    case http(Int, String)
    case empty

    public var errorDescription: String? {
        switch self {
        case let .unreachable(url): return "Local AI isn't running at \(url). Start Ollama (or llama-server) and try again."
        case .noModel: return "No local model found. Run e.g. `ollama pull qwen3:8b`."
        case let .http(status, message): return "Local AI error \(status): \(message)"
        case .empty: return "The local model returned nothing."
        }
    }
}

/// An OpenAI-compatible chat endpoint on this Mac: Ollama (`http://127.0.0.1:11434/v1`) or
/// llama.cpp's `llama-server` (`http://127.0.0.1:8080/v1`).
public struct LocalRewriter: TextRewriter {
    public var baseURL: String
    /// Empty: the first model the server lists.
    public var model: String
    public var timeout: TimeInterval
    public var name: String { model.isEmpty ? "local model" : model }

    public init(baseURL: String, model: String, timeout: TimeInterval = 45) {
        self.baseURL = baseURL
        self.model = model
        self.timeout = timeout
    }

    var base: String {
        var b = baseURL.trimmed
        while b.hasSuffix("/") { b.removeLast() }
        return b
    }

    /// Model names the server offers.
    public func listModels() async throws -> [String] {
        guard let url = URL(string: base + "/models") else { throw LocalAIError.unreachable(baseURL) }
        let data: Data
        do {
            (data, _) = try await URLSession.shared.data(for: URLRequest(url: url, timeoutInterval: 4))
        } catch {
            throw LocalAIError.unreachable(baseURL)
        }
        let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        return (object?["data"] as? [[String: Any]] ?? []).compactMap { $0["id"] as? String }
    }

    public static func makeBody(model: String, system: String, user: String) -> [String: Any] {
        // Qwen 3 thinks out loud unless told not to; that's only latency here.
        let userText = model.lowercased().contains("qwen3") ? user + "\n\n/no_think" : user
        return [
            "model": model,
            "stream": false,
            "temperature": 0.2,
            "messages": [
                ["role": "system", "content": system + "\n\nReply with only a JSON object of the form {\"text\": \"...\"}."],
                ["role": "user", "content": userText],
            ],
            "response_format": ["type": "json_object"],
        ]
    }

    /// The edited text from a chat-completions reply: the JSON `text` field, or the whole
    /// reply when the model ignored the format. Reasoning tags are dropped.
    public static func parseContent(_ content: String) -> String {
        var s = content.replacingOccurrences(of: #"(?s)<think>.*?</think>"#, with: "", options: .regularExpression).trimmed
        if s.hasPrefix("```") {
            s = s.replacingOccurrences(of: #"^```[a-zA-Z]*\s*|\s*```$"#, with: "", options: .regularExpression)
        }
        if let data = s.data(using: .utf8),
           let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let text = object["text"] as? String {
            return text
        }
        return s
    }

    public func rewrite(system: String, user: String) async throws -> String {
        var chosen = model.trimmed
        if chosen.isEmpty {
            guard let first = try await listModels().first else { throw LocalAIError.noModel }
            chosen = first
        }
        guard let url = URL(string: base + "/chat/completions") else { throw LocalAIError.unreachable(baseURL) }
        var request = URLRequest(url: url, timeoutInterval: timeout)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "content-type")
        request.httpBody = try JSONSerialization.data(withJSONObject: Self.makeBody(model: chosen, system: system, user: user))
        let data: Data, response: URLResponse
        do {
            (data, response) = try await URLSession.shared.data(for: request)
        } catch {
            throw LocalAIError.unreachable(baseURL)
        }
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        guard status == 200 else {
            let message = ((object?["error"] as? [String: Any])?["message"] as? String)
                ?? String(data: data.prefix(200), encoding: .utf8) ?? ""
            throw LocalAIError.http(status, message)
        }
        let content = ((object?["choices"] as? [[String: Any]])?.first?["message"] as? [String: Any])?["content"] as? String ?? ""
        let text = Self.parseContent(content)
        guard !text.trimmed.isEmpty else { throw LocalAIError.empty }
        return text
    }
}
