import SwiftUI
import UniformTypeIdentifiers
import AppIntents
import CoreLocation
import NetworkExtension
import Network

struct SetFuPlayNetwork: AppIntent {
    static var title: LocalizedStringResource = "填写 FuPlay Wi-Fi 名称"
    static var openAppWhenRun: Bool = true
    @Parameter(title: "Wi-Fi 名称") var name: String
    @MainActor func perform() async throws -> some IntentResult {
        guard (1...32).contains(name.utf8.count) else { throw ConfigurationError("Wi-Fi 名称无效") }
        UserDefaults.standard.set(name, forKey: "network")
        return .result()
    }
}

@MainActor
private final class NetworkName: NSObject, ObservableObject, CLLocationManagerDelegate {
    private let manager = CLLocationManager()
    private let monitor = NWPathMonitor(requiredInterfaceType: .wifi)
    private var generation = 0
    private var active = false
    let supported = !(Bundle.main.object(forInfoDictionaryKey: "FuWiFiCapability") as? String ?? "").isEmpty
    @Published var permission = "未请求"
    @Published var current: String?
    @Published var automatic = true {
        didSet {
            UserDefaults.standard.set(automatic, forKey: "autoSSID")
            refresh()
        }
    }
    override init() {
        super.init()
        automatic = UserDefaults.standard.object(forKey:"autoSSID") as? Bool ?? true
        manager.delegate = self
        monitor.pathUpdateHandler = { [weak self] _ in
            DispatchQueue.main.async { self?.refresh() }
        }
        monitor.start(queue:.main)
    }
    deinit { monitor.cancel() }
    func activate(_ enabled: Bool) {
        active = enabled
        refresh()
    }
    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        Task { @MainActor [weak self] in self?.refresh() }
    }
    func refresh() {
        generation += 1
        let id = generation
        guard supported else { permission = "当前签名不支持"; return }
        switch manager.authorizationStatus {
        case .notDetermined:
            permission = "未请求"
            if active && automatic { manager.requestWhenInUseAuthorization() }
            return
        case .authorizedAlways, .authorizedWhenInUse:
            guard manager.accuracyAuthorization == .fullAccuracy else { permission = "需精确位置"; return }
            permission = "已允许"
        default: permission = "未允许"; return
        }
        guard active, automatic else { return }
        NEHotspotNetwork.fetchCurrent { [weak self] network in
            Task { @MainActor in
                guard let self, self.generation == id else { return }
                self.current = network?.ssid
            }
        }
    }
}

private struct SettingsPage: View {
    @ObservedObject var model: CastModel
    @ObservedObject var wifi: NetworkName
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @State private var choosingIdentity = false
    @State private var imported = AccessoryStore.hasImport
    @State private var identityError = ""
    @State private var confirmRemoval = false
    private var version: String {
        let info = Bundle.main.infoDictionary
        return "\(info?["CFBundleShortVersionString"] as? String ?? "–") (\(info?["CFBundleVersion"] as? String ?? "–"))"
    }
    var body: some View {
        NavigationStack {
            Form {
                Section {
                    NavigationLink {
                        Form {
                            Section {
                                Button { openURL(URL(string:UIApplication.openSettingsURLString)!) } label: {
                                    HStack {
                                        Label("本地网络", systemImage:"network")
                                        Spacer()
                                        Image(systemName:"arrow.up.right")
                                    }
                                }
                            } footer: { Text("允许本地网络访问，用于发现和连接车机。首次投屏时系统会请求权限。") }
                            Section {
                                LabeledContent("读取 Wi-Fi 名称", value:wifi.permission)
                                if wifi.supported {
                                    Toggle("自动填写", isOn:$wifi.automatic)
                                    Button("打开系统设置") { openURL(URL(string:UIApplication.openSettingsURLString)!) }
                                }
                            } footer: {
                                Text(wifi.supported ? "需要允许使用期间访问精确位置。FuPlay 不读取位置坐标。" : "可在快捷指令中先获取 Wi-Fi 网络名称，再将结果传给「填写 FuPlay Wi-Fi 名称」。")
                            }
                        }.navigationTitle("权限管理").navigationBarTitleDisplayMode(.inline)
                    } label: { Label("权限管理",systemImage:"hand.raised") }
                    NavigationLink {
                        ScrollView {
                            Text(model.lines.isEmpty ? "暂无记录" : model.lines.joined(separator:"\n"))
                                .font(.system(.footnote,design:.monospaced)).textSelection(.enabled)
                                .frame(maxWidth:.infinity,alignment:.leading).padding()
                        }
                        .navigationTitle("连接记录")
                        .toolbar { ShareLink(item:model.lines.joined(separator:"\n")).disabled(model.lines.isEmpty) }
                    } label: { Label("连接记录",systemImage:"list.bullet.rectangle") }
                }
                Section {
                    Button(imported ? "重新导入配件凭据" : "导入配件凭据") {
                        choosingIdentity = true
                    }
                    if imported {
                        Button("删除已导入的凭据", role: .destructive) { confirmRemoval = true }
                            .confirmationDialog("删除后需要重新导入才能投屏。", isPresented: $confirmRemoval) {
                                Button("删除", role: .destructive) {
                                    do {
                                        try AccessoryStore.remove()
                                        imported = false
                                        identityError = ""
                                    } catch { identityError = "删除失败，请稍后再试。" }
                                }
                            }
                    }
                } header: { Text("MFi 配件凭据") } footer: {
                    Text(identityError.isEmpty
                         ? (imported ? "凭据已存入本机钥匙串。请删除导入用的文件，切勿分享。"
                                     : "选择自己的 FuPlay-Identity.plist 文件。公开版不附带配件凭据。")
                         : identityError)
                }
                .disabled(model.running)
                .fileImporter(isPresented: $choosingIdentity, allowedContentTypes: [.propertyList]) { result in
                    do {
                        try AccessoryStore.save(from: result.get())
                        imported = true
                        identityError = ""
                    } catch {
                        identityError = "导入失败，请检查凭据文件和证书是否匹配。"
                    }
                }
                Section {
                    LabeledContent("版本号", value:version)
                }
            }
            .navigationTitle("设置").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement:.confirmationAction) { Button("完成") { dismiss() } } }
        }
    }
}


