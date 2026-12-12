import AppKit
import QuartzCore
import SwiftUI
import HalcyonUI

/// 扫描活动的语义输入，驱动矢量块阵。
struct SweepScanActivity: Equatable {
    enum Phase: Equatable { case structure, measure, compare }

    /// 真实确定进度 0...1；nil 表示未定量，绝不画成百分比。
    var phase: Phase
    var fraction: Double?
    /// 数据更新（路径、计数变化）时改变；值决定亮点落在哪一块，变化触发一次亮点。
    var pulseSeed: Int

    init(phase: Phase, fraction: Double? = nil, pulseSeed: Int = 0) {
        self.phase = phase
        self.fraction = fraction
        self.pulseSeed = pulseSeed
    }
}

enum SweepScanMotion: Equatable { case automatic, still }

struct SweepScanField: View {
    let activity: SweepScanActivity
    let motion: SweepScanMotion

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.surfaceIsActive) private var surfaceIsActive
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast

    init(activity: SweepScanActivity, motion: SweepScanMotion = .automatic) {
        self.activity = activity
        self.motion = motion
    }

    var body: some View {
        SweepScanFieldRepresentable(
            activity: activity,
            motion: motion,
            surfaceIsActive: surfaceIsActive,
            reduceMotion: reduceMotion,
            highContrast: colorSchemeContrast == .increased
        )
        .accessibilityHidden(true)
        .allowsHitTesting(false)
    }
}

private struct SweepScanFieldRepresentable: NSViewRepresentable {
    let activity: SweepScanActivity
    let motion: SweepScanMotion
    let surfaceIsActive: Bool
    let reduceMotion: Bool
    let highContrast: Bool

    func makeNSView(context: Context) -> SweepScanFieldView {
        let view = SweepScanFieldView(frame: .zero)
        view.update(
            activity: activity,
            motion: motion,
            surfaceIsActive: surfaceIsActive,
            reduceMotion: reduceMotion,
            highContrast: highContrast
        )
        return view
    }

    func updateNSView(_ view: SweepScanFieldView, context: Context) {
        view.update(
            activity: activity,
            motion: motion,
            surfaceIsActive: surfaceIsActive,
            reduceMotion: reduceMotion,
            highContrast: highContrast
        )
    }
}

private final class SweepScanFieldView: NSView {
    private static let motionKey = "halcyon.sweep.scan.beam"
    private static let pulseKey = "halcyon.sweep.scan.pulse"
    private static let phaseKey = "halcyon.sweep.scan.phase"
    private static let progressKey = "halcyon.sweep.scan.progress"
    /// 一次扫过的时长，之后留一小段空白再开始下一趟，节奏不显得急促。
    private static let sweepDuration: CFTimeInterval = 2.6
    private static let sweepRest: CFTimeInterval = 0.7
    private static let tailWidthFraction: CGFloat = 0.32
    private static let beamLead: CGFloat = 3
    private static let beamLineWidth: CGFloat = 1.5
    private static let markerRadius: CGFloat = 1.8
    private static let ringDiameter: CGFloat = 12
    private static let blockCorner: CGFloat = 2.5

    /// 底块色调：在卡片底色上向灰蓝（三级文字色）或灰青（强调色）混出的不透明色。
    /// 浅色下亮度约 200–225，深色下约 55–85；比例只取自主题色，换主题时随之变化。
    private struct ToneRecipe {
        var slate: CGFloat
        var accent: CGFloat
    }

    private static let lightTones: [ToneRecipe] = [
        ToneRecipe(slate: 0.40, accent: 0),
        ToneRecipe(slate: 0.24, accent: 0),
        ToneRecipe(slate: 0.20, accent: 0.12),
        ToneRecipe(slate: 0.30, accent: 0.13)
    ]
    private static let darkTones: [ToneRecipe] = [
        ToneRecipe(slate: 0.30, accent: 0),
        ToneRecipe(slate: 0.50, accent: 0),
        ToneRecipe(slate: 0.32, accent: 0.12),
        ToneRecipe(slate: 0.22, accent: 0.10)
    ]
    /// 各色调出现的权重，灰蓝为主、灰青点缀。
    private static let toneWeights = [30, 30, 22, 18]

