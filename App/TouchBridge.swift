import Foundation

/// Single-pointer bridge. The field layouts are provisional until checked
/// against a raw 0x20 trace. Never infer screen extents from user gestures.
final class TouchBridge {
    var report: (UInt16, UInt16, Bool) -> Void = { _,_,_ in }
    var log: (String) -> Void = { _ in }
    private var source = (0, 0)
    private var target = (0, 0)
    private var last: (UInt16, UInt16)?
    private var timeout: DispatchWorkItem?
    private var actionIndex: Int?
    private var samples = 0
    private var warned = false

    func configure(width: Int, height: Int, videoWidth: Int, videoHeight: Int) {
        stop()
        source = (width, height)
        target = (videoWidth, videoHeight)
        samples = 0
        warned = false
        log("触控映射 \(width)×\(height) → \(videoWidth)×\(videoHeight)")
    }

    func stop() {
        release()
        actionIndex = nil
        source = (0, 0)
    }

    private func release() {
        timeout?.cancel()
        timeout = nil
        if let (x,y) = last { report(x,y,false) }
        last = nil
    }

    private func reject() {
        release()
        if !warned {
            log("触控报文未识别，已忽略")
            warned = true
        }
    }

    private func point(_ b: [UInt8]) -> (UInt16, UInt16)? {
        func word(_ i: Int) -> Int { Int(b[i]) | (Int(b[i+1]) << 8) }
        func float(_ i: Int) -> Double {
            Double(Float(bitPattern: UInt32(word(i)) | UInt32(word(i+2)) << 16))
        }
        var x = Double(word(2)), y = Double(word(4))
        // Two short coordinates, two integer coordinates, or two floats.
        if word(4) == 0 && word(8) == 0 && word(6) != 0 {
            y = Double(word(6))
        } else if word(4) >= 0x3800 || word(8) >= 0x3800 {
            x = float(2)
            y = float(6)
            guard x.isFinite, y.isFinite, (x == 0 || x >= 0.0001),
                  (y == 0 || y >= 0.0001) else { return nil }
            if x <= 1 && y <= 1 {
                x *= Double(source.0 - 1)
                y *= Double(source.1 - 1)
            }
        }
        func map(_ n: Double, from: Int, to: Int) -> UInt16? {
            guard from > 1, to > 1, n >= 0, n <= Double(from) else { return nil }
            let ratio = min(n / Double(from - 1), 1)
            return UInt16(clamping: Int((ratio * Double(to - 1)).rounded()))
        }
        guard let px = map(x, from:source.0, to:target.0),
              let py = map(y, from:source.1, to:target.1) else { return nil }
        return (px,py)
    }

    func receive(_ data: Data) {
        guard source.0 > 1 else { return }
        if samples < 6 {
            log("触控 0x20 (\(data.count) B) " + data.prefix(18).map { String(format:"%02X",$0) }.joined())
            samples += 1
        }
        guard data.count == 18 else { reject(); return }
        let b = Array(data)
        // A single-pointer down can be [count, action] or [action, count].
        // Keep that order for the entire session, including [1,1] on release.
        let index: Int
        if let known = actionIndex { index = known }
        else if b[0] == 1 && b[1] == 0 { index = 1 }
        else if b[0] == 0 && b[1] == 1 { index = 0 }
        else { reject(); return }
        let action = b[index]
        if action == 1 || action == 3 { release(); return }
        guard b[1-index] == 1, action == 0 || (action == 2 && last != nil),
              let (x,y) = point(b) else { reject(); return }
        if actionIndex == nil {
            actionIndex = index
            log("车机触控首次按下 → \(x),\(y)")
        }
        if action == 0 { release() }
        last = (x,y)
        report(x,y,true)
        timeout?.cancel()
        let item = DispatchWorkItem { [weak self] in self?.release() }
        timeout = item
        DispatchQueue.main.asyncAfter(deadline:.now()+3,execute:item)
    }
}
