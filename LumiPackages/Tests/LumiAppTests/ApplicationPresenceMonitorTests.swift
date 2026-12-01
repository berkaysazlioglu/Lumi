import AppKit
import XCTest
@testable import LumiAppCore

/// Resource Manager örneklemesinin AppKit sinyal kaynağı (karar 43 eki):
/// başlangıç değeri hemen, sonra yalnız değişimler bildirilir.
@MainActor
final class ApplicationPresenceMonitorTests: XCTestCase {
    private var center: NotificationCenter!
    private var current = ApplicationPresenceMonitor.Presence(isActive: true, isVisible: true)
    private var received: [ApplicationPresenceMonitor.Presence] = []
    private var monitor: ApplicationPresenceMonitor!

    override func setUp() async throws {
        center = NotificationCenter()
        received = []
        current = .init(isActive: true, isVisible: true)
        monitor = ApplicationPresenceMonitor(center: center) { [weak self] in
            self?.current ?? .init(isActive: false, isVisible: false)
        }
        monitor.start { [weak self] in self?.received.append($0) }
    }

    override func tearDown() async throws {
        monitor.stop()
    }

    func testStartReportsTheInitialPresence() {
        XCTAssertEqual(received, [.init(isActive: true, isVisible: true)])
    }

    func testReportsOnlyChanges() {
        current = .init(isActive: false, isVisible: true)
        center.post(name: NSApplication.didResignActiveNotification, object: nil)
        center.post(name: NSApplication.didChangeOcclusionStateNotification, object: nil)

        current = .init(isActive: false, isVisible: false)
        center.post(name: NSApplication.didHideNotification, object: nil)

        XCTAssertEqual(received, [
            .init(isActive: true, isVisible: true),
            .init(isActive: false, isVisible: true),
            .init(isActive: false, isVisible: false),
        ])
    }

    func testStopRemovesObservers() {
        monitor.stop()
        current = .init(isActive: false, isVisible: false)
        center.post(name: NSApplication.didResignActiveNotification, object: nil)
        XCTAssertEqual(received.count, 1)
    }
}
