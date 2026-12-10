import CoreGraphics

/// A screen edge a note can dock to. Declaration order breaks ties when a
/// note touches two edges equally (top keeps its long-standing priority).
public enum DockEdge: String, CaseIterable, Codable, Sendable {
    case top, left, right, bottom

    /// Top and bottom strips run left–right; side strips run up–down.
    public var runsHorizontally: Bool { self == .top || self == .bottom }
}

/// Geometry of stacks, snapping, docking and placement, in screen
/// coordinates (points, bottom-left origin) — no windows involved.
public enum StackLayout {
    /// Notes whose origins coincide within this many points form one stack.
    public static let stackTolerance: CGFloat = 3
    /// Dropping a note with more than this share of its area over another
    /// note sticks it exactly on top (a pad of sheets).
    public static let pileOverlap: CGFloat = 0.55
    /// Distance at which a note snaps flush to a neighbour's edge.
    public static let edgeTolerance: CGFloat = 16
    /// Neighbouring notes must share at least this much edge to snap.
    public static let minSharedEdge: CGFloat = 30
    /// Touching within this distance of a screen edge docks.
    public static let dockTolerance: CGFloat = 8

    /// Side of the square at a sheet's bottom-right corner that resizes it
    /// (the grip): wide enough to hit without aiming.
    public static let resizeGripSide: CGFloat = 22

    /// A note's frame after its bottom-right corner is dragged by `dx`,
    /// `dy` (screen points, y up): the top-left corner stays put and the
    /// size never drops below `minimum`.
    public static func resized(_ frame: CGRect, dx: CGFloat, dy: CGFloat, minimum: CGSize) -> CGRect {
        resized([frame], dx: dx, dy: dy, minimum: minimum)[0]
    }

    /// The sheets of one stack resized together: all by the same amount
    /// (held back as far as the sheet nearest its minimum needs), so their
    /// origins stay together and the stack stays a stack.
    public static func resized(_ frames: [CGRect], dx: CGFloat, dy: CGFloat, minimum: CGSize) -> [CGRect] {
        guard !frames.isEmpty else { return [] }
        let grow = max(dx, frames.map { minimum.width - $0.width }.max()!)
        let drop = min(dy, frames.map { $0.height - minimum.height }.min()!)
        return frames.map { f in
            CGRect(x: f.minX, y: f.minY + drop, width: f.width + grow, height: f.height - drop)
        }
    }

    public static func sameStack(_ a: CGPoint, _ b: CGPoint) -> Bool {
        abs(a.x - b.x) < stackTolerance && abs(a.y - b.y) < stackTolerance
    }

    /// `frame` at `size`, its top-left corner where it was (a sheet taking
    /// back its own size as it leaves a stack).
    public static func resized(_ frame: CGRect, to size: CGSize) -> CGRect {
        CGRect(x: frame.minX, y: frame.maxY - size.height, width: size.width, height: size.height)
    }

    // MARK: - Snapping

    public enum Snap: Equatable {
        case none
        /// Stick exactly on top of `candidates[onto]`.
        case stack(onto: Int, origin: CGPoint)
        /// Align flush with a neighbour's edge.
        case edge(origin: CGPoint)
    }

    /// Where a note dropped at `moving` should settle, given the frames of
    /// the other visible notes. Piling wins over edge snapping; among edge
    /// snaps the smallest correction wins.
    public static func snap(moving f: CGRect, candidates: [CGRect]) -> Snap {
        let area = f.width * f.height
        guard area > 0 else { return .none }

        var bestPile: (index: Int, overlap: CGFloat)?
        for (i, other) in candidates.enumerated() {
            let inter = f.intersection(other)
            let overlap = inter.isNull ? 0 : (inter.width * inter.height) / area
            if overlap > pileOverlap, overlap > (bestPile?.overlap ?? 0) {
                bestPile = (i, overlap)
            }
        }
        if let bestPile {
            return .stack(onto: bestPile.index, origin: candidates[bestPile.index].origin)
        }

        var best: (origin: CGPoint, cost: CGFloat)?
        for other in candidates {
            guard let origin = edgeSnap(f, to: other) else { continue }
            let cost = abs(origin.x - f.minX) + abs(origin.y - f.minY)
            if cost < (best?.cost ?? .infinity) { best = (origin, cost) }
        }
        if let best, best.origin != f.origin { return .edge(origin: best.origin) }
        return .none
    }

