import Foundation
import Darwin

// This benchmark never enumerates user devices or accepts a path. Each
// controller is explicitly attached to DemoPort, a RAM peer, or the slave
// of a private PTY created by this same process.
private func millis()->Double { Double(DispatchTime.now().uptimeNanoseconds)/1_000_000 }
private func fmt(_ v:Double)->String {String(format:"%.3f",locale:Locale(identifier:"en_US_POSIX"),v)}
private func log(_ s:String){print(s);fflush(stdout)}
private func ensure(_ ok:Bool,_ reason:@autoclosure ()->String){
    if !ok{log("FAIL "+reason());exit(1)}
}
private func pump(until deadline:Double) {
    let seconds=min(0.001,max(0,deadline-millis())/1000)
    if seconds>0 {_=RunLoop.main.run(mode:.default,before:Date().addingTimeInterval(seconds))}
}
private func delay(_ ms:Double) {
    let end=millis()+ms
    while millis()<end {pump(until:end)}
}
private final class PrivatePreferences:UserDefaults {
    override func data(forKey defaultName:String)->Data? {nil}
    override func set(_ value:Any?,forKey defaultName:String) {ensure(false,"preferences must never be written")}
}

private enum Mode:String,CaseIterable {case demo,memory,loaded,pty}
private struct Timing {
    let ack:Double,status:Double,short:Double,long:Double
    static let normal=Self(ack:3,status:4,short:35,long:170)
    static let loaded=Self(ack:18,status:17,short:105,long:260)
    func duration(_ n:Double)->Double {n<0.5 ? short:long}
}
private final class Cycle {
    let tap:Double,send:Double,step:Double,feed:Double
    var sent=0.0,ack=0.0,busyUntil=0.0,firstIdle=0.0,ready=0.0
    var jogReports=0,idleReports=0,probes=0
    init(tap:Double,send:Double,step:Double,feed:Double) {
        self.tap=tap;self.send=send;self.step=step;self.feed=feed
    }
}
private func parseJog(_ command:String)->(step:Double,feed:Double) {
    let parts=command.split(separator:" ")
    guard parts.count==4,parts[0]=="$J=G91",parts[1]=="G21",parts[2].first=="X",parts[3].first=="F",
          let step=Double(parts[2].dropFirst()),let feed=Double(parts[3].dropFirst()),[0.1,1.0].contains(step),
          feed.isFinite,feed>0 else {log("FAIL unexpected jog syntax");exit(1)}
    return (step,feed)
}

// Queries are sampled when the peer receives '?'. Responses arrive after a
// fixed delay. 'ok' always arrives *before* the physical movement is complete.
// The two distances have fixed busy durations across versions, intentionally
// independent of commanded feed so software and transport changes are isolated.
private final class Firmware:PlotPort {
    let virtual=false
    let timing:Timing
    var onLine:((String)->Void)?
    var onFailure:((String)->Void)?
    var begin:((Double)->Void)?
    private var x = -150.0, from = -150.0, startAt=0.0, endAt=0.0
    private var live=false
    init(_ timing:Timing){self.timing=timing}
    func start()throws {live=true}
    func close(){live=false}
    private func emit(_ line:String,after ms:Double) {
        DispatchQueue.main.asyncAfter(deadline:.now()+ms/1000){[weak self] in
            if let self,self.live {self.onLine?(line)}
        }
    }
    func send(_ bytes:String)throws {
        let command=bytes.trimmingCharacters(in:.whitespacesAndNewlines),t=millis()
        switch command {
        case "?":
            let moving=t<endAt
            let reported=moving ? from+(x-from)*(t-startAt)/(endAt-startAt):x
            emit("<\(moving ? "Jog":"Idle")|MPos:\(fixed(reported)),-100,-1|FS:\(moving ? 400:0),0|Ov:100,100,100>",after:timing.status)
        case "$I":
            for line in ["[VER:1.1h.20190825:bench]","[OPT:V,15,128]","ok"] {emit(line,after:timing.ack)}
        case "$$":
            for line in ["$13=0","$20=1","$22=1","$23=0","$30=1000","$31=0","$32=0","$130=600","$131=600","$132=20","ok"] {
                emit(line,after:timing.ack)
            }
        default:
            ensure(command.hasPrefix("$J="),"firmware rejected non-jog \(command)")
            let step=parseJog(command).step
            ensure(t>=endAt,"the peer received a second jog before the first finished")
            from=x;x+=step;startAt=t;endAt=t+timing.duration(step);begin?(endAt)
            emit("ok",after:timing.ack)
        }
    }
}

