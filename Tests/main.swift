import Foundation
let folder = URL(fileURLWithPath:CommandLine.arguments[1]).appendingPathComponent("Identity")
func read(_ name: String) throws -> Data { try Data(contentsOf:folder.appendingPathComponent(name)) }
let identity = try AccessoryIdentity(certificateChain:read("certificate.p7b"),leafCertificate:read("leaf.cer"),privateKeyX963:read("private.x963"))
print("MFi signature OK")
// Independent checks for provisional layouts and session boundaries.
func checkTouch() {
    let bridge = TouchBridge()
    var events = [(UInt16,UInt16,Bool)]()
    bridge.report = { events.append(($0,$1,$2)) }
    func packet(_ bytes: [UInt8]) -> Data { Data(bytes + Array(repeating:0,count:18-bytes.count)) }
    bridge.configure(width:2560,height:1440,videoWidth:1920,videoHeight:1072)
    bridge.receive(packet([0,1,0xff,9,0,0,0x9f,5,0,0]))
    precondition(events.count == 1 && events[0] == (1919,1071,true))
    bridge.receive(packet([3,1]))
    precondition(events.count == 2 && events[1] == (1919,1071,false))
    bridge.receive(packet([2,1,1,0,2,0]))
    bridge.receive(Data([0,1]))
    precondition(events.count == 2)
    bridge.configure(width:1908,height:672,videoWidth:1904,videoHeight:672)
    bridge.receive(packet([1,0,0,0,0,63,0,0,0,63]))
    precondition(events.count == 3 && events[2] == (952,336,true))
    bridge.stop()
    precondition(events.count == 4 && !events[3].2)
    bridge.receive(packet([1,0,0,0,0,0]))
    precondition(events.count == 4)
    print("touch scaling, cancel and reconnect OK")
}
checkTouch()
let link = EasyLink()
link.log = { print($0) }
link.fail = { print($0); exit(1) }
link.configured = { w,h,_ in
    precondition(w == 1904 && h == 672)
    var index = 0
    let events: [(UInt16,UInt16,Bool)] = [(499,200,true),(699,300,true),(699,300,false),(0,0,true),(1903,671,true),(1903,671,false)]
    link.touch.report = { x,y,down in
        precondition(events[index] == (x,y,down))
        index += 1
        if index == events.count { exit(0) }
    }
    // Synthetic NAL headers for transport checks only.
    for header: UInt8 in [0x67, 0x68, 0x65] {
        link.ingest(Data([0,0,0,1,header,0x80]))
    }
}
link.testEndpoint = .hostPort(host:"127.0.0.1",port:10930)
try link.start()
dispatchMain()
