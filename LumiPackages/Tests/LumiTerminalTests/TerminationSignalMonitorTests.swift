import Darwin
import XCTest
@testable import LumiTerminal

/// karar 223: SIGTERM süreci öldürmez, kapanış akışına devredilir.
@MainActor
final class TerminationSignalMonitorTests: XCTestCase {
    func testSIGTERMIsHandedToTheQuitFlowInsteadOfKillingTheProcess() async {
        let received = expectation(description: "SIGTERM kapanış akışına ulaştı")
        // Süre dolarsa süreç kendini öldürür — testte hiç dolmamalı.
        let monitor = TerminationSignalMonitor(deadline: .seconds(86_400)) { received.fulfill() }
        kill(getpid(), SIGTERM)
        await fulfillment(of: [received], timeout: 5)
        withExtendedLifetime(monitor) {}
    }
}
