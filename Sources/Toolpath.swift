import Foundation

enum LiftType:String,Codable,CaseIterable {
    case unset="待确认", z="Z 轴步进",servo="舵机 M3 S"
}
struct XYZ:Equatable {
    var x,y,z:Double
    static var zero:Self{.init(x:0,y:0,z:0)}
    func near(_ b:XYZ,tol:Double=0.08)->Bool {
        abs(x-b.x)<=tol && abs(y-b.y)<=tol && abs(z-b.z)<=tol
    }
    var description:String { "X \(decimal(x,3))   Y \(decimal(y,3))   Z \(decimal(z,3))" }
}
// One choice in paper space. A vertical reflection is encoded as a half
// turn plus a horizontal reflection. Components are never applied twice.
enum PaperOrientation:String,CaseIterable {
    case normal="原方向",turn="旋转 180°",flipX="左右翻转",flipY="上下翻转"
    init(turned:Bool,mirrored:Bool) {
        self=mirrored ? (turned ? .flipY:.flipX) : (turned ? .turn:.normal)
    }
    var turned:Bool {self == .turn || self == .flipY}
    var mirrored:Bool {self == .flipX || self == .flipY}
    func transform(_ v:Pt)->Pt {
        switch self {
        case .normal:return v
        case .turn:return Pt(-v.x,-v.y)
        case .flipX:return Pt(-v.x,v.y)
        case .flipY:return Pt(v.x,-v.y)
        }
    }
}
struct MachineProfile:Codable,Equatable {
    var mode:LiftType = .unset
    var maxX=210.0, maxY=297.0
    var invertX=false, invertY=true, swap=false
    // Missing in older profiles. Only transform relative paper vectors
    // around A. Leave machine frame, Z, and firmware masks untouched.
    var rotated180:Bool?
    var mirrored:Bool?
    var orientation:PaperOrientation {
        get {PaperOrientation(turned:rotated180==true,mirrored:mirrored==true)}
        set {rotated180=newValue.turned;mirrored=newValue.mirrored ? true:nil}
    }
    func orient(_ q:Pt)->Pt {orientation.transform(q)}
    var scaleX=1.0,scaleY=1.0
    var zDrop=0.0, zFeed=300.0
    var servoUp=0.0,servoDown=0.0
    var writeFeed=1800.0, travelFeed=3000.0
    var waitMS=65.0
    // Missing in older, saved device records. This is a preference, never
    // proof of device identity or a grant to start moving after reconnect.
    var jinqian:Bool?
    static var jinqianSettings:Self {
        var p=Self()
        p.jinqian=true;p.mode = .z;p.zDrop=5;p.zFeed=8000;p.waitMS=0
        p.writeFeed=5000;p.travelFeed=3000
        p.swap=false;p.invertX=false;p.invertY=true
        return p
    }
    static var demo:Self { var p=Self();p.mode = .z;p.zDrop = -0.8;return p }
    var validation:String? {
        guard (5...1000).contains(maxX),(5...1000).contains(maxY) else{return "请核对从纸张原点起算的可用行程。"}
        if jinqian==true {
            guard mode == .z,zDrop==5,zFeed==8000,waitMS==0,writeFeed==5000,travelFeed==3000,
                  !swap,!invertX,invertY else {return "金千参数已改变，请重新套用或改用普通参数。"}
        }
        guard (60...6000).contains(writeFeed),(60...9000).contains(travelFeed),
              (30...(jinqian==true ? 8000.0:1200.0)).contains(zFeed),(0...2000).contains(waitMS) else {return "速度或抬落笔等待时间超出允许范围。"}
        if !(0.95...1.05).contains(scaleX) || !(0.95...1.05).contains(scaleY) {return "轴比例修正应在 ±5% 以内。"}
        switch mode {
        case .unset:return "请先核对写字机的抬笔方式。"
        case .z:
            guard (0.05...8.0).contains(abs(zDrop)) else {return "填写从抬笔位到纸面的 Z 位移，需带正确方向，绝对值 0.05–8 mm。"}
        case .servo:
            guard (0...1000).contains(servoUp),(0...1000).contains(servoDown),fixed(servoUp) != fixed(servoDown) else {return "请使用厂家指定的抬笔、落笔 S 值，两者需要不同。"}
        }
        return nil
    }
    var liftSeconds:Double {
        let motion = mode == .servo ? 0:abs(mode == .unset ? -0.8:zDrop)*60/max(zFeed,30)
        return motion+waitMS/1000.0
    }
    func map(_ p:Pt)-> Pt {
        let q=orient(p)
        let a=swap ? Pt(q.y,q.x):q
        return Pt(a.x*(invertX ? -1:1)*scaleX,a.y*(invertY ? -1:1)*scaleY)
    }
    func servoIssue(_ settings:[Int:Double])->String? {
        guard mode == .servo else{return nil}
        guard let high=settings[30],let low=settings[31],high.isFinite,low.isFinite,low>=0,high>low else {
            return "请核对控制器的 $30 / $31。未确认有效 PWM 范围，无法安全区分抬笔和落笔。"
        }
        // Match the values transmitted on the wire. A zero S value turns PWM
        // off. Stock Grbl maps the remaining range onto 1...255.
        func level(_ raw:Double)->Int? {
            let n=(raw*1000).rounded()/1000
            if n==0 {return 0}
            guard n>=low,n<=high else{return nil}
            return 1+Int(floor((n-low)/(high-low)*254))
        }
        guard let up=level(servoUp),let down=level(servoDown) else {
            return "抬落笔 S 值超出控制器的 $31–$30 范围（\(decimal(low))–\(decimal(high))，另可用 0）。请核对原机参数。"
        }
        return up==down ? "两项 S 值在标准 GRBL 上对应相同 PWM 输出，请核对原机参数。" : nil
    }
    func blockReason(_ plan:PagePlan, reg:PaperRegistration = .identity, origin:XYZ = .zero,
                     envelope:MachineEnvelope = .init())->String? {
        if let validation {return validation}
        if let w=plan.warnings.first {return w}
        if !plan.missing.isEmpty {return "本页有缺字。请先补字或修改正文。"}
        guard let r=plan.bounds,r.x>=0,r.y>=0 else {return "当前页无有效笔画或存在负坐标。"}
        do {try reg.validate(r,profile:self,origin:origin,envelope:envelope)}
        catch {return error.localizedDescription}
        return nil
    }
}

