import AppKit
import XCTest
import MagpieStatus
@testable import MagpieTouchBar

final class LayoutTests: XCTestCase {
    @MainActor
    func testNativeItemsReserveSpaceForNavigationAndLetStatusExpand() async throws {
        _ = NSApplication.shared
        let controller = AppController(options: Options(), managed: false, demo: true, snapshot: nil)
        let strip = StatusStrip(controller: controller, touchBar: true)
        let bar = NSTouchBar()
        strip.installItems(on: bar)
        let items = try bar.defaultItemIdentifiers.map {
            try XCTUnwrap(bar.item(forIdentifier: $0) as? NSCustomTouchBarItem)
        }
        XCTAssertEqual(items.count, 3)
        let identity = items[0].view
        let status = items[1].view
        let navigation = items[2].view
        XCTAssertTrue(strip.open.isDescendant(of: identity))
        XCTAssertTrue(strip.status.isDescendant(of: status))
        XCTAssertTrue(strip.next.isDescendant(of: navigation))
        XCTAssertEqual(identity.fittingSize.width, navigation.fittingSize.width, accuracy: 0.5)
        XCTAssertLessThan(status.contentHuggingPriority(for: .horizontal),
                          navigation.contentHuggingPriority(for: .horizontal))
        let originalWidth = status.fittingSize.width
        strip.status.stringValue = String(repeating: "364.7 KiB · ≈ 2.7k token · ", count: 50)
        XCTAssertEqual(status.fittingSize.width, originalWidth, accuracy: 0.5)
    }

    @MainActor
    func testLongLabelsCannotPushNavigationOutsideViewport() async {
        _ = NSApplication.shared
        let controller = AppController(options: Options(), managed: false, demo: true, snapshot: nil)
        for width: CGFloat in [480, 600, 685, 860] {
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: width, height: 30),
                                  styleMask: [], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            let container = window.contentView!
            let strip = StatusStrip(controller: controller, touchBar: false)
            strip.provider.stringValue = String(repeating: "very-long-provider", count: 10)
            strip.model.stringValue = String(repeating: "very-long-model", count: 10)
            strip.status.stringValue = "回答中… · 999.9 MiB · ≈ 999.9M token · 999 秒前"
            strip.counter.title = "60/60"
            container.addSubview(strip)
            NSLayoutConstraint.activate([
                strip.leadingAnchor.constraint(equalTo: container.leadingAnchor),
                strip.trailingAnchor.constraint(equalTo: container.trailingAnchor),
                strip.topAnchor.constraint(equalTo: container.topAnchor)
            ])
            container.layoutSubtreeIfNeeded()
            let navigation = [strip.counter, strip.previous, strip.next].map {
                strip.convert($0.bounds, from: $0)
            }
            XCTAssertEqual(strip.frame.width, width, accuracy: 0.5)
            for rect in navigation {
                XCTAssertGreaterThan(rect.width, 0)
                XCTAssertGreaterThanOrEqual(rect.minX, 0)
                XCTAssertLessThanOrEqual(rect.maxX, strip.bounds.maxX + 0.5)
            }
            XCTAssertLessThanOrEqual(navigation[0].maxX, navigation[1].minX)
            XCTAssertLessThanOrEqual(navigation[1].maxX, navigation[2].minX)
            let statusRect = strip.convert(strip.status.bounds, from: strip.status)
            XCTAssertEqual(statusRect.midX, strip.bounds.midX, accuracy: 0.5)
            XCTAssertLessThanOrEqual(statusRect.maxX, navigation[0].minX)
            window.close()
        }
    }
}
