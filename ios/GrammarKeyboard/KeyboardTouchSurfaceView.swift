import UIKit

/// Native iPhone-grade Multi-Touch keyboard surface:
/// - True two-thumb key rollover (thumb 2 down immediately commits thumb 1 in exact order)
/// - Zero dead-zone nearest-key hit testing across key gaps
/// - Timer-based long-press (0.42s) for variant popups, Spacebar Trackpad, and Backspace repeat
///   (no UILongPressGestureRecognizer interfering with fast taps)
final class KeyboardTouchSurfaceView: UIView {
    enum KeyKind {
        case character(base: String, isLetter: Bool)
        case space
        case backspace
        case shift
        case modeSwitch
        case symbolsSwitch
        case emoji
        case returnKey
    }

    struct KeyTarget {
        let view: UIView
        let kind: KeyKind
        let normalBg: UIColor
        let pressedBg: UIColor
        let hasVariants: Bool
    }

    private final class ActiveTouch {
        var target: KeyTarget
        let startPoint: CGPoint
        let startTime: TimeInterval
        var committed = false
        var isPopupActive = false
        var isTrackpadActive = false
        var isBackspaceRepeating = false
        var longPressWork: DispatchWorkItem?
        var backspaceTimer: Timer?

        init(target: KeyTarget, startPoint: CGPoint) {
            self.target = target
            self.startPoint = startPoint
            self.startTime = ProcessInfo.processInfo.systemUptime
        }

        func cancelTimers() {
            longPressWork?.cancel()
            longPressWork = nil
            backspaceTimer?.invalidate()
            backspaceTimer = nil
        }
    }

    var isKeySurfaceActive: Bool = true
    weak var passthroughGlobeButton: UIButton?
    private var keyTargets: [KeyTarget] = []
    private var activeTouches: [ObjectIdentifier: ActiveTouch] = [:]

    var onCommitKey: ((KeyTarget) -> Void)?
    var letterPriorProvider: (() -> ((Character) -> Float?)?)?
    var onPopupBegin: ((KeyTarget, CGRect) -> Bool)?
    var onPopupMove: ((CGPoint) -> Void)?
    var onPopupEnd: (() -> Void)?
    var onPopupCancel: (() -> Void)?
    var onTrackpadBegin: ((CGPoint) -> Void)?
    var onTrackpadMove: ((CGPoint) -> Void)?
    var onTrackpadEnd: (() -> Void)?
    var onBackspaceRepeatTick: (() -> Void)?
    var onBackspaceRepeatEnd: (() -> Void)?

    override init(frame: CGRect) {
        super.init(frame: frame)
        isMultipleTouchEnabled = true
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func setKeyTargets(_ targets: [KeyTarget]) {
        cancelAllTouches()
        keyTargets = targets
    }

    func cancelAllTouches() {
        for (_, state) in activeTouches {
            state.cancelTimers()
            state.target.view.backgroundColor = state.target.normalBg
            if state.isPopupActive { onPopupCancel?() }
            if state.isTrackpadActive { onTrackpadEnd?() }
        }
        activeTouches.removeAll()
    }

    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        guard isKeySurfaceActive else {
            return super.hitTest(point, with: event)
        }
        if let globe = passthroughGlobeButton, !globe.isHidden {
            let globeRect = globe.convert(globe.bounds, to: self)
            if globeRect.contains(point) {
                return globe
            }
        }
        if bounds.contains(point) {
            return self
        }
        return super.hitTest(point, with: event)
    }

    private func targetKey(at point: CGPoint, allowBoundaryPrior: Bool = false) -> KeyTarget? {
        guard !keyTargets.isEmpty else { return nil }
        let rects = keyTargets.map { $0.view.convert($0.view.bounds, to: self) }

        // 1. Direct hit
        var nearestIdx: Int?
        for i in rects.indices where rects[i].contains(point) {
            nearestIdx = i
            break
        }
        // 2. Nearest key across inter-key gaps (zero dead zone)
        if nearestIdx == nil {
            var bestDistSq: CGFloat = 24 * 24
            for i in rects.indices {
                let rect = rects[i]
                let dx = max(rect.minX - point.x, 0, point.x - rect.maxX)
                let dy = max(rect.minY - point.y, 0, point.y - rect.maxY)
                let dSq = dx * dx + dy * dy
                if dSq < bestDistSq {
                    bestDistSq = dSq
                    nearestIdx = i
                }
            }
        }
        guard let idx = nearestIdx else { return nil }

        // 3. Boundary-only contextual disambiguation (VietTelex TouchTarget):
        //    - Center/core of any key ALWAYS wins.
        //    - Non-letter keys (⌫, Shift, Space, 123, Emoji, Return) map to `nil` and NEVER participate.
        if allowBoundaryPrior,
           case .character(_, true) = keyTargets[idx].kind,
           let prior = letterPriorProvider?() {
            let keys: [Character?] = keyTargets.map { target in
                if case .character(let base, true) = target.kind {
                    return base.first
                }
                return nil
            }
            let chosen = TouchTarget.choose(point, rects: rects, keys: keys, nearest: idx, prior: prior)
            return keyTargets[chosen]
        }

        return keyTargets[idx]
    }

    private func isTouchDownImmediate(_ kind: KeyKind) -> Bool {
        switch kind {
        case .character(_, let isLetter):
            return isLetter
        case .backspace:
            return true
        default:
            return false
        }
    }

