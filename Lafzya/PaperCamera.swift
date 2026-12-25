import AVFoundation
import SwiftUI
import Vision

// Le Moushaf papier vu par l’appareil photo. Chaque image sert à retrouver la page et le mot montré,
// puis disparaît : rien n’est gardé, rien n’est envoyé.
@MainActor @Observable final class PaperCamera {
    enum Status { case starting, ready, denied, unavailable }
    private(set) var status = Status.starting
    // Ce que l’image montre en ce moment, plusieurs fois par seconde.
    private(set) var look: PaperLook?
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
        eye.report = { [weak self] look, word in
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.show(look, word) } }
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

    private func show(_ now: PaperLook?, _ word: Position?) {
        look = now
        let time = ProcessInfo.processInfo.systemUptime
        if let now {
            seen = time
            if page != now.page { page = now.page }
            if lost { lost = false }
        } else {
            if page != nil && time - seen > 2 { page = nil }
            if !lost && time - seen > 10 { lost = true }
        }
        if let word { choose(word) }
    }

    #if DEBUG && targetEnvironment(simulator)
    // Le simulateur n’a pas d’appareil photo : une page imprimée, posée de travers, passe par la même analyse.
    private func demo(_ corpus: Corpus, _ directory: URL) async {
        let turn = 0.045, zoom = 1.92, center = CGPoint(x: 556, y: 905)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        let size = CGSize(width: 1080, height: 1920)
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
        }
        photo = image
        let word = Position(chapter: 67, verse: 2, index: 5)
        let frame = corpus.mushaf.pages[561].first { $0.position == word }?.rect(page: 562) ?? .zero
        let x = Double(frame.midX - Mushaf.size.width / 2) * zoom, y = Double(frame.midY - Mushaf.size.height / 2) * zoom
        let spot = Spot(Double(center.x) + x * cos(turn) - y * sin(turn), Double(center.y) + x * sin(turn) + y * cos(turn)) / 2
        status = await eye.play(image, directory) ? .ready : .unavailable
        if !ProcessInfo.processInfo.arguments.contains("-SansMot") { eye.touch(spot) }
    }
    #endif
}

