//
//  FoodPhotoVolume.swift
//  xdrip
//
//  Food photo (fork extension, no JugglucoNG counterpart): how much food is on a plate, measured from the
//  depth map that the camera delivers with a photo (LiDAR, or the dual camera's disparity converted to metres).
//  Pure maths, no AVFoundation, so it is tested with synthetic scenes (`FoodPhotoTests`, values from
//  `tools/food_photo_reference.py`, which mirrors this file step by step).
//
//  The method, in the order the code does it:
//  1. A ring around the plate (the table, or whatever the plate stands on) gives a reference plane,
//     fitted robustly: least squares, then four rounds that keep the points within three robust sigmas.
//  2. Every depth pixel inside the plate circle gets a height above that plane (perpendicular distance).
//  3. The plate's own surface is the most common height in a window just above the plane; the food is what
//     stands more than 5 mm above it. Volume = sum of height x pixel footprint, in mL.
//  Limits: it needs the plate inside the circle with the table visible around it, a plate surface that is
//  visible somewhere (a plate covered edge to edge reads the food's top as the plate), and food that does not
//  hide its own undercut. It measures what the camera sees from above; it is an estimate, not a scale.
//

import Foundation

/// Distances in metres from a depth camera, with the pinhole model of the same pixel grid.
struct FoodDepthMap: Equatable {
    let width: Int
    let height: Int
    /// Row-major distances in metres. 0, NaN and infinity mean "not measured".
    let depth: [Float]
    let focalX: Double
    let focalY: Double
    let centerX: Double
    let centerY: Double
}

enum FoodVolumeFailure: Error, Equatable {
    /// No flat surface around the plate could be found (too little depth there, or it is not flat).
    case noTable
    /// The plate circle has too many pixels without a measurement (shiny, black or too close).
    case tooFewMeasurements
    /// A surface was found but nothing stands on it.
    case noFood
}

struct FoodVolumeMeasurement: Equatable {
    var volumeMl: Double
    var footprintCm2: Double
    var meanHeightMm: Double
    var maxHeightMm: Double
    /// Height of the plate's surface above the table that was assumed.
    var plateLevelMm: Double
    /// Share of the plate circle with a depth measurement, 0...1.
    var coverage: Double
    /// Share of the table ring that lies on the fitted plane, 0...1.
    var tableInlierRatio: Double

    /// A rule-of-thumb band around the volume. It is not measured against a reference: the figure is the
    /// order of error people report for depth-based portion estimates, kept here so the screen can show a range.
    static let relativeUncertainty = 0.30

    var lowMl: Double { volumeMl * (1 - Self.relativeUncertainty) }
    var highMl: Double { volumeMl * (1 + Self.relativeUncertainty) }
}

enum FoodVolumeEstimator {
    /// The plate circle is centred in the image; its radius is this share of the shorter side.
    static let regionRadiusFraction = 0.34
    /// The table ring, in plate radii.
    static let ringInner = 1.25
    static let ringOuter = 1.45
    static let minimumRingPoints = 300
    static let minimumDepth = 0.05
    static let maximumDepth = 5.0
    /// Heights are binned from -6 mm to 40 mm in 2 mm steps (23 bins) to find the plate surface.
    static let histogramLow = -0.006
    static let histogramBinWidth = 0.002
    static let histogramBins = 23
    static let minimumFoodHeight = 0.005
    static let maximumFoodHeight = 0.20
    static let minimumCoverage = 0.6
    static let minimumInlierRatio = 0.4
    static let minimumVolumeMl = 5.0
    static let robustRounds = 4

    private struct Point {
        let x: Double
        let y: Double
        let z: Double
    }

    private struct Plane {
        let p0: Double
        let p1: Double
        let p2: Double

        func z(atX x: Double, y: Double) -> Double { p0 + p1 * x + p2 * y }
    }

