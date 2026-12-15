// Builds assets/*.svg from the images in this folder (the wallpapers were made with Codex).
// The refraction is worked out here, pixel by pixel: live glass effects don't work in every browser.
// The text stays real text, so Apple devices show it in San Francisco. SF itself is never embedded.
// Run from the repo root: swift -O scripts/build.swift
import CoreGraphics
import Foundation
import ImageIO

let scale = 2.0  // pixels per SVG unit
let srgb = CGColorSpace(name: CGColorSpace.sRGB)!
let noAlpha = CGImageAlphaInfo.noneSkipLast.rawValue

/// A picture as three colour channels, each 0...1.
struct Picture {
  let w: Int, h: Int
  var channels: [[Double]]
}

/// A capsule, in SVG units.
struct Panel {
  let x, y, w, h: Double
}

/// Cuts `crop` (in wallpaper pixels) out of a wallpaper, at `w` x `h` SVG units.
func load(_ path: String, crop: CGRect, w: Double, h: Double) -> Picture {
  let src = CGImageSourceCreateWithURL(URL(fileURLWithPath: path) as CFURL, nil)!
  let image = CGImageSourceCreateImageAtIndex(src, 0, nil)!.cropping(to: crop)!
  let pw = Int(w * scale), ph = Int(h * scale)
  var px = [UInt8](repeating: 0, count: pw * ph * 4)
  let ctx = CGContext(
    data: &px, width: pw, height: ph, bitsPerComponent: 8, bytesPerRow: pw * 4, space: srgb, bitmapInfo: noAlpha)!
  ctx.interpolationQuality = .high
  ctx.draw(image, in: CGRect(x: 0, y: 0, width: pw, height: ph))
  return Picture(w: pw, h: ph, channels: (0..<3).map { c in (0..<pw * ph).map { Double(px[$0 * 4 + c]) / 255 } })
}

/// Three box blurs, close to a Gaussian.
func blur(_ input: [Double], w W: Int, h H: Int, radius r: Int) -> [Double] {
  var a = input
  for _ in 0..<3 {
    for (count, length, step, stride) in [(H, W, 1, W), (W, H, W, 1)] {
      var b = a
      for line in 0..<count {
        let o = line * stride
        func at(_ i: Int) -> Double { a[o + min(max(i, 0), length - 1) * step] }
        var sum = (-r...r).reduce(0) { $0 + at($1) }
        for i in 0..<length {
          b[o + i * step] = sum / Double(2 * r + 1)
          sum += at(i + r + 1) - at(i - r)
        }
      }
      a = b
    }
  }
  return a
}

func sample(_ a: [Double], w W: Int, h H: Int, _ x: Double, _ y: Double) -> Double {
  let x = min(max(x, 0), Double(W) - 1.001), y = min(max(y, 0), Double(H) - 1.001)
  let i = Int(x), j = Int(y), u = x - Double(i), v = y - Double(j), k = j * W + i
  return (a[k] * (1 - u) + a[k + 1] * u) * (1 - v) + (a[k + W] * (1 - u) + a[k + W + 1] * u) * v
}

func mix(_ a: Double, _ b: Double, _ t: Double) -> Double { a + (b - a) * t }

/// How one theme's glass looks: what it tints towards, how much, and how bright its rim is.
struct Glass {
  let tone, tint, rim, shadow: Double
}

/// Frosted glass: blurred, a little more colourful, then tinted so text stays readable.
func frost(_ wall: Picture, _ g: Glass) -> Picture {
  var out = wall
  out.channels = wall.channels.map { blur($0, w: wall.w, h: wall.h, radius: 12) }
  for k in 0..<wall.w * wall.h {
    let c = out.channels.map { $0[k] }
    let grey = 0.2126 * c[0] + 0.7152 * c[1] + 0.0722 * c[2]
    for i in 0..<3 { out.channels[i][k] = mix(min(max(mix(grey, c[i], 1.25), 0), 1), g.tone, g.tint) }
  }
  return out
}

