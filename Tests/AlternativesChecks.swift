import Foundation
import ImageIO
import CoreGraphics

@main struct AlternativesChecks {
    static var passed=0
    static func check(_ ok:Bool,_ description:String) {
        guard ok else{print("FAIL",description);exit(1)}
        passed+=1
        print("PASS",description)
    }

    // Distinct normalized forms let us identify every source by the actual
    // points drawn. No photograph, network access, or personal data required.
    static let clear:Glyph=[[Pt(0.12,0.18),Pt(0.91,0.14)],[Pt(0.56,0.17),Pt(0.53,0.88),Pt(0.4,0.79)]]
    static let joined:Glyph=[[Pt(0.1,0.24),Pt(0.88,0.12),Pt(0.57,0.2),Pt(0.48,0.91),Pt(0.36,0.75)]]
    static let actual:Glyph=[[Pt(0.14,0.31),Pt(0.92,0.23)],[Pt(0.49,0.28),Pt(0.58,0.8),Pt(0.26,0.69)]]
    static var choices:PenAlternatives {
        let crossing:Glyph=[[Pt(0.15,0.47),Pt(0.93,0.37)],[Pt(0.54,0.13),Pt(0.54,0.85)]]
        return PenAlternatives(forms:["丁":[clear,joined],"十":[crossing,[crossing.flatMap{$0}]]],picks:["丁":0,"十":1])
    }
    static func profile() -> PersonalFile {
        var real=Personal()
        for c in "发动机分析测量温度功率转速用电流电压结果显示记录说明实验条件和变化增减高低大小水热" {
            guard let g=PenLibrary.shared.glyph(c) else {continue}
            real[String(c)]=[g.map{line in line.map{Pt(0.05+0.86*$0.x,0.1+0.8*$0.y)}}]
        }
        var weights=Array(repeating:0.0,count:32)
        weights[0]=0.21;weights[17] = -0.33
        var hand=HandTraits(count:real.count,width:1,height:1,lean:0,slope:0,variation:0.25,
                            base:.kai,adjustment:PenAdjustment(output:weights))
        hand.alternatives=choices
        return PersonalFile(glyphs:real,face:.kai,traits:hand,gapRatio:0.05,style:.formal,variation:0)
    }
    static func bounds() {
        let pair=[clear,joined]
        func forms(_ key:String="丁",_ glyphs:[Glyph]) -> Bool {
            PenAlternatives(forms:[key:glyphs],picks:[:]).valid
        }
        func allowed(_ g:Glyph)->Bool {forms("丁",[clear,g])}
        check(choices.valid && forms("丁",pair),"unpicked and picked two-form sets")
        check(!PenAlternatives(forms:[:],picks:[:]).valid,"no forms must be represented by nil")
        check(!forms("丁",[]) && !forms("丁",[clear]) && !forms("丁",pair+[actual]),"exactly two forms per character")
        check(forms("\u{3400}",pair) && forms("\u{9fff}",pair),"inclusive supported scalar endpoints")
        for key in ["","丁丁","丁\u{FE00}","A","7","２","。","🚗","\u{33ff}","\u{a000}","\u{20000}"] {
            check(!forms(key,pair),"reject key with scalars "+String(describing:key.unicodeScalars.map(\.value)))
        }
        var limit=Personal()
        for i in 0..<512 {limit[String(Unicode.Scalar(0x3400+i)!)]=pair}
        check(PenAlternatives(forms:limit,picks:[:]).valid,"512 distinct characters accepted")
        limit["丁"]=pair
        check(!PenAlternatives(forms:limit,picks:[:]).valid,"513 characters rejected")
        for index in [Int.min,-1,2,Int.max] {
            var bad=choices;bad.picks["丁"]=index
            check(!bad.valid,"reject selection \(index)")
        }
        var orphan=choices;orphan.picks["未"]=0
        check(!orphan.valid,"no pick without a form")
        let four:Stroke=[Pt(0,0),Pt(1,0),Pt(1,1),Pt(0,1)]
        let maximum=Glyph(repeating:four,count:64)
        check(allowed(maximum),"64 strokes, 256 points and inclusive unit-square endpoints accepted")
        check(!allowed(Glyph(repeating:[Pt.zero,Pt(1,1)],count:65)),"65 strokes rejected independent of point budget")
        var excess=maximum;excess[13].append(Pt(0.25,0.25))
        check(!allowed(excess),"257 combined points rejected")
        check(!allowed([]) && !allowed([[]]) && !allowed([[.zero]]),"empty and incomplete strokes rejected")
        check(!allowed([four,[.zero,.zero,.zero]]),"every stroke must contain actual movement")
        check(allowed([[.zero,Pt(1,1),.zero]]),"closed strokes may end at their starting point")
        for n in [-0.001,1.001,Double.nan,Double.infinity,-Double.infinity] {
            check(!allowed([[.zero,Pt(n,0.4)]]) && !allowed([[Pt(0.4,n),.zero]]),"reject invalid x and y \(n)")
        }
    }