// Exercise the unmodified Darwin SerialPort. No environment variable, command
// argument, persisted device preference or discovered device can supply a path.
private final class PrivatePTY:PlotPort {
    let virtual=false
    var onLine:((String)->Void)?,onFailure:((String)->Void)?
    private var master:Int32 = -1,slave:Int32 = -1
    private let peer:Firmware
    private var port:SerialPort?
    private var source:DispatchSourceRead?
    private var data=[UInt8]()
    init(peer:Firmware){self.peer=peer}
    func start()throws {
        guard openpty(&master,&slave,nil,nil,nil)==0,let ptr=ttyname(slave) else{throw LuobiError("openpty failed")}
        let path=String(cString:ptr)
        guard path.range(of:#"^/dev/ttys[0-9]+$"#,options:.regularExpression) != nil else{throw LuobiError("expected a disposable Darwin PTY")}
        let serial=SerialPort(path,baud:115200);port=serial
        serial.onLine={[weak self] line in self?.onLine?(line)}
        serial.onFailure={[weak self] line in self?.onFailure?(line)}
        try serial.start()
        try peer.start()
        peer.onLine={[weak self] line in
            guard let self,self.master>=0 else{return}
            let bytes=Array((line+"\r\n").utf8)
            let n=bytes.withUnsafeBytes{Darwin.write(self.master,$0.baseAddress,$0.count)}
            ensure(n==bytes.count,"PTY response write")
        }
        let input=DispatchSource.makeReadSource(fileDescriptor:master,queue:.main)
        input.setEventHandler {[weak self] in self?.consume()}
        source=input;input.resume()
    }
    private func consume() {
        guard master>=0 else{return}
        var chunk=Array(repeating:UInt8(0),count:4096)
        let count=Darwin.read(master,&chunk,chunk.count)
        ensure(count>0,"PTY read")
        for byte in chunk.prefix(count) {
            if byte==63 {try! peer.send("?")}
            else if byte==10 || byte==13 {
                if !data.isEmpty {let command=String(decoding:data,as:UTF8.self);data=[];try! peer.send(command)}
            } else {data.append(byte)}
        }
    }
    func send(_ bytes:String)throws {
        guard let port else {throw LuobiError("no PTY")}
        try port.send(bytes)
    }
    func close(){
        source?.cancel();source=nil
        port?.close();port=nil;peer.close()
        if master>=0{Darwin.close(master);master = -1}
        if slave>=0{Darwin.close(slave);slave = -1}
    }
    deinit {close()}
}


// Timestamp both the entry to PlotPort.send and the successful return.
// The end of a jog is the first point at which the actual UI guard
// (c.armed && c.idle) permits the next tap, not the reception of 'ok'.
private final class Meter:PlotPort {
    let mode:Mode
    let inner:PlotPort
    weak var controller:Controller?
    var onLine:((String)->Void)?,onFailure:((String)->Void)?
    var virtual:Bool {inner.virtual}
    var tap:Double?
    var cycles=[Cycle]()
    var deferred=0
    private var load:DispatchSourceTimer?
    init(_ mode:Mode) {
        self.mode=mode
        let peer=Firmware(mode == .loaded ? .loaded:.normal)
        switch mode {
        case .demo:inner=DemoPort()
        case .memory,.loaded:inner=peer
        case .pty:inner=PrivatePTY(peer:peer)
        }
        peer.begin={[weak self] end in self?.cycles.last?.busyUntil=end}
    }
    func start()throws {
        inner.onFailure={[weak self] msg in self?.onFailure?(msg)}
        inner.onLine={[weak self] line in self?.receive(line)}
        try inner.start()
    }
    func beginLoad(){
        guard mode == .loaded else{return}
        // Deliberately stall only our isolated main queue, not the user UI.
        let blocker=DispatchSource.makeTimerSource(queue:.main)
        blocker.schedule(deadline:.now()+0.024,repeating:.milliseconds(60),leeway:.milliseconds(1))
        blocker.setEventHandler{usleep(12_000)}
        load=blocker;blocker.resume()
    }
    func close(){load?.cancel();load=nil;inner.close()}
    func send(_ bytes:String)throws {
        let t=millis()
        if bytes.hasPrefix("$J=") {
            if tap==nil {deferred+=1}
            let sent=parseJog(bytes.trimmingCharacters(in:.whitespacesAndNewlines))
            let row=Cycle(tap:tap ?? t,send:t,step:sent.step,feed:sent.feed)
            if let prev=cycles.last {ensure(prev.ready>0,"a later jog was sent before prior confirmed ready")}
            cycles.append(row)
            try inner.send(bytes);row.sent=millis()
        } else {
            if bytes=="?",let row=cycles.last,row.ready==0 {row.probes+=1}
            try inner.send(bytes)
        }
    }
    func observeReady(){
        guard let row=cycles.last,row.ready==0,let c=controller,c.idle,c.armed else{return}
        let t=millis()
        ensure(row.ack>0 && row.firstIdle>0,"ready without a post-ack Idle")
        ensure(t>=row.busyUntil,"ready before peer completed the commanded movement")
        ensure(c.lastOK == .jog,"ready without a completed jog")
        row.ready=t
    }
    private func receive(_ line:String) {
        let t=millis()
        if let row=cycles.last,row.ready==0 {
            if line=="ok" {row.ack=t}
            else if line.hasPrefix("<Jog|") {row.jogReports+=1}
            else if line.hasPrefix("<Idle|"),row.ack>0 {
                row.idleReports+=1
                if row.firstIdle==0 {row.firstIdle=t}
            }
        }
        onLine?(line)
        observeReady()
    }
}
private final class Run {
    let mode:Mode
    let port:Meter
    let c=Controller(settings:PrivatePreferences())
    let quick:Bool
    init(_ mode:Mode,_ quick:Bool){
        self.mode=mode;self.quick=quick;port=Meter(mode)
        port.controller=c
        c.attach(port,name:"Private benchmark")
        let end=millis()+6500
        while !c.idle {
            ensure(millis()<end && c.phase != .failed,"handshake: \(c.message)")
            pump(until:end)
        }
        if !port.virtual {c.setProfile(.demo)}
        c.allowManual(true);ensure(c.armed && c.idle,"not armed: \(c.message)")
        port.beginLoad()
    }
    func waitReady(){
        let end=millis()+3000
        while !c.idle {
            ensure(millis()<end && c.phase != .failed && c.phase != .stopping,"jog stalled: \(c.message)")
            pump(until:end)
        }
        port.observeReady()
    }
    @discardableResult func press(_ step:Double)->Bool {
        port.observeReady()
        let allowed=c.idle && c.armed,prior=port.cycles.count
        port.tap=millis()
        c.jog("X",step)
        port.tap=nil
        let accepted=port.cycles.count>prior
        ensure(port.cycles.count<=prior+1,"one tap generated multiple jog commands")
        ensure(!accepted || allowed,"busy tap bypassed the motion gate")
        return accepted
    }
    func sample(step:Double,count:Int) {
        // Vary timer phase in a fixed order so idle polling cannot be
        // benchmarked only at its most favourable boundary.
        let offsets=[0.0,43,91,143,17,67,112,162]
        let start=port.cycles.count
        let x=c.position!.x
        for i in 0..<count {
            delay(offsets[i%offsets.count])
            ensure(press(step),"ready press was rejected")
            waitReady()
        }
        let batch=Array(port.cycles.dropFirst(start))
        ensure(abs(c.position!.x-x-Double(count)*step)<0.002,"unexpected final displacement")
        summarize("single",step,count,batch,late:0)
    }
    func rapid(step:Double,count:Int) {
        let start=port.cycles.count,initial=c.position!.x,t=millis()
        var accepted=0
        for i in 0..<count {
            let deadline=t+Double(i)*50
            while millis()<deadline {pump(until:deadline)}
            if press(step) {accepted+=1}
        }
        let before=port.cycles.count
        waitReady()
        delay(400) // Watch for queued commands even after receiving Idle.
        waitReady()
        let batch=Array(port.cycles.dropFirst(start))
        summarize("burst",step,count,batch,late:port.cycles.count-before)
        ensure(port.cycles.count==before && accepted==batch.count && port.deferred==0,"motion queued after release")
        ensure(abs(c.position!.x-initial-Double(accepted)*step)<0.002,"burst displacement differs from accepted taps")
    }
    func summarize(_ tag:String,_ step:Double,_ taps:Int,_ rows:[Cycle],late:Int) {
        ensure(!rows.isEmpty && rows.allSatisfy{$0.step==step && $0.ready>0 && $0.sent>0 && $0.ack>0},"incomplete sample")
        func q(_ list:[Double],_ quantile:Double)->String {
            fmt(list.sorted()[max(0,Int(ceil(Double(list.count)*quantile))-1)])
        }
        let entries=rows.map{$0.send-$0.tap},sent=rows.map{$0.sent-$0.tap}
        let ack=rows.map{$0.ack-$0.tap},idle=rows.map{$0.firstIdle-$0.tap},ready=rows.map{$0.ready-$0.tap}
        let wait=rows.map{$0.ready-max($0.ack,$0.busyUntil)}
        let busyRows=rows.filter{$0.jogReports>0}.count
        let ackMoving=rows.filter{$0.ack<$0.busyUntil}.count
        let polls=rows.reduce(0){$0+$1.probes}
        let title="\(mode.rawValue) \(tag) X\(step)"
        var str="RESULT \(title) taps=\(taps) accepted=\(rows.count) late=\(late) deferred=\(port.deferred)"
        str+=" entry50=\(q(entries,0.5)) sent50=\(q(sent,0.5)) sent95=\(q(sent,0.95)) ack50=\(q(ack,0.5))"
        str+=" idle50=\(q(idle,0.5)) ready50=\(q(ready,0.5)) ready95=\(q(ready,0.95)) after50=\(q(wait,0.5))"
        str+=" busyAck=\(ackMoving) jogSeen=\(busyRows) probes=\(polls) F=\(rows[0].feed)"
        log(str)
        for (i,row) in rows.enumerated(){
            let data=[row.send-row.tap,row.sent-row.tap,row.ack-row.tap,row.firstIdle-row.tap,row.ready-row.tap]
            log("TRACE \(title) \(i+1) "+data.map(fmt).joined(separator:" ")+" \(row.probes) \(row.jogReports) \(row.idleReports)")
        }
    }
    func execute() {
        for step in [0.1,1.0] {sample(step:step,count:quick ? 3:8)}
        for step in [0.1,1.0] {rapid(step:step,count:quick ? 10:20)}
        if mode != .demo {
            ensure(port.cycles.contains{$0.ack<$0.busyUntil},"the early-ack fixture was not exercised")
        }
        c.disconnect()
    }
}

@main private struct JogLatency {
    static func main() {
        let quick=CommandLine.arguments.dropFirst().first=="--quick"
        log("SETUP millis; real timer; percentile nearest rank; singles \(quick ? 3:8); burst \(quick ? 10:20) taps at 50 ms")
        log("SETUP demo instant; RAM & PTY ack=3 status=4 busy=35/170; loaded ack=18 status=17 busy=105/260 plus main stall=12/60")
        log("TRACE columns after trial: port-entry sent ack first-post-ack-idle ready probes jog-replies idle-replies")
        for mode in Mode.allCases {Run(mode,quick).execute()}
        log("PASS no early-ready, duplicate, unexpected travel, queued or post-release jog")
    }
}
