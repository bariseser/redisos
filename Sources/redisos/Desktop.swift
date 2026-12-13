import SwiftUI
import LocalAuthentication
import UserNotifications
import CryptoKit

@MainActor
final class Desktop:ObservableObject {
    static let shared = Desktop()
    @Published var locked = UserDefaults.standard.bool(forKey:"lockAtLaunch")
    @Published var reason = ""
    @Published var sessions = [UUID:Set<String>]()
    @Published var recent = UserDefaults.standard.stringArray(forKey:"recent") ?? []
    @Published var update = ""
    @Published var downloaded:URL?
    @Published var checking = false
    var online:[String] { Set(sessions.values.flatMap(Array.init)).sorted() }
    func remember(_ id:UUID) {
        recent = Array(([id.uuidString]+recent.filter{$0 != id.uuidString}).prefix(8))
        UserDefaults.standard.set(recent,forKey:"recent")
    }
    func authorize(_ reason:String) async throws {
        let ctx = LAContext()
        let allowed = try await ctx.evaluatePolicy(.deviceOwnerAuthentication,localizedReason:reason)
        if !allowed { throw Failure("Authentication required.") }
    }
    func unlock() {
        Task {
            do { try await authorize("Unlock redisos"); locked = false; reason = "" }
            catch { reason = error.localizedDescription }
        }
    }
    func checkUpdate() async {
        guard !checking else { return }
        checking = true
        defer { checking = false }
        downloaded = nil
        update = "Checking…"
        do {
            let defaults = UserDefaults.standard
            guard let url = URL(string:defaults.string(forKey:"feed") ?? ""),url.scheme == "https",
                  let raw = Data(base64Encoded:defaults.string(forKey:"signer") ?? ""),raw.count == 32 else {
                throw Failure("Configure a trusted HTTPS feed and Ed25519 public key.")
            }
            let (data,resp) = try await URLSession.shared.data(from:url)
            guard resp.url?.scheme == "https" else { throw Failure("Insecure feed.") }
            let item = try JSONDecoder().decode(Release.self,from:data)
            try item.verify(key:raw)
            let current = Int(Bundle.main.object(forInfoDictionaryKey:"CFBundleVersion") as? String ?? "0") ?? 0
            guard item.build > current else { update = "Up to date"; return }
            let (location,response) = try await URLSession.shared.download(from:item.url)
            defer { try? FileManager.default.removeItem(at:location) }
            guard response.url?.scheme == "https", Data(SHA256.hash(data:try Data(contentsOf:location,options:.mappedIfSafe))) == item.digest else { throw Failure("Update checksum mismatch.") }
            let directory = try FileManager.default.url(for:.cachesDirectory,in:.userDomainMask,appropriateFor:nil,create:true)
                .appendingPathComponent("local.redora.mac/updates",isDirectory:true)
            try FileManager.default.createDirectory(at:directory,withIntermediateDirectories:true)
            let file = directory.appendingPathComponent("redisos-\(item.build).dmg")
            _ = try? FileManager.default.removeItem(at:file)
            try FileManager.default.moveItem(at:location,to:file)
            downloaded = file
            update = "Verified update · build \(item.build)"
            await Alerts.notify(update)
        } catch { update = error.localizedDescription }
    }
}

struct Release:Codable {
    let build:Int
    let url:URL
    let digest:Data
    let signature:Data
    func verify(key:Data) throws {
        let publicKey = try Curve25519.Signing.PublicKey(rawRepresentation:key)
        let message = bytes("\(build)\n\(url.absoluteString)\n\(digest.base64EncodedString())")
        guard url.scheme == "https", digest.count == 32, publicKey.isValidSignature(signature,for:message) else { throw Failure("Untrusted release.") }
    }
}

struct LockScreen:View {
    @ObservedObject var desktop = Desktop.shared
    var body:some View {
        VStack(spacing:18) {
            Image(systemName:"lock.shield.fill").font(.system(size:56)).foregroundStyle(.red.gradient)
            Text("redisos is locked").font(.title.bold())
            Text(desktop.reason).foregroundStyle(.secondary)
            Button("Unlock",systemImage:"touchid",action:desktop.unlock).buttonStyle(.borderedProminent)
        }.frame(maxWidth:.infinity,maxHeight:.infinity).background(.regularMaterial)
    }
}

