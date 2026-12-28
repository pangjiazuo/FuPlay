import Foundation
import Network

private func le(_ n: Int, _ bytes: Int = 4) -> Data {
    withUnsafeBytes(of: n.littleEndian) { Data($0.prefix(bytes)) }
}
private extension Data {
    func number(_ offset: Int, _ count: Int = 4) -> Int {
        (0..<count).reduce(0) { $0 | Int(self[startIndex + offset + $1]) << ($1 * 8) }
    }
    var fields: [String: Any] { (try? JSONSerialization.jsonObject(with: self) as? [String: Any]) ?? [:] }
}
private func json(_ value: [String: Any]) -> Data {
    (try? JSONSerialization.data(withJSONObject: value)) ?? Data()
}
private func pxc(_ id: Int, _ body: Data) -> Data {
    let size = 16 + body.count
    return le(id) + le(size) + le(id ^ size) + le(0) + body
}
private func address(_ endpoint: NWEndpoint?) -> String? {
    guard case let .hostPort(host, _) = endpoint else { return nil }
    return String(describing: host).components(separatedBy: "%").first
}

// The network callbacks and video handoff share the main queue. One write at a time.
final class EasyLink {
    var status: (String) -> Void = { _ in }
    var log: (String) -> Void = { _ in }
    var fail: (String) -> Void = { _ in }
    let touch = TouchBridge()
    private var videoSize: (Int,Int)?
    var didStream: () -> Void = {}
    private var pendingFrame: DispatchWorkItem?
    var configured: (Int, Int, String) -> Void = { _,_,_ in }
    private var listeners = [NWListener]()
    private var ready = Set<Int>()
    private var browser: NWBrowser?
    private var sockets = [NWConnection]()
    private var peer: String?
    private var localIP = ""
    private var video: NWConnection?
    private var frames = [Data]()
    private var sps = Data(), pps = Data()
    private var needsIDR = true
    private var started = false, negotiated = false, movie = false
    private var inputCount = 0, requests = 0, lastCount = 0
    private var statsStart: TimeInterval?
    private var rate = 0, credit = 0, count = 0
    private var first = true, busy = false, reading = false
    private var package: String { Bundle.main.bundleIdentifier ?? "local.skypang.FuPlay" }

