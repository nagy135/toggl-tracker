import SwiftUI
import XCTest

@testable import Tracker

final class CalendarZoomTests: XCTestCase {
  func testLimitsAndReset() {
    var zoom = CalendarZoom()
    XCTAssertEqual(zoom.hourHeight(in: 600), 60)
    zoom.set(0.1)
    XCTAssertEqual(zoom.hourHeight(in: 600) * 24, 600, accuracy: 0.001)
    XCTAssertGreaterThanOrEqual(zoom.hourHeight(in: 360), 20)
    XCTAssertNil(zoom.smaller)
    zoom.set(8)
    XCTAssertEqual(zoom.factor, 4)
    XCTAssertNil(zoom.larger)
    zoom.set(1)
    XCTAssertEqual(zoom, CalendarZoom())
  }

  func testButtonsStepFromAPinchedZoomLevel() {
    var zoom = CalendarZoom()
    zoom.set(1.37)
    XCTAssertEqual(zoom.smaller, 1.25)
    XCTAssertEqual(zoom.larger, 1.5)
  }

  func testPinchAndButtonsKeepTheSameTimeInView() {
    let viewport: CGFloat = 600
    for focus: CGFloat in [90, 300, 490] {
      for scale: CGFloat in [48, 75, 120, 240] {
        let anchor = CalendarZoom.scrollAnchor(
          offset: 480, focus: focus, viewport: viewport, oldScale: 60, newScale: scale)
        let offset = anchor.y * (24 * scale - viewport)
        XCTAssertEqual((offset + focus) / scale, (480 + focus) / 60, accuracy: 0.001)
      }
    }
  }

  func testZoomOutStopsAtDayBoundaries() {
    func anchor(_ offset: CGFloat, _ scale: CGFloat) -> CGFloat {
      CalendarZoom.scrollAnchor(
        offset: offset, focus: 300, viewport: 600, oldScale: 60, newScale: scale
      ).y
    }
    XCTAssertEqual(anchor(0, 40), 0)
    XCTAssertEqual(anchor(840, 40), 1)
    XCTAssertEqual(anchor(480, 25), 0)
  }
}
