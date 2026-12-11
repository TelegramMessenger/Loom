import Foundation
import XCTest
import LoomCompiler
import LoomGeometry
import LoomWindows
@testable import LoomUI
@testable import LoomUICore
@testable import LoomUIWindows

final class MaskAndBlurTests: PixelTestCase {
    private let white = LoomCoreColor(srgbRed: 1, green: 1, blue: 1, alpha: 1)
    private let black = LoomCoreColor(srgbRed: 0, green: 0, blue: 0, alpha: 1)

    private func card(_ configure: (LoomCoreLayer) -> Void = { _ in }) -> LoomCoreLayer {
        let card = layer(CGRect(x: 40, y: 40, width: 120, height: 120), red)
        configure(card)
        return card
    }

    private func shape(_ path: LoomPath, _ frame: CGRect = CGRect(x: 0, y: 0, width: 120, height: 120)) -> LoomCoreShapeLayer {
        let shape = LoomCoreShapeLayer()
        shape.frame = frame
        shape.path = path
        shape.fillColor = black
        return shape
    }

    private func box(_ x: CGFloat, _ y: CGFloat, _ width: CGFloat, _ height: CGFloat) -> LoomPath {
        LoomPath(rect: CGRect(x: x, y: y, width: width, height: height), transform: nil)
    }

    private func blurred(_ layer: LoomCoreLayer, _ radius: Double) {
        layer.filters = [NSNumber(value: radius)]
    }

    func testAFilledPathClipsTheLayerAndItsSublayers() throws {
        let image = try render { root in
            root.addSublayer(card {
                $0.addSublayer(self.layer(CGRect(x: -20, y: 50, width: 60, height: 20), self.green))
                $0.mask = self.shape(LoomPath(ellipseIn: CGRect(x: 10, y: 0, width: 100, height: 100), transform: nil), CGRect(x: 0, y: 10, width: 120, height: 120))
            })
        }
        XCTAssertEqual(image.name(100, 100), "R")
        XCTAssertEqual(image.name(54, 54), ".")
        assertSpan(image.row(100, "G"), 50...79, within: 1)
        assertSpan(image.column(100, "R"), 50...149, within: 1)
    }

    func testEvenOddCutsAHole() throws {
        let path = LoomMutablePath()
        path.addRect(CGRect(x: 0, y: 0, width: 120, height: 120))
        path.addRect(CGRect(x: 40, y: 40, width: 40, height: 40))
        let image = try render { root in
            root.addSublayer(card {
                let mask = self.shape(path)
                mask.fillRule = .evenOdd
                $0.mask = mask
            })
        }
        XCTAssertEqual(image.name(100, 100), ".")
        XCTAssertEqual(image.name(50, 100), "R")
    }

    func testAnEmptyPathHidesTheLayer() throws {
        let image = try render { root in root.addSublayer(card { $0.mask = self.shape(LoomMutablePath()) }) }
        XCTAssertNil(image.row(100, "R"))
    }

    func testALayerMasksByItsAlpha() throws {
        let image = try render { root in
            root.addSublayer(card {
                $0.cornerRadius = 10
                let mask = self.layer(CGRect(x: 20, y: 20, width: 80, height: 40), LoomCoreColor(srgbRed: 1, green: 1, blue: 1, alpha: 0.5))
                mask.addSublayer(self.layer(CGRect(x: 0, y: 0, width: 80, height: 20), self.blue))
                $0.mask = mask
            })
        }
        assertSpan(image.column(100, "R"), 60...79)
        XCTAssertEqual(image.red(100, 90), 128, accuracy: 4)
        XCTAssertEqual(image.red(100, 110), 0)
        assertSpan(image.row(70, "R"), 60...139)
    }

    func testAGradientMaskFades() throws {
        let image = try render { root in
            root.addSublayer(card {
                let mask = LoomCoreGradientLayer()
                mask.frame = $0.bounds
                mask.colors = [self.black, LoomCoreColor(srgbRed: 0, green: 0, blue: 0, alpha: 0)]
                $0.mask = mask
            })
        }
        XCTAssertEqual(image.red(100, 100), 128, accuracy: 6)
        XCTAssertGreaterThan(image.red(100, 42), 240)
        XCTAssertLessThan(image.red(100, 157), 14)
    }