    static func edgeSnap(_ f: CGRect, to o: CGRect) -> CGPoint? {
        let tol = edgeTolerance
        var origin = f.origin
        let vOverlap = min(f.maxY, o.maxY) - max(f.minY, o.minY)
        let hOverlap = min(f.maxX, o.maxX) - max(f.minX, o.minX)

        if vOverlap > minSharedEdge {
            var snapped = false
            if abs(f.minX - o.maxX) < tol { origin.x = o.maxX; snapped = true }
            else if abs(f.maxX - o.minX) < tol { origin.x = o.minX - f.width; snapped = true }
            if snapped {
                if abs(f.maxY - o.maxY) < tol { origin.y = o.maxY - f.height }   // align tops
                return origin
            }
        }
        if hOverlap > minSharedEdge {
            var snapped = false
            if abs(f.minY - o.maxY) < tol { origin.y = o.maxY; snapped = true }
            else if abs(f.maxY - o.minY) < tol { origin.y = o.minY - f.height; snapped = true }
            if snapped {
                if abs(f.minX - o.minX) < tol { origin.x = o.minX }   // align left edges
                return origin
            }
        }
        return nil
    }

    // MARK: - Docking
    //
    // A note pushed against an edge of the screen's visible area (menu bar
    // and Dock excluded) docks there: it stays flush with that edge and rolls
    // up into a strip along it.

    /// Edges of `screen` (a display's full frame) that another display sits
    /// right behind: a note pushed there crosses over instead of docking.
    /// The top edge is never blocked — every display has its own menu bar.
    public static func blockedEdges(of screen: CGRect, among screens: [CGRect]) -> Set<DockEdge> {
        var blocked = Set<DockEdge>()
        for other in screens where other != screen {
            let vOverlap = min(screen.maxY, other.maxY) - max(screen.minY, other.minY)
            let hOverlap = min(screen.maxX, other.maxX) - max(screen.minX, other.minX)
            if vOverlap > 0, abs(other.maxX - screen.minX) < 1 { blocked.insert(.left) }
            if vOverlap > 0, abs(other.minX - screen.maxX) < 1 { blocked.insert(.right) }
            if hOverlap > 0, abs(other.maxY - screen.minY) < 1 { blocked.insert(.bottom) }
        }
        return blocked
    }

    /// The edge a note dropped at `frame` docks to: one it touches (within
    /// `dockTolerance`) or was pushed past. In a corner the edge it went
    /// furthest into wins; on a tie the order of `DockEdge.allCases`.
    public static func dockEdge(for frame: CGRect, in visible: CGRect,
                                excluding blocked: Set<DockEdge> = []) -> DockEdge? {
        var best: (edge: DockEdge, gap: CGFloat)?
        for edge in DockEdge.allCases where !blocked.contains(edge) {
            let gap = self.gap(frame, to: edge, in: visible)
            if gap <= dockTolerance, gap < (best?.gap ?? .infinity) { best = (edge, gap) }
        }
        return best?.edge
    }

    /// Distance from the note to the edge; negative when pushed past it.
    static func gap(_ f: CGRect, to edge: DockEdge, in visible: CGRect) -> CGFloat {
        switch edge {
        case .top: return visible.maxY - f.maxY
        case .left: return f.minX - visible.minX
        case .right: return visible.maxX - f.maxX
        case .bottom: return f.minY - visible.minY
        }
    }

    /// The frame of a note docked to `edge`: flush with it, and slid along
    /// it just enough to stay within `visible`.
    public static func dockedFrame(_ frame: CGRect, edge: DockEdge, in visible: CGRect) -> CGRect {
        var f = frame
        switch edge {
        case .top: f.origin.y = visible.maxY - f.height
        case .bottom: f.origin.y = visible.minY
        case .left: f.origin.x = visible.minX
        case .right: f.origin.x = visible.maxX - f.width
        }
        if edge.runsHorizontally {
            f.origin.x = max(visible.minX, min(f.minX, visible.maxX - f.width))
        } else {
            f.origin.y = max(visible.minY, min(f.minY, visible.maxY - f.height))
        }
        return f
    }

