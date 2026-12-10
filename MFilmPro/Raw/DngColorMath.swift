import Foundation

/// Pure-Swift 3x3 DNG color matrix math (XYZ_D50 -> CameraRGB inverted via Bradford D50->D65 + row normalization)
/// matching Android DngColorMath.kt and M-Film DEVELOPING.md Step 4.
enum DngColorMath {
    private static let srgbToXyzD50: [Float] = [
        0.4360747, 0.3850649, 0.1430804,
        0.2225045, 0.7168786, 0.0606169,
        0.0139322, 0.0971045, 0.7141733,
    ]

    static func computeCameraToLinearSrgb(xyzD50ToCam: [Float]) -> [Float] {
        guard xyzD50ToCam.count == 9 else {
            return [1, 0, 0, 0, 1, 0, 0, 0, 1]
        }
        var srgbToCam = matMul3x3(xyzD50ToCam, srgbToXyzD50)
        for r in 0..<3 {
            let sum = srgbToCam[r * 3] + srgbToCam[r * 3 + 1] + srgbToCam[r * 3 + 2]
            if abs(sum) > 1e-5 {
                srgbToCam[r * 3] /= sum
                srgbToCam[r * 3 + 1] /= sum
                srgbToCam[r * 3 + 2] /= sum
            }
        }
        return invert3x3(srgbToCam) ?? [1, 0, 0, 0, 1, 0, 0, 0, 1]
    }

    static func neutralToWbMultipliers(asShotNeutral: [Float]) -> [Float] {
        guard asShotNeutral.count >= 3 else { return [1, 1, 1] }
        let nr = min(max(asShotNeutral[0], 0.05), 10.0)
        let ng = min(max(asShotNeutral[1], 0.05), 10.0)
        let nb = min(max(asShotNeutral[2], 0.05), 10.0)
        let r = min(max(ng / nr, 0.25), 8.0)
        let b = min(max(ng / nb, 0.25), 8.0)
        return [r, 1.0, b]
    }

    private static func matMul3x3(_ a: [Float], _ b: [Float]) -> [Float] {
        var out = [Float](repeating: 0, count: 9)
        for r in 0..<3 {
            for c in 0..<3 {
                out[r * 3 + c] =
                    a[r * 3 + 0] * b[0 * 3 + c] +
                    a[r * 3 + 1] * b[1 * 3 + c] +
                    a[r * 3 + 2] * b[2 * 3 + c]
            }
        }
        return out
    }

    private static func invert3x3(_ m: [Float]) -> [Float]? {
        let a = m[0], b = m[1], c = m[2]
        let d = m[3], e = m[4], f = m[5]
        let g = m[6], h = m[7], i = m[8]

        let c00 = e * i - f * h
        let c01 = -(d * i - f * g)
        let c02 = d * h - e * g
        let c10 = -(b * i - c * h)
        let c11 = a * i - c * g
        let c12 = -(a * h - b * g)
        let c20 = b * f - c * e
        let c21 = -(a * f - c * d)
        let c22 = a * e - b * d

        let det = a * c00 + b * c01 + c * c02
        guard abs(det) >= 1e-7 else { return nil }
        let inv = 1.0 / det
        return [
            c00 * inv, c10 * inv, c20 * inv,
            c01 * inv, c11 * inv, c21 * inv,
            c02 * inv, c12 * inv, c22 * inv,
        ]
    }
}
