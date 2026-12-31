import Foundation
import AppKit
import CoreText
import ImageIO
import UniformTypeIdentifiers

// Build from the project directory with all Sources/*.swift except Main.swift.
// Inputs are a portable pen profile and an output directory. No photographs,
// OCR transcript or controller connection are needed.
@main enum ProfileProof {
    static let experiment="保持节气门开度不变，记录各测点的转速。"
    static let diagram="以转速为横坐标，绘制有效功率曲线。"
    static let comparison="记录水温与转速的变化"

    private static func zone(_ name:String,_ text:String,_ x:Double,_ y:Double,_ w:Double,_ h:Double,
                             _ size:Double,_ pitch:Double=10,center:Bool=false)->Zone {
        var z=Zone(name:name,text:text,area:Area(x:x,y:y,w:w,h:h))
        z.size=size;z.pitch=max(size,pitch);z.center=center
        return z
    }
    private static func makeBook(_ profile:PersonalFile)throws->Notebook {
        var style=Format()
        style.choose(.a4);style.paper = .blank
        style.size=6.3;style.pitch=10.5;style.nib=0.34;style.seed=521
        var notes=Manuscript(title:"发动机原理 · 试写与计算",style:style)
        var rule=zone("标题横线","",21,37.6,168,3.2,4)
        rule.kind = .drawing;rule.paths=[[Pt(0,0.5),Pt(1,0.5)]]
        var formula=zone("功率换算式","P = \\frac{T × n}{9550}",24,145,51,23,7.4)
        formula.kind = .formula
        var records=zone("测点数据","",21,206,168,45,5.05)
        records.kind = .table
        records.table=TableSpec(rows:4,columns:3,widths:[1.03,1,1.16],
                                labels:["转速 (r/min)","转矩 (N·m)","有效功率 (kW)"],rules:true,headings:true)
        notes.zones=[
            zone("笔记标题","发动机的工作原理",21,19,115,15,11.8),
            zone("栏目","实验预习",156,24,33,8,6.3,center:true),
            rule,
            zone("观察问题","水温升高对发动机的影响",21,51,168,11,8.4),
            zone("温度与工况","在转速和负荷相同的条件下，水温升高时，\n消耗相同体积的燃油所需的时间会怎样变化？",21,68,168,26,6.35,11.5),
            zone("计算标题","转速与有效功率",21,102,168,11,8.4),
            zone("计算思路","同一转速下，转矩越大，输出功率越大。\n当转速和转矩同时变化时，要比较两者的乘积。",21,119,168,24,6.35,11.5),
            formula,
            zone("符号与单位","转矩 T 用 N·m 表示，转速 n 用 r/min 表示。\n计算得到的有效功率 P 的单位为 kW。",80,148,109,20,4.85,9.4),
            zone("表格标题","测点记录",21,184,95,13,8.4),
            records,
            zone("记录提醒","同一工况重复测量，保留每次的原始读数。",21,262,168,12,5.8)
        ]
        var form=Templates.engine(sample:false).pages[1]
        form.title="速度特性 · 实验报告套写"
        form.style.nib=0.32
        let content=[
            "实验一目的":"在节气门开度不变时，测量不同转速下的转矩和燃油消耗量，分析转速与有效功率、有效燃油消耗率的关系。",
            "实验一设备":"汽油机、测功机、油耗仪。",
            "实验一步骤":"""
            1、对照实验指导书，核对测点顺序、仪表量程和读数单位。
            2、\(experiment)待各点工况稳定后，同步读取测功机示值和冷却水出口温度。
            3、在同一工况下，重复测量消耗相同体积燃油所需的时间。保留原始读数，核对两次计时的差别，再取平均值。
            4、根据测功机读数和力臂计算转矩，再由转矩和转速计算有效功率。核对燃油消耗量的单位，求出有效燃油消耗率。
            5、\(diagram)再分别绘制转矩和有效燃油消耗率曲线，逐一核对测点与原始记录。
            """
        ]
        for i in form.zones.indices {
            if let body=content[form.zones[i].name] {form.zones[i].text=body}
        }
        guard form.zones.filter({!$0.text.isEmpty}).count==3 else {throw LuobiError("请检查原始报告模板。")}
        var b=try profile.using(Notebook(name:"个人笔迹试写",pages:[notes,form],sample:false,templateKey:"custom",preferred:0))
        for i in b.pages.indices {
            b.pages[i].style.gap=min(i==0 ? 0.62:0.36,b.pages[i].style.gap)
        }
        return try b.checked()
    }
    private static func validate(_ b:Notebook)throws {
        let audit=ProcessInfo.processInfo.environment["LUOBI_PROOF_QA"].map{URL(fileURLWithPath:$0,isDirectory:true)}
        if let audit {try FileManager.default.createDirectory(at:audit,withIntermediateDirectories:true)}
        for n in b.pages.indices {
            let doc=b.resolved(n),result=Typesetter.make(doc)
            if let issue=result.issue {throw LuobiError(issue)}
            guard result.pages.count==1,let plan=result.pages.first,!plan.strokes.isEmpty else {throw LuobiError("试写页数不符或没有笔画。")}
            guard plan.warnings.isEmpty else {throw LuobiError(plan.warnings.joined(separator:"，"))}
            guard plan.missing.isEmpty else {throw LuobiError("试写缺字 "+result.missingList)}
            guard let bounds=plan.bounds,doc.style.sheet.rect.contains(bounds.rect) else {throw LuobiError("试写笔迹越过纸边。")}
            if doc.template == .engine {
                guard let raster=PlotDrawing.background(doc) else {throw LuobiError("找不到 Resources/Engine.pdf，请从工程目录运行。")}
                let overlap=PrintedOverlap.check(plan,paper:doc,background:raster)
                guard overlap.isEmpty else {throw LuobiError("试写笔迹与表单底图重叠 \(overlap.count) 处。")}
            }
            let original=plan.slots.filter{doc.personal[String($0.char)] != nil}.count
            print("页 \(n+1)  字位 \(plan.slots.count)  收录字命中 \(original)  笔画 \(plan.strokes.count)  缺字 0  警告 0")
            print(doc.zones.compactMap{z in plan.fitSizes[z.id].map{z.name+" "+decimal($0,2)}}.joined(separator:" · "))
            if let audit {
                try PlotDrawing.preview(plan,page:doc,maxEdge:1320,backdrop:true)
                    .write(to:audit.appendingPathComponent("page-\(n+1).png"),options:.atomic)
            }
        }
        if let audit {
            try PlotDrawing.pdf(b,backdrop:true).write(to:audit.appendingPathComponent("trial.pdf"),options:.atomic)
            try PlotDrawing.pdf(b,backdrop:false).write(to:audit.appendingPathComponent("ink.pdf"),options:.atomic)
        }
    }
    private static func run()throws {
        guard CommandLine.arguments.count==3 else {throw LuobiError("用法  profile-proof 笔迹档案.luobipen 输出目录")}
        let input=URL(fileURLWithPath:CommandLine.arguments[1]),folder=URL(fileURLWithPath:CommandLine.arguments[2],isDirectory:true)
        let profile=try PersonalFile.read(input),book=try makeBook(profile)
        try validate(book)
        let image=try ProofPage(profile,book.pages[0].style).draw()
        try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
        let file=folder.appendingPathComponent("个人笔迹试写.luobi")
        try book.save(to:file)
        try FileManager.default.setAttributes([.posixPermissions:0o600],ofItemAtPath:file.path)
        let restored=try Notebook.read(file)
        guard restored==book else {throw LuobiError("试写文件重新打开后内容不一致。")}
        let proof=folder.appendingPathComponent("笔迹对照.png")
        try image.write(to:proof,options:.atomic)
        try FileManager.default.setAttributes([.posixPermissions:0o600],ofItemAtPath:proof.path)
        print("已保存 \(file.lastPathComponent) 和 \(proof.lastPathComponent)")
    }
    static func main() {
        do {try run()}
        catch {FileHandle.standardError.write(Data((error.localizedDescription+"\n").utf8));exit(1)}
    }
}

