import CoreGraphics
import Testing
import UniformTypeIdentifiers
import IsletCore
import IsletHost
import IsletTestSupport

@Suite(.serialized)
@MainActor
struct NotchControllerTests {
    let expandDelay: Duration = .milliseconds(60)
    let collapseDelay: Duration = .milliseconds(120)
    let settle: Duration = .milliseconds(300)

    func makeController() -> NotchController {
        let controller = NotchController(settings: AppSettings())
        controller.animation.expandDelay = expandDelay
        controller.animation.collapseDelay = collapseDelay
        return controller
    }

    @Test func hoverExpandsAfterDelayAndLeavingCollapses() async throws {
        let controller = makeController()

        controller.isHovering = true
        #expect(!controller.isExpanded)
        try await Task.sleep(for: settle)
        #expect(controller.isExpanded)

        controller.isHovering = false
        #expect(controller.isExpanded)
        try await Task.sleep(for: settle)
        #expect(!controller.isExpanded)
    }

    @Test func briefHoverDoesNotExpand() async throws {
        let controller = makeController()

        controller.isHovering = true
        controller.isHovering = false
        try await Task.sleep(for: settle)

        #expect(!controller.isExpanded)
    }

    @Test func briefLeaveDoesNotCollapse() async throws {
        let controller = makeController()
        controller.expand()

        controller.isHovering = false
        controller.isHovering = true
        try await Task.sleep(for: settle)

        #expect(controller.isExpanded)
    }

    @Test func collapseWaitsLongerThanExpand() async throws {
        let controller = makeController()

        controller.isHovering = true
        try await waitUntil { controller.isExpanded }

        let leftAt = ContinuousClock.now
        controller.isHovering = false
        try await waitUntil { !controller.isExpanded }
        #expect(ContinuousClock.now - leftAt > expandDelay)
    }

    @Test func clickModeHoverOnlyHighlights() async throws {
        let controller = makeController()
        controller.settings.openTrigger = .click

        controller.isHovering = true
        #expect(controller.highlightsHoveredShape)
        try await Task.sleep(for: settle)
        #expect(!controller.isExpanded)
        #expect(controller.highlightsHoveredShape)

        controller.isHovering = false
        #expect(!controller.highlightsHoveredShape)
    }

    @Test func clickModeClickExpandsAndLeavingCollapsesAfterDelay() async throws {
        let controller = makeController()
        controller.settings.openTrigger = .click
        controller.isHovering = true

        controller.clicked()
        #expect(controller.isExpanded)
        #expect(!controller.highlightsHoveredShape)

        let leftAt = ContinuousClock.now
        controller.isHovering = false
        #expect(controller.isExpanded)
        try await waitUntil { !controller.isExpanded }
        #expect(ContinuousClock.now - leftAt >= collapseDelay)
    }

    @Test func clickModeFileDragStillExpands() async throws {
        let controller = makeController()
        controller.settings.openTrigger = .click

        controller.isDragTargeted = true
        #expect(controller.isExpanded)

        controller.isDragTargeted = false
        try await waitUntil { !controller.isExpanded }
    }

    @Test func hoverModeStillExpandsOnHoverWithoutHighlight() async throws {
        let controller = makeController()
        controller.settings.openTrigger = .hover

        controller.isHovering = true
        #expect(!controller.highlightsHoveredShape)
        try await waitUntil { controller.isExpanded }

        controller.isHovering = false
        try await waitUntil { !controller.isExpanded }
    }

    @Test func pinnedExpansionSurvivesThePointerBeingElsewhere() async throws {
        let controller = makeController()

        controller.expandPinned()
        #expect(controller.isExpanded)
        #expect(controller.isPinned)

        controller.isHovering = false
        try await Task.sleep(for: settle)
        #expect(controller.isExpanded)
        #expect(controller.isPinned)
    }