    func start() throws {
        status("正在查找车机")
        for port in 10920...10922 {
            let params = NWParameters.tcp
            (params.defaultProtocolStack.transportProtocol as? NWProtocolTCP.Options)?.noDelay = true
            params.allowLocalEndpointReuse = true
            let l = try NWListener(using: params, on: NWEndpoint.Port(rawValue: UInt16(port))!)
            listeners.append(l)
            l.stateUpdateHandler = { [weak self] state in
                guard let self else { return }
                switch state {
                case .ready:
                    self.ready.insert(port)
                    if self.ready.count == 3 && self.sockets.isEmpty && self.browser == nil {
                        self.discover()
                    }
                case .failed(let e): self.fail("监听失败 \(port) · \(e.localizedDescription)")
                default: break
                }
            }
            l.newConnectionHandler = { [weak self] c in
                guard let self, let peer = self.peer, address(c.endpoint) == peer,
                      self.sockets.count < 10 else { c.cancel(); return }
                self.open(c, port)
            }
            l.start(queue: .main)
        }
    }
    func stop() {
        touch.stop()
        pendingFrame?.cancel()
        browser?.cancel()
        listeners.forEach { $0.cancel() }
        sockets.forEach { $0.cancel() }
        sockets.removeAll()
        video = nil
    }
    #if FUPLAY_TEST
    var testEndpoint: NWEndpoint?
    #endif
    private func discover() {
        #if FUPLAY_TEST
        if let endpoint = testEndpoint {
            open(NWConnection(to:endpoint,using:.tcp),0)
            return
        }
        #endif
        let b = NWBrowser(for: .bonjour(type: "_EasyConn._tcp", domain: "local."), using: .tcp)
        browser = b
        b.stateUpdateHandler = { [weak self] state in
            switch state {
            case .failed(let error): self?.fail(error.localizedDescription)
            case .waiting(let error): self?.log(error.localizedDescription)
            default: break
            }
        }
        b.browseResultsChangedHandler = { [weak self] results, _ in
            guard let self, self.peer == nil, self.sockets.isEmpty, let target = results.first else { return }
            let params = NWParameters.tcp
            (params.defaultProtocolStack.internetProtocol as? NWProtocolIP.Options)?.version = .v4
            self.open(NWConnection(to: target.endpoint, using: params), 0)
        }
        b.start(queue: .main)
        DispatchQueue.main.asyncAfter(deadline: .now() + 20) { [weak self] in
            guard let self, self.peer == nil, self.sockets.isEmpty else { return }
            self.fail("未找到车机，请检查本地网络权限和亿连连接")
        }
    }
    private func open(_ c: NWConnection, _ port: Int) {
        sockets.append(c)
        c.stateUpdateHandler = { [weak self, weak c] state in
            guard let self, let c, self.sockets.contains(where: { $0 === c }) else { return }
            switch state {
            case .ready:
                self.log("TCP \(port == 0 ? "发现" : String(port)) 已连接")
                if port == 0 {
                    guard let ip = address(c.currentPath?.remoteEndpoint) ?? address(c.endpoint),
                          let local = address(c.currentPath?.localEndpoint) else { self.fail("无法解析车机地址"); return }
                    self.browser?.cancel()
                    self.peer = ip
                    self.localIP = local
                    self.status("正在连接车机")
                    self.write(c, pxc(0x70000010, json(["phoneType":"Android","packageName":self.package])))
                }
                if port == 10920 {
                    self.pendingFrame?.cancel()
                    self.pendingFrame = nil
                    self.video?.cancel()
                    self.video = c
                    self.first = true
                    self.credit = 0
                    self.reading = false
                    self.busy = false
                    self.count = 0
                    self.inputCount = 0
                    self.requests = 0
                    self.lastCount = 0
                    self.statsStart = nil
                    self.pump()
                } else { self.read(c, port) }
            case .failed(let e): self.end(c, port, e.localizedDescription)
            case .waiting(let e): self.log(e.localizedDescription)
            default: break
            }
        }
        c.start(queue: .main)
        if port == 0 {
            DispatchQueue.main.asyncAfter(deadline: .now() + 12) { [weak self] in
                guard let self, self.sockets.count <= 1, !self.negotiated,
                      self.sockets.allSatisfy({ $0 === c }) else { return }
                self.fail("车机未回连，请检查网络")
            }
        }
    }
    private func end(_ c: NWConnection, _ port: Int, _ reason: String) {
        guard sockets.contains(where: { $0 === c }) else { return }
        sockets.removeAll { $0 === c }
        c.cancel()
        log("TCP \(port) · \(reason)")
        if port == 10921 || (port == 10922 && sockets.isEmpty) || video === c || (port == 0 && peer == nil) { fail("连接已断开") }
    }
    private func write(_ c: NWConnection, _ bytes: Data) {
        c.send(content: bytes, completion: .contentProcessed { [weak self] error in
            if let error { self?.fail(error.localizedDescription) }
        })
    }
    private func read(_ c: NWConnection, _ port: Int) {
        let session = port == 10922 || port == 0
        let size = session ? 16 : 8
        c.receive(minimumIncompleteLength: size, maximumLength: size) { [weak self] h,_,_,error in
            guard let self else { return }
            guard let h, h.count == size else { self.end(c, port, error?.localizedDescription ?? "关闭"); return }
            let cmd = h.number(0, session ? 4 : 2)
            let n = session ? h.number(4) - 16 : h.number(2,2)
            guard session ? (0...262128).contains(n) && h.number(8) == (cmd ^ (n+16)) : n <= 16384
            else { self.end(c, port, "包头无效"); return }
            if n == 0 { self.handle(c, port, cmd, Data()); return }
            c.receive(minimumIncompleteLength: n, maximumLength: n) { [weak self] body,_,_,_ in
                guard let body, body.count == n else { self?.end(c, port, "数据不完整"); return }
                self?.handle(c, port, cmd, body)
            }
        }
    }
    private func handle(_ c: NWConnection, _ port: Int, _ cmd: Int, _ body: Data) {
        if cmd != 0x20 && cmd != 0x40 && cmd != 0x72 { log(String(format:"%d ← 0x%X (%d B)",port,cmd,body.count)) }
        if port == 0 {
            let value = body.fields["status"]
            guard cmd == 0x70000011, value as? Bool == true || value as? String == "true" else { fail("车机拒绝连接"); return }
            if sockets.count == 1 { status("等待车机回连") }
            end(c, port, "已应答")
            return
        }
        if port == 10920 {
            guard video === c else { return }
            guard cmd == 0x72 else { fail("视频请求无效"); return }
            reading = false
            requests += 1
            credit = movie ? (first ? 1 : 0) + (body.count >= 2 && body[1] < 128 ? Int(body[1]) : 0) : 1
            first = false
            pump()
            return
        }
        if port == 10922 {
            var reply = cmd + 1, payload = Data()
            switch cmd {
            case 0x10000,0x20000: payload = body
            case 0x10010:
                let license = String(describing: body.fields["appCheckLicense"] ?? 0)
                guard ["0","false"].contains(license) else { fail("车机要求许可验证"); return }
                payload = json(["pxcVersion":"1.0.2","phoneBrand":"Apple","phoneModel":"iPhone",
                                "phoneOsVersion":"31","phoneOs":"Android","package":package,
                                "versionCode":"7","supportH264IFrame":true])
            case 0x10690: break
            case 0x10430: payload = json(["status":false])
            case 0x10450:
                let now = Int(Date().timeIntervalSince1970 * 1000)
                payload = json(["time":now,"currentTime":now+TimeZone.current.secondsFromGMT()*1000,
                                "currentTimeZone":TimeZone.current.identifier])
            default: reply = cmd > 0 && cmd < 0x80000000 && cmd % 2 == 0 ? 0x80000010 : 0
            }
            if reply != 0 { write(c, pxc(reply,payload)) }
        } else {
            func respond(_ id: Int, _ data: Data = Data()) {
                write(c, le(id,2) + le(data.count,2) + le(0) + data)
            }
            switch cmd {
            case 0x10:
                guard body.count <= 32 else { fail("车机要求配对认证"); return }
                guard body.count >= 24, body.count < 32 || body[27] == 0,
                      body.number(8) == 2 || body.number(12) & 2 != 0 else { fail("车机配置不支持 H.264"); return }
                let x = body.number(0,2), y = body.number(2,2)
                let scale = min(1,1920.0 / Double(max(1,x,y)))
                let w = Int(Double(x)*scale) & ~15, h = Int(Double(y)*scale) & ~15
                guard w >= 16, h >= 16 else { fail("车机画面尺寸无效"); return }
                if let size = videoSize, size != (w,h) {
                    fail("车机分辨率已改变，请重新连接")
                    return
                }
                videoSize = (w,h)
                touch.log = log
                touch.configure(width:x,height:y,videoWidth:w,videoHeight:h)
                rate = min(body.number(4),60)
                var answer = le(2) + le(w,2) + le(h,2)
                if body.count == 32 && body[29] != 0 { answer.append(body[29]) }
                respond(0x11,answer)
                log("\(w) × \(h) · H.264 · \(rate) fps")
                if !negotiated {
                    negotiated = true
                    configured(w,h,localIP)
                }
            case 0x30: respond(0x31,le(5002)+le(1))
            case 0x40: respond(0x41)
            case 0x60:
                movie = ((body.fields["supportFunction"] as? Int ?? 0) & 1) != 0
                respond(0x61,json(["supportFunction":movie ? 1 : 0]))
            case 0x70:
                guard negotiated else { respond(0x7f05); break }
                started = true
                respond(0x71)
                pump()
            case 0x20: touch.receive(body)
            default: respond(0x7f02)
            }
        }
        read(c,port)
    }

