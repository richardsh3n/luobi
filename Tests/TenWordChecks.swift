import Foundation

// Offline geometry and schedule verification. No transport module is linked.
@main struct TenWordChecks {
    static func check(_ pass:Bool,_ why:String) {if !pass {print("FAIL",why);exit(1)}}
    static func main() throws {
        guard (2...3).contains(CommandLine.arguments.count) else{
            print("TenWordChecks ten-word-document.luobi [optional-successful-run.log]");exit(2)
        }
        let book=try Notebook.read(URL(fileURLWithPath:CommandLine.arguments[1]))
        check(book.pages.count==1 && !book.sample,"one editable page")
        let sheet=book.resolved(0),ref=sheet.defaultRef
        let result=Typesetter.make(sheet)
        check(result.issue==nil && result.pages.count==1,"single page")
        let plan=result.pages[0]
        check(plan.strokes.count==64 && plan.strokes.flatMap{$0}.count==411 && plan.valid &&
              ref.a==Pt(105,148.5) && ref.b==Pt(185,148.5),"center registration and 411 vertices")
        var p=MachineProfile.jinqianSettings
        p.orientation = .flipY
        let reg=PaperRegistration(refs:ref,size:sheet.paperSize)
        let original=XYZ(x:-10.575,y:1.950,z:-0.5)
        var captured=[String]()
        if CommandLine.arguments.count==3 {
            let raw=try String(contentsOfFile:CommandLine.arguments[2],encoding:.utf8)
            for line in raw.components(separatedBy:"\n") {
                let pair=line.components(separatedBy:" TX ")
                guard pair.count==2,pair[1].hasPrefix("\"G") else{continue}
                let entry=try JSONDecoder().decode(String.self,from:Data(pair[1].utf8))
                captured.append(entry.trimmingCharacters(in:.whitespacesAndNewlines))
            }
            check(captured.count==542 && captured[0]=="G21 G90 G94" &&
                  captured[1]=="G53 G1 Z-0.500 F300","measured setup lift")
        }
        for a in [original,XYZ(x:21.325,y:4.2,z:-0.5),XYZ(x:0,y:0,z:-0.5)] {
            var last=[String]()
            for tempo in [WritingTempo.verified,.fluid,.fast] {
                let job=try Motion.build(.write,plan:plan,p:p,origin:a,reg:reg,penDrop:6.2,parkAtLastStroke:true,tempo:tempo)
                let steady=tempo == .verified,fast=tempo == .fast
                check(job.lines.count==542 && job.finalStrokeAt.count==64 && job.penStops.count==(steady ? 257:129) &&
                      job.queryDelay.count==job.penStops.count-1,"line and clearance counts")
                check(job.penStops[2]==a && job.parkAtLastStroke &&
                      job.lines.suffix(2)==[fast ? "G53 G1 Z-0.500 F6000":"G53 G1 Z-0.500 F4800","G4 P0.02"],"no XY after last lift")
                var i=2
                for stroke in plan.strokes {
                    for (k,q) in stroke.enumerated() {
                        let x=a.x+q.x-ref.a.x,y=a.y+q.y-ref.a.y
                        check(abs(x-a.x)<34 && abs(y-a.y)<3,"sample envelope")
                        let feed=k==0 ? (fast ? "4200":"3600"):(fast ? "3000":"2400")
                        let xy="G53 G1 X"+fixed(x)+" Y"+fixed(y)+" F"+feed
                        check(job.lines[i]==xy,"wrong X, Y or feed at \(i+1)")
                        i+=1
                        if k==0 || k==stroke.count-1 {
                            check((job.penStops[i] != nil)==steady,"planar stop")
                            let z=k==0 ? 5.7 : -0.5
                            let down=fast ? "G53 G1 Z5.700 F4200":"G53 G1 Z5.700 F3000"
                            let up=fast ? "G53 G1 Z-0.500 F6000":"G53 G1 Z-0.500 F4800"
                            check(job.lines[i]==(k==0 ? down:up),"vertical movement")
                            i+=1
                            check(job.penStops[i]?.near(XYZ(x:x,y:y,z:z),tol:0.000_001)==true,"missing pen gate")
                        }
                    }
                }
                check(i==541 && job.expect?.near(XYZ(x:a.x+31.9,y:a.y+2.25,z:-0.5),tol:0.000_001)==true,"parked coordinate")
                if fast {
                    let geometry:([String])->[String]={lines in lines.map{$0.components(separatedBy:" F")[0]}}
                    check(geometry(last)==geometry(job.lines),"fast geometry changed")
                } else if !last.isEmpty {check(last==job.lines,"path changed between tempos")}
                last=job.lines
                if !fast && a==original && !captured.isEmpty {
                    check(job.lines[0]==captured[0] && job.lines[1]=="G53 G1 Z-0.500 F4800" &&
                          job.lines.dropFirst(2).elementsEqual(captured.dropFirst(2)),"mismatch against real trace")
                }
                var estimate=p;estimate.zDrop=6.2
                let tl=Timeline(plan,estimate,anchor:ref.a,tempo:tempo,parkAtLastStroke:true)
                check(tl.end.count==64 && tl.total.isFinite && tl.total>0 && tl.completed(at:tl.total)==64,"preview timeline")
                print("PASS",tempo.rawValue,a.description,job.lines.count,"lines",job.penStops.count,"gates. Model",decimal(tl.total,2),"s")
            }
        }
        if !captured.isEmpty {print("PASS measured trace. All 540 lines after preparation match verified and fluid byte for byte. Fast changes only feed values.")}
        var noInk=sheet
        noInk.zones[0].enabled=false
        let empty=Typesetter.make(noInk).pages[0]
        check(empty.strokes.isEmpty && (try? Motion.build(.write,plan:empty,p:p,origin:original,reg:reg,
                      penDrop:6.2,parkAtLastStroke:true,tempo:.fluid))==nil,"empty page must not move")
        check((try? Motion.build(.write,plan:plan,p:.demo,origin:.zero,reg:reg,tempo:.fluid))==nil,"wrong device")
        print("PASS empty output and unmatched controller refused. Offline only.")
    }
}