    static func path(_ c:Character,_ f:Format,_ glyphs:Personal=[:],_ index:Int=0)->Glyph? {
        let slot=GlyphSlot(char:c,at:.zero,width:8,size:8,index:0,box:Area(x:0,y:0,w:8,h:8))
        return renderSlot(slot,style:f,personal:glyphs,variantIndex:index)
    }
    static func style(_ profile:PersonalFile)->Format {
        var f=Format()
        f.hand=profile.traits;f.face=profile.face;f.seed=0;f.usePersonal=true;f.useTraits=true
        f.variation=0;f.script = .formal
        return f
    }
    static func rendering(_ sample:PersonalFile) throws {
        let f=style(sample)
        var base=f;base.hand=nil
        var fit=f;fit.hand?.alternatives=nil
        var none=f;none.hand?.alternatives?.picks=[:]
        var cursive=f;cursive.hand?.alternatives?.picks["丁"]=1
        let crisp=path("丁",f),flowing=path("丁",cursive)
        check(crisp != nil && flowing != nil && crisp != flowing,"switching picks changes the path")
        check(crisp==path("丁",base,["丁":[clear]]) && flowing==path("丁",base,["丁":[joined]]),
              "0 is clear, 1 is joined, neither is displaced twice")
        check(path("丁",none)==path("丁",fit) && path("丁",fit) != path("丁",base),"unpicked forms preserve the fitted model")
        var partial=f;partial.hand?.alternatives?.picks["丁"]=nil
        check(path("丁",partial)==path("丁",fit) && path("十",partial)==path("十",f),"removing one pick affects only its character")
        check(path("雨",f)==path("雨",fit) && path("雨",f) != nil,"unlisted character retains fitted model")
        var plainChoice=f;plainChoice.hand?.adjustment=nil
        check(path("丁",plainChoice)==crisp,"selection is independent of the presence of a mathematical fit")
        var off=f;off.useTraits=false
        check(path("丁",off)==path("丁",base),"style switch disables the alternatives")
        off=f;off.usePersonal=false
        check(path("丁",off,["丁":[actual]])==path("丁",base),"personal switch disables both sources")
        var implicit=f;implicit.face=nil;implicit.usePersonal=nil;implicit.useTraits=nil
        check(path("丁",implicit)==crisp,"legacy nil switches and face retain implicit Kai")
        var mismatch=f;mismatch.face = .line
        var sameFace=fit;sameFace.face = .line
        check(path("丁",mismatch)==path("丁",sameFace) && path("丁",mismatch) != crisp,"other face does not inherit selected candidate")
        let originals:Personal=["丁":[actual,clear]]
        check(path("丁",cursive,originals,0)==path("丁",base,originals,0) && path("丁",cursive,originals,0) != flowing,
              "author's own glyph outranks selected form")
        check(path("丁",cursive,originals,1)==crisp && path("丁",cursive,[:],1)==flowing,
              "variant index cycles real forms only")
        check("5V.+-".allSatisfy{path($0,f) != nil && path($0,f)==path($0,base)},"digits, units and operators unchanged")
        let table=Zone(name:"T",text:"丁\t十\n1\t2",area:Area(x:10,y:10,w:100,h:42),kind:.table,table:TableSpec(rows:2,columns:2))
        let formula=Zone(name:"F",text:"丁=十+5",area:Area(x:10,y:60,w:95,h:20),kind:.formula)
        func fieldInk(_ fmt:Format)->PagePlan {
            Typesetter.make(Manuscript(style:fmt,zones:[table,formula])).pages[0]
        }
        let labels=fieldInk(f)
        check(labels.valid && labels.strokes==fieldInk(fit).strokes,"table and formula remain in the clear data style")
        func preview(_ fmt:Format)throws->(Glyph,Data) {
            let paper=Manuscript(text:"丁十丁测",style:fmt,personal:sample.glyphs)
            let plan=Typesetter.make(paper).pages[0]
            let png=try PlotDrawing.preview(plan,page:paper,maxEdge:840,backdrop:false)
            guard plan.valid,plan.slots.count==4,let src=CGImageSourceCreateWithData(png as CFData,nil),
                  let img=CGImageSourceCreateImageAtIndex(src,0,nil),img.height==840,let pixels=img.dataProvider?.data else{
                throw LuobiError("Cannot render or decode preview")
            }
            return (plan.strokes,pixels as Data)
        }
        let a=try preview(f),b=try preview(cursive),c=try preview(fit),d=try preview(none)
        check(a.0 != b.0 && a.1 != b.1 && a.0 != c.0 && b.0 != c.0,"new style reaches real typesetting and decoded preview pixels")
        check(c.0==d.0 && c.1==d.1,"no selection leaves fitted preview pixels unchanged")
    }