    private let baseGroup = CALayer()
    private let toneLayers = (0..<4).map { _ in CAShapeLayer() }
    private let pairLayer = CAShapeLayer()
    private let progressLayer = CAShapeLayer()
    private let progressMask = CALayer()
    private let litLayer = CAShapeLayer()
    private let beamMask = CAGradientLayer()
    private let beamCarrier = CALayer()
    private let trailWash = CAGradientLayer()
    private let beamLine = CALayer()
    private let staticMarkers = CAShapeLayer()
    private let pulseBlock = CAShapeLayer()
    private let pulseRing = CAShapeLayer()

    private var blocks: [CGRect] = []
    private var lastLayoutSize: CGSize?
    private var activity: SweepScanActivity?
    private var motion: SweepScanMotion = .automatic
    private var surfaceIsActive = false
    private var reduceMotion = false
    private var highContrast = false
    private var lastPulseTime: CFTimeInterval = -.infinity
    private var progressWidth: CGFloat?
    private var motionSize: CGSize?
    private var toneFillColors: [CGColor] = []
    private var toneStrokeColors: [CGColor] = []

    private var animates: Bool {
        motion == .automatic
            && surfaceIsActive
            && !reduceMotion
            && window != nil
            && !isHiddenOrHasHiddenAncestor
            && !visibleRect.isEmpty
    }

    /// 阶段切换只用不透明度，减少动态效果时也保留；静止或不可见时直接换样式。
    private var fadesPhase: Bool {
        motion == .automatic && surfaceIsActive && window != nil && !isHiddenOrHasHiddenAncestor
    }

    /// 数据脉冲：减少动态效果时只保留块的淡入淡出，不放大、不移动。
    private var pulses: Bool {
        fadesPhase && !visibleRect.isEmpty
    }

    private var observedClipView: NSClipView?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layerContentsRedrawPolicy = .never
        configureLayers()
        resolveColors()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is unavailable") }

    override var isFlipped: Bool { true }
    override var isOpaque: Bool { false }

    private func configureLayers() {
        for tone in toneLayers {
            tone.fillRule = .nonZero
            baseGroup.addSublayer(tone)
        }
        pairLayer.fillRule = .nonZero
        pairLayer.fillColor = nil
        pairLayer.lineWidth = 0.8
        progressLayer.fillRule = .nonZero
        progressLayer.strokeColor = nil
        progressMask.anchorPoint = .zero
        progressMask.backgroundColor = NSColor.white.cgColor
        progressLayer.mask = progressMask

        // 锋线在右缘：遮罩从左侧透明渐亮到锋线处全亮，越过锋线立即收住，形成拖尾。
        litLayer.fillRule = .nonZero
        litLayer.strokeColor = nil
        litLayer.mask = beamMask
        beamMask.startPoint = CGPoint(x: 0, y: 0.5)
        beamMask.endPoint = CGPoint(x: 1, y: 0.5)
        trailWash.startPoint = CGPoint(x: 0, y: 0.5)
        trailWash.endPoint = CGPoint(x: 1, y: 0.5)

        beamLine.shadowOffset = .zero
        beamLine.shadowRadius = 5
        beamLine.shadowOpacity = 1
        beamCarrier.addSublayer(trailWash)
        beamCarrier.addSublayer(beamLine)

        staticMarkers.fillRule = .nonZero
        pulseBlock.fillRule = .nonZero
        pulseBlock.opacity = 0
        pulseRing.fillColor = nil
        pulseRing.lineWidth = 1.25
        pulseRing.bounds = CGRect(x: 0, y: 0, width: Self.ringDiameter, height: Self.ringDiameter)
        pulseRing.path = CGPath(
            ellipseIn: pulseRing.bounds.insetBy(dx: 0.75, dy: 0.75),
            transform: nil
        )
        pulseRing.opacity = 0

        guard let root = layer else { return }
        root.addSublayer(baseGroup)
        root.addSublayer(pairLayer)
        root.addSublayer(progressLayer)
        root.addSublayer(litLayer)
        root.addSublayer(beamCarrier)
        root.addSublayer(staticMarkers)
        root.addSublayer(pulseBlock)
        root.addSublayer(pulseRing)
    }

