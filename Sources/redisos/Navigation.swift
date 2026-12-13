import SwiftUI

struct QuickOpen: View {
    let profiles:[Profile]
    let current: Profile?
    let select:(UUID,Page?)->Void
    @Environment(\.dismiss) var dismiss
    @LocalState var query = ""
    @FocusState var focused: Bool
    var body: some View {
        VStack {
            TextField("Find a connection or page",text:$query).focused($focused).font(.title3)
            List {
                if let current {
                    ForEach(Page.allCases.filter { query.isEmpty || $0.rawValue.localizedCaseInsensitiveContains(query) },id:\.self) { page in
                        Button { select(current.id,page); dismiss() } label: {
                            Label(page.rawValue,systemImage:page.icon).frame(maxWidth:.infinity,alignment:.leading)
                        }
                    }
                }
                ForEach(profiles.filter { query.isEmpty || ($0.name+" "+$0.server.name+" "+$0.config.group).localizedCaseInsensitiveContains(query) }) { p in
                    Button { select(p.id,nil); dismiss() } label: {
                        HStack { Text(p.name); Text(p.server.name).foregroundStyle(.secondary); Spacer(); p.badge }
                    }
                }
            }.buttonStyle(.plain)
            Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
        }.padding().frame(width:470,height:370).onAppear { focused = true }
    }
}

extension Browser {
    var tabs:some View {
        ScrollView(.horizontal,showsIndicators:false) {
            HStack {
                ForEach(all.filter { online.contains($0.id) }) { p in
                    HStack(spacing:6) {
                        Button { active = p.id } label: {
                            HStack { Circle().fill(p.color).frame(width:9,height:9); Text(p.name).lineLimit(1) }
                        }
                        Button { online.remove(p.id) } label:{ Image(systemName:"xmark").font(.caption) }.help("Disconnect")
                    }.buttonStyle(.plain).padding(8)
                    .background(active == p.id ? Color.accentColor.opacity(0.16) : Color.secondary.opacity(0.08),in:RoundedRectangle(cornerRadius:7))
                }
            }.padding(8)
        }
    }
    func exportProfiles() {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "redisos-connections.json"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let safe = profiles.saved.map { profile -> Profile in
                var item = profile
                item.options?.credential = nil
                item.options?.identity = ""
                return item
            }
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted,.sortedKeys]
            try encoder.encode(safe).write(to:url,options:.atomic)
        } catch { failure = error.localizedDescription }
    }
    func importProfiles() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let data = try Data(contentsOf:url)
            guard data.count < 2_000_000 else { throw Failure("File too large.") }
            let imported = try JSONDecoder().decode([Profile].self,from:data)
            for item in imported {
                let address = item.host.contains(":") ? "[\(item.host)]" : item.host
                var profile = try Profile(name:item.name,address:address,port:String(item.port),tls:item.tls,
                                          environment:item.environment,customColor:item.customColor,
                                          sshID:item.sshID == nil ? nil : UUID())
                profile.options = item.config
                profile.options?.credential = nil
                profile.options?.identity = ""
                profile.options?.readOnly = true
                try profiles.save(profile)
            }
            failure = ""
        } catch { failure = error.localizedDescription }
    }
    var utilities:some View {
        HStack {
            SettingsLink { Label("Settings",systemImage:"gearshape") }
            Spacer()
            Menu {
                Button("Import as read only…",action:importProfiles)
                Button("Export without secrets…",action:exportProfiles)
                Divider()
                Picker("Appearance",selection:$theme) {
                    ForEach(["System","Light","Dark"],id:\.self) { Text($0) }
                }
            } label: { Image(systemName:"ellipsis.circle") }.menuStyle(.borderlessButton).fixedSize()
        }.padding(.horizontal)
    }
    var savedRows:some View {
        let grouped = Dictionary(grouping:profiles.saved,by:{ $0.config.group })
        return ForEach(grouped.keys.sorted(),id:\.self) { group in
            if !group.isEmpty { Text(group).font(.caption.bold()).foregroundStyle(.secondary).padding(.leading,10) }
            rows(grouped[group] ?? [],saved:true)
        }
    }
}

@MainActor
final class IdleWatch: ObservableObject {
    private var token:Any?
    private var last = Date()
    init() {
        token = NSEvent.addLocalMonitorForEvents(matching:[.keyDown,.leftMouseDown,.rightMouseDown,.scrollWheel]) { [weak self] event in
            self?.last = Date()
            return event
        }
    }
    func expired(_ minutes:Int) -> Bool { minutes > 0 && Date().timeIntervalSince(last) >= Double(minutes)*60 }
    deinit { if let token { NSEvent.removeMonitor(token) } }
}