    func testAStrokeMasks() throws {
        let image = try render { root in
            root.addSublayer(card {
                let mask = self.shape(self.box(30, 30, 60, 60))
                mask.fillColor = nil
                mask.strokeColor = self.black
                mask.lineWidth = 10
                $0.mask = mask
            })
        }
        XCTAssertEqual(image.name(100, 100), ".")
        XCTAssertEqual(image.name(70, 100), "R")
        XCTAssertEqual(image.name(60, 100), ".")
    }

    func testAMaskShowsWhatSpillsOut() throws {
        for filled in [true, false] {
            let image = try render { root in
                root.addSublayer(card {
                    $0.addSublayer(self.layer(CGRect(x: -30, y: 50, width: 180, height: 20), self.green))
                    let mask = self.shape(self.box(-20, 0, 160, 120))
                    if !filled { mask.opacity = 0.99 }
                    $0.mask = mask
                })
            }
            assertSpan(image.row(100, "G"), 20...179)
        }
    }

    func testTheBoundsOriginMovesTheMask() throws {
        for filled in [true, false] {
            let image = try render { root in
                root.addSublayer(card {
                    $0.bounds.origin = CGPoint(x: 10, y: 20)
                    let mask = self.shape(self.box(30, 40, 40, 40))
                    if !filled { mask.opacity = 0.99 }
                    $0.mask = mask
                })
            }
            assertSpan(image.row(80, "R"), 60...99)
            assertSpan(image.column(80, "R"), 60...99)
        }
    }

    func testAMaskFollowsLaterChanges() throws {
        var mask: LoomCoreLayer!
        let moved = try render { root in
            mask = layer(CGRect(x: 0, y: 0, width: 40, height: 40), black)
            root.addSublayer(card { $0.mask = mask })
        } then: { _ in
            LoomTransaction.setDisableActions(true)
            mask.frame = CGRect(x: 40, y: 40, width: 40, height: 40)
        }
        assertSpan(moved.row(100, "R"), 80...119)
        XCTAssertNil(moved.row(50, "R"))
        var path: LoomCoreShapeLayer!
        let reshaped = try render { root in
            path = shape(box(0, 0, 40, 40))
            root.addSublayer(card { $0.mask = path })
        } then: { _ in
            LoomTransaction.setDisableActions(true)
            path.path = self.box(40, 40, 40, 40)
        }
        assertSpan(reshaped.row(100, "R"), 80...119)
        XCTAssertNil(reshaped.row(50, "R"))
        let faded = try render { root in
            path = shape(box(0, 0, 40, 40))
            root.addSublayer(card { $0.mask = path })
        } then: { _ in
            LoomTransaction.setDisableActions(true)
            path.opacity = 0.5
        }
        XCTAssertEqual(faded.red(60, 60), 128, accuracy: 4)
    }

    func testAMaskMovedByAnAnimation() throws {
        let begin = Self.thread.clock.origin + 5
        let image = try render(at: begin + 0.5) { root in
            root.addSublayer(card {
                let mask = self.shape(self.box(0, 0, 40, 120))
                $0.mask = mask
                let slide = LoomBasicAnimation(keyPath: "position.x")
                slide.fromValue = NSNumber(value: 60)
                slide.toValue = NSNumber(value: 140)
                slide.duration = 1
                slide.beginTime = begin
                slide.timingFunction = LoomMediaTimingFunction(name: .linear)
                mask.add(slide, forKey: "slide")
            })
        }
        assertSpan(image.row(100, "R"), 80...119, within: 1)
    }