    func ingest(_ data: Data) {
        // Inspect NAL headers only. Keep the original compressed picture bytes intact.
        var key = false, picture = false, hasSPS = false, hasPPS = false
        let marker = Data([0,0,1])
        var start = data.range(of:marker)
        while let code = start, code.upperBound < data.endIndex {
            let i = code.upperBound
            let type = data[i] & 31
            if type == 1 || type == 5 { picture = true; key = type == 5; break }
            start = data.range(of:marker,in:(i+1)..<data.endIndex)
            if type == 7 || type == 8 {
                var end = start?.lowerBound ?? data.endIndex
                if start != nil && end > i && data[end-1] == 0 { end -= 1 }
                let parameter = Data([0,0,0,1]) + data[i..<end]
                if type == 7 { sps = parameter; hasSPS = true }
                else { pps = parameter; hasPPS = true }
            }
        }
        guard picture else { return }
        inputCount += 1
        let now = ProcessInfo.processInfo.systemUptime
        if let start = statsStart, now-start >= 5 {
            let elapsed = now-start
            log(String(format:"CarPlay %.1f fps · 亿连写出 %.1f fps · 取帧 %d 次 · 排队 %d 帧",
                       Double(inputCount)/elapsed,Double(count-lastCount)/elapsed,requests,frames.count))
            statsStart = now
            inputCount = 0
            lastCount = count
            requests = 0
        } else if statsStart == nil { statsStart = now }
        if frames.count >= 45 || frames.reduce(0, { $0 + $1.count }) > 12000000 {
            frames.removeAll()
            needsIDR = true
            log("等待下一关键帧")
        }
        if key && !sps.isEmpty && !pps.isEmpty {
            needsIDR = false
            frames.append(hasSPS && hasPPS ? data : sps + pps + data)
        } else if !needsIDR { frames.append(data) }
        if pendingFrame != nil && !frames.isEmpty { pump() }
    }