    @Test func enteringAndLeavingUnpinsAndCollapses() async throws {
        let controller = makeController()
        controller.expandPinned()

        controller.isHovering = true
        #expect(controller.isPinned)
        let leftAt = ContinuousClock.now
        controller.isHovering = false
        #expect(!controller.isPinned)
        #expect(controller.isExpanded)
        try await waitUntil { !controller.isExpanded }
        #expect(ContinuousClock.now - leftAt >= collapseDelay)
    }

    @Test func pinningWhileHoveringCountsAsEntered() async throws {
        let controller = makeController()
        controller.settings.openTrigger = .click
        controller.isHovering = true

        controller.expandPinned()
        controller.isHovering = false
        #expect(!controller.isPinned)
        try await waitUntil { !controller.isExpanded }
    }

    @Test func collapseClearsThePin() async throws {
        let controller = makeController()
        controller.expandPinned()

        controller.collapse()
        #expect(!controller.isExpanded)
        #expect(!controller.isPinned)

        controller.isHovering = true
        controller.isHovering = false
        try await Task.sleep(for: settle)
        #expect(!controller.isExpanded)
    }

    @Test func theNotchStaysOpenWhileTextIsEdited() async throws {
        let controller = makeController()
        controller.isHovering = true
        controller.expand()
        controller.isEditingText = true

        controller.isHovering = false
        try await Task.sleep(for: settle)
        #expect(controller.isExpanded)

        controller.isEditingText = false
        try await waitUntil { !controller.isExpanded }
    }

    @Test func losingTheKeyFocusClosesAPinnedNotchUnlessThePointerIsInside() async throws {
        let controller = makeController()
        controller.expandPinned()
        controller.isHovering = true
        controller.lostKeyFocus()
        try await Task.sleep(for: settle)
        #expect(controller.isExpanded)
        controller.collapse()
        controller.isHovering = false

        controller.expandPinned()
        controller.lostKeyFocus()
        try await waitUntil { !controller.isExpanded }
    }

    @Test func closingTheNotchUnderThePointerDoesNotOpenItAgain() async throws {
        let controller = makeController()
        controller.isHovering = true
        controller.expand()
        controller.isEditingText = true

        controller.collapse()
        controller.isEditingText = false
        controller.lostKeyFocus()
        try await Task.sleep(for: settle)
        #expect(!controller.isExpanded)
    }

    @Test func explicitCollapseCancelsPendingExpand() async throws {
        let controller = makeController()

        controller.isHovering = true
        controller.collapse()
        try await Task.sleep(for: settle)

        #expect(!controller.isExpanded)
    }

    @Test func dragTargetExpandsImmediatelyAndCollapsesAfterLeaving() async throws {
        let controller = makeController()

        controller.isDragTargeted = true
        #expect(controller.isExpanded)

        controller.isDragTargeted = false
        #expect(controller.isExpanded)
        try await Task.sleep(for: settle)
        #expect(!controller.isExpanded)
    }

    @Test func hoverKeepsNotchOpenAfterDragLeaves() async throws {
        let controller = makeController()
        controller.isHovering = true
        controller.isDragTargeted = true

        controller.isDragTargeted = false
        try await Task.sleep(for: settle)

        #expect(controller.isExpanded)
    }

    @Test func dragEndResyncsHoverFromPointerLocation() async throws {
        let controller = makeController()
        controller.isHovering = true
        controller.isDragTargeted = true

        controller.dragEnded(pointerInside: false)
        try await Task.sleep(for: settle)
        #expect(!controller.isHovering)
        #expect(!controller.isExpanded)

        controller.isDragTargeted = true
        controller.dragEnded(pointerInside: true)
        try await Task.sleep(for: settle)
        #expect(controller.isHovering)
        #expect(controller.isExpanded)
    }

    @Test func mirrorsRegistryPillIncludingPluginsRegisteredLater() async throws {
        let harness = Harness()
        let registry = harness.makeRegistry()
        let controller = makeController()
        controller.attach(registry)
        #expect(controller.pill == nil)

        let stub = try await harness.registerStub(in: registry)
        stub.context.pillStatus = PillStatus(text: "later", priority: .urgent)
        await Task.yield()
        #expect(controller.pill?.text == "later")

        await registry.setEnabled(false, for: "test.stub")
        await Task.yield()
        #expect(controller.pill == nil)
    }

