import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif

// Reconnaître une page imprimée d’après la forme de son encre, puis le mot montré.
// Tout se calcule sur l’iPhone : aucun modèle à télécharger, aucune image gardée ou envoyée.

struct GrayImage {
    let width: Int
    let height: Int
    var pixels: [UInt8]

    init(width: Int, height: Int, pixels: [UInt8]) {
        self.width = width
        self.height = height
        self.pixels = pixels
    }

    // L’image de l’appareil photo, réduite de moitié. Ses lignes peuvent porter un reste à la fin.
    init(halving source: UnsafePointer<UInt8>, width: Int, height: Int, stride: Int) {
        let w = width / 2, h = height / 2
        let half = [UInt8](unsafeUninitializedCapacity: w * h) { out, count in
            for y in 0..<h {
                let top = source + 2 * y * stride, low = top + stride, to = out.baseAddress! + y * w
                for x in 0..<w {
                    let sum = UInt16(top[2 &* x]) &+ UInt16(top[2 &* x &+ 1]) &+ UInt16(low[2 &* x]) &+ UInt16(low[2 &* x &+ 1])
                    to[x] = UInt8(truncatingIfNeeded: (sum &+ 2) >> 2)
                }
            }
            count = w * h
        }
        self.init(width: w, height: h, pixels: half)
    }

    // Flou léger sur sept points, en nombres entiers. Les bords se répètent.
    func blurred(_ side: [Int32]) -> GrayImage {
        let w = width, h = height
        let k0 = UInt16(side[0]), k1 = UInt16(side[1]), k2 = UInt16(side[2]), k3 = UInt16(side[3])
        func mix(_ from: UnsafePointer<UInt8>, _ reach: Int, _ length: Int, _ to: UnsafeMutablePointer<UInt8>) {
            for i in 0..<length {
                let p = from + i
                var sum = k0 &* UInt16(p[0])
                sum &+= k1 &* (UInt16(p[-reach]) &+ UInt16(p[reach]))
                sum &+= k2 &* (UInt16(p[-2 &* reach]) &+ UInt16(p[2 &* reach]))
                sum &+= k3 &* (UInt16(p[-3 &* reach]) &+ UInt16(p[3 &* reach]))
                to[i] = UInt8(truncatingIfNeeded: (sum &+ 128) >> 8)
            }
        }
        // Trois lignes de plus en haut et en bas, pour que la seconde passe n’ait aucun bord à traiter.
        let middle = [UInt8](unsafeUninitializedCapacity: w * (h + 6)) { out, count in
            pixels.withUnsafeBufferPointer { px in
                var line = [UInt8](repeating: 0, count: w + 6)
                line.withUnsafeMutableBufferPointer { line in
                    for y in 0..<h {
                        let row = px.baseAddress! + y * w, start = line.baseAddress!
                        start.update(repeating: row[0], count: 3)
                        (start + 3).update(from: row, count: w)
                        (start + 3 + w).update(repeating: row[w - 1], count: 3)
                        mix(start + 3, 1, w, out.baseAddress! + (y + 3) * w)
                    }
                }
            }
            for y in 0..<3 {
                (out.baseAddress! + y * w).update(from: out.baseAddress! + 3 * w, count: w)
                (out.baseAddress! + (h + 3 + y) * w).update(from: out.baseAddress! + (h + 2) * w, count: w)
            }
            count = w * (h + 6)
        }
        let result = [UInt8](unsafeUninitializedCapacity: w * h) { out, count in
            middle.withUnsafeBufferPointer { px in mix(px.baseAddress! + 3 * w, w, w * h, out.baseAddress!) }
            count = w * h
        }
        return GrayImage(width: w, height: h, pixels: result)
    }

    // Le papier ramené au blanc : l’ombre d’une main ou du téléphone ne doit cacher aucune lettre.
    func evened() -> GrayImage {
        let side = 16, w = width, h = height, columns = (w + side - 1) / side, rows = (h + side - 1) / side
        // La clarté du papier dans chaque case : la moyenne des points plus clairs que la moyenne.
        var paper = [Float](repeating: 0, count: columns * rows)
        pixels.withUnsafeBufferPointer { px in
            for r in 0..<rows {
                for c in 0..<columns {
                    let xs = c * side..<min(w, (c + 1) * side), ys = r * side..<min(h, (r + 1) * side)
                    var all = 0, sum = 0, count = 0
                    for y in ys { for x in xs { all &+= Int(px[y * w + x]) } }
                    let mean = all / (xs.count * ys.count)
                    for y in ys { for x in xs where Int(px[y * w + x]) >= mean { sum &+= Int(px[y * w + x]); count &+= 1 } }
                    paper[r * columns + c] = Float(sum) / Float(count)
                }
            }
        }
        // Une case pleine d’encre prend la clarté de ses voisines. Un bord noir reste noir.
        let least = max(1, paper.sorted()[paper.count * 95 / 100] * 0.2)
        let calm = paper.indices.map { i -> Float in
            let r = i / columns, c = i % columns
            var near: [Float] = []
            let from = max(0, c - 1), to = min(columns - 1, c + 1)
            for y in max(0, r - 1)...min(rows - 1, r + 1) {
                let row = y * columns
                for x in from...to { near.append(paper[row + x]) }
            }
            let mean = near.reduce(0, +) / Float(near.count), clear = near.filter { $0 >= mean }
            return max(least, clear.reduce(0, +) / Float(clear.count))
        }
        func spread(_ n: Int, _ cells: Int) -> [(Int, Float)] {
            (0..<n).map { i in
                let p = max(0, min(Float(cells - 1) - 0.001, (Float(i) + 0.5) / Float(side) - 0.5))
                return (Int(p), p - p.rounded(.down))
            }
        }
        let xs = spread(w, columns), ys = spread(h, rows)
        let result = [UInt8](unsafeUninitializedCapacity: w * h) { out, count in
            var line = [Float](repeating: 0, count: columns)
            for y in 0..<h {
                let (r, f) = ys[y]
                for c in 0..<columns { line[c] = calm[r * columns + c] * (1 - f) + calm[(r + 1) * columns + c] * f }
                for x in 0..<w {
                    let (c, g) = xs[x], light = line[c] * (1 - g) + line[c + 1] * g
                    // Un peu plus que blanc : le grain du papier disparaît.
                    let clear: Float = Float(pixels[y * w + x]) * 266 / light
                    out[y * w + x] = UInt8(min(255, clear))
                }
            }
            count = w * h
        }
        return GrayImage(width: w, height: h, pixels: result)
    }

    // Le détail des lettres seul : chaque point moins la moyenne autour de lui. Une ligne d’écriture ressemble à toutes les autres, ses lettres non.
    func detailed() -> GrayImage {
        let w = width, h = height, r = 6
        var total = [Int32](repeating: 0, count: (w + 1) * (h + 1))
        for y in 0..<h {
            var row: Int32 = 0
            for x in 0..<w {
                row &+= Int32(pixels[y * w + x])
                total[(y + 1) * (w + 1) + x + 1] = total[y * (w + 1) + x + 1] &+ row
            }
        }
        let result = [UInt8](unsafeUninitializedCapacity: w * h) { out, count in
            for y in 0..<h {
                let top = max(0, y - r) * (w + 1), low = min(h, y + r + 1) * (w + 1), rows = min(h, y + r + 1) - max(0, y - r)
                for x in 0..<w {
                    let a = max(0, x - r), b = min(w, x + r + 1)
                    let mean = (total[low + b] &- total[top + b] &- total[low + a] &+ total[top + a]) / Int32(rows * (b - a))
                    out[y * w + x] = UInt8(max(0, min(255, 128 &+ Int32(pixels[y * w + x]) &- mean)))
                }
            }
            count = w * h
        }
        return GrayImage(width: w, height: h, pixels: result)
    }

    // La force du détail dans un petit carré : nulle sur du papier vide ou sur la peau, grande sur des lettres.
    func relief(_ x: Int, _ y: Int, _ side: Int) -> Int {
        var sum = 0
        for j in y..<(y + side) { for i in x..<(x + side) { sum += abs(Int(pixels[j * width + i]) - 128) } }
        return sum / (side * side)
    }

