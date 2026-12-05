import Foundation

public struct VenueCoordinate: Equatable, Sendable {
    public let latitude: Double, longitude: Double

    public init?(_ data: JSONObject) {
        guard data["precision"] as? String == "venue", let lat = data["latitude"] as? Double,
              let lon = data["longitude"] as? Double, (-90...90).contains(lat), (-180...180).contains(lon) else { return nil }
        switch data["system"] as? String {
        case "WGS84": latitude = lat; longitude = lon
        case "GCJ02":
            guard (0.8293...55.8271).contains(lat), (72.004...137.8347).contains(lon) else { return nil }
            // Convert the source position to the WGS84 coordinate passed to MapKit.
            var wLat = lat, wLon = lon
            for _ in 0..<6 {
                let delta = Self.offset(lat: wLat, lon: wLon)
                wLat = lat - delta.0; wLon = lon - delta.1
            }
            latitude = wLat; longitude = wLon
        default: return nil
        }
    }

    private static func offset(lat: Double, lon: Double) -> (Double, Double) {
        let x = lon - 105, y = lat - 35, pi = Double.pi
        let wave = (20 * sin(6 * x * pi) + 20 * sin(2 * x * pi)) * 2 / 3
        let phi = lat * pi / 180, e = 0.006693421622965943, a = 6378245.0
        let magic = 1 - e * pow(sin(phi), 2)
        let latitude = -100 + 2*x + 3*y + 0.2*y*y + 0.1*x*y + 0.2*sqrt(abs(x)) + wave
            + (20*sin(y*pi) + 40*sin(y*pi/3)) * 2/3 + (160*sin(y*pi/12) + 320*sin(y*pi/30)) * 2/3
        let longitude = 300 + x + 2*y + 0.1*x*x + 0.1*x*y + 0.1*sqrt(abs(x)) + wave
            + (20*sin(x*pi) + 40*sin(x*pi/3)) * 2/3 + (150*sin(x*pi/12) + 300*sin(x*pi/30)) * 2/3
        return (latitude * 180 * magic * sqrt(magic) / (a * (1-e) * pi),
                longitude * 180 * sqrt(magic) / (a * cos(phi) * pi))
    }
}