    @Test func expandingShowsTheSelectedPluginsScreen() async throws {
        let harness = Harness()
        let registry = harness.makeRegistry()
        let controller = makeController()
        controller.attach(registry)
        let stub = try await harness.registerStub(in: registry)
        #expect(!stub.context.isScreenVisible)

        controller.expand()
        #expect(stub.context.isScreenVisible)
        controller.collapse()
        #expect(!stub.context.isScreenVisible)
    }

    @Test func pillFollowsSelectionSettingAndSelectedPlugin() async throws {
        let harness = Harness()
        let registry = harness.makeRegistry()
        let controller = makeController()
        controller.attach(registry)
        let stub = try await harness.registerStub(in: registry)
        let second = try await harness.registerSecond(in: registry)
        stub.context.pillStatus = PillStatus(text: "song", priority: .ambient)
        second.context.pillStatus = PillStatus(text: "working", priority: .info)
        await Task.yield()
        #expect(controller.pill?.text == "song")

        controller.expand()
        registry.select("test.second")
        await Task.yield()
        controller.collapse()
        await Task.yield()
        #expect(controller.pill?.text == "working")

        registry.select("test.stub")
        controller.settings.pillSelection = .mostImportant
        await Task.yield()
        #expect(controller.pill?.text == "working")
    }

    @Test func fallbackPillStaysAndExpandingOpensItsPlugin() async throws {
        let harness = Harness()
        let registry = harness.makeRegistry()
        let controller = makeController()
        controller.attach(registry)
        let stub = try await harness.registerStub(in: registry)
        let second = try await harness.registerSecond(in: registry)
        registry.select("test.second")
        stub.context.pillStatus = PillStatus(text: "song", priority: .ambient)
        await Task.yield()
        #expect(controller.pill?.text == "song")

        second.context.pillStatus = PillStatus(text: "working", priority: .info)
        await Task.yield()
        #expect(controller.pill?.text == "song")

        controller.expand()
        #expect(registry.selectedID == "test.stub")
        await Task.yield()
        controller.collapse()
        await Task.yield()
        #expect(controller.pill?.text == "song")

        stub.context.pillStatus = nil
        await Task.yield()
        #expect(controller.pill?.text == "working")
        controller.expand()
        #expect(registry.selectedID == "test.second")
    }

    @Test func mostImportantKeepsThePluginOpenedLastAmongEquallyImportantPills() async throws {
        let harness = Harness()
        let registry = harness.makeRegistry()
        let controller = makeController()
        controller.settings.pillSelection = .mostImportant
        controller.attach(registry)
        let stub = try await harness.registerStub(in: registry)
        let second = try await harness.registerSecond(in: registry)
        stub.context.pillStatus = PillStatus(text: "timer", priority: .info)
        second.context.pillStatus = PillStatus(text: "working", priority: .info)
        await Task.yield()
        #expect(controller.pill?.text == "working")

        controller.expand()
        #expect(registry.selectedID == "test.second")
        #expect(controller.navigate(.backward))
        controller.collapse()
        await Task.yield()
        #expect(controller.pill?.text == "timer")
    }

    @Test func secondPillSplitsOffOnlyWhileCollapsedWithoutAnAnnouncement() async throws {
        let harness = Harness()
        let registry = harness.makeRegistry()
        let controller = makeController()
        controller.announcementDuration = .milliseconds(150)
        controller.attach(registry)
        let stub = try await harness.registerStub(in: registry)
        let second = try await harness.registerSecond(in: registry)
        stub.context.pillStatus = PillStatus(text: "song", priority: .ambient)
        await Task.yield()
        #expect(controller.visibleSecondaryPills.isEmpty)

        second.context.pillStatus = PillStatus(text: "working", priority: .info)
        await Task.yield()
        #expect(controller.pill?.text == "song")
        #expect(controller.secondaryPills.first?.id == "test.second")
        #expect(controller.visibleSecondaryPills.first?.status.text == "working")

        controller.expand()
        #expect(controller.visibleSecondaryPills.isEmpty)
        controller.collapse()
        await Task.yield()
        #expect(controller.visibleSecondaryPills.first?.status.text == "working")

        second.context.announce(PillAnnouncement(text: "Agent finished"))
        await Task.yield()
        #expect(controller.visibleSecondaryPills.isEmpty)
        try await waitUntil { controller.announcement == nil }
        #expect(controller.visibleSecondaryPills.first?.status.text == "working")

        controller.settings.pillSplit = .off
        #expect(controller.visibleSecondaryPills.isEmpty)
        controller.settings.pillSplit = .left
        #expect(controller.visibleSecondaryPills.first?.status.text == "working")

        stub.context.pillStatus = nil
        await Task.yield()
        #expect(controller.pill?.text == "working")
        #expect(controller.visibleSecondaryPills.isEmpty)
    }

