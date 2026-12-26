import AVFoundation
import SwiftUI

// Le Moushaf papier vu par l’appareil photo. Chaque image sert à retrouver la page et le mot montré,
// puis disparaît : rien n’est gardé, rien n’est envoyé.
@MainActor @Observable final class PaperCamera {
    enum Status { case starting, ready, denied, unavailable }
    private(set) var status = Status.starting
    // Les pages que l’image montre en ce moment, plusieurs fois par seconde.
    private var looks: [PaperLook] = []
    private(set) var page: Int?
    // Vrai quand aucune page n’est reconnue depuis un moment.
    private(set) var lost = false
    @ObservationIgnored var choose: (Position) -> Void = { _ in }
    @ObservationIgnored private var seen = 0.0
    // Créé à l’ouverture de l’écran : SwiftUI prépare parfois cette vue sans la montrer.
    @ObservationIgnored private lazy var eye = PaperEye()
    var session: AVCaptureSession { eye.session }
    #if DEBUG && targetEnvironment(simulator)
    private(set) var photo: UIImage?
    #endif

    func start(_ corpus: Corpus) async {
        let directory = corpus.mushaf.pdf.deletingLastPathComponent()
        seen = ProcessInfo.processInfo.systemUptime
        eye.report = { [weak self] looks, word in
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.show(looks, word) } }
        }
        #if DEBUG && targetEnvironment(simulator)
        await demo(corpus, directory)
        #else
        let allowed: Bool
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized: allowed = true
        case .notDetermined: allowed = await AVCaptureDevice.requestAccess(for: .video)
        default: allowed = false
        }
        guard allowed else { status = .denied; return }
        guard !Task.isCancelled else { return }
        status = await eye.open(directory) ? .ready : .unavailable
        seen = ProcessInfo.processInfo.systemUptime
        #endif
    }

    func stop() {
        choose = { _ in }
        eye.close()
    }
    func fit(_ frame: PaperFrame) { eye.fit(frame) }
    // Toucher un mot sur l’image vaut un doigt posé sur le papier.
    func touch(_ p: Spot) { eye.touch(p) }
    func outline(of p: Position) -> [Spot] { looks.lazy.map { $0.outline(of: p) }.first { !$0.isEmpty } ?? [] }

    private func show(_ now: [PaperLook], _ word: Position?) {
        let time = ProcessInfo.processInfo.systemUptime
        if now.isEmpty {
            // Une seule image floue ne fait pas clignoter le surlignage.
            if !looks.isEmpty && time - seen > 0.4 { looks = [] }
            if page != nil && time - seen > 2 { page = nil }
            if !lost && time - seen > 10 { lost = true }
        } else {
            looks = now
            seen = time
            // D’un livre ouvert, la page au milieu de l’image.
            let middle = Spot(Double(PaperFrame.image.width), Double(PaperFrame.image.height)) / 2
            let front = (now.first { $0.sight.holds(middle) } ?? now[0]).page
            if page != front { page = front }
            if lost { lost = false }
        }
        if let word { choose(word) }
    }

    #if DEBUG && targetEnvironment(simulator)
    // Le simulateur n’a pas d’appareil photo : une page imprimée posée de travers et un doigt dessiné passent par la même analyse.
    private func demo(_ corpus: Corpus, _ directory: URL) async {
        let turn = 0.045, zoom = 1.92, center = CGPoint(x: 556, y: 905)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        let size = CGSize(width: 1080, height: 1920)
        let word = Position(chapter: 67, verse: 2, index: 5)
        let frame = corpus.mushaf.pages[561].first { $0.position == word }?.rect(page: 562) ?? .zero
        let image = UIGraphicsImageRenderer(size: size, format: format).image { canvas in
            let pen = canvas.cgContext
            UIColor(white: 0.36, alpha: 1).setFill()
            pen.fill(CGRect(origin: .zero, size: size))
            pen.translateBy(x: center.x, y: center.y)
            pen.rotate(by: turn)
            pen.scaleBy(x: zoom, y: zoom)
            UIColor(red: 0.96, green: 0.94, blue: 0.89, alpha: 1).setFill()
            pen.fill(CGRect(x: -277, y: -422, width: 554, height: 844))
            pen.translateBy(x: -Mushaf.size.width / 2, y: Mushaf.size.height / 2)
            pen.scaleBy(x: 1, y: -1)
            pen.setBlendMode(.multiply)
            if let page = CGPDFDocument(corpus.mushaf.pdf as CFURL)?.page(at: 562) { pen.drawPDFPage(page) }
            if !ProcessInfo.processInfo.arguments.contains("-SansMot") {
                // Dans le repère du PDF, qui monte : le doigt touche la page juste sous le mot et vient d’en bas à droite.
                pen.setBlendMode(.normal)
                pen.translateBy(x: frame.midX, y: Mushaf.size.height - frame.midY - 27)
                pen.rotate(by: 0.42)
                Self.finger(pen)
            }
        }
        photo = image
        status = await eye.play(image, directory) ? .ready : .unavailable
    }

    private static func finger(_ pen: CGContext) {
        func fill(_ box: CGRect, _ corner: CGFloat, _ colors: [CGColor]) {
            pen.saveGState()
            pen.addPath(CGPath(roundedRect: box, cornerWidth: corner, cornerHeight: corner, transform: nil))
            pen.clip()
            if let shade = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors as CFArray, locations: nil) {
                pen.drawLinearGradient(shade, start: CGPoint(x: box.minX, y: 0), end: CGPoint(x: box.maxX, y: 0), options: [])
            }
            pen.restoreGState()
        }
        let body = CGRect(x: -29, y: -900, width: 58, height: 900)
        pen.saveGState()
        pen.setShadow(offset: CGSize(width: 10, height: 12), blur: 22, color: UIColor.black.withAlphaComponent(0.45).cgColor)
        UIColor(red: 0.72, green: 0.51, blue: 0.39, alpha: 1).setFill()
        pen.addPath(CGPath(roundedRect: body, cornerWidth: 29, cornerHeight: 29, transform: nil))
        pen.fillPath()
        pen.restoreGState()
        let edge = UIColor(red: 0.66, green: 0.45, blue: 0.34, alpha: 1).cgColor, heart = UIColor(red: 0.86, green: 0.66, blue: 0.53, alpha: 1).cgColor
        fill(body, 29, [edge, heart, heart, edge])
        fill(CGRect(x: -17, y: -52, width: 34, height: 44), 15, [heart, UIColor(red: 0.95, green: 0.80, blue: 0.73, alpha: 1).cgColor, heart])
    }
    #endif
}