// Travaille sur sa propre file, image après image. Une image en retard est abandonnée.
private final class PaperEye: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate, @unchecked Sendable {
    let session = AVCaptureSession()
    var report: (PaperLook?, Position?) -> Void = { _, _ in }
    private let queue = DispatchQueue(label: "Lafzya.papier", qos: .userInitiated)
    private var directory: URL?
    private var tracker: PageTracker?
    private var layouts: [Edition: [[WordRegion]]] = [:]
    private var frame: PaperFrame?
    private var target = Spot(270, 480)
    private var pointing = Pointing<Position>()
    private var touched: (spot: Spot, tries: Int)?
    private var next = 0.0
    private var closed = false
    private let hands: VNDetectHumanHandPoseRequest = {
        let request = VNDetectHumanHandPoseRequest()
        request.maximumHandCount = 2
        return request
    }()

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
            self.tracker = nil
            NotificationCenter.default.removeObserver(self)
            if self.session.isRunning { self.session.stopRunning() }
        }
    }

    func fit(_ frame: PaperFrame) { queue.async { self.frame = frame } }
    func touch(_ p: Spot) { queue.async { self.touched = (p, 12) } }

    // iOS peut couper l’appareil photo, par exemple quand ses services redémarrent.
    @objc private func recover(_ event: Notification) {
        queue.async { if !self.closed && !self.session.isRunning { self.session.startRunning() } }
    }

    private func load(_ directory: URL) -> Bool {
        self.directory = directory
        guard let data = try? Data(contentsOf: directory.appendingPathComponent("empreintes.bin"), options: .mappedIfSafe),
              let index = try? PageIndex(data) else { return false }
        tracker = PageTracker(index)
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
        guard now >= next, tracker != nil, let image = CMSampleBufferGetImageBuffer(sample), let gray = GrayImage(image) else { return }
        // Tant qu’aucune page n’est trouvée, tout le Moushaf est parcouru : trois fois par seconde suffisent.
        let known = read(gray, finger: tracker?.sheet == nil ? nil : finger(in: image))
        next = now + (known ? 0.08 : 0.3)
    }

    private func read(_ gray: GrayImage, finger: Spot?) -> Bool {
        let finger = finger.flatMap { frame?.shows($0) == false ? nil : $0 }
        if let aim = touched?.spot ?? finger { target = aim }
        let map = InkReader.read(gray, count: 1000, levels: 5)
        var look: PaperLook?
        if let sight = tracker?.look(map, at: target), let words = words(of: sight) { look = PaperLook(sight: sight, regions: words) }
        var word = pointing.see(finger.flatMap { look?.word(at: $0) })
        if let touch = touched {
            word = look?.word(at: touch.spot) ?? word
            touched = word != nil || touch.tries == 0 ? nil : (touch.spot, touch.tries - 1)
        }
        report(look, word)
        return look != nil
    }

    // L’édition imprimée n’est pas forcément celle choisie dans l’app. Chacune se lit une fois.
    private func words(of sight: PageSight) -> [WordRegion]? {
        let edition = Edition.allCases[sight.edition]
        if layouts[edition] == nil, let directory { layouts[edition] = try? Mushaf.regions(of: edition, in: directory) }
        return layouts[edition]?[sight.page - 1]
    }

    // L’index tendu, dessous ou à côté du mot. Une main qui tient le livre ne montre rien.
    private func finger(in image: CVPixelBuffer) -> Spot? {
        try? VNImageRequestHandler(cvPixelBuffer: image, orientation: .up).perform([hands])
        let size = PaperFrame.image
        func spot(_ p: VNRecognizedPoint) -> Spot { Spot(Double(p.location.x * size.width), Double((1 - p.location.y) * size.height)) }
        let aims = (hands.results ?? []).compactMap { hand -> (sure: Float, aim: Spot)? in
            guard let points = try? hand.recognizedPoints(.indexFinger),
                  let tip = points[.indexTip], let joint = points[.indexDIP], let knuckle = points[.indexPIP],
                  min(tip.confidence, joint.confidence) > 0.4, knuckle.confidence > 0.3,
                  let aim = Finger.aim(tip: spot(tip), joint: spot(joint), knuckle: spot(knuckle)) else { return nil }
            return (tip.confidence, aim)
        }
        return aims.max { $0.sure < $1.sure }?.aim
    }

    #if DEBUG && targetEnvironment(simulator)
    func play(_ photo: UIImage, _ directory: URL) async -> Bool {
        let size = PaperFrame.image
        let width = Int(size.width), height = Int(size.height)
        guard let canvas = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width,
                                     space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue),
              let picture = photo.cgImage else { return false }
        canvas.draw(picture, in: CGRect(origin: .zero, size: size))
        guard let light = canvas.data?.assumingMemoryBound(to: UInt8.self) else { return false }
        let image = GrayImage(width: width, height: height, pixels: Array(UnsafeBufferPointer(start: light, count: width * height)))
        let ready = await withCheckedContinuation { done in queue.async { done.resume(returning: self.load(directory)) } }
        @Sendable func again() {
            queue.asyncAfter(deadline: .now() + 0.2) {
                guard !self.closed else { return }
                _ = self.read(image, finger: nil)
                again()
            }
        }
        if ready { again() }
        return ready
    }
    #endif
}

private extension GrayImage {
    init?(_ image: CVPixelBuffer) {
        CVPixelBufferLockBaseAddress(image, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(image, .readOnly) }
        guard let light = CVPixelBufferGetBaseAddressOfPlane(image, 0) else { return nil }
        self.init(halving: light.assumingMemoryBound(to: UInt8.self), width: CVPixelBufferGetWidthOfPlane(image, 0),
                  height: CVPixelBufferGetHeightOfPlane(image, 0), stride: CVPixelBufferGetBytesPerRowOfPlane(image, 0))
        guard width == Int(PaperFrame.image.width), height == Int(PaperFrame.image.height) else { return nil }
    }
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
