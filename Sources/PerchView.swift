import SwiftUI

/// Jarvis's mark: one swept wing.
struct Wing: Shape {
    func path(in r: CGRect) -> Path {
        func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: r.minX + x * r.width, y: r.minY + y * r.height) }
        var path = Path()
        path.move(to: p(0, 0.05))
        path.addCurve(to: p(1, 0.42), control1: p(0.4, 0.02), control2: p(0.78, 0.1))
        path.addCurve(to: p(0.62, 0.5), control1: p(0.86, 0.4), control2: p(0.74, 0.42))
        path.addCurve(to: p(0.34, 1), control1: p(0.5, 0.58), control2: p(0.42, 0.78))
        path.addCurve(to: p(0, 0.05), control1: p(0.34, 0.55), control2: p(0.2, 0.25))
        path.closeSubpath()
        return path
    }
}

private extension Color {
    static let ember = Color(red: 0.96, green: 0.6, blue: 0.4)
    static let onEmber = Color(red: 0.14, green: 0.07, blue: 0.04)
}

// MARK: Glass

private extension View {
    /// See-through Liquid Glass, smoked just enough to keep white text readable on any app.
    @ViewBuilder func glass(_ radius: CGFloat, id: String, in space: Namespace.ID, smoke: Double) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        if #available(macOS 26, *) {
            // A layer of its own: measured over a white page, tinting the glass itself left white text at a contrast of 1.6.
            background(.black.opacity(smoke), in: shape).glassEffect(.clear.interactive(), in: shape).glassEffectID(id, in: space)
        } else {
            background(.black.opacity(smoke + 0.1), in: shape)
        }
    }
}

/// Lets nearby pieces of glass flow into each other.
private struct Liquid<Content: View>: View {
    @ViewBuilder var content: Content
    var body: some View {
        if #available(macOS 26, *) { GlassEffectContainer(spacing: 4) { content } } else { content }
    }
}

// MARK: The bar

/// Everything Jarvis shows: nothing at rest, a small bar when called, and a message under it only when one is needed.
struct PerchView: View {
    @ObservedObject var agent: Agent
    var resized: (CGSize) -> Void = { _ in }
    @State private var hovering = false
    @State private var dragged = false
    @FocusState private var focused: Bool
    @Namespace private var space
    @Environment(\.accessibilityReduceMotion) private var still