    func update(
        activity newActivity: SweepScanActivity,
        motion newMotion: SweepScanMotion,
        surfaceIsActive newSurfaceIsActive: Bool,
        reduceMotion newReduceMotion: Bool,
        highContrast newHighContrast: Bool
    ) {
        let previousActivity = activity
        let activityChanged = previousActivity != newActivity
        let phaseChanged = previousActivity?.phase != newActivity.phase
        let progressChanged = normalizedFraction(previousActivity?.fraction)
            != normalizedFraction(newActivity.fraction)
        let pulseChanged = previousActivity?.pulseSeed != newActivity.pulseSeed
        let environmentChanged = motion != newMotion
            || surfaceIsActive != newSurfaceIsActive
            || reduceMotion != newReduceMotion
            || highContrast != newHighContrast

        guard activityChanged || environmentChanged else { return }

        activity = newActivity
        motion = newMotion
        surfaceIsActive = newSurfaceIsActive
        reduceMotion = newReduceMotion
        highContrast = newHighContrast

        if environmentChanged {
            resolveColors()
        } else if phaseChanged {
            applyBaseStyle(animate: previousActivity != nil && fadesPhase)
        }
        if progressChanged {
            updateProgress(animate: previousActivity != nil && animates)
        }

        updateMotion()
        updateStaticMarkers()
        if pulseChanged, previousActivity != nil, pulses {
            playPulse(seed: newActivity.pulseSeed)
        }
    }

    override func layout() {
        super.layout()
        guard lastLayoutSize != bounds.size else { return }
        lastLayoutSize = bounds.size
        rebuildGeometry(size: bounds.size)
        layoutLayers(size: bounds.size)
        updateProgress(animate: false)
        motionSize = nil
        updateMotion()
        updateStaticMarkers()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        resolveColors()
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        applyContentsScale()
    }

    override func updateLayer() {
        resolveColors()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        observeEnclosingClipView()
        applyContentsScale()
        resolveColors()
        updateMotion()
        updateStaticMarkers()
    }

    override func viewDidHide() {
        super.viewDidHide()
        updateMotion()
        updateStaticMarkers()
    }

    override func viewDidUnhide() {
        super.viewDidUnhide()
        updateMotion()
        updateStaticMarkers()
    }

    /// 卡片滚出可见区域时停下扫光；滚回来再接上。
    private func observeEnclosingClipView() {
        let clipView = window == nil ? nil : enclosingScrollView?.contentView
        guard clipView !== observedClipView else { return }
        if let observedClipView {
            NotificationCenter.default.removeObserver(
                self, name: NSView.boundsDidChangeNotification, object: observedClipView)
        }
        observedClipView = clipView
        if let clipView {
            clipView.postsBoundsChangedNotifications = true
            NotificationCenter.default.addObserver(
                self, selector: #selector(enclosingClipViewDidScroll(_:)),
                name: NSView.boundsDidChangeNotification, object: clipView)
        }
    }

    @objc private func enclosingClipViewDidScroll(_ notification: Notification) {
        guard animates != (beamCarrier.animation(forKey: Self.motionKey) != nil) else { return }
        updateMotion()
        updateStaticMarkers()
    }

