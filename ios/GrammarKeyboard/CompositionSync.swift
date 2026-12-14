import Foundation

/// Pure synchronization & fail-safe delete logic (adapted from ptrinh/VietTelex CompositionSync.swift).
/// Distinguishes delayed host echoes during fast typing from real external cursor moves
/// (tapping another word, sending a message, selecting text) without relying on a blind timer.
enum CompositionSync {
    enum Verdict: Equatable {
        case keep
        case reset
        case unknown
    }

    static let verifyThreshold = 2

    /// After an external text/selection callback: keep or reset the current composition?
    static func verdict(context: String?, composed: String, selectedText: String? = nil) -> Verdict {
        guard !composed.isEmpty else { return .reset }
        if let sel = selectedText, !sel.isEmpty { return .reset }
        guard let ctx = context else { return .unknown }
        return ctx.hasSuffix(composed) ? .keep : .reset
    }

    /// Fail-safe before sending `deleteBackward × bs` to edit `expected`:
    /// - `bs <= 0` or `< verifyThreshold`: allowed without reading proxy (hot path).
    /// - `bs > expected.count`: NEVER delete past the word we own.
    /// - `context() == nil`: host does not expose context -> allow.
    /// - `context()` non-nil: MUST end with `expected` (Unicode NFC/NFD-safe via `hasSuffix`).
    static func canDelete(
        _ bs: Int,
        expected: String,
        context: () -> String?,
        threshold: Int = verifyThreshold
    ) -> Bool {
        guard bs > 0 else { return true }
        if bs > expected.count { return false }
        guard bs >= threshold else { return true }
        guard let ctx = context() else { return true }
        return ctx.hasSuffix(expected)
    }

    /// Extracts the trailing NFC word immediately before the cursor; returns `nil` if empty or NFD-decomposed
    /// (editing NFD via deleteBackward would slice combining marks).
    static func trailingNfcWord(_ context: String) -> String? {
        var start = context.endIndex
        while start > context.startIndex {
            let prev = context.index(before: start)
            guard context[prev].isLetter else { break }
            start = prev
        }
        guard start < context.endIndex else { return nil }
        let word = String(context[start...])
        guard word.unicodeScalars.elementsEqual(word.precomposedStringWithCanonicalMapping.unicodeScalars) else {
            return nil
        }
        return word
    }
}

/// Keyboard-side mirror of text before the cursor (adapted from ptrinh/VietTelex HostMirror).
/// Tracks expected `belief` across rapid `insertText`/`deleteBackward` calls and keeps recent snapshots
/// so delayed host echoes (Notes, Messenger, Safari) are recognized as lag (`lagging = true`),
/// while tapping a different word or clearing the field is immediately detected as a real external change.
struct HostMirror {
    static let capacity = 32
    static let window: Double = 1.0
    static let tail = 48
    static let cap = 512

    private(set) var belief: String?
    private var unknownHost = false
    private var snaps: [(text: String, emptied: Bool)] = []
    private var lastEdit = -Double.infinity
    private(set) var lagging = false

    func recentEdit(now: Double) -> Bool {
        now - lastEdit <= Self.window
    }

    /// Returns `belief` when host is lagging behind our recent edits; otherwise `nil` (caller reads proxy).
    func overrideContext(now: Double) -> String? {
        guard lagging, recentEdit(now: now) else { return nil }
        return belief
    }

    mutating func invalidate() {
        belief = nil
        unknownHost = false
        snaps.removeAll()
        lagging = false
    }

    /// Seeds `belief` once right before our first edit if unknown.
    mutating func willEdit(read: () -> String?) {
        guard belief == nil, !unknownHost else { return }
        if let ctx = read() {
            adopt(ctx)
        } else {
            unknownHost = true
        }
    }

    mutating func inserted(_ text: String, now: Double) {
        lastEdit = now
        guard var b = belief else { return }
        b += text
        if b.count > Self.cap {
            b = String(b.suffix(Self.cap))
        }
        belief = b
        snap(b)
    }

    mutating func deletedBackward(now: Double) {
        lastEdit = now
        guard var b = belief else { return }
        guard !b.isEmpty else {
            belief = nil
            snaps.removeAll()
            lagging = false
            return
        }
        b.removeLast()
        belief = b
        snap(b, emptied: b.isEmpty)
    }

    /// Processes a host `textDidChange`/`selectionDidChange` callback and returns the effective context
    /// (compensating for delayed echoes, while immediately adopting genuine cursor moves).
    mutating func hostReported(_ ctx: String?, now: Double) -> (effective: String?, isDelayedEcho: Bool) {
        unknownHost = false
        guard let ctx else {
            belief = nil
            snaps.removeAll()
            lagging = false
            return (nil, false)
        }
        guard let b = belief else {
            adopt(ctx)
            return (ctx, false)
        }
        if recentEdit(now: now) {
            if let i = snaps.firstIndex(where: { Self.matches(ctx, $0.text) || ($0.emptied && ctx.isEmpty) }) {
                if i == snaps.count - 1 {
                    adopt(ctx)
                    return (ctx, true)
                }
                snaps.removeFirst(i)
                lagging = true
                return (b, true)
            }
            // Host reported something that matches NONE of our recent snapshots -> real cursor jump or host clear!
            adopt(ctx)
            return (ctx, false)
        }
        adopt(ctx)
        return (ctx, false)
    }

    private mutating func adopt(_ ctx: String) {
        let c = ctx.count > Self.cap ? String(ctx.suffix(Self.cap)) : ctx
        belief = c
        snaps = [(c, false)]
        lagging = false
    }

    private mutating func snap(_ b: String, emptied: Bool = false) {
        if snaps.last?.text == b { return }
        snaps.append((b, emptied))
        if snaps.count > Self.capacity {
            snaps.removeFirst()
        }
    }

    static func matches(_ ctx: String, _ snap: String) -> Bool {
        if snap.isEmpty { return false }
        if ctx == snap { return true }
        let n = min(tail, snap.count)
        if ctx.count >= n {
            return n >= 8 && ctx.hasSuffix(String(snap.suffix(n)))
        }
        return ctx.count >= 8 && snap.hasSuffix(ctx)
    }
}
