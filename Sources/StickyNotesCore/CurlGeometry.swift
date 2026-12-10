import CoreGraphics

/// Pure 2-D geometry of the reading-app page curl on a note's bottom-left
/// corner.
///
/// Lifting the corner by `distance` along unit `direction` folds the sheet
/// across the line `p·u = distance / 2` (the perpendicular bisector between
/// the corner and the drag point). The part below the fold is peeled away;
/// the flap is that part mirrored across the fold.
public enum CurlGeometry {
    public static let diagonal = CGVector(dx: 0.7071067811865476, dy: 0.7071067811865476)

    public struct Shape: Equatable {
        /// Part of the sheet still lying flat (sheet coordinates).
        public var visible: [CGPoint]
        /// Part lifted off the sheet, before folding.
        public var peeled: [CGPoint]
        /// The folded-over flap (`peeled` mirrored across the fold).
        public var flap: [CGPoint]
    }

    /// The sheet folded by `distance` along `direction`. With a `radius`, the
    /// sheet's corners are rounded, so the lifted flap shows the rounded
    /// corner that was peeled, not a square one.
    public static func shape(size: CGSize, distance: CGFloat, direction u: CGVector,
                             radius: CGFloat = 0) -> Shape {
        let sheet = outline(size: size, radius: radius)
        let c = max(0, distance) / 2
        let visible = clip(sheet, u: u, c: c, keepBeyond: true)
        let peeled = clip(sheet, u: u, c: c, keepBeyond: false)
        return Shape(visible: visible, peeled: peeled, flap: peeled.map { reflect($0, u: u, c: c) })
    }

    /// The sheet's outline, counter-clockwise from the bottom-left: a
    /// rectangle whose corners are rounded by `radius` (each quarter arc
    /// drawn with `segments` straight pieces).
    public static func outline(size: CGSize, radius: CGFloat, segments: Int = 10) -> [CGPoint] {
        let w = size.width, h = size.height
        let r = max(0, min(radius, min(w, h) / 2))
        guard r > 0.01, segments > 0 else {
            return [CGPoint(x: 0, y: 0), CGPoint(x: w, y: 0), CGPoint(x: w, y: h), CGPoint(x: 0, y: h)]
        }
        let corners: [(center: CGPoint, start: CGFloat)] = [
            (CGPoint(x: r, y: r), .pi),                // bottom-left
            (CGPoint(x: w - r, y: r), .pi * 1.5),      // bottom-right
            (CGPoint(x: w - r, y: h - r), 0),          // top-right
            (CGPoint(x: r, y: h - r), .pi / 2),        // top-left
        ]
        var points: [CGPoint] = []
        for corner in corners {
            for i in 0...segments {
                let a = corner.start + CGFloat(i) / CGFloat(segments) * .pi / 2
                points.append(CGPoint(x: corner.center.x + r * cos(a), y: corner.center.y + r * sin(a)))
            }
        }
        return points
    }

    /// Curl distance, direction and progress (0 = flat, 1 = corner dragged to
    /// the opposite corner) for a pointer at `point` in sheet coordinates.
    public static func drag(to point: CGPoint, size: CGSize) -> (distance: CGFloat, direction: CGVector, progress: CGFloat) {
        let x = max(point.x, 4)
        let y = max(point.y, 4)
        let d = (x * x + y * y).squareRoot()
        let diag = max(1, (size.width * size.width + size.height * size.height).squareRoot())
        return (d, CGVector(dx: x / d, dy: y / d), d / diag)
    }

    /// Clip a polygon against the half-plane p·u ≥ c (or ≤ c).
    public static func clip(_ poly: [CGPoint], u: CGVector, c: CGFloat, keepBeyond: Bool) -> [CGPoint] {
        func side(_ p: CGPoint) -> CGFloat {
            let d = p.x * u.dx + p.y * u.dy - c
            return keepBeyond ? d : -d
        }
        var out: [CGPoint] = []
        for i in 0..<poly.count {
            let a = poly[i], b = poly[(i + 1) % poly.count]
            let sa = side(a), sb = side(b)
            if sa >= 0 { out.append(a) }
            if (sa > 0 && sb < 0) || (sa < 0 && sb > 0) {
                let t = sa / (sa - sb)
                out.append(CGPoint(x: a.x + (b.x - a.x) * t, y: a.y + (b.y - a.y) * t))
            }
        }
        return out
    }

    /// Mirror a point across the fold line p·u = c.
    public static func reflect(_ p: CGPoint, u: CGVector, c: CGFloat) -> CGPoint {
        let k = 2 * (c - (p.x * u.dx + p.y * u.dy))
        return CGPoint(x: p.x + k * u.dx, y: p.y + k * u.dy)
    }

    /// Area of a simple polygon (shoelace).
    public static func area(_ poly: [CGPoint]) -> CGFloat {
        guard poly.count >= 3 else { return 0 }
        var sum: CGFloat = 0
        for i in 0..<poly.count {
            let a = poly[i], b = poly[(i + 1) % poly.count]
            sum += a.x * b.y - b.x * a.y
        }
        return abs(sum) / 2
    }

    public static func bounds(_ poly: [CGPoint]) -> CGRect {
        guard let first = poly.first else { return .null }
        var minX = first.x, maxX = first.x, minY = first.y, maxY = first.y
        for p in poly.dropFirst() {
            minX = min(minX, p.x); maxX = max(maxX, p.x)
            minY = min(minY, p.y); maxY = max(maxY, p.y)
        }
        return CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
    }
}
