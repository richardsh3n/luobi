import Foundation

/// Export the exact centre lines used by the Mac renderer, including local
/// rounding and fallback. No scanned words or textual content are required.
@main struct FitFaces {
    static func main() throws {
        let args=CommandLine.arguments
        guard args.count==3 else{throw LuobiError("fit-faces <alphabet.txt> <output.json>")}
        let keys=Set(try String(contentsOfFile:args[1],encoding:.utf8).filter{!$0.isWhitespace})
        var out=[String:[String:[[[Double]]]]]()
        for face in PenFace.allCases {
            for char in keys {
                if let g=PenLibrary.resolve(char,face) {
                    out[face.rawValue,default:[:]][String(char)] = g.map{line in line.map{[$0.x,$0.y]}}
                }
            }
        }
        let encoder=JSONEncoder();encoder.outputFormatting=[.sortedKeys]
        try encoder.encode(out).write(to:URL(fileURLWithPath:args[2]),options:.atomic)
    }
}
