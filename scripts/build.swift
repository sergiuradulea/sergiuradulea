// Builds assets/*.svg. Text becomes outlines, because GitHub shows SVGs as images and they can't load fonts.
// Run from the repo root: swift scripts/build.swift path/to/Inter-Variable.woff2
import CoreText
import Foundation

guard CommandLine.arguments.count == 2,
  let font = (CTFontManagerCreateFontDescriptorsFromURL(
    URL(fileURLWithPath: CommandLine.arguments[1]) as CFURL) as? [CTFontDescriptor])?.first
else { fatalError("usage: swift scripts/build.swift path/to/Inter-Variable.woff2") }

/// Outlines `text`, centred on x, sitting on baseline y.
func outline(_ text: String, _ size: CGFloat, _ weight: Int, x: CGFloat, y: CGFloat) -> String {
  let wght = 0x7767_6874
  let d = CTFontDescriptorCreateCopyWithAttributes(
    font, [kCTFontVariationAttribute: [wght: weight]] as CFDictionary)
  let attributed = NSAttributedString(
    string: text,
    attributes: [NSAttributedString.Key(kCTFontAttributeName as String): CTFontCreateWithFontDescriptor(d, size, nil)])
  let line = CTLineCreateWithAttributedString(attributed)
  let left = x - CTLineGetTypographicBounds(line, nil, nil, nil) / 2
  var out = ""
  for run in CTLineGetGlyphRuns(line) as! [CTRun] {
    let attrs = CTRunGetAttributes(run) as NSDictionary
    let f = attrs[kCTFontAttributeName] as! CTFont
    precondition((CTFontCopyFamilyName(f) as String).contains("Inter"), "fell back to another font")
    let n = CTRunGetGlyphCount(run)
    var glyphs = [CGGlyph](repeating: 0, count: n)
    var points = [CGPoint](repeating: .zero, count: n)
    CTRunGetGlyphs(run, CFRange(), &glyphs)
    CTRunGetPositions(run, CFRange(), &points)
    for (g, p) in zip(glyphs, points) {
      var t = CGAffineTransform(a: 1, b: 0, c: 0, d: -1, tx: left + p.x, ty: y)
      CTFontCreatePathForGlyph(f, g, &t)?.applyWithBlock { e in
        let q = e.pointee.points
        func s(_ i: Int) -> String { String(format: "%.2f %.2f", q[i].x, q[i].y) }
        switch e.pointee.type {
        case .moveToPoint: out += "M" + s(0)
        case .addLineToPoint: out += "L" + s(0)
        case .addQuadCurveToPoint: out += "Q" + s(0) + " " + s(1)
        case .addCurveToPoint: out += "C" + s(0) + " " + s(1) + " " + s(2)
        case .closeSubpath: out += "Z"
        @unknown default: fatalError()
        }
      }
    }
  }
  return out
}

/// A notch hanging from the top edge: 12-unit flares at the top, rounded corners at the bottom.
/// Every size has the same commands, so one can animate into another.
func notch(width: CGFloat, height: CGFloat) -> String {
  let l = 440 - width / 2, r = 440 + width / 2, c: CGFloat = height > 100 ? 36 : 14
  return "M\(l - 12) 0Q\(l) 0 \(l) 12L\(l) \(height - c)Q\(l) \(height) \(l + c) \(height)"
    + "L\(r - c) \(height)Q\(r) \(height) \(r) \(height - c)L\(r) 12Q\(r) 0 \(r + 12) 0Z"
}

func save(_ name: String, _ svg: String) throws {
  try svg.write(toFile: "assets/\(name).svg", atomically: true, encoding: .utf8)
}

for (theme, field, ink, mid) in [("light", "#f5f5f7", "#1d1d1f", "#a1a1a6"), ("dark", "#2c2c2e", "#f5f5f7", "#8e8e93")] {
  // The moving notch is one path, so it has no seams. Reduced motion swaps it for the same shape, already open.
  let closed = notch(width: 200, height: 36), open = notch(width: 660, height: 236)
  try save("banner-\(theme)", """
    <svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 880 300" role="img" aria-label="Sergiu Radulea, cloud and security architect">
    <style>
    .still { display: none }
    .name, .role { animation: show 600ms cubic-bezier(.32,.72,0,1) 1000ms backwards }
    .role { animation-delay: 1120ms }
    @keyframes show { from { opacity: 0; transform: translateY(-10px) } }
    @media (prefers-reduced-motion: reduce) {
      .still { display: inline }
      .moving { display: none }
      .name, .role { animation: none }
    }
    </style>
    <rect width="880" height="300" rx="16" fill="\(field)"/>
    <path class="still" d="\(open)"/>
    <path class="moving" d="\(open)"><animate attributeName="d" dur="1.5s" values="\(closed);\(closed);\(open)" keyTimes="0;.4;1" calcMode="spline" keySplines="0 0 1 1;.32 .72 0 1"/></path>
    <path class="name" fill="#f5f5f7" d="\(outline("Sergiu Radulea", 64, 600, x: 440, y: 120))"/>
    <path class="role" fill="#a1a1a6" d="\(outline("Cloud and security architect", 32, 400, x: 440, y: 172))"/>
    </svg>
    """)

  // Each file includes half the gap between the tiles, so two 50% images fill the row exactly.
  func tile(_ name: String, left: Bool, _ mark: String) throws {
    try save("\(name.lowercased())-\(theme)", """
      <svg xmlns="http://www.w3.org/2000/svg" viewBox="\(left ? 0 : -10) 0 440 280" role="img" aria-label="\(name)">
      <rect width="430" height="280" rx="16" fill="\(field)"/>
      \(mark)
      <path fill="\(ink)" d="\(outline(name, 36, 600, x: 215, y: 226))"/>
      </svg>
      """)
  }
  // Lampion's own mark, in one colour.
  try tile("Lampion", left: true, """
    <g transform="translate(128.3 22) scale(.68)"><path d="M68 52V138A64 64 0 0 0 187.4 170" fill="none" stroke="\(ink)" stroke-width="28" stroke-linecap="round"/><circle cx="142" cy="122" r="31" fill="\(mid)"/><circle cx="134" cy="114" r="31" fill="\(ink)"/></g>
    """)
  // A MacBook with its notch cut out of the screen.
  try tile("visor", left: false, """
    <path fill="\(ink)" d="M149 50H188V56Q188 62 194 62H236Q242 62 242 56V50H281Q293 50 293 62V143H137V62Q137 50 149 50ZM121 149H309V151Q309 159 301 159H129Q121 159 121 151Z"/>
    """)
}
