import Foundation
import Darwin

protocol PlotPort: AnyObject {
    var onLine:((String)->Void)? {get set}
    var onFailure:((String)->Void)? {get set}
    var virtual:Bool {get}
    func start() throws
    func send(_ bytes:String) throws
    func close()
}

// Non-blocking writes. Darwin delivers reads on the main serial queue in order.
// No port is opened at discovery time. TIOCEXCL prevents double senders.
final class SerialPort: PlotPort {
    let virtual=false
    private let path:String
    private let baud:Int
    private var fd:Int32 = -1
    private var source:DispatchSourceRead?
    private var partial=[UInt8]()
    private var original=termios()
    var onLine:((String)->Void)?
    var onFailure:((String)->Void)?
    static func devices()->[String] {
        let entries=(try? FileManager.default.contentsOfDirectory(atPath:"/dev")) ?? []
        let prefixes=["cu.usb","cu.wch","cu.SLAB","cu.serial","cu.CH34","cu.ch34","cu.BtWriter","cu.btgrbl","cu.paixi","cu.ftdi","cu.QinHeng"]
        return entries.filter{item in prefixes.contains{item.lowercased().hasPrefix($0.lowercased())} }
            .sorted().map{"/dev/"+$0}
    }
    init(_ path:String,baud:Int=115200) { self.path=path;self.baud=baud }
    func start()throws {
        guard fd<0,[115200,57600,38400,9600].contains(baud) else {throw LuobiError("串口配置错误。")}
        fd=Darwin.open(path,O_RDWR|O_NOCTTY|O_NONBLOCK)
        guard fd>=0 else{throw LuobiError("无法打开串口。\(String(cString:strerror(errno)))")}
        guard ioctl(fd,TIOCEXCL)==0,tcgetattr(fd,&original)==0 else {
            Darwin.close(fd);fd = -1
            throw LuobiError("串口忙或设备不支持串口通信。")
        }
        var settings=original
        cfmakeraw(&settings)
        settings.c_cflag &= ~tcflag_t(CSIZE|PARENB|CSTOPB|CRTSCTS|HUPCL)
        settings.c_cflag |= tcflag_t(CS8|CLOCAL|CREAD)
        withUnsafeMutableBytes(of:&settings.c_cc) {cc in cc[Int(VMIN)]=1;cc[Int(VTIME)]=0}
        guard cfsetspeed(&settings,speed_t(baud))==0,tcsetattr(fd,TCSANOW,&settings)==0 else {
            close(); throw LuobiError("串口参数设置失败。")
        }
        tcflush(fd,TCIFLUSH)
        let input=DispatchSource.makeReadSource(fileDescriptor:fd,queue:.main)
        input.setEventHandler { [weak self] in self?.consume() }
        source=input
        input.resume()
    }
    private func consume() {
        guard fd>=0 else{return}
        var bytes=Array<UInt8>(repeating:0,count:4096)
        let n=Darwin.read(fd,&bytes,bytes.count)
        if n<0 && [EINTR,EAGAIN].contains(errno) {return}
        guard n>0 else {onFailure?("设备已断开，位置失效。请现场检查纸笔。");return}
        for c in bytes.prefix(n) {
            if fd<0 {return}
            if c==13 || c==10 {
                if !partial.isEmpty {
                    let line=String(decoding:partial,as:UTF8.self).trimmingCharacters(in:.whitespaces)
                    partial.removeAll(keepingCapacity:true)
                    if !line.isEmpty {onLine?(line)}
                }
            } else if partial.count<2048 {partial.append(c)}
            else {onFailure?("串口响应异常，请检查波特率。");return}
        }
    }
    func send(_ bytes:String)throws {
        guard fd>=0 else {throw LuobiError("连接已关闭。")}
        let data=Array(bytes.utf8)
        let n=data.withUnsafeBytes { Darwin.write(fd,$0.baseAddress,$0.count) }
        guard n==data.count else {throw LuobiError("串口写入失败，已停止发送。")}
    }
    func close() {
        source?.cancel();source=nil
        partial.removeAll()
        if fd>=0 {tcsetattr(fd,TCSANOW,&original);Darwin.close(fd);fd = -1}
    }
    deinit {close()}
}

// The virtual controller exercises the same handshake, queue, hold, reset, and
// position checks. It has no reference to a real file descriptor.
final class DemoPort: PlotPort {
    let virtual=true
    var onLine:((String)->Void)?
    var onFailure:((String)->Void)?
    var position=XYZ.zero
    var held=false
    private var opened=false
    private var tick=0
    func start()throws {opened=true}
    func close(){opened=false}
    private var status:String {
        "<\(held ? "Hold:0":"Idle")|MPos:\(fixed(position.x)),\(fixed(position.y)),\(fixed(position.z))|FS:0,0|WCO:0,0,0|Ov:100,100,100>"
    }
    private func emit(_ value:String) {
        DispatchQueue.main.async { [weak self] in if let self, self.opened {self.onLine?(value)} }
    }
    func send(_ bytes:String)throws {
        guard opened else {throw LuobiError("模拟器已断开。")}
        let line=bytes.trimmingCharacters(in:.whitespacesAndNewlines)
        switch line {
        case "$I":emit("[VER:1.1h.20190825:Luobi simulator]");emit("[OPT:V,15,128]");emit("ok")
        case "$$":
            ["$13=0","$20=0","$22=0","$23=0","$30=1000","$31=0","$32=0","$130=600.000","$131=600.000","$132=20.000","ok"].forEach(emit)
        // A query snapshots the simulator's own registers, with no USB
        // read to wait for. The controller still requests the next reading
        // on a separate turn. Unsolicited events stay asynchronous.
        case "?":onLine?(status)
        case "!":held=true;emit(status)
        case "~":held=false;emit(status)
        case "\u{18}":held=false;emit("Grbl 1.1h ['$' for help]")
        default:
            let jog=line.hasPrefix("$J=")
            for token in line.split(separator:" ") {
                guard let number=Double(token.dropFirst()),let axis=token.first else{continue}
                switch axis {
                case "X":position.x=(jog ? position.x:0)+number
                case "Y":position.y=(jog ? position.y:0)+number
                case "Z":position.z=(jog ? position.z:0)+number
                default:break
                }
            }
            // Only lengthy programs need pacing so their progress can
            // be observed. A jog is one discrete, already gated command.
            if !jog {tick+=1}
            if !jog && tick%16==0 {
                DispatchQueue.main.asyncAfter(deadline:.now()+0.007){[weak self] in self?.emit("ok")}
            } else { emit("ok") }
        }
    }
}
