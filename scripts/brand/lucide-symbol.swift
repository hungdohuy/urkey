#!/usr/bin/env swift
// Turns Lucide outlines into SF Symbols template SVGs; called by lucide-icons.mjs. Symbol images can only be filled
// shapes, so the 2 px round strokes are expanded into outlines with CoreGraphics.
// stdin: [{name, fill, shapes: [{tag, attributes}]}]   stdout: {name: svg}
import CoreGraphics
import Foundation

struct Shape: Decodable { let tag: String; let attributes: [String: String] }
struct Icon: Decodable { let name: String; let fill: Bool; let shapes: [Shape] }

func fail(_ message: String) -> Never { FileHandle.standardError.write(Data("\(message)\n".utf8)); exit(1) }

/// SVG path data (all commands Lucide uses, arcs included) as a CGPath.
func parse(_ d: String) -> CGPath {
    let path = CGMutablePath(), chars = Array(d)
    var i = 0
    func skip() { while i < chars.count, chars[i] == " " || chars[i] == "," || chars[i] == "\n" { i += 1 } }
    func number() -> CGFloat {
        skip()
        var text = "", dot = false
        while i < chars.count {
            let c = chars[i]
            if c == "-" || c == "+" { if !text.isEmpty, text.last != "e" { break } }
            else if c == "." { if dot { break }; dot = true }
            else if !(c.isNumber || c == "e") { break }
            text.append(c); i += 1
        }
        guard let value = Double(text) else { fail("bad number in path: \(d)") }
        return CGFloat(value)
    }
    func flag() -> Bool { skip(); defer { i += 1 }; return chars[i] == "1" }
    var command: Character = "M", start = CGPoint.zero, control: CGPoint?, quad: CGPoint?
    while true {
        skip()
        guard i < chars.count else { return path }
        if chars[i].isLetter { command = chars[i]; i += 1 }
        let from = path.isEmpty ? .zero : path.currentPoint, relative = command.isLowercase
        func point() -> CGPoint {
            let x = number(), y = number()
            return relative ? CGPoint(x: from.x + x, y: from.y + y) : CGPoint(x: x, y: y)
        }
        func mirrored(_ c: CGPoint?) -> CGPoint { c.map { CGPoint(x: 2 * from.x - $0.x, y: 2 * from.y - $0.y) } ?? from }
        var nextControl: CGPoint?, nextQuad: CGPoint?
        switch command.lowercased() {
        case "m": start = point(); path.move(to: start); command = relative ? "l" : "L"
        case "l": path.addLine(to: point())
        case "h": let x = number(); path.addLine(to: CGPoint(x: relative ? from.x + x : x, y: from.y))
        case "v": let y = number(); path.addLine(to: CGPoint(x: from.x, y: relative ? from.y + y : y))
        case "c": let a = point(), b = point(), e = point(); path.addCurve(to: e, control1: a, control2: b); nextControl = b
        case "s": let a = mirrored(control), b = point(), e = point(); path.addCurve(to: e, control1: a, control2: b); nextControl = b
        case "q": let a = point(), e = point(); path.addQuadCurve(to: e, control: a); nextQuad = a
        case "t": let a = mirrored(quad), e = point(); path.addQuadCurve(to: e, control: a); nextQuad = a
        case "a":
            let rx = number(), ry = number(), turn = number() * .pi / 180, large = flag(), sweep = flag()
            arc(path, from: from, to: point(), rx: abs(rx), ry: abs(ry), turn: turn, large: large, sweep: sweep)
        case "z": path.closeSubpath(); path.move(to: start)
        default: fail("unknown path command \(command)")
        }
        control = nextControl; quad = nextQuad
    }
}

/// SVG 2, appendix B.2.4: endpoint to centre parameters.
func arc(_ path: CGMutablePath, from p: CGPoint, to q: CGPoint, rx: CGFloat, ry: CGFloat, turn: CGFloat, large: Bool, sweep: Bool) {
    guard p != q else { return }
    guard rx > 0, ry > 0 else { return path.addLine(to: q) }
    let c = cos(turn), s = sin(turn), dx = (p.x - q.x) / 2, dy = (p.y - q.y) / 2
    let x = c * dx + s * dy, y = -s * dx + c * dy
    let grow = max(1, sqrt(x * x / (rx * rx) + y * y / (ry * ry))), a = rx * grow, b = ry * grow
    let below = a * a * y * y + b * b * x * x
    let k = (large == sweep ? -1 : 1) * sqrt(max(0, (a * a * b * b - below) / below))
    let ux = k * a * y / b, uy = -k * b * x / a
    let begin = atan2((y - uy) / b, (x - ux) / a)
    var sweepAngle = atan2((-y - uy) / b, (-x - ux) / a) - begin
    if sweep, sweepAngle < 0 { sweepAngle += 2 * .pi } else if !sweep, sweepAngle > 0 { sweepAngle -= 2 * .pi }
    let transform = CGAffineTransform(translationX: c * ux - s * uy + (p.x + q.x) / 2, y: s * ux + c * uy + (p.y + q.y) / 2)
        .rotated(by: turn).scaledBy(x: a, y: b)
    path.addRelativeArc(center: .zero, radius: 1, startAngle: begin, delta: sweepAngle, transform: transform)
}

