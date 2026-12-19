import CoreGraphics
import Testing
import IsletCore
import IsletHost

struct NotchGeometryTests {
    let screen = CGRect(x: 0, y: 0, width: 1512, height: 982)

    @Test func panelIsCenteredAtTopOfScreenAndCoversExpandedSizePlusMargin() {
        let geometry = NotchGeometry(screenFrame: screen, notchSize: CGSize(width: 196, height: 32), hasHardwareNotch: true)

        #expect(geometry.panelFrame.midX == screen.midX)
        #expect(geometry.panelFrame.maxY == screen.maxY)
        #expect(geometry.expandedShapeSize() == CGSize(width: 520, height: 252))
        #expect(geometry.panelSize == CGSize(width: 1080, height: 583))
        #expect(geometry.panelFrame.contains(geometry.expandedShapeFrame(for: geometry.largestContentSize)))
    }

    @Test func contentSizeIsClampedBetweenMinimumAndScreenBounds() {
        let geometry = NotchGeometry(screenFrame: screen, notchSize: CGSize(width: 196, height: 32), hasHardwareNotch: true)

        #expect(geometry.contentSize(for: nil) == NotchGeometry.defaultContentSize)
        #expect(geometry.contentSize(for: CGSize(width: 10, height: 10)) == CGSize(width: 356, height: NotchGeometry.minContentSize.height))
        #expect(geometry.navigationSideWidth(for: CGSize(width: 10, height: 10)) == NotchGeometry.navigationSideMinWidth)
        #expect(geometry.navigationSideWidth(for: CGSize(width: 520, height: 100)) == 162)
        #expect(geometry.contentSize(for: CGSize(width: 5000, height: 5000)) == CGSize(width: 960, height: 491))
        #expect(geometry.contentSize(for: CGSize(width: CGFloat.nan, height: 100)) == NotchGeometry.defaultContentSize)
        #expect(geometry.contentSize(for: CGSize(width: CGFloat.infinity, height: -5)) == NotchGeometry.defaultContentSize)
        #expect(geometry.expandedShapeSize(for: CGSize(width: 400, height: 100)) == CGSize(width: 400, height: 132))
        #expect(geometry.expandedShapeFrame(for: CGSize(width: 400, height: 100)).midX == screen.midX)
    }

    @Test func narrowContentKeepsNavigationRoomBesideWideNotch() {
        let geometry = NotchGeometry(screenFrame: screen, notchSize: CGSize(width: 800, height: 32), hasHardwareNotch: true)
        #expect(geometry.expandedShapeSize(for: CGSize(width: 300, height: 100)).width == 960)
        #expect(geometry.navigationSideWidth(for: CGSize(width: 300, height: 100)) == NotchGeometry.navigationSideMinWidth)
    }

    @Test func smallScreensStillAllowMinimumContentAndShrinkThePanel() {
        let small = NotchGeometry(screenFrame: CGRect(x: 0, y: 0, width: 300, height: 200), notchSize: CGSize(width: 200, height: 24), hasHardwareNotch: false)
        #expect(small.largestContentSize == CGSize(width: NotchGeometry.minContentSize.width, height: 100))
        #expect(small.contentSize(for: CGSize(width: 10, height: 10)).width == NotchGeometry.minContentSize.width)

        let laptop = NotchGeometry(screenFrame: CGRect(x: 0, y: 0, width: 1024, height: 640), notchSize: CGSize(width: 200, height: 24), hasHardwareNotch: false)
        #expect(laptop.largestContentSize == CGSize(width: 904, height: 320))
        #expect(laptop.panelSize.width == 904 + 2 * NotchGeometry.overshootMargin)
    }

    @Test func contentScaleEnlargesRequestedSizeButNotTheLimits() {
        let geometry = NotchGeometry(screenFrame: screen, notchSize: CGSize(width: 196, height: 32), hasHardwareNotch: true, contentScale: 1.4)

        #expect(geometry.contentSize(for: nil) == CGSize(width: 728, height: 308))
        #expect(geometry.contentSize(for: CGSize(width: 800, height: 400)) == CGSize(width: 960, height: 491))
        #expect(geometry.contentSize(for: CGSize(width: 10, height: 10)) == CGSize(width: 356, height: NotchGeometry.minContentSize.height))
        #expect(geometry.largestContentSize == geometry.scaled(by: 1).largestContentSize)
        #expect(geometry.panelSize == geometry.scaled(by: 1).panelSize)
    }

    @Test func largestContentSizeFallsBackToMaximumWithoutScreen() {
        #expect(NotchGeometry.placeholder.largestContentSize == NotchGeometry.maxContentSize)
    }

