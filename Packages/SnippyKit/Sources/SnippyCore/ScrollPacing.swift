// SPDX-License-Identifier: GPL-3.0-or-later
import Foundation

/// Decides how automatic scrolling capture scrolls, and when it's done (ARCHITECTURE.md §3.2).
///
/// Content scrolls continuously in small amounts while frames are captured and stitched. Scrolling
/// only runs a limited distance ahead of the last frame that showed progress, so consecutive frames
/// always overlap. At the end of the content that same limit stops it: nothing moves any more, a few
/// more small nudges change nothing, and the capture finishes. It never scrolls back up to check.
///
/// Pure: time is passed in (seconds, any fixed origin), and distances are in points.
public struct AutoScrollPacer: Sendable {

    public enum Decision: Equatable, Sendable {
        case keepGoing
        /// Nothing moved for a while; a little more scrolling will be asked for.
        case nudge
        /// Nothing scrolls under the pointer: move it to the next spot.
        case tryNextSpot
        /// The content was already at its end, and looking for inverted scrolling moved it up by
        /// this much. Put it back, then finish.
        case putBack(points: Int)
        /// The end of the content, or nothing here scrolls.
        case finish
    }

    private enum Phase { case searching, probingOtherWay, scrolling }

    /// How far scrolling may run ahead of the frames.
    let lead: Double
    /// Points per second.
    let topSpeed: Double
    /// How long nothing may move before something is done about it.
    static let patience: TimeInterval = 0.4
    /// How often that may happen in a row before it's the end.
    static let quietChecks = 3
    /// Just enough to notice movement: this is the only scrolling that may go up.
    static let probePoints = 24.0

    private var phase = Phase.searching
    private var spotsLeft: Int
    /// -1 when something on this Mac inverts scroll events.
    private var direction = 1
    private var reversedInARow = 0

    /// Points asked for: in total, when the current frame was captured, and when the last frame that
    /// showed progress was.
    private var posted = 0
    private var frameMark = 0
    private var referenceMark = 0
    /// Points asked for that no frame has confirmed.
    private var outstanding = 0.0

    private var speed = 0.0
    private var carry = 0.0
    private var lastTick: TimeInterval?
    private var waitingSince: TimeInterval
    private var framesWaited = 0
    private var checks = 0

    /// - Parameter spots: how many places the pointer can be moved to.
    public init(viewportHeight: Double, spots: Int, now: TimeInterval) {
        lead = max(viewportHeight * 0.35, Self.probePoints)
        topSpeed = min(max(viewportHeight * 1.5, 150), 1_200)
        spotsLeft = max(spots, 1)
        waitingSince = now
    }

    /// How far to scroll now, called many times a second. Positive scrolls down.
    public mutating func nextScroll(now: TimeInterval) -> Int {
        let elapsed = min(max(now - (lastTick ?? now), 0), 0.05)
        lastTick = now
        let allowance = switch phase {
        case .searching: max(lead * 0.6, Self.probePoints)
        case .probingOtherWay: Self.probePoints
        case .scrolling: lead
        }
        let room = allowance - outstanding
        guard room >= 1 else {
            speed = 0
            carry = 0
            return 0
        }
        // Speed up gently, and slow down when the frames fall behind instead of stopping dead.
        let target = topSpeed * min(max(room / (allowance * 0.5), 0.15), 1)
        speed = min(target, speed + topSpeed * elapsed / 0.25)
        carry += speed * elapsed
        let points = min(Int(carry), Int(room))
        carry -= Double(points)
        posted += points
        outstanding += Double(points)
        return points * direction
    }

    /// Call right before capturing a frame.
    public mutating func beginFrame() { frameMark = posted }

    /// Roughly how far the content should have moved since the last frame that showed progress.
    public var expectedPoints: Int { max(frameMark - referenceMark, 0) }

