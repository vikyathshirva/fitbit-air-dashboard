import AVFoundation
import XCTest
@testable import Pulse

final class LiveAudioTests: XCTestCase {
    func testChimeOpensAndClosesSession() {
        let audio = LiveAudio()
        audio.chime()
        XCTAssertTrue(audio.isRunning, "chime should open the session")
        XCTAssertEqual(AVAudioSession.sharedInstance().category, .playback)
        let wait = expectation(description: "chime finishes")
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.6) { wait.fulfill() }
        waitForExpectations(timeout: 3)
        XCTAssertFalse(audio.isRunning, "session should close after the chime")
    }
}
