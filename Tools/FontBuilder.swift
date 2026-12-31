import Foundation
import CoreText
@main struct Builder {
    static func main()throws {
        let args=CommandLine.arguments
        let input=URL(fileURLWithPath:args[1]),output=URL(fileURLWithPath:args[2])
        guard let provider=CGDataProvider(url:input as CFURL),let graphic=CGFont(provider) else{exit(1)}
        let font=CTFontCreateWithGraphicsFont(graphic,160,nil,nil)
        let letters=Array("发动機原理實驗報告測量數據轉速升高結果逐漸增大通過記錄後可知溫度標準值单位表格說明試電路新開機面积分析使用方法小時得到大小保持控制性能結論研究".utf16)
        var glyphIDs=[CGGlyph](repeating:0,count:letters.count)
        _=CTFontGetGlyphsForCharacters(font,letters,&glyphIDs,letters.count)
        let rects=glyphIDs.compactMap{$0==0 ? nil:CTFontCreatePathForGlyph(font,$0,nil)?.boundingBoxOfPath}
        let mid=rects.count/2
        let em=rects.map{max($0.width,$0.height)}.sorted()[mid]/0.835
        let y=rects.map(\.midY).sorted()[mid]
        print("metrics",em,y)
        let fileName=output.deletingPathExtension().lastPathComponent
        let name=CTFontCopyFullName(font) as String
        let cr=(CTFontCopyName(font,kCTFontCopyrightNameKey) as String?) ?? ""
        var text="# \(fileName), single-line derivation of \(name) under SIL Open Font License 1.1\n# \(cr)\n# Derived 2026-12-29 using Luobi HandTrace. See Licenses/ for license and credits.\n"
        var count=0,miss=0,seen=Set<UInt16>()
        let sample=Array("发动机原理实验报告测量试验数据转速升高改变时功率逐渐增大通过记录后可知结论是电压曲线转矩燃油消耗率不同的负荷下观察变化。".utf16)
        let characters=args.count>3 ? sample : Array(UInt16(0x3400)...UInt16(0x9fff))
        for v in characters {
            guard seen.insert(v).inserted,let character=UnicodeScalar(v) else {continue}
            var code=v,id=CGGlyph()
            guard CTFontGetGlyphsForCharacters(font,&code,&id,1),id>0,let path=CTFontCreatePathForGlyph(font,id,nil) else{continue}
            guard let g=HandTrace.glyph(path:path,em:em,centerY:y) else{miss+=1;continue}
            let line=g.map{stroke in stroke.map{p in "\(Int((p.x*1024).rounded())),\(Int((900-p.y*1024).rounded()))"}.joined(separator:" ")}.joined(separator:"|")
            text.append(String(character)+"\t"+line+"\n");count+=1
        }
        try text.write(to:output,atomically:true,encoding:.utf8)
        print(name,"glyphs",count,"unresolved",miss)
    }
}