private final class ProofPage {
    let pen:PersonalFile
    let f:Format
    let ctx:CGContext
    let width=1680,height=1930
    let left=104.0,right=1576.0
    private static func rgb(_ hex:Int)->CGColor {
        CGColor(srgbRed:Double((hex>>16)&255)/255,green:Double((hex>>8)&255)/255,blue:Double(hex&255)/255,alpha:1)
    }
    private let ink=rgb(0x172433),blue=rgb(0x214FC7),copper=rgb(0xAE4D19)
    private let muted=rgb(0x5A6878),rule=rgb(0xD4DCE5),faint=rgb(0xE2E7F0)
    init(_ profile:PersonalFile,_ style:Format)throws {
        pen=profile;f=style
        guard let c=CGContext(data:nil,width:width,height:height,bitsPerComponent:8,bytesPerRow:0,space:CGColorSpace(name:CGColorSpace.sRGB)!,bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue)
        else {throw LuobiError("无法创建对照图。")}
        ctx=c
        c.setFillColor(gray:1,alpha:1);c.fill(CGRect(x:0,y:0,width:width,height:height))
        c.translateBy(x:0,y:Double(height));c.scaleBy(x:1,y:-1)
        c.setLineJoin(.round);c.setLineCap(.round)
    }
    private func line(_ x:Double,_ y:Double,_ end:Double,_ v:Double,_ color:CGColor,_ size:Double=1) {
        ctx.setStrokeColor(color);ctx.setLineWidth(size)
        ctx.move(to:CGPoint(x:x,y:y));ctx.addLine(to:CGPoint(x:end,y:v));ctx.strokePath()
    }
    private func label(_ s:String,_ x:Double,_ base:Double,_ size:Double,_ weight:NSFont.Weight,
                       _ color:CGColor,align:Double=0,mono:Bool=false)throws {
        let face=mono ? NSFont.monospacedSystemFont(ofSize:size,weight:weight):NSFont.systemFont(ofSize:size,weight:weight)
        let text=NSAttributedString(string:s,attributes:[.font:face,NSAttributedString.Key(kCTForegroundColorAttributeName as String):color])
        let row=CTLineCreateWithAttributedString(text)
        let length=CTLineGetTypographicBounds(row,nil,nil,nil)
        let start=x-length*align
        guard start>=25,start+length<=Double(width)-25,base-size>=0,base+size*0.22<Double(height) else {throw LuobiError("对照图文字超出边界 “\(s)”")}
        ctx.saveGState()
        ctx.translateBy(x:start,y:base);ctx.scaleBy(x:1,y:-1)
        ctx.textMatrix = .identity;ctx.textPosition = .zero
        CTLineDraw(row,ctx);ctx.restoreGState()
    }
    private func section(_ number:String,_ title:String,_ baseline:Double)throws {
        try label(number,left,baseline-2,31,.medium,blue,mono:true)
        try label(title,left+72,baseline,38,.semibold,ink)
    }
    private func dot(_ color:CGColor,_ text:String,_ x:Double,_ baseline:Double)throws {
        ctx.setFillColor(color);ctx.fillEllipse(in:CGRect(x:x,y:baseline-20,width:17,height:17))
        try label(text,x+31,baseline,26,.medium,color)
    }
    private enum ViewMode {case original,base,personal,classified}
    private func sample(_ string:String,_ rect:CGRect,_ mode:ViewMode,size:Double=7.5,ordinal:Int=0)throws {
        var format=f
        format.size=size
        if mode == .base {format.usePersonal=false;format.useTraits=false}
        if mode == .original {format.variation=0}
        let gap=mode == .original ? 0:min(size*0.1,max(0.10,f.gap/f.size*size))
        let chars=Array(string)
        let span=chars.reduce(0.0){$0+relativeWidth($1)*size}+Double(max(0,chars.count-1))*gap
        let scale=min(rect.height/size,rect.width/max(0.01,span))
        let origin=CGPoint(x:rect.minX+(rect.width-span*scale)*(mode == .original ? 0.5:0),y:rect.midY-size*scale/2)
        var cursor=0.0,hits=[Character:Int]()
        for (i,c) in chars.enumerated() {
            let advance=size*relativeWidth(c)
            defer {cursor+=advance+gap}
            if c.isWhitespace {continue}
            let slot=GlyphSlot(char:c,at:Pt(cursor,0),width:advance,size:size,index:i,box:Area(x:0,y:0,w:span,h:size))
            let photocopy=pen.glyphs[String(c)]
            let variant:Int
            if mode == .original,let photos=photocopy,!photos.isEmpty {
                variant=(ordinal+photos.count-Int(format.seed%65535)%photos.count)%photos.count
            } else {variant=hits[c,default:0];hits[c]=variant+1}
            guard let marks=renderSlot(slot,style:format,personal:pen.glyphs,variantIndex:variant) else {throw LuobiError("对照图缺字 “\(c)”")}
            var color=ink
            if mode == .classified {
                let cjk=(0x3400...0x9fff).contains(c.unicodeScalars.first?.value ?? 0)
                color=photocopy != nil ? blue:cjk ? copper:muted
            }
            ctx.saveGState();ctx.translateBy(x:origin.x,y:origin.y);ctx.scaleBy(x:scale,y:scale)
            ctx.setStrokeColor(color);ctx.setLineWidth(format.nib)
            ctx.addPath(PlotDrawing.inkPath(marks));ctx.strokePath()
            ctx.restoreGState()
        }
    }