    @Test func clickingTheSecondPillOpensItsPluginPinned() async throws {
        let harness = Harness()
        let registry = harness.makeRegistry()
        let controller = NotchController(settings: AppSettings())
        controller.attach(registry)
        let stub = try await harness.registerStub(in: registry)
        let second = try await harness.registerSecond(in: registry)
        stub.context.contentSize = CGSize(width: 300, height: 100)
        second.context.contentSize = CGSize(width: 300, height: 100)
        stub.context.pillStatus = PillStatus(text: "music", priority: .ambient)
        second.context.pillStatus = PillStatus(text: "working", priority: .info)
        await Task.yield()
        #expect(controller.visibleSecondaryPills.first?.status.text == "working")

        controller.expand()
        #expect(registry.selectedID == "test.stub")
        #expect(controller.hoverHoldSize == nil)
        #expect(!controller.isPinned)
        controller.collapse()
        await Task.yield()

        let circles = CGSize(width: 600, height: 32)
        controller.openSecondaryPill("test.second", holdingHoverRegion: circles)
        #expect(controller.isExpanded)
        #expect(controller.isPinned)
        #expect(registry.selectedID == "test.second")
        #expect(controller.hoverHoldSize == nil)
        #expect(controller.secondaryPillHoldSize == circles)

        controller.collapse()
        #expect(controller.secondaryPillHoldSize == nil)
        stub.context.pillStatus = nil
        await Task.yield()
        #expect(controller.visibleSecondaryPills.isEmpty)
        controller.openSecondaryPill("test.stub", holdingHoverRegion: circles)
        #expect(!controller.isExpanded)
    }

    @Test func anAttentionPillSwapsPlacesWithTheMainPill() async throws {
        let harness = Harness()
        let registry = harness.makeRegistry()
        let controller = NotchController(settings: AppSettings())
        controller.attach(registry)
        let stub = try await harness.registerStub(in: registry)
        let second = try await harness.registerSecond(in: registry)
        stub.context.pillStatus = PillStatus(text: "music", priority: .ambient)
        second.context.pillStatus = PillStatus(text: "working", priority: .info)
        await Task.yield()
        #expect(controller.pillOwnerID == "test.stub")
        #expect(controller.secondaryPills.first?.id == "test.second")

        second.context.pillStatus = PillStatus(text: "needs you", priority: .attention)
        await Task.yield()
        #expect(controller.pillOwnerID == "test.second")
        #expect(controller.secondaryPills.first?.id == "test.stub")
        #expect(controller.visibleSecondaryPills.first?.status.text == "music")
    }

    @Test func upToThreeOtherPillsSplitOffMostImportantFirst() async throws {
        let harness = Harness()
        let registry = harness.makeRegistry()
        let controller = NotchController(settings: AppSettings())
        controller.attach(registry)
        let stub = try await harness.registerStub(in: registry)
        stub.context.pillStatus = PillStatus(text: "main", priority: .ambient)
        var others: [StubPlugin] = []
        for index in 1...4 {
            try await registry.register(manifest: PluginManifest(id: "test.other\(index)", displayName: "Other", systemImage: "square")) { context in
                let plugin = StubPlugin(context: context)
                others.append(plugin)
                return plugin
            }
        }
        for (index, other) in others.enumerated() {
            other.context.pillStatus = PillStatus(text: "other \(index + 1)", priority: index == 2 ? .info : .ambient)
        }
        await Task.yield()

        #expect(controller.pillOwnerID == "test.stub")
        #expect(controller.visibleSecondaryPills.map(\.id) == ["test.other3", "test.other4", "test.other2"])
    }