    // Une taille au-dessous, divisée par 1,2.
    func shrunk() -> GrayImage {
        let w = Int(Float(width) / InkReader.ratio), h = Int(Float(height) / InkReader.ratio)
        func map(_ n: Int, _ limit: Int) -> [(Int, Int32)] {
            (0..<n).map { i in
                let p = max(0, min(Float(limit - 1) - 0.001, (Float(i) + 0.5) * InkReader.ratio - 0.5))
                return (Int(p), Int32((p - p.rounded(.down)) * 256))
            }
        }
        let xs = map(w, width), ys = map(h, height), stride = width
        let result = [UInt8](unsafeUninitializedCapacity: w * h) { out, count in
            pixels.withUnsafeBufferPointer { px in
                xs.withUnsafeBufferPointer { xs in
                    for y in 0..<h {
                        let (sy, fy) = ys[y], a = sy * stride, b = a + stride
                        for x in 0..<w {
                            let (sx, fx) = xs[x]
                            let top = Int32(px[a + sx]) &* (256 &- fx) &+ Int32(px[a + sx + 1]) &* fx
                            let low = Int32(px[b + sx]) &* (256 &- fx) &+ Int32(px[b + sx + 1]) &* fx
                            out[y * w + x] = UInt8(truncatingIfNeeded: (top &* (256 &- fy) &+ low &* fy &+ 32768) >> 16)
                        }
                    }
                }
            }
            count = w * h
        }
        return GrayImage(width: w, height: h, pixels: result)
    }
}

// Les points remarquables d’une image : les coins de l’encre, leur direction et l’empreinte de leur voisinage.
struct InkMap {
    struct Point {
        var x, y: Float
        var turn: UInt8     // 256 pas pour un tour
        var level: UInt8
    }
    var points: [Point] = []
    var codes: [SIMD4<UInt64>] = []
}

enum InkReader {
    static let ratio: Float = 1.2
    static let half = 24
    static let light: [Int32] = [86, 60, 21, 4], soft: [Int32] = [54, 49, 34, 18]
    private static let margin: Float = 0.08

    // 256 comparaisons entre deux endroits du voisinage, tournées dans 64 directions.
    private static let pattern: [(Int8, Int8, Int8, Int8)] = {
        var seed: UInt64 = 0x1441_1421_1405
        func next() -> Float {
            seed &+= 0x9E37_79B9_7F4A_7C15
            var z = seed
            z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
            z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
            return Float((z ^ (z >> 31)) >> 40) / Float(1 << 24)
        }
        func spot() -> (Float, Float) {
            while true {
                let x = next() * 46 - 23, y = next() * 46 - 23
                if x * x + y * y < 22.5 * 22.5 { return (x, y) }
            }
        }
        let pairs = (0..<256).map { _ in (spot(), spot()) }
        return (0..<64).flatMap { step -> [(Int8, Int8, Int8, Int8)] in
            let a = Float(step) * 2 * .pi / 64, c = cos(a), s = sin(a)
            return pairs.map { p, q in
                (Int8((p.0 * c - p.1 * s).rounded()), Int8((p.0 * s + p.1 * c).rounded()),
                 Int8((q.0 * c - q.1 * s).rounded()), Int8((q.0 * s + q.1 * c).rounded()))
            }
        }
    }()

    private static let rows: [Int] = (0...half).map { Int(Float(half * half - $0 * $0).squareRoot()) }

    static func read(_ image: GrayImage, count: Int, levels: Int) -> InkMap {
        var map = InkMap()
        var level = image
        var scale: Float = 1
        var share = Float(count) * (1 - 1 / ratio) / (1 - pow(1 / ratio, Float(levels)))
        for l in 0..<levels {
            guard level.width > 2 * half + 8, level.height > 2 * half + 8 else { break }
            let blur = level.blurred(soft), fine = level.blurred(light), w = level.width
            level.pixels.withUnsafeBufferPointer { px in
                blur.pixels.withUnsafeBufferPointer { smooth in
                    for at in fine.pixels.withUnsafeBufferPointer({ blobs($0.baseAddress!, smooth.baseAddress!, w, level.height, keep: Int(share.rounded())) }) {
                        let turn = direction(px, at, w)
                        map.points.append(.init(x: (Float(at % w) + 0.5) * scale - 0.5, y: (Float(at / w) + 0.5) * scale - 0.5, turn: turn, level: UInt8(l)))
                        map.codes.append(code(smooth, at, w, turn))
                    }
                }
            }
            level = level.shrunk()
            scale *= ratio
            share /= ratio
        }
        return map
    }

    // Les taches d’encre et les creux clairs : extrêmes de la différence de deux flous, sans les bords droits des lettres.
    private static func blobs(_ fine: UnsafePointer<UInt8>, _ wide: UnsafePointer<UInt8>, _ w: Int, _ h: Int, keep: Int) -> [Int] {
        var best: [(Float, Int)] = []
        best.reserveCapacity(w * h / 40)
        let gap = [Int16](unsafeUninitializedCapacity: w * h) { out, count in
            let to = out.baseAddress!
            for i in 0..<(w * h) { to[i] = Int16(fine[i]) &- Int16(wide[i]) }
            count = w * h
        }
        gap.withUnsafeBufferPointer { gap in
            let g = gap.baseAddress!
            for y in half..<(h - half) {
                var at = y * w + half
                let end = y * w + w - half
                while at < end {
                    let v = g[at]
                    if v < -2 {
                        if v <= g[at - 1] && v < g[at + 1] && v <= g[at - w] && v < g[at + w] && v <= g[at - w - 1] && v <= g[at - w + 1] && v < g[at + w - 1] && v < g[at + w + 1] { take(at) }
                    } else if v > 2 {
                        if v >= g[at - 1] && v > g[at + 1] && v >= g[at - w] && v > g[at + w] && v >= g[at - w - 1] && v >= g[at - w + 1] && v > g[at + w - 1] && v > g[at + w + 1] { take(at) }
                    }
                    at += 1
                }
            }
            func take(_ at: Int) {
                let v = 2 * Float(g[at])
                let xx = Float(g[at - 1]) + Float(g[at + 1]) - v, yy = Float(g[at - w]) + Float(g[at + w]) - v
                let xy = (Float(g[at - w - 1]) + Float(g[at + w + 1]) - Float(g[at - w + 1]) - Float(g[at + w - 1])) / 4
                let det = xx * yy - xy * xy, sum = xx + yy
                guard det > 0, sum * sum < 12.1 * det else { return }
                best.append((abs(v), at))
            }
        }
        best.sort { $0.0 == $1.0 ? $0.1 < $1.1 : $0.0 > $1.0 }
        return best.prefix(keep).map(\.1)
    }

    // La direction va du point vers le centre de gravité de ce qui l’entoure.
    private static func direction(_ px: UnsafeBufferPointer<UInt8>, _ at: Int, _ w: Int) -> UInt8 {
        var mx: Int32 = 0, my: Int32 = 0
        for y in -half...half {
            let reach = rows[abs(y)], row = at + y * w
            var sum: Int32 = 0
            for x in -reach...reach {
                let v = Int32(px[row + x])
                mx &+= Int32(x) &* v
                sum &+= v
            }
            my &+= Int32(y) &* sum
        }
        return UInt8(truncatingIfNeeded: Int((atan2(Float(my), Float(mx)) * 128 / .pi).rounded()))
    }

    private static func code(_ px: UnsafeBufferPointer<UInt8>, _ at: Int, _ w: Int, _ turn: UInt8) -> SIMD4<UInt64> {
        let first = ((Int(turn) + 2) / 4 % 64) * 256
        var result = SIMD4<UInt64>()
        pattern.withUnsafeBufferPointer { pattern in
            var low = UInt8.max, high = UInt8.min
            for p in pattern[first..<(first + 256)] {
                let a = px[at + Int(p.1) * w + Int(p.0)], b = px[at + Int(p.3) * w + Int(p.2)]
                low = min(low, a, b)
                high = max(high, a, b)
            }
            // Deux endroits presque aussi clairs ne disent rien : le grain du papier en déciderait.
            let gap = Int(Float(high - low) * margin)
            for lane in 0..<4 {
                var bits: UInt64 = 0
                for k in 0..<64 {
                    let p = pattern[first + lane * 64 + k]
                    if Int(px[at + Int(p.1) * w + Int(p.0)]) + gap < Int(px[at + Int(p.3) * w + Int(p.2)]) { bits |= 1 << UInt64(k) }
                }
                result[lane] = bits
            }
        }
        return result
    }
}