/// The whole picture as seen through the capsule. The SVG clips it to the capsule.
func refract(_ wall: Picture, _ frosted: Picture, _ panel: Panel, _ g: Glass) -> Picture {
  let r = panel.h / 2, cy = panel.y + r
  let bezel = r * 0.48, base = r * 0.25, ior = 1.5  // a domed edge on a flat slab
  var out = wall
  for j in 0..<wall.h {
    for i in 0..<wall.w {
      let x = (Double(i) + 0.5) / scale, y = (Double(j) + 0.5) / scale
      let ax = min(max(x, panel.x + r), panel.x + panel.w - r)  // nearest point on the capsule's spine
      let dx = x - ax, dy = y - cy, len = max(hypot(dx, dy), 1e-6)
      let nx = dx / len, ny = dy / len
      let depth = max(r - len, 0)  // distance in from the edge
      let t = min(depth / bezel, 1), u = 1 - t
      let height = pow(1 - pow(u, 4), 0.25)
      let slope = t < 1 ? min(pow(u, 3) / pow(max(1 - pow(u, 4), 1e-6), 0.75), 12) : 0
      let angle = atan(slope), bent = asin(sin(angle) / ior)
      let shift = (height * bezel + base) * tan(angle - bent)  // Snell's law: the edge pulls the view inwards
      let sx = (x - nx * shift) * scale - 0.5, sy = (y - ny * shift) * scale - 0.5
      let amount = t * t * (3 - 2 * t)
      let facing = abs(nx * 0.5 + ny * 0.866)  // light from the top left, and its reflection opposite
      for c in 0..<3 {
        var v = mix(
          sample(wall.channels[c], w: wall.w, h: wall.h, sx, sy),
          sample(frosted.channels[c], w: wall.w, h: wall.h, sx, sy), amount)
        v = mix(v, 1, g.rim * pow(facing, 2) * exp(-depth / 1.4))
        v = mix(v, 1, g.rim * 0.16 * exp(-depth / 7))
        out.channels[c][j * wall.w + i] = v
      }
    }
  }
  return out
}