    @Test func openingAnotherPluginKeepsTheOrderOfTheCircles() async throws {
        let harness = Harness()
        let registry = harness.makeRegistry()
        let controller = makeController()
        controller.settings.pillSelection = .mostImportant
        controller.attach(registry)
        let stub = try await harness.registerStub(in: registry)
        let second = try await harness.registerSecond(in: registry)
        var third: StubPlugin?
        try await registry.register(manifest: PluginManifest(id: "test.third", displayName: "Third", systemImage: "square")) { context in
            let plugin = StubPlugin(context: context)
            third = plugin
            return plugin
        }
        for plugin in [stub, second, try #require(third)] {
            plugin.context.pillStatus = PillStatus(text: "working", priority: .info)
        }
        await Task.yield()
        #expect(registry.selectedID == "test.stub")
        #expect(controller.pillOwnerID == "test.third")
        #expect(controller.secondaryPills.map(\.id) == ["test.second", "test.stub"])

        controller.expand()
        await Task.yield()
        controller.collapse()
        await Task.yield()
        #expect(controller.pillOwnerID == "test.third")
        #expect(controller.secondaryPills.map(\.id) == ["test.second", "test.stub"])
    }

    @Test func expandingWithoutAPillKeepsTheSelection() async throws {
        let harness = Harness()
        let registry = harness.makeRegistry()
        let controller = makeController()
        controller.attach(registry)
        try await harness.registerStub(in: registry)
        try await harness.registerSecond(in: registry)
        registry.select("test.second")
        await Task.yield()

        controller.expand()
        #expect(registry.selectedID == "test.second")
    }

    @Test func attentionPillOpensItsPluginOnExpand() async throws {
        let harness = Harness()
        let registry = harness.makeRegistry()
        let controller = makeController()
        controller.attach(registry)
        let stub = try await harness.registerStub(in: registry)
        let second = try await harness.registerSecond(in: registry)
        stub.context.pillStatus = PillStatus(text: "song", priority: .ambient)
        second.context.pillStatus = PillStatus(text: "approve?", priority: .attention)
        await Task.yield()
        #expect(controller.pill?.text == "approve?")

        controller.expand()
        #expect(registry.selectedID == "test.second")
    }

    @Test func openingWhileAnAnnouncementShowsOpensThePluginThatMadeIt() async throws {
        let harness = Harness()
        let registry = harness.makeRegistry()
        let controller = makeController()
        controller.attach(registry)
        let stub = try await harness.registerStub(in: registry)
        let second = try await harness.registerSecond(in: registry)
        stub.context.pillStatus = PillStatus(text: "song", priority: .ambient)
        second.context.announce(PillAnnouncement(text: "Agent finished"))
        await Task.yield()
        #expect(controller.pill?.text == "song")
        #expect(controller.announcement?.text == "Agent finished")

        controller.expand()
        #expect(registry.selectedID == "test.second")
        #expect(controller.announcement == nil)

        controller.collapse()
        await Task.yield()
        controller.expand()
        #expect(registry.selectedID == "test.stub")
    }

    @Test func announcementsAreShownOnOneLine() async throws {
        let harness = Harness()
        let registry = harness.makeRegistry()
        let controller = makeController()
        controller.attach(registry)
        let stub = try await harness.registerStub(in: registry)
        stub.context.announce(PillAnnouncement(text: "Wants to $ cat <<'EOF'\n  hello\nEOF"))
        await Task.yield()
        #expect(controller.announcement?.text == "Wants to $ cat <<'EOF' hello EOF")
    }