    var body: some View {
        Liquid {
            VStack(alignment: agent.docked ? .leading : .center, spacing: 8) {
                if agent.visible { bar.transition(.scale(scale: 0.2, anchor: .top).combined(with: .opacity)) }
                if agent.showKeys { KeyCard(agent: agent).card("keys", space) }
                else if agent.showSetup { SetupCard(agent: agent).card("setup", space) }
                else if let count = agent.teaching { teach(count) }
                else if let question = agent.question { ask(question) }
                else if let note = agent.note { message(note) }
            }
        }
        .foregroundStyle(.white)
        .shadow(color: .black.opacity(0.45), radius: 1.5, y: 0.5)
        // Resting beside other buttons, it takes no more room than the wing needs.
        .padding(EdgeInsets(top: 4, leading: agent.docked ? 4 : 14, bottom: agent.resting ? 4 : 14, trailing: agent.resting ? 4 : 14))
        .fixedSize()
        .onGeometryChange(for: CGSize.self) { $0.size } action: { resized($0) }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: agent.docked ? .topLeading : .top)
        .animation(still ? nil : .spring(duration: 0.42, bounce: 0.22), value: agent.phase)
        .animation(still ? nil : .spring(duration: 0.42, bounce: 0.18), value: agent.note)
        .animation(still ? nil : .spring(duration: 0.42, bounce: 0.18), value: agent.question)
        .animation(still ? nil : .spring(duration: 0.42, bounce: 0.24), value: agent.visible)
        .animation(still ? nil : .spring(duration: 0.35, bounce: 0.15), value: hovering)
        .animation(still ? nil : .spring(duration: 0.35, bounce: 0.15), value: agent.typing)
        .animation(still ? nil : .spring(duration: 0.35, bounce: 0.15), value: agent.summoned)
        .animation(still ? nil : .spring(duration: 0.35, bounce: 0.15), value: agent.teaching)
        .animation(still ? nil : .spring(duration: 0.35, bounce: 0.15), value: agent.showKeys)
    }

    private var bar: some View {
        HStack(spacing: 10) {
            Button { if !dragged { agent.talk() } } label: {
                HStack(spacing: 10) {
                    mark.frame(width: 20, height: 15)
                    if agent.phase == .listening || agent.phase == .thinking {
                        Wave(loudness: { agent.loudness }, listening: agent.phase == .listening, still: still)
                            .frame(width: agent.phase == .listening ? 110 : 54, height: 20)
                        Text(agent.writing ? "Writing" : agent.currentModel.name).font(.system(size: 12, weight: .medium)).fixedSize()
                    }
                }.contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(agent.phase == .listening ? "Finish speaking" : "Speak to Jarvis")
            .help(agent.handsFree ? "Say “Jarvis” and what you need, or click" : "Click and say what you need")

            if agent.typing { field }
            else if agent.phase == .thinking || agent.phase == .listening {
                Button { agent.stop() } label: { Label("Stop", systemImage: "stop.fill").font(.system(size: 12, weight: .semibold)) }
                    .buttonStyle(MainButton(small: true)).help("Stop working (Esc)")
            } else if agent.phase == .idle, !agent.resting, hovering || agent.summoned { controls }

            // There whenever the bar is, to stop and hide it at any moment. It never quits Jarvis.
            if !agent.resting {
                Button { agent.tuckAway() } label: {
                    Image(systemName: "xmark").font(.system(size: 11, weight: .bold)).frame(width: 24, height: 24).contentShape(Rectangle())
                }
                .buttonStyle(.plain).accessibilityLabel("Hide").help("Hide")
            }
        }
        .padding(.leading, agent.docked ? 7 : 13).padding(.trailing, 7)
        .frame(height: agent.docked ? 26 : 34)
        .simultaneousGesture(DragGesture(minimumDistance: 5, coordinateSpace: .global)
            .onChanged { _ in if agent.docked { dragged = true; agent.drag?(false) } }
            .onEnded { _ in
                if dragged { agent.drag?(true) }
                DispatchQueue.main.async { dragged = false } // After the button had its chance to fire.
            })
        .glass(17, id: "bar", in: space, smoke: 0.32)
        .onHover { hovering = $0 }
        .contextMenu { options }
    }

    @ViewBuilder private var mark: some View {
        if agent.phase == .done {
            Image(systemName: "checkmark").font(.system(size: 13, weight: .semibold)).foregroundStyle(Color.ember).accessibilityLabel("Done")
        } else {
            // Colored while the microphone is on, so it's never a secret.
            Wing().fill(agent.phase == .listening || agent.hearsName ? Color.ember : Color.white)
        }
    }

    private var controls: some View {
        HStack(spacing: 8) {
            Button { agent.startTyping() } label: { Image(systemName: "keyboard").frame(width: 22, height: 22) }
                .buttonStyle(.plain).accessibilityLabel("Type instead").help("Type instead")
            Menu { options } label: { Text(agent.model.name) }
                .menuStyle(.button).buttonStyle(.plain).fixedSize().accessibilityLabel("Model and options")
        }
        .font(.system(size: 13, weight: .medium))
        .transition(.opacity)
    }

    @ViewBuilder private var options: some View {
        if let service = agent.service {
            Picker("AI", selection: Binding(get: { service }, set: { agent.use($0) })) { ForEach(agent.ready) { Text($0.name).tag($0) } }
            ModelPicker(agent: agent)
        }
        Button("AI and API keys…") { agent.showKeys = true }
        Divider()
        Picker("Thinking", selection: $agent.effort) { ForEach(Agent.efforts, id: \.0) { Text($0.1).tag($0.0) } }
        Picker("What it may do", selection: $agent.mode) { ForEach(Mode.allCases, id: \.self) { Text($0.title).tag($0) } }
        Divider()
        Toggle("Listen for “Jarvis”", isOn: $agent.handsFree)
        Button("Teach it my voice…") { agent.teach() }
        Toggle("Show what it does with a second cursor", isOn: $agent.showsSteps)
        Picker("Speech language", selection: $agent.language) { ForEach(Ears.languages, id: \.id) { Text($0.name).tag($0.id) } }
        Divider()
        Button("Setup…") { agent.showSetup = true }
        Button("Go to Sleep") { agent.sleep() }
        Button("Close Jarvis") { NSApp.terminate(nil) }
    }

    private var field: some View {
        TextField("What do you need?", text: $agent.draft)
            .textFieldStyle(.plain).font(.system(size: 14)).frame(width: 300)
            .focused($focused).onSubmit { agent.sendTyped() }
            .onAppear { DispatchQueue.main.async { focused = true } }
    }

    // MARK: Under the bar

    private func teach(_ count: Int) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Say “Jarvis”").font(.system(size: 14, weight: .semibold))
            Text("\(count + 1) of 3. Jarvis remembers how your Mac writes it, not your voice.").font(.system(size: 13)).foregroundStyle(.white.opacity(0.85))
                .fixedSize(horizontal: false, vertical: true)
            Button("Cancel") { agent.stop() }.buttonStyle(QuietButton())
        }
        .card("teach", space)
    }

    private func message(_ note: Agent.Note) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            ViewThatFits(in: .vertical) {
                words(note.text)
                ScrollView { words(note.text) }.frame(height: 220)
            }
            .frame(maxHeight: 220)
            if note.kind == .answer { ReplyField(agent: agent) }
            if note.needsKey { Button("AI and API keys…") { agent.note = nil; agent.showKeys = true }.buttonStyle(MainButton()) }
            if note.signIn { Button("Sign in to Claude Code") { SetupCard.signIn() }.buttonStyle(MainButton()) }
        }
        .card("note", space)
        .onHover { agent.holdNote($0) }
        .overlay(alignment: .topTrailing) {
            Button { agent.note = nil } label: { Image(systemName: "xmark").font(.system(size: 9, weight: .bold)).frame(width: 24, height: 24) }
                .buttonStyle(.plain).foregroundStyle(.white.opacity(0.85)).accessibilityLabel("Close").padding(4)
        }
    }

    private func words(_ text: String) -> some View {
        Text(text).font(.system(size: 14)).lineSpacing(2).textSelection(.enabled)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading).padding(.trailing, 14)
    }

    private func ask(_ question: Agent.Question) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            ViewThatFits(in: .vertical) {
                words(question.title).fontWeight(.semibold)
                ScrollView { words(question.title).fontWeight(.semibold) }.frame(height: 110)
            }.frame(maxHeight: 110)
            if !question.reason.isEmpty { Text(question.reason).font(.system(size: 13)).foregroundStyle(.white.opacity(0.85)) }
            HStack(spacing: 8) {
                Button("Allow") { agent.reply(true) }.buttonStyle(MainButton())
                Button("Don't") { agent.reply(false) }.buttonStyle(QuietButton())
                Spacer()
                if agent.phase == .listening { Text("or say yes or no").font(.system(size: 12)).foregroundStyle(.white.opacity(0.85)) }
            }
        }
        .card("ask", space)
    }
}

