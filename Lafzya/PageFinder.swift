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
            for lane in 0..<4 {
                var bits: UInt64 = 0
                for k in 0..<64 {
                    let p = pattern[first + lane * 64 + k]
                    if px[at + Int(p.1) * w + Int(p.0)] < px[at + Int(p.3) * w + Int(p.2)] { bits |= 1 << UInt64(k) }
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

// Une page reconnue dans une photo. Le papier bombé est corrigé par les points voisins.
struct PageSight {
    let sheet: Int          // rang dans l’index : édition x 604 + page - 1
    let support: Int
    let share: Double       // part des points de la page visibles dans la photo et retrouvés
    let toPage: Projection
    let toPhoto: Projection
    let marks: [(photo: Spot, gap: Spot)]
    var page: Int { sheet % 604 + 1 }
    var edition: Int { sheet / 604 }
    // Aux essais, un texte étranger n’a jamais dépassé 29 points ni un dixième de la page.
    var sure: Bool { support >= 40 && share >= 0.15 }
    // Une page déjà trouvée demande moins de preuves pour être suivie.
    var likely: Bool { support >= 32 && share >= 0.12 }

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

    // Le mot visé sur la photo, parmi les cadres de la page. Entre deux lignes, la plus proche l’emporte.
    func word(at p: Spot, among frames: [CGRect]) -> Int? {
        let q = onPage(p)
        func gap(_ f: CGRect) -> Double {
            let aside = max(0, Double(f.minX) - q.x, q.x - Double(f.maxX)), over = max(0, Double(f.minY) - q.y, q.y - Double(f.maxY))
            return aside + 1.5 * over
        }
        return frames.indices.min { gap(frames[$0]) < gap(frames[$1]) }.flatMap { gap(frames[$0]) <= 14 ? $0 : nil }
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

struct PageFinder {
    let index: PageIndex

    // Un premier tri par les voix de tous les points, puis chaque page bien placée est regardée seule.
    func find(_ map: InkMap, among kept: Int = 24) -> PageSight? {
        var votes = [Int](repeating: 0, count: index.sheets)
        for match in index.nearest(map) { votes[index.entry(match.entry).sheet] += 1 }
        let grid = PointGrid(map)
        return votes.indices.filter { votes[$0] > 1 }.sorted { (votes[$0], $1) > (votes[$1], $0) }.prefix(kept)
            .compactMap { settle($0, map, grid) }.max { $0.support < $1.support }
    }

    func look(for sheet: Int, in map: InkMap) -> PageSight? { settle(sheet, map, PointGrid(map)) }

    private func settle(_ sheet: Int, _ map: InkMap, _ grid: PointGrid) -> PageSight? {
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
                grid.each(near: back.apply(entry.spot), within: round.radius) { q in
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
        let seen = mine.reduce(0) { $0 + (grid.holds(back.apply($1.0.spot)) ? 1 : 0) }
        return PageSight(sheet: sheet, support: marks.count, share: Double(marks.count) / Double(max(1, seen)), toPage: shape, toPhoto: back, marks: marks)
    }
}

// Suivre la page d’une image à l’autre. Chercher dans tout le Moushaf ne sert qu’à la trouver.
struct PageTracker {
    let finder: PageFinder
    private(set) var sheet: Int?
    private var missed = 0

    init(_ index: PageIndex) { finder = PageFinder(index: index) }

    // L’endroit visé départage les deux pages d’un livre ouvert : l’impaire à droite, la paire à gauche.
    mutating func look(_ map: InkMap, at target: Spot) -> PageSight? {
        if sheet == nil {
            // Une table ou un mur n’a presque pas d’encre.
            guard map.points.count >= 60, let first = finder.find(map), first.sure else { return nil }
            sheet = first.sheet
            missed = 0
            if first.holds(target) { return first }
        }
        guard let known = sheet else { return nil }
        let facing = known % 604 % 2 == 0 ? known + 1 : known - 1
        let seen = [known, facing].compactMap { finder.look(for: $0, in: map) }.filter(\.likely)
        guard let sight = seen.first(where: { $0.holds(target) }) ?? seen.max(by: { $0.support < $1.support }) else {
            missed += 1
            if missed > 3 { sheet = nil }
            return nil
        }
        sheet = sight.sheet
        missed = 0
        return sight
    }
}

// Une image du Moushaf papier : la page reconnue et ses mots.
struct PaperLook {
    let sight: PageSight
    let regions: [WordRegion]
    var page: Int { sight.page }

    func word(at p: Spot) -> Position? {
        sight.word(at: p, among: regions.map { $0.rect(page: page) }).map { regions[$0].position }
    }

    // Le contour d’un mot, s’il se trouve sur cette page.
    func outline(of p: Position) -> [Spot] {
        regions.first { $0.position == p }.map { sight.outline($0.rect(page: page)) } ?? []
    }
}

// Un doigt qui passe ne change rien : un mot compte quand il reste montré un instant.
struct Pointing<Word: Equatable> {
    private var last: Word?
    private var count = 0
    private var told: Word?

    // Rend un mot une seule fois. Retirer le doigt permet de montrer de nouveau le même.
    mutating func see(_ word: Word?) -> Word? {
        count = word == last ? count + 1 : 1
        last = word
        guard count >= 3, word != told else { return nil }
        told = word
        return word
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

// Le bout du doigt cache le bas du mot : viser un peu plus loin, dans le sens de la dernière phalange.
enum Finger {
    static func aim(tip: Spot, joint: Spot, knuckle: Spot) -> Spot? {
        let last = tip - joint, before = joint - knuckle, whole = tip - knuckle
        let length = last.square.squareRoot() + before.square.squareRoot()
        // Un doigt replié ou vu de face ne montre rien.
        guard length > 24, whole.square.squareRoot() > 0.9 * length else { return nil }
        return tip + last * 0.35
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

    func holds(_ p: Spot) -> Bool { p.x > 24 && p.y > 24 && p.x < Double(columns) * side - 24 && p.y < Double(rows) * side - 24 }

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