    @Test func openingKeepsToThePillWhenTurnedOffOrWhenThePillIsMoreImportant() async throws {
        let harness = Harness()
        let registry = harness.makeRegistry()
        let controller = makeController()
        controller.settings.opensAnnouncingPlugin = false
        controller.attach(registry)
        let stub = try await harness.registerStub(in: registry)
        let second = try await harness.registerSecond(in: registry)
        stub.context.pillStatus = PillStatus(text: "song", priority: .ambient)
        second.context.announce(PillAnnouncement(text: "Agent finished"))
        await Task.yield()
        controller.expand()
        #expect(registry.selectedID == "test.stub")

        controller.collapse()
        controller.settings.opensAnnouncingPlugin = true
        stub.context.pillStatus = PillStatus(text: "approve?", priority: .attention)
        second.context.announce(PillAnnouncement(text: "Download finished"))
        await Task.yield()
        #expect(controller.announcement?.text == "Download finished")
        controller.expand()
        #expect(registry.selectedID == "test.stub")
    }

    @Test func showsNewAnnouncementsBrieflyWhileCollapsed() async throws {
        let harness = Harness()
        let registry = harness.makeRegistry()
        let controller = makeController()
        controller.announcementDuration = .milliseconds(150)
        controller.attach(registry)
        let stub = try await harness.registerStub(in: registry)

        let first = PillAnnouncement(text: "Build finished")
        stub.context.announce(first)
        await Task.yield()
        #expect(controller.announcement == first)

        try await Task.sleep(for: settle)
        #expect(controller.announcement == nil)

        stub.context.pillStatus = PillStatus(text: "unrelated change")
        await Task.yield()
        #expect(controller.announcement == nil)

        let second = PillAnnouncement(text: "Needs you")
        stub.context.announce(second)
        await Task.yield()
        #expect(controller.announcement == second)
        controller.expand()
        #expect(controller.announcement == nil)

        stub.context.announce(PillAnnouncement(text: "While open"))
        await Task.yield()
        #expect(controller.announcement == nil)
        controller.collapse()
        await Task.yield()
        #expect(controller.announcement == nil)
    }

    @Test func notchesCreatedLaterDoNotReplayEarlierAnnouncements() async throws {
        let harness = Harness()
        let registry = harness.makeRegistry()
        let first = makeController()
        first.announcementDuration = .milliseconds(50)
        first.attach(registry)
        let stub = try await harness.registerStub(in: registry)
        stub.context.announce(PillAnnouncement(text: "Build finished"))
        await Task.yield()
        #expect(first.announcement != nil)

        let second = makeController()
        second.attach(registry)
        #expect(second.announcement == nil)

        let next = PillAnnouncement(text: "Needs you")
        stub.context.announce(next)
        await Task.yield()
        #expect(second.announcement == next)
    }

    @Test func hidesTheShapeOnlyWhileIdleAndNotAlwaysDrawn() async throws {
        let harness = Harness()
        let registry = harness.makeRegistry()
        let controller = makeController()
        controller.update(geometry: NotchGeometry(screenFrame: CGRect(x: 0, y: 0, width: 1512, height: 982), notchSize: CGSize(width: 200, height: 32), hasHardwareNotch: true))
        controller.attach(registry)
        let stub = try await harness.registerStub(in: registry)
        #expect(controller.hidesIdleShape)

        controller.settings.drawsIdleNotchShape = true
        #expect(!controller.hidesIdleShape)
        controller.settings.drawsIdleNotchShape = false
        #expect(controller.hidesIdleShape)

        stub.context.pillStatus = PillStatus(text: "song")
        await Task.yield()
        #expect(!controller.hidesIdleShape)

        stub.context.pillStatus = nil
        await Task.yield()
        #expect(controller.hidesIdleShape)
        controller.expand()
        #expect(!controller.hidesIdleShape)
    }

    @Test func drawsTheIdleShapeOnScreensWithoutANotch() async throws {
        let harness = Harness()
        let registry = harness.makeRegistry()
        let controller = makeController()
        controller.update(geometry: NotchGeometry(screenFrame: CGRect(x: 0, y: 0, width: 2560, height: 1440), notchSize: CGSize(width: 200, height: 24), hasHardwareNotch: false))
        controller.attach(registry)
        _ = try await harness.registerStub(in: registry)
        #expect(!controller.hidesIdleShape)
    }