typealias Spot = SIMD2<Double>
extension SIMD2 where Scalar == Double {
    var square: Double { x * x + y * y }
}

// Passage du plan de la photo à celui de la page, perspective comprise.
struct Projection {
    var m: [Double]

    func apply(_ p: Spot) -> Spot {
        let z = m[6] * p.x + m[7] * p.y + m[8]
        return Spot((m[0] * p.x + m[1] * p.y + m[2]) / z, (m[3] * p.x + m[4] * p.y + m[5]) / z)
    }

    var inverse: Projection? {
        let a = m[4] * m[8] - m[5] * m[7], b = m[5] * m[6] - m[3] * m[8], c = m[3] * m[7] - m[4] * m[6]
        let d = m[0] * a + m[1] * b + m[2] * c
        guard abs(d) > 1e-12 else { return nil }
        let first: [Double] = [a, m[2] * m[7] - m[1] * m[8], m[1] * m[5] - m[2] * m[4]]
        let second: [Double] = [b, m[0] * m[8] - m[2] * m[6], m[2] * m[3] - m[0] * m[5]]
        let third: [Double] = [c, m[1] * m[6] - m[0] * m[7], m[0] * m[4] - m[1] * m[3]]
        return Projection(m: (first + second + third).map { $0 / d })
    }

    // Une page tenue devant l’objectif : ni retournée, ni écrasée, ni minuscule.
    func plausible(at p: Spot) -> Bool {
        let o = apply(p), a = (apply(p + Spot(4, 0)) - o) / 4, b = (apply(p + Spot(0, 4)) - o) / 4
        let area = a.x * b.y - a.y * b.x, wide = a.square, tall = b.square
        return area > 0.16 && area < 7 && wide < 5 * tall && tall < 5 * wide && area * area > 0.4 * wide * tall
    }

    // Moindres carrés, dans des repères centrés pour garder la précision.
    static func fit(_ pairs: [(photo: Spot, page: Spot)], flat: Bool) -> Projection? {
        guard pairs.count >= (flat ? 3 : 4) else { return nil }
        let n = Double(pairs.count)
        let p0 = pairs.reduce(Spot()) { $0 + $1.photo } / n, q0 = pairs.reduce(Spot()) { $0 + $1.page } / n
        let k = 1 / 200.0, size = flat ? 6 : 8
        var a = [[Double]](repeating: [Double](repeating: 0, count: size + 1), count: size)
        for pair in pairs {
            let p = (pair.photo - p0) * k, q = (pair.page - q0) * k
            let across: [Double] = [p.x, p.y, 1, 0, 0, 0, -p.x * q.x, -p.y * q.x]
            let along: [Double] = [0, 0, 0, p.x, p.y, 1, -p.x * q.y, -p.y * q.y]
            for (row, value) in [(across, q.x), (along, q.y)] {
                for i in 0..<size where row[i] != 0 {
                    for j in 0..<size { a[i][j] += row[i] * row[j] }
                    a[i][size] += row[i] * value
                }
            }
        }
        for i in 0..<size {
            let pivot = (i..<size).max { abs(a[$0][i]) < abs(a[$1][i]) }!
            guard abs(a[pivot][i]) > 1e-10 else { return nil }
            a.swapAt(i, pivot)
            for r in 0..<size where r != i {
                let f = a[r][i] / a[i][i]
                if f != 0 { for c in i...size { a[r][c] -= f * a[i][c] } }
            }
        }
        let s = (0..<size).map { a[$0][size] / a[$0][$0] }, g = flat ? 0 : s[6], h = flat ? 0 : s[7]
        // Retour aux repères d’origine : page = T(q0) · 1/k · H · k · T(-p0).
        let base: [Double] = [g * k, h * k, 1 - (g * p0.x + h * p0.y) * k]
        let across: [Double] = [s[0], s[1], s[2] / k - s[0] * p0.x - s[1] * p0.y]
        let along: [Double] = [s[3], s[4], s[5] / k - s[3] * p0.x - s[4] * p0.y]
        return Projection(m: (0..<3).map { across[$0] + q0.x * base[$0] } + (0..<3).map { along[$0] + q0.y * base[$0] } + base)
    }
}

// Une image du Moushaf papier, prête à être lue : ses points remarquables et le détail de ses lettres.
struct PaperShot {
    let map: InkMap
    let ink: GrayImage
    let grid: PointGrid

    init(_ photo: GrayImage) {
        let even = photo.evened()
        map = InkReader.read(even, count: 1000, levels: 5)
        ink = even.blurred(InkReader.light).detailed()
        grid = PointGrid(map)
    }
}

// La teinte de l’image, par cases de quatre points : combien le rouge dépasse le vert.
// La peau est plus rouge que le papier, à l’ombre comme en pleine lumière.
struct Tint {
    static let side = 4
    let columns: Int
    let rows: Int
    let values: [Float]
    // La clarté des mêmes cases : l’ombre rougit un peu le papier en l’assombrissant.
    let lights: [Float]

    // La couleur de la vidéo : pour chaque point, un octet de bleu et un octet de rouge, autour de 128.
    init(light: GrayImage, color: UnsafePointer<UInt8>, stride: Int) {
        let side = Self.side, columns = light.width / side, rows = light.height / side
        var cells = [SIMD3<Float>](repeating: .zero, count: columns * rows)
        for r in 0..<rows {
            for c in 0..<columns {
                var y: Int32 = 0, blue: Int32 = 0, red: Int32 = 0
                for j in (r * side)..<((r + 1) * side) {
                    for i in (c * side)..<((c + 1) * side) {
                        y &+= Int32(light.pixels[j * light.width + i])
                        blue &+= Int32(color[j * stride + 2 * i]) &- 128
                        red &+= Int32(color[j * stride + 2 * i + 1]) &- 128
                    }
                }
                let v = Float(y), b = Float(blue), d = Float(red)
                cells[r * columns + c] = SIMD3(v + 1.5748 * d, v - 0.1873 * b - 0.4681 * d, v)
            }
        }
        // Chaque case avec ses voisines : dans l’ombre, le grain de l’image a lui aussi des couleurs.
        var values = [Float](repeating: 1, count: columns * rows), lights = values
        for r in 0..<rows {
            for c in 0..<columns {
                let ys = max(0, r - 1)...min(rows - 1, r + 1), xs = max(0, c - 1)...min(columns - 1, c + 1)
                var sum = SIMD3<Float>(repeating: 1)
                for y in ys { for x in xs { sum += cells[y * columns + x] } }
                values[r * columns + c] = max(1, sum.x) / max(1, sum.y)
                lights[r * columns + c] = sum.z / Float(ys.count * xs.count * side * side)
            }
        }
        self.columns = columns
        self.rows = rows
        self.values = values
        self.lights = lights
    }

    func at(_ p: Spot) -> Float { values[max(0, min(rows - 1, Int(p.y) / Self.side)) * columns + max(0, min(columns - 1, Int(p.x) / Self.side))] }
}

// Une page telle qu’elle est imprimée : le détail de ses lettres, ses mots et leur place.
struct PagePrint {
    static let width = 420, height = 691
    let ink: GrayImage
    let words: [Position]
    let frames: [CGRect]

    init(_ image: GrayImage, _ regions: [WordRegion], page: Int) {
        ink = image.blurred(InkReader.soft).detailed()
        words = regions.map(\.position)
        frames = regions.map { $0.rect(page: page) }
    }

    // La force des lettres imprimées autour d’un endroit de la page.
    func letters(at p: Spot) -> Int {
        let scale = Double(Self.width) / 450
        return ink.relief(max(0, min(Self.width - 4, Int(p.x * scale) - 2)), max(0, min(Self.height - 4, Int(p.y * scale) - 2)), 4)
    }