    func testTakingEffectsOffLeavesThePlainLayer() throws {
        func make(_ root: LoomCoreLayer, _ shadow: Bool) -> LoomCoreLayer {
            let made = card {
                $0.cornerRadius = 20
                $0.masksToBounds = true
                $0.borderWidth = 4
                $0.borderColor = self.blue
                $0.shadowOpacity = shadow ? 1 : 0
                $0.addSublayer(self.layer(CGRect(x: 20, y: 20, width: 40, height: 40), self.green))
            }
            root.addSublayer(made)
            return made
        }
        for shadow in [false, true] {
            let plain = try render { _ = make($0, shadow) }
            var made: LoomCoreLayer!
            let after = try render { root in
                made = make(root, shadow)
                made.mask = self.layer(CGRect(x: 0, y: 0, width: 60, height: 60), self.black)
                self.blurred(made, 8)
            } then: { _ in
                made.mask = nil
                made.filters = nil
            }
            XCTAssertEqual(after.pixels, plain.pixels, "shadow \(shadow)")
            let shadowless = try render { root in
                made = make(root, shadow)
                made.mask = self.layer(CGRect(x: 0, y: 0, width: 60, height: 60), self.black)
            } then: { _ in
                made.shadowOpacity = 0
                made.mask = nil
            }
            XCTAssertEqual(shadowless.pixels, try render { _ = make($0, false) }.pixels)
        }
    }

    func testAMaskKeepsTheShadow() throws {
        let image = try render { root in
            root.addSublayer(card {
                $0.frame = CGRect(x: 40, y: 40, width: 60, height: 60)
                $0.shadowColor = self.blue
                $0.shadowOpacity = 1
                $0.shadowRadius = 0
                $0.shadowOffset = CGSize(width: 20, height: 0)
                $0.mask = self.layer(CGRect(x: 0, y: 10, width: 100, height: 20), self.black)
            })
        }
        assertSpan(image.row(60, "R"), 40...99)
        assertSpan(image.row(60, "B"), 100...119)
        XCTAssertEqual(image.name(110, 45), ".")
    }

    func testAMaskCanMoveBetweenLayers() throws {
        var first: LoomCoreLayer!, second: LoomCoreLayer!, mask: LoomCoreLayer!
        func build(_ root: LoomCoreLayer) {
            first = layer(CGRect(x: 0, y: 0, width: 100, height: 100), red)
            second = layer(CGRect(x: 100, y: 0, width: 100, height: 100), green)
            mask = layer(CGRect(x: 0, y: 0, width: 50, height: 50), black)
            first.mask = mask
            root.addSublayer(first)
            root.addSublayer(second)
        }
        let swapped = try render(build) { _ in second.mask = mask }
        assertSpan(swapped.row(20, "R"), 0...99)
        assertSpan(swapped.row(20, "G"), 100...149)
        let placed = try render(build) { _ in
            LoomTransaction.setDisableActions(true)
            mask.backgroundColor = self.blue
            second.addSublayer(mask)
        }
        assertSpan(placed.row(20, "R"), 0...99)
        assertSpan(placed.row(20, "B"), 100...149)
        let back = try render { root in
            build(root)
            mask.backgroundColor = self.blue
            first.mask = nil
            second.addSublayer(mask)
        } then: { _ in first.mask = mask }
        assertSpan(back.row(20, "R"), 0...49)
        assertSpan(back.row(20, "G"), 100...199)
    }

    func testABackdropSeesThroughAFilledPath() throws {
        let image = try render { root in
            root.addSublayer(layer(CGRect(x: 0, y: 0, width: 100, height: 200), white))
            let glass = layer(CGRect(x: 40, y: 40, width: 120, height: 120))
            glass.backgroundFilters = [LoomBackdropFilter(radius: 20)]
            glass.mask = shape(LoomPath(ellipseIn: CGRect(x: 0, y: 0, width: 120, height: 120), transform: nil))
            root.addSublayer(glass)
        }
        XCTAssertEqual(image.red(120, 100), 41, accuracy: 25)
        XCTAssertEqual(image.red(125, 43), 0, accuracy: 3)
    }

    private func assertBlurred(_ image: Image, _ sigma: Double, file: StaticString = #filePath, line: UInt = #line) {
        for (steps, expected) in [(-1.0, 0.841), (0, 0.5), (1, 0.159)] {
            let x = 159.5 + steps * sigma
            let at = Int(x.rounded(.down))
            let shown = (Double(image.red(at, 100)) * (Double(at) + 1 - x) + Double(image.red(at + 1, 100)) * (x - Double(at))) / 255
            XCTAssertEqual(shown, expected, accuracy: 0.05, "\(steps) sigma", file: file, line: line)
        }
    }