/// Answers Jarvis without speaking. It never takes the keyboard until it is clicked.
private struct ReplyField: View {
    @ObservedObject var agent: Agent
    @FocusState private var focused: Bool

    var body: some View {
        HStack(spacing: 6) {
            TextField("Reply", text: $agent.draft, prompt: Text(agent.phase == .listening ? "Just say it, or type" : "Say “Jarvis” and answer, or type").foregroundColor(.white.opacity(0.85)), axis: .vertical)
                .textFieldStyle(.plain).font(.system(size: 14)).lineLimit(1...4).focused($focused)
                .onSubmit { agent.sendTyped() }
            Button { agent.sendTyped() } label: { Image(systemName: "arrow.up").font(.system(size: 11, weight: .bold)).frame(width: 22, height: 22) }
                .buttonStyle(.plain).foregroundStyle(Color.onEmber).background(Color.ember, in: Circle()).accessibilityLabel("Send reply")
        }
        .padding(.leading, 11).padding(.trailing, 5).padding(.vertical, 5)
        .background(.black.opacity(0.22), in: RoundedRectangle(cornerRadius: 16))
        .overlay(RoundedRectangle(cornerRadius: 16).strokeBorder(.white.opacity(0.35)))
        .simultaneousGesture(TapGesture().onEnded { agent.takeKeyboard?(); focused = true })
        .onChange(of: focused) { agent.replying = focused }
    }
}

private extension View {
    func card(_ id: String, _ space: Namespace.ID) -> some View {
        padding(14).frame(width: 320, alignment: .leading).glass(20, id: id, in: space, smoke: 0.46).transition(.opacity.combined(with: .scale(scale: 0.9, anchor: .top)))
    }
}

