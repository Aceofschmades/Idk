import SwiftUI
import Security

@main struct ChatBoxApp: App {
    var body: some Scene { WindowGroup { ChatView() } }
}

enum Provider: String, CaseIterable, Identifiable {
    case claude = "Claude", openai = "ChatGPT", grok = "Grok", gemini = "Gemini"
    var id: Self { self }
    var base: String {
        switch self {
        case .claude: return "https://api.anthropic.com/v1/"
        case .openai: return "https://api.openai.com/v1/"
        case .grok: return "https://api.x.ai/v1/"
        case .gemini: return "https://generativelanguage.googleapis.com/v1beta/openai/"
        }
    }
}

enum Keys {
    static func query(_ p: Provider) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: "ChatBox", kSecAttrAccount as String: p.rawValue]
    }
    static func load(_ p: Provider) -> String {
        var q = query(p)
        q[kSecReturnData as String] = true
        var out: AnyObject?
        SecItemCopyMatching(q as CFDictionary, &out)
        return (out as? Data).flatMap { String(data: $0, encoding: .utf8) } ?? ""
    }
    static func save(_ key: String, _ p: Provider) {
        SecItemDelete(query(p) as CFDictionary)
        var q = query(p)
        q[kSecValueData as String] = Data(key.trimmingCharacters(in: .whitespacesAndNewlines).utf8)
        SecItemAdd(q as CFDictionary, nil)
    }
}

struct Message: Identifiable {
    let id = UUID()
    let role: String
    let text: String
}

struct APIError: LocalizedError {
    let errorDescription: String?
}

func call(_ p: Provider, _ path: String, body: [String: Any]? = nil) async throws -> [String: Any] {
    var r = URLRequest(url: URL(string: p.base + path)!)
    r.timeoutInterval = 120
    let key = Keys.load(p)
    if p == .claude {
        r.setValue(key, forHTTPHeaderField: "x-api-key")
        r.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version")
    } else {
        r.setValue("Bearer " + key, forHTTPHeaderField: "Authorization")
    }
    if let body {
        r.httpMethod = "POST"
        r.setValue("application/json", forHTTPHeaderField: "Content-Type")
        r.httpBody = try JSONSerialization.data(withJSONObject: body)
    }
    let (data, resp) = try await URLSession.shared.data(for: r)
    let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
    if code != 200 { throw APIError(errorDescription: "Error \(code): " + String(decoding: data, as: UTF8.self)) }
    return (try JSONSerialization.jsonObject(with: data) as? [String: Any]) ?? [:]
}

struct ChatView: View {
    @AppStorage("provider") private var provider = Provider.claude
    @AppStorage("language") private var language = "Swift"
    @AppStorage("model.Claude") private var claudeModel = "claude-sonnet-5-6"
    @AppStorage("model.ChatGPT") private var openaiModel = ""
    @AppStorage("model.Grok") private var grokModel = ""
    @AppStorage("model.Gemini") private var geminiModel = ""
    @State private var messages: [Message] = []
    @State private var input = ""
    @State private var busy = false
    @State private var error = ""
    @State private var settings = false