@main
struct FuPlayApp: App {
    var body: some Scene { WindowGroup { Home() } }
}

private struct Home: View {
    @StateObject private var model = CastModel()
    @AppStorage("network") private var ssid = ""
    @AppStorage("channel") private var channel = "36"
    @StateObject private var wifi = NetworkName()
    @State private var password = ""
    @State private var darkScreen = false
    @State private var showSettings = false
    @Environment(\.scenePhase) private var phase
    @FocusState private var editing: Bool

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    HStack {
                        Label(model.status, systemImage: model.streaming ? "airplayvideo" : "car")
                        Spacer()
                        if model.running && !model.streaming { ProgressView() }
                    }
                    Button(role: model.running ? .destructive : nil) {
                        editing = false
                        if model.running { model.stop() }
                        else { model.start(ssid, password, channel) }
                    } label: {
                        Text(model.running ? "停止" : "开始投屏").frame(maxWidth: .infinity)
                    }
                }
                if model.streaming {
                    Section {
                        Button("黑屏投屏") { darkScreen = true }
                    } footer: {
                        Text("保持前台，轻点屏幕恢复。锁屏后系统可能暂停投屏。")
                    }
                }
                Group {
                    Section("Wi-Fi") {
                        LabeledContent("名称") { TextField("当前网络", text: $ssid) }
                        LabeledContent("密码") { SecureField("开放网络可留空", text: $password) }
                        LabeledContent("信道") { TextField("36", text: $channel).keyboardType(.numberPad) }
                    }
                }
                .multilineTextAlignment(.trailing)
                .autocorrectionDisabled()
                .textInputAutocapitalization(.never)
                .focused($editing)
                .disabled(model.running)
            }
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle("FuPlay")
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button { editing = false; showSettings = true } label: { Image(systemName: "gearshape").accessibilityLabel("设置") }
                }
                ToolbarItemGroup(placement: .keyboard) { Spacer(); Button("完成") { editing = false } }
            }
            .sheet(isPresented: $showSettings) { SettingsPage(model:model,wifi:wifi) }
            .onAppear {
                UserDefaults.standard.removeObject(forKey:"host")
                wifi.activate(phase == .active)
            }
            .onChange(of: phase) {
                model.phaseChanged($0)
                wifi.activate($0 == .active && !model.running)
            }
            .onChange(of: model.running) { wifi.activate(!$0 && phase == .active) }
            .onChange(of: wifi.current) { name in
                if let name, !name.isEmpty, !editing, !model.running, wifi.automatic { ssid = name }
            }
            .onChange(of: ssid) { _ in password = "" }
            .onChange(of: model.streaming) { if !$0 { darkScreen = false } }
            .fullScreenCover(isPresented: $darkScreen) {
                Color.black.ignoresSafeArea()
                    .contentShape(Rectangle())
                    .onTapGesture { darkScreen = false }
                    .accessibilityLabel("轻点恢复投屏控制")
                    .accessibilityAddTraits(.isButton)
                    .statusBarHidden(true)
                    .persistentSystemOverlays(.hidden)
                    .interactiveDismissDisabled()
            }
        }
    }
}

