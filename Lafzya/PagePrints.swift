#if canImport(CoreGraphics)
import CoreGraphics
import Foundation

// Les pages des trois éditions telles qu’elles sont imprimées, dessinées en gris depuis les PDF de l’app.
// Les lettres d’une photo sont comparées à celles-ci pour prouver qu’il s’agit bien de la même page.
final class PagePrints {
    private let books: [(pdf: CGPDFDocument, words: [[WordRegion]])]
    // La même page sert à chaque image : les dernières dessinées restent en mémoire.
    private var kept: [Int: PagePrint] = [:]
    private var order: [Int] = []

    init?(_ directory: URL) {
        books = Edition.allCases.compactMap { edition in
            guard let pdf = CGPDFDocument(directory.appendingPathComponent("Moushaf\(edition.rawValue).pdf") as CFURL), pdf.numberOfPages >= 604,
                  let words = try? Mushaf.regions(of: edition, in: directory), words.count == 604 else { return nil }
            return (pdf, words)
        }
        guard books.count == Edition.allCases.count else { return nil }
    }

    // Une page, d’après son rang dans l’index : édition x 604 + page - 1.
    func page(_ sheet: Int) -> PagePrint? {
        if let print = kept[sheet] { return print }
        let book = books[sheet / 604], number = sheet % 604 + 1
        guard let page = book.pdf.page(at: number), let image = Self.draw(page) else { return nil }
        let print = PagePrint(image, book.words[number - 1], page: number)
        if order.count == 24 { kept[order.removeFirst()] = nil }
        order.append(sheet)
        kept[sheet] = print
        return print
    }

    private static func draw(_ page: CGPDFPage) -> GrayImage? {
        let width = PagePrint.width, height = PagePrint.height, scale = CGFloat(width) / Mushaf.size.width
        var pixels = [UInt8](repeating: 255, count: width * height)
        let done = pixels.withUnsafeMutableBytes { paper -> Bool in
            guard let pen = CGContext(data: paper.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width,
                                      space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return false }
            // Le haut de la page touche le haut de l’image, comme dans l’index.
            pen.translateBy(x: 0, y: CGFloat(height) - Mushaf.size.height * scale)
            pen.scaleBy(x: scale, y: scale)
            pen.drawPDFPage(page)
            return true
        }
        return done ? GrayImage(width: width, height: height, pixels: pixels) : nil
    }
}
#endif