    func testABlurSpreadsPastTheBounds() throws {
        let image = try render { root in root.addSublayer(card { self.blurred($0, 10) }) }
        assertBlurred(image, 10)
        XCTAssertEqual(image.red(100, 100), 255, accuracy: 3)
    }

    func testABlurCoversTheSublayersAndCanChange() throws {
        var shown: LoomCoreLayer!
        let image = try render { root in
            shown = layer(CGRect(x: 60, y: 60, width: 20, height: 20))
            shown.addSublayer(layer(CGRect(x: -20, y: -20, width: 120, height: 120), red))
            blurred(shown, 2)
            root.addSublayer(shown)
        } then: { _ in shown.setValue(NSNumber(value: 10), forKeyPath: LoomCoreLayer.blurPath) }
        assertBlurred(image, 10)
    }

    func testABlurAnimates() throws {
        let begin = Self.thread.clock.origin + 5
        let image = try render(at: begin + 0.5) { root in
            root.addSublayer(card {
                self.blurred($0, 0)
                let focus = LoomBasicAnimation(keyPath: LoomCoreLayer.blurPath)
                focus.fromValue = NSNumber(value: 0)
                focus.toValue = NSNumber(value: 20)
                focus.duration = 1
                focus.beginTime = begin
                focus.timingFunction = LoomMediaTimingFunction(name: .linear)
                $0.add(focus, forKey: "blur")
            })
        }
        assertBlurred(image, 10)
    }

    func testAnAnimationThatEndsLeavesTheModelBlur() throws {
        let begin = Self.thread.clock.origin + 5
        let image = try render(at: begin + 0.5, shownFirst: true) { root in
            root.addSublayer(card {
                self.blurred($0, 10)
                let focus = LoomBasicAnimation(keyPath: LoomCoreLayer.blurPath)
                focus.fromValue = NSNumber(value: 0)
                focus.toValue = NSNumber(value: 30)
                focus.duration = 1
                focus.beginTime = begin
                $0.add(focus, forKey: "blur")
            })
        } then: { root in root.sublayers![0].removeAllAnimations() }
        assertBlurred(image, 10)
    }

    func testEffectsAddedToAShownLayerFollowItsAnimations() throws {
        let begin = Self.thread.clock.origin + 5
        func play(_ layer: LoomCoreLayer, _ keyPath: String, _ from: Any, _ to: Any) {
            let play = LoomBasicAnimation(keyPath: keyPath)
            play.fromValue = from
            play.toValue = to
            play.duration = 1
            play.beginTime = begin
            play.timingFunction = LoomMediaTimingFunction(name: .linear)
            layer.add(play, forKey: keyPath)
        }
        let blurs = try render(at: begin + 0.5) { root in
            root.addSublayer(card())
        } then: { root in
            let card = root.sublayers![0]
            self.blurred(card, 0)
            play(card, LoomCoreLayer.blurPath, NSNumber(value: 0), NSNumber(value: 20))
        }
        assertBlurred(blurs, 10)
        let grows = try render(at: begin + 0.5) { root in
            let card = layer(CGRect(x: 0, y: 0, width: 40, height: 200), red)
            card.anchorPoint = .zero
            card.position = .zero
            root.addSublayer(card)
            play(card, "bounds.size.width", NSNumber(value: 0), NSNumber(value: 320))
        } then: { root in
            root.sublayers![0].mask = self.layer(CGRect(x: 20, y: 0, width: 100, height: 200), self.black)
        }
        assertSpan(grows.row(100, "R"), 20...119, within: 1)
        let changed = try render(at: begin + 0.5, shownFirst: true) { root in
            let card = card()
            blurred(card, 1)
            root.addSublayer(card)
            play(card, LoomCoreLayer.blurPath, NSNumber(value: 0), NSNumber(value: 20))
        } then: { root in
            self.blurred(root.sublayers![0], 3)
        }
        assertBlurred(changed, 10)
    }

    func testAMaskCutsABlur() throws {
        for filled in [true, false] {
            let image = try render { root in
                root.addSublayer(card {
                    self.blurred($0, 10)
                    let mask = self.shape(self.box(60, 0, 65, 120))
                    if !filled { mask.opacity = 0.99 }
                    $0.mask = mask
                })
            }
            XCTAssertEqual(image.red(98, 100), 0, accuracy: 2)
            XCTAssertEqual(image.red(102, 100), 255, accuracy: 6)
            XCTAssertEqual(image.red(160, 100), 124, accuracy: 14)
            XCTAssertEqual(image.red(168, 100), 0, accuracy: 2)
        }
    }

