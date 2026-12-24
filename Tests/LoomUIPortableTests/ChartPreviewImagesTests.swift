import XCTest
import LoomCore
@testable import LoomUI

final class ChartPreviewImagesTests: XCTestCase {
    private let size = CGSize(width: 100, height: 40)

    func testFailedPlotIsRetriedAndClearInvalidatesTheSuccessfulDraw() {
        var images = ChartPreviewImages<String>()
        var state = ChartPreviewState()
        let series = ChartSeries(id: "a", name: "A", color: nil, darkColor: nil, values: [1, 2])
        _ = state.configure(data: ChartData(x: [0, 1], series: [series]), type: .line, options: ChartOptions(),
                            range: .null, visible: .null)
        var draws = 0
        var clears = 0
        func render(_ value: ChartPreviewState) {
            images.updatePlot(value, size: size, scale: 0.5, space: "sRGB", themeIdentity: 1, clear: { clears += 1 }) { input in
                XCTAssertEqual(input.scale, 1)
                draws += 1
                return draws > 1
            }
        }
        render(state)
        render(state)
        render(state)
        XCTAssertEqual(draws, 2)
        XCTAssertEqual(clears, 0)
        render(ChartPreviewState())
        XCTAssertEqual(clears, 1)
        render(state)
        XCTAssertEqual(draws, 3)
        images.invalidatePlot()
        render(state)
        XCTAssertEqual(images.redraws, 4)
    }

    func testHandleFailureKeepsTheInstalledKeyAndRetriesTheNewScale() {
        var images = ChartPreviewImages<String>()
        var attempts = 0
        func handles(_ scale: CGFloat) -> (image: Int, scale: CGFloat)? {
            images.updateHandles(size: size, style: .classic, themeIdentity: 1, isDark: false,
                                 scale: scale, space: "sRGB") { _ in
                attempts += 1
                return attempts == 2 ? nil : attempts
            }
        }
        XCTAssertEqual(handles(1)?.image, 1)
        XCTAssertNil(handles(2))
        XCTAssertNil(handles(1))
        XCTAssertEqual(handles(2)?.scale, 2)
        XCTAssertNil(handles(2))
        XCTAssertEqual(attempts, 3)
    }
}
