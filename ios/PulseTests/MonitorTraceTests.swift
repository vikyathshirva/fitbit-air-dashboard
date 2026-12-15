import SwiftUI
import XCTest
@testable import Pulse

@MainActor
final class MonitorTraceTests: XCTestCase {
    /// A resting trace draws beats roughly 100 px apart and leaves a gap ahead of the head.
    func testRendersTrace() throws {
        let trace = Array(repeating: 72, count: 60)
        let view = MonitorTrace(trace: trace, beats: 72, tick: 61, window: 4, line: .white, glow: .red)
            .frame(width: 360, height: 60)
            .background(Color.black)
        let renderer = ImageRenderer(content: view)
        renderer.scale = 2
        let image = try XCTUnwrap(renderer.uiImage)
        let data = try XCTUnwrap(image.pngData())
        if let out = ProcessInfo.processInfo.environment["TRACE_PNG"] {
            try data.write(to: URL(fileURLWithPath: out))
        }
        let cg = try XCTUnwrap(image.cgImage)
        let bytes = try XCTUnwrap(cg.dataProvider?.data) as Data
        var lit = 0
        bytes.withUnsafeBytes { raw in
            var i = 0
            while i + 3 < raw.count { if raw[i] > 200 && raw[i + 1] > 200 { lit += 1 }; i += 4 }
        }
        XCTAssertGreaterThan(lit, 500, "trace should draw white pixels")
    }

    func testPulseShapeHasOneSpikePerBeat() {
        XCTAssertGreaterThan(MonitorTrace.pulseShape(0), 0.9)
        XCTAssertGreaterThan(MonitorTrace.pulseShape(3), 0.9)
        XCTAssertLessThan(abs(MonitorTrace.pulseShape(0.5)), 0.05)
        XCTAssertLessThan(MonitorTrace.pulseShape(0.036), 0)
    }
}