    // Le mot le plus proche d’un endroit de la page. Entre deux mots, celui déjà montré reste : un doigt tremble toujours un peu.
    func word(at p: Spot, keeping old: Position? = nil) -> Position? {
        func gap(_ k: Int) -> Double {
            let f = frames[k], aside = max(0, Double(f.minX) - p.x, p.x - Double(f.maxX)), over = max(0, Double(f.minY) - p.y, p.y - Double(f.maxY))
            return aside + 1.5 * over
        }
        guard let near = frames.indices.min(by: { gap($0) < gap($1) }), gap(near) <= 14 else { return nil }
        if let old, let k = words.firstIndex(of: old), gap(k) < min(6, Double(frames[near].width) / 6) { return old }
        return words[near]
    }
}

// Une page reconnue dans une photo. Le papier bombé est corrigé par les mots voisins.
struct PageSight {
    var sheet: Int          // rang dans l’index : édition x 604 + page - 1
    let anchor: Int         // la même page, dans l’édition dont les points l’ont placée
    let support: Int        // points de la page retrouvés
    let toPage: Projection
    let toPhoto: Projection
    var marks: [(photo: Spot, gap: Spot)]
    // Les mots visibles, et ceux dont l’encre est bien celle de la page.
    var seen = 0, agreed = 0
    var page: Int { sheet % 604 + 1 }
    var edition: Int { sheet / 604 }
    var share: Double { Double(agreed) / Double(max(1, seen)) }
    var sure: Bool { agreed >= 6 && share >= 0.4 }

    private func bend(_ p: Spot) -> Spot {
        var sum = Spot(), weight = 0.35
        for mark in marks {
            let w = exp(-(mark.photo - p).square / 2600)
            sum += mark.gap * w
            weight += w
        }
        return sum / weight
    }
    func onPage(_ p: Spot) -> Spot { toPage.apply(p) + bend(p) }
    func onPhoto(_ q: Spot) -> Spot {
        var p = toPhoto.apply(q)
        for _ in 0..<2 { p = toPhoto.apply(q - bend(p)) }
        return p
    }

    func holds(_ p: Spot) -> Bool {
        let q = toPage.apply(p)
        return q.x > 0 && q.x < 450 && q.y > 0 && q.y < 740
    }

    // Le contour d’un mot sur la photo. Il suit le papier bombé.
    func outline(_ f: CGRect) -> [Spot] {
        let steps = [0, 0.25, 0.5, 0.75, 1].map { Double(f.minX) + $0 * Double(f.width) }
        return steps.map { onPhoto(Spot($0, Double(f.minY))) } + steps.reversed().map { onPhoto(Spot($0, Double(f.maxY))) }
    }
}

// Les points des 604 pages de chaque édition, rangés par direction.
final class PageIndex {
    enum Failure: Error { case invalid }
    static let magic: UInt32 = 0x3150_504C
    private let data: Data
    let count: Int
    let sheets: Int
    private let starts: [Int]
    private let codesAt, metaAt: Int
    private let bounds: [Int], members: [Int32]

    struct Entry { let spot: Spot; let sheet: Int; let turn: UInt8; let level: Int }

    init(_ data: Data) throws {
        self.data = data
        guard data.count > 16 + 257 * 4 else { throw Failure.invalid }
        let head = data.withUnsafeBytes { raw in (0..<261).map { raw.loadUnaligned(fromByteOffset: $0 * 4, as: UInt32.self) } }
        count = Int(head[1])
        sheets = Int(head[2])
        starts = head[4...].map(Int.init)
        codesAt = 1056
        metaAt = codesAt + count * 32
        guard head[0] == Self.magic, data.count == metaAt + count * 8, starts.last == count, zip(starts, starts.dropFirst()).allSatisfy({ $0 <= $1 }) else { throw Failure.invalid }
        // Les points de chaque page, rangés une fois pour toutes.
        let total = count, limit = sheets, first = metaAt + 4
        let owner = data.withUnsafeBytes { raw in (0..<total).map { Int(raw.loadUnaligned(fromByteOffset: first + $0 * 8, as: UInt16.self)) } }
        guard owner.allSatisfy({ $0 < limit }) else { throw Failure.invalid }
        var next = [Int](repeating: 0, count: sheets + 1)
        for s in owner { next[s + 1] += 1 }
        for s in 0..<sheets { next[s + 1] += next[s] }
        bounds = next
        var sorted = [Int32](repeating: 0, count: count)
        for (i, s) in owner.enumerated() { sorted[next[s]] = Int32(i); next[s] += 1 }
        members = sorted
    }

    func entry(_ i: Int) -> Entry {
        data.withUnsafeBytes { raw in
            let at = metaAt + i * 8
            let x = raw.loadUnaligned(fromByteOffset: at, as: UInt16.self), y = raw.loadUnaligned(fromByteOffset: at + 2, as: UInt16.self)
            let sheet = raw.loadUnaligned(fromByteOffset: at + 4, as: UInt16.self)
            return Entry(spot: Spot(Double(x), Double(y)) / 64, sheet: Int(sheet), turn: raw[at + 6], level: Int(raw[at + 7]))
        }
    }

    func points(of sheet: Int) -> ArraySlice<Int32> { members[bounds[sheet]..<bounds[sheet + 1]] }

    struct Match { let point: Int; let entry: Int; let distance: Int }

    // Pour chaque point de la photo, le plus ressemblant de l’index, parmi ceux de même direction à 30° près.
    func nearest(_ map: InkMap, limit: Int = 66) -> [Match] {
        let n = map.codes.count, blocks = 16
        var found = [Match?](repeating: nil, count: n)
        found.withUnsafeMutableBufferPointer { found in
            let out = UnsafeMutableBufferPointer(rebasing: found[...])
            data.withUnsafeBytes { raw in
                let codes = (raw.baseAddress! + codesAt).assumingMemoryBound(to: UInt64.self)
                DispatchQueue.concurrentPerform(iterations: blocks) { block in
                    for q in stride(from: block, to: n, by: blocks) {
                        let c = map.codes[q], c0 = c[0], c1 = c[1], c2 = c[2], c3 = c[3]
                        let turn = Int(map.points[q].turn)
                        var best = limit + 1, at = -1
                        for range in Self.around(turn, starts) {
                            var i = range.lowerBound
                            while i < range.upperBound {
                                let e = codes + i * 4
                                let half = (e[0] ^ c0).nonzeroBitCount &+ (e[1] ^ c1).nonzeroBitCount
                                if half < best {
                                    let d = half &+ (e[2] ^ c2).nonzeroBitCount &+ (e[3] ^ c3).nonzeroBitCount
                                    if d < best { best = d; at = i }
                                }
                                i &+= 1
                            }
                        }
                        if at >= 0 { out[q] = Match(point: q, entry: at, distance: best) }
                    }
                }
            }
        }
        return found.compactMap { $0 }
    }

    private static func around(_ turn: Int, _ starts: [Int]) -> [Range<Int>] {
        let low = turn - 21, high = turn + 22
        if low < 0 { return [starts[0]..<starts[high], starts[low + 256]..<starts[256]] }
        if high > 256 { return [starts[low]..<starts[256], starts[0]..<starts[high - 256]] }
        return [starts[low]..<starts[high]]
    }

    // La même recherche dans une seule page.
    func nearest(_ map: InkMap, in sheet: Int, limit: Int = 72) -> [Match] {
        let mine = points(of: sheet).map { ($0, entry(Int($0)).turn, code(Int($0))) }
        return map.codes.indices.compactMap { q in
            var best = limit + 1, at: Int32 = -1
            let c = map.codes[q], turn = map.points[q].turn
            for (i, t, e) in mine where abs(Int(Int8(bitPattern: t &- turn))) <= 21 {
                let d = distance(c, e)
                if d < best { best = d; at = i }
            }
            return at < 0 ? nil : Match(point: q, entry: Int(at), distance: best)
        }
    }

    func code(_ i: Int) -> SIMD4<UInt64> {
        data.withUnsafeBytes { raw in
            let at = codesAt + i * 32
            return raw.loadUnaligned(fromByteOffset: at, as: SIMD4<UInt64>.self)
        }
    }
    func distance(_ a: SIMD4<UInt64>, _ b: SIMD4<UInt64>) -> Int {
        let x = a ^ b
        let first: Int = x[0].nonzeroBitCount &+ x[1].nonzeroBitCount, second: Int = x[2].nonzeroBitCount &+ x[3].nonzeroBitCount
        return first &+ second
    }