    private func isDeferredArmed(_ kind: KeyKind) -> Bool {
        switch kind {
        case .space, .returnKey, .character(_, false):
            return true
        default:
            return false
        }
    }

    // MARK: - Multi-Touch Handling (VietTelex KeyCommitQueue architecture: 0ms touchDown letters + armed Space/Return flush)

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard isKeySurfaceActive else { return }

        for touch in touches {
            let loc = touch.location(in: self)

            // Flush any armed Space / punctuation / Return FIRST so the boundary prior sees the post-flush state!
            let earlier = activeTouches.values
                .filter { !$0.committed && !$0.isPopupActive && !$0.isTrackpadActive && !$0.isBackspaceRepeating && isDeferredArmed($0.target.kind) }
                .sorted { $0.startTime < $1.startTime }
            for existing in earlier {
                existing.cancelTimers()
                existing.committed = true
                existing.target.view.backgroundColor = existing.target.normalBg
                onCommitKey?(existing.target)
            }

            guard let target = targetKey(at: loc, allowBoundaryPrior: true) else { continue }

            let state = ActiveTouch(target: target, startPoint: loc)
            activeTouches[ObjectIdentifier(touch)] = state
            target.view.backgroundColor = target.pressedBg

            // VietTelex 0ms typing: letters and Backspace commit IMMEDIATELY on touchDown!
            if isTouchDownImmediate(target.kind) {
                state.committed = true
                onCommitKey?(target)
            }

            scheduleLongPressIfNeeded(for: state)
        }
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard isKeySurfaceActive else { return }

        for touch in touches {
            let id = ObjectIdentifier(touch)
            guard let state = activeTouches[id] else { continue }
            let loc = touch.location(in: self)

            if state.isPopupActive {
                onPopupMove?(loc)
                continue
            }
            if state.isTrackpadActive {
                onTrackpadMove?(loc)
                continue
            }
            if state.committed || state.isBackspaceRepeating {
                continue
            }

            // Only switch target if finger deliberately slides >16pt onto a different key;
            // minor thumb jitter stays locked to the original key (never drops!).
            let dist = hypot(loc.x - state.startPoint.x, loc.y - state.startPoint.y)
            if dist > 16, let newTarget = targetKey(at: loc), newTarget.view !== state.target.view {
                state.cancelTimers()
                state.target.view.backgroundColor = state.target.normalBg
                state.target = newTarget
                newTarget.view.backgroundColor = newTarget.pressedBg
                scheduleLongPressIfNeeded(for: state)
            }
        }
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard isKeySurfaceActive else { return }

        for touch in touches {
            let id = ObjectIdentifier(touch)
            guard let state = activeTouches.removeValue(forKey: id) else { continue }
            state.cancelTimers()
            state.target.view.backgroundColor = state.target.normalBg

            if state.isPopupActive {
                onPopupEnd?()
            } else if state.isTrackpadActive {
                onTrackpadEnd?()
            } else if state.isBackspaceRepeating {
                onBackspaceRepeatEnd?()
            } else if !state.committed {
                state.committed = true
                onCommitKey?(state.target)
            }
        }
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
        for touch in touches {
            let id = ObjectIdentifier(touch)
            guard let state = activeTouches.removeValue(forKey: id) else { continue }
            state.cancelTimers()
            state.target.view.backgroundColor = state.target.normalBg
            if state.isPopupActive {
                onPopupCancel?()
            } else if state.isTrackpadActive {
                onTrackpadEnd?()
            } else if state.isBackspaceRepeating {
                onBackspaceRepeatEnd?()
            } else if !state.committed {
                // VietTelex KeyCommitQueue insight: touches near the Home Indicator bottom edge
                // are often cancelled by iOS system gestures; commit short tap so Space/123/Return isn't swallowed.
                let elapsed = ProcessInfo.processInfo.systemUptime - state.startTime
                if elapsed < 0.30 {
                    state.committed = true
                    onCommitKey?(state.target)
                }
            }
        }
    }

    private func scheduleLongPressIfNeeded(for state: ActiveTouch) {
        switch state.target.kind {
        case .character where state.target.hasVariants:
            let work = DispatchWorkItem { [weak self, weak state] in
                guard let self, let state else { return }
                let anchor = state.target.view.convert(state.target.view.bounds, to: self)
                if self.onPopupBegin?(state.target, anchor) == true {
                    state.isPopupActive = true
                    state.target.view.backgroundColor = state.target.normalBg
                }
            }
            state.longPressWork = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.42, execute: work)

        case .space:
            let work = DispatchWorkItem { [weak self, weak state] in
                guard let self, let state, !state.committed else { return }
                state.isTrackpadActive = true
                self.onTrackpadBegin?(state.startPoint)
            }
            state.longPressWork = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35, execute: work)

        case .backspace:
            let work = DispatchWorkItem { [weak self, weak state] in
                guard let self, let state else { return }
                state.isBackspaceRepeating = true
                self.onBackspaceRepeatTick?()
                state.backspaceTimer = Timer.scheduledTimer(withTimeInterval: 0.075, repeats: true) { [weak self] _ in
                    self?.onBackspaceRepeatTick?()
                }
            }
            state.longPressWork = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.38, execute: work)

        default:
            break
        }
    }
}
