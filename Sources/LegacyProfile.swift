import Foundation

// An offline, deliberately narrow recognizer. No command sender, serial port,
// machine profile or persistence is available to this parser. It records only
// two lift levels, counts and the source line numbers of one complete stroke.
struct LegacyProfile:Equatable,Sendable {
    enum Kind:Equatable,Sendable {case z,servo}
    let kind:Kind
    let up:Double,down:Double
    let cycles:Int,rapidMoves:Int,writingMoves:Int
    let evidence:[Int] // lift, rapid, lower, draw, lift
    var displacement:Double {(1000*(down-up)).rounded()/1000}
    private static let limit=8*1024*1024

    struct Issue:LocalizedError,Sendable {
        let reason:String
        init(_ text:String){reason=text}
        var errorDescription:String? {reason}
    }

    static func read(_ url:URL)throws->Self {
        guard url.isFileURL,["nc","gcode","txt"].contains(url.pathExtension.lowercased()) else {
            throw Issue("请选择本机的 .nc、.gcode 或 .txt 文件。")
        }
        let info=try url.resourceValues(forKeys:[.fileSizeKey,.isRegularFileKey,.isSymbolicLinkKey,.volumeIsLocalKey])
        guard info.isRegularFile==true,info.isSymbolicLink != true,info.volumeIsLocal==true else {
            throw Issue("只支持本机上的普通文本文件，请先把文件保存到本机。")
        }
        guard let size=info.fileSize,size>0,size<=limit else {throw Issue("样本为空或大于 8 MB，请改选一段完整的短样本。")}
        let file=try FileHandle(forReadingFrom:url)
        defer {try? file.close()}
        var data=Data()
        while let chunk=try file.read(upToCount:65536),!chunk.isEmpty {
            guard data.count+chunk.count<=limit else {throw Issue("样本超过 8 MB。")}
            data.append(chunk)
        }
        guard data.count==size else {throw Issue("读取时文件发生变化，请重新选择。")}
        let utf16=data.starts(with:[255,254]) || data.starts(with:[254,255])
        let gb=String.Encoding(rawValue:CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(CFStringEncodings.GB_18030_2000.rawValue)))
        guard let text=String(data:data,encoding:utf16 ? .utf16:.utf8) ?? (utf16 ? nil:String(data:data,encoding:gb)) else {
            throw Issue("文本编码无法识别，请把原文件另存为 UTF-8 后重试。")
        }
        return try analyze(text,name:url.lastPathComponent)
    }

    static func analyze(_ text:String,name:String="")throws->Self {
        guard !text.isEmpty,text.utf8.count<=limit else {throw Issue("请选择不超过 8 MB 的完整文本样本。")}
        let normalized=text.replacingOccurrences(of:"\r\n",with:"\n").replacingOccurrences(of:"\r",with:"\n")
        var state=Recognition()
        try state.inspect(name)
        state.mentionedPen=false // a filename alone cannot establish pen control
        var lineNumber=0
        var content=normalized[...]
        if content.first=="\u{feff}" {content=content.dropFirst()}
        guard !content.utf8.contains(where:{$0<32 && $0 != 9 && $0 != 10}) else {throw Issue("文件含有控制字符，无法按纯文本分析。")}
        while !content.isEmpty {
            lineNumber+=1
            let boundary=content.firstIndex(of:"\n") ?? content.endIndex
            try state.line(content[..<boundary],lineNumber)
            if boundary==content.endIndex {break}
            content=content[content.index(after:boundary)...]
        }
        return try state.finish()
    }

    private struct Recognition {
        var millimeters=false,absolute=false
        var signal:Kind?
        var high:Double?,low:Double?
        var raised=true,hasMotion=false
        var activeMotion:Int?,x:Double?,y:Double?
        var cycles=0,travels=0,writes=0
        var lines=[Int]()
        var end=false,mentionedPen=false
        var annotationUp=false,annotationDown=false
        var number=0
        func issue(_ message:String)->Issue {Issue("第 \(number) 行  ·  "+message)}

        // Inspect file names and comments before stripping them, including
        // comments after M2. Some exporters mark laser jobs only in a footer.
        mutating func inspect(_ raw:String)throws {
            let key=raw.precomposedStringWithCompatibilityMapping.lowercased()
                .replacingOccurrences(of:"奎享雕刻",with:"奎享")
            if ["laser","lightburn","spindle","engrave","engraving","marking","milling","endmill","router","plasma","rpm",
                "激光","雷射","镭射","鐳射","打标","打標","主轴","主軸","切割","铣刀","銑刀","雕刻","雕铣","雕銑","刀具","$32=1"].contains(where:key.contains) {
                throw Issue("文件名或注释提到激光、打标、主轴或切削。请改选确认来自纯写字机的样本。")
            }
            annotationUp=["pen up","penup","pen_up","抬笔","抬筆"].contains(where:key.contains)
            annotationDown=["pen down","pendown","pen_down","落笔","落筆"].contains(where:key.contains)
            if annotationUp || annotationDown || ["pen plotter","servo","写字机","寫字機","舵机","舵機"].contains(where:key.contains) {
                mentionedPen=true
            }
        }
        mutating func line(_ raw:Substring,_ n:Int)throws {
            number=n
            guard n<=500_000,raw.utf8.count<=4096 else {throw issue("行数或单行长度超过可分析范围。")}
            annotationUp=false;annotationDown=false
            var bytes=[UInt8](),inComment=false
            if raw.contains("(") || raw.contains(";") {try inspect(String(raw))}
            for b in raw.utf8 {
                if b==59 && !inComment {break}
                if b==40 && !inComment {inComment=true;bytes.append(32);continue}
                if b==41 && inComment {inComment=false;continue}
                if b==40 || b==41 {throw issue("括号注释不完整或有嵌套。")}
                if inComment {continue}
                guard b==9 || (32...126).contains(b) else{throw issue("指令中出现无法识别的字符。")}
                bytes.append((97...122).contains(b) ? b-32:b)
            }
            guard !inComment else {throw issue("括号注释未闭合。")}
            if bytes.allSatisfy({$0==32 || $0==9}) {return}
            if bytes.filter({$0 != 32 && $0 != 9})==[37] {
                if signal != nil {end=true}
                return
            }
            guard !end else {throw issue("文件结束标记后仍有指令，无法确认是否拼接了多个任务。")}
            var groups=Set<Int>(),words=[UInt8:Double](),motion:Int?,dwell=false
            var i=0
            func skipSpaces(){while i<bytes.count && (bytes[i]==32 || bytes[i]==9){i+=1}}
            while i<bytes.count {
                skipSpaces()
                if i==bytes.count {break}
                let key=bytes[i];i+=1
                guard (65...90).contains(key) else {throw issue("存在宏、控制指令或无法识别的字符。")}
                skipSpaces()
                let start=i
                if i<bytes.count && (bytes[i]==43 || bytes[i]==45) {i+=1}
                var digits=0,point=false
                while i<bytes.count {
                    if (48...57).contains(bytes[i]) {digits+=1}
                    else if bytes[i]==46 && !point {point=true}
                    else {break}
                    i+=1
                }
                guard digits>0,i-start<=20,let value=Double(String(decoding:bytes[start..<i],as:UTF8.self)),value.isFinite,abs(value)<10_000_000 else {
                    throw issue("数值格式不清楚或数值过大。")
                }
                if key==71 { // G
                    guard value.rounded()==value else {throw issue("不支持该 G 指令。")}
                    let g=Int(value),group:Int
                    switch g {
                    case 21:millimeters=true;group=1
                    case 90:absolute=true;group=2
                    case 94:group=3
                    case 17:group=4
                    case 0,1:motion=g;group=5
                    case 4:dwell=true;group=5
                    case 20,91:throw issue("只支持全程毫米 G21、绝对坐标 G90 的样本。")
                    default:throw issue("含 G\(g)，无法排除坐标偏移或其他加工动作。")
                    }
                    guard groups.insert(group).inserted else {throw issue("同一行的 G 指令冲突。")}
                } else {
                    // N, X, Y, Z, F, M, S, P only.
                    guard [78,88,89,90,70,77,83,80].contains(key),words[key]==nil else {throw issue("含重复坐标、未知轴或不支持的指令。")}
                    words[key]=value
                }
            }
            if let n=words.removeValue(forKey:78),n<0 || n.rounded() != n {throw issue("行号格式无效。")}
            if dwell {
                guard words.count==1,let time=words[80],time>=0 else {throw issue("等待指令中混有其他动作。")}
                return
            }
            guard words[80]==nil else {throw issue("存在未配对的等待参数。")}
            if let m=words[77] {
                if (m==2 || m==30) && words.count==1 && groups.isEmpty {end=true;return}
                guard m==3,let value=words[83],words.count==2,motion==nil else {
                    throw issue("存在主轴、激光或无法独立确认的 M 指令。仅识别单独的 M3 S 抬落笔指令。")
                }
                try level(.servo,value)
                return
            }
            guard words[83]==nil else {throw issue("S 值没有与 M3 单独成对，无法排除功率控制。")}
            if let feed=words[70],feed<=0 {throw issue("速度无效。")}
            if let motion {activeMotion=motion}
            let a=words[88],b=words[89],z=words[90]
            guard a != nil || b != nil || z != nil else{return}
            guard let mode=activeMotion else {throw issue("位移前没有明确的 G0 或 G1 模式。")}
            if let z {
                guard a==nil && b==nil else {throw issue("Z 和 XY 同步移动，无法区分笔的状态。")}
                try level(.z,z)
            } else {
                guard signal != nil else {throw issue("XY 移动前未找到抬笔指令。")}
                guard mode==(raised ? 0:1) else {throw issue("空走 G0 和书写 G1 与抬落笔顺序不一致。")}
                let same=(a==nil || a==x) && (b==nil || b==y)
                if let a {x=a};if let b {y=b}
                if same {return}
                if !hasMotion && cycles==0 {lines.append(n)}
                hasMotion=true
                if raised {travels+=1} else {writes+=1}
            }
        }

        mutating func level(_ kind:Kind,_ input:Double)throws {
            guard millimeters,absolute else {throw issue("首次动作前需要明确的 G21 毫米和 G90 绝对坐标声明。")}
            guard signal==nil || signal==kind else {throw issue("混用了 Z 和 M3 S 两种控制方式。")}
            let value=(input*1000).rounded()/1000
            guard input==value else {throw issue("抬落笔值超过三位小数，不能准确转入设置。")}
            let expectsUp=signal==nil || !raised
            if (expectsUp && annotationDown) || (!expectsUp && annotationUp) {
                throw issue("原文件的抬落笔注释与移动顺序矛盾，无法确认。")
            }
            if kind == .servo && !(0...1000).contains(value) {throw issue("S 值超出本软件支持的范围。")}
            if signal==nil {
                signal=kind;high=value;lines=[number];return
            }
            guard hasMotion else {throw issue("两次抬落笔之间没有对应的有效 XY 移动。")}
            if raised {
                guard value != high,low==nil || low==value else {throw issue("落笔值不唯一或与抬笔值相同。")}
                low=value
                if cycles==0 {lines.append(number)}
            } else {
                guard value==high else {throw issue("未回到相同的抬笔值，疑似多档高度或功率。")}
                if cycles==0 {lines.append(number)}
                cycles+=1
            }
            raised.toggle();hasMotion=false
        }
        func finish()throws->LegacyProfile {
            guard let kind=signal,let up=high,let down=low,raised,cycles>=2,lines.count==5 else {
                throw Issue("至少需要两组完整的“抬笔 → G0 空走 → 落笔 → G1 书写 → 再抬笔”。请选含开头和结尾的短样本。")
            }
            let result=LegacyProfile(kind:kind,up:up,down:down,cycles:cycles,rapidMoves:travels,writingMoves:writes,evidence:lines)
            if kind == .z {
                guard (0.05...8).contains(abs(result.displacement)) else {throw Issue("两档 Z 的间距不在 0.05–8 mm 范围，无法作为落笔位移。")}
            } else if (up==0 && down==1000) || (up==1000 && down==0) {
                throw Issue("S0 与 S1000 的切换可能用于功率开关，无法确认属于笔控。")
            } else if !mentionedPen && (up==0 || down==0 || up==1000 || down==1000) {
                throw Issue("S 值包含 0 或 1000，且没有明确的抬笔、舵机注释，无法排除激光或主轴功率控制。")
            }
            return result
        }
    }
}