func jpeg(_ p: Picture, quality: Double = 0.88) -> String {
  var px = [UInt8](repeating: 255, count: p.w * p.h * 4)
  for c in 0..<3 {
    for k in 0..<p.w * p.h { px[k * 4 + c] = UInt8(min(max(p.channels[c][k], 0), 1) * 255 + 0.5) }
  }
  let ctx = CGContext(
    data: &px, width: p.w, height: p.h, bitsPerComponent: 8, bytesPerRow: p.w * 4, space: srgb, bitmapInfo: noAlpha)!
  let data = NSMutableData()
  let dest = CGImageDestinationCreateWithData(data, "public.jpeg" as CFString, 1, nil)!
  CGImageDestinationAddImage(dest, ctx.makeImage()!, [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary)
  precondition(CGImageDestinationFinalize(dest))
  return "data:image/jpeg;base64," + (data as Data).base64EncodedString()
}

/// Every capsule has the same commands, so one can animate into another.
func capsule(_ x: Double, _ y: Double, _ w: Double, _ h: Double) -> String {
  let r = h / 2, k = r * 0.5523
  let l = x + r, e = x + w - r
  return "M\(l) \(y)L\(e) \(y)C\(e + k) \(y) \(x + w) \(y + r - k) \(x + w) \(y + r)"
    + "C\(x + w) \(y + r + k) \(e + k) \(y + h) \(e) \(y + h)L\(l) \(y + h)"
    + "C\(l - k) \(y + h) \(x) \(y + r + k) \(x) \(y + r)C\(x) \(y + r - k) \(l - k) \(y) \(l) \(y)Z"
}

func save(_ name: String, _ svg: String) throws {
  try svg.write(toFile: "assets/\(name).svg", atomically: true, encoding: .utf8)
}

let font = "font-family: -apple-system, BlinkMacSystemFont, system-ui, 'Segoe UI', Roboto, 'Helvetica Neue', Arial, sans-serif"
let shadowBlur = """
  <filter id="blur" x="-20%" y="-40%" width="140%" height="200%"><feGaussianBlur stdDeviation="14"/></filter>
  """

/// The shadow, the glass and its bright edge. `inside` is what shows through the capsule.
func pane(_ id: String, _ shape: String, _ g: Glass, inside: String, animate: String = "") -> String {
  """
  <g class="\(id)">
  <clipPath id="\(id)"><path d="\(shape)">\(animate)</path></clipPath>
  <path class="shadow" d="\(shape)" transform="translate(0 8)" opacity="\(g.shadow)" filter="url(#blur)">\(animate)</path>
  <g clip-path="url(#\(id))">\(inside)</g>
  <path d="\(shape)" fill="none" stroke="#fff" stroke-opacity="\(g.rim * 0.45)">\(animate)</path>
  </g>
  """
}

let visorIcon = "data:image/png;base64," + (try Data(contentsOf: URL(fileURLWithPath: "scripts/visor-icon.png"))).base64EncodedString()

for (theme, ink, g) in [
  ("light", "#1d1d1f", Glass(tone: 1, tint: 0.5, rim: 1, shadow: 0.28)),
  ("dark", "#ffffff", Glass(tone: 0.04, tint: 0.5, rim: 0.8, shadow: 0.6)),
] {
  let path = "scripts/wall-\(theme).png"

  // Banner
  let wall = load(path, crop: CGRect(x: 0, y: 250, width: 1536, height: 524), w: 880, h: 300)
  let frosted = frost(wall, g)
  let panel = Panel(x: 120, y: 76, w: 640, h: 176)
  let open = capsule(panel.x, panel.y, panel.w, panel.h)
  let closed = capsule(365, 2, 150, 24)  // hidden behind the notch
  let morph = """
    <animate attributeName="d" dur="1.6s" values="\(closed);\(closed);\(open)" keyTimes="0;.375;1" calcMode="spline" keySplines="0 0 1 1;.32 .72 0 1"/>
    """
  // While it opens, the glass is only frosted: the refraction is right for the final shape alone, so it fades in as it settles.
  let inside = "<use href=\"#frosted\"/><use class=\"lens\" href=\"#glass\"/>"
  // Width 170, height 28, with small flares where it meets the top edge.
  let notch = "M347 0Q355 0 355 8V16Q355 28 367 28H513Q525 28 525 16V8Q525 0 533 0Z"
  try save("banner-\(theme)", """
    <svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 880 300" role="img" aria-label="Sergiu Radulea, cloud and security architect">
    <style>
    text { \(font); text-anchor: middle }
    .still { display: none }
    .name, .role { animation: show 600ms cubic-bezier(.32,.72,0,1) 1100ms backwards }
    .role { animation-delay: 1220ms }
    .shadow { animation: fade 500ms ease-out 700ms backwards }
    .lens { animation: fade 500ms ease-out 1100ms backwards }
    @keyframes fade { from { opacity: 0 } }
    @keyframes show { from { opacity: 0; transform: translateY(-8px) } }
    @media (prefers-reduced-motion: reduce) {
      .still { display: inline }
      .moving { display: none }
      .name, .role, .shadow, .lens { animation: none }
    }
    </style>
    <defs>
    <image id="frosted" width="880" height="300" href="\(jpeg(frosted, quality: 0.6))"/>
    <image id="glass" width="880" height="300" href="\(jpeg(refract(wall, frosted, panel, g)))"/>
    \(shadowBlur)
    <clipPath id="screen"><rect width="880" height="300" rx="16"/></clipPath>
    </defs>
    <g clip-path="url(#screen)">
    <image width="880" height="300" href="\(jpeg(wall))"/>
    \(pane("still", open, g, inside: inside))
    \(pane("moving", open, g, inside: inside, animate: morph))
    <path d="\(notch)"/>
    <text class="name" x="440" y="162" font-size="60" font-weight="600" fill="\(ink)">Sergiu Radulea</text>
    <text class="role" x="440" y="209" font-size="32" font-weight="500" fill="\(ink)">Cloud and security architect</text>
    </g>
    </svg>
    """)

  // App buttons. Side by side they show one strip of wallpaper. Each file includes half the gap
  // between them, so two 50% images fill the row exactly.
  func button(_ name: String, left: Bool, textWidth: Double, icon: String, top: Double = 376, size: Double = 44) throws {
    let unit = 1536.0 / 880
    let wall = load(
      path, crop: CGRect(x: left ? 0 : 440 * unit, y: top, width: 420 * unit, height: 200 * unit), w: 420, h: 200)
    let panel = Panel(x: 36, y: 40, w: 348, h: 120)
    let x = 210 - (76 + 18 + textWidth) / 2  // textWidth: the name in San Francisco, to centre it with its icon
    try save("\(name.lowercased().replacingOccurrences(of: " ", with: "-"))-\(theme)", """
      <svg xmlns="http://www.w3.org/2000/svg" viewBox="\(left ? 0 : -10) 0 430 200" role="img" aria-label="\(name)">
      <style>text { \(font) }</style>
      <defs>
      \(shadowBlur)
      <clipPath id="screen"><rect width="420" height="200" rx="16"/></clipPath>
      <clipPath id="icon"><rect width="76" height="76" rx="17"/></clipPath>
      </defs>
      <g clip-path="url(#screen)">
      <image width="420" height="200" href="\(jpeg(wall))"/>
      \(pane("pane", capsule(panel.x, panel.y, panel.w, panel.h), g, inside: "<image width=\"420\" height=\"200\" href=\"\(jpeg(refract(wall, frost(wall, g), panel, g)))\"/>"))
      <g transform="translate(\(x) 62)">\(icon)</g>
      <text x="\(x + 94)" y="\(115 - (44 - size) / 3)" font-size="\(size)" font-weight="600" fill="\(ink)">\(name)</text>
      </g>
      </svg>
      """)
  }
  // Lampion's app icon, redrawn at its own proportions.
  try button("Lampion", left: true, textWidth: 171, icon: """
    <g clip-path="url(#icon)"><g transform="scale(.07421875)"><rect width="1024" height="1024" fill="#d3e5cd"/><g transform="translate(91.6 81.5) scale(3.286)"><path d="M68 52V138A64 64 0 0 0 187.4 170" fill="none" stroke="#1c2a21" stroke-width="28" stroke-linecap="round"/><circle cx="142" cy="122" r="31" fill="#efc25a"/><circle cx="134" cy="114" r="31" fill="#1c2a21"/></g></g></g>
    """)
  // visor's app icon. Its picture has a clear margin, so it is drawn larger to match.
  try button("visor", left: false, textWidth: 93, icon: "<image x=\"-10\" y=\"-9\" width=\"96\" height=\"96\" href=\"\(visorIcon)\"/>")

  // The factories, in a second row from lower down the wallpaper. Their names are longer, so the text is smaller.
  // Factory roof inside a browser window, and inside a phone.
  try button("Web factory", left: true, textWidth: 185, icon: """
    <g clip-path="url(#icon)"><rect width="76" height="76" fill="#f5f5f7"/><rect x="13" y="17" width="50" height="42" rx="7" fill="none" stroke="#1d1d1f" stroke-width="4"/><path d="M13 28H63" stroke="#1d1d1f" stroke-width="4"/><path d="M22 52V42L30 37V42L38 37V42L46 37V33H53V52Z" fill="#1d1d1f"/></g>
    """, top: 560, size: 34)
  try button("iOS factory", left: false, textWidth: 170, icon: """
    <g clip-path="url(#icon)"><rect width="76" height="76" fill="#1d1d1f"/><rect x="23" y="11" width="30" height="54" rx="8" fill="none" stroke="#f5f5f7" stroke-width="4"/><path d="M28 58V46L33 42.5V46L38 42.5V46L43 42.5V36H48V58Z" fill="#f5f5f7"/></g>
    """, top: 560, size: 34)
}