struct Preferences:View {
    @AppStorage("theme") var theme = "System"
    @AppStorage("notifications") var notify = false
    @AppStorage("restore") var restore = false
    @AppStorage("lockAtLaunch") var launch = false
    @AppStorage("lockOnHide") var hide = false
    @AppStorage("prodAuth") var biometrics = false
    @AppStorage("feed") var feed = ""
    @AppStorage("signer") var signer = ""
    @AppStorage("autoUpdate") var auto = false
    @ObservedObject var desktop = Desktop.shared
    @LocalState var problem = ""
    var body:some View {
        TabView {
            Form {
                Section("Workspace") {
                    Picker("Appearance",selection:$theme) {
                        ForEach(["System","Dark","Light"],id:\.self) { Text($0) }
                    }
                    Toggle("Restore saved connections on launch",isOn:$restore)
                    Toggle("Notify on watched key changes, failover and updates",isOn:$notify)
                    if !problem.isEmpty { Text(problem).foregroundStyle(.secondary) }
                }
                Section("Touch ID or Mac password") {
                    Toggle("Unlock on launch",isOn:$launch)
                    Toggle("Lock when redisos is hidden",isOn:$hide)
                    Toggle("Authenticate before opening Production",isOn:$biometrics)
                    Button("Lock now") { desktop.locked = true }
                }
                Section("Recent connections") {
                    Button("Clear recent list") { desktop.recent = []; UserDefaults.standard.removeObject(forKey:"recent") }
                }
            }.formStyle(.grouped).tabItem { Label("General",systemImage:"gearshape") }
            SSHSettings().tabItem { Label("SSH Profiles",systemImage:"network") }
            Form {
                Section("Signed releases") {
                    TextField("HTTPS manifest URL",text:$feed)
                    TextField("Ed25519 public key · Base64",text:$signer)
                    Toggle("Check daily and download verified updates",isOn:$auto)
                    Text("Configure a feed you trust. Installation requires opening the verified disk image.").foregroundStyle(.secondary)
                    Button("Check now") { Task { await desktop.checkUpdate() } }.disabled(desktop.checking)
                    Text(desktop.update)
                    if let url = desktop.downloaded { Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([url]) } }
                }
            }.formStyle(.grouped).tabItem { Label("Updates",systemImage:"arrow.down.circle") }
        }.frame(width:730,height:580)
        .onChange(of:notify) { _,enabled in
            if enabled {
                Task {
                    do {
                        notify = try await UNUserNotificationCenter.current().requestAuthorization(options:[.alert,.sound])
                        problem = notify ? "" : "Allow redisos notifications in System Settings."
                    } catch { notify = false; problem = error.localizedDescription }
                }
            }
        }
    }
}

struct StatusMenu:View {
    @ObservedObject var desktop = Desktop.shared
    @Environment(\.openWindow) var openWindow
    var body:some View {
        Button("Show redisos") {
            NSApp.activate(ignoringOtherApps:true)
            if let window = NSApp.windows.first(where:{$0.canBecomeMain && $0.isVisible}) { window.makeKeyAndOrderFront(nil) }
            else { openWindow(id:"workspace") }
        }
        if desktop.locked { Button("Unlock",action:desktop.unlock) }
        else {
            Divider()
            Text("\(desktop.online.count) active connections")
            ForEach(desktop.online,id:\.self) { Label($0,systemImage:"checkmark.circle") }
            Divider()
            Button("Lock redisos") { desktop.locked = true }
            SettingsLink { Text("Settings…") }
        }
        Divider()
        Button("About redisos") {
            NSApp.activate(ignoringOtherApps: true)
            NSApp.orderFrontStandardAboutPanel(nil)
        }
        Button("Quit redisos") { NSApp.terminate(nil) }
    }
}

extension View {
    @ViewBuilder func appLock(_ desktop:Desktop) -> some View {
        if desktop.locked { LockScreen().frame(minWidth:480,minHeight:340) }
        else { self }
    }
}

extension Profiles {
    func protectedEndpoint(_ profile:Profile,password:String? = nil) async throws -> Server {
        if profile.environment == .prod && UserDefaults.standard.bool(forKey:"prodAuth") {
            try await Desktop.shared.authorize("Connect to " + profile.name)
        }
        try Task.checkCancellation()
        guard !Desktop.shared.locked else { throw CancellationError() }
        return try endpoint(profile,password:password)
    }
}