@MainActor
private final class CastModel: ObservableObject {
    @Published var running = false
    @Published var streaming = false
    @Published var status = "未连接"
    @Published var lines = [String]()
    private var link: EasyLink?
    private var receiver: NativeReceiver?
    private let probe = SameDeviceProbe()

    private var backgroundTask: UIBackgroundTaskIdentifier = .invalid
    private var wasBackgrounded = false

    func phaseChanged(_ phase: ScenePhase) {
        guard running else { return }
        if phase == .background && !wasBackgrounded {
            wasBackgrounded = true
            log("已进入后台，保留投屏连接")
            backgroundTask = UIApplication.shared.beginBackgroundTask(withName: "FuPlay.Stream") { [weak self] in
                self?.log("后台时间到期，系统可能暂停连接")
                self?.endBackgroundTime()
            }
            if backgroundTask == .invalid { log("系统未分配后台时间") }
        } else if phase == .active && wasBackgrounded {
            wasBackgrounded = false
            endBackgroundTime()
            log("已回到前台")
        }
    }
    private func endBackgroundTime() {
        guard backgroundTask != .invalid else { return }
        let task = backgroundTask
        backgroundTask = .invalid
        UIApplication.shared.endBackgroundTask(task)
    }

    func log(_ line: String) {
        if lines.count >= 400 { lines.removeFirst() }
        lines.append(Date().formatted(date: .omitted, time: .standard) + "  " + line)
    }
    func stop(_ message: String = "未连接") {
        endBackgroundTime()
        wasBackgrounded = false
        link?.stop()
        link = nil
        probe.stop()
        receiver?.stop()
        receiver = nil
        streaming = false
        running = false
        UIApplication.shared.isIdleTimerDisabled = false
        status = message
        log(message)
    }
    func start(_ ssid: String, _ password: String, _ channel: String) {
        log("FuPlay " + (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "") + " · H.264 直传")
        let session = EasyLink()
        link = session
        running = true
        UIApplication.shared.isIdleTimerDisabled = true
        session.didStream = { [weak self] in self?.streaming = true }
        session.log = { [weak self] in self?.log($0) }
        session.status = { [weak self] in self?.status = $0; self?.log($0) }
        session.fail = { [weak self] in self?.stop($0) }
        do {
            guard let ch = UInt8(channel), ch > 0 else { stop("请检查 Wi-Fi 信道"); return }
            guard (1...32).contains(ssid.utf8.count) else { stop("请填写 Wi-Fi 名称"); return }
            guard password.isEmpty || (8...63).contains(password.utf8.count) else { stop("请检查 Wi-Fi 密码"); return }
            guard let identity = try AccessoryStore.load() else {
                stop("请先在设置中导入配件凭据")
                return
            }
            log("MFi 签名自检通过")
            session.configured = { [weak self] w,h,ip in
                let config = ReceiverConfiguration(name:"FuPlay",address:ip,ssid:ssid,password:password,
                    width:w,height:h,wifiChannel:ch,audioEnabled:false,rightHandDrive:false,
                    deviceID:ReceiverConfiguration.persistentDeviceID())
                self?.connect(config,identity)
            }
            try session.start()
        } catch { log(error.localizedDescription); stop("启动失败，请查看记录") }
    }
    private func connect(_ config: ReceiverConfiguration, _ identity: AccessoryIdentity) {
        do { try config.validate() } catch { log(error.localizedDescription); stop("请检查 Wi-Fi 设置"); return }
        status = "正在启动 CarPlay"
        let source = NativeReceiver()
        receiver = source
        probe.onLog = { [weak self] in self?.log($0) }
        probe.onFinished = { [weak self] _ in self?.stop("CarPlay 启动失败") }
        source.onLog = probe.onLog
        source.onFailure = { [weak self] in self?.stop("CarPlay 连接失败") }
        source.onControlConnected = { [weak self] in self?.probe.didConnectControl() }
        source.onListening = { [weak self] port in
            var live = config
            live.port = port
            self?.probe.start(configuration: live, identity: identity)
        }
        source.onVideo = { [weak link] data in link?.ingest(data) }
        link?.touch.report = { [weak source] x,y,down in source?.touch(x:x,y:y,down:down) }
        source.start(configuration:config,identity:identity)
    }
}
