import AVFoundation
import XCTest
@testable import Pulse

final class LiveAudioTests: XCTestCase {
    func testSessionStartsAndStops() {
        let audio = LiveAudio()
        audio.start()
        XCTAssertTrue(audio.isRunning, "silent session should start")
        XCTAssertEqual(AVAudioSession.sharedInstance().category, .playback)
        audio.chime()
        audio.stop()
        let wait = expectation(description: "chime finishes")
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { wait.fulfill() }
        waitForExpectations(timeout: 3)
        XCTAssertFalse(audio.isRunning)
    }
}