    private func rebuildGeometry(size: CGSize) {
        let width = size.width
        let height = size.height
        let tonePaths = toneLayers.map { _ in CGMutablePath() }
        let allPath = CGMutablePath()
        let pairPath = CGMutablePath()
        blocks.removeAll(keepingCapacity: true)

        guard width > 0, height > 0 else {
            setPaths(tonePaths: tonePaths, allPath: allPath, pairPath: pairPath)
            return
        }

        let rowGap: CGFloat = 3
        let rowCount = max(1, Int((height + rowGap) / 12.5))
        let maximumRowHeight = min(11, (height - CGFloat(rowCount - 1) * rowGap) / CGFloat(rowCount))
        let rowStep = maximumRowHeight + rowGap
        let contentHeight = CGFloat(rowCount) * rowStep - rowGap
        let firstY = max(0, (height - contentHeight) / 2)
        let horizontalInset: CGFloat = 2
        let rightEdge = width - horizontalInset
        let totalWeight = Self.toneWeights.reduce(0, +)

        // 每行用固定种子：窗口变宽只在行尾续块，内容列变高只增减行，已有块不重新洗牌。
        for row in 0..<rowCount {
            var generator = SweepScanGenerator(seed: 0xC2B2AE3D ^ UInt32(row + 1) &* 0x9E3779B1)
            var toneGenerator = SweepScanGenerator(seed: 0x27D4EB2F ^ UInt32(row + 1) &* 0x85EBCA6B)
            let rowHeight = min(maximumRowHeight, max(min(9, maximumRowHeight), CGFloat(generator.next(in: 18...22)) / 2))
            let y = firstY + CGFloat(row) * rowStep
            var x = horizontalInset
            var previousTone = -1

            while x + 8 <= rightEdge {
                let remaining = rightEdge - x
                let blockWidth = min(CGFloat(generator.next(in: 14...64)), remaining)
                guard blockWidth >= 8 else { break }

                let rect = CGRect(x: x, y: y, width: blockWidth, height: rowHeight)
                let shape = CGPath(
                    roundedRect: rect,
                    cornerWidth: Self.blockCorner,
                    cornerHeight: Self.blockCorner,
                    transform: nil
                )
                // 相邻块尽量换色调，避免成片同色；重抽一次仍相同就保留，留些自然的连片。
                var tone = Self.pickTone(&toneGenerator, totalWeight: totalWeight)
                if tone == previousTone {
                    tone = Self.pickTone(&toneGenerator, totalWeight: totalWeight)
                }
                previousTone = tone
                tonePaths[tone].addPath(shape)
                allPath.addPath(shape)
                blocks.append(rect)
                x += blockWidth + 4
            }
        }

        for index in stride(from: 2, to: blocks.count, by: 7) {
            for pair in [index, index + 1] where pair < blocks.count {
                pairPath.addPath(CGPath(
                    roundedRect: blocks[pair],
                    cornerWidth: Self.blockCorner,
                    cornerHeight: Self.blockCorner,
                    transform: nil
                ))
            }
        }
        setPaths(tonePaths: tonePaths, allPath: allPath, pairPath: pairPath)
    }

    private static func pickTone(_ generator: inout SweepScanGenerator, totalWeight: Int) -> Int {
        var roll = generator.next(in: 0...(totalWeight - 1))
        for (index, weight) in toneWeights.enumerated() {
            if roll < weight { return index }
            roll -= weight
        }
        return toneWeights.count - 1
    }