struct MainButton: ButtonStyle {
    var small = false
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.font(.system(size: 13, weight: .medium)).foregroundStyle(Color.onEmber)
            .padding(.horizontal, small ? 10 : 14).padding(.vertical, small ? 4 : 6)
            .background(Color.ember.opacity(configuration.isPressed ? 0.75 : 1), in: Capsule())
    }
}

struct QuietButton: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.font(.system(size: 13, weight: .medium))
            .padding(.horizontal, 14).padding(.vertical, 6)
            .background(.white.opacity(configuration.isPressed ? 0.3 : 0.18), in: Capsule())
    }
}

/// Two strands of water: they rise with the voice while listening, and drift while the AI thinks.
private struct Wave: View {
    var loudness: () -> Float
    var listening: Bool
    var still: Bool

    var body: some View {
        TimelineView(.animation(minimumInterval: still ? 0.15 : 1 / 60)) { time in
            Canvas { canvas, size in
                let now = still ? 0 : time.date.timeIntervalSinceReferenceDate
                let height = listening ? 0.12 + 0.88 * Double(loudness()) : 0.3
                for strand in 0..<2 {
                    let shift = Double(strand) * 1.9
                    var path = Path()
                    for x in stride(from: 0, through: size.width, by: 2) {
                        let along = x / size.width
                        let swell = sin(along * .pi)
                        let ripple = sin(along * 8.5 - now * (listening ? 6 : 3) + shift) * 0.7 + sin(along * 15 + now * 2.6 + shift) * 0.3
                        let point = CGPoint(x: x, y: size.height / 2 + ripple * swell * height * size.height / 2 * 0.92)
                        if x == 0 { path.move(to: point) } else { path.addLine(to: point) }
                    }
                    canvas.stroke(path, with: .color(.ember.opacity(strand == 0 ? 1 : 0.45)), style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
                }
            }
        }
        .accessibilityLabel(listening ? "Listening" : "Working")
    }
}

/// Shows which macOS permissions are on, and opens the right place to change them.
struct SetupCard: View {
    @ObservedObject var agent: Agent
    @State private var sees = Eyes.allowed
    @State private var acts = Hands.allowed
    private let clock = Timer.publish(every: 1, on: .main, in: .common).autoconnect()

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            row("Your AI", agent.service?.name ?? "Bring your own API key.", agent.service != nil, "Choose") { agent.showKeys = true }
            row("Screen Recording", "To see your screen. Reopen Jarvis after.", sees) {
                CGRequestScreenCaptureAccess()
                Self.open("Privacy_ScreenCapture")
            }
            row("Accessibility", "To click and type for you.", acts) {
                Hands.askForPermission()
                Self.open("Privacy_Accessibility")
            }
            Text("Say “Jarvis” and what you need, or press ⌃⌥Space. In Claude, the wing stays beside the search button, and you can drag it. In other apps, point at the camera. The microphone stays on to catch the name. Speech is turned into text on this Mac, and anything said before the name is dropped. Requests and screen pictures go to the AI you chose. To turn the microphone off, right-click the wing.")
                .font(.system(size: 12)).foregroundStyle(.white.opacity(0.85)).fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 8) {
                // Closing this card must never turn listening off. That is only in the menu, where it says so.
                Button("Done") { agent.handsFree = true; agent.showSetup = false }.buttonStyle(MainButton())
                Button("Teach it my voice") { agent.teach() }.buttonStyle(QuietButton())
            }
        }
        .font(.system(size: 13))
        .onReceive(clock) { _ in sees = Eyes.allowed; acts = Hands.allowed }
    }

    private func row(_ name: String, _ why: String, _ on: Bool, _ label: String = "Allow", _ allow: @escaping () -> Void) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(name).fontWeight(.semibold)
                Text(why).font(.system(size: 12)).foregroundStyle(.white.opacity(0.85))
            }
            Spacer()
            if on { Image(systemName: "checkmark").foregroundStyle(Color.ember).accessibilityLabel("On") }
            else { Button(label, action: allow).buttonStyle(QuietButton()) }
        }
    }

    static func open(_ pane: String) {
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?\(pane)")!)
    }

    /// Opens Terminal on Claude Code's own sign-in. Jarvis never sees the login.
    static func signIn() {
        guard let claude = Brain.locate() else { return }
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("Sign in to Claude Code.command")
        try? "#!/bin/zsh\n'\(claude)' auth login\n".write(to: file, atomically: true, encoding: .utf8)
        try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: file.path)
        NSWorkspace.shared.open(file)
    }
}