    /// Takes in what the frame announced with `beginFrame` showed.
    public mutating func record(_ step: ScrollStitcher.Step, now: TimeInterval) -> Decision {
        framesWaited += 1
        switch step {
        case .appended, .reachedLimit:
            phase = .scrolling
            // The content keeps up; only what was asked for since that frame is still open.
            outstanding = Double(posted - frameMark)
            referenceMark = frameMark
            checks = 0
            wait(from: now)
            return .keepGoing
        case .reversed where phase == .probingOtherWay:
            return .putBack(points: Int(outstanding))
        case .reversed where phase == .searching:
            // Asked to go down, it went up. Twice in a row, to be sure.
            reversedInARow += 1
            guard reversedInARow >= 2 else { return .keepGoing }
            phase = .scrolling
            direction = -direction
            restartScrolling()
            wait(from: now)
            return .keepGoing
        default:
            reversedInARow = 0
        }

        guard now - waitingSince >= Self.patience, framesWaited >= 3 else { return .keepGoing }
        wait(from: now)
        switch phase {
        case .scrolling:
            return anotherNudge()
        case .searching:
            restartScrolling()
            spotsLeft -= 1
            if spotsLeft == 0 {
                // Tools that invert scrolling also invert Snippy's, which does nothing at the top.
                phase = .probingOtherWay
                direction = -direction
            }
            return .tryNextSpot
        case .probingOtherWay:
            return .finish
        }
    }

    /// The app may be slow, or still loading more. Small enough that if it only catches up now, the
    /// frames still overlap.
    private mutating func anotherNudge() -> Decision {
        checks += 1
        if checks >= Self.quietChecks { return .finish }
        outstanding = min(outstanding, lead * 0.6)
        return .nudge
    }

    private mutating func restartScrolling() {
        outstanding = 0
        speed = 0
        carry = 0
        referenceMark = posted
    }

    private mutating func wait(from now: TimeInterval) {
        waitingSince = now
        framesWaited = 0
    }
}

/// Notices when someone scrolling by hand has reached the end: they keep scrolling down (or the
/// content bounces back), but it stays where it is.
public struct ManualScrollEndDetector: Sendable {

    /// How long the content has to rest, which leaves pages some time to load more.
    static let patience: TimeInterval = 1.2
    /// Less than this is the tail of a swipe that ended by itself.
    static let minimumPush = 20.0

    private var hasScrolled = false
    /// Rows above the last frame added.
    private var position = 0
    private var restingSince: TimeInterval = 0
    /// Points scrolled down since the content last moved.
    private var push = 0.0
    private var lastPush: TimeInterval = -.infinity
    private var scrolledUp = false

    public init() {}

    /// The user scrolled over the region. Positive `points` scroll down.
    public mutating func userScrolled(points: Double, now: TimeInterval) {
        push = max(push + points, 0)
        if points > 0 { lastPush = now }
        if points < 0 { scrolledUp = true }
    }

    /// Takes in a frame. Returns whether the end has been reached.
    public mutating func record(_ step: ScrollStitcher.Step, now: TimeInterval) -> Bool {
        var newPosition = 0
        switch step {
        case .appended, .reachedLimit:
            hasScrolled = true
            position = 0
            push = 0
            scrolledUp = false
            restingSince = now
            return false
        case .lost:
            // Rows are missing: not a good place to stop.
            push = 0
            restingSince = now
            return false
        case .reversed(let rows): newPosition = -rows
        case .unchanged, .disturbed: break
        }
        if abs(newPosition - position) > 2 {
            // It moved up without being asked to, right after scrolling down: it bounced off the end.
            let bounced = newPosition < position && !scrolledUp && now - lastPush < 0.6
            push = bounced ? max(push, Self.minimumPush) : (newPosition > position ? 0 : push)
            position = newPosition
            restingSince = now
        }
        return hasScrolled && push >= Self.minimumPush && now - restingSince >= Self.patience
    }
}