    static func measure(_ map: FoodDepthMap) -> Result<FoodVolumeMeasurement, FoodVolumeFailure> {
        let width = map.width
        let height = map.height
        guard width > 0, height > 0, map.depth.count == width * height, map.focalX > 0, map.focalY > 0 else {
            return .failure(.tooFewMeasurements)
        }

        let centreX = Double(width - 1) / 2
        let centreY = Double(height - 1) / 2
        let radius = regionRadiusFraction * Double(min(width, height))
        let inner = ringInner * radius
        let outer = ringOuter * radius

        var ring: [Point] = []
        var region: [Point] = []
        var regionPixels = 0
        for v in 0 ..< height {
            for u in 0 ..< width {
                let dx = Double(u) - centreX
                let dy = Double(v) - centreY
                let squared = dx * dx + dy * dy
                let inRegion = squared <= radius * radius
                let inRing = squared >= inner * inner && squared <= outer * outer
                if inRegion { regionPixels += 1 }
                if !(inRegion || inRing) { continue }
                let z = Double(map.depth[v * width + u])
                guard z.isFinite, z > minimumDepth, z < maximumDepth else { continue }
                let point = Point(x: (Double(u) - map.centerX) * z / map.focalX, y: (Double(v) - map.centerY) * z / map.focalY, z: z)
                if inRing { ring.append(point) }
                if inRegion { region.append(point) }
            }
        }

        guard ring.count >= minimumRingPoints, var plane = fitPlane(ring) else { return .failure(.noTable) }
        for _ in 0 ..< robustRounds {
            let threshold = inlierThreshold(ring, plane)
            let inliers = ring.filter { abs($0.z - plane.z(atX: $0.x, y: $0.y)) <= threshold }
            guard inliers.count >= 3, let refit = fitPlane(inliers) else { return .failure(.noTable) }
            plane = refit
        }
        let finalThreshold = inlierThreshold(ring, plane)
        let inlierCount = ring.filter { abs($0.z - plane.z(atX: $0.x, y: $0.y)) <= finalThreshold }.count
        let inlierRatio = Double(inlierCount) / Double(ring.count)
        guard inlierRatio >= minimumInlierRatio else { return .failure(.noTable) }

        let coverage = regionPixels > 0 ? Double(region.count) / Double(regionPixels) : 0
        guard coverage >= minimumCoverage else { return .failure(.tooFewMeasurements) }

        // Height above the plane, perpendicular to it, and the ground footprint of each pixel at its depth.
        let scale = (1 + plane.p1 * plane.p1 + plane.p2 * plane.p2).squareRoot()
        var heights: [(height: Double, area: Double)] = []
        heights.reserveCapacity(region.count)
        for point in region {
            let h = (plane.z(atX: point.x, y: point.y) - point.z) / scale
            heights.append((h, point.z * point.z / (map.focalX * map.focalY)))
        }

        // The plate surface is the most common height just above the table (the lowest bin wins a tie).
        var counts = [Int](repeating: 0, count: histogramBins)
        for entry in heights {
            // Checked as a Double first: converting a wild height straight to Int would trap.
            let position = ((entry.height - histogramLow) / histogramBinWidth).rounded(.down)
            if position >= 0 && position < Double(histogramBins) { counts[Int(position)] += 1 }
        }
        var best = 0
        for index in 0 ..< histogramBins where counts[index] > counts[best] { best = index }
        var plateLevel = 0.0
        if counts[best] > 0 { plateLevel = max(0, histogramLow + (Double(best) + 0.5) * histogramBinWidth) }

        var volume = 0.0
        var footprint = 0.0
        var tallest = 0.0
        for entry in heights {
            let excess = entry.height - plateLevel
            if excess > minimumFoodHeight && excess <= maximumFoodHeight {
                volume += excess * entry.area
                footprint += entry.area
                tallest = max(tallest, excess)
            }
        }
        let volumeMl = volume * 1e6
        guard volumeMl >= minimumVolumeMl, footprint > 0 else { return .failure(.noFood) }
        return .success(FoodVolumeMeasurement(volumeMl: volumeMl, footprintCm2: footprint * 1e4, meanHeightMm: volume / footprint * 1000,
                                              maxHeightMm: tallest * 1000, plateLevelMm: plateLevel * 1000, coverage: coverage,
                                              tableInlierRatio: inlierRatio))
    }

    // MARK: - Plane fit

    /// Three robust sigmas of the residuals (1.4826 x the median absolute residual), at least 2 mm.
    private static func inlierThreshold(_ points: [Point], _ plane: Plane) -> Double {
        let residuals = points.map { abs($0.z - plane.z(atX: $0.x, y: $0.y)) }.sorted()
        return max(0.002, 3 * (1.4826 * median(of: residuals)))
    }

    private static func median(of sorted: [Double]) -> Double {
        let count = sorted.count
        guard count > 0 else { return 0 }
        if count % 2 == 1 { return sorted[count / 2] }
        return (sorted[count / 2 - 1] + sorted[count / 2]) / 2
    }