/// Short lists show whole. OpenRouter has hundreds, so those go by maker.
struct ModelPicker: View {
    @ObservedObject var agent: Agent

    var body: some View {
        if agent.models.count <= 40 {
            Picker("Model", selection: $agent.model) { items(agent.models) }
        } else {
            let makers = Dictionary(grouping: agent.models) { $0.id.split(separator: "/").first.map(String.init) ?? "" }
            Menu("Model: \(agent.model.name)") {
                ForEach(makers.keys.sorted(), id: \.self) { maker in
                    Picker(maker, selection: $agent.model) { items(makers[maker] ?? []) }.pickerStyle(.menu)
                }
            }
        }
    }

    private func items(_ models: [Model]) -> some View { ForEach(models, id: \.self) { Text($0.hint.isEmpty ? $0.name : "\($0.name), \($0.hint)").tag($0) } }
}

/// Where people add their own API key. The key goes to the Keychain and is never shown again.
struct KeyCard: View {
    @ObservedObject var agent: Agent
    @State private var service = Service.claude
    @State private var key = ""
    @State private var address = UserDefaults.standard.string(forKey: "address") ?? ""
    @State private var problem = ""
    @State private var checking = false

    private var connected: Bool { agent.service == service }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Your AI").font(.system(size: 14, weight: .semibold))
                Spacer()
                Picker("AI", selection: $service) { ForEach(Service.offered) { Text($0.name).tag($0) } }.labelsHidden().fixedSize()
            }
            if service == .claudeCode {
                Text("Uses the Claude Code login on this Mac. No key needed.").foregroundStyle(.white.opacity(0.85))
            } else {
                if service == .other { box { TextField("Address", text: $address, prompt: hint("https://… or http://localhost:11434/v1")) } }
                box { SecureField("API key", text: $key, prompt: hint(agent.keys.key(service) == nil ? "Paste your API key" : "Saved. Paste a new one to change it")) }
                Text(service == .other ? "For any service that speaks OpenAI's format. A model on this Mac needs no key." : "Kept in this Mac's Keychain and sent only to \(service.name). You pay \(service.name) for what you use.")
                    .font(.system(size: 12)).foregroundStyle(.white.opacity(0.85)).fixedSize(horizontal: false, vertical: true)
            }
            if !problem.isEmpty { Text(problem).font(.system(size: 12.5, weight: .medium)).foregroundStyle(Color.ember).fixedSize(horizontal: false, vertical: true) }
            if connected { ModelPicker(agent: agent).fixedSize() }
            HStack(spacing: 8) {
                if connected, key.isEmpty { Button("Done") { agent.showKeys = false }.buttonStyle(MainButton()) } else {
                    Button(checking ? "Checking…" : agent.ready.contains(service) && key.isEmpty ? "Use" : "Save") { save() }.buttonStyle(MainButton()).disabled(checking)
                }
                if let page = service.keyPage, agent.keys.key(service) == nil { Button("Get a key") { NSWorkspace.shared.open(page) }.buttonStyle(QuietButton()) }
                if service != .claudeCode, agent.ready.contains(service) { Button("Delete key") { agent.forgetKey(service) }.buttonStyle(QuietButton()) }
            }
        }
        .font(.system(size: 13))
        .onAppear { service = agent.service ?? .claude }
        .onChange(of: service) { problem = ""; key = "" }
    }

    private func hint(_ text: String) -> Text { Text(text).foregroundColor(.white.opacity(0.7)) }

    private func box(@ViewBuilder _ field: () -> some View) -> some View {
        field().textFieldStyle(.plain).onSubmit { save() }
            .padding(.horizontal, 11).padding(.vertical, 8)
            .background(.black.opacity(0.22), in: RoundedRectangle(cornerRadius: 12))
            .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(.white.opacity(0.35)))
            .simultaneousGesture(TapGesture().onEnded { agent.takeKeyboard?() })
    }

    private func save() {
        guard !checking else { return }
        if key.isEmpty, service != .other, agent.use(service) { return problem = "" }
        checking = true
        problem = ""
        let typed = key, chosen = service
        Task {
            let wrong = await agent.connect(chosen, key: typed, address: address)
            checking = false
            problem = wrong ?? ""
            if wrong == nil { key = "" }
        }
    }
}
