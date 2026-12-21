import CoreGraphics

/// A docked note at rest: the note itself rolled into its screen edge, only
/// a strip of paper showing — flush with the edge, square on the edge side,
/// rounded on the side away from it, with the stack's other sheets showing
/// as narrower edges of paper staggered out underneath.
///
/// Geometry in the strip view's own coordinates (bottom-left origin); no
/// drawing here.
public enum PaperEdge {
    /// How deep the top sheet shows.
    public static let sheetDepth: CGFloat = 22
    /// How much further each sheet underneath shows.
    public static let step: CGFloat = 2
    /// Sheets shown underneath the top one, at most.
    public static let maxUnder = 2
    /// How much shorter, at each end, each sheet underneath is.
    public static let layerInset: CGFloat = 4
    /// Radius of the corners away from the edge.
    public static let radius: CGFloat = 8
    /// Air along the strip on each side of the label.
    public static let padding: CGFloat = 14
    /// Between the title and the sheet count.
    public static let countGap: CGFloat = 5
    /// Shortest strip.
    public static let minLength: CGFloat = 56

    /// The whole strip's thickness: the top sheet plus the sheets under it.
    public static var thickness: CGFloat { sheetDepth + step * CGFloat(maxUnder) }

    /// How many sheets show under the top one for a stack of `sheetCount`.
    public static func underCount(sheetCount: Int) -> Int {
        min(maxUnder, max(0, sheetCount - 1))
    }

    /// The strip's length along its edge for a label `labelLength` long
    /// (title plus, for a stack, gap and count), never so short that the
    /// sheets underneath lose their rounded ends.
    public static func length(title: CGFloat, count: CGFloat?) -> CGFloat {
        let label = title + (count.map { countGap + $0 } ?? 0)
        return max(minLength, (label + padding * 2).rounded(.up))
    }

    /// The sheets to draw, back to front: the deepest sheet underneath
    /// first, the top sheet last. `rail` is the strip's place in the view
    /// (`thickness` deep); the edge side of every sheet lies on the rail's
    /// edge side.
    public static func sheets(in rail: CGRect, edge: DockEdge, sheetCount: Int) -> [CGRect] {
        let under = underCount(sheetCount: sheetCount)
        return (0...under).reversed().map { sheet(at: $0, in: rail, edge: edge) }
    }

    /// Sheet `index` (0 = top) of the strip in `rail`.
    public static func sheet(at index: Int, in rail: CGRect, edge: DockEdge) -> CGRect {
        let i = CGFloat(index)
        let depth = sheetDepth + step * i
        let inset = layerInset * i
        switch edge {
        case .top:
            return CGRect(x: rail.minX + inset, y: rail.maxY - depth, width: max(0, rail.width - inset * 2), height: depth)
        case .bottom:
            return CGRect(x: rail.minX + inset, y: rail.minY, width: max(0, rail.width - inset * 2), height: depth)
        case .left:
            return CGRect(x: rail.minX, y: rail.minY + inset, width: depth, height: max(0, rail.height - inset * 2))
        case .right:
            return CGRect(x: rail.maxX - depth, y: rail.minY + inset, width: depth, height: max(0, rail.height - inset * 2))
        }
    }

    /// One sheet's outline as its four corners, in path order, with each
    /// corner's radius. The side from the last corner back to the first is
    /// the edge side (square corners); a path from the first corner round
    /// to the last traces only the three sides that show.
    public static func outline(of rect: CGRect, edge: DockEdge,
                               radius: CGFloat = PaperEdge.radius) -> [(point: CGPoint, radius: CGFloat)] {
        let corners: [CGPoint]
        switch edge {
        case .top:
            corners = [CGPoint(x: rect.minX, y: rect.maxY), CGPoint(x: rect.minX, y: rect.minY),
                       CGPoint(x: rect.maxX, y: rect.minY), CGPoint(x: rect.maxX, y: rect.maxY)]
        case .bottom:
            corners = [CGPoint(x: rect.maxX, y: rect.minY), CGPoint(x: rect.maxX, y: rect.maxY),
                       CGPoint(x: rect.minX, y: rect.maxY), CGPoint(x: rect.minX, y: rect.minY)]
        case .left:
            corners = [CGPoint(x: rect.minX, y: rect.minY), CGPoint(x: rect.maxX, y: rect.minY),
                       CGPoint(x: rect.maxX, y: rect.maxY), CGPoint(x: rect.minX, y: rect.maxY)]
        case .right:
            corners = [CGPoint(x: rect.maxX, y: rect.maxY), CGPoint(x: rect.minX, y: rect.maxY),
                       CGPoint(x: rect.minX, y: rect.minY), CGPoint(x: rect.maxX, y: rect.minY)]
        }
        // A rounded corner never takes more than half the sheet's depth or length.
        let r = max(0, min(radius, rect.width / 2, rect.height / 2))
        return corners.enumerated().map { (i, p) in (p, i == 1 || i == 2 ? r : 0) }
    }

    /// The paper: the frosted sheet's white wash tinted with the family's
    /// accent the way the sheet is, opaque so the title holds its contrast
    /// over any window. Sheets underneath (`depth` 1, 2) are a shade deeper.
    public static func paper(_ family: ColorFamily, depth: Int = 0) -> RGBA {
        let white = RGBA(r: 0.985, g: 0.985, b: 0.985, a: 1)
        var a = family.accent
        a.a = 0.06 + 0.06 * Double(depth)
        let tinted = a.over(white)
        return RGBA(r: 0, g: 0, b: 0, a: 0.05 * Double(depth)).over(tinted)
    }

    /// Opacity of the title ink for the sheet count.
    public static let countOpacity: Double = 0.7
}