    // Le fichier de l’index : en-tête, départ de chaque direction, empreintes, puis place de chaque point.
    static func build(_ pages: [InkMap], unit: Float) -> Data {
        var rows: [(turn: UInt8, sheet: Int, k: Int)] = []
        for (s, map) in pages.enumerated() { for k in map.points.indices { rows.append((map.points[k].turn, s, k)) } }
        rows.sort { ($0.turn, $0.sheet, $0.k) < ($1.turn, $1.sheet, $1.k) }
        var starts = [UInt32](repeating: 0, count: 257)
        for r in rows { starts[Int(r.turn) + 1] += 1 }
        for i in 1...256 { starts[i] += starts[i - 1] }
        var out = Data()
        func put<T>(_ v: T) { withUnsafeBytes(of: v) { out.append(contentsOf: $0) } }
        for v in [magic, UInt32(rows.count), UInt32(pages.count), 0] { put(v) }
        starts.forEach(put)
        out.append(contentsOf: [UInt8](repeating: 0, count: 1056 - out.count))
        for r in rows { let c = pages[r.sheet].codes[r.k]; for l in 0..<4 { put(c[l]) } }
        for r in rows {
            let p = pages[r.sheet].points[r.k]
            put(UInt16((p.x * unit * 64).rounded())); put(UInt16((p.y * unit * 64).rounded())); put(UInt16(r.sheet)); put(p.turn); put(p.level)
        }
        return out
    }
}

// Trouver la page d’une photo parmi toutes celles de l’index.
struct PageFinder {
    let index: PageIndex
    // La page imprimée d’un rang de l’index.
    let printed: (Int) -> PagePrint?

    // Un premier tri par les voix de tous les points, puis l’encre des mots tranche entre les pages les mieux placées.
    func find(_ shot: PaperShot) -> PageSight? {
        var votes = [Float](repeating: 0, count: index.sheets)
        for match in index.nearest(shot.map) {
            // Un point très ressemblant pèse bien plus qu’un point douteux.
            let weight = Float(70 - match.distance)
            votes[index.entry(match.entry).sheet] += weight * weight * weight
        }
        // Les éditions d’une même page se ressemblent : chacune compte aussi les voix des autres.
        let pages = (0..<604).map { page in stride(from: page, to: votes.count, by: 604).reduce(Float(0)) { $0 + votes[$1] } }
        let scores = votes.indices.map { pages[$0 % 604] + votes[$0] }
        var best: PageSight?
        for sheet in scores.indices.sorted(by: { (scores[$0], $1) > (scores[$1], $0) }).prefix(160) where votes[sheet] > 0 {
            guard let placed = settle(sheet, shot), placed.support >= 18 else { continue }
            let sight = prove(placed, shot)
            guard sight.sure, sight.agreed > best?.agreed ?? 0 else { continue }
            best = sight
            // Une page aussi bien prouvée ne peut pas être une autre.
            if sight.agreed >= 12 && sight.share > 0.6 { break }
        }
        guard let first = best else { return nil }
        // Les trois éditions ont la même mise en page : à la même place, la plus fidèle à l’encre est la bonne.
        return stride(from: first.page - 1, to: index.sheets, by: 604).map { sheet in
            var same = first
            same.sheet = sheet
            return prove(same, shot)
        }.max { $0.agreed < $1.agreed }
    }

    // Une seule page, placée par les points de l’une des éditions données.
    func look(for sheet: Int, by anchors: [Int], in shot: PaperShot) -> PageSight? {
        for anchor in anchors {
            guard let placed = settle(anchor, shot) else { continue }
            var sight = prove(placed, shot)
            // Les mots déjà retrouvés corrigent la place des autres, puis l’édition cherchée est comparée à son tour.
            if anchor != sheet {
                sight.sheet = sheet
                sight = prove(sight, shot)
            }
            if sight.sure { return sight }
        }
        return nil
    }

    // Chaque mot visible de la page est comparé à la photo, à quelques points près. Un mot retrouvé donne sa place exacte.
    private func prove(_ sight: PageSight, _ shot: PaperShot) -> PageSight {
        guard let page = printed(sight.sheet) else { return sight }
        var result = sight
        result.seen = 0
        result.agreed = 0
        var marks: [(photo: Spot, gap: Spot)] = []
        for frame in page.frames {
            guard let word = Self.compare(frame, sight, shot.ink, page.ink) else { continue }
            result.seen += 1
            guard word.agreement >= 0.5 else { continue }
            result.agreed += 1
            marks.append((word.place, Spot(Double(frame.midX), Double(frame.midY)) - sight.toPage.apply(word.place)))
        }
        if result.sure { result.marks = marks }
        return result
    }

    // La ressemblance des lettres d’un mot, et la place de son centre sur la photo. Rien si le mot sort de l’image.
    static func compare(_ frame: CGRect, _ sight: PageSight, _ photo: GrayImage, _ page: GrayImage) -> (agreement: Float, place: Spot)? {
        let step = 1.2, aside = 4, above = 3, tall = 16, half = max(6, Int(Double(frame.width) / step / 2))
        let center = Spot(Double(frame.midX), Double(frame.midY)), place = sight.onPhoto(center)
        let across = (sight.onPhoto(center + Spot(8, 0)) - place) * (step / 8), down = (sight.onPhoto(center + Spot(0, 8)) - place) * (step / 8)
        let w = 2 * half + 1, h = 2 * tall + 1, wide = w + 2 * aside, high = h + 2 * above
        func inside(_ x: Int, _ y: Int) -> Bool {
            let p = place + across * Double(x) + down * Double(y)
            return p.x > 1 && p.y > 1 && p.x < Double(photo.width - 2) && p.y < Double(photo.height - 2)
        }
        let x = half + aside, y = tall + above
        guard inside(-x, -y), inside(x, -y), inside(x, y), inside(-x, y) else { return nil }
        func patch(_ image: GrayImage, _ start: Spot, _ right: Spot, _ under: Spot, _ w: Int, _ h: Int) -> [Int32] {
            [Int32](unsafeUninitializedCapacity: w * h) { out, count in
                image.pixels.withUnsafeBufferPointer { px in
                    for y in 0..<h {
                        var p = start + under * Double(y)
                        for x in 0..<w {
                            let u = max(0, min(Double(image.width - 2), p.x)), v = max(0, min(Double(image.height - 2), p.y))
                            let c = Int(u), r = Int(v), fx = Int32((u - Double(c)) * 256), fy = Int32((v - Double(r)) * 256)
                            let i = r * image.width + c, j = i + image.width, gx: Int32 = 256 &- fx, gy: Int32 = 256 &- fy
                            let a = Int32(px[i]), b = Int32(px[i + 1]), d = Int32(px[j]), e = Int32(px[j + 1])
                            let top: Int32 = a &* gx &+ b &* fx, low: Int32 = d &* gx &+ e &* fx
                            out[y * w + x] = (top &* gy &+ low &* fy) >> 16
                            p += right
                        }
                    }
                }
                count = w * h
            }
        }
        let unit = 450 / Double(PagePrint.width), size = Int32(w * h)
        var ours = patch(page, (center - Spot(Double(half), Double(tall)) * step) / unit - Spot(0.5, 0.5), Spot(step / unit, 0), Spot(0, step / unit), w, h)
        let theirs = patch(photo, place - across * Double(x) - down * Double(y), across, down, wide, high)
        let mean = ours.reduce(0, &+) / size
        for i in ours.indices { ours[i] &-= mean }
        // La moyenne est arrondie : ce qui reste compte dans l’accord.
        let rest = Double(ours.reduce(0, &+)), power = Double(ours.reduce(0) { $0 &+ $1 &* $1 }) - rest * rest / Double(size)
        guard power > 0 else { return nil }
        var best = -1.0, at = Spot()
        ours.withUnsafeBufferPointer { ours in
            theirs.withUnsafeBufferPointer { theirs in
                for sy in 0...(2 * above) {
                    for sx in 0...(2 * aside) {
                        var sum: Int32 = 0, square: Int32 = 0, both: Int32 = 0
                        for y in 0..<h {
                            let a = theirs.baseAddress! + (y + sy) * wide + sx, b = ours.baseAddress! + y * w
                            for x in 0..<w {
                                sum &+= a[x]
                                square &+= a[x] &* a[x]
                                both &+= a[x] &* b[x]
                            }
                        }
                        let spread = Double(square) - Double(sum) * Double(sum) / Double(size)
                        // Sans relief, il n’y a pas de lettres : un doigt ou une marge.
                        let shared: Double = Double(both) - Double(sum) * rest / Double(size)
                        let r: Double = spread > 9 * Double(size) ? shared / (spread * power).squareRoot() : 0
                        if r > best { best = r; at = Spot(Double(sx - aside), Double(sy - above)) }
                    }
                }
            }
        }
        return (Float(best), place + across * at.x + down * at.y)
    }