    private func pump(timeout: Bool = false) {
        guard let c = video, started, !busy, !reading else { return }
        if (rate == 0 || movie) && credit == 0 {
            reading = true
            read(c,10920)
            return
        }
        // Hold one request until video arrives. Return an empty frame on idle.
        if frames.isEmpty && !timeout {
            guard pendingFrame == nil else { return }
            let item = DispatchWorkItem { [weak self] in self?.pump(timeout:true) }
            pendingFrame = item
            DispatchQueue.main.asyncAfter(deadline:.now()+0.04,execute:item)
            return
        }
        pendingFrame?.cancel()
        pendingFrame = nil
        if credit > 0 { credit -= 1 }
        let frame = frames.isEmpty ? Data() : frames.removeFirst()
        var payload = frame
        if movie && !frame.isEmpty { payload += le(Int(DispatchTime.now().uptimeNanoseconds/1000000),8) }
        busy = true
        c.send(content: le(payload.count) + payload, completion: .contentProcessed { [weak self] error in
            guard let self, self.video === c else { return }
            if let error { self.fail(error.localizedDescription); return }
            if !frame.isEmpty {
                self.count += 1
                if self.count == 1 { self.didStream(); self.status("投屏中"); self.log("已写出首帧 \(frame.count) B") }
                if self.count % 150 == 0 { self.log("已写出 \(self.count) 帧") }
            }
            let fps = self.rate
            let delay = fps == 0 || self.movie ? 0 : 1.0 / Double(fps)
            DispatchQueue.main.asyncAfter(deadline: .now()+delay) { [weak self] in
                guard let self, self.video === c else { return }
                self.busy = false
                self.pump()
            }
        })
    }
}