    @Test func pillShapeFitsTextAndKeepsNotchInPlace() {
        let geometry = NotchGeometry(screenFrame: screen, notchSize: CGSize(width: 196, height: 32), hasHardwareNotch: true)
        let short = PillStatus(text: "Hi")
        let long = PillStatus(text: String(repeating: "Playing a very long track title ", count: 4))
        let leading = NotchGeometry.pillLeadingWidth

        let shortTrailing = geometry.pillTrailingWidth(for: short.text)
        #expect(shortTrailing > 2 * NotchGeometry.pillTextPadding)
        #expect(shortTrailing < 60)
        #expect(geometry.pillTrailingWidth(for: long.text) == geometry.navigationSideWidth())

        for pill in [short, long] {
            let size = geometry.pillShapeSize(for: pill)
            let offset = geometry.pillShapeOffset(for: pill)
            #expect(size.height == 32)
            #expect(size.width + 2 * abs(offset) <= geometry.panelSize.width)
            let shapeMinX = geometry.panelFrame.midX - size.width / 2 + offset
            #expect(shapeMinX + leading == screen.midX - 196 / 2)
        }
    }

    @Test func secondaryPillSitsBesideThePillInsideThePanel() {
        let geometry = NotchGeometry(screenFrame: screen, notchSize: CGSize(width: 196, height: 32), hasHardwareNotch: true)

        for pill in [PillStatus(text: "Hi"), PillStatus(text: String(repeating: "Playing a very long track title ", count: 4))] {
            let size = geometry.pillShapeSize(for: pill)
            let pillMidX = geometry.panelFrame.midX + geometry.pillShapeOffset(for: pill)
            let trailing = geometry.secondaryPillFrame(besides: pill, on: .trailing)
            let leading = geometry.secondaryPillFrame(besides: pill, on: .leading)
            #expect(trailing.minX == pillMidX + size.width / 2 + NotchGeometry.secondaryPillGap)
            #expect(leading.maxX == pillMidX - size.width / 2 - NotchGeometry.secondaryPillGap)
            for frame in [trailing, leading] {
                #expect(frame.size == CGSize(width: 24, height: 24))
                #expect(frame.midY == screen.maxY - 16)
                #expect(geometry.panelFrame.contains(frame))
            }
        }
    }

    @Test func pillStaysInsidePanelForVeryWideNotch() {
        let geometry = NotchGeometry(screenFrame: screen, notchSize: CGSize(width: 800, height: 32), hasHardwareNotch: true)
        let pill = PillStatus(text: String(repeating: "wide ", count: 20))

        let size = geometry.pillShapeSize(for: pill)
        let offset = geometry.pillShapeOffset(for: pill)

        #expect(size.width + 2 * abs(offset) <= geometry.panelSize.width)
        #expect(geometry.pillTrailingWidth(for: pill.text) < NotchGeometry.pillTrailingMaxWidth)
    }

    @Test func pillNeverExtendsBeyondTheExpandedNotchOfTheCurrentPlugin() {
        let geometry = NotchGeometry(screenFrame: screen, notchSize: CGSize(width: 196, height: 32), hasHardwareNotch: true)
        let pill = PillStatus(text: String(repeating: "Playing a very long track title ", count: 4))
        let narrow = CGSize(width: 240, height: 100)

        let size = geometry.pillShapeSize(for: pill, contentSize: narrow)
        let offset = geometry.pillShapeOffset(for: pill, contentSize: narrow)
        let expanded = geometry.expandedShapeFrame(for: narrow)
        let pillFrame = CGRect(x: geometry.panelFrame.midX - size.width / 2 + offset, y: 0, width: size.width, height: size.height)
        #expect(pillFrame.minX >= expanded.minX)
        #expect(pillFrame.maxX <= expanded.maxX)
        #expect(geometry.pillTrailingWidth(for: pill.text, contentSize: narrow) == geometry.navigationSideWidth(for: narrow))
        #expect(geometry.pillTrailingWidth(for: pill.text, contentSize: CGSize(width: 900, height: 100)) == NotchGeometry.pillTrailingMaxWidth)
    }

    @Test func expandedShapeFrameIsCenteredAtTopInScreenCoordinates() {
        let external = CGRect(x: 1512, y: 200, width: 2560, height: 1440)
        let geometry = NotchGeometry(screenFrame: external, notchSize: CGSize(width: 200, height: 24), hasHardwareNotch: false)

        #expect(geometry.expandedShapeFrame().midX == external.midX)
        #expect(geometry.expandedShapeFrame().maxY == external.maxY)
        #expect(geometry.expandedShapeFrame().size == geometry.expandedShapeSize())
        #expect(geometry.panelFrame.contains(geometry.expandedShapeFrame()))
    }

    @Test func expandedShapeNeverNarrowerThanNotch() {
        let geometry = NotchGeometry(screenFrame: screen, notchSize: CGSize(width: 800, height: 32), hasHardwareNotch: true)

        #expect(geometry.expandedShapeSize().width >= 800 + 2 * NotchGeometry.navigationSideMinWidth)
    }