    private func settle(_ sheet: Int, _ shot: PaperShot) -> PageSight? {
        let map = shot.map
        let matches = index.nearest(map, in: sheet)
        guard matches.count >= 5 else { return nil }
        let pairs = matches.sorted { ($0.distance, $0.point) < ($1.distance, $1.point) }.prefix(64).map { m -> (photo: Spot, page: Spot) in
            let p = map.points[m.point]
            return (Spot(Double(p.x), Double(p.y)), index.entry(m.entry).spot)
        }
        // Deux points suffisent pour une position, une taille et une inclinaison : essayer toutes les paires.
        var best: [Int] = []
        for i in pairs.indices {
            for j in pairs.indices where j > i {
                let a = pairs[j].photo - pairs[i].photo, b = pairs[j].page - pairs[i].page
                let na = a.square
                guard na > 1600, b.square > 1600 else { continue }
                let c = (a.x * b.x + a.y * b.y) / na, s = (a.x * b.y - a.y * b.x) / na, size = (c * c + s * s).squareRoot()
                guard size > 0.4, size < 2.6, c > size * 0.72 else { continue }
                let fit = pairs.indices.filter { k in
                    let d = pairs[k].photo - pairs[i].photo
                    let e: Spot = pairs[i].page - pairs[k].page + Spot(c * d.x - s * d.y, s * d.x + c * d.y)
                    return e.square < 260
                }
                if fit.count > best.count { best = fit }
            }
        }
        guard best.count >= 5 else { return nil }
        var agreed = best.map { pairs[$0] }
        guard var shape = Projection.fit(agreed, flat: true) else { return nil }
        // Chaque tour cherche les points de la page là où ils devraient tomber, d’abord près de ceux déjà trouvés :
        // le calage s’étend de proche en proche et suit la perspective.
        let mine = index.points(of: sheet).map { (index.entry(Int($0)), index.code(Int($0))) }
        let rounds: [(radius: Double, reach: Double, flat: Bool)] = [(16, 90, true), (13, 90, true), (11, 110, false), (10, 140, false), (8, 200, false), (7, 900, false), (6, 900, false)]
        for round in rounds {
            guard let back = shape.inverse else { return nil }
            let known = agreed.map(\.page)
            // Un point de la photo ne sert qu’une fois, au point de la page qui lui ressemble le plus.
            var taken: [Int: (distance: Int, page: Spot)] = [:]
            for (entry, code) in mine where round.reach > 800 || known.contains(where: { ($0 - entry.spot).square < round.reach * round.reach }) {
                var top = 81, at: Int?
                shot.grid.each(near: back.apply(entry.spot), within: round.radius) { q in
                    guard abs(Int(Int8(bitPattern: map.points[q].turn &- entry.turn))) <= 28 else { return }
                    let d = index.distance(map.codes[q], code)
                    if d < top { top = d; at = q }
                }
                if let at, top < taken[at]?.distance ?? 256 { taken[at] = (top, entry.spot) }
            }
            agreed = taken.sorted { $0.key < $1.key }.map { (Spot(Double(map.points[$0.key].x), Double(map.points[$0.key].y)), $0.value.page) }
            guard agreed.count >= 6, let next = Projection.fit(agreed, flat: round.flat || agreed.count < 14) else { return nil }
            shape = next
            guard agreed.allSatisfy({ shape.plausible(at: $0.photo) }) else { return nil }
        }
        guard let back = shape.inverse else { return nil }
        var marks: [(photo: Spot, gap: Spot)] = []
        for pair in agreed {
            let gap: Spot = pair.page - shape.apply(pair.photo)
            if gap.square < 100 { marks.append((pair.photo, gap)) }
        }
        return PageSight(sheet: sheet, anchor: sheet, support: marks.count, toPage: shape, toPhoto: back, marks: marks)
    }
}

// Suivre la page d’une image à l’autre. Chercher dans tout le Moushaf ne sert qu’à la trouver.
struct PageTracker {
    let finder: PageFinder
    private(set) var sheet: Int?
    private var anchor = 0, missed = 0

    init(_ finder: PageFinder) { self.finder = finder }

    // Les pages reconnues dans l’image : une seule, ou les deux d’un livre ouvert.
    mutating func look(_ shot: PaperShot) -> [PageSight] {
        var seen: [PageSight] = []
        if sheet == nil {
            // Une table ou un mur n’a presque pas d’encre.
            guard shot.map.points.count >= 60, let found = finder.find(shot) else { return [] }
            seen = [found]
            sheet = found.sheet
            anchor = found.anchor
        }
        guard let known = sheet else { return [] }
        if seen.isEmpty {
            // Les points de l’édition qui a placé la page la dernière fois, sinon ceux des deux autres.
            let others = stride(from: known % 604, to: finder.index.sheets, by: 604).filter { $0 != anchor }
            seen = finder.look(for: known, by: [anchor] + others, in: shot).map { [$0] } ?? []
        }
        // L’impaire est à droite, la paire à gauche.
        let facing = known % 604 % 2 == 0 ? known + 1 : known - 1
        if let other = finder.look(for: facing, by: [anchor + facing - known], in: shot) { seen.append(other) }
        guard let next = seen.first else {
            missed += 1
            if missed > 3 { sheet = nil }
            return []
        }
        sheet = next.sheet
        anchor = next.anchor
        missed = 0
        return seen
    }
}

// Une page reconnue dans l’image, avec ses mots.
struct PaperLook {
    let sight: PageSight
    let printed: PagePrint
    var page: Int { sight.page }

    func word(at p: Spot) -> Position? { printed.word(at: sight.onPage(p)) }

    // Le contour d’un mot, s’il se trouve sur cette page.
    func outline(of p: Position) -> [Spot] { printed.words.firstIndex(of: p).map { sight.outline(printed.frames[$0]) } ?? [] }
}

// Un doigt qui passe ne change rien : un mot compte quand il reste montré un instant.
struct Pointing<Word: Equatable> {
    private var last: Word?
    private var count = 0
    private var told: Word?
    // Le mot sous le doigt, ou le dernier rendu si le doigt vient d’échapper à une image.
    var current: Word? { last ?? told }

    // Rend un mot une seule fois. Retirer le doigt permet de montrer de nouveau le même.
    mutating func see(_ word: Word?) -> Word? {
        count = word == last ? count + 1 : 1
        last = word
        guard count >= 3, word != told else { return nil }
        told = word
        return word
    }

    // Un mot choisi autrement, par exemple touché à l’écran, compte comme déjà montré.
    mutating func settle(on word: Word) {
        last = word
        told = word
        count = 3
    }
}

// Ce que montre le Moushaf papier, image après image : les pages, puis le mot montré du doigt ou touché à l’écran.
struct PaperReader {
    private let printed: (Int) -> PagePrint?
    private var tracker: PageTracker
    private var pointing = Pointing<Position>()
    private var touched: (spot: Spot, tries: Int)?
    // La main au dernier mot rendu. Un doigt immobile n’en montre pas un autre en tremblant.
    // Après un mot touché à l’écran, la main déjà posée tient le livre, sur cette page et sur les suivantes.
    private var still: (page: Int, tip: Spot?, word: Position, holds: Bool)?
    // Un pouce posé à plat au bord de la page tient le livre : il ne montre rien tant qu’il n’avance pas.
    private var thumb: (page: Int, tip: Spot)?
    // Vrai tant qu’aucun doigt ne montre un mot.
    private var free = true
    // Les images de suite où la page se voit sans aucun doigt.
    private var bare = 0
    // La couleur du dernier doigt sûr, celui qui cachait des lettres.
    private var skin: Float?

    init(_ index: PageIndex, printed: @escaping (Int) -> PagePrint?) {
        self.printed = printed
        tracker = PageTracker(PageFinder(index: index, printed: printed))
    }

