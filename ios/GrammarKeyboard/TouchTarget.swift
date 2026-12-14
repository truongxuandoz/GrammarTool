import Foundation
import CoreGraphics

/// Boundary-only contextual touch target disambiguation (adapted from ptrinh/VietTelex TouchTarget.swift).
/// Guarantees:
/// - Touching inside the core (`coreX = 0.25`, `coreY = 0.25`) of ANY key NEVER changes that key.
/// - Only operates between adjacent ASCII letter keys (`a–z`) within `reach = 0.45 * keyWidth`.
/// - Special keys (`⌫`, `Shift`, `Space`, `123`, `🙂`, `Return`) NEVER participate and are never bled into.
struct TouchTargetParams {
    var sigmaX: Float
    var sigmaY: Float
    var coreX: Float
    var coreY: Float
    var reach: Float
    var margin: Float
    var floor: Float
}

enum TouchTarget {
    /// Exact VietTelex calibrated parameters.
    static let defaultParams = TouchTargetParams(
        sigmaX: 0.30,
        sigmaY: 0.30,
        coreX: 0.25,
        coreY: 0.25,
        reach: 0.45,
        margin: 1.0,
        floor: 0.20
    )

    /// Returns `true` if `p` lies inside the protected core of `r` -> never switch away from this key.
    static func inCore(_ p: CGPoint, _ r: CGRect, _ q: TouchTargetParams = defaultParams) -> Bool {
        let inX = Float(min(p.x - r.minX, r.maxX - p.x))
        let inY = Float(min(p.y - r.minY, r.maxY - p.y))
        return inX > q.coreX * Float(r.width) && inY > q.coreY * Float(r.height)
    }

    /// Selects between `nearest` and adjacent letter keys at the boundary using Gaussian distance + Telex context prior.
    /// `keys[i]` is `nil` for non-letter keys (`⌫`, `Shift`, `Space`, `123`, `🙂`, `Return`, punctuation) so they
    /// NEVER participate in boundary disambiguation.
    static func choose(
        _ p: CGPoint,
        rects: [CGRect],
        keys: [Character?],
        nearest: Int,
        prior: (Character) -> Float?,
        params q: TouchTargetParams = defaultParams
    ) -> Int {
        guard nearest >= 0, nearest < rects.count, nearest < keys.count,
              let nearestChar = keys[nearest], isLetter(nearestChar) else {
            return nearest
        }

        let r = rects[nearest]
        let w = Float(r.width), h = Float(r.height)
        guard w > 0, h > 0, !inCore(p, r, q),
              let p0 = prior(nearestChar) else {
            return nearest
        }

        var best = nearest
        var bestScore = score(p, r, w, h, p0, q) + q.margin
        let lim = CGFloat(q.reach * w)

        for i in rects.indices where i != nearest && i < keys.count {
            guard let ch = keys[i], isLetter(ch) else { continue }
            let f = rects[i]
            let dx = max(f.minX - p.x, 0, p.x - f.maxX)
            let dy = max(f.minY - p.y, 0, p.y - f.maxY)
            if dx > lim || dy > lim || dx * dx + dy * dy > lim * lim { continue }
            guard let pi = prior(ch) else { continue }
            let s = score(p, f, w, h, pi, q)
            if s > bestScore {
                best = i
                bestScore = s
            }
        }
        return best
    }

    @inline(__always)
    static func isLetter(_ c: Character) -> Bool {
        guard let a = c.asciiValue else { return false }
        return (a >= 0x61 && a <= 0x7A) || (a >= 0x41 && a <= 0x5A)
    }

    private static func score(
        _ p: CGPoint,
        _ f: CGRect,
        _ w: Float,
        _ h: Float,
        _ prior: Float,
        _ q: TouchTargetParams
    ) -> Float {
        let ux = Float(p.x - f.midX) / (q.sigmaX * w)
        let uy = Float(p.y - f.midY) / (q.sigmaY * h)
        let pr = (1 - q.floor) * prior + q.floor / 26.0
        return -0.5 * (ux * ux + uy * uy) + logf(pr)
    }

    /// Lightweight Telex + statistical frequency prior for boundary disambiguation.
    /// Returns `nil` when there is no active composing word (keeps nearest key untouched).
    static func telexBoundaryPrior(composingWord: String, isVietnamese: Bool, bypassTelex: Bool) -> ((Character) -> Float?)? {
        guard !composingWord.isEmpty else { return nil }
        if isVietnamese && !bypassTelex {
            return { ch in
                let k = String(ch).lowercased()
                let res = VietnameseTelex.process(word: composingWord, key: k)
                let candidate: String
                if let r = res {
                    let keep = max(0, composingWord.count - r.deleteCount)
                    candidate = String(composingWord.prefix(keep)) + r.replacement
                } else {
                    candidate = composingWord + k
                }
                let freqBonus = WordLanguageModel.shared.boundaryContinuationBonus(candidate: candidate, isVietnamese: true)
                guard VietnameseTelex.isValidVietnameseSyllablePrefix(candidate) else {
                    // Still allow valid English continuation bonus if user is mid-English word in VI mode
                    return freqBonus > 0 ? min(0.24, 0.08 + freqBonus) : 0.005
                }
                // Valid Telex mark/tone transform (e.g. `nhiêu`+`f` -> `nhiều`, `đươc`+`j` -> `được`)
                // or valid syllable continuation (`ch`+`o`, `trươn`+`g`)
                let base: Float = (res != nil) ? 0.38 : 0.28
                return min(0.75, base + freqBonus)
            }
        }
        // English or bypassed-Telex word: gentle statistical completion prior at key boundaries only
        return { ch in
            let candidate = composingWord + String(ch).lowercased()
            let bonus = WordLanguageModel.shared.boundaryContinuationBonus(candidate: candidate, isVietnamese: false)
            return bonus > 0 ? min(0.55, 0.22 + bonus) : 0.14
        }
    }
}
