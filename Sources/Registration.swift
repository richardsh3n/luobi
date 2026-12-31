import Foundation

// Left/top page coordinate, in mm. The position of the pen at capture is the
// first reference, not necessarily the corner or the first character.
struct ReferencePair:Codable,Equatable {
    var name:String
    var a:Pt
    var b:Pt
    static func corner(_ w:Double)->Self {.init(name:"纸张左上角",a:.zero,b:Pt(w,0))}
    static var engineHeader:Self {.init(name:"页眉线左端",a:Pt(24.469,19.177),b:Pt(185.505,19.177))}
    func checked(_ size:Pt)->Bool {
        let page=Area(x:0,y:0,w:size.x,h:size.y)
        return page.contains(a) && page.contains(b) && a.dist(b)>=10 && a.dist(b)<850
    }
}
struct PaperRegistration:Equatable {
    var refs:ReferencePair
    var size:Pt
    var angle=0.0
    var scale=1.0
    var twoPoints=false
    static let identity=Self(refs:.corner(210),size:Pt(210,297))
    var angleDegrees:Double {angle*180/Double.pi}
    var baseline:Double {refs.a.dist(refs.b)}
    func project(_ pos:Pt)->Pt {
        let d=pos-refs.a
        return Pt((cos(angle)*d.x-sin(angle)*d.y)*scale,(sin(angle)*d.x+cos(angle)*d.y)*scale)
    }
    func corrected(from:XYZ,to:XYZ,profile p:MachineProfile,scaleContent:Bool)throws->Self {
        let delta=p.unmap(Pt(to.x-from.x,to.y-from.y))
        let nominal=refs.b-refs.a
        guard abs(from.z-to.z)<0.08,baseline>=10 else{throw LuobiError("两次定位的笔高不一致或基线过短，请重新对纸。")}
        var a=atan2(delta.y,delta.x)-atan2(nominal.y,nominal.x)
        a=atan2(sin(a),cos(a))
        let k=delta.dist(.zero)/baseline
        guard abs(a)<=Double.pi/36,(0.92...1.08).contains(k) else{throw LuobiError("右端偏差过大，请检查方向、缩放和纸张放置，再重新定位。")}
        var copy=self;copy.angle=a;copy.scale=scaleContent ? k:1;copy.twoPoints=true
        return copy
    }
    func validate(_ area:Area,profile p:MachineProfile,origin:XYZ = .zero,
                  envelope:MachineEnvelope = .init())throws {
        let corners=[Pt(area.x,area.y),Pt(area.x,area.bottom),Pt(area.right,area.y),Pt(area.right,area.bottom),refs.a]
        // The projected, rotated corners include the actual anchor. Checking
        // the page's raw bottom-right corner would reject a valid header origin.
        let pts=corners.map{p.map(project($0))}
        for q in pts {
            if let issue=envelope.violation(XYZ(x:origin.x+q.x,y:origin.y+q.y,z:origin.z)) {
                throw LuobiError(issue)
            }
        }
        guard let a=pts.map(\.x).min(),let b=pts.map(\.x).max(),let u=pts.map(\.y).min(),let v=pts.map(\.y).max(),
              b-a<=p.maxX+0.0001,v-u<=p.maxY+0.0001 else{throw LuobiError("纠偏后的运动范围超过可用行程，请检查纸张和参数。")}
    }
}
extension MachineProfile {
    func unmap(_ machine:Pt)->Pt {
        let x=machine.x*(invertX ? -1:1)/scaleX
        let y=machine.y*(invertY ? -1:1)/scaleY
        return orient(swap ? Pt(y,x):Pt(x,y))
    }
}