    // Toucher un mot sur l’image vaut un doigt posé sur le papier.
    mutating func touch(_ p: Spot) { touched = (p, 12) }

    // Le mot n’est rendu qu’une fois, quand il vient d’être montré.
    mutating func read(_ light: GrayImage, _ tint: Tint, shows: (Spot) -> Bool = { _ in true }) -> (looks: [PaperLook], word: Position?) {
        let shot = PaperShot(light)
        let looks = tracker.look(shot).compactMap { sight in printed(sight.sheet).map { PaperLook(sight: sight, printed: $0) } }
        // Un doigt peut traverser une page pour montrer un mot de l’autre : son bout est le plus haut des deux.
        let hands = looks.compactMap { look in Finger(shot, tint, on: look, like: skin).map { (look: look, finger: $0, tip: look.sight.onPhoto($0.tip)) } }
        if hands.isEmpty, bare >= 2 { thumb = nil }
        let hand = hands.filter { shows($0.tip) && !holds($0.finger, on: $0.look.page) }.min { $0.tip.y < $1.tip.y }
        if let finger = hand?.finger, finger.hides { skin = finger.red }
        // Sans page, rien ne dit si le doigt est parti. Sans doigt, le prochain qui arrive montrera un mot.
        bare = looks.isEmpty || hand != nil ? 0 : bare + 1
        free = hand == nil && (free || bare >= 3)
        if bare >= 3, let hand = still { still = hand.holds ? (looks[0].page, nil, hand.word, true) : nil }
        var word = looks.isEmpty ? nil : pointing.see(hand.flatMap { aimed($0.look, $0.finger, among: looks) })
        if let hand, let word { still = (hand.look.page, hand.finger.tip, word, false) }
        if let touch = touched {
            let found = looks.lazy.compactMap { look in look.word(at: touch.spot).map { (page: look.page, word: $0) } }.first
            if let found {
                word = found.word
                still = (hand?.look.page ?? found.page, hand?.finger.tip, found.word, true)
                if hand != nil { pointing.settle(on: found.word) }
            }
            touched = found != nil || touch.tries == 0 ? nil : (touch.spot, touch.tries - 1)
        }
        return (looks, word)
    }

    // Le pouce qui tient le livre était là avant le premier doigt, et il reste à sa place.
    private mutating func holds(_ finger: Finger, on page: Int) -> Bool {
        guard finger.flat, finger.length < 100 else { return false }
        if let thumb, thumb.page == page {
            if (finger.tip - thumb.tip).square < 3600 { return true }
            self.thumb = nil
            return false
        }
        if free { thumb = (page, finger.tip) }
        return free
    }

    // Le mot sous ce doigt, ou le dernier rendu tant que la main n’a pas bougé.
    private mutating func aimed(_ look: PaperLook, _ finger: Finger, among looks: [PaperLook]) -> Position? {
        if let hand = still {
            if hand.holds, finger.length < 100, !looks.contains(where: { $0.page == hand.page }) {
                // La page est tournée : le pouce qui tient le livre se pose ailleurs, sans rien montrer.
                still = (look.page, finger.tip, hand.word, true)
                pointing.settle(on: hand.word)
            } else if let tip = hand.tip, hand.page == look.page, (finger.tip - tip).square < (hand.holds ? 3600 : 144) {
                return hand.word
            } else {
                still = nil
            }
        }
        return still?.word ?? look.printed.word(at: finger.aim, keeping: pointing.current)
    }
}

// L’image de l’appareil photo remplit sa place à l’écran : ce qui dépasse n’est pas montré.
struct PaperFrame {
    static let image = CGSize(width: 540, height: 960)
    let size: CGSize
    private var scale: Double { max(Double(size.width / Self.image.width), Double(size.height / Self.image.height)) }
    private var corner: Spot { (Spot(Double(size.width), Double(size.height)) - Spot(Double(Self.image.width), Double(Self.image.height)) * scale) / 2 }

    func onScreen(_ p: Spot) -> CGPoint {
        let q = corner + p * scale
        return CGPoint(x: q.x, y: q.y)
    }
    func onImage(_ p: CGPoint) -> Spot { (Spot(Double(p.x), Double(p.y)) - corner) / scale }
    func shows(_ p: Spot) -> Bool { CGRect(origin: .zero, size: size).contains(onScreen(p)) }
}

// Le doigt posé sur la page : une large tache couleur de peau, qui entre par un bord du texte et cache des lettres.
struct Finger {
    let tip: Spot       // le haut du bout du doigt, sur la page
    let length: Double  // combien il avance sur le texte
    let red: Float      // sa couleur, à côté de celle du papier
    let hides: Bool     // vrai quand des lettres ont disparu dessous
    let flat: Bool      // vrai quand il entre par le côté, presque à l’horizontale
    // Le mot montré est juste au-dessus du doigt.
    var aim: Spot { tip - Spot(0, 30) }