    private func setPaths(tonePaths: [CGPath], allPath: CGPath, pairPath: CGPath) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for (tone, path) in zip(toneLayers, tonePaths) {
            tone.path = path
        }
        pairLayer.path = pairPath
        progressLayer.path = allPath
        litLayer.path = allPath
        CATransaction.commit()
    }

    private var tailWidth: CGFloat {
        max(24, bounds.width * Self.tailWidthFraction)
    }

    private func layoutLayers(size: CGSize) {
        let bounds = CGRect(origin: .zero, size: size)
        let center = CGPoint(x: size.width / 2, y: size.height / 2)
        let tail = tailWidth
        let beamBounds = CGRect(x: 0, y: 0, width: tail + Self.beamLead, height: size.height)
        // 锚点放在锋线处，position.x 就是锋线的横坐标。
        let beamAnchor = CGPoint(x: tail / beamBounds.width, y: 0.5)
        let edge = NSNumber(value: Double(tail / beamBounds.width))

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for shape in [baseGroup, pairLayer, progressLayer, litLayer, staticMarkers, pulseBlock] as [CALayer] {
            shape.bounds = bounds
            shape.position = center
        }
        for tone in toneLayers {
            tone.frame = bounds
        }
        progressMask.bounds = bounds
        progressMask.position = .zero

        for layer in [beamMask, beamCarrier] as [CALayer] {
            layer.bounds = beamBounds
            layer.anchorPoint = beamAnchor
        }
        beamMask.locations = [0, NSNumber(value: edge.doubleValue * 0.45), NSNumber(value: edge.doubleValue * 0.86), edge, 1]
        trailWash.frame = beamBounds
        trailWash.locations = [0, NSNumber(value: edge.doubleValue * 0.6), edge, 1]
        let lineRect = CGRect(
            x: tail - Self.beamLineWidth / 2,
            y: 0,
            width: Self.beamLineWidth,
            height: size.height
        )
        beamLine.frame = lineRect
        beamLine.cornerRadius = Self.beamLineWidth / 2
        beamLine.shadowPath = CGPath(
            roundedRect: CGRect(origin: .zero, size: lineRect.size),
            cornerWidth: Self.beamLineWidth / 2,
            cornerHeight: Self.beamLineWidth / 2,
            transform: nil
        )
        placeBeamAtRest()
        CATransaction.commit()
        applyContentsScale()
    }

    /// 静止时扫光停在块阵偏右处，仍能看出「已扫过 / 未扫到」的分界。
    private func placeBeamAtRest() {
        let rest = CGPoint(x: bounds.width * 0.62, y: bounds.midY)
        beamMask.position = rest
        beamCarrier.position = rest
    }

    private func applyContentsScale() {
        let scale = window?.backingScaleFactor ?? 2
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for layer in toneLayers + [pairLayer, progressLayer, litLayer, staticMarkers, pulseBlock, pulseRing] {
            layer.contentsScale = scale
        }
        CATransaction.commit()
    }

    private func resolveColors() {
        let increaseContrast = highContrast || NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast
        effectiveAppearance.performAsCurrentDrawingAppearance {
            // 主题色多为动态色；在当前外观下先解析成 sRGB 再混色，不能对半透明令牌改 alpha。
            let surface = Self.components(DesignTokens.Colors.surfaceNSColor)
            let slate = Self.components(DesignTokens.Colors.textTertiaryNSColor)
            let accentColor = DesignTokens.Colors.accentFillNSColor
            let accent = Self.components(accentColor)
            let secondary = DesignTokens.Colors.textSecondaryNSColor
            let isLight = Self.luminance(surface) > 0.5
            let recipes = isLight ? Self.lightTones : Self.darkTones
            let slateBoost: CGFloat = increaseContrast ? 1.35 : 1

            toneFillColors = recipes.map { recipe -> CGColor in
                let base = Self.mix(surface, slate, recipe.slate * slateBoost)
                return Self.cgColor(Self.mix(base, accent, recipe.accent))
            }
            toneStrokeColors = recipes.map { recipe -> CGColor in
                if increaseContrast { return secondary.withAlphaComponent(0.9).cgColor }
                let base = Self.mix(surface, slate, min(1, recipe.slate + 0.22))
                return Self.cgColor(Self.mix(base, accent, recipe.accent))
            }

            CATransaction.begin()
            CATransaction.setDisableActions(true)
            pairLayer.strokeColor = accentColor.withAlphaComponent(increaseContrast ? 0.95 : 0.82).cgColor
            progressLayer.fillColor = accentColor.withAlphaComponent(0.32).cgColor
            litLayer.fillColor = accentColor.cgColor
            let clearAccent = accentColor.withAlphaComponent(0)
            beamMask.colors = [
                NSColor.white.withAlphaComponent(0).cgColor,
                NSColor.white.withAlphaComponent(0.16).cgColor,
                NSColor.white.withAlphaComponent(0.5).cgColor,
                NSColor.white.cgColor,
                NSColor.white.withAlphaComponent(0).cgColor
            ]
            trailWash.colors = [
                clearAccent.cgColor,
                accentColor.withAlphaComponent(isLight ? 0.05 : 0.06).cgColor,
                accentColor.withAlphaComponent(isLight ? 0.16 : 0.2).cgColor,
                clearAccent.cgColor
            ]
            beamLine.backgroundColor = accentColor.cgColor
            beamLine.shadowColor = accentColor.withAlphaComponent(isLight ? 0.45 : 0.7).cgColor
            staticMarkers.fillColor = accentColor.cgColor
            pulseBlock.fillColor = accentColor.cgColor
            pulseRing.strokeColor = accentColor.cgColor
            applyBaseStyle(animate: false)
            CATransaction.commit()
        }
    }

    private typealias RGBA = (red: CGFloat, green: CGFloat, blue: CGFloat, alpha: CGFloat)

    private static func components(_ color: NSColor) -> RGBA {
        let resolved = color.usingColorSpace(.sRGB) ?? .gray
        return (resolved.redComponent, resolved.greenComponent, resolved.blueComponent, resolved.alphaComponent)
    }

    private static func mix(_ from: RGBA, _ to: RGBA, _ amount: CGFloat) -> RGBA {
        let t = min(1, max(0, amount))
        return (
            from.red + (to.red - from.red) * t,
            from.green + (to.green - from.green) * t,
            from.blue + (to.blue - from.blue) * t,
            1
        )
    }

    private static func luminance(_ color: RGBA) -> CGFloat {
        0.2126 * color.red + 0.7152 * color.green + 0.0722 * color.blue
    }

    private static func cgColor(_ color: RGBA) -> CGColor {
        CGColor(srgbRed: color.red, green: color.green, blue: color.blue, alpha: color.alpha)
    }

    private func applyBaseStyle(animate: Bool) {
        guard let phase = activity?.phase,
              toneFillColors.count == toneLayers.count,
              toneStrokeColors.count == toneLayers.count else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if animate {
            let fade = CATransition()
            fade.type = .fade
            fade.duration = 0.2
            fade.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            baseGroup.add(fade, forKey: Self.phaseKey)
        }
        for (index, tone) in toneLayers.enumerated() {
            switch phase {
            case .structure:
                // 只读到结构时只画轮廓，大小还没算出来。
                tone.fillColor = nil
                tone.strokeColor = toneStrokeColors[index]
                tone.lineWidth = 1
            case .measure, .compare:
                tone.fillColor = toneFillColors[index]
                tone.strokeColor = nil
            }
        }
        pairLayer.isHidden = phase != .compare
        CATransaction.commit()
    }

    private func updateProgress(animate: Bool) {
        let targetWidth = normalizedFraction(activity?.fraction).map { CGFloat($0) * bounds.width }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        progressLayer.isHidden = targetWidth == nil
        guard let targetWidth else {
            progressMask.removeAnimation(forKey: Self.progressKey)
            progressMask.bounds = CGRect(origin: .zero, size: bounds.size)
            progressMask.position = .zero
            progressWidth = nil
            CATransaction.commit()
            return
        }

        let oldWidth = progressWidth ?? targetWidth
        progressMask.bounds = CGRect(x: 0, y: 0, width: targetWidth, height: bounds.height)
        progressMask.position = .zero
        progressWidth = targetWidth
        if animate, oldWidth != targetWidth {
            let change = CABasicAnimation(keyPath: "bounds.size.width")
            change.fromValue = oldWidth
            change.toValue = targetWidth
            change.duration = 0.25
            change.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            progressMask.add(change, forKey: Self.progressKey)
        } else {
            progressMask.removeAnimation(forKey: Self.progressKey)
        }
        CATransaction.commit()
    }

    private func updateMotion() {
        let shouldAnimate = animates
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let showsBeam = !blocks.isEmpty
        beamMask.isHidden = !showsBeam
        litLayer.isHidden = !showsBeam
        beamCarrier.isHidden = !showsBeam
        if shouldAnimate {
            if motionSize != bounds.size
                || beamMask.animation(forKey: Self.motionKey) == nil
                || beamCarrier.animation(forKey: Self.motionKey) == nil
            {
                beamMask.removeAnimation(forKey: Self.motionKey)
                beamCarrier.removeAnimation(forKey: Self.motionKey)
                let beginTime = CACurrentMediaTime()
                beamMask.add(beamAnimation(beginTime: beginTime), forKey: Self.motionKey)
                beamCarrier.add(beamAnimation(beginTime: beginTime), forKey: Self.motionKey)
                motionSize = bounds.size
            }
        } else {
            beamMask.removeAnimation(forKey: Self.motionKey)
            beamCarrier.removeAnimation(forKey: Self.motionKey)
            placeBeamAtRest()
            motionSize = nil
            baseGroup.removeAnimation(forKey: Self.phaseKey)
            progressMask.removeAnimation(forKey: Self.progressKey)
            if !pulses {
                pulseBlock.removeAnimation(forKey: Self.pulseKey)
                pulseRing.removeAnimation(forKey: Self.pulseKey)
                pulseBlock.opacity = 0
                pulseRing.opacity = 0
            }
        }
        CATransaction.commit()
    }

    /// 锋线从左缘外进入，拖尾完全移出右缘后停一小段再开始下一趟。
    private func beamAnimation(beginTime: CFTimeInterval) -> CAAnimationGroup {
        let travel = CABasicAnimation(keyPath: "position.x")
        travel.fromValue = -Self.beamLead
        travel.toValue = bounds.width + tailWidth
        travel.duration = Self.sweepDuration
        travel.timingFunction = CAMediaTimingFunction(controlPoints: 0.3, 0.05, 0.35, 1)
        // 停顿期间保持在右缘外，不跳回静止位置。
        travel.fillMode = .forwards
        let cycle = CAAnimationGroup()
        cycle.animations = [travel]
        cycle.duration = Self.sweepDuration + Self.sweepRest
        cycle.beginTime = beginTime
        cycle.repeatCount = .infinity
        cycle.isRemovedOnCompletion = false
        cycle.preferredFrameRateRange = CAFrameRateRange(minimum: 8, maximum: 30, preferred: 30)
        return cycle
    }

    private func updateStaticMarkers() {
        let path = CGMutablePath()
        if !animates, blocks.count >= 3 {
            var generator = SweepScanGenerator(seed: 0x4D2C6DFB)
            var selected = Set<Int>()
            while selected.count < 3 {
                selected.insert(Int(generator.next() % UInt32(blocks.count)))
            }
            for index in selected.sorted() {
                let center = CGPoint(x: blocks[index].midX, y: blocks[index].midY)
                path.addEllipse(in: CGRect(
                    x: center.x - Self.markerRadius,
                    y: center.y - Self.markerRadius,
                    width: Self.markerRadius * 2,
                    height: Self.markerRadius * 2
                ))
            }
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        staticMarkers.path = path
        staticMarkers.isHidden = animates || blocks.isEmpty
        CATransaction.commit()
    }

    /// 真实数据更新时点亮一块：动态时落在锋线刚扫过的位置并带一圈扩散，减少动态效果时只淡入淡出。
    private func playPulse(seed: Int) {
        guard pulses, !blocks.isEmpty else { return }
        let fullMotion = animates
        let now = CACurrentMediaTime()
        guard now - lastPulseTime >= (fullMotion ? 0.3 : 0.8) else { return }
        lastPulseTime = now

        var generator = SweepScanGenerator(seed: UInt32(truncatingIfNeeded: seed) ^ 0xA511E9B3)
        let edgeX = (beamCarrier.presentation() ?? beamCarrier).position.x
        let front = blocks.indices.filter { index in
            let block = blocks[index]
            return block.minX < edgeX && block.maxX > edgeX - tailWidth * 0.5
        }
        let candidates = fullMotion && !front.isEmpty ? front : Array(blocks.indices)
        let block = blocks[candidates[Int(generator.next() % UInt32(candidates.count))]]

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        pulseBlock.removeAnimation(forKey: Self.pulseKey)
        pulseRing.removeAnimation(forKey: Self.pulseKey)
        pulseBlock.path = CGPath(
            roundedRect: block,
            cornerWidth: Self.blockCorner,
            cornerHeight: Self.blockCorner,
            transform: nil
        )
        pulseBlock.opacity = 0
        pulseRing.opacity = 0
        pulseRing.transform = CATransform3DIdentity

        let flash = CAKeyframeAnimation(keyPath: "opacity")
        flash.values = [0, 1, 0]
        let peak: NSNumber = fullMotion ? 0.18 : 0.35
        flash.keyTimes = [0, peak, 1]
        flash.duration = fullMotion ? 0.7 : 0.9
        flash.timingFunction = CAMediaTimingFunction(name: .easeOut)
        flash.isRemovedOnCompletion = true
        pulseBlock.add(flash, forKey: Self.pulseKey)

        if fullMotion {
            pulseRing.position = CGPoint(x: block.midX, y: block.midY)
            let ringScale = CABasicAnimation(keyPath: "transform.scale")
            ringScale.fromValue = 0.8
            ringScale.toValue = 2.6
            let ringOpacity = CABasicAnimation(keyPath: "opacity")
            ringOpacity.fromValue = 0.9
            ringOpacity.toValue = 0
            let ringPulse = CAAnimationGroup()
            ringPulse.animations = [ringScale, ringOpacity]
            ringPulse.duration = 0.7
            ringPulse.timingFunction = CAMediaTimingFunction(name: .easeOut)
            ringPulse.isRemovedOnCompletion = true
            pulseRing.add(ringPulse, forKey: Self.pulseKey)
        }
        CATransaction.commit()
    }

    private func normalizedFraction(_ fraction: Double?) -> Double? {
        guard let fraction, fraction.isFinite else { return nil }
        return min(1, max(0, fraction))
    }
}

private struct SweepScanGenerator {
    private var state: UInt32

    init(seed: UInt32) {
        state = seed == 0 ? 0x6D2B79F5 : seed
    }

    mutating func next() -> UInt32 {
        state = state &* 1_664_525 &+ 1_013_904_223
        return state
    }

    mutating func next(in range: ClosedRange<Int>) -> Int {
        let length = UInt32(range.upperBound - range.lowerBound + 1)
        return range.lowerBound + Int(next() % length)
    }
}