    static func profileChecks(_ sample:PersonalFile,at dir:URL) throws {
        let file=dir.appendingPathComponent("test.luobipen")
        try sample.write(file)
        let loaded=try PersonalFile.read(file)
        check(loaded==sample,"profile round trip preserves forms, picks and real samples separately")
        let perms=try FileManager.default.attributesOfItem(atPath:file.path)[.posixPermissions] as? Int
        check(perms==0o600,"private profile permissions")
        var original=Notebook.plain("丁十测丁5V")
        original.pages.append(Manuscript(text:"丁十"))
        let book=try loaded.using(original)
        let second=try loaded.using(book)
        check(second==book && book.custom==sample.glyphs && book.pages.allSatisfy{$0.style.hand?.alternatives==choices},
              "whole-book and repeated import never duplicate samples")
        let archive=try PersonalFile.make(book,current:0)
        check(archive.glyphs==sample.glyphs && archive.traits==sample.traits,"exported profile keeps candidates out of the real sample archive")
        let project=dir.appendingPathComponent("test.luobi")
        try book.save(to:project)
        let read=try Notebook.read(project)
        check(read==book,"editable project preserves the current selections")
        let blank=read.blankVersion()
        check(blank.pages.allSatisfy{$0.text.isEmpty && $0.style.hand?.alternatives==choices} && blank.custom==sample.glyphs,
              "clear report without clearing individual picks")
        let coverage=WritingCoverage(book)
        check(coverage.total==6 && coverage.matched==1 && coverage.frequency["丁"]==3 &&
              coverage.frequency["十"]==2 && coverage.proposed==["丁","十"],"generated characters never count as real handwriting")
        var handwritten=book
        handwritten.pages[1].personal["十"]=[actual]
        check(WritingCoverage(handwritten).matched==2 &&
              path("十",handwritten.pages[1].style,handwritten.resolved(1).personal)==path("十",originalStyle(sample),["十":[actual]]),
              "an individual page sample takes precedence and counts as real")
        let refit=try WriterFit.train(loaded.glyphs,base:sample.face,prior:loaded.traits)
        var older=loaded;older.traits?.alternatives=nil
        let other=try WriterFit.train(older.glyphs,base:older.face,prior:older.traits)
        check(refit.alternatives==choices && refit.count==other.count && refit.adjustment==other.adjustment && other.alternatives==nil,
              "native refit retains picks without using candidates as training evidence")
        let oldFile=dir.appendingPathComponent("old.luobipen")
        try older.write(oldFile)
        let oldBytes=try Data(contentsOf:oldFile)
        let oldProfile=try PersonalFile.read(oldFile)
        check(!String(decoding:oldBytes,as:UTF8.self).contains("\"alternatives\"") && oldProfile==older,
              "legacy profiles without an alternatives field still load")
        var badPicks=choices;badPicks.picks["丁"]=Int.max
        var badCoordinate=choices;badCoordinate.forms["丁"]?[0][0][0].x=1.1
        var notChinese=choices;notChinese.forms["5"]=[clear,joined]
        var nonFinite=choices;nonFinite.forms["丁"]?[1][0][0].y=Double.nan
        for (index,malformed) in [badPicks,badCoordinate,notChinese,nonFinite].enumerated() {
            var bad=sample;bad.traits?.alternatives=malformed
            var corrupt=book;corrupt.pages[1].style.hand?.alternatives=malformed
            check((try? bad.using(original))==nil && (try? corrupt.checked())==nil,
                  "invalid collection rejected on both profile and manuscript import \(index)")
            check((try? bad.write(file))==nil && (try? corrupt.save(to:project))==nil &&
                  (try? PersonalFile.read(file))==sample && (try? Notebook.read(project))==book,
                  "invalid update does not replace existing files \(index)")
            if index<3 {
                let broken=dir.appendingPathComponent("bad.luobipen")
                try JSONEncoder().encode(bad).write(to:broken)
                let invalidBook=dir.appendingPathComponent("bad.luobi")
                try JSONEncoder().encode(corrupt).write(to:invalidBook)
                check((try? PersonalFile.read(broken))==nil && (try? Notebook.read(invalidBook))==nil,
                      "directly altered JSON rejected at file boundary \(index)")
            }
        }

        var draft=book
        draft.pages[0].zones=[Zone(name:"观察",text:"丁十",area:Area(x:12,y:12,w:105,h:20))]
        let prompt=try ReportImport.prompt(draft)
        guard let raw=prompt.split(separator:"\n").first(where:{$0.first=="{"}) else{throw LuobiError("Missing local report example")}
        let snapshotURL=try Bridge.importReport(Data(raw.utf8))
        let restored=try Notebook.read(snapshotURL)
        check(!["alternatives","forms","picks","adjustment","glyphs"].contains(where:prompt.contains) &&
              restored.pages.first?.style.hand?.alternatives==choices && restored.custom==sample.glyphs,
              "field-only ChatGPT prompt keeps candidate paths private and local selections survive")
    }
    static func originalStyle(_ sample:PersonalFile)->Format {
        var f=style(sample);f.hand=nil;return f
    }
    static func optionalProfile(_ file:URL,at dir:URL)throws {
        let sample=try PersonalFile.read(file)
        guard let a=sample.traits?.alternatives,a.valid else{throw LuobiError("Profile contains no valid alternatives")}
        let old=sample
        var f=style(sample);f.face=f.hand?.base
        var plain=f;plain.hand?.alternatives=nil
        var baseline=f;baseline.hand=nil
        var count=0,different=0
        for key in a.forms.keys.sorted() {
            guard let c=key.first,let pair=a.forms[key] else{throw LuobiError("Unexpected missing form")}
            f.hand?.alternatives?.picks[key]=nil
            guard path(c,f)==path(c,plain) else{throw LuobiError("Unpicked fallback changed for "+key)}
            var paths=[Glyph]()
            for pick in 0...1 {
                f.hand?.alternatives?.picks[key]=pick
                guard let g=path(c,f),g==path(c,baseline,[key:[pair[pick]]]) else{
                    throw LuobiError("Selected form does not match single-line output for "+key)
                }
                count+=1;paths.append(g)
            }
            if paths[0] != paths[1] {different+=1}
        }
        check(count==2*a.forms.count && different>0,"all \(count) supplied alternatives render, \(different) distinct pairs")
        var selected=sample;selected.traits?.alternatives=f.hand?.alternatives
        let target=dir.appendingPathComponent("trial.luobipen")
        try selected.write(target)
        let imported=try PersonalFile.read(target)
        check(imported==selected && (try? PersonalFile.read(file))==old,"edited real profile round trip leaves the source file unchanged")
        let first=try imported.using(.plain())
        let twice=try imported.using(first)
        check(first==twice && first.custom==old.glyphs,"repeated profile import keeps exactly \(first.custom.count) original characters")
    }
    static func main()throws {
        let args=CommandLine.arguments
        guard args.count==2 || args.count==3 else{throw LuobiError("Run Tests/AlternativesChecks.sh [local.luobipen]")}
        let dir=URL(fileURLWithPath:args[1],isDirectory:true)
        guard Bridge.inbox.standardizedFileURL.path==dir.appendingPathComponent("inbox").standardizedFileURL.path else {
            throw LuobiError("Test inbox must be inside the isolated scratch directory")
        }
        let fixture=profile()
        check(fixture.glyphs.count>=24 && fixture.glyphs["测"] != nil,"generated training fixture available")
        bounds()
        try rendering(fixture)
        try profileChecks(fixture,at:dir)
        if args.count==3 {try optionalProfile(URL(fileURLWithPath:args[2]),at:dir)}
        print("Alternatives checks passed",passed)
    }
}