    func testABlurInsideAMaskInsideABlur() throws {
        let image = try render { root in
            root.addSublayer(card {
                $0.backgroundColor = nil
                self.blurred($0, 2)
                let inner = self.layer(CGRect(x: 0, y: 0, width: 120, height: 120), self.red)
                self.blurred(inner, 10)
                let mask = self.layer(CGRect(x: 0, y: 0, width: 160, height: 100), self.black)
                mask.mask = self.layer(CGRect(x: 0, y: 40, width: 160, height: 200), self.black)
                inner.mask = mask
                $0.addSublayer(inner)
            })
        }
        assertBlurred(image, 10.2)
        XCTAssertEqual(image.red(100, 70), 0, accuracy: 2)
        XCTAssertEqual(image.red(100, 150), 0, accuracy: 2)
        XCTAssertGreaterThan(image.red(100, 110), 240)
    }

    private var windows: [LoomHostWindow] = []

    override func tearDown() {
        for window in windows { window.close() }
        windows = []
        super.tearDown()
    }

    private func page(_ source: String) throws -> (scale: CGFloat, at: (_ x: Int, _ y: Int) -> UInt32) {
        let window = try LoomHostWindow(title: "Loom", size: CGSize(width: 300, height: 200), thread: Self.thread)
        windows.append(window)
        let document = try LoomCompiler.compile(source, trust: .app)
        window.contentView = LoomView(document: document, frame: CGRect(origin: .zero, size: window.contentSize), trust: .app)
        LoomTransaction.flush()
        try LoomCompositionThread.run(milliseconds: 60)
        LoomTransaction.flush()
        var pixels: [UInt32] = []
        for _ in 0..<3 { pixels = try VisualCapture.capture(window.native.root, 2000) }
        let scale = window.backingScaleFactor
        let width = Int((window.contentSize.width * scale).rounded())
        return (scale, { x, y in pixels.indices.contains(y * width + x) ? pixels[y * width + x] : 0 })
    }

    private func red(_ pixel: UInt32) -> Int { Int(pixel >> 16 & 0xFF) }
    private func blue(_ pixel: UInt32) -> Int { Int(pixel & 0xFF) }

    func testAMaskIsSharpOnAPage() throws {
        for mask in [#"path: "M0 100 L300 100", stroke: 40"#, #"path: "M0 80 L300 80 L300 120 L0 120 Z""#] {
            let (scale, at) = try page("""
            ZStack { VStack { }.frame(width: 300, height: 200).background("#FF0000").mask(\(mask)) }
                .frame(width: 300, height: 200).background("#0000FF")
            """)
            let x = Int(150 * scale)
            let top = Int((80 * scale).rounded()), bottom = Int((120 * scale).rounded())
            XCTAssertLessThan(red(at(x, top - 2)), 10, mask)
            XCTAssertGreaterThan(red(at(x, top + 1)), 245, mask)
            XCTAssertGreaterThan(red(at(x, bottom - 2)), 245, mask)
            XCTAssertLessThan(red(at(x, bottom + 1)), 10, mask)
            XCTAssertGreaterThan(red(at(Int(298 * scale), (top + bottom) / 2)), 245, mask)
        }
    }

    func testABlurOnAPageIsInPoints() throws {
        let (scale, at) = try page("""
        ZStack { VStack { }.frame(width: 100, height: 100).background("#FF0000").blur(12) }
            .frame(width: 300, height: 200).background("#0000FF")
        """)
        let y = Int(100 * scale)
        XCTAssertEqual(Double(red(at(Int(200 * scale), y))) / 255, 0.5, accuracy: 0.06)
        XCTAssertEqual(Double(red(at(Int(212 * scale), y))) / 255, 0.159, accuracy: 0.05)
        XCTAssertEqual(Double(red(at(Int(188 * scale), y))) / 255, 0.841, accuracy: 0.05)
        XCTAssertGreaterThan(blue(at(Int(250 * scale), y)), 245)
    }
}