// Grbl uses negative machine space after homing. The compile-time Z option
// (HOMING_FORCE_SET_ORIGIN) instead selects positive axes via the $23 mask.
// A controller without homing has an arbitrary power-on position. In that
// case we can enforce only user-confirmed travel relative to reference A.
struct MachineEnvelope {
    var settings:[Int:Double]=[:]
    var forceOrigin=false
    var active:Bool {settings[20]==1 || settings[22]==1}
    // The plain initializer also represents offline layout. Only a complete
    // live $$ response can authorize motion, even with soft limits disabled.
    var liveIssue:String? {
        for k in [13,20,22,32] {
            guard let flag=settings[k],flag==0 || flag==1 else {
                return "缺少有效的 $\(k) 设置，无法确认机器状态。请重新连接。"
            }
        }
        if settings[32] != 0 {return "设备启用了激光模式。拒绝运动，不更改主板设置。"}
        for k in 130...132 {
            guard let n=settings[k],n.isFinite,n>0 else{return "未确认 $\(k) 行程，请核对设备并重新连接。"}
        }
        return issue
    }
    var issue:String? {
        for k in [20,22] {
            if let flag=settings[k],flag != 0 && flag != 1 {return "无法确认控制器的 $\(k) 设置。"}
        }
        guard active else{return nil}
        if settings[20]==1 && settings[22]==0 {return "控制器的软限位与归零设置不一致。"}
        for key in 130...132 {
            guard let n=settings[key],n.isFinite,n>0 else{return "请核对控制器报告的 $\(key) 行程。"}
        }
        if forceOrigin {
            guard let mask=settings[23],(0...7).contains(mask),mask.rounded()==mask else{return "未确认控制器的 $23 归零方向。"}
        }
        return nil
    }
    func violation(_ point:XYZ)->String? {
        if let issue {return issue}
        guard active else{return nil}
        let mask=forceOrigin ? Int(settings[23] ?? 0):0
        for (axis,value) in [point.x,point.y,point.z].enumerated() {
            let length=settings[130+axis] ?? 0
            let positive=(mask & (1 << axis)) != 0
            let lower=positive ? 0 : -length,upper=positive ? length:0
            let target=(value*1000).rounded()/1000
            guard target>=lower,target<=upper else {
                let name=["X","Y","Z"][axis]
                return "\(name) 目标超出机器坐标范围 \(decimal(lower)) 至 \(decimal(upper)) mm。请检查对纸位置、轴向和行程。"
            }
        }
        return nil
    }
}
// Optional user-tunable feeds for the streamlined console.
struct CustomFeeds: Equatable {
    var write: Double
    var travel: Double
    var down: Double
    var up: Double
    func clamped() -> CustomFeeds {
        CustomFeeds(
            write: write.clamped(600, 6000),
            travel: travel.clamped(600, 6000),
            down: down.clamped(300, 6000),
            up: up.clamped(300, 8000)
        )
    }
}
// Steady and fluid use identical motion bytes. Fast keeps the same targets
// and pen checks as fluid but requests higher (still bounded) feed rates.
enum WritingTempo:String,CaseIterable {
    case original="原预设",verified="实测",fluid="流畅",fast="快写"
    var measuredFeeds:Bool {self != .original}
    var inkRate:Double {self == .original ? 5000:(self == .fast ? 3000:2400)}
    var travelRate:Double {self == .original ? 3000:(self == .fast ? 4200:3600)}
    var downRate:Double {self == .original ? 8000:(self == .fast ? 4200:3000)}
    var upRate:Double {self == .original ? 8000:(self == .fast ? 6000:4800)}
    var combinesXY:Bool {self == .fluid || self == .fast}
    func vertical(_ up:Bool,_ drop:Double,rateOverride:Double?=nil)->Double {
        let v=(rateOverride ?? (up ? upRate:downRate))/60
        let length=abs(drop)
        let t=length < v*v/8000 ? 2*sqrt(length/8000) : length/v+v/8000
        return t+0.009
    }
    func horizontal(_ length:Double,rateOverride:Double?=nil)->Double {
        let v=(rateOverride ?? travelRate)/60
        return (length < v*v/3000 ? 2*sqrt(length/3000) : length/v+v/3000)+0.007
    }
    func drawing(_ length:Double,segments:Int,rateOverride:Double?=nil)->Double {
        // Lower bound from measured serial ACKs and programmed centreline feed.
        max(length*60/(rateOverride ?? inkRate)+0.016,Double(segments)*0.007)
    }
}
struct Timeline {
    let end:[Double]
    let start:[Double]
    let total:Double
    let anchor:Pt
    let travel:Double
    init(_ plan:PagePlan,_ p:MachineProfile,anchor:Pt = .zero,tempo:WritingTempo = .original,parkAtLastStroke:Bool=false,customFeeds:CustomFeeds?=nil) {
        self.anchor=anchor
        var a=[Double](),b=[Double](),previous=anchor,t=0.0,distance=0.0
        let cf=customFeeds?.clamped()
        let measured=(tempo.measuredFeeds || cf != nil) && p.jinqian==true
        let travelRate=cf?.travel ?? tempo.travelRate
        let inkRate=cf?.write ?? tempo.inkRate
        let downRate=cf?.down ?? tempo.downRate
        let upRate=cf?.up ?? tempo.upRate
        for stroke in plan.strokes {
            guard let f=stroke.first,let l=stroke.last else {continue}
            let gap=previous.dist(f)
            distance+=gap
            if measured {
                t+=tempo.horizontal(gap,rateOverride:travelRate)+tempo.vertical(false,p.zDrop,rateOverride:downRate)
                t+=tempo == .verified ? 0.016:0.008
            } else {t+=gap*60/max(60,p.travelFeed)+p.liftSeconds}
            a.append(t)
            var length=0.0
            for i in 1..<stroke.count {length+=stroke[i-1].dist(stroke[i])}
            if measured {t+=tempo.drawing(length,segments:stroke.count-1,rateOverride:inkRate)}
            else {t+=length*60/max(60,p.writeFeed)}
            b.append(t)
            if measured {
                t+=tempo.vertical(true,p.zDrop,rateOverride:upRate)
                t+=tempo == .verified ? 0.016:0.008
            } else {t+=p.liftSeconds}
            previous=l
        }
        let back=parkAtLastStroke ? 0:previous.dist(anchor)
        travel=distance+back
        end=b;start=a;total=t+back*60/max(60,measured ? travelRate:p.travelFeed)
    }
    func completed(at t:Double)->Int {
        var lo=0,hi=end.count
        while lo<hi {
            let mid=(lo+hi)/2
            if end[mid]<=t {lo=mid+1} else {hi=mid}
        }
        return lo
    }
}
enum RunKind: String {case jog="点动",setupLift="装笔前上抬",locate="右端核对",returnA="回到对纸点",firstInk="移到第一笔",test="抬落笔测试",height="测笔高",proof="两横试写",handProof="手写试样",frame="空走轮廓",write="本页书写"}
extension RunKind {
    var isProof:Bool {self == .proof || self == .handProof}
}
extension PagePlan {
    var emptyForProof:Bool {
        slots.isEmpty && strokes.isEmpty && missing.isEmpty && ranges.isEmpty && fitSizes.isEmpty &&
        warnings.isEmpty && ink == 0 && travel == 0
    }
}
struct Program {
    var kind:RunKind
    var lines:[String]
    var expect:XYZ?
    var finalStrokeAt:[Int]=[]
    // Number of accepted lines -> position that must be observed at rest
    // before releasing the next independent leg of a pen test.
    var penStops:[Int:XYZ]=[:]
    // Additional intermediate points allow the controller to follow a
    // complete stroke between two observations at rest.
    var proofPath:[Int:XYZ]=[:]
    var parkAtLastStroke=false
    // Estimated first query time since the preceding verified stop. These
    // estimates only schedule a read. They can never authorize a motion.
    var queryDelay:[Int:Double]=[:]
    var tempo:WritingTempo = .original
    // When true, the sender streams via ok-pacing without mid-job Idle drains
    // so GRBL's planner keeps the Z stepper energized across $1=25.
    var continuous=false
    var maxDrop:Double?=nil
    func onProofPath(_ point:XYZ,after verified:Int,through sent:Int,tolerance t:Double)->Bool {
        // The first Z stop is the captured A. A parked sample ends elsewhere.
        guard let first=penStops[2],kind.isProof else{return false}
        var a=penStops[verified] ?? first
        guard sent>verified else{return point.near(a,tol:t)}
        for line in (verified+1)...sent {
            let b=proofPath[line] ?? a
            func between(_ n:Double,_ lo:Double,_ hi:Double)->Bool {
                n>=min(lo,hi)-t && n<=max(lo,hi)+t
            }
            if between(point.x,a.x,b.x),between(point.y,a.y,b.y),between(point.z,a.z,b.z) {
                let dx=b.x-a.x,dy=b.y-a.y
                let d=hypot(dx,dy)
                // Diagonal travel can be rounded to the nearest motor step.
                if d==0 || abs((point.x-a.x)*dy-(point.y-a.y)*dx)<=0.025*d {return true}
            }
            a=b
        }
        return false
    }
}
func fixed(_ v:Double) -> String {
    // A fixed decimal separator is essential even with a comma-based system locale.
    let value=Int((v*1000).rounded())
    if value==0 {return "0"}
    let a=abs(value), m=a%1000
    var out=(value<0 ? "-":"")+String(a/1000)
    if m != 0 {out += "."+(m<10 ? "00":m<100 ? "0":"")+String(m)}
    return out
}
enum Motion {
    // Fixed relative machine coordinates, X right, Y up. The same points
    // supply the in-app preview. No document or background layer is read.
    static let handSample:[[Pt]]=[
        [Pt(-1.700,1.125),Pt(-1.450,1.100),Pt(-0.575,1.225),Pt(0.550,1.400),Pt(1.250,1.500),Pt(1.625,1.450)],
        [Pt(-3,-1.475),Pt(-2.725,-1.500),Pt(-1.800,-1.350),Pt(-0.600,-1.200),
         Pt(0.700,-1.100),Pt(1.825,-1.075),Pt(2.675,-1.125),Pt(3,-1.225)]
    ]
    static let heightChoices=[5.0,5.5,6.0,6.2]
    static let xyJogRates=[400,800,1200]
    static func jogFeed(axis:String,xyRate:Int)->Int {axis=="Z" ? 100:xyRate}
    static func jog(axis:String,delta:Double,xyRate:Int=400,jinqian:Bool=false,zRate:Int=100)->Program? {
        if axis=="Z" {
            guard zRate>=100,zRate<=1200,abs(delta)>=0.05,abs(delta)<=2.0 else {return nil}
            return .init(kind:.jog,lines:["$J=G91 G21 Z\(fixed(delta)) F\(zRate)"],expect:nil)
        }
        let fast=jinqian && xyRate==5000 && abs(delta)>=2 && abs(delta)<=10
        guard xyJogRates.contains(xyRate) || fast,xyRate==400 || abs(delta)>=1,
              ["X","Y"].contains(axis),abs(delta)>=0.05,
              abs(delta)<=10 else {return nil}
        return .init(kind:.jog,lines:["$J=G91 G21 \(axis)\(fixed(delta)) F\(jogFeed(axis:axis,xyRate:xyRate))"],expect:nil)
    }
    static func build(_ kind:RunKind,plan:PagePlan,p:MachineProfile,origin:XYZ,reg:PaperRegistration = .identity,
                      envelope:MachineEnvelope = .init(),penDrop:Double?=nil,parkAtLastStroke:Bool=false,
                      tempo:WritingTempo = .original,customFeeds:CustomFeeds?=nil,continuous:Bool=false)throws->Program {
        let cf=customFeeds?.clamped()
        guard !(tempo.measuredFeeds || cf != nil) || (p.jinqian==true && (kind == .write || (kind == .test && cf != nil))) else{throw LuobiError("当前速度档仅用于金千正式书写。")}
        guard !parkAtLastStroke || ((kind == .write || kind == .handProof) && p.jinqian==true) else{throw LuobiError("末笔停留仅用于金千书写与手写试样。")}
        if let error=p.validation {throw LuobiError(error)}
        guard [origin.x,origin.y,origin.z].allSatisfy({$0.isFinite && abs($0)<100000}) else {throw LuobiError("机器坐标不可用。")}
        if let error=envelope.violation(origin) {throw LuobiError(error)}
        if let penDrop {
            if cf != nil {
                guard p.jinqian==true,(0.5...8.0).contains(penDrop) else{throw LuobiError("试落行程需在 0.5–8.0 mm 之间。")}
            } else {
                guard p.jinqian==true,heightChoices.contains(penDrop) else{throw LuobiError("试落行程超出已支持的范围。")}
            }
        }
        // Keep the preset immutable. A session value is supplied only by the
        // on-site controller after a probe and an explicit human decision.
        let drop=penDrop ?? p.zDrop
        if kind == .height {
            guard penDrop != nil,plan.emptyForProof else{throw LuobiError("请在废纸上选择测笔行程。")}
        }
        if kind != .frame,p.mode == .z,
           let error=envelope.violation(XYZ(x:origin.x,y:origin.y,z:origin.z+drop)) {throw LuobiError(error)}
        if kind.isProof {
            guard p.jinqian==true,plan.emptyForProof,p.scaleX==1,p.scaleY==1,
                  reg.angle==0,reg.scale==1 else{throw LuobiError("试写只支持金千原始比例和未纠偏的固定试样。")}
            let hand=kind == .handProof
            let samples=hand ? handSample:[[Pt(-2,1.5),Pt(2,1.5)],[Pt(-3,-1.5),Pt(3,-1.5)]]
            var list=["G21 G90 G94"],stops=[Int:XYZ](),path=[Int:XYZ](),marks=[Int]()
            var here=origin
            func move(_ pt:Pt,_ z:Double,wait:Bool=true)throws {
                guard abs(pt.x)<=3,abs(pt.y)<=1.5,z==0 || z==drop else{throw LuobiError("试样超出范围。")}
                // These fixed samples already use machine-style Y-positive-up.
                // Apply only the selected orientation, never the paper Y flip again.
                let v=p.orient(pt)
                let next=XYZ(x:origin.x+v.x,y:origin.y+v.y,z:origin.z+z)
                if let issue=envelope.violation(next){throw LuobiError(issue)}
                if here.x==next.x && here.y==next.y {
                    list.append("G53 G1 Z\(fixed(next.z)) F\(hand ? 2400:600)")
                } else {
                    guard next.z==here.z else{throw LuobiError("试写笔高不一致。")}
                    let feed=hand ? (z==0 ? 2400:1800):600
                    list.append("G53 G1 X\(fixed(next.x)) Y\(fixed(next.y)) F\(feed)")
                }
                path[list.count]=next
                if wait {stops[list.count]=next}
                here=next
            }
            try move(.zero,0)
            for stroke in samples {
                guard let start=stroke.first,let end=stroke.last,stroke.count>=2 else{throw LuobiError("试样不完整。")}
                try move(start,0)
                try move(start,drop)
                for i in 1..<stroke.count {try move(stroke[i],drop,wait:i==stroke.count-1)}
                try move(end,0)
                marks.append(list.count)
            }
            if !parkAtLastStroke {try move(.zero,0)}
            list.append("G4 P0.02")
            return Program(kind:kind,lines:list,expect:here,finalStrokeAt:marks,penStops:stops,proofPath:path,parkAtLastStroke:parkAtLastStroke)
        }
        if kind != .test,kind != .height,let error=p.blockReason(plan,reg:reg,origin:origin,envelope:envelope) {throw LuobiError(error)}
        var list=["G21 G90 G94"], marks=[Int](),stops=[Int:XYZ]()
        var endpoint=origin,location=origin
        var delays=[Int:Double]()
        let useCustomWrite=(cf != nil && p.jinqian==true && kind == .write)
        let selected=tempo.measuredFeeds || useCustomWrite
        let effectiveTempo=useCustomWrite && tempo == .original ? .fast:tempo
        let travel=useCustomWrite ? cf!.travel:(selected ? tempo.travelRate:p.travelFeed)
        let ink=useCustomWrite ? cf!.write:(selected ? tempo.inkRate:p.writeFeed)
        let downFeedRate=useCustomWrite ? cf!.down:tempo.downRate
        let upFeedRate=useCustomWrite ? cf!.up:tempo.upRate
        let streamTest=kind == .test && continuous && p.jinqian==true
        func lift(_ up:Bool) {
            if p.mode == .z {
                // The first lift test deliberately moves more slowly than
                // the writing program. Origin Z is the verified pen-up height.
                let rate:Double
                if useCustomWrite {rate=up ? upFeedRate:downFeedRate}
                else if kind == .test && cf != nil {rate=up ? cf!.up:cf!.down}
                else if selected {rate=up ? tempo.upRate:tempo.downRate}
                else {rate=((kind == .test || kind == .height) && p.jinqian==true) ? 600:p.zFeed}
                let z=origin.z+(up ? 0:drop)
                location.z=z
                list.append("G53 G1 Z\(fixed(z)) F\(fixed(rate))")
                if (kind == .test || kind == .height) && p.jinqian==true && !streamTest {
                    stops[list.count]=XYZ(x:origin.x,y:origin.y,z:z)
                }
            } else {
                list.append("M3 S\(fixed(up ? p.servoUp:p.servoDown))")
            }
            if p.waitMS>0 {list.append("G4 P\(fixed(p.waitMS/1000))")}
        }
        func xy(_ pt:Pt,_ feed:Double)throws {
            let q=p.map(reg.project(pt))
            guard pt.x>=0, pt.y>=0,abs(q.x)<=p.maxX+0.0001,abs(q.y)<=p.maxY+0.0001 else { throw LuobiError("笔迹越界。") }
            location.x=q.x+origin.x;location.y=q.y+origin.y
            list.append("G53 G1 X\(fixed(q.x+origin.x)) Y\(fixed(q.y+origin.y)) F\(fixed(feed))")
        }
        switch kind {
        case .jog,.setupLift,.locate,.returnA,.firstInk,.proof,.handProof: throw LuobiError("点动和试写请使用独立入口。")
        case .test,.height:
            lift(true);lift(false);list.append(kind == .height ? "G4 P2":(cf != nil ? "G4 P1.2":"G4 P0.3"));lift(true)
        case .frame:
            guard let a=plan.bounds else{throw LuobiError("没有边界。")}
            let hull=plan.inkHull
            let path:[Pt]
            if hull.count>=3 {
                path=hull+[hull[0],reg.refs.a]
            } else if !hull.isEmpty {
                path=hull+[reg.refs.a]
            } else {
                path=[Pt(a.x,a.y),Pt(a.right,a.y),Pt(a.right,a.bottom),Pt(a.x,a.bottom),Pt(a.x,a.y),reg.refs.a]
            }
            for pt in path { try xy(pt,min(p.travelFeed,1200)) }
        case .write:
            let streamContinuously=continuous && p.jinqian==true
            lift(true)
            if p.jinqian==true && !streamContinuously {stops[list.count]=origin}
            for stroke in plan.strokes {
                guard let first=stroke.first, stroke.count>=2 else{throw LuobiError("笔画数据不完整。")}
                let last=location
                try xy(first,travel)
                let moveTime=effectiveTempo.horizontal(hypot(location.x-last.x,location.y-last.y),rateOverride:travel)
                if !streamContinuously && effectiveTempo == .verified {stops[list.count]=location;delays[list.count]=moveTime}
                lift(false)
                if selected && !streamContinuously {
                    stops[list.count]=location
                    delays[list.count]=effectiveTempo.vertical(false,drop,rateOverride:downFeedRate)+(effectiveTempo.combinesXY ? moveTime:0)
                }
                var length=0.0
                for pt in stroke.dropFirst() {
                    let prior=location
                    try xy(pt,ink)
                    if selected {length+=hypot(location.x-prior.x,location.y-prior.y)}
                }
                let writeTime=effectiveTempo.drawing(length,segments:stroke.count-1,rateOverride:ink)
                if !streamContinuously && effectiveTempo == .verified {stops[list.count]=location;delays[list.count]=writeTime}
                lift(true)
                if selected && !streamContinuously {
                    stops[list.count]=location
                    delays[list.count]=effectiveTempo.vertical(true,drop,rateOverride:upFeedRate)+(effectiveTempo.combinesXY ? writeTime:0)
                }
                marks.append(list.count)
            }
            // No return travel is sent until the controller confirms the last
            // raised position. Parked jobs end with Z motion, never an XY move.
            if p.jinqian==true {
                guard let last=plan.strokes.last?.last else{throw LuobiError("没有末笔。")}
                let v=p.map(reg.project(last))
                let raised=XYZ(x:origin.x+v.x,y:origin.y+v.y,z:origin.z)
                if !streamContinuously {stops[list.count]=raised}
                if parkAtLastStroke {endpoint=raised}
            }
            if !parkAtLastStroke {try xy(reg.refs.a,travel)}
        }
        list.append("G4 P0.02")
        guard list.allSatisfy({$0.utf8.count<78 && !$0.contains("\n")}) else {throw LuobiError("指令长度超限。")}
        return Program(kind:kind,lines:list,expect:endpoint,finalStrokeAt:marks,penStops:stops,parkAtLastStroke:parkAtLastStroke,queryDelay:delays,tempo:useCustomWrite ? effectiveTempo:tempo,continuous:continuous && (kind == .write || kind == .test) && p.jinqian==true,maxDrop:p.mode == .z ? drop:nil)
    }
}
