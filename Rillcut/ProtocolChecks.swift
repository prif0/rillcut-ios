import Foundation

enum CallbackCheck {
    static func resolve(path: String, state: String, client: String?) throws -> (id: String, code: String) {
        guard path.utf8.count < 32768, path.hasPrefix("/auth/callback?"), let parts = URLComponents(string: path),
            parts.path == "/auth/callback", parts.fragment == nil, let items = parts.queryItems
        else {
            throw CutError("Invalid browser callback.")
        }
        func field(_ key: String) throws -> String? {
            let matches = items.filter { $0.name == key }
            guard matches.count < 2 else { throw CutError("Ambiguous sign-in response.") }
            return matches.first?.value
        }
        guard !state.isEmpty, try field("state") == state else {
            throw CutError("The browser session didn’t match. Start sign-in again.")
        }
        if items.contains(where: { $0.name == "error" }) {
            throw CutError("ChatGPT declined this sign-in or plan permission. You can still edit locally.")
        }
        guard let code = try field("code"), !code.isEmpty, let id = try field("client_id") ?? client,
            !id.isEmpty, id != "dynamic_agent_client", client == nil || client == id
        else {
            throw CutError("OpenAI didn’t return a matching client registration. Try signing in again.")
        }
        return (id, code)
    }
    static func canUse(_ scope: String) -> Bool {
        let values = Set(scope.split(separator: " ").map(String.init))
        return values.contains("chatgpt.tokens.use.direct") && values.contains("resource.invoke")
    }
}

enum ReadRetry {
    static func delay(method: String, status: Int, attempt: Int) -> UInt64? {
        guard method == "GET", [500, 502, 503, 504, 520].contains(status) else { return nil }
        switch attempt {
        case 0: return 650_000_000
        case 1: return 1_750_000_000
        default: return nil
        }
    }
}

struct PlanStream {
    private(set) var done = false
    private var output = ""
    mutating func receive(_ line: String) throws {
        guard !done, line.hasPrefix("data:") else { return }
        guard line.utf8.count < 4_000_000 else { throw CutError("The edit response is too large.") }
        guard let event = try? JSONSerialization.jsonObject(with: Data(line.dropFirst(5).utf8)) as? [String: Any] else {
            return
        }
        switch event["type"] as? String {
        case "response.output_text.delta": output += (event["delta"] as? String ?? "")
        case "response.output_text.done": if output.isEmpty { output = event["text"] as? String ?? "" }
        case "response.failed", "error", "response.incomplete":
            throw CutError("ChatGPT couldn’t finish that edit. Try rephrasing it.")
        case "response.completed": done = true
        default: break
        }
        if output.utf8.count > 48_000 { throw CutError("The edit response is too long. Try a shorter request.") }
    }
    func result() throws -> EditPlan {
        guard done, let a = output.firstIndex(of: "{"), let b = output.lastIndex(of: "}"), a <= b,
            let plan = try? JSONDecoder().decode(EditPlan.self, from: Data(output[a...b].utf8))
        else {
            throw CutError("No valid edit was returned. Try a shorter instruction.")
        }
        return plan
    }
}