// Travaille sur sa propre file, image après image. Une image en retard est abandonnée.
private final class PaperEye: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate, @unchecked Sendable {
    let session = AVCaptureSession()
    var report: ([PaperLook], Position?) -> Void = { _, _ in }
    private let queue = DispatchQueue(label: "Lafzya.papier", qos: .userInitiated)
    private var reader: PaperReader?
    private var frame: PaperFrame?
    private var next = 0.0
    private var closed = false

    func open(_ directory: URL) async -> Bool {
        await withCheckedContinuation { done in
            queue.async {
                guard !self.closed, self.connect() else { done.resume(returning: false); return }
                // L’image paraît d’abord. L’empreinte des pages se charge derrière elle.
                self.session.startRunning()
                NotificationCenter.default.addObserver(self, selector: #selector(self.recover), name: AVCaptureSession.runtimeErrorNotification, object: self.session)
                done.resume(returning: self.load(directory))
            }
        }
    }

    func close() {
        queue.async {
            self.closed = true
            self.reader = nil
            NotificationCenter.default.removeObserver(self)
            if self.session.isRunning { self.session.stopRunning() }
        }
    }

    func fit(_ frame: PaperFrame) { queue.async { self.frame = frame } }
    func touch(_ p: Spot) { queue.async { self.reader?.touch(p) } }

    // iOS peut couper l’appareil photo, par exemple quand ses services redémarrent.
    @objc private func recover(_ event: Notification) {
        queue.async { if !self.closed && !self.session.isRunning { self.session.startRunning() } }
    }

    private func load(_ directory: URL) -> Bool {
        guard let data = try? Data(contentsOf: directory.appendingPathComponent("empreintes.bin"), options: .mappedIfSafe),
              let index = try? PageIndex(data), let prints = PagePrints(directory) else { return false }
        reader = PaperReader(index) { prints.page($0) }
        return true
    }

    private func connect() -> Bool {
        guard let device = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back),
              let input = try? AVCaptureDeviceInput(device: device) else { return false }
        let output = AVCaptureVideoDataOutput()
        output.videoSettings = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarFullRange]
        output.alwaysDiscardsLateVideoFrames = true
        output.setSampleBufferDelegate(self, queue: queue)
        session.beginConfiguration()
        // Des couleurs ordinaires, les mêmes sur tous les iPhone : le doigt se reconnaît à sa teinte.
        session.automaticallyConfiguresCaptureDeviceForWideColor = false
        let fits = session.canSetSessionPreset(.hd1920x1080) && session.canAddInput(input)
        if fits {
            session.sessionPreset = .hd1920x1080
            session.addInput(input)
        }
        let ready = fits && session.canAddOutput(output)
        if ready {
            session.addOutput(output)
            if let link = output.connection(with: .video), link.isVideoRotationAngleSupported(90) { link.videoRotationAngle = 90 }
        }
        session.commitConfiguration()
        // De près, l’objectif principal ne fait plus la mise au point : un léger grossissement laisse la page à distance.
        if ready, (try? device.lockForConfiguration()) != nil {
            device.videoZoomFactor = min(1.5, device.activeFormat.videoMaxZoomFactor)
            if device.isAutoFocusRangeRestrictionSupported { device.autoFocusRangeRestriction = .near }
            if device.isFocusModeSupported(.continuousAutoFocus) { device.focusMode = .continuousAutoFocus }
            device.unlockForConfiguration()
        }
        return ready
    }

    func captureOutput(_ output: AVCaptureOutput, didOutput sample: CMSampleBuffer, from connection: AVCaptureConnection) {
        let now = CMSampleBufferGetPresentationTimeStamp(sample).seconds
        guard now >= next, reader != nil, let image = CMSampleBufferGetImageBuffer(sample), let (light, tint) = Self.planes(image) else { return }
        // Tant qu’aucune page n’est trouvée, tout le Moushaf est parcouru : l’iPhone souffle entre deux recherches.
        let start = ProcessInfo.processInfo.systemUptime, known = read(light, tint)
        next = known ? now + 0.08 : now + ProcessInfo.processInfo.systemUptime - start + 0.3
    }

    private func read(_ light: GrayImage, _ tint: Tint) -> Bool {
        let frame = frame
        guard let (looks, word) = reader?.read(light, tint, shows: { frame?.shows($0) ?? true }) else { return false }
        report(looks, word)
        return !looks.isEmpty
    }

    // La clarté de l’image, réduite de moitié, et ses couleurs, que la vidéo range déjà à cette taille.
    private static func planes(_ image: CVPixelBuffer) -> (light: GrayImage, tint: Tint)? {
        CVPixelBufferLockBaseAddress(image, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(image, .readOnly) }
        guard let light = CVPixelBufferGetBaseAddressOfPlane(image, 0), let color = CVPixelBufferGetBaseAddressOfPlane(image, 1) else { return nil }
        let gray = GrayImage(halving: light.assumingMemoryBound(to: UInt8.self), width: CVPixelBufferGetWidthOfPlane(image, 0),
                             height: CVPixelBufferGetHeightOfPlane(image, 0), stride: CVPixelBufferGetBytesPerRowOfPlane(image, 0))
        guard gray.width == Int(PaperFrame.image.width), gray.height == Int(PaperFrame.image.height),
              CVPixelBufferGetWidthOfPlane(image, 1) == gray.width, CVPixelBufferGetHeightOfPlane(image, 1) == gray.height else { return nil }
        return (gray, Tint(light: gray, color: color.assumingMemoryBound(to: UInt8.self), stride: CVPixelBufferGetBytesPerRowOfPlane(image, 1)))
    }

    #if DEBUG && targetEnvironment(simulator)
    func play(_ photo: UIImage, _ directory: URL) async -> Bool {
        guard let (light, tint) = Self.planes(photo) else { return false }
        let ready = await withCheckedContinuation { done in queue.async { done.resume(returning: self.load(directory)) } }
        @Sendable func again() {
            queue.asyncAfter(deadline: .now() + 0.2) {
                guard !self.closed else { return }
                _ = self.read(light, tint)
                again()
            }
        }
        if ready { again() }
        return ready
    }

    // La clarté et les couleurs d’une image dessinée, rangées comme celles de la vidéo.
    private static func planes(_ photo: UIImage) -> (light: GrayImage, tint: Tint)? {
        let size = PaperFrame.image, width = Int(size.width), height = Int(size.height)
        guard let picture = photo.cgImage,
              let canvas = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                                     space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        canvas.draw(picture, in: CGRect(origin: .zero, size: size))
        guard let dots = canvas.data?.assumingMemoryBound(to: UInt8.self) else { return nil }
        var light: [UInt8] = [], color: [UInt8] = []
        for i in 0..<(width * height) {
            let red = Float(dots[4 * i]), green = Float(dots[4 * i + 1]), blue = Float(dots[4 * i + 2])
            let y = 0.2126 * red + 0.7152 * green + 0.0722 * blue
            light.append(UInt8(y))
            color.append(UInt8(128 + (blue - y) / 1.8556))
            color.append(UInt8(128 + (red - y) / 1.5748))
        }
        let gray = GrayImage(width: width, height: height, pixels: light)
        return (gray, Tint(light: gray, color: color, stride: 2 * width))
    }
    #endif
}

