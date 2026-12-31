// SPDX-License-Identifier: GPL-3.0-only
// Run from the repository root with "xcrun swift Tools/DemoPaper.swift".
// This worksheet is drawn entirely from primitives and system fonts.
import AppKit
let url = URL(fileURLWithPath:"Resources/Engine.pdf")
let mm = 72.0/25.4
var box = CGRect(x:0,y:0,width:210*mm,height:297*mm)
let pdf = CGContext(url as CFURL, mediaBox:&box, [kCGPDFContextTitle:"Luobi • Engine study",kCGPDFContextCreator:"Luobi"] as CFDictionary)!
let blue=NSColor(srgbRed:0.14,green:0.29,blue:0.66,alpha:1)
let ink=NSColor(srgbRed:0.12,green:0.17,blue:0.28,alpha:1)
let grid=NSColor(srgbRed:0.51,green:0.59,blue:0.72,alpha:1)
func label(_ text:String,_ x:Double,_ y:Double,_ size:Double=3.3,_ color:NSColor=ink,_ bold:Bool=false,center:Bool=false) {
    let a:[NSAttributedString.Key:Any]=[.font:NSFont.systemFont(ofSize:size,weight:bold ? .semibold:.regular),.foregroundColor:color]
    let t=text as NSString
    t.draw(at:CGPoint(x:x-(center ? t.size(withAttributes:a).width/2:0),y:y),withAttributes:a)
}
func rule(_ x:Double,_ y:Double,_ end:Double,_ bottom:Double,_ color:NSColor=grid,_ width:Double=0.18){
    pdf.setStrokeColor(color.cgColor);pdf.setLineWidth(width);pdf.move(to:CGPoint(x:x,y:y));pdf.addLine(to:CGPoint(x:end,y:bottom));pdf.strokePath()
}
func section(_ text:String,_ y:Double){label(text,25,y,3.5,blue,true)}
func table(_ speed:Bool) {
    let xs:[Double]=speed ? [31.155,45.045,57.485,70.015,85.005,99.995,119.975,140.035,159.515,180.005] : [23.025,46.485,69.850,93.215,116.675,140.035,163.495,186.855]
    let names=speed ? ["转速","转矩","功率","油耗量","油耗率","出水温度","机油温度","机油压力","排气温度"] : ["转速","CO","CO₂","HC","NOx","O₂","机油温度"]
    let units=speed ? ["r/min","N·m","kW","kg/h","g/kWh","°C","°C","kPa","°C"] : ["r/min","%","%","ppm","ppm","%","°C"]
    let y=speed ? 69.005:74.335, end=speed ? 143.845:134.365, rows=speed ? 10:6
    let left=xs.first!,right=xs.last!
    pdf.setFillColor(blue.cgColor);pdf.fill(CGRect(x:left,y:y-13,width:right-left,height:13))
    for i in names.indices {
        let x=(xs[i]+xs[i+1])/2
        label(names[i],x,y-11.2,2.85,.white,true,center:true)
        label(units[i],x,y-6,2.45,.white,center:true)
    }
    for x in xs {rule(x,y,x,end)}
    for i in 0...rows {let r=y+(end-y)*Double(i)/Double(rows);rule(left,r,right,r)}
}
let pages=["发动机原理","速度特性   /   实验记录","速度特性   /   数据与曲线","速度特性   /   分析与思考","排放性能   /   实验记录","排放性能   /   数据与曲线","排放性能   /   分析与思考"]
for n in 1...7 {
    pdf.beginPDFPage(nil);pdf.saveGState();pdf.translateBy(x:0,y:box.height);pdf.scaleBy(x:mm,y:-mm)
    NSGraphicsContext.current=NSGraphicsContext(cgContext:pdf,flipped:true)
    label("LUOBI    /    落笔",24.5,10,3.8,blue,true)
    label("ENGINE STUDY      /      0\(n)    —    07",140,11,2.75,blue,true)
    rule(24.469,19.177,185.505,19.177,blue,0.48)
    label("A4     /     210 × 297 mm",24.5,280,2.9,grid)
    label("开源示例用纸     ·     LUOBI",148,280,2.9,grid)
    if n != 1 && n != 7 { label(pages[n-1],24.5,25,5.2,ink,true) }
    switch n {
    case 1:
        label("ENGINE STUDY",25,66,4,blue,true)
        label("发动机原理",24,76,13,ink,true)
        label("速度特性与排放性能   /   实验记录",25,102,5)
        for (i,t) in ["班级","学号","姓名"].enumerated(){let y=136.3+Double(i)*9.2;label(t,77,y,3.7,blue);rule(96,y+7,132,y+7)}
    case 2,5:
        let d=n==2 ? 0.0:2.88
        section("01    记录信息",55)
        for (t,x,w,y) in [("地点",46.8,26.0,70.5),("日期",95.3,20.1,70.5),("指导教师",139.9,17.8,70.5),("同组成员",51.0,106.0,84.6)] {
            label(t,x-20,y+d,3.4);rule(x-1,y+d+6.4,x+w+1,y+d+6.4)
        }
        section("02    目的",n==2 ? 100:104);section("03    设备",n==2 ? 129:140);section("04    过程",n==2 ? 165:175)
    case 3,6:
        section("01    数据记录",42);table(n==3);section("02    曲线",n==3 ? 158:157)
    case 4,7:
        if n==4 {section("01    结果分析",35)}
        section(n==4 ? "02    特性比较":"01    影响因素",133)
        section(n==4 ? "03    特性与应用":"02    数据解读",197)
    default:break
    }
    NSGraphicsContext.current=nil;pdf.restoreGState();pdf.endPDFPage()
}
pdf.closePDF()