    func draw()throws->Data {
        let count=pen.glyphs.values.reduce(0){$0+$1.count}
        try label("落笔   /   个人笔迹档案",left,95,30,.medium,blue)
        try label("\(pen.glyphs.count) 个字   ·   \(count) 份字形",right,95,29,.medium,muted,align:1)
        try label("笔迹对照",left,222,86,.semibold,ink)
        try label("按写字机的单线轨迹绘制",right,218,30,.regular,muted,align:1)
        line(left,271,right,271,ink,2.6)

        let preferred="水温升高气压变化分东南带流原作度发时山雨"
        var pool=[String]()
        for c in preferred.map(String.init)+pen.glyphs.keys.sorted() where !pool.contains(c) {
            if (pen.glyphs[c]?.count ?? 0)>=2 {pool.append(c)}
            if pool.count==8 {break}
        }
        let duplicates=pool.count>=4
        if !duplicates {pool=Array(pen.glyphs.keys.sorted().prefix(8))}
        try section("01","从照片提取的原字",354)
        try label(duplicates ? "每列展示同一个字的两种写法":"每格展示一个收录字形",right,352,28,.regular,muted,align:1)
        let cell=(right-left)/Double(max(1,pool.count))
        let top=392.0,h=duplicates ? 154.0:308.0
        ctx.setFillColor(Self.rgb(0xFBFCFE));ctx.fill(CGRect(x:left,y:top,width:right-left,height:308))
        for (i,c) in pool.enumerated() {
            let x=left+Double(i)*cell
            for j in 0..<(duplicates ? 2:1) {
                let y=top+Double(j)*h
                let mid=x+cell/2
                ctx.saveGState();ctx.setLineDash(phase:0,lengths:[5,8])
                line(mid,y+3,mid,y+h-3,faint);line(x+3,y+h/2,x+cell-3,y+h/2,faint)
                ctx.restoreGState()
                let side=duplicates ? 119.0:150.0
                try sample(c,CGRect(x:mid-side/2,y:y+(h-side)/2,width:side,height:side),.original,size:11,ordinal:j)
            }
            try label(c,x+cell/2,754,30,.medium,muted,align:0.5)
        }
        for i in 0...pool.count {let x=left+Double(i)*cell;line(x,top,x,top+308,rule,1.4)}
        for i in 0...(duplicates ? 2:1) {let y=top+Double(i)*h;line(left,y,right,y,rule,1.4)}
        line(left,813,right,813,rule,1.8)
        try section("02","同一句话，套用前后",893)
        try label("相同字号、字距和笔宽",right,891,28,.regular,muted,align:1)
        for (i,title) in ["基础字库","个人笔迹"].enumerated() {
            let y=938.0+Double(i)*169
            try label(title,left,y+54,32,.semibold,ink)
            try label(i==0 ? pen.face.title:"原字与补字",left,y+101,25,.regular,muted)
            try sample(ProfileProof.comparison,CGRect(x:339,y:y,width:right-339,height:115),i==0 ? .base:.personal,size:8.6)
            line(339,y+133,right,y+133,faint,1.6)
        }
        line(left,1301,right,1301,rule,1.8)
        try section("03","实验报告里的写法",1382)
        try dot(blue,"本人原字",941,1380)
        let learned=pen.traits?.base==pen.face && pen.traits?.adjustment != nil
        try dot(copper,learned ? "模型补字":pen.traits == nil ? "基础字库":"风格补字",1152,1380)
        try dot(muted,"标点",1427,1380)
        let rows=[ProfileProof.experiment,ProfileProof.diagram]
        for (j,string) in rows.enumerated() {
            let y=1446.0+Double(j)*131
            try sample(string,CGRect(x:left,y:y,width:right-left,height:66),.classified,size:6.7)
            line(left,y+91,right,y+91,rule,1.5)
        }
        let note=pen.traits==nil ? "未收录的汉字采用\(pen.face.title)。":"未收录的汉字以\(pen.face.title)为基础，按个人笔迹特征调整。"
        try label(note,left,1776,29,.regular,muted)
        try label("颜色用于标明字形来源。写字机使用同一支笔完成整页。",left,1830,29,.regular,muted)
        guard let image=ctx.makeImage() else {throw LuobiError("无法绘制对照图。")}
        let data=NSMutableData()
        guard let out=CGImageDestinationCreateWithData(data,UTType.png.identifier as CFString,1,nil) else {throw LuobiError("无法创建 PNG。")}
        CGImageDestinationAddImage(out,image,nil)
        guard CGImageDestinationFinalize(out) else {throw LuobiError("无法保存对照图。")}
        return data as Data
    }
}
