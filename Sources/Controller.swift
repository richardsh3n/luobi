import Foundation
import Combine

enum DevicePhase:String {
    case offline="未连接", handshake="识别中", ready="就绪", send="发送中", finish="等待停稳"
    case pausing="正在暂停", hold="已暂停", resuming="继续中", stopping="确认停机中", failed="已中止"
    var busy:Bool { [.send,.finish,.pausing,.hold,.resuming,.stopping].contains(self) }
}
private enum Handshake {case wait,query,version,preferences,position,done}

final class Controller:ObservableObject {
    @Published private(set) var phase=DevicePhase.offline
    @Published private(set) var simulated=false
    @Published private(set) var label="未选择设备"
    @Published private(set) var version=""
    @Published private(set) var position:XYZ?
    @Published private(set) var origin:XYZ?
    @Published private(set) var zeroRevision=0
    private var hoveredPosition:XYZ?
    @Published private(set) var registration=PaperRegistration.identity
    @Published private(set) var checkingB=false
    // A lift check belongs to this live port, configuration and observed Z,
    // not to a particular sheet. Never store it with the saved profile.
    private struct LiftCheck {
        let port:ObjectIdentifier
        let profile:MachineProfile
        let z:Double
        let drop:Double
    }
    @Published private var liftCheck:LiftCheck?
    @Published private(set) var probedDrop:Double?
    @Published private(set) var acceptedDrop:Double?
    @Published private(set) var waitingAtEnd=false
    @Published private(set) var parkedProof=false
    private var endPosition:XYZ?
    private var parkedAt:Double?
    var parkedSeconds:Double {parkedAt.map{max(0,stamp-$0)} ?? 0}
    private func forgetEnd() {waitingAtEnd=false;parkedProof=false;endPosition=nil;parkedAt=nil;hoveredPosition=nil}
    // A motor can relax after the last status sample, even at an unchanged
    // MPos. This is the operator's observation. It sends no control byte.
    func recordPenFall() {
        guard waitingAtEnd,phase == .ready,let point=position else{return}
        let seconds=decimal(parkedSeconds,1)
        let reportedZ=decimal(point.z,3)
        allowManual(false)
        note((simulated ? "模拟 · ":"")+"停留 "+seconds+" 秒时人工报告笔尖回落，主板上次 Z "+reportedZ+"。已锁定移动，先核对纸笔。")
    }
    func returnAfterWriting() {
        guard waitingAtEnd,let endPosition,idle,armed,jinqianActive,let origin,
              !checkingB,probedDrop==nil,profileIssue==nil,let position,
              position.near(endPosition,tol:stationaryTolerance),
              abs(position.z-origin.z)<=stationaryTolerance,
              (parkedProof ? lastOK == .handProof : validLift(at:position)),
              envelope.violation(origin)==nil else{return}
        let xy="G53 G1 X"+fixed(origin.x)+" Y"+fixed(origin.y)+" F1200"
        start(Program(kind:.returnA,lines:["G21 G90 G94",xy,"G4 P0.02"],expect:origin))
    }
    @Published private(set) var tempo:WritingTempo = .original
    func selectTempo(_ value:WritingTempo) {
        guard value != tempo,idle,armed,jinqianActive,!checkingB,!waitingAtEnd,!xyOnly,
              probedDrop==nil,profileIssue==nil else{return}
        tempo=value
        framed=nil;lastOK=nil
        note("书写速度 · "+value.rawValue+"。已保留对纸点与笔高，请在书写前空走本页。")
    }
    private var measuringDrop:Double?
    var effectiveDrop:Double {acceptedDrop ?? profile.zDrop}
    private func clearHeight() {
        measuringDrop=nil;probedDrop=nil;acceptedDrop=nil
        liftCheck=nil;framed=nil
    }
    func discardHeight() {
        guard !phase.busy,!waitingAtEnd else{return}
        clearHeight();lastOK=nil
        note("已清除本次笔高，换笔后请重新核对。")
    }
    func probeHeight(_ drop:Double) {
        guard Motion.heightChoices.contains(drop),reason(.height,plan:PagePlan())==nil,
              let origin,let limit=limits[132],drop<=limit else{return}
        do {
            let job=try Motion.build(.height,plan:PagePlan(),p:profile,origin:origin,
                                     reg:registration,envelope:envelope,penDrop:drop)
            measuringDrop=drop;liftCheck=nil;framed=nil;jobArea=nil
            start(job)
            if runKind != .height {measuringDrop=nil}
        } catch {note(error.localizedDescription)}
    }
    func acceptHeight() {
        guard let drop=probedDrop,Motion.heightChoices.contains(drop),lastOK == .height,
              jinqianActive,idle,armed,!xyOnly,!checkingB,let origin,let position,
              origin.near(position,tol:stationaryTolerance),profileIssue==nil else{return}
        acceptedDrop=drop;probedDrop=nil;liftCheck=nil;framed=nil;lastOK=nil
        note("本次连接下行 "+decimal(drop)+" mm。换笔后请重测。")
    }
    var checkedLift:Bool {liftCheck != nil}
    // Allow the last reported decimal when millimetres were converted from
    // Grbl's four-decimal inch position, not a full motor jog or pen drop.
    private let stationaryTolerance=0.003
    private func validLift(at point:XYZ)->Bool {
        guard let port,let check=liftCheck else{return false}
        return check.port==ObjectIdentifier(port) && check.profile==profile && check.drop==effectiveDrop && abs(check.z-point.z)<=stationaryTolerance
    }
    @Published private(set) var framed:Area?
    @Published private(set) var profile=MachineProfile()
    @Published private(set) var message="尚未打开任何串口"
    @Published private(set) var log=[String]()
    @Published private(set) var count=0
    @Published private(set) var acknowledged=0
    @Published private(set) var runKind:RunKind?
    @Published private(set) var lastOK:RunKind?
    @Published private(set) var armed=false
    @Published private(set) var alarmBlocked=false
    @Published private(set) var xyOnly=false
    @Published private(set) var isBtWriter=false
    @Published private(set) var inputPins=""
    private var writerOptions=false,writerIdentity=false
    private var noSwitchSession=false
    private var trialJinqian=false
    private var trialOrientation=PaperOrientation.normal
    var paperOrientation:PaperOrientation {xyOnly ? trialOrientation:profile.orientation}
    var paperRotated:Bool {paperOrientation == .turn}
    // Exact match to the known BtWriter's live settings, also checked
    // against the owner's working Windows machine profile. These values
    // are read-only. No settings are written to the board.
    static let jinqianSettings:[Int:Double]=[
        3:7,5:1,10:1,13:0,20:0,21:0,22:0,23:7,30:1000,31:0,32:0,
        100:80,101:80,102:100,110:5000,111:5000,112:8000,
        120:3000,121:3000,122:8000,130:300,131:300,132:300
    ]
    var jinqianIssue:String? {
        guard isBtWriter,version=="1.3a.20221114" else{return "尚未识别匹配的金千写字机。"}
        guard needsXYConfirmation else{return "限位信号与已核对的金千设备不一致。"}
        for (key,value) in Self.jinqianSettings where limits[key] != value {
            return "控制器的 $\(key) 与已核对的金千设置不一致，未开放快速模式。"
        }
        return nil
    }
    var jinqianAvailable:Bool {jinqianIssue==nil}
    var jinqianProfile:MachineProfile? {jinqianAvailable ? .jinqianSettings:nil}
    var jinqianActive:Bool {
        (xyOnly ? trialJinqian:(armed && profile.jinqian==true)) && jinqianAvailable && noSwitchSession
    }
    // This one-shot lift has its own on-site approval. It never arms jog,
    // registers paper A or applies the last sheet's accepted pen depth.
    private var setupLiftUsed=false
    private var directMachinePosition=false
    var canRaiseForSetup:Bool {
        guard idle, jinqianAvailable, directMachinePosition, !setupLiftUsed,
              !armed,!xyOnly,!waitingAtEnd,!checkingB,origin==nil,probedDrop==nil,
              let position,position.z==0,envelope.liveIssue==nil,
              envelope.violation(position)==nil else{return false}
        return envelope.violation(XYZ(x:position.x,y:position.y,z:-0.5))==nil
    }
    func raiseForSetup(noXYLimitSwitches:Bool) {
        guard canRaiseForSetup,noXYLimitSwitches,let at=position,
              inputsPermitMotion(noXYLimitSwitches) else{return}
        let end=XYZ(x:at.x,y:at.y,z:-0.5)
        let job=Program(kind:.setupLift,lines:["G21 G90 G94","G53 G1 Z-0.500 F300","G4 P0.02"],
                        expect:end,penStops:[2:end])
        invalidate()
        setupLiftUsed=true
        start(job)
    }
    private var firstPins:String?
    var needsXYConfirmation:Bool {
        isBtWriter && inputPins=="XY" && limits[5]==1 &&
        limits[20]==0 && limits[21]==0 && limits[22]==0
    }
    private func inputsPermitMotion(_ noSwitches:Bool)->Bool {
        guard inputPins.isEmpty || (needsXYConfirmation && noSwitches) else {
            note("检测到输入信号 "+inputPins+"，请检查限位开关及笔架位置。");return false
        }
        noSwitchSession=needsXYConfirmation && noSwitches
        return true
    }
    // No pen mode, profile writes, origin, Z, planner job or streaming is
    // available from this session. It ends with the sheet or connection.
    func allowXYOnly(noXYLimitSwitches:Bool,jinqian:Bool=false,rotated180:Bool=false,mirrored:Bool=false) {
        guard isBtWriter,idle,!armed,!xyOnly,!checkingB,let position,
              !jinqian || jinqianAvailable,
              envelope.liveIssue==nil,envelope.violation(position)==nil,
              inputsPermitMotion(noXYLimitSwitches) else{return}
        invalidate();trialJinqian=jinqian;trialOrientation=PaperOrientation(turned:rotated180,mirrored:mirrored);xyOnly=true
        note(jinqian ? "金千 · 仅 XY。2 mm 快速点动，Z 轴和书写已锁定。":"仅限 XY 小步点动。笔控和书写已锁定。")
    }
    func disarmXYOnly() {
        guard xyOnly && !phase.busy else{return}
        xyOnly=false;trialJinqian=false;trialOrientation = .normal;noSwitchSession=false;invalidate()
        note("已结束 XY 试机，未保存机器参数。")
    }
    private(set) var limits=[Int:Double]()
    private let settings:UserDefaults
    private let uptime:()->Double
    private var profileKey:String?
    private var forceOrigin=false
    private var variableSpindle:Bool?
    private var spindleOverride:Int?
    private var stopCause=""
    private var resetSeen=false
    private var stopState=""
    private var stopPoint:XYZ?
    private var envelope:MachineEnvelope { MachineEnvelope(settings:limits,forceOrigin:forceOrigin) }
    init(settings:UserDefaults = .standard,uptime:@escaping ()->Double = {ProcessInfo.processInfo.systemUptime}) {
        self.settings=settings
        self.uptime=uptime
    }
    // Only an explicitly confirmed profile is persisted. Session state, machine
    // position, armed permission and registration never enter UserDefaults.
    private func loadProfile(for name:String) {
        profileKey=nil
        profile=simulated ? .demo : MachineProfile()
        guard !simulated,name.hasPrefix("/dev/cu."),name=="/dev/"+URL(fileURLWithPath:name).lastPathComponent,
              !name.lowercased().hasPrefix("/dev/cu.bt") else{return}
        let key="Luobi.SerialProfile.v1."+Data(name.utf8).base64EncodedString()
        profileKey=key
        if let data=settings.data(forKey:key),
           let prior=try? JSONDecoder().decode(MachineProfile.self,from:data),prior.validation==nil {
            profile=prior
        }
    }
    private var port:PlotPort?
    private var timer:Timer?
    private var handshake=Handshake.wait
    private var verifiedPenLine=0
    private var penProbeLine:Int?
    private var pendingPenStop:XYZ? {
        guard phase == .send,sent==acknowledged,verifiedPenLine<sent else{return nil}
        return program?.penStops[sent]
    }
    private var program:Program?
    private var jobArea:Area?
    private var offset:XYZ?
    private var motionStarted=0.0
    private var expiry=0.0, lastStatus=0.0, lastProbe=0.0, lastProgress=0.0, startedAt=0.0
    private var priorStatus=""
    private var sent=0
    private var idleChecks=0
    // A manual step owns one outstanding status query at most. An estimate
    // schedules the query. Only two replies at the target can unlock the pad.
    private final class JogCheck {
        let axis:String, seconds:Double, tolerance:Double
        var work:DispatchWorkItem?
        var generation=0, corrections=2
        var due=0.0
        var awaiting=false,waitingForEarlierReply=false
        var remaining:Double
        var first:XYZ?
        let began:Double
        var sentAt:Double?,ackAt:Double?
        init(axis:String,step:Double,xyRate:Int,limits:[Int:Double],simulated:Bool,began:Double,zRate:Int=100) {
            self.axis=axis;self.began=began
            let i=axis=="X" ? 0:(axis=="Y" ? 1:2)
            remaining=abs(step)
            let d=abs(step),feed=Double(axis=="Z" ? zRate:Motion.jogFeed(axis:axis,xyRate:xyRate))
            let rate=limits[110+i].flatMap{$0>0 ? min(feed,$0):nil} ?? feed
            let speed=rate/60
            let quantum=limits[100+i].flatMap{$0>0 ? 0.5/$0+0.003:nil} ?? 0.08
            tolerance=min(0.08,quantum,d*0.4)
            if simulated {seconds=0}
            else if let a=limits[120+i],a>0 {
                // Grbl acceleration is in mm/s², rate in mm/min. For a
                // short step the motor may never reach the requested speed.
                let time=d<=speed*speed/a ? 2*sqrt(d/a):d/speed+speed/a
                seconds=min(2,time+0.005)
            } else {
                // Some 1.1 forks omit optional motion settings. The small
                // allowance is only a first estimate, never a completion.
                seconds=min(2,d/speed+0.020)
            }
        }
        func distance(_ m:XYZ,_ target:XYZ)->Double {
            switch axis {
            case "X":return abs(m.x-target.x)
            case "Y":return abs(m.y-target.y)
            default:return abs(m.z-target.z)
            }
        }
        func onAxis(_ m:XYZ,_ target:XYZ,stationary:Double)->Bool {
            (axis=="X" || abs(m.x-target.x)<=stationary) &&
            (axis=="Y" || abs(m.y-target.y)<=stationary) &&
            (axis=="Z" || abs(m.z-target.z)<=stationary)
        }
        func matches(_ m:XYZ,_ target:XYZ,stationary:Double)->Bool {
            onAxis(m,target,stationary:stationary) && distance(m,target)<=tolerance
        }
        func cancel() {
            generation+=1;work?.cancel();work=nil;awaiting=false;waitingForEarlierReply=false;first=nil
        }
        deinit {work?.cancel()}
    }
    private var jogCheck:JogCheck?
    private var statusOutstanding=false
    private var jogProbeClock=0.0
    private func clearJog() {jogCheck?.cancel();jogCheck=nil}
    private var inches:Bool?
    private var timeout:Double=15
    private var inhibited:NSObjectProtocol?
    private var stamp:Double {uptime()}
    var isOpen:Bool {port != nil}
    var idle:Bool {phase == .ready && stamp-lastStatus<2.5 && priorStatus=="Idle" && position != nil}
    var connected:Bool {phase == .ready || phase.busy}
    var fraction:Double {count>0 ? Double(acknowledged)/Double(count):0}
    var completedStrokes:Int {
        guard runKind == .write, let marks=program?.finalStrokeAt, !marks.isEmpty, acknowledged>0 else {return 0}
        var lo=0, hi=marks.count
        while lo<hi {
            let mid=(lo+hi)/2
            if marks[mid]<=acknowledged { lo=mid+1 } else { hi=mid }
        }
        return lo
    }
    var totalStrokes:Int { program?.finalStrokeAt.count ?? 0 }
    var writingElapsed:Double {
        phase.busy && runKind == .write && motionStarted>0 ? max(0, uptime()-motionStarted) : 0
    }
    func remainingEstimate(totalEstimate:Double)->Double {
        guard phase.busy && runKind == .write else {return max(0, totalEstimate)}
        let f=fraction.clamped(0, 1)
        if f>=0.999 {return 0}
        let modelRem=max(0, totalEstimate*(1-f))
        let elapsed=writingElapsed
        if f>=0.05 && elapsed>=3.0 {
            let observedRem=max(0, (elapsed/f)*(1-f))
            let weight=min(1.0, (f-0.05)/0.15)
            return modelRem*(1-weight)+observedRem*weight
        }
        return modelRem
    }
    var livePaperPoint:Pt? {
        guard let pos=position, let org=origin, registration.scale>0.01 else {return nil}
        let unmapped=profile.unmap(Pt(pos.x-org.x, pos.y-org.y))
        let a = -registration.angle
        let rx=(cos(a)*unmapped.x-sin(a)*unmapped.y)/registration.scale
        let ry=(sin(a)*unmapped.x+cos(a)*unmapped.y)/registration.scale
        guard rx.isFinite, ry.isFinite else {return nil}
        return Pt(registration.refs.a.x+rx, registration.refs.a.y+ry)
    }
    var profileIssue:String? {
        if let issue=profile.validation {return issue}
        if profile.jinqian==true,let issue=jinqianIssue {return issue}
        if let issue=envelope.issue {return issue}
        if let position,let issue=envelope.violation(position) {return issue}
        if profile.mode == .servo {
            guard variableSpindle==true else{return "固件未报告 OPT:V 可变主轴能力，不能确认 M3 S 可以控笔。"}
            guard let spindleOverride else{return "正在等待控制器报告 Ov 主轴倍率，稍后请重试。"}
            guard spindleOverride==100 else{return "主轴倍率为 \(spindleOverride)%，请先在设备端恢复 100% 再测笔。"}
            if let issue=profile.servoIssue(limits) {return issue}
        }
        if let x=limits[130],x>0, profile.maxX>x+0.1 {return "X 可用行程超过控制器的 $130，需先核对。"}
        if let y=limits[131],y>0, profile.maxY>y+0.1 {return "Y 可用行程超过控制器的 $131，需先核对。"}
        if let z=limits[132], z>0,profile.mode == .z,abs(profile.zDrop)>z+0.001 {return "Z 位移超过控制器的 $132。"}
        return nil
    }
    var atOrigin:Bool { if let origin,let position {return position.near(origin)};return false }
    func note(_ text:String) {message=text; record(text)}
    private func record(_ text:String) {
        if log.count>=60 {log.removeFirst(15)}
        log.append(text)
    }
    func setProfile(_ p:MachineProfile) {
        guard !phase.busy,!waitingAtEnd,profile != p else{return}
        profile=p;tempo = .original
        xyOnly=false;trialJinqian=false;trialOrientation = .normal;noSwitchSession=false;armed=false
        invalidate()
    }
    private func clearRegistration() {
        forgetEnd();checkingB=false;registration = .identity;origin=nil;framed=nil;lastOK=nil;hoveredPosition=nil
    }
    func invalidate() {
        clearHeight()
        clearRegistration()
    }
    // An edited page may invalidate the paper reference, but may not silently
    // dismiss a pending physical clearance check on the previous sheet.
    func pageReferenceChanged() {
        guard !phase.busy,!waitingAtEnd else{return}
        invalidate()
    }
    // Deliberately moving to a new A point in the XY plane may reuse only
    // the machine check. New paper still needs its own human checks and frame.
    func realign() {
        guard armed,idle,!checkingB,!waitingAtEnd,probedDrop==nil,let position else{return}
        if !validLift(at:position) {liftCheck=nil}
        clearRegistration()
    }
    func forgetBounds() { if !phase.busy && !waitingAtEnd && probedDrop==nil {framed=nil;lastOK=nil} }
    func allowManual(_ flag:Bool,noXYLimitSwitches:Bool=false){
        guard !phase.busy else{return}
        armed=false;xyOnly=false;trialJinqian=false;trialOrientation = .normal;noSwitchSession=false
        guard flag,idle,inputsPermitMotion(noXYLimitSwitches) else{invalidate();return}
        if let issue=profileIssue {invalidate();note(issue);return}
        armed=true
        if isBtWriter {
            note(atOrigin ? "已确认机器参数，沿用当前对纸点。":"已确认机器参数，请将抬起的笔尖对准 A 点。")
        }
        if let key=profileKey,let data=try? JSONEncoder().encode(profile) {
            settings.set(data,forKey:key)
        }
    }
    func connect(path:String?,baud:Int) {
        if let path {
            guard SerialPort.devices().contains(path) else {note("所选串口已离线，请刷新设备。");return}
            attach(SerialPort(path,baud:baud),name:path)
        } else {attach(DemoPort(),name:"虚拟 GRBL")}
    }
    func attach(_ candidate:PlotPort,name:String,timeoutSeconds:Double=15) {
        guard !phase.busy else{return}
        disconnect()
        alarmBlocked=false
        setupLiftUsed=false;directMachinePosition=false;tempo = .original
        timeout=timeoutSeconds
        phase = .handshake;version="";lastOK=nil;armed=false
        simulated=candidate.virtual;label=name;log=[];count=0;acknowledged=0
        loadProfile(for:name)
        port=candidate
        candidate.onLine={ [weak self,weak candidate] line in
            guard let self,let candidate,self.port === candidate else{return}
            self.receive(line)
        }
        candidate.onFailure={ [weak self,weak candidate] reason in
            guard let self,let candidate,self.port === candidate else{return}
            self.fail(reason,linkLost:true)
        }
        priorStatus="";lastStatus=0;lastProbe=0;offset=nil;statusOutstanding=false;jogProbeClock=0
        inches=nil;forceOrigin=false;variableSpindle=nil;spindleOverride=nil;limits.removeAll()
        startedAt=stamp;handshake = .wait;expiry=startedAt+(simulated ? 0:1.6)
        do {try candidate.start()} catch {fail(error.localizedDescription);return}
        note("正在读取固件与单位，不发送运动指令…")
        let t=Timer(timeInterval:0.22,repeats:true){[weak self] _ in self?.pulse()}
        RunLoop.main.add(t,forMode:.common);timer=t
        pulse()
    }
    private func releaseActivity() {
        if let a=inhibited {ProcessInfo.processInfo.endActivity(a);inhibited=nil}
    }
    private func close() {
        clearJog();releaseActivity();timer?.invalidate();timer=nil
        port?.onLine=nil;port?.onFailure=nil;port?.close();port=nil
        armed=false;position=nil;invalidate();program=nil;runKind=nil;profileKey=nil;tempo = .original
        xyOnly=false;trialJinqian=false;trialOrientation = .normal;noSwitchSession=false;isBtWriter=false;writerOptions=false
        writerIdentity=false;inputPins="";firstPins=nil
    }
    func disconnect() {
        if phase.busy {stop();return}
        close()
        alarmBlocked=false
        phase = .offline;simulated=false;profile=MachineProfile()
        label="未选择设备";version="";message="尚未打开任何串口"
        count=0;acknowledged=0;limits=[:]
    }
    private func finishStop(_ status:String?) {
        let cause=stopCause
        close();phase = .failed
        if let status {
            note("已收到复位及 \(status) 状态，请现场确认停稳。\(cause) 重新连接后需重新对纸。")
        } else {
            note("未确认实机停稳！必要时请用硬件急停。\(cause) 已清空本地队列，重新连接后需重新对纸。")
        }
    }
    private func fail(_ text:String,linkLost:Bool=false) {
        if phase == .stopping {finishStop(nil);return}
        guard phase.busy,let port else {close();phase = .failed;note(text);return}
        // Discard all program state BEFORE attempting the two real-time
        // commands. Late acknowledgements must never drain another line.
        clearJog();stopCause=text;phase = .stopping;armed=false;xyOnly=false;trialJinqian=false;trialOrientation = .normal;noSwitchSession=false;position=nil;invalidate()
        program=nil;runKind=nil;resetSeen=false;stopState="";stopPoint=nil;idleChecks=0
        expiry=stamp+4
        note("正在请求停机，实机停稳尚未确认。必要时请用硬件急停。")
        var failed=linkLost
        do {try port.send("!")} catch {failed=true}
        guard phase == .stopping else{return}
        do {try port.send("\u{18}")} catch {failed=true}
        guard phase == .stopping else{return}
        if simulated {close();phase = .failed;note("模拟任务已中止。"+text)}
        else if failed {finishStop(nil)}
    }
    func stop() {
        guard phase.busy,phase != .stopping else{return}
        fail("已中止本次任务。")
    }
    @discardableResult private func send(_ s:String)->Bool {
        guard let port else{return false}
        do {try port.send(s);return true}
        catch {fail("串口发送失败，请查看实机。\(error.localizedDescription)");return false}
    }
    // A deadline can only request "?", never send a new line. The controller
    // must acknowledge, then report stationary XYZ at every required gate.
    private var legStarted=0.0
    private var queryGeneration=0
    private var timedWriting:Bool {program?.tempo.measuredFeeds==true && runKind == .write}
    private func requestPenCheck(retry:Bool=false) {
        guard !statusOutstanding,pendingPenStop != nil else{return}
        guard timedWriting,let delay=program?.queryDelay[sent],!simulated else{probe();return}
        let dt=retry ? 0.047:min(0.32,max(0,legStarted+delay-stamp))
        if dt<0.002 {probe();return}
        queryGeneration &+= 1
        let index=sent,token=queryGeneration
        DispatchQueue.main.asyncAfter(deadline:.now()+dt){[weak self] in
            guard let self,self.queryGeneration==token,self.sent==index,self.timedWriting,
                  !self.statusOutstanding,self.pendingPenStop != nil else{return}
            self.probe()
        }
    }
    // Extra polls for the small sample and the final clearance check.