// L’image en direct, avec le mot surligné par-dessus.
struct PaperImage: UIViewRepresentable {
    let camera: PaperCamera
    let outline: [CGPoint]

    func makeUIView(context: Context) -> PaperScreen { PaperScreen(camera.session) }

    func updateUIView(_ view: PaperScreen, context: Context) {
        #if DEBUG && targetEnvironment(simulator)
        view.layer.contents = camera.photo?.cgImage
        view.layer.contentsGravity = .resizeAspectFill
        #endif
        view.mark(outline)
    }
}

final class PaperScreen: UIView {
    #if !(DEBUG && targetEnvironment(simulator))
    override class var layerClass: AnyClass { AVCaptureVideoPreviewLayer.self }
    #endif
    private let word = CAShapeLayer()

    init(_ session: AVCaptureSession) {
        super.init(frame: .zero)
        backgroundColor = .black
        clipsToBounds = true
        if let preview = layer as? AVCaptureVideoPreviewLayer {
            preview.session = session
            preview.videoGravity = .resizeAspectFill
        }
        word.fillColor = UIColor(rgb: 0xFF7A45).cgColor
        word.strokeColor = word.fillColor
        word.lineWidth = 7
        word.lineJoin = .round
        word.opacity = 0.36
        layer.addSublayer(word)
        isAccessibilityElement = true
        accessibilityLabel = "Image de votre Moushaf papier"
    }

    required init?(coder: NSCoder) { fatalError("Initialisation par code uniquement") }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard let link = (layer as? AVCaptureVideoPreviewLayer)?.connection, link.isVideoRotationAngleSupported(90) else { return }
        link.videoRotationAngle = 90
    }

    // Le surlignage glisse vers sa nouvelle place : l’analyse va moins vite que l’image.
    func mark(_ points: [CGPoint]) {
        guard let first = points.first else {
            word.removeAllAnimations()
            word.path = nil
            return
        }
        let line = CGMutablePath()
        line.move(to: first)
        points.dropFirst().forEach { line.addLine(to: $0) }
        line.closeSubpath()
        let old = word.presentation()?.path ?? word.path
        word.path = line
        guard let old else { return }
        let slide = CABasicAnimation(keyPath: "path")
        slide.fromValue = old
        slide.duration = 0.1
        word.add(slide, forKey: "path")
    }
}