    var model: String {
        switch provider {
        case .claude: return claudeModel
        case .openai: return openaiModel
        case .grok: return grokModel
        case .gemini: return geminiModel
        }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 12) {
                    ForEach(messages) { m in
                        Text(m.text)
                            .textSelection(.enabled)
                            .padding(12)
                            .background(m.role == "user" ? Color.blue.opacity(0.2) : Color.gray.opacity(0.15), in: RoundedRectangle(cornerRadius: 16))
                            .frame(maxWidth: .infinity, alignment: m.role == "user" ? .trailing : .leading)
                    }
                    if busy { ProgressView() }
                    if !error.isEmpty { Text(error).font(.caption).foregroundStyle(.red).textSelection(.enabled) }
                }.padding()
            }
            .defaultScrollAnchor(.bottom)
            .safeAreaInset(edge: .bottom) {
                HStack {
                    TextField("Message \(provider.rawValue)", text: $input, axis: .vertical)
                        .lineLimit(1...5).textFieldStyle(.roundedBorder)
                    Button { Task { await send() } } label: { Image(systemName: "arrow.up.circle.fill").font(.title) }
                        .disabled(busy || input.isEmpty)
                }.padding().background(.bar)
            }
            .navigationTitle(provider.rawValue)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) { Button("New") { messages = []; error = "" }.disabled(busy) }
                ToolbarItem(placement: .topBarTrailing) { Button { settings = true } label: { Image(systemName: "gear") }.disabled(busy) }
            }
            .sheet(isPresented: $settings) {
                SettingsView(provider: $provider, language: $language, claude: $claudeModel, openai: $openaiModel, grok: $grokModel, gemini: $geminiModel)
            }
        }
    }

    func send() async {
        error = ""
        if Keys.load(provider).isEmpty || model.isEmpty {
            error = "Add an API key and pick a model in settings."
            return
        }
        let text = input
        input = ""
        messages.append(Message(role: "user", text: text))
        busy = true
        defer { busy = false }
        var history = messages.map { ["role": $0.role, "content": $0.text] }
        let system = "When writing iOS code, use \(language)."
        do {
            let reply: String?
            if provider == .claude {
                let json = try await call(provider, "messages", body: ["model": model, "max_tokens": 4096, "system": system, "messages": history])
                reply = (json["content"] as? [[String: Any]])?.compactMap { $0["text"] as? String }.joined()
            } else {
                history.insert(["role": "system", "content": system], at: 0)
                let json = try await call(provider, "chat/completions", body: ["model": model, "messages": history])
                let choice = (json["choices"] as? [[String: Any]])?.first
                reply = (choice?["message"] as? [String: Any])?["content"] as? String
            }
            messages.append(Message(role: "assistant", text: reply ?? "(empty reply)"))
        } catch {
            self.error = error.localizedDescription
            messages.removeLast()
            input = text
        }
    }
}

struct SettingsView: View {
    @Binding var provider: Provider
    @Binding var language: String
    @Binding var claude: String
    @Binding var openai: String
    @Binding var grok: String
    @Binding var gemini: String
    @Environment(\.dismiss) private var dismiss
    @State private var key = ""
    @State private var models: [String] = []
    @State private var status = ""

    var model: Binding<String> {
        switch provider {
        case .claude: return $claude
        case .openai: return $openai
        case .grok: return $grok
        case .gemini: return $gemini
        }
    }

    var body: some View {
        NavigationStack {
            Form {
                Picker("Service", selection: $provider) {
                    ForEach(Provider.allCases) { Text($0.rawValue).tag($0) }
                }
                Section("API key") {
                    SecureField("Paste key", text: $key)
                    Button("Save key") { Keys.save(key, provider); status = "Saved" }
                }
                Section("Model") {
                    TextField("Model name", text: model).textInputAutocapitalization(.never).autocorrectionDisabled()
                    Button("Load models") { Task { await load() } }
                    ForEach(models, id: \.self) { m in Button(m) { model.wrappedValue = m; models = [] } }
                }
                Picker("Code language", selection: $language) {
                    Text("Swift").tag("Swift")
                    Text("Objective-C").tag("Objective-C")
                }
                if !status.isEmpty { Text(status).font(.caption) }
            }
            .navigationTitle("Settings")
            .toolbar { Button("Done") { dismiss() } }
            .onAppear { key = Keys.load(provider) }
            .onChange(of: provider) { key = Keys.load(provider); models = []; status = "" }
        }
    }

    func load() async {
        status = "Loading..."
        let p = provider
        do {
            let json = try await call(p, "models")
            let list = (json["data"] as? [[String: Any]])?.compactMap { ($0["id"] as? String)?.replacingOccurrences(of: "models/", with: "") } ?? []
            if p == provider { models = list.sorted(); status = "" }
        } catch {
            status = error.localizedDescription
        }
    }
}
