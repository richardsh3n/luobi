import Foundation

@main struct LegacyChecks {
    static func expect(_ success:Bool,_ label:String) {
        guard success else{print("FAILED",label);exit(1)}
        print("PASS",label)
    }
    static func sample(_ up:String,_ down:String,count:Int=3)->String {
        var code=["G21 G90 G94",up]
        for i in 1...count {
            code+=["G0X\(i)Y\(i)","G4P0.05",down,"G01X\(i+1) Y\(i+2) F900","Y\(i+3)",up]
        }
        return code.joined(separator:"\n")+"\nM2\n"
    }
    static func rejected(_ code:String,_ label:String,name:String="") {
        expect((try? LegacyProfile.analyze(code,name:name))==nil,label)
    }
    static func main()throws {
        let ordinary=sample("G00 Z1.2","G1 Z-0.35 F150")
        let p=try LegacyProfile.analyze(ordinary)
        expect(p.kind == .z && p.up==1.2 && p.down == -0.35 && p.displacement == -1.55,"absolute Z to signed displacement")
        expect(p.cycles==3 && p.rapidMoves==3 && p.writingMoves==6 && p.evidence==[2,3,5,6,8],"three matched cycles, accurate first evidence lines")
        let reversed=try LegacyProfile.analyze(sample("g1 z-2.6 f320","G00Z-1.4",count:2).replacingOccurrences(of:"\n",with:"\r\n"))
        expect(reversed.displacement==1.2 && reversed.cycles==2,"reversed Z, compressed words, CRLF")
        let pen=sample("M03S75","M3 S32")
        let servo=try LegacyProfile.analyze("%\n; 奎享雕刻\n"+pen.replacingOccurrences(of:"M03S75",with:"N120 m03 s75 (pen up)")+"%\n")
        expect(servo.kind == .servo && servo.up==75 && servo.down==32,"servo order follows motion, not numerical magnitude")
        let signed=try LegacyProfile.analyze("\u{feff}G17\n; 抬笔\n"+sample("M3 S0","M3 S45"))
        expect(signed.up==0 && signed.down==45,"zero S only with pen-specific evidence")
        let alternative=try LegacyProfile.analyze(sample("G1Z0","G0Z.05"))
        expect(alternative.displacement==0.05,"minimum accepted displacement")
        rejected(ordinary.replacingOccurrences(of:"G21",with:""),"missing units")
        rejected(ordinary.replacingOccurrences(of:"G90",with:""),"missing mode")
        rejected(ordinary.replacingOccurrences(of:"G21",with:"G20"),"inch mode")
        rejected(ordinary.replacingOccurrences(of:"G90",with:"G91"),"relative mode")
        rejected(ordinary.replacingOccurrences(of:"G0X2",with:"G91\nG90\nG0X2"),"brief mode change")
        rejected(ordinary.replacingOccurrences(of:"G0X",with:"G1X"),"all G1 ambiguous")
        rejected(ordinary.replacingOccurrences(of:"G01X",with:"G0X"),"rapid while lowered")
        rejected(ordinary.replacingOccurrences(of:"G1 Z-0.35",with:"G1 X5 Z-0.35"),"simultaneous XY and Z")
        rejected(ordinary.replacingOccurrences(of:"G4P0.05",with:"G92 Z0"),"coordinate reset")
        rejected(ordinary.replacingOccurrences(of:"G4P0.05",with:"$32=0"),"controller command")
        rejected(ordinary.replacingOccurrences(of:"G4P0.05",with:"G2 X4 Y2 I1 J0"),"unrecognized motion")
        rejected(ordinary.replacingOccurrences(of:"G4P0.05",with:"M3 S50"),"mixed lift controls")
        rejected(ordinary.replacingOccurrences(of:"G4P0.05",with:"(unterminated"),"broken comment")
        rejected(ordinary.replacingOccurrences(of:"G4P0.05",with:"G4 P1 X2"),"mixed dwell")
        rejected(ordinary.replacingOccurrences(of:"G0X2",with:"G00 Z1.2\nG0X2"),"unpaired lift")
        rejected(ordinary.replacingOccurrences(of:"G0X2",with:"G00 Z1.3\nG0X2"),"third height")
        rejected(ordinary.replacingOccurrences(of:"G0X2",with:"G00 X3Y4\nG0X2 X4"),"duplicate coordinate")
        rejected(ordinary.replacingOccurrences(of:"G1 Z-0.35",with:"G1 Z-0.3511"),"precision loss")
        rejected(sample("G1 Z2","G0 Z2"),"same height")
        rejected(sample("G1 Z10","G0 Z1"),"excessive displacement")
        rejected(sample("G1 Z0","G0 Z0.01"),"tiny displacement")
        rejected(sample("M3 S25","M3 S85",count:1),"one cycle is insufficient")
        rejected(sample("M3 S25","M3 S25"),"single S value")
        rejected(sample("M3 S0","M3 S1000"),"generic off/full power modulation")
        rejected(sample("M3 S0","M3 S50"),"filename cannot confirm zero S",name:"servo.nc")
        rejected(sample("M3 S0 (pen up)","M3 S1000 (pen down)"),"off/full power remains ambiguous")
        rejected(sample("M3 S30 (pen down)","M3 S50"),"contradictory lift annotation")
        rejected(sample("M3 S30","M3 S50 ; 抬笔"),"contradictory lowering annotation")
        rejected(sample("M3 S30","M3 S30.0000000001"),"prevents identical rounded levels")
        rejected(sample("M3 S20","M3 S12000"),"out-of-range spindle")
        rejected(sample("M3 S25","S85"),"implicit S changes")
        rejected(sample("M4 S25","M4 S85"),"M4 power control")
        rejected(sample("M5","M3 S30"),"M5 spindle off")
        rejected(sample("M3 S25","M3S85 G0 X7"),"S merged with moves")
        rejected(pen.replacingOccurrences(of:"M2",with:"G0 X3 Y1\nM3 S32\nG1 X3.4\nM2"),"ends down")
        rejected(pen+"G21\n","trailing instructions")
        rejected(ordinary+"; 激光作业\n","hazard footer")
        rejected(ordinary,"hazardous filename",name:"LightBurn.gcode")
        for keyword in ["激光","打標","打标","主轴","主軸","切割","主軸調速","SPINDLE","Engraving","LaserGRBL","plasma","RPM","$32=1"] {
            rejected("( \(keyword) )\n"+pen,keyword)
        }
        rejected("(G21 G90)\n"+pen.replacingOccurrences(of:"G21 G90",with:""),"comment-only mode declarations")
        rejected("\0"+ordinary,"binary content")
        rejected(String(repeating:";",count:4097)+"\n"+pen,"oversize line")
        rejected("G21 G90\nM3 S40\nG0 X0Y0\nM3 S20\nG1 X0Y0\nM3 S40\n","empty movement")
        let base=URL(fileURLWithPath:CommandLine.arguments[1],isDirectory:true)
        let path=base.appendingPathComponent("legacy-\(UUID().uuidString).nc")
        defer{try? FileManager.default.removeItem(at:path)}
        let bytes=Data(ordinary.utf8)
        try bytes.write(to:path)
        expect(try LegacyProfile.read(path)==p && Data(contentsOf:path)==bytes,"read-only local .nc unchanged")
        let utf16=base.appendingPathComponent("legacy-\(UUID().uuidString).GCODE")
        let gbText=base.appendingPathComponent("legacy-\(UUID().uuidString).txt")
        let link=base.appendingPathComponent("legacy-\(UUID().uuidString).nc")
        defer {for file in [utf16,gbText,link] {try? FileManager.default.removeItem(at:file)}}
        try ordinary.data(using:.utf16)!.write(to:utf16)
        expect(try LegacyProfile.read(utf16)==p,"Windows UTF-16 and case-insensitive extension")
        let gb=String.Encoding(rawValue:CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(CFStringEncodings.GB_18030_2000.rawValue)))
        try (ordinary+"; 写字机").data(using:gb)!.write(to:gbText)
        expect(try LegacyProfile.read(gbText)==p,"GB18030 text")
        try FileManager.default.createSymbolicLink(at:link,withDestinationURL:path.absoluteURL)
        expect((try? LegacyProfile.read(link))==nil,"reject symbolic links")
        let nonfile=URL(string:"https://example.com/servo.gcode")!
        expect((try? LegacyProfile.read(nonfile))==nil,"reject network URL")
        var draft=DeviceDraft(MachineProfile.demo)
        draft.write="1777";draft.travelX="200";draft.measuredX="99.2";draft.zFeed="102";draft.swap=true
        draft.acceptLegacy(servo,limits:[:],confirmed:false)
        expect(draft.mode == .z && draft.up.isEmpty && draft.down.isEmpty,"no draft change without confirmation")
        draft.acceptLegacy(servo,limits:[32:1],confirmed:true)
        expect(draft.mode == .z,"laser controller blocked")
        draft.acceptLegacy(servo,limits:[30:50,31:0],confirmed:true)
        expect(draft.mode == .z,"PWM range enforced")
        draft.acceptLegacy(servo,limits:[30:1000,31:0],confirmed:true)
        expect(draft.mode == .servo && draft.up=="75" && draft.down=="32","explicit draft fill")
        draft.acceptLegacy(p,limits:[132:1],confirmed:true)
        expect(draft.mode == .servo,"Z limit enforced")
        draft.acceptLegacy(p,limits:[132:10],confirmed:true)
        expect(draft.mode == .z && Double(draft.zDrop) == -1.55,"only relative Z applied")
        expect(draft.write=="1777" && draft.travelX=="200" && draft.measuredX=="99.2" && draft.zFeed=="102" && draft.swap,"prior settings and alignment values preserved")
        print("ALL LEGACY CHECKS PASSED")
    }
}
