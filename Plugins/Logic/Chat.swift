import Foundation
#if SWIFT_PACKAGE
import PimTapLocalization
#endif

struct ChatRequest {
    struct Message: Codable, Equatable {
        let role: String
        let content: String
    }
    private struct Response: Decodable {
        struct Choice: Decodable { let message: Message }
        let choices: [Choice]
    }
    enum Problem: String, Error {
        case endpoint = "请填写完整的 HTTPS 接口地址，不含凭据或查询参数。"
        case settings = "请填写模型名称和 API 密钥。"
        case message = "请填写问题。含上轮问答最多 4,000 个字符。"
        case imageUnsupported
        case response = "服务未返回有效的文字回答。"

        var displayName: String {
            switch self {
            case .endpoint: L.text("chat.enterAFullHttpsEndpoint")
            case .settings: L.text("chat.enterAModelAndApi")
            case .message: L.text("chat.enterAQuestionLimit4")
            case .imageUnsupported: L.text("language.error.imageUnsupported")
            case .response: L.text("chat.theServiceDidnTReturn")
            }
        }
    }
    let request: URLRequest
    let review: String
    let question: String

    init(endpoint: String, model: String, key: String, question: String, previous: (String, String)? = nil,
         multimodal: Bool = false, imagePNG: Data? = nil) throws {
        guard let url = URL(string: endpoint, encodingInvalidCharacters: false), url.scheme?.lowercased() == "https",
              let host = url.host, !host.isEmpty, url.user == nil, url.password == nil, url.query == nil, url.fragment == nil,
              !url.path.isEmpty, !endpoint.contains("\\") else { throw Problem.endpoint }
        guard !model.isEmpty, !model.contains(where: \.isWhitespace), !key.isEmpty,
              key.utf8.allSatisfy({ (33...126).contains($0) }) else { throw Problem.settings }
        var messages = [Message]()
        if let previous {
            messages.append(Message(role: "user", content: previous.0))
            messages.append(Message(role: "assistant", content: previous.1))
        }
        messages.append(Message(role: "user", content: question))
        let count = messages.reduce(0) { $0 + $1.content.unicodeScalars.count }
        guard imagePNG == nil || multimodal else { throw Problem.imageUnsupported }
        guard imagePNG != nil || !question.allSatisfy(\.isWhitespace), count <= 4000 else { throw Problem.message }
        self.question = question
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("Bearer " + key, forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        var wire: [[String: Any]] = messages.map { ["role": $0.role, "content": $0.content] }
        if let imagePNG {
            var parts: [[String: Any]] = []
            if !question.allSatisfy(\.isWhitespace) { parts.append(["type": "text", "text": question]) }
            parts.append(["type": "image_url", "image_url": ["url": "data:image/png;base64," + imagePNG.base64EncodedString()]])
            wire[wire.count - 1]["content"] = parts
        }
        request.httpBody = try JSONSerialization.data(withJSONObject: ["model": model, "messages": wire])
        self.request = request
        review = L.text("chat.nmodelCharactersNN", url.absoluteString, model, count) + messages.map {
            ($0.role == "user" ? L.text("chat.question") : L.text("mainPanel.answer")) + "\n" + $0.content
        }.joined(separator: "\n\n") + (imagePNG == nil ? "" : "\n" + L.text("chat.imagePrivacy"))
    }

    static func answer(_ data: Data) throws -> String {
        guard let message = try JSONDecoder().decode(Response.self, from: data).choices.first?.message,
              message.role == "assistant", !message.content.isEmpty else { throw Problem.response }
        return message.content
    }
}