    /// z = p0 + p1 x + p2 y by the normal equations and Cramer's rule.
    private static func fitPlane(_ points: [Point]) -> Plane? {
        var n = 0.0, sx = 0.0, sy = 0.0, sxx = 0.0, sxy = 0.0, syy = 0.0, sz = 0.0, sxz = 0.0, syz = 0.0
        for point in points {
            n += 1
            sx += point.x
            sy += point.y
            sxx += point.x * point.x
            sxy += point.x * point.y
            syy += point.y * point.y
            sz += point.z
            sxz += point.x * point.z
            syz += point.y * point.z
        }
        func det(_ a11: Double, _ a12: Double, _ a13: Double,
                 _ a21: Double, _ a22: Double, _ a23: Double,
                 _ a31: Double, _ a32: Double, _ a33: Double) -> Double {
            a11 * (a22 * a33 - a23 * a32) - a12 * (a21 * a33 - a23 * a31) + a13 * (a21 * a32 - a22 * a31)
        }
        let d = det(n, sx, sy, sx, sxx, sxy, sy, sxy, syy)
        guard abs(d) >= 1e-9 else { return nil }
        let p0 = det(sz, sx, sy, sxz, sxx, sxy, syz, sxy, syy) / d
        let p1 = det(n, sz, sy, sx, sxz, sxy, sy, syz, syy) / d
        let p2 = det(n, sx, sz, sx, sxx, sxz, sy, sxy, syz) / d
        return Plane(p0: p0, p1: p1, p2: p2)
    }
}

// MARK: - Showing the depth

/// How the depth is drawn over the camera view (and over the photo while it is analysed): only the outlines of
/// objects, coloured by distance (near is warm, far is cool); a full-frame wash of colour looked like it floated
/// over the picture. Pure, so the edges, the colours and the rotation are tested (`FoodPhotoTests`, values from
/// `tools/food_photo_models_reference.py`).
enum FoodDepthVisual {
    /// The distances the colour scale runs over; closer is red, farther is blue.
    static let nearMetres = 0.20
    static let farMetres = 0.80
    /// Opacity of the colour scale in `rgba(distance:alpha:)` by default, 0...255.
    static let opacity = 140.0
    /// Opacity of an outline pixel, 0...255.
    static let edgeOpacity = 235.0
    /// Two neighbouring pixels are an edge when their distances differ by more than this share of the nearer one:
    /// 4 % is 1.6 cm at 40 cm, above the sensor's noise and the slope of a tilted table.
    static let edgeStep: Float = 0.04
    /// The distance from which the plate fills the ring in the camera view (the tip says "about 40 cm").
    static let goodRangeMetres: ClosedRange<Double> = 0.30 ... 0.55

    enum Guidance: Equatable {
        case unknown
        case tooClose
        case good
        case tooFar
    }

    static func guidance(distance: Double?) -> Guidance {
        guard let distance = distance, distance.isFinite, distance > 0 else { return .unknown }
        if distance < goodRangeMetres.lowerBound { return .tooClose }
        if distance > goodRangeMetres.upperBound { return .tooFar }
        return .good
    }

    static func isMeasured(_ distance: Float) -> Bool {
        distance.isFinite && distance > 0.05 && distance < 6
    }

    /// Premultiplied RGBA of one pixel; clear when the distance was not measured.
    static func rgba(distance: Float, alpha: Double = FoodDepthVisual.opacity) -> (r: UInt8, g: UInt8, b: UInt8, a: UInt8) {
        guard isMeasured(distance) else { return (0, 0, 0, 0) }
        let t = min(max((Double(distance) - nearMetres) / (farMetres - nearMetres), 0), 1)
        let rgb = hsv(hue: t * 0.62, saturation: 0.85, value: 1)
        func premultiplied(_ component: Double) -> UInt8 {
            UInt8(((component * 255).rounded() * alpha / 255).rounded())
        }
        return (premultiplied(rgb.r), premultiplied(rgb.g), premultiplied(rgb.b), UInt8(alpha))
    }

