import SwiftUI
import XCTest
@testable import Pulse

@MainActor
final class TrendChartTests: XCTestCase {
    func testRendersSessionTrend() throws {
        var points: [HistoryPoint] = []
        for at in stride(from: 0, through: 840, by: 10) {
            let t = Double(at)
            let wave: Double = 36 * sin(t / 180)
            let ripple: Double = 8 * sin(t / 37)
            let gap = at > 400 && at < 440
            points.append(HistoryPoint(at: t, bpm: gap ? nil : Int(96 + wave + ripple)))
        }
        let zones = [ZoneSlice(name: "Zone 1", color: "#41c6ff", range: "100–119", seconds: 0),
                     ZoneSlice(name: "Zone 2", color: "#45e7a4", range: "120–139", seconds: 0)]
        let view = TrendChart(points: points, span: 840, zones: zones, accent: .green, line: .white)
            .frame(width: 150, height: 70).padding(8).background(Color.black)
        let renderer = ImageRenderer(content: view)
        renderer.scale = 3
        let image = try XCTUnwrap(renderer.uiImage)
        if let out = ProcessInfo.processInfo.environment["TREND_PNG"] {
            try image.pngData()?.write(to: URL(fileURLWithPath: out))
        }
        let decoded = try JSONDecoder().decode([HistoryPoint].self, from: Data("[[0,70],[2,null],[4,75]]".utf8))
        XCTAssertEqual(decoded.map(\.bpm), [70, nil, 75])
        XCTAssertNotNil(image.cgImage)
    }
}