    /// The strip a docked note rolls up into: `thickness` deep against the
    /// edge, along the note's side. `length` nil spans the whole side;
    /// otherwise the strip is centred on the side and kept within `visible`.
    public static func stripFrame(for docked: CGRect, edge: DockEdge, in visible: CGRect,
                                  thickness: CGFloat, length: CGFloat? = nil) -> CGRect {
        var r: CGRect
        switch edge {
        case .top: r = CGRect(x: docked.minX, y: visible.maxY - thickness, width: docked.width, height: thickness)
        case .bottom: r = CGRect(x: docked.minX, y: visible.minY, width: docked.width, height: thickness)
        case .left: r = CGRect(x: visible.minX, y: docked.minY, width: thickness, height: docked.height)
        case .right: r = CGRect(x: visible.maxX - thickness, y: docked.minY, width: thickness, height: docked.height)
        }
        guard let length, length > 0 else { return r }
        if edge.runsHorizontally, length < r.width {
            r.origin.x = max(visible.minX, min(docked.midX - length / 2, visible.maxX - length))
            r.size.width = length
        } else if !edge.runsHorizontally, length < r.height {
            r.origin.y = max(visible.minY, min(docked.midY - length / 2, visible.maxY - length))
            r.size.height = length
        }
        return r
    }

    // MARK: - Placement

    /// First cascade slot (stepping right/down from `base`) that does not
    /// coincide with an existing note — so a new note never silently joins
    /// someone else's stack.
    public static func cascadeOrigin(base: CGPoint, occupied: [CGPoint],
                                     step: CGFloat = 26, slots: Int = 8) -> CGPoint {
        for i in 0..<max(1, slots) {
            let candidate = CGPoint(x: base.x + CGFloat(i) * step, y: base.y - CGFloat(i) * step)
            if !occupied.contains(where: { abs($0.x - candidate.x) < step / 2 && abs($0.y - candidate.y) < step / 2 }) {
                return candidate
            }
        }
        // Every slot taken: offset by half a step so it still is not a stack.
        return CGPoint(x: base.x + step / 2, y: base.y - step / 2)
    }

    /// Where each sheet of a stack goes while the stack is spread out for a
    /// look, given its frames back → front: side by side along `edge` (a
    /// row along the top or bottom, a column along the left or right side,
    /// flush with that edge), or, for a stack docked nowhere, a row hanging
    /// from the stack's top. The sheets keep their sizes and their order,
    /// back sheet first (left, or top); all stay within `visible`, `margin`
    /// in from its ends. When they fit with `gap` between them the line is
    /// centred on the stack; when they do not, each later sheet overlaps the
    /// one before by the same amount, so every sheet keeps its title (its
    /// top-left part) in view.
    public static func spreadFrames(_ frames: [CGRect], edge: DockEdge?, in visible: CGRect,
                                    gap: CGFloat = 12, margin: CGFloat = 12) -> [CGRect] {
        guard let first = frames.first else { return [] }
        let horizontal = edge?.runsHorizontally ?? true
        let lengths = frames.map { horizontal ? $0.width : $0.height }
        let count = CGFloat(frames.count)
        let total = lengths.reduce(0, +) + gap * (count - 1)
        let low = (horizontal ? visible.minX : visible.minY) + margin
        let high = (horizontal ? visible.maxX : visible.maxY) - margin
        // Where the line starts: its left end, or the top of a column.
        let squeezed = total > high - low && frames.count > 1
        let step = squeezed ? gap - (total - (high - low)) / (count - 1) : gap
        let lead: CGFloat
        if squeezed {
            lead = horizontal ? low : high
        } else {
            let union = frames.dropFirst().reduce(first) { $0.union($1) }
            lead = horizontal ? max(low, min(union.midX - total / 2, high - total))
                              : min(high, max(union.midY + total / 2, low + total))
        }
        let top = frames.map(\.maxY).max()!
        var along: CGFloat = 0
        return zip(frames, lengths).map { f, length in
            defer { along += length + step }
            var r = f
            if horizontal {
                r.origin.x = lead + along
                switch edge {
                case .top?: r.origin.y = visible.maxY - f.height
                case .bottom?: r.origin.y = visible.minY
                default: r.origin.y = max(visible.minY, min(top - f.height, visible.maxY - f.height))
                }
            } else {
                r.origin.y = lead - along - f.height
                r.origin.x = edge == .left ? visible.minX : visible.maxX - f.width
            }
            return r
        }
    }