    @Test func lessImportantAnnouncementsWaitForMoreImportantOnes() async throws {
        let harness = Harness()
        let registry = harness.makeRegistry()
        let controller = makeController()
        controller.announcementDuration = .milliseconds(150)
        controller.attach(registry)
        let stub = try await harness.registerStub(in: registry)

        let urgent = PillAnnouncement(text: "Needs you", priority: .attention)
        stub.context.announce(urgent)
        await Task.yield()
        stub.context.announce(PillAnnouncement(text: "Finished"))
        await Task.yield()
        #expect(controller.announcement == urgent)

        try await Task.sleep(for: settle)
        let later = PillAnnouncement(text: "Finished later")
        stub.context.announce(later)
        await Task.yield()
        #expect(controller.announcement == later)
    }

    @Test func announcementsFromDisabledPluginsAreDropped() async throws {
        let harness = Harness()
        let registry = harness.makeRegistry()
        let controller = makeController()
        controller.attach(registry)
        let stub = try await harness.registerStub(in: registry)

        await registry.setEnabled(false, for: "test.stub")
        stub.context.announce(PillAnnouncement(text: "While disabled"))
        await registry.setEnabled(true, for: "test.stub")
        await Task.yield()
        #expect(controller.announcement == nil)
        #expect(registry.announcements.isEmpty)
    }

    @Test func mirrorsSelectedPluginContentSize() async throws {
        let harness = Harness()
        let registry = harness.makeRegistry()
        let controller = makeController()
        controller.attach(registry)
        let stub = try await harness.registerStub(in: registry)
        try await harness.registerSecond(in: registry)
        #expect(controller.contentSize == nil)
        #expect(controller.expandedShapeSize == controller.geometry.expandedShapeSize())

        stub.context.contentSize = CGSize(width: 400, height: 100)
        await Task.yield()
        #expect(controller.contentSize == CGSize(width: 400, height: 100))
        #expect(controller.expandedShapeSize.width == 400)

        registry.select("test.second")
        await Task.yield()
        #expect(controller.contentSize == nil)

        registry.select("test.stub")
        await Task.yield()
        #expect(controller.contentSize == CGSize(width: 400, height: 100))

        await registry.setEnabled(false, for: "test.stub")
        await Task.yield()
        #expect(controller.contentSize == nil)
    }

    @Test func keepsPreviousHoverRegionWhenShapeShrinksAwayFromPointer() async throws {
        let harness = Harness()
        let registry = harness.makeRegistry()
        let pointer = PointerLocation(CGPoint(x: 10_000, y: 10_000))
        let controller = NotchController(settings: AppSettings()) { pointer.value }
        controller.attach(registry)
        let stub = try await harness.registerStub(in: registry)
        let second = try await harness.registerSecond(in: registry)
        stub.context.contentSize = CGSize(width: 800, height: 400)
        second.context.contentSize = CGSize(width: 300, height: 100)
        await Task.yield()
        let largeSize = controller.geometry.expandedShapeSize(for: CGSize(width: 800, height: 400))
        let smallSize = controller.geometry.expandedShapeSize(for: CGSize(width: 300, height: 100))

        registry.select("test.second")
        await Task.yield()
        #expect(controller.hoverHoldSize == nil)
        #expect(controller.expandedHoverSize == smallSize)

        registry.select("test.stub")
        await Task.yield()
        controller.expand()
        controller.isHovering = true
        registry.select("test.second")
        await Task.yield()
        #expect(controller.hoverHoldSize == largeSize)
        #expect(controller.expandedHoverSize == largeSize)

        second.context.contentSize = CGSize(width: 900, height: 100)
        await Task.yield()
        #expect(controller.expandedHoverSize == CGSize(width: 900, height: largeSize.height))

        controller.pointerEnteredShape()
        #expect(controller.hoverHoldSize != nil)

        pointer.value = CGPoint(x: 0, y: -10)
        controller.pointerEnteredShape()
        #expect(controller.hoverHoldSize == nil)

        registry.select("test.stub")
        await Task.yield()
        second.context.contentSize = CGSize(width: 300, height: 100)
        registry.select("test.second")
        await Task.yield()
        #expect(controller.hoverHoldSize == nil)

        pointer.value = CGPoint(x: 10_000, y: 10_000)
        registry.select("test.stub")
        await Task.yield()
        registry.select("test.second")
        await Task.yield()
        #expect(controller.hoverHoldSize == largeSize)
        controller.collapse()
        #expect(controller.hoverHoldSize == nil)
    }