    @Test func secondaryScreenOffsetIsRespected() {
        let external = CGRect(x: 1512, y: 200, width: 2560, height: 1440)
        let geometry = NotchGeometry(screenFrame: external, notchSize: CGSize(width: 200, height: 24), hasHardwareNotch: false)

        #expect(geometry.panelFrame.midX == external.midX)
        #expect(geometry.panelFrame.maxY == external.maxY)
    }

    @Test func detectsHardwareNotchFromScreenMetrics() {
        let geometry = NotchGeometry(
            screenFrame: screen,
            visibleFrame: CGRect(x: 0, y: 0, width: 1512, height: 944),
            safeAreaTop: 38,
            auxiliaryTopLeftArea: CGRect(x: 0, y: 944, width: 658, height: 38),
            auxiliaryTopRightArea: CGRect(x: 854, y: 944, width: 658, height: 38)
        )

        #expect(geometry.hasHardwareNotch)
        #expect(geometry.notchSize == CGSize(width: 196, height: 38))
    }

    @Test func fallsBackToMenuBarHeightWithoutNotch() {
        let external = CGRect(x: 0, y: 0, width: 3440, height: 1440)
        let geometry = NotchGeometry(
            screenFrame: external,
            visibleFrame: CGRect(x: 0, y: 80, width: 3440, height: 1335),
            safeAreaTop: 0,
            auxiliaryTopLeftArea: nil,
            auxiliaryTopRightArea: nil
        )

        #expect(!geometry.hasHardwareNotch)
        #expect(geometry.notchSize == CGSize(width: NotchGeometry.fallbackNotchWidth, height: 25))
    }

    @Test func fallsBackToDefaultHeightWhenMenuBarIsHidden() {
        let geometry = NotchGeometry(
            screenFrame: screen,
            visibleFrame: screen,
            safeAreaTop: 0,
            auxiliaryTopLeftArea: nil,
            auxiliaryTopRightArea: nil
        )

        #expect(geometry.notchSize.height == NotchGeometry.fallbackMenuBarHeight)
    }

    @Test func ringPillUsesSymmetricSlots() {
        let geometry = NotchGeometry.placeholder
        let ring = PillStatus.Ring(segments: [.init(value: 1, tint: .init(red: 1, green: 0, blue: 0))])
        let pill = PillStatus(text: String(repeating: "wide ", count: 20), ring: ring)

        #expect(geometry.pillTrailingWidth(for: pill) == NotchGeometry.pillLeadingWidth)
        #expect(geometry.pillShapeOffset(for: pill) == 0)
    }

    @Test func announcementsGrowBelowThePillToFitTheirText() {
        let geometry = NotchGeometry(screenFrame: screen, notchSize: CGSize(width: 180, height: 32), hasHardwareNotch: true)
        let pill = PillStatus(text: "x", ring: PillStatus.Ring(segments: []))
        let pillWidth = geometry.pillShapeSize(for: pill).width

        let short = geometry.announcementShapeSize(for: PillAnnouncement(text: "Done"), pill: pill)
        #expect(short == CGSize(width: pillWidth, height: 32 + NotchGeometry.announcementHeight))

        let long = geometry.announcementShapeSize(for: PillAnnouncement(text: String(repeating: "much longer text ", count: 3), systemImage: "checkmark"), pill: pill)
        #expect(long.width > pillWidth)
        #expect(long.width <= geometry.largestExpandedShapeSize.width)

        let huge = geometry.announcementShapeSize(for: PillAnnouncement(text: String(repeating: "x", count: 2000)), pill: nil)
        #expect(huge.width == max(geometry.notchSize.width, geometry.largestExpandedShapeSize.width))

        let asymmetric = PillStatus(text: "a fairly long status text")
        let offset = geometry.pillShapeOffset(for: asymmetric)
        #expect(geometry.announcementShapeSize(for: PillAnnouncement(text: "a"), pill: asymmetric).width == geometry.pillShapeSize(for: asymmetric).width + 2 * offset)
    }

    @Test func artworkPillUsesSymmetricSlots() {
        let geometry = NotchGeometry.placeholder
        let artwork = CGContext(data: nil, width: 4, height: 4, bitsPerComponent: 8, bytesPerRow: 16, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!.makeImage()!
        let pill = PillStatus(text: String(repeating: "wide ", count: 20), artwork: artwork)

        #expect(geometry.pillTrailingWidth(for: pill) == NotchGeometry.pillLeadingWidth)
        #expect(geometry.pillShapeOffset(for: pill) == 0)
        #expect(geometry.pillShapeSize(for: pill).width == geometry.notchSize.width + 2 * NotchGeometry.pillLeadingWidth)
    }
}