    /// Notes as read from a file written while a stack was fanned out (the
    /// fan-out of earlier versions stored a `fanOut` mark on each sheet):
    /// the sheets of each fan-out that are still two or more go back to the
    /// place the stack had, in their old order, all docked to the edge of
    /// the backmost docked one among them (or none docked). A sheet piled
    /// onto another note since stays where it is, and so does the last sheet
    /// left of a fan-out. Every mark is dropped; nothing else changes.
    public static func settlingFannedOut(_ notes: [NoteData]) -> [NoteData] {
        var result = notes
        let origins = notes.map { CGPoint(x: $0.x, y: $0.y) }
        var groups: [String: [Int]] = [:]
        for (i, note) in notes.enumerated() {
            if let mark = note.fanOut { groups[mark.group, default: []].append(i) }
        }
        for (group, indices) in groups.sorted(by: { $0.key < $1.key }) {
            // Piled onto a note outside the fan-out: the user put it there.
            let movers = indices.filter { i in
                !origins.indices.contains { j in
                    j != i && notes[j].fanOut?.group != group && sameStack(origins[j], origins[i])
                }
            }.sorted { notes[$0].fanOut!.rank < notes[$1].fanOut!.rank }
            guard movers.count > 1, let base = notes[movers[0]].fanOut else { continue }
            let dockedEdge = movers.lazy.compactMap { notes[$0].dockedEdge }.first
            // Back → front by rank, in the places these sheets take in the file.
            for (slot, i) in zip(movers.sorted(), movers) {
                var note = notes[i]
                note.x = base.x
                note.y = base.y
                note.docked = dockedEdge != nil
                note.dockEdge = dockedEdge?.rawValue
                result[slot] = note
            }
        }
        for i in result.indices { result[i].fanOut = nil }
        return result
    }

    /// Moves `frame` inside `bounds` (top-left kept visible when too big).
    public static func clamp(_ frame: CGRect, into bounds: CGRect) -> CGRect {
        var f = frame
        f.origin.x = max(bounds.minX, min(f.minX, bounds.maxX - f.width))
        f.origin.y = min(bounds.maxY - f.height, max(f.minY, bounds.minY))
        if f.height > bounds.height { f.origin.y = bounds.maxY - f.height }
        return f
    }

    /// When a note is (almost) entirely off every screen — e.g. it lived on
    /// a display that is no longer connected — the frame it should move to;
    /// nil when enough of it is visible to grab it.
    public static func rescuedFrame(_ frame: CGRect, screens: [CGRect]) -> CGRect? {
        guard !screens.isEmpty else { return nil }
        let reachable = screens.contains { screen in
            let inter = frame.intersection(screen)
            return !inter.isNull && inter.width >= 60 && inter.height >= 30
        }
        if reachable { return nil }
        let center = CGPoint(x: frame.midX, y: frame.midY)
        let nearest = screens.min { a, b in
            distance(center, a) < distance(center, b)
        }!
        return clamp(frame, into: nearest)
    }

    private static func distance(_ p: CGPoint, _ r: CGRect) -> CGFloat {
        let dx = max(r.minX - p.x, 0, p.x - r.maxX)
        let dy = max(r.minY - p.y, 0, p.y - r.maxY)
        return (dx * dx + dy * dy).squareRoot()
    }
}

/// One sheet's place in the stack it was fanned out of, as earlier
/// versions stored it in notes.json; read only to put such stacks back
/// together (`StackLayout.settlingFannedOut`).
public struct FanOutMark: Codable, Equatable, Sendable {
    /// Shared by every sheet of one fan-out.
    public var group: String
    /// Position in the stack, 0 = backmost.
    public var rank: Int
    /// Its origin while it was in the stack.
    public var x: Double
    public var y: Double

    public init(group: String, rank: Int, x: Double, y: Double) {
        self.group = group; self.rank = rank; self.x = x; self.y = y
    }
}

/// The sizes sheets had before they were piled onto a stack of another
/// size. A sheet dropped onto a stack takes the stack's size, so the sheets
/// of one stack line up; dragged out of it again, it takes back its own.
/// Kept in memory only: a relaunch keeps every sheet at the size it shows.
public struct OwnSizes: Sendable {
    private var sizes: [String: CGSize] = [:]

    public init() {}

    /// Sheet `id`, `size` until now, was piled onto a stack of `stackSize`.
    /// Moved on from stack to stack, it keeps the size it had first.
    public mutating func piled(_ id: String, size: CGSize, onto stackSize: CGSize) {
        guard sizes[id] == nil, size != stackSize else { return }
        sizes[id] = size
    }

    /// The size sheet `id` had before it was piled up, if it differs.
    public func size(of id: String) -> CGSize? { sizes[id] }

    /// Sheet `id` left its stack: the size it takes back, then forgotten.
    public mutating func leave(_ id: String) -> CGSize? { sizes.removeValue(forKey: id) }

    /// Forgets every sheet but `ids` (those still in a stack).
    public mutating func keep(only ids: Set<String>) { sizes = sizes.filter { ids.contains($0.key) } }
}