    init?(_ shot: PaperShot, _ tint: Tint, on look: PaperLook, like skin: Float? = nil) {
        let sight = look.sight, frames = look.printed.frames
        guard let first = frames.first else { return nil }
        let block = frames.dropFirst().reduce(first) { $0.union($1) }
        let left = Double(block.minX) - 8, right = Double(block.maxX) + 8, top = Double(block.minY) - 4, foot = Double(block.maxY)
        let columns = tint.columns, rows = tint.rows, side = Tint.side
        // La place des cases sur la page. Celles qui sont hors du texte ne comptent pas.
        var spots = (0..<(columns * rows)).map { i -> Spot? in
            let q = sight.toPage.apply(Spot(Double(i % columns) + 0.5, Double(i / columns) + 0.5) * Double(side))
            return q.x > left && q.x < right && q.y > top && q.y < foot + 72 ? q : nil
        }
        var inside = spots.indices.filter { spots[$0] != nil }
        let whole = spots
        // La couleur du papier se lit sur les mots reconnus, celle de la peau sur la partie la plus rouge, grande comme un bout de doigt.
        let paper = sight.marks.map { tint.at($0.photo) }.sorted()
        guard paper.count >= 4, let center = inside.dropFirst(inside.count / 2).first, let q = spots[center] else { return nil }
        let unit = (sight.toPage.apply(sight.toPhoto.apply(q) + Spot(Double(side), 0)) - q).square.squareRoot(), white = paper[paper.count / 2]
        guard unit > 0.5, unit < 40 else { return nil }
        // Sous la dernière ligne, le doigt couvre le cadre. Un cadre ou une table rouges se confondent avec la peau : on s’arrête avant.
        var strips = [[Float]](repeating: [], count: 9)
        for i in inside {
            let under = spots[i]!.y - foot
            if under > 0 { strips[Int(under / 8)].append(tint.values[i]) }
        }
        let grounds = strips.map { $0.isEmpty ? white : max(white, $0.sorted()[$0.count / 3]) }
        if let red = grounds.firstIndex(where: { $0 > 1.08 * white }) {
            for i in inside where spots[i]!.y > foot + Double(red * 8) { spots[i] = nil }
            inside = inside.filter { spots[$0] != nil }
        }
        let reds = inside.map { tint.values[$0] / white }.sorted(by: >), rank = Int(500 / (unit * unit))
        guard rank < reds.count, reds[rank] > 1.05 else { return nil }
        let least = white * (1 + max(0.05, 0.3 * (reds[rank] - 1)))
        // L’ombre du doigt rougit le papier à mesure qu’elle l’assombrit : une case sombre doit être plus rouge pour être de la peau.
        let lit = inside.map { tint.lights[$0] }.sorted()[inside.count * 3 / 4]
        func fleshy(_ i: Int) -> Bool { tint.values[i] > max(least, white * (1.02 + 0.28 * max(0, 1 - tint.lights[i] / lit))) }
        // Les lettres vues sur la photo, et celles que la page imprimée porte au même endroit.
        var seen = [Int](repeating: 0, count: spots.count), expected = seen
        for i in inside {
            seen[i] = shot.ink.relief(i % columns * side, i / columns * side, side)
            expected[i] = look.printed.letters(at: spots[i]!)
        }
        let clear = Double(seen.reduce(0, +)) / Double(max(1, expected.reduce(0, +)))
        // Dans l’ombre, le papier rougit aussi, mais on y voit encore des lettres.
        let warm = spots.indices.map { spots[$0] != nil && fleshy($0) && (seen[$0] < 25 || tint.values[$0] > 1.25 * white) }
        // Un doigt est large : une lettre en couleur ou un filet du cadre ne le sont pas.
        let reach = max(1, Int(12 / unit))
        func sums(_ on: (Int) -> Bool) -> [Int32] {
            var total = [Int32](repeating: 0, count: (columns + 1) * (rows + 1))
            for r in 0..<rows {
                var row: Int32 = 0
                for c in 0..<columns {
                    if on(r * columns + c) { row += 1 }
                    total[(r + 1) * (columns + 1) + c + 1] = total[r * (columns + 1) + c + 1] + row
                }
            }
            return total
        }
        func count(_ total: [Int32], _ i: Int) -> Int32 {
            let r = i / columns, c = i % columns, a = max(0, r - reach) * (columns + 1), b = min(rows, r + reach + 1) * (columns + 1)
            let x = max(0, c - reach), y = min(columns, c + reach + 1)
            return total[b + y] - total[a + y] - total[b + x] + total[a + x]
        }
        let cold = sums { spots[$0] != nil && !warm[$0] }
        let core = warm.indices.map { warm[$0] && count(cold, $0) == 0 }, near = sums { core[$0] }
        var thick = warm.indices.map { warm[$0] && count(near, $0) > 0 }
        var best: (length: Double, tip: Spot, gate: Double, red: Float, hides: Bool, flat: Bool)?
        for start in thick.indices where thick[start] {
            var cells = [start], next = 0, doors: [Spot] = []
            thick[start] = false
            while next < cells.count {
                let at = cells[next], c = at % columns, r = at / columns
                next += 1
                var door = false
                for (x, y) in [(c - 1, r), (c + 1, r), (c, r - 1), (c, r + 1)] {
                    guard x >= 0, y >= 0, x < columns, y < rows, spots[y * columns + x] != nil else { door = true; continue }
                    let to = y * columns + x
                    if thick[to] { thick[to] = false; cells.append(to) }
                }
                if door { doors.append(spots[at]!) }
            }
            // La main vient de l’extérieur du texte.
            guard !doors.isEmpty else { continue }
            let gate = doors.reduce(Spot(), +) / Double(doors.count), places = cells.map { spots[$0]! }
            // Le titre d’une sourate, en couleur, est une bande large et basse.
            let xs = places.map(\.x), ys = places.map(\.y)
            let width = xs.max()! - xs.min()!
            guard width < 220 || ys.max()! - ys.min()! > 70 else { continue }
            let far = places.max { ($0 - gate).square < ($1 - gate).square }!, length = (far - gate).square.squareRoot()
            guard length > (gate.y > foot ? 10 : 16), length > best?.length ?? 0 else { continue }
            // Une teinte à peine rouge ne suffit pas : il faut que des lettres aient disparu à l’intérieur. Le bord du doigt, lui, ressemble à de l’encre.
            let red = cells.map { tint.values[$0] / white }.sorted()[cells.count / 2], inner = cells.filter { core[$0] }
            let gone = inner.reduce(0) { $0 + expected[$1] }
            let hidden = gone > 150 && Double(inner.reduce(0) { $0 + seen[$1] }) < 0.5 * clear * Double(gone)
            // Sous la dernière ligne, il n’en cache aucune : un doigt pâle s’y reconnaît à sa largeur, ou parce qu’on l’a déjà vu sur des lettres.
            let below = gate.y > foot && width < 130 && red > 1.07
            guard red > 1.15 || hidden || below || skin.map({ red > 1 + 0.75 * ($0 - 1) }) ?? false else { continue }
            // La dernière phalange seulement : le reste d’un doigt penché peut être plus haut que son bout.
            let slanted = length >= 70, way = (far - gate) / length
            let axis = slanted ? way : Self.slant(whole, tint, grounds, red: red * white, below: ys.min()! + 16, foot: foot, near: xs.reduce(0, +) / Double(xs.count), unit: unit)
            func reach(_ p: Spot, _ way: Spot) -> Double { (p.x * way.x + p.y * way.y) / way.square.squareRoot() }
            let last = slanted ? places.filter { reach($0 - gate, way) > length - 50 } : places
            let high = last.map(\.y).sorted()[min(5, last.count - 1)]
            // Le bout d’un doigt penché est entre son point le plus haut et le plus avancé.
            let lean = axis.map { $0 * 0.5 - Spot(0, 1) } ?? Spot(0, -1)
            let summit = last.map { reach($0, lean) }.sorted(by: >)[min(5, last.count - 1)], crest = last.filter { reach($0, lean) > summit - 10 }
            // Trop bas, il ne montre plus la dernière ligne.
            guard high < foot + 30 else { continue }
            let drift = places.reduce(Spot(), +) / Double(places.count) - gate
            best = (length, Spot(crest.reduce(0) { $0 + $1.x } / Double(crest.count), high), gate.y, red, hidden, abs(drift.x) > 4 * abs(drift.y))
        }
        guard let best else { return nil }
        // Les mots suivent le papier bombé, le doigt aussi.
        tip = sight.onPage(sight.toPhoto.apply(best.tip))
        length = best.length - max(0, best.gate - foot)
        red = best.red
        hides = best.hides
        flat = best.flat
    }

    // Un doigt court ne montre que son bout sur le texte. Son inclinaison se lit plus bas, sur le cadre et la marge :
    // le milieu de la peau, bande par bande.
    private static func slant(_ spots: [Spot?], _ tint: Tint, _ grounds: [Float], red: Float, below top: Double, foot: Double, near: Double, unit: Double) -> Spot? {
        var bands = [(sum: Spot, count: Int)](repeating: (Spot(), 0), count: 16)
        for (i, spot) in spots.enumerated() {
            guard let q = spot, q.y > top, abs(q.x - near) < 130 else { continue }
            let ground = grounds[max(0, min(8, Int((q.y - foot) / 8)))], band = Int((q.y - top) / 8)
            // Sur un cadre aussi rouge que la peau, rien ne se distingue.
            guard band < bands.count, red > 1.1 * ground, tint.values[i] > (ground + red) / 2 else { continue }
            bands[band] = (bands[band].sum + q, bands[band].count + 1)
        }
        let middles = bands.filter { Double($0.count) * unit * unit > 160 }.map { $0.sum / Double($0.count) }
        guard middles.count >= 3 else { return nil }
        let mean = middles.reduce(Spot(), +) / Double(middles.count)
        let across = middles.reduce(0) { $0 + ($1.x - mean.x) * ($1.y - mean.y) }, down = middles.reduce(0) { $0 + ($1.y - mean.y) * ($1.y - mean.y) }
        let way = Spot(-max(-2, min(2, across / down)), -1)
        return way / way.square.squareRoot()
    }
}

// Les points de la photo rangés par petites cases, pour chercher autour d’un endroit.
struct PointGrid {
    private let map: InkMap
    private let side = 16.0
    private let columns: Int, rows: Int
    private var cells: [[Int32]]

    init(_ map: InkMap) {
        self.map = map
        columns = Int((map.points.map(\.x).max() ?? 0) / 16) + 1
        rows = Int((map.points.map(\.y).max() ?? 0) / 16) + 1
        cells = Array(repeating: [], count: columns * rows)
        for (i, p) in map.points.enumerated() { cells[Int(p.y / 16) * columns + Int(p.x / 16)].append(Int32(i)) }
    }

    func each(near p: Spot, within radius: Double, _ body: (Int) -> Void) {
        guard p.x.isFinite, p.y.isFinite, abs(p.x) < 1e5, abs(p.y) < 1e5 else { return }
        let x0 = max(0, Int((p.x - radius) / side)), x1 = min(columns - 1, Int((p.x + radius) / side))
        let y0 = max(0, Int((p.y - radius) / side)), y1 = min(rows - 1, Int((p.y + radius) / side))
        guard x0 <= x1, y0 <= y1 else { return }
        for y in y0...y1 {
            for x in x0...x1 {
                for i in cells[y * columns + x] {
                    let q = map.points[Int(i)], dx = Double(q.x) - p.x, dy = Double(q.y) - p.y
                    if dx * dx + dy * dy <= radius * radius { body(Int(i)) }
                }
            }
        }
    }
}