    private static func hsv(hue: Double, saturation: Double, value: Double) -> (r: Double, g: Double, b: Double) {
        let scaled = hue * 6
        let sector = Int(scaled.rounded(.down))
        let fraction = scaled - Double(sector)
        let p = value * (1 - saturation)
        let q = value * (1 - fraction * saturation)
        let t = value * (1 - (1 - fraction) * saturation)
        switch sector % 6 {
        case 0: return (value, t, p)
        case 1: return (q, value, p)
        case 2: return (p, value, t)
        case 3: return (p, q, value)
        case 4: return (t, p, value)
        default: return (value, p, q)
        }
    }

    /// The outline pixels of a depth map: of two neighbouring pixels (left/right, up/down) whose distances differ by more
    /// than `edgeStep` of the nearer one, the nearer one is an edge, so the line runs along the object's own side of its
    /// silhouette. A pixel with fewer than two edge pixels around it is noise and is dropped. Row by row, like the map.
    static func edges(depth: [Float], width: Int, height: Int) -> [Bool] {
        guard width > 0, height > 0, depth.count >= width * height else { return [] }
        var raw = [Bool](repeating: false, count: width * height)
        func compare(_ first: Int, _ second: Int) {
            let a = depth[first]
            let b = depth[second]
            guard isMeasured(a), isMeasured(b) else { return }
            if abs(a - b) > edgeStep * min(a, b) { raw[a <= b ? first : second] = true }
        }
        for y in 0 ..< height {
            for x in 0 ..< width {
                let index = y * width + x
                if x + 1 < width { compare(index, index + 1) }
                if y + 1 < height { compare(index, index + width) }
            }
        }
        var kept = [Bool](repeating: false, count: raw.count)
        for y in 0 ..< height {
            for x in 0 ..< width where raw[y * width + x] {
                var around = 0
                for dy in -1 ... 1 {
                    for dx in -1 ... 1 where dx != 0 || dy != 0 {
                        let nx = x + dx
                        let ny = y + dy
                        if nx >= 0, nx < width, ny >= 0, ny < height, raw[ny * width + nx] { around += 1 }
                    }
                }
                kept[y * width + x] = around >= 2
            }
        }
        return kept
    }

    /// The outlines as an RGBA picture turned a quarter turn clockwise: the sensor is landscape and the screen is
    /// portrait. A source pixel (column x, row y) lands at column `height - 1 - y`, row `x`. Each outline pixel is
    /// coloured by its own distance and drawn two pixels wide (it also paints its right and lower neighbour, under
    /// the outline pixels themselves) so that it stays visible when the picture is scaled to the screen.
    static func pixels(depth: [Float], width: Int, height: Int) -> (width: Int, height: Int, rgba: [UInt8]) {
        guard width > 0, height > 0, depth.count >= width * height else { return (0, 0, []) }
        let mask = edges(depth: depth, width: width, height: height)
        var bytes = [UInt8](repeating: 0, count: width * height * 4)
        func paint(_ x: Int, _ y: Int, _ pixel: (r: UInt8, g: UInt8, b: UInt8, a: UInt8)) {
            guard x < width, y < height else { return }
            let target = (x * height + (height - 1 - y)) * 4
            bytes[target] = pixel.r
            bytes[target + 1] = pixel.g
            bytes[target + 2] = pixel.b
            bytes[target + 3] = pixel.a
        }
        for y in 0 ..< height {
            for x in 0 ..< width where mask[y * width + x] {
                let pixel = rgba(distance: depth[y * width + x], alpha: edgeOpacity)
                paint(x + 1, y, pixel)
                paint(x, y + 1, pixel)
            }
        }
        for y in 0 ..< height {
            for x in 0 ..< width where mask[y * width + x] {
                paint(x, y, rgba(distance: depth[y * width + x], alpha: edgeOpacity))
            }
        }
        return (height, width, bytes)
    }

    /// The distance at the middle of the view: the median of the measured pixels in the 9 x 9 block there, or nil
    /// when fewer than ten of them were measured.
    static func centerDistance(depth: [Float], width: Int, height: Int) -> Double? {
        guard width > 0, height > 0, depth.count >= width * height else { return nil }
        var values: [Float] = []
        for y in max(0, height / 2 - 4) ... min(height - 1, height / 2 + 4) {
            for x in max(0, width / 2 - 4) ... min(width - 1, width / 2 + 4) where isMeasured(depth[y * width + x]) {
                values.append(depth[y * width + x])
            }
        }
        guard values.count >= 10 else { return nil }
        values.sort()
        return Double(values[values.count / 2])
    }
}
