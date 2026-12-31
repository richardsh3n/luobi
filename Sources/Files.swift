import Foundation
import AppKit
import PDFKit
import UniformTypeIdentifiers

private final class WordContent:NSObject,XMLParserDelegate {
    private var inText=false
    private var output=""
    private var tooLong=false
    func parser(_ parser:XMLParser,didStartElement tag:String,namespaceURI:String?,qualifiedName:String?,attributes:[String:String]=[:]) {
        if tag=="w:t" {inText=true}
        if tag=="w:br" || tag=="w:cr" {output+="\n"}
        if tag=="w:tab" {output+="\t"}
    }
    func parser(_ parser:XMLParser,foundCharacters string:String) {
        if inText {output+=string}
        if output.utf8.count>1_000_000 {tooLong=true;parser.abortParsing()}
    }
    func parser(_ parser:XMLParser,didEndElement tag:String,namespaceURI:String?,qualifiedName:String?) {
        if tag=="w:t" {inText=false}
        if tag=="w:p" {output+="\n"}
    }
    func read(_ url:URL)throws->String {
        let tool=Process(),pipe=Pipe()
        tool.executableURL=URL(fileURLWithPath:"/usr/bin/unzip")
        tool.arguments=["-p",url.path,"word/document.xml"]
        tool.standardOutput=pipe;tool.standardError=FileHandle.nullDevice
        try tool.run()
        var data=Data()
        while let chunk=try pipe.fileHandleForReading.read(upToCount:65536),!chunk.isEmpty {
            data+=chunk
            if data.count>32*1024*1024 {
                tool.terminate();pipe.fileHandleForReading.closeFile()
                throw LuobiError("Word 文档过大，请拆分。")
            }
        }
        tool.waitUntilExit()
        let parser=XMLParser(data:data);parser.delegate=self;parser.shouldResolveExternalEntities=false
        guard tool.terminationStatus==0,parser.parse(),!tooLong else{throw LuobiError("无法读取 DOCX 正文，请另存为未加密的 DOCX 或纯文本。")}
        return output
    }
}
enum ManuscriptFiles {
    static let ext="luobi"
    static let projectType=UTType(filenameExtension:ext) ?? .data
    static let inputTypes:[UTType]=[.plainText,.utf8PlainText,.rtf,.pdf,.image,.commaSeparatedText]
        + ["docx","md"].compactMap{UTType(filenameExtension:$0)}
    static func loadText(_ url:URL)throws ->(String,Bool) {
        let path=url.pathExtension.lowercased()
        var content="",ocr=false
        if let bytes=try url.resourceValues(forKeys:[.fileSizeKey]).fileSize,bytes>100*1024*1024 {
            throw LuobiError("文件大于 100 MB，请分段或压缩。")
        }
        if path=="pdf" {
            guard let doc=PDFDocument(url:url),!doc.isLocked else{throw LuobiError("文件打不开或已加密。")}
            guard doc.pageCount<=100 else{throw LuobiError("一次最多导入 100 页 PDF。")}
            var pages=[String]()
            for i in 0..<doc.pageCount {
                guard let p=doc.page(at:i) else {throw LuobiError("读不到 PDF 第 \(i+1) 页。")}
                var str=p.string ?? ""
                if str.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty {
                    str=try autoreleasepool{try PaperScan.recognize(PaperScan.render(p))}
                    ocr=true
                }
                pages.append(str)
            }
            content=pages.joined(separator:"\n\n")
        } else if path=="docx" {content=try WordContent().read(url)}
        else if path=="rtf" {
            let ns=try NSAttributedString(url:url,options:[.documentType:NSAttributedString.DocumentType.rtf],documentAttributes:nil)
            content=ns.string
        } else if UTType(filenameExtension:path)?.conforms(to:.image)==true {
            content=try PaperScan.recognize(PaperScan.image(url));ocr=true
        } else {
            let data=try Data(contentsOf:url)
            if data.starts(with:[255,254]) || data.starts(with:[254,255]) {content=String(data:data,encoding:.utf16) ?? ""}
            else if let str=String(data:data,encoding:.utf8){content=str}
            else {
                let gb=String.Encoding(rawValue:CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(CFStringEncodings.GB_18030_2000.rawValue)))
                content=String(data:data,encoding:gb) ?? ""
            }
        }
        content=Typesetter.text(content).trimmingCharacters(in:.newlines)
        guard !content.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty else {throw LuobiError("未提取到文字。若是空白表格，请选「导入底图」。")}
        guard content.count<=50000 else{throw LuobiError("文字超过 50,000 字，请拆分文件。")}
        return (content,ocr)
    }
    static func read(_ url:URL)throws ->Manuscript {
        guard let n=try url.resourceValues(forKeys:[.fileSizeKey]).fileSize,n<75*1024*1024 else {throw LuobiError("手稿文件过大。")}
        let doc=try JSONDecoder().decode(Manuscript.self,from:Data(contentsOf:url)).checked()
        if doc.background != nil && PaperScan.from(doc.background)==nil {throw LuobiError("手稿中的底图已损坏。")}
        return doc
    }
    static func write(_ doc:Manuscript,to url:URL)throws {
        let bytes=try JSONEncoder().encode(doc.checked())
        guard bytes.count<75*1024*1024 else{throw LuobiError("手稿超过 75 MB，建议压缩底图。")}
        try bytes.write(to:url,options:.atomic)
    }
    static func svg(_ page:PagePlan,format f:Format)throws->String {
        guard page.valid else {throw LuobiError("本页为空、有缺字或内容溢出。")}
        let w=fixed(f.width),h=fixed(f.height)
        var out="""
        <?xml version="1.0" encoding="UTF-8"?>
        <svg xmlns="http://www.w3.org/2000/svg" width="\(w)mm" height="\(h)mm" viewBox="0 0 \(w) \(h)">
        <g fill="none" stroke="#192B44" stroke-width="\(fixed(f.nib))" stroke-linecap="round" stroke-linejoin="round">
        """
        for line in page.strokes {
            out+="\n<path d=\"M"+line.map{fixed($0.x)+" "+fixed($0.y)}.joined(separator:" L")+"\"/>"
        }
        return out+"\n</g>\n</svg>\n"
    }
    static func pdf(_ pages:[PagePlan],format f:Format,underlay:CGImage?=nil)throws->Data {
        guard pages.allSatisfy({$0.missing.isEmpty && $0.warnings.isEmpty}),pages.contains(where:{!$0.strokes.isEmpty}) else {throw LuobiError("手稿为空、有缺字或区域溢出，请先处理。")}
        let unit=72/25.4
        var box=CGRect(x:0,y:0,width:f.width*unit,height:f.height*unit)
        let data=NSMutableData()
        guard let consumer=CGDataConsumer(data:data),let ctx=CGContext(consumer:consumer,mediaBox:&box,nil) else {throw LuobiError("无法创建 PDF。")}
        for p in pages {
            ctx.beginPDFPage(nil)
            if let underlay {ctx.draw(underlay,in:box)}
            ctx.translateBy(x:0,y:box.height);ctx.scaleBy(x:unit,y:-unit)
            ctx.setLineCap(.round);ctx.setLineJoin(.round)
            ctx.setStrokeColor(red:0.09,green:0.15,blue:0.24,alpha:1)
            ctx.setLineWidth(f.nib)
            for (i,s) in p.strokes.enumerated() {
                if let a=s.first {ctx.move(to:a.cg)}
                for b in s.dropFirst() {ctx.addLine(to:b.cg)}
                if i%512==511 {ctx.strokePath()}
            }
            ctx.strokePath();ctx.endPDFPage()
        }
        ctx.closePDF()
        return data as Data
    }
}
