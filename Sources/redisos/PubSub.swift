import SwiftUI

struct PubSubView: View {
    let profile: Profile
    let nodes: [Server]
    let revision: Int
    @LocalState private var channels = [String]()
    @LocalState private var channel = "redisos:demo"
    @LocalState private var destination = "redisos:demo"
    @LocalState private var payload = ""
    @LocalState private var subscriptions = [String]()
    @LocalState private var running = Set<String>()
    @LocalState private var paused: [ChannelMessage]?
    @LocalState private var search = ""
    @LocalState private var counts = [String:Int]()
    @LocalState private var totals = [String:Int]()
    @LocalState private var traffic = [TrafficPoint]()
    @LocalState private var tickCount = 0
    @LocalState private var selection: UUID?
    @LocalState private var filter: String?
    @LocalState private var seconds = 0
    @LocalState private var frozenTime: Date?
    @LocalState private var composer = false
    @LocalState private var jsonMode = false
    @LocalState private var channelSearch = ""
    @LocalState private var replayTarget: ChannelMessage?
    private var visible: [ChannelMessage] {
        let now = frozenTime ?? traffic.last?.time ?? Date()
        let since = seconds == 0 ? nil : now.addingTimeInterval(-Double(seconds))
        return (paused ?? messages).filter { $0.matches(channel: filter, search: search, since: since) }
    }
    private func export() {
        let snapshot = visible
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "messages.json"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let encoder = JSONEncoder()
            encoder.dateEncodingStrategy = .iso8601
            encoder.outputFormatting = .prettyPrinted
            try encoder.encode(snapshot).write(to:url,options:.atomic)
        } catch { self.error = error.localizedDescription }
    }
    @LocalState private var messages = [ChannelMessage]()
    @LocalState private var received = 0
    private var connected: Bool { !running.isEmpty }
    @LocalState private var sending = false
    @LocalState private var error = ""
    @LocalState private var discoveryError = ""
    @LocalState private var receipt = ""
    @LocalState private var confirm = false
    @LocalState private var channelRevision = 0

    func discover() async {
        var names = Set<String>()
        var errors = [String]()
        for node in nodes {
            do {
                let reply = try await node.call("PUBSUB", args: ["CHANNELS"])
                for item in reply.items {
                    if let data = item.data, let name = String(data: data, encoding: .utf8) { names.insert(name) }
                }
            } catch { errors.append(node.name + " · " + error.localizedDescription) }
        }
        guard !Task.isCancelled else { return }
        let sorted = names.sorted()
        var subscribers = [String:Int]()
        if errors.isEmpty {
            for node in nodes {
                for start in stride(from: 0, to: sorted.count, by: 200) {
                    guard !Task.isCancelled else { return }
                    let batch = Array(sorted[start...].prefix(200))
                    do {
                        let reply = try await node.call("PUBSUB", args: ["NUMSUB"] + batch)
                        let values = ChannelCounts.parse(reply)
                        subscribers.merge(values, uniquingKeysWith: +)
                    } catch { errors.append(node.name + " · " + error.localizedDescription); break }
                }
            }
        }
        guard !Task.isCancelled else { return }
        counts = errors.isEmpty ? subscribers : [:]
        channels = sorted
        discoveryError = errors.joined(separator: "\n")
    }

    func listen(_ name:String) async {
        guard let node = nodes.first else { return }
        let pattern = name.contains { "*?[".contains($0) }
        while !Task.isCancelled {
            do {
                let stream = try await node.subscribe(name,pattern:pattern)
                for try await frame in stream {
                    try Task.checkCancellation()
                    let parts = frame.items
                    guard parts.count >= 3 else { continue }
                    switch parts[0].text {
                    case "subscribe","psubscribe":
                        running.insert(name)
                        error = ""
                        channelRevision += 1
                    case "message","pmessage":
                        guard let last = parts.last, let data = last.data else { continue }
                        let text = data.count > 65536
                            ? String(decoding:data.prefix(65536),as:UTF8.self) + "\n[Preview truncated at 64 KB]" : last.text
                        received += 1
                        let source = parts[parts.count-2].text
                        tickCount += 1
                        if totals[source] != nil || totals.count < 5000 { totals[source, default: 0] += 1 }
                        messages.insert(ChannelMessage(channel:source, text:text,
                            replayable:data.count <= 65536 && String(data:data, encoding:.utf8) != nil),at:0)
                        if messages.count > 500 { messages.removeLast() }
                    default: continue
                    }
                }
            } catch {
                if Task.isCancelled { return }
                running.remove(name)
                self.error = "\(name) · \(error.localizedDescription) · Retrying in 5 s"
            }
            try? await Task.sleep(for:.seconds(5))
        }
    }

    func publish() {
        guard !profile.config.readOnly, !sending, let node = nodes.first else { return }
        let target = destination
        let body = payload
        sending = true
        error = ""
        receipt = ""
        Task {
            defer { sending = false }
            do {
                let count = try await node.call("PUBLISH", args: [target,body]).text
                guard destination == target && payload == body else { return }
                receipt = "Published to \(target) · \(count) local deliveries"
            } catch { self.error = error.localizedDescription }
        }
    }

    @LocalState private var preferredWidth: CGFloat = 225
    @GestureState private var drag: CGFloat = 0

    static func channelWidth(available: CGFloat, preferred: CGFloat) -> CGFloat {
        min(max(180, preferred), 310, max(180, available - 440))
    }

    var body: some View {
        GeometryReader { area in
            let width = Self.channelWidth(available: area.size.width, preferred: preferredWidth + drag)
            HStack(alignment: .top, spacing: 0) {
                channelPanel.frame(width: width, height: area.size.height, alignment: .topLeading)
                    .clipped()
                Divider().overlay {
                    Color.clear.frame(width: 8).contentShape(Rectangle())
                        .gesture(DragGesture(minimumDistance: 1, coordinateSpace: .global)
                            .updating($drag) { value, state, _ in state = value.translation.width }
                            .onEnded { value in
                                preferredWidth = Self.channelWidth(available: area.size.width,
                                    preferred: preferredWidth + value.translation.width)
                            })
                }
                messagesPanel(width: area.size.width - width - 1)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            }.frame(width: area.size.width, height: area.size.height, alignment: .topLeading)
        }
    }

    private var channelPanel: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("Active channels").font(.headline)
                Spacer()
                Text(String(channels.count)).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
            }.padding(14)
            TextField("Filter channels", text: $channelSearch).padding(.horizontal, 10).padding(.bottom, 10)
            Divider()
            if !discoveryError.isEmpty {
                ScrollView { ErrorBanner(message: discoveryError) }.frame(maxHeight: 115)
            }
            if channels.isEmpty {
                if discoveryError.isEmpty {
                    VStack(spacing: 8) {
                        Image(systemName: "antenna.radiowaves.left.and.right").font(.title2)
                        Text("No active channels").font(.callout.weight(.medium))
                        Text("Enter a channel name and click Subscribe.").font(.caption)
                    }
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity).padding(14).padding(.top, 16)
                }
                Spacer(minLength: 0)
            } else {
                List(channels.filter { channelSearch.isEmpty || $0.localizedCaseInsensitiveContains(channelSearch) }, id: \.self) { name in
                    Button {
                        channel = name
                        if payload.isEmpty { destination = name }
                        receipt = ""
                    } label: {
                        VStack(alignment: .leading, spacing: 5) {
                            Label(name, systemImage: running.contains(name) ? "dot.radiowaves.left.and.right" : "number")
                                .lineLimit(1).truncationMode(.middle)
                            Text((counts[name].map(String.init) ?? "—") + " direct · " + String(totals[name] ?? 0) + " received")
                                .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                                .help("Direct subscribers across discovered nodes · Messages received here")
                        }.padding(.vertical, 4).frame(maxWidth:.infinity,alignment:.leading).contentShape(Rectangle())
                    }.buttonStyle(.plain).help(name)
                }.listStyle(.plain)
            }
        }
    }

    private func messagesPanel(width: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                TextField("Channel or pattern", text: $channel)
                Button("Subscribe") { subscriptions.append(channel) }
                    .buttonStyle(.borderedProminent).disabled(channel.isEmpty || subscriptions.contains(channel))
                if !profile.config.readOnly {
                    Toggle("Publish", systemImage: "paperplane", isOn: $composer).toggleStyle(.button)
                }
            }
            ScrollView(.horizontal, showsIndicators: false) {
                HStack {
                    ForEach(subscriptions, id: \.self) { name in
                        Button {
                            subscriptions.removeAll { $0 == name }
                            running.remove(name)
                            channelRevision += 1
                        } label: {
                            Label(name, systemImage: "xmark.circle").foregroundStyle(running.contains(name) ? Color.green : .secondary)
                        }.task { await listen(name) }.help("Unsubscribe")
                    }
                }
            }.frame(height: subscriptions.isEmpty ? 0 : 24)
            if !error.isEmpty { ScrollView { ErrorBanner(message: error) }.frame(maxHeight: 60) }
            TrafficStrip(points: traffic, received: received)
            Divider()
            let shown = visible
            filters(count: shown.count)
            let current = shown.first { $0.id == selection }
            let layout = width >= 690 ? AnyLayout(HStackLayout(spacing: 0)) : AnyLayout(VStackLayout(spacing: 0))
            layout {
                messageTable(shown)
                if let current {
                    Divider()
                    MessageInspector(message: current, writable: !profile.config.readOnly, close: { selection = nil }) {
                        if !payload.isEmpty && payload != current.text { replayTarget = current }
                        else { replay(current) }
                    }.id(current.id).frame(width: width >= 690 ? min(400, width * 0.42) : nil)
                }
            }
            .onChange(of: composer) { _, opened in
                if opened && width < 690 { selection = nil }
            }
            .onChange(of: selection) { _, item in
                if item != nil && width < 690 { composer = false }
            }
            if composer && !profile.config.readOnly {
                Divider()
                PayloadEditor(destination: $destination, payload: $payload, json: $jsonMode, sending: sending) {
                    if profile.environment == .prod || profile.environment == nil { confirm = true }
                    else { publish() }
                }
                .onChange(of: destination) { _,_ in receipt = "" }
                .onChange(of: payload) { _,_ in receipt = "" }
                if !receipt.isEmpty { Text(receipt).font(.caption).foregroundStyle(.secondary).lineLimit(1) }
            }
        }.padding(12).textFieldStyle(.roundedBorder)
        .task(id: "\(revision)-\(channelRevision)") {
            while !Task.isCancelled {
                await discover()
                try? await Task.sleep(for: .seconds(5))
            }
        }
        .task {
            while !Task.isCancelled {
                do { try await Task.sleep(for: .seconds(1)) } catch { return }
                traffic.append(TrafficPoint(count: tickCount))
                tickCount = 0
                if traffic.count > 60 { traffic.removeFirst() }
            }
        }
        .sheet(isPresented: $confirm) { ConfirmWrite(profile: profile, summary: "Publish to " + destination, action: publish) }
        .alert("Replace the current draft?", isPresented: Binding(get: { replayTarget != nil }, set: { if !$0 { replayTarget = nil } }),
               presenting: replayTarget) { item in
            Button("Cancel", role: .cancel) {}
            Button("Replace") { replay(item) }
        } message: { _ in Text("Replay loads the message into the editor without sending it.") }
    }

    private func replay(_ item: ChannelMessage) {
        guard item.replayable, !profile.config.readOnly else { return }
        destination = item.channel
        payload = item.text
        jsonMode = PayloadEditor.valid(item.text)
        composer = true
        selection = nil
    }

    private func filters(count: Int) -> some View {
        VStack(spacing: 8) {
            HStack {
                TextField("Search latest 500", text: $search)
                Menu {
                    Button("All channels") { filter = nil }
                    ForEach(Set((paused ?? messages).map(\.channel)).sorted(), id: \.self) { name in
                        Button(name) { filter = name }
                    }
                } label: { Text(filter ?? "All channels").lineLimit(1) }.frame(maxWidth: 135)
                Picker("Time", selection: $seconds) {
                    Text("All time").tag(0)
                    Text("15 sec").tag(15)
                    Text("1 min").tag(60)
                    Text("5 min").tag(300)
                }.labelsHidden().fixedSize()
            }
            HStack {
                Text("\(count) shown").foregroundStyle(.secondary)
                Spacer()
                Button(paused == nil ? "Pause" : "Resume", systemImage: paused == nil ? "pause" : "play") {
                    frozenTime = paused == nil ? Date() : nil
                    paused = paused == nil ? messages : nil
                }
                Button("Export", action: export).disabled(count == 0)
                Button("Clear") {
                    messages = []; received = 0; paused = nil; selection = nil
                    totals = [:]; tickCount = 0; traffic = []; frozenTime = nil; filter = nil
                }
            }
        }.controlSize(.small)
    }

    private func messageTable(_ shown: [ChannelMessage]) -> some View {
        Table(shown, selection: $selection) {
            TableColumn("Time") { Text($0.time, style: .time).font(.caption.monospacedDigit()) }.width(82)
            TableColumn("Channel") { Text($0.channel).lineLimit(1).truncationMode(.middle) }.width(min: 70, ideal: 106, max: 165)
            TableColumn("Payload") { Text(verbatim: String($0.text.prefix(180))).font(.callout.monospaced()).lineLimit(1) }
        }.overlay {
            if shown.isEmpty {
                if !(paused ?? messages).isEmpty {
                    Button("No matches · Reset filters") { filter = nil; seconds = 0; search = "" }
                } else {
                    Text(paused != nil ? "Paused" : connected ? "Waiting for messages…" : "Subscribe to see live messages.")
                        .foregroundStyle(.secondary).allowsHitTesting(false)
                }
            }
        }
    }
}
