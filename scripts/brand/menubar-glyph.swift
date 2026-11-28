#!/usr/bin/env swift
// Draws the menu bar glyph of UrKey (docs/ux/menu-bar-quick-access.md §7): the brand mark's silhouette
// (a hexagonal shield with a keyhole) as a monochrome vector PDF, 18 x 18 pt. The asset catalog marks
// it as a template image, so macOS tints it for light and dark menu bars. Original artwork, no third-party
// assets.   Usage: swift scripts/brand/menubar-glyph.swift <output.pdf>
import CoreGraphics
import Foundation

let out = URL(fileURLWithPath: CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "MenuBarGlyph.pdf")
var box = CGRect(x: 0, y: 0, width: 18, height: 18)
guard let ctx = CGContext(out as CFURL, mediaBox: &box, nil) else { fatalError("cannot create the PDF") }
ctx.beginPDFPage(nil)

let path = CGMutablePath()
// Pointy-top hexagon, 15.6 pt tall.
let cx = 9.0, cy = 9.0, r = 8.2
for i in 0..<6 {
    let angle = Double.pi / 2 + Double(i) * Double.pi / 3
    let point = CGPoint(x: cx + r * cos(angle), y: cy + r * sin(angle))
    if i == 0 { path.move(to: point) } else { path.addLine(to: point) }
}
path.closeSubpath()
// Keyhole: a circle over a tapering slot, cut out with the even-odd rule.
path.addEllipse(in: CGRect(x: 9 - 2.2, y: 9.2, width: 4.4, height: 4.4))
path.move(to: CGPoint(x: 9 - 1.1, y: 9.6))
path.addLine(to: CGPoint(x: 9 + 1.1, y: 9.6))
path.addLine(to: CGPoint(x: 9 + 1.9, y: 4.6))
path.addLine(to: CGPoint(x: 9 - 1.9, y: 4.6))
path.closeSubpath()

ctx.setFillColor(CGColor(gray: 0, alpha: 1))
ctx.addPath(path)
ctx.fillPath(using: .evenOdd)
ctx.endPDFPage()
ctx.closePDF()