func outline(_ shape: Shape) -> CGPath {
    func value(_ key: String) -> CGFloat { CGFloat(Double(shape.attributes[key] ?? "0") ?? 0) }
    switch shape.tag {
    case "path": return parse(shape.attributes["d"] ?? "")
    case "circle":
        let r = value("r")
        return CGPath(ellipseIn: CGRect(x: value("cx") - r, y: value("cy") - r, width: 2 * r, height: 2 * r), transform: nil)
    case "ellipse":
        return CGPath(ellipseIn: CGRect(x: value("cx") - value("rx"), y: value("cy") - value("ry"), width: 2 * value("rx"), height: 2 * value("ry")), transform: nil)
    case "rect":
        let rx = shape.attributes["rx"] == nil ? value("ry") : value("rx")
        let ry = shape.attributes["ry"] == nil ? value("rx") : value("ry")
        return CGPath(roundedRect: CGRect(x: value("x"), y: value("y"), width: value("width"), height: value("height")), cornerWidth: rx, cornerHeight: ry, transform: nil)
    case "line":
        let path = CGMutablePath()
        path.move(to: CGPoint(x: value("x1"), y: value("y1"))); path.addLine(to: CGPoint(x: value("x2"), y: value("y2")))
        return path
    case "polyline", "polygon":
        return parse("M" + (shape.attributes["points"] ?? "") + (shape.tag == "polygon" ? "z" : ""))
    default: fail("unknown shape \(shape.tag)")
    }
}

func svg(_ path: CGPath) -> String {
    var out = ""
    func f(_ p: CGPoint) -> String { String(format: "%.3f %.3f", p.x, p.y) }
    path.applyWithBlock { element in
        let e = element.pointee, p = e.points
        switch e.type {
        case .moveToPoint: out += "M\(f(p[0]))"
        case .addLineToPoint: out += "L\(f(p[0]))"
        case .addQuadCurveToPoint: out += "Q\(f(p[0])) \(f(p[1]))"
        case .addCurveToPoint: out += "C\(f(p[0])) \(f(p[1])) \(f(p[2]))"
        case .closeSubpath: out += "Z"
        @unknown default: fail("unknown path element")
        }
    }
    return out
}

// The template: at 100 pt text, capital letters are 70.459 high. In the medium scale the 24 px art becomes 118 wide (20 pt next
// to 17 pt text), centred on the capital letters like Apple's symbols; small and large keep Apple's proportions.
let capHeight: CGFloat = 70.459
let rows: [(name: String, baseline: CGFloat, width: CGFloat)] = [("S", 696, 93), ("M", 1126, 118), ("L", 1556, 151)]
func template(_ icon: Icon) -> String {
    var solid: CGPath?
    for shape in icon.shapes {
        let path = outline(shape)
        var piece = path.copy(strokingWithWidth: 2, lineCap: .round, lineJoin: .round, miterLimit: 4).normalized(using: .winding)
        if icon.fill { piece = piece.union(path, using: .winding) }
        solid = solid?.union(piece, using: .winding) ?? piece
    }
    guard let solid else { fail("\(icon.name) is empty") }
    var guides = "", symbols = ""
    let left: CGFloat = 1400
    for row in rows {
        let scale = row.width / 24, top = row.baseline - capHeight
        var place = CGAffineTransform(translationX: left, y: row.baseline - capHeight / 2 - row.width / 2).scaledBy(x: scale, y: scale)
        guard let art = solid.copy(using: &place) else { fail("\(icon.name) cannot be scaled") }
        for (id, y) in [("Baseline", row.baseline), ("Capline", top)] {
            guides += String(format: "<line id=\"%@-%@\" x1=\"263\" x2=\"3036\" y1=\"%.3f\" y2=\"%.3f\"/>", id, row.name, y, y)
        }
        for (id, x) in [("left", left), ("right", left + row.width)] {
            guides += String(format: "<line id=\"%@-margin-Regular-%@\" x1=\"%.3f\" x2=\"%.3f\" y1=\"%.3f\" y2=\"%.3f\"/>", id, row.name, x, x, top - 25, row.baseline + 25)
        }
        symbols += "<g id=\"Regular-\(row.name)\"><path d=\"\(svg(art))\"/></g>"
    }
    return """
    <?xml version="1.0" encoding="UTF-8"?>
    <svg xmlns="http://www.w3.org/2000/svg" width="3300" height="2200">
    <!-- Lucide "\(icon.name)" (ISC, Lucide-LICENSE.txt). Generated by scripts/brand/lucide-icons.mjs. -->
    <g id="Notes"><rect id="artboard" width="3300" height="2200" fill="none"/><text id="template-version" x="3036" y="1933">Template v.3.0</text></g>
    <g id="Guides" fill="none">\(guides)</g>
    <g id="Symbols">\(symbols)</g>
    </svg>

    """
}

let icons = try JSONDecoder().decode([Icon].self, from: FileHandle.standardInput.readDataToEndOfFile())
let output = Dictionary(uniqueKeysWithValues: icons.map { ($0.name, template($0)) })
FileHandle.standardOutput.write(try JSONEncoder().encode(output))