    @Test func pinnedNotchDoesNotHoldTheHoverRegionWithoutThePointer() async throws {
        let harness = Harness()
        let registry = harness.makeRegistry()
        let controller = NotchController(settings: AppSettings()) { CGPoint(x: 10_000, y: 10_000) }
        controller.attach(registry)
        let stub = try await harness.registerStub(in: registry)
        let second = try await harness.registerSecond(in: registry)
        stub.context.contentSize = CGSize(width: 800, height: 400)
        second.context.contentSize = CGSize(width: 300, height: 100)
        await Task.yield()

        controller.expandPinned()
        registry.select("test.second")
        await Task.yield()
        #expect(controller.hoverHoldSize == nil)
    }

    @Test func navigateOnlySwitchesPluginsWhileExpanded() async throws {
        let harness = Harness()
        let registry = harness.makeRegistry()
        let controller = makeController()
        controller.expand()
        #expect(!controller.navigate(.forward))
        controller.collapse()
        controller.attach(registry)
        try await harness.registerStub(in: registry)
        try await harness.registerSecond(in: registry)

        #expect(!controller.navigate(.forward))
        #expect(registry.selectedID == "test.stub")

        controller.expand()
        #expect(controller.navigate(.forward))
        #expect(registry.selectedID == "test.second")
        #expect(!controller.navigate(.forward))
    }

    @Test func acceptsDragOnlyWhileAnEnabledPluginTakesItsTypes() async throws {
        let harness = Harness()
        let registry = harness.makeRegistry()
        let controller = makeController()
        controller.attach(registry)
        try await harness.registerStub(in: registry)
        #expect(!controller.acceptsDrag(of: [.fileURL]))

        try await harness.registerSecond(in: registry) { $0.acceptedDropTypes = [.fileURL] }
        #expect(controller.acceptsDrag(of: [.fileURL]))
        #expect(!controller.acceptsDrag(of: [.plainText]))

        await registry.setEnabled(false, for: "test.second")
        #expect(!controller.acceptsDrag(of: [.fileURL]))
    }

    @Test func dragSwitchesToFirstDropAcceptingPluginUnlessDisabled() async throws {
        let harness = Harness()
        let registry = harness.makeRegistry()
        let controller = makeController()
        controller.attach(registry)
        let stub = try await harness.registerStub(in: registry)
        try await harness.registerSecond(in: registry) { $0.acceptedDropTypes = [.fileURL] }
        #expect(registry.selectedID == "test.stub")

        controller.draggedTypes = [.plainText]
        controller.isDragTargeted = true
        #expect(registry.selectedID == "test.stub")

        controller.isDragTargeted = false
        controller.draggedTypes = [.fileURL]
        controller.isDragTargeted = true
        #expect(registry.selectedID == "test.second")

        controller.isDragTargeted = false
        controller.collapse()
        registry.select("test.stub")
        stub.context.pillStatus = PillStatus(text: "song", priority: .ambient)
        await Task.yield()
        controller.isDragTargeted = true
        #expect(registry.selectedID == "test.second")

        controller.isDragTargeted = false
        registry.select("test.stub")
        controller.switchesToDropTargetOnDrag = false
        controller.isDragTargeted = true
        #expect(registry.selectedID == "test.stub")
    }
}

@MainActor
private final class PointerLocation {
    var value: CGPoint

    init(_ value: CGPoint) {
        self.value = value
    }
}