    // A new request, job, pause or disconnect invalidates this callback.
    private func checkHandProofSoon() {
        guard runKind == .handProof || timedWriting || program?.continuous == true,let port else{return}
        let phaseAtRequest=phase,line=sent,previous=lastProbe,kind=runKind,token=queryGeneration
        DispatchQueue.main.asyncAfter(deadline:.now()+0.072){[weak self,weak port] in
            guard let self,let port,self.port===port,self.runKind == kind,self.queryGeneration==token,
                  self.phase==phaseAtRequest,self.sent==line,self.lastProbe==previous,
                  !self.statusOutstanding,self.pendingPenStop != nil || self.phase == .finish else{return}
            self.probe()
        }
    }
    private func probe() {
        queryGeneration &+= 1
        let now=stamp
        if phase == .finish,let step=jogCheck {
            step.awaiting=true;step.waitingForEarlierReply=false
            if !simulated {jogProbeClock=max(now,jogProbeClock)+0.1}
        }
        penProbeLine=pendingPenStop == nil ? nil:sent
        statusOutstanding=true;lastProbe=now;send("?")
    }
    // Dispatch after the current serial read, even for a zero-delay check.
    // Two Idle lines in one input buffer are not two independent samples.
    private func scheduleProbe(_ step:JogCheck,after delay:Double) {
        guard let port,step===jogCheck,phase == .finish,runKind == .jog else{return}
        step.work?.cancel();step.generation+=1
        let generation=step.generation
        // Allow a short burst for isolated taps, then smooth repeated
        // hardware checks to 10/s. Never throttle safety or reset traffic.
        let now=stamp
        let wait=simulated ? delay:max(delay,jogProbeClock-now-0.7)
        step.due=now+wait
        let task=DispatchWorkItem {[weak self,weak port,weak step] in
            guard let self,let port,let step,step===self.jogCheck,step.generation==generation,
                  self.port===port,self.phase == .finish,self.runKind == .jog else{return}
            step.work=nil
            if !self.statusOutstanding {self.probe()}
            else if !step.awaiting {step.waitingForEarlierReply=true}
        }
        step.work=task
        if wait<=0 {DispatchQueue.main.async(execute:task)}
        else {DispatchQueue.main.asyncAfter(deadline:.now()+wait,execute:task)}
    }
    private func observeJog(_ step:JogCheck,state:String,point:XYZ) {
        guard let target=program?.expect else {fail("缺少点动目标，已停止。");return}
        guard step.awaiting else {
            if state != "Idle" || step.first != point {step.first=nil}
            if step.waitingForEarlierReply {
                step.waitingForEarlierReply=false;scheduleProbe(step,after:0)
            }
            return
        }
        step.awaiting=false
        if state != "Idle" {
            step.first=nil
            // A slow controller may still be moving. Limit extra checks to
            // two, then let the ordinary heartbeat take over. No moves queue.
            if step.work==nil,step.corrections>0 {
                step.corrections-=1
                scheduleProbe(step,after:step.corrections==1 ? 0.040:0.080)
            }
            return
        }
        let matches=step.matches(point,target,stationary:stationaryTolerance)
        if let prior=step.first {
            let wasAtTarget=step.matches(prior,target,stationary:stationaryTolerance)
            if matches && wasAtTarget && prior.near(point,tol:stationaryTolerance) {
                completed(point);return
            }
            if !matches || wasAtTarget {
                fail("连续停稳回报与点动目标不符，已停止。请检查方向和步距。");return
            }
            // The first Idle could have been a stale position. A matching
            // second sample still needs an independent confirmation.
        }
        step.first=point
        scheduleProbe(step,after:0)
    }
    func pulse() {
        let now=stamp
        guard port != nil else{return}
        if phase == .stopping {
            if now>=expiry {finishStop(nil)}
            else if resetSeen && now-lastProbe>0.28 {probe()}
            return
        }
        if phase == .handshake {
            if now-startedAt>10 {fail("没有收到完整的固件身份、单位和坐标。请核对端口与波特率。");return}
            if handshake == .wait && now>=expiry {handshake = .query;probe()}
            else if (handshake == .position || handshake == .query) && now-lastProbe>0.45 {probe()}
            return
        }
        guard connected else{return}
        if now-lastStatus>4.5 {fail("控制器状态超时，连接已关闭。请在现场确认是否停稳。");return}
        if (phase == .send || phase == .finish) && now-lastProgress>timeout {
            fail("长时间没有收到指令确认或有效运动进度，已中止发送。请现场确认。");return
        }
        if [.pausing,.resuming].contains(phase) && now>expiry {fail("未收到预期的停稳或恢复状态，请现场检查。");return}
        // A jog is one short line. Don't interleave its acknowledgement
        // with more polls. The status and progress watchdogs above stay live.
        if phase == .send && jogCheck != nil {return}
        if pendingPenStop != nil && statusOutstanding && now-lastProbe<0.45 {return}
        if timedWriting,pendingPenStop != nil,!statusOutstanding,
           let delay=program?.queryDelay[sent],now-legStarted<min(delay,0.32) {return}
        if phase == .finish,let step=jogCheck {
            if statusOutstanding {
                guard now-lastProbe>=0.45 else{return}
                // Lost reply. A retry starts a new confirmation pair.
                step.first=nil;step.awaiting=false;statusOutstanding=false
            }
            if step.work != nil && step.due-now<=0.19 {return}
        }
        if now-lastProbe>(phase.busy || (variableSpindle==true && spindleOverride==nil) ? 0.19:0.85) {probe()}
    }
    private func receive(_ line:String) {
        guard port != nil else{return}
        if phase == .stopping {
            // Ignore everything queued before the reset banner. Afterwards
            // request status only. An Alarm is never unlocked automatically.
            if line.hasPrefix("Grbl ") {
                resetSeen=true;stopState="";stopPoint=nil;idleChecks=0;probe()
            } else if resetSeen,line.hasPrefix("<"),line.hasSuffix(">") {
                let fields=line.dropFirst().dropLast().split(separator:"|")
                guard let state=fields.first.map(String.init),state=="Idle" || state=="Alarm",
                      let pos=fields.first(where:{$0.hasPrefix("MPos:") || $0.hasPrefix("WPos:")}),
                      let point=coords(pos.dropFirst(5)) else {idleChecks=0;return}
                let key=state+String(pos.prefix(5))
                idleChecks = stopState==key && stopPoint==point ? idleChecks+1:1
                stopState=key;stopPoint=point
                if idleChecks>=2 {finishStop(state)}
            }
            return
        }
        if line.hasPrefix("Grbl ") {
            record(line)
            if phase == .handshake && (handshake == .wait || handshake == .query) {return}
            fail("控制器重启，原点已失效。");return
        }
        if line.hasPrefix("ALARM") || line.hasPrefix("error") {
            let cause=phase.busy ? "指令 \(sent) · ":""
            fail("\(cause)\(line)  请先排查设备，软件不会自行解锁。");return
        }
        if line.hasPrefix("<") && line.hasSuffix(">") {status(line);return}
        if line.hasPrefix("[MSG:Mode=BT:") {
            // Never record the board's Bluetooth identifier.
            guard phase == .handshake,handshake == .version,!writerIdentity,
                  line.range(of:#"^\[MSG:Mode=BT:Name=BtWriter\((?:[0-9A-Fa-f]{2}:){5}[0-9A-Fa-f]{2}\):Status=Not connected\]$"#,options:.regularExpression) != nil
            else {fail("无法确认 BtWriter 独占连接。请断开其他蓝牙控制端。");return}
            writerIdentity=true;record("BtWriter · 蓝牙空闲");return
        }
        if line.hasPrefix("[MSG:") {record(line);return}
        if phase == .handshake {
            if handshake == .version, line.hasPrefix("[VER:") {
                guard version.isEmpty,line.hasSuffix("]") else {fail("固件标识重复或不完整。");return}
                version=String(line.dropFirst(5).prefix(while:{$0 != ":" && $0 != "]"}))
                record(line)
            } else if handshake == .version,line.hasPrefix("[OPT:") {
                // This observed board omits both buffer sizes. Its short OPT
                // is accepted only together with the matching version and
                // BtWriter identity. It does not advertise spindle PWM.
                if line=="[OPT:MPHB]",version=="1.3a.20221114",variableSpindle==nil {
                    writerOptions=true;variableSpindle=false;forceOrigin=false
                    record(line);return
                }
                let info=line.dropFirst(5).dropLast().split(separator:",",omittingEmptySubsequences:false)
                guard line.hasSuffix("]"),variableSpindle==nil,info.count>=3,
                      let planner=Int(info[1]),planner>0,let rx=Int(info[2]),rx>0 else {
                    fail("固件能力 OPT 缺失或格式不正确。");return
                }
                forceOrigin=info[0].contains("Z");variableSpindle=info[0].contains("V")
                record(line)
            } else if handshake == .preferences,line.first=="$" {
                let v=line.dropFirst().split(separator:"=",omittingEmptySubsequences:false)
                guard let field=v.first,let k=Int(field) else {fail("控制器参数格式异常，请重新连接。");return}
                if [3,5,10,13,20,21,22,23,30,31,32,100,101,102,110,111,112,120,121,122,130,131,132].contains(k) {
                    guard v.count==2,let n=Double(v[1]),n.isFinite,limits[k]==nil || limits[k]==n else {
                        fail("控制器报告的 $\(k) 无效或相互冲突。");return
                    }
                    limits[k]=n;record(line)
                    if k==13 {inches=(n != 0)}
                }
            } else if line=="ok" {
                switch handshake {
                case .version:
                    if writerIdentity || writerOptions || version=="1.3a.20221114" {
                        guard writerIdentity && writerOptions && version=="1.3a.20221114" else {
                            fail("BtWriter 版本与设备能力不一致，未开放运动。");return
                        }
                        isBtWriter=true
                    } else if version.range(of:#"^1\.1[a-z]?(?:\.[0-9A-Za-z_-]+)*$"#,options:.regularExpression)==nil {
                        fail("未识别此固件。当前支持 GRBL 1.1 和已验证的 BtWriter。");return
                    }
                    guard variableSpindle != nil else {fail("未收到固件能力 OPT，无法确认机器原点设置。");return}
                    handshake = .preferences;send("$$\n")
                case .preferences:
                    if let issue=envelope.liveIssue {fail(issue);return}
                    if isBtWriter {
                        guard let invert=limits[5],let hard=limits[21],[0,1].contains(invert),[0,1].contains(hard),
                              [100,101,110,111,120,121].allSatisfy({(limits[$0] ?? 0)>0})
                        else {fail("BtWriter 的限位或运动参数不完整。");return}
                    }
                    handshake = .position;offset=nil;probe()
                default:break
                }
            }
            return
        }
        if line=="ok",phase.busy,sent>acknowledged {
            acknowledged+=1;lastProgress=stamp;jogCheck?.ackAt=lastProgress
            if phase == .send {next()}
        }
    }
    private func coords(_ field:Substring)->XYZ? {
        let array=field.split(separator:",",omittingEmptySubsequences:false)
        guard array.count>=3,let x=Double(array[0]),let y=Double(array[1]),let z=Double(array[2]),
              [x,y,z].allSatisfy({$0.isFinite && abs($0)<10000}) else{return nil}
        let multiplier=(inches ?? false) ? 25.4:1
        return XYZ(x:x*multiplier,y:y*multiplier,z:z*multiplier)
    }
    private func status(_ line:String) {
        let fields=line.dropFirst().dropLast().split(separator:"|")
        guard let state=fields.first.map(String.init) else{return}
        let requestedStatus=statusOutstanding
        statusOutstanding=false;priorStatus=state;lastStatus=stamp
        if runKind?.isProof==true || runKind == .height || runKind == .setupLift || (profile.jinqian==true &&
            (runKind == .write || runKind == .test || runKind == .returnA || runKind == .firstInk)) {
            let pos=fields.filter{$0.hasPrefix("MPos:")}
            guard pos.count==1,pos[0].dropFirst(5).split(separator:",",omittingEmptySubsequences:false).count==3,
                  !fields.contains(where:{$0.hasPrefix("WPos:")}) else {
                fail("试写缺少明确的机器坐标，已停止。");return
            }
        }
        if state.hasPrefix("Alarm") || state.hasPrefix("Door") || state.hasPrefix("Check") || state.hasPrefix("Sleep") || state.hasPrefix("Home") {
            if state.hasPrefix("Alarm") {alarmBlocked=true}
            fail("设备状态为 \(state)，请先在机器端处理。");return
        }
        if phase == .handshake && state != "Idle" {fail("控制器没有处于空闲状态，已退出连接。");return}
        // Grbl reports Ov periodically, often on the first status before
        // $I. Absence on intermediate lines is normal and retains the reading.
        var hasOv=false
        for field in fields.dropFirst() where field.hasPrefix("Ov:") {
            let parts=field.dropFirst(3).split(separator:",",omittingEmptySubsequences:false)
            guard !hasOv,parts.count==3,parts.allSatisfy({Int($0) != nil}),let value=Int(parts[2]) else {
                fail("主轴倍率 Ov 格式异常，无法确认笔控状态。");return
            }
            hasOv=true;spindleOverride=value
            if armed && profile.mode == .servo && value != 100 {
                fail("检测到主轴倍率改变，舵机抬落笔参数已失效。");return
            }
        }
        let inputs=fields.filter{$0.hasPrefix("Pn:")}
        let pins=inputs.first.map{String($0.dropFirst(3))} ?? ""
        guard inputs.count<=1,inputs.isEmpty || (!pins.isEmpty && pins.allSatisfy({$0.isASCII && $0.isUppercase})) else {
            fail("控制器输入状态异常。");return
        }
        if pins != inputPins {inputPins=pins}
        if handshake == .query {
            firstPins=pins;handshake = .version;send("$I\n");return
        }
        if (handshake == .position || handshake == .done) && isBtWriter && firstPins != pins {
            fail("BtWriter 限位信号发生变化，请检查设备后重新连接。");return
        }
        if (armed || xyOnly) && pins != (noSwitchSession ? "XY":"") {
            fail("限位或控制输入发生变化，已停止。请检查设备。");return
        }
        guard handshake == .position || handshake == .done else{return}
        var m:XYZ?,w:XYZ?
        for f in fields.dropFirst() {
            if f.hasPrefix("MPos:") {m=coords(f.dropFirst(5))}
            if f.hasPrefix("WPos:") {w=coords(f.dropFirst(5))}
            if f.hasPrefix("WCO:") {offset=coords(f.dropFirst(4))}
        }
        directMachinePosition=m != nil && fields.filter{$0.hasPrefix("MPos:")}.count==1 &&
            !fields.contains(where:{$0.hasPrefix("WPos:")}) &&
            fields.first(where:{$0.hasPrefix("MPos:")})?.dropFirst(5).split(separator:",",omittingEmptySubsequences:false).count==3
        if m==nil,let w,let o=offset {m=XYZ(x:w.x+o.x,y:w.y+o.y,z:w.z+o.z)}
        guard let m else {
            if handshake == .done {fail("控制器缺少有效的机器坐标。")}
            return
        }
        if phase.busy && state=="Jog" && runKind != .jog {fail("检测到外部点动，已停止发送。");return}
        if phase.busy,let issue=envelope.violation(m) {fail(issue);return}
        let previous=position
        if phase.busy,let expected=program?.expect,
           (runKind == .frame || runKind == .locate || runKind == .returnA || runKind == .firstInk),
           abs(m.z-expected.z)>stationaryTolerance {
            fail("平面移动时笔高发生变化，已停止。请检查设备并重新对纸、测笔。");return
        }
        if let step=jogCheck,let target=program?.expect,
           !step.onAxis(m,target,stationary:stationaryTolerance) {
            fail("点动时其他轴发生变化，已停止。请检查笔高、方向和接线。");return
        }
        if runKind == .setupLift,let target=program?.expect {
            guard directMachinePosition,abs(m.x-target.x)<=stationaryTolerance,abs(m.y-target.y)<=stationaryTolerance,
                  m.z>=target.z-stationaryTolerance,m.z<=stationaryTolerance,
                  sent>=2 || abs(m.z)<=stationaryTolerance,
                  sent<=2 || abs(m.z-target.z)<=stationaryTolerance else {
                fail("装笔上抬时位置异常，已中止。请检查笔架和上方行程。");return
            }
        }
        if runKind == .write,profile.jinqian==true,let anchor=origin,let job=program,let lastLift=job.finalStrokeAt.last {
            let dz=m.z-anchor.z
            let allowedDrop=job.maxDrop ?? effectiveDrop
            let startOK=sent>2 || (job.continuous ? abs(dz)<=stationaryTolerance : m.near(anchor,tol:stationaryTolerance))
            let endOK=job.continuous ? (state != "Idle" || abs(dz)<=stationaryTolerance) : (sent<=lastLift || abs(dz)<=stationaryTolerance)
            guard dz >= -stationaryTolerance,dz<=allowedDrop+stationaryTolerance,startOK,endOK else {
                fail("书写时的笔高或首末位置不符，已停止。请现场检查。");return
            }
        }
        if runKind?.isProof==true,let job=program,
           !job.onProofPath(m,after:verifiedPenLine,through:sent,tolerance:stationaryTolerance) {
            fail("两横试写偏离当前线段，已停止。请检查纸笔。");return
        }
        if runKind == .test || runKind == .height,profile.jinqian==true,let up=program?.expect {
            let allowedDrop=program?.maxDrop ?? measuringDrop ?? effectiveDrop
            guard abs(m.x-up.x)<=stationaryTolerance,abs(m.y-up.y)<=stationaryTolerance,
                  m.z>=up.z-stationaryTolerance,m.z<=up.z+allowedDrop+stationaryTolerance else {
                fail("抬落笔测试超出已确认的 Z 轴范围或检测到平面移动。");return
            }
        }
        if m != position {
            // Grbl synchronizes the entire planner before acknowledging G4
            // and spindle changes. A normal A4 border can take over 40 s.
            // Only fresh motion extends the progress deadline, never a stream
            // of identical Run reports, an Idle, or a stray status while held.
            if (phase == .send || phase == .finish) && (state=="Run" || state=="Jog") {
                if let step=jogCheck,let target=program?.expect {
                    let distance=step.distance(m,target)
                    if distance<step.remaining {step.remaining=distance;lastProgress=stamp}
                } else {lastProgress=stamp}
            }
            position=m
        }
        if handshake == .position {
            handshake = .done;phase = .ready
            let board=isBtWriter ? "BtWriter":"GRBL"
            note(simulated ? "已连接虚拟设备，不会打开串口。":"已识别 \(board) \(version)，尚未授权运动。")
            return
        }
        if phase == .ready {
            if state != "Idle" {fail("检测到外部操作，已退出控制。");return}
            let atHover = hoveredPosition?.near(m,tol:stationaryTolerance) == true &&
                (origin.map { abs(m.z-$0.z)<=stationaryTolerance } ?? true)
            if waitingAtEnd,endPosition?.near(m,tol:stationaryTolerance) != true {
                allowManual(false);note("末笔位置发生变化，已锁定移动。请检查纸笔并重新对纸。")
            } else if !atHover,(origin != nil || checkedLift),let previous,!previous.near(m,tol:stationaryTolerance) {
                invalidate();note("检测到意外坐标变化，请重新对纸并测试抬落笔。")
            } else if checkedLift && !validLift(at:m) {
                invalidate();note("抬笔高度已改变，请重新对纸并测试抬落笔。")
            } else if !waitingAtEnd,!atHover,let origin,!checkingB,!origin.near(m) {
                invalidate();note("检测到坐标变化，请重新记录原点。")
            }
            return
        }
        guard ["Idle","Run","Jog","Hold:0","Hold:1","Hold"].contains(state) else {fail("未识别的运动状态 \(state)");return}
        if state.hasPrefix("Hold") {
            jogCheck?.cancel()
            if phase == .resuming {return}
            if state == "Hold:0" || state=="Hold" {
                if phase != .hold {phase = .hold;note("控制器已暂停。继续前请确认笔尖没有积墨。")}
            } else if phase != .pausing {phase = .pausing;expiry=stamp+12}
            return
        }
        if phase == .hold {fail("检测到外部恢复，为避免重复下发已停止。");return}
        if phase == .resuming {
            phase = .send;lastProgress=stamp;note("继续发送。")
            if sent==acknowledged {next()}
            return
        }
        if let target=pendingPenStop {
            // A heartbeat from before "ok" does not prove the new height.
            guard requestedStatus,penProbeLine==sent else {requestPenCheck();return}
            penProbeLine=nil
            guard state=="Idle" else{
                if timedWriting {requestPenCheck(retry:true)} else {checkHandProofSoon()}
                return
            }
            // At 80 steps/mm the XY endpoint of a stroke can be rounded
            // by half a step. Do not relax the verified lift height.
            let xyTolerance=runKind == .write && sent>2 ? 0.010:stationaryTolerance
            guard m.near(target,tol:xyTolerance),abs(m.z-target.z)<=stationaryTolerance else {
                fail("试笔未到达预期高度，已停止。请检查 Z 方向、行程与笔架。");return
            }
            verifiedPenLine=sent
            if !timedWriting || sent<=2 || sent==program?.finalStrokeAt.last {record("已确认 "+m.description+" mm")}
            next();return
        }
        if phase == .finish {
            if let step=jogCheck {observeJog(step,state:state,point:m);return}
            if runKind?.isProof==true || runKind == .height || runKind == .setupLift || (profile.jinqian==true &&
                (runKind == .write || runKind == .test || runKind == .returnA || runKind == .firstInk)) {
                guard requestedStatus else{return}
                if let expected=program?.expect,state=="Idle",
                   (!m.near(expected,tol:0.010) || abs(m.z-expected.z)>stationaryTolerance) {
                    fail("收尾时位置与预期不符，请检查笔尖和纸面。");return
                }
            }
            if state == "Idle" {idleChecks+=1} else {idleChecks=0}
            if idleChecks>=2 {completed(m)} else {checkHandProofSoon()}
        }
    }
    func capture(_ ref:ReferencePair = .corner(210),size:Pt=Pt(210,297)) {
        guard idle,armed,!checkingB,!waitingAtEnd,probedDrop==nil,let position,abs(position.x)<10000,abs(position.y)<10000,ref.checked(size) else{return}
        realign();origin=position
        registration=PaperRegistration(refs:ref,size:size)
        note("已记住\(ref.name)。同一格位可沿用，位置仅在本次连接有效。")
    }
    // Higher rates are opt-in for coarse alignment only. The device must
    // actually report both rate limits. Never write a setting to the firmware.
    func xyJogRates(for distance:Double)->[Int] {
        if !checkingB && abs(distance)==2 && jinqianActive {return xyOnly ? [400,5000]:Motion.xyJogRates+[5000]}
        guard !xyOnly,!checkingB,abs(distance)>=1 else{return [400]}
        let hardware=simulated ? 1200:min(limits[110] ?? 0,limits[111] ?? 0)
        let ceiling=min(profile.travelFeed,hardware)
        return Motion.xyJogRates.filter{$0==400 || Double($0)<=ceiling}
    }
    func jog(_ axis:String,_ delta:Double,xyRate:Int=400) {
        let began=stamp
        let fine=[0.1,0.5,1].contains(abs(delta)) && xyRate==400
        let xyStep=xyOnly && (axis=="X" || axis=="Y") && (fine || (jinqianActive && abs(delta)==2))
        guard !waitingAtEnd,probedDrop==nil,(armed || xyStep),idle,let current=position,xyJogRates(for:delta).contains(xyRate),
              var job=Motion.jog(axis:axis,delta:delta,xyRate:xyRate,jinqian:jinqianActive) else{return}
        var destination=current
        let step=(delta*1000).rounded()/1000
        switch axis {
        case "X":destination.x+=step
        case "Y":destination.y+=step
        case "Z":guard profile.mode == .z else{return};destination.z+=step
        default:return
        }
        if let issue=envelope.violation(destination) {note(issue);return}
        if checkingB {
            guard axis != "Z",let o=origin,let m=position else{return}
            let d=profile.map(registration.project(registration.refs.b))
            let moved=Pt(m.x-o.x+(axis=="X" ? delta:0),m.y-o.y+(axis=="Y" ? delta:0))
            guard moved.dist(d)<=15,abs(moved.x)<=profile.maxX,abs(moved.y)<=profile.maxY else{note("右端只允许小幅微调。建议摆正纸张后再对纸。");return}
        } else if axis=="Z" {invalidate()}
        else {realign()}
        job.expect=destination
        start(job,jog:JogCheck(axis:axis,step:step,xyRate:xyRate,limits:limits,simulated:simulated,began:began))
    }
    func nudgePaper(_ p:Pt,xyRate:Int=400) {
        guard (p.x==0) != (p.y==0),p.x.isFinite,p.y.isFinite else{return}
        var mapping=(xyOnly && jinqianActive) ? MachineProfile.jinqianSettings:profile
        if xyOnly {mapping.orientation=trialOrientation}
        let q=mapping.map(p)
        if abs(q.x)>0 {jog("X",q.x>0 ? abs(p.x+p.y):(-abs(p.x+p.y)),xyRate:xyRate)}
        else if abs(q.y)>0 {jog("Y",q.y>0 ? abs(p.x+p.y):(-abs(p.x+p.y)),xyRate:xyRate)}
    }
    func goToB() {
        guard armed,idle,!waitingAtEnd,probedDrop==nil,atOrigin,!checkingB,let o=origin,profileIssue==nil else{return}
        let d=profile.map(registration.project(registration.refs.b))
        guard abs(d.x)<=profile.maxX,abs(d.y)<=profile.maxY else{note("对纸基线超过行程。");return}
        let dest=XYZ(x:o.x+d.x,y:o.y+d.y,z:o.z)
        if let issue=envelope.violation(dest) {note(issue);return}
        checkingB=true;framed=nil
        start(.init(kind:.locate,lines:["G21 G90 G94","G53 G1 X\(fixed(dest.x)) Y\(fixed(dest.y)) F\(fixed(min(1200,profile.travelFeed)))","G4 P0.02"],expect:dest))
    }
    func acceptB(scaleContent:Bool,skip:Bool=false) {
        guard armed,idle,checkingB,let o=origin,let m=position else{return}
        if let issue=envelope.violation(o) ?? envelope.violation(m) {note(issue);return}
        if !skip {
            do { registration=try registration.corrected(from:o,to:m,profile:profile,scaleContent:scaleContent) }
            catch {note(error.localizedDescription);return}
        }
        start(.init(kind:.returnA,lines:["G21 G90 G94","G53 G1 X\(fixed(o.x)) Y\(fixed(o.y)) F\(fixed(min(1200,profile.travelFeed)))","G4 P0.02"],expect:o))
    }
    func reason(_ kind:RunKind,plan:PagePlan)->String? {
        guard idle else{return "请先连接处于空闲状态的控制器。"}
        if !armed {return "请先确认可在现场安全操作。"}
        if let reason=profileIssue {return reason}
        if checkingB {return "请先结束右端核对。"}
        if waitingAtEnd {return "已停在末笔，请确认笔尖离纸后再回 A 点。"}
        guard let origin,atOrigin else{return "请将抬起的笔尖对准参考点，点「记住这里」。"}
        if probedDrop != nil {return "请先确认或放弃刚才测得的笔高。"}
        if kind == .height {
            guard jinqianActive,plan.emptyForProof,let position,origin.near(position,tol:stationaryTolerance)
            else{return "请先套用金千参数，抬笔并记住 A 点。"}
            return nil
        }
        if kind != .frame,profile.mode == .z,
           let issue=envelope.violation(XYZ(x:origin.x,y:origin.y,z:origin.z+effectiveDrop)) {return issue}
        if kind.isProof {
            guard jinqianActive,origin.near(position ?? .zero,tol:stationaryTolerance),
                  profile.scaleX==1,profile.scaleY==1,plan.emptyForProof,registration.angle==0,registration.scale==1 else {
                return "请确认金千原始比例、废纸和抬笔位。"
            }
            return nil
        }
        if kind == .test {return nil}
        if !validLift(at:origin) {return "请先在同厚度废纸上完成抬落笔测试。"}
        if let issue=profile.blockReason(plan,reg:registration,origin:origin,envelope:envelope) {return issue}
        if kind == .write && (framed == nil || framed != plan.bounds) {return "请先空走本页边界。"}
        return nil
    }
    func run(_ kind:RunKind,plan:PagePlan,parkAtLastStroke:Bool=false) {
        guard kind != .height,kind != .setupLift,!parkAtLastStroke || ((kind == .write || kind == .handProof) && jinqianActive) else{return}
        if let issue=reason(kind,plan:plan){note(issue);return}
        guard let origin else{return}
        do {
            let program=try Motion.build(kind,plan:plan,p:profile,origin:origin,reg:registration,envelope:envelope,penDrop:acceptedDrop,parkAtLastStroke:parkAtLastStroke,tempo:kind == .write ? tempo:.original)
            jobArea=plan.bounds
            if kind == .test || kind.isProof {liftCheck=nil;framed=nil}
            if kind == .frame {framed=nil}
            start(program)
        } catch {note(error.localizedDescription)}
    }
    private func start(_ job:Program,jog:JogCheck?=nil) {
        let limited=xyOnly && job.kind == .jog && jog != nil && jog?.axis != "Z"
        let setup=job.kind == .setupLift && setupLiftUsed && !armed && !xyOnly && noSwitchSession &&
            jinqianAvailable && directMachinePosition && position?.z==0 && origin==nil
        guard idle,armed || limited || setup,(job.kind == .jog)==(jog != nil) else{return}
        queryGeneration &+= 1
        jogCheck=jog;verifiedPenLine=0;penProbeLine=nil
        inhibited=ProcessInfo.processInfo.beginActivity(options:[.userInitiated,.idleSystemSleepDisabled],reason:"落笔 · 当前页面")
        program=job;runKind=job.kind;lastOK=nil
        count=job.lines.count;acknowledged=0;sent=0;phase = .send;lastProgress=stamp;motionStarted=lastProgress
        note(job.kind.rawValue+" · \(count) 条指令")
        next()
    }
    private func next() {
        guard phase == .send,let job=program,sent==acknowledged else{return}
        if pendingPenStop != nil {requestPenCheck();return}
        if sent>=job.lines.count {
            phase = .finish;lastProgress=stamp
            idleChecks=0;note("指令已接收，等待控制器停稳…")
            if let step=jogCheck {scheduleProbe(step,after:step.seconds)}
            else {probe()}
            return
        }
        if verifiedPenLine==sent {legStarted=stamp}
        let line=job.lines[sent]
        if sent<4 || sent==job.lines.count-1 {record("→ "+line)}
        sent+=1
        let step=jogCheck
        if send(line+"\n"),let step {step.sentAt=step.ackAt ?? stamp}
    }
    private func completed(_ actual:XYZ) {
        if let expected=program?.expect {
            guard actual.near(expected) else {fail("停稳后坐标与目标位置不符，已终止。");return}
            if runKind != .jog && abs(actual.z-expected.z)>stationaryTolerance {
                fail("停稳后笔高与记录不符，请检查设备并重新测笔。");return
            }
        }
        if runKind == .setupLift {noSwitchSession=false}
        if runKind == .firstInk {hoveredPosition=actual}
        if runKind == .returnA || runKind == .frame || runKind == .write || runKind == .jog {hoveredPosition=nil}
        if runKind == .returnA {checkingB=false;forgetEnd()}
        if runKind == .height {
            guard let candidate=measuringDrop,let anchor=origin,anchor.near(actual,tol:stationaryTolerance) else{
                fail("测笔返回位置不符，请检查笔架。");return
            }
            probedDrop=candidate;measuringDrop=nil
        }
        if runKind == .test,let port {liftCheck=LiftCheck(port:ObjectIdentifier(port),profile:profile,z:actual.z,drop:effectiveDrop)}
        if runKind == .frame {framed=jobArea}
        if runKind == .write || runKind == .handProof {
            framed=nil
            if program?.parkAtLastStroke==true {
                endPosition=actual;parkedAt=stamp;parkedProof=runKind == .handProof;waitingAtEnd=true
            }
        }
        lastOK=runKind
        var result=(simulated ? "模拟":"")+(runKind?.rawValue ?? "任务")+"完成，控制器已空闲。"
        if runKind == .setupLift {result="已上行 0.5 mm，主板报告 Z −0.5。请亲眼检查笔尖是否持续离纸。"}
        else if waitingAtEnd {result="已在末笔请求抬笔，控制器已空闲。请确认笔尖离纸且不回落。"}
        else if !simulated && jinqianActive && (runKind == .write || runKind == .test || runKind == .height || runKind?.isProof==true) {
            result="控制器已回到记录位置。请检查笔尖是否确实离纸。"
        }
        if let kind=runKind,kind == .write || kind == .handProof || kind == .height {
            record((simulated ? "模拟 · ":"")+kind.rawValue+" · "+decimal(max(0,stamp-motionStarted),2)+" 秒 · "+String(acknowledged)+" 条应答 · "+paperOrientation.rawValue)
        }
        let timing=jogCheck
        clearJog();releaseActivity();program=nil;runKind=nil;phase = .ready;note(result)
        if let timing,let sent=timing.sentAt,let ack=timing.ackAt {
            func elapsed(_ t:Double)->String {decimal(max(0,t-timing.began)*1000,1)}
            record("\(simulated ? "模拟":"")\(timing.axis) 点动 · 发出 \(elapsed(sent)) · 收到 ok \(elapsed(ack)) · 确认停稳 \(elapsed(stamp)) ms")
        }
    }
    func togglePause() {
        if phase == .send || phase == .finish {
            queryGeneration &+= 1
            jogCheck?.cancel();phase = .pausing;expiry=stamp+12;note("已请求暂停…")
            if send("!"){probe()}
        } else if phase == .hold {
            phase = .resuming;expiry=stamp+12
            if send("~"){probe()}
        }
    }

    // MARK: - Streamlined single-page console controls (zero modal barriers)

    func autoArmStreamlined(orientation: PaperOrientation, allowFromParked: Bool = false) {
        guard !phase.busy, (allowFromParked || !waitingAtEnd), phase == .ready, priorStatus == "Idle", position != nil else { return }
        if jinqianAvailable {
            var p = MachineProfile.jinqianSettings
            p.orientation = orientation
            profile = p
            noSwitchSession = true
            xyOnly = false
            trialJinqian = false
            trialOrientation = .normal
            armed = true
            tempo = .fast
            if let key = profileKey, let data = try? JSONEncoder().encode(profile) {
                settings.set(data, forKey: key)
            }
            note("已自动就绪 · 金千写字机（" + orientation.rawValue + "）")
        } else if simulated {
            var p = MachineProfile.demo
            p.orientation = orientation
            profile = p
            armed = true
            note("模拟设备已就绪")
        } else if profileIssue == nil && (inputPins.isEmpty || needsXYConfirmation) {
            noSwitchSession = needsXYConfirmation
            armed = true
            note("设备已就绪")
        }
    }

    func updateOrientationStreamlined(_ orientation: PaperOrientation) {
        guard idle, !phase.busy else { return }
        profile.orientation = orientation
        if let key = profileKey, let data = try? JSONEncoder().encode(profile) {
            settings.set(data, forKey: key)
        }
        note("纸面朝向已切换为：" + orientation.rawValue)
    }

    @discardableResult
    func setZeroHere(_ ref: ReferencePair, size: Pt, orientation: PaperOrientation? = nil) -> Bool {
        guard connected, let pos = position else {
            note("请先连接写字机并等待坐标同步。")
            return false
        }
        guard !phase.busy else {
            note("设备正在运行（\(phase.rawValue)），请停稳后再设为零点。")
            return false
        }
        guard !checkingB else {
            note("正在核对右端 B 点，请先完成或取消后再设为零点。")
            return false
        }
        guard phase == .ready && priorStatus == "Idle" else {
            note("控制器当前未处于空闲状态（\(priorStatus.isEmpty ? phase.rawValue : priorStatus)），请稍候重试。")
            return false
        }
        let age = stamp - lastStatus
        if age >= 4.5 {
            probe()
            note("控制器状态较久未刷新，正在重新同步坐标，请再点一次。")
            return false
        }
        if age >= 1.5 {
            probe()
        }
        if !armed {
            autoArmStreamlined(orientation: orientation ?? profile.orientation, allowFromParked: true)
            guard armed else {
                note(profileIssue ?? jinqianIssue ?? "设备尚未就绪，请检查连接与参数后再设为零点。")
                return false
            }
        }
        guard abs(pos.x) < 10000, abs(pos.y) < 10000 else {
            note("当前机器坐标异常，无法设为零点。")
            return false
        }
        guard ref.checked(size) else {
            note("所选参照点超出纸张有效范围，请重新点选参照点。")
            return false
        }
        hoveredPosition = nil
        forgetEnd()
        framed = nil
        origin = pos
        registration = PaperRegistration(refs: ref, size: size)
        zeroRevision &+= 1
        note("已设为零点（A 点 + Z 零点） · " + pos.description)
        return true
    }

    func streamlinedJog(_ axis: String, _ delta: Double, xyRate: Int = 1200) {
        let began = stamp
        guard armed, idle, !checkingB, let current = position else { return }
        let isZ = axis == "Z"
        let zRate = 600
        let appliedXYRate: Int
        if isZ {
            appliedXYRate = 400
        } else if jinqianActive && abs(delta) >= 2 && abs(delta) <= 10 && xyRate == 5000 {
            appliedXYRate = 5000
        } else if Motion.xyJogRates.contains(xyRate) {
            appliedXYRate = xyRate
        } else {
            appliedXYRate = 400
        }
        guard var job = Motion.jog(axis: axis, delta: delta, xyRate: appliedXYRate, jinqian: jinqianActive, zRate: zRate) else { return }
        var destination = current
        let step = (delta * 1000).rounded() / 1000
        switch axis {
        case "X": destination.x += step
        case "Y": destination.y += step
        case "Z":
            guard profile.mode == .z else { return }
            destination.z += step
        default: return
        }
        if let issue = envelope.violation(destination) { note(issue); return }
        let hadOrigin = origin != nil
        forgetEnd()
        if isZ {
            invalidate()
            if hadOrigin { note("已微调 Z，请重新点「设为零点」。") }
        } else {
            realign()
        }
        job.expect = destination
        start(job, jog: JogCheck(axis: axis, step: step, xyRate: appliedXYRate, limits: limits, simulated: simulated, began: began, zRate: zRate))
    }

    func streamlinedNudgePaper(_ p: Pt, xyRate: Int = 1200) {
        guard (p.x == 0) != (p.y == 0), p.x.isFinite, p.y.isFinite else { return }
        let q = profile.map(p)
        let mag = abs(p.x + p.y)
        if abs(q.x) > 0 {
            streamlinedJog("X", q.x > 0 ? mag : -mag, xyRate: xyRate)
        } else if abs(q.y) > 0 {
            streamlinedJog("Y", q.y > 0 ? mag : -mag, xyRate: xyRate)
        }
    }

    func quickTestDrop(_ drop: Double) {
        guard idle, armed, !checkingB, let pos = position, profile.mode == .z else { return }
        if waitingAtEnd {
            if let origin, abs(pos.z - origin.z) > stationaryTolerance {
                note("当前 Z 高度与零点不一致，请先确认笔尖已抬起并重设零点。")
                return
            }
            forgetEnd()
        }
        let clampedDrop = drop.clamped(0.5, 8.0)
        do {
            let cf: CustomFeeds? = profile.jinqian == true ? CustomFeeds(write: 3000, travel: 4200, down: 1200, up: 2400) : nil
            let job = try Motion.build(
                .test,
                plan: PagePlan(),
                p: profile,
                origin: pos,
                envelope: envelope,
                penDrop: profile.jinqian == true ? clampedDrop : nil,
                customFeeds: cf,
                continuous: profile.jinqian == true
            )
            start(job)
        } catch {
            note(error.localizedDescription)
        }
    }

    func quickFrame(plan: PagePlan) {
        guard idle, armed, !checkingB, !waitingAtEnd, let origin,
              let pos = position, abs(pos.z - origin.z) <= stationaryTolerance else { return }
        do {
            let job = try Motion.build(
                .frame,
                plan: plan,
                p: profile,
                origin: origin,
                reg: registration,
                envelope: envelope
            )
            hoveredPosition = nil
            jobArea = plan.bounds
            framed = nil
            start(job)
        } catch {
            note(error.localizedDescription)
        }
    }

    func quickWrite(plan: PagePlan, drop: Double, feeds: CustomFeeds, tempo: WritingTempo, parkAtLastStroke: Bool) {
        guard idle, armed, !checkingB, let origin, let pos = position else { return }
        if waitingAtEnd {
            guard abs(pos.z - origin.z) <= stationaryTolerance else {
                note("当前 Z 高度与零点不一致，请先确认笔尖已抬起并重设零点。")
                return
            }
            forgetEnd()
        }
        if let issue = profile.blockReason(plan, reg: registration, origin: origin, envelope: envelope) {
            note(issue)
            return
        }
        let clampedDrop = drop.clamped(0.5, 8.0)
        do {
            let job = try Motion.build(
                .write,
                plan: plan,
                p: profile,
                origin: origin,
                reg: registration,
                envelope: envelope,
                penDrop: profile.jinqian == true ? clampedDrop : nil,
                parkAtLastStroke: parkAtLastStroke && jinqianActive,
                tempo: jinqianActive ? tempo : .original,
                customFeeds: jinqianActive ? feeds : nil,
                continuous: jinqianActive
            )
            hoveredPosition = nil
            jobArea = plan.bounds
            framed = nil
            start(job)
        } catch {
            note(error.localizedDescription)
        }
    }

    func quickReturnA() {
        guard idle, armed, !checkingB, let origin, let pos = position,
              abs(pos.z - origin.z) <= stationaryTolerance else { return }
        if let issue = envelope.violation(origin) { note(issue); return }
        hoveredPosition = nil
        forgetEnd()
        let xy = "G53 G1 X" + fixed(origin.x) + " Y" + fixed(origin.y) + " F1800"
        start(Program(kind: .returnA, lines: ["G21 G90 G94", xy, "G4 P0.02"], expect: origin))
    }

    func quickHoverFirstStroke(plan: PagePlan) {
        guard idle, armed, !checkingB, let origin, let pos = position,
              abs(pos.z - origin.z) <= stationaryTolerance,
              let first = plan.strokes.first?.first else { return }
        let q = profile.map(registration.project(first))
        guard abs(q.x) <= profile.maxX + 0.0001, abs(q.y) <= profile.maxY + 0.0001 else {
            note("第一笔位置超出机器行程，请检查对纸位置和纸面朝向。")
            return
        }
        let target = XYZ(x: origin.x + q.x, y: origin.y + q.y, z: origin.z)
        if let issue = envelope.violation(target) { note(issue); return }
        forgetEnd()
        let xy = "G53 G1 X" + fixed(target.x) + " Y" + fixed(target.y) + " F1800"
        start(Program(kind: .firstInk, lines: ["G21 G90 G94", xy, "G4 P0.02"], expect: target))
    }

    /// Explicit user-triggered $X unlock followed by a clean reconnect.
    /// Never invoked automatically.
    func unlockAlarmAndConnect(path: String, baud: Int) {
        guard !phase.busy, SerialPort.devices().contains(path) else {
            note("未找到所选串口，无法解除报警。")
            return
        }
        alarmBlocked = false
        note("正在发送 $X 解除报警并重连…")
        let temp = SerialPort(path, baud: baud)
        var finished = false
        func done(_ ok: Bool) {
            guard !finished else { return }
            finished = true
            temp.onLine = nil
            temp.onFailure = nil
            temp.close()
            if ok {
                connect(path: path, baud: baud)
            } else {
                alarmBlocked = true
                note("解除报警超时或失败，请检查设备后重试。")
            }
        }
        temp.onFailure = { _ in done(false) }
        temp.onLine = { line in
            if line == "ok" {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { done(true) }
            } else if line.hasPrefix("error:") || line.hasPrefix("ALARM:") {
                done(false)
            }
        }
        do {
            try temp.start()
        } catch {
            note("无法打开串口：" + error.localizedDescription)
            alarmBlocked = true
            return
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.8) {
            guard !finished else { return }
            do { try temp.send("$X\n") } catch { done(false); return }
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                guard !finished else { return }
                done(false)
            }
        }
    }
}
