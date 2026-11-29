//
//  LibraryGridLayoutMetricsTests.swift
//  EpubToMp3Tests
//
//  Pure column-math coverage for the library grid layout helpers shared by
//  the remaining grid renderers.
//

import XCTest
#if os(iOS)
import UIKit
#endif
#if os(macOS)
import AppKit
#endif
@testable import EpubToMp3

final class LibraryGridLayoutMetricsTests: XCTestCase {
    func testAccessibilityTextUsesOneFullWidthColumn() {
        let metrics = LibraryGridLayoutMetrics()
        for width: CGFloat in [320, 390, 844] {
            XCTAssertEqual(metrics.columnCount(forWidth: width, accessibilityText: true), 1)
            XCTAssertEqual(metrics.tileWidth(forWidth: width, columns: 1), width - 40)
        }
    }

    func testPhoneTileReservesSpaceForCoverAndMetadata() {
        let metrics = LibraryGridLayoutMetrics()
        let columns = metrics.columnCount(forWidth: 390)
        let height = metrics.tileWidth(forWidth: 390, columns: columns) * 1.5 + 70

        XCTAssertGreaterThan(height, 300)
    }

    func testDefaultDensityFitsWithoutExceedingTheRequestedCount() {
        let metrics = LibraryGridLayoutMetrics()
        for width: CGFloat in [320, 390, 768, 1024, 1440] {
            XCTAssertEqual(metrics.columnCount(forWidth: width), 2)
        }
        XCTAssertEqual(metrics.columnCount(forWidth: 100), 1)
    }

    func testUnavailableWidthUsesOneColumnWithoutInvalidArithmetic() {
        let metrics = LibraryGridLayoutMetrics()
        XCTAssertEqual(metrics.columnCount(forWidth: 0), 1)
        XCTAssertEqual(metrics.columnCount(forWidth: -100), 1)
    }

    /// IPHONE-LIBRARY-COLUMNS: choosing 3 or 4 columns on a phone must render 3 or 4 columns, not silently stay at 2.
    func testPhoneRendersTheRequestedThreeAndFourColumns() {
        for requested in [1, 2, 3, 4] {
            let metrics = LibraryGridLayoutMetrics(requestedColumns: requested)
            XCTAssertEqual(metrics.columnCount(forWidth: 390), requested, "requested \(requested) on a 390 pt phone")
        }
        let four = LibraryGridLayoutMetrics(requestedColumns: 4)
        XCTAssertGreaterThanOrEqual(four.tileWidth(forWidth: 390, columns: 4), four.minimumTileWidth)
    }

    func testRequestedColumnsReturnAfterNarrowingAndAccessibilityConstraints() {
        let metrics = LibraryGridLayoutMetrics(requestedColumns: 6)
        XCTAssertEqual(metrics.columnCount(forWidth: 1200), 6)
        XCTAssertEqual(metrics.columnCount(forWidth: 320), 3)
        XCTAssertEqual(metrics.columnCount(forWidth: 1200, accessibilityText: true), 1)
        XCTAssertEqual(metrics.columnCount(forWidth: 1200), 6)
        XCTAssertEqual(metrics.requestedColumns, 6)
        let visible = metrics.columnCount(forWidth: 320)
        XCTAssertGreaterThanOrEqual(metrics.tileWidth(forWidth: 320, columns: visible), metrics.minimumTileWidth)
    }

    func testColumnPreferenceSurvivesReopeningWithoutSavingTemporaryDensity() throws {
        let suite = "LibraryColumns.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let preference = LibraryColumnPreference(defaults: defaults)
        XCTAssertEqual(preference.requestedColumns, 2)
        preference.requestedColumns = 6
        let metrics = LibraryGridLayoutMetrics(requestedColumns: preference.requestedColumns)
        XCTAssertEqual(metrics.columnCount(forWidth: 320), 3)
        XCTAssertEqual(LibraryColumnPreference(defaults: defaults).requestedColumns, 6)
    }

    func testTileWidthGrowsInsteadOfAddingColumns() {
        let metrics = LibraryGridLayoutMetrics()
        let iPad = metrics.tileWidth(forWidth: 1024, columns: 2)
        let iPhone = metrics.tileWidth(forWidth: 390, columns: 2)
        XCTAssertGreaterThan(iPad, iPhone)
    }

    func testWideTilesUseBothColumnsWithoutUnusedSpace() {
        let metrics = LibraryGridLayoutMetrics()
        let width = metrics.tileWidth(forWidth: 1024, columns: 2)
        XCTAssertEqual(width * 2 + metrics.spacing + metrics.sectionInset * 2, 1024)
    }

    func testTileWidthFillsUsableSpaceAcrossColumns() {
        let metrics = LibraryGridLayoutMetrics()
        let columns = metrics.columnCount(forWidth: 390)
        let width = metrics.tileWidth(forWidth: 390, columns: columns)
        XCTAssertGreaterThan(width, 0)
        XCTAssertEqual(width, 165)
    }

    func testTileWidthNeverNegative() {
        let metrics = LibraryGridLayoutMetrics()
        let width = metrics.tileWidth(forWidth: 10, columns: 5)
        XCTAssertGreaterThanOrEqual(width, 0)
    }
}

#if os(iOS)
@MainActor
final class IOSLibraryCollectionLayoutTests: XCTestCase {
    func testRequestedColumnsUpdateRowsAndReturnWhenWidthAllows() throws {
        let controller = LibraryGridController(metrics: LibraryGridLayoutMetrics(requestedColumns: 2))
        let host = UIViewController()
        host.addChild(controller)
        host.setOverrideTraitCollection(
            UITraitCollection(preferredContentSizeCategory: .large), forChild: controller
        )
        host.view.addSubview(controller.view)
        controller.didMove(toParent: host)
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
        window.rootViewController = host
        window.makeKeyAndVisible()
        defer {
            window.isHidden = true
            window.rootViewController = nil
        }

        let collection = try XCTUnwrap(controller.collectionView)
        collection.frame = CGRect(x: 0, y: 0, width: 390, height: 844)
        let books = (0..<3).map { index in
            BookEntity(id: "columns-\(index)", title: "Book \(index)", author: "Author",
                       bookmark: Data(), displayFilename: "grid.epub", addedAt: .distantPast)
        }
        controller.apply(model: LibraryGridModel(books: books), animated: false)
        let snapshotApplied = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            collection.numberOfSections == 1 && collection.numberOfItems(inSection: 0) == books.count
        }, object: nil)
        wait(for: [snapshotApplied], timeout: 2)

        func frames() throws -> [CGRect] {
            collection.layoutIfNeeded()
            return try books.indices.map { index in
                try XCTUnwrap(collection.collectionViewLayout.layoutAttributesForItem(
                    at: IndexPath(item: index, section: 0)
                )).frame
            }
        }

        let twoColumns = try frames()
        XCTAssertEqual(twoColumns[0].minY, twoColumns[1].minY, accuracy: 0.5)
        XCTAssertGreaterThan(twoColumns[1].minX, twoColumns[0].maxX)
        XCTAssertGreaterThan(twoColumns[2].minY, twoColumns[0].maxY)

        controller.setRequestedColumns(1)
        let oneColumn = try frames()
        XCTAssertEqual(oneColumn[0].minX, oneColumn[1].minX, accuracy: 0.5)
        XCTAssertGreaterThan(oneColumn[1].minY, oneColumn[0].maxY)
        XCTAssertGreaterThan(oneColumn[0].width, twoColumns[0].width)

        controller.setRequestedColumns(2)
        XCTAssertEqual(try frames(), twoColumns)

        controller.setRequestedColumns(3)
        let threeColumns = try frames()
        XCTAssertEqual(threeColumns[0].minY, threeColumns[1].minY, accuracy: 0.5)
        XCTAssertEqual(threeColumns[1].minY, threeColumns[2].minY, accuracy: 0.5)
        XCTAssertGreaterThan(threeColumns[1].minX, threeColumns[0].maxX)
        XCTAssertGreaterThan(threeColumns[2].minX, threeColumns[1].maxX)
        XCTAssertLessThan(threeColumns[2].maxX, collection.bounds.width)

        controller.setRequestedColumns(2)
        XCTAssertEqual(try frames(), twoColumns, "Returning to 2 columns restores the earlier layout")
    }

    func testActualLibraryCollectionHasTwoItemsPerRowAcrossResize() async throws {
        let controller = LibraryGridController(metrics: LibraryGridLayoutMetrics())
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
        window.rootViewController = controller
        window.makeKeyAndVisible()
        defer { window.isHidden = true; window.rootViewController = nil }
        controller.loadViewIfNeeded()
        let books = (0..<6).map { index in
            BookEntity(id: "grid-\(index)", title: "Book \(index)", author: "Author",
                       bookmark: Data(), displayFilename: "grid.epub", addedAt: .distantPast)
        }
        controller.apply(model: LibraryGridModel(books: books), animated: false)
        await Task.yield()
        let collection = try XCTUnwrap(controller.collectionView)
        for width: CGFloat in [320, 390, 768, 1024, 320] {
            controller.view.frame = CGRect(x: 0, y: 0, width: width, height: 1200)
            collection.frame = controller.view.bounds
            collection.collectionViewLayout.invalidateLayout()
            collection.layoutIfNeeded()
            let frames = try (0..<6).map {
                try XCTUnwrap(collection.collectionViewLayout.layoutAttributesForItem(
                    at: IndexPath(item: $0, section: 0))).frame
            }
            for row in 0..<3 {
                let left = frames[row * 2], right = frames[row * 2 + 1]
                XCTAssertEqual(left.minY, right.minY, accuracy: 0.5)
                XCTAssertGreaterThan(right.minX, left.maxX)
                XCTAssertEqual(left.width, right.width, accuracy: 0.5)
                XCTAssertLessThanOrEqual(right.maxX, collection.bounds.width - 19.5)
                if row > 0 { XCTAssertGreaterThan(left.minY, frames[(row - 1) * 2].maxY) }
            }
        }
    }
}
#endif

#if os(macOS)
@MainActor
final class MacLibraryCollectionLayoutTests: XCTestCase, NSCollectionViewDataSource {
    func testTwoColumnsStayInsideViewportWhenWindowResizes() async throws {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 640, height: 480),
            styleMask: [.titled, .resizable], backing: .buffered, defer: false
        )
        window.isReleasedWhenClosed = false
        defer { window.close() }
        let scrollView = MacLibraryScrollView(frame: try XCTUnwrap(window.contentView).bounds)
        scrollView.autoresizingMask = [.width, .height]
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = false
        scrollView.autohidesScrollers = false
        scrollView.scrollerStyle = .legacy
        let collectionView = NSCollectionView(frame: scrollView.contentView.bounds)
        collectionView.autoresizingMask = [.width]
        let layout = MacLibraryCollectionLayout()
        // The automatic mode adds columns on wide windows; this test is about a picked count.
        layout.requestedColumns = 2
        collectionView.collectionViewLayout = layout
        collectionView.dataSource = self
        scrollView.documentView = collectionView
        window.contentView?.addSubview(scrollView)
        collectionView.reloadData()

        var previousWidth: CGFloat?
        let windowWidths: [CGFloat] = [640, 1024, 481.5, 800]
        for windowWidth in windowWidths {
            window.setContentSize(NSSize(width: windowWidth, height: 480))
            window.contentView?.layoutSubtreeIfNeeded()
            scrollView.tile()
            collectionView.layoutSubtreeIfNeeded()
            // Let pending AppKit layout work finish, then commit the view subtree.
            await Task.yield()
            window.contentView?.layoutSubtreeIfNeeded()
            collectionView.layoutSubtreeIfNeeded()
            let viewportWidth = scrollView.contentView.bounds.width
            let frames = try (0..<6).map { index in
                try XCTUnwrap(layout.layoutAttributesForItem(
                    at: IndexPath(item: index, section: 0)
                )).frame
            }
            let expectedWidth = floor((viewportWidth - layout.sectionInset.left
                - layout.sectionInset.right - layout.minimumInteritemSpacing) / 2)
            XCTAssertEqual(collectionView.frame.width, viewportWidth, accuracy: 0.01)
            XCTAssertEqual(layout.itemSize.width, expectedWidth, accuracy: 0.01)
            XCTAssertEqual(frames[0].width, expectedWidth, accuracy: 0.01)
            if let previousWidth {
                XCTAssertNotEqual(frames[0].width, previousWidth)
            }
            previousWidth = frames[0].width

            for row in 0..<3 {
                let left = frames[row * 2]
                let right = frames[row * 2 + 1]
                XCTAssertEqual(left.minY, right.minY, accuracy: 0.01)
                XCTAssertEqual(left.minX, layout.sectionInset.left, accuracy: 0.01)
                XCTAssertEqual(left.width, right.width, accuracy: 0.01)
                XCTAssertGreaterThanOrEqual(right.minX - left.maxX,
                                            layout.minimumInteritemSpacing - 0.01)
                XCTAssertLessThanOrEqual(right.maxX,
                                         viewportWidth - layout.sectionInset.right + 0.01)
                XCTAssertEqual(left.height, left.width * 1.5 + 190, accuracy: 0.01)
                if row > 0 {
                    XCTAssertEqual(left.minY - frames[(row - 1) * 2].maxY,
                                   layout.minimumLineSpacing, accuracy: 0.01)
                }
            }
            XCTAssertLessThanOrEqual(layout.collectionViewContentSize.width,
                                     viewportWidth + 0.01)
        }
    }

    func collectionView(_ collectionView: NSCollectionView,
                        numberOfItemsInSection section: Int) -> Int { 6 }

    func collectionView(_ collectionView: NSCollectionView,
                        itemForRepresentedObjectAt indexPath: IndexPath) -> NSCollectionViewItem {
        let item = NSCollectionViewItem()
        item.view = NSView()
        return item
    }
}
#endif

#if os(macOS)
@MainActor
final class MacLibraryTileSizeTests: XCTestCase {
    /// MAC-LIBRARY-TILE-SIZE: with the default density, a wide window adds columns instead of growing the tiles.
    func testWideWindowAddsColumnsAndCapsTheTileWidth() {
        for width: CGFloat in [1100, 1440, 2560] {
            let size = itemSize(forWidth: width)
            XCTAssertLessThanOrEqual(size.width, 240, "tile width in a \(width) pt window")
            XCTAssertGreaterThan(size.width, 160, "tiles stay readable in a \(width) pt window")
        }
    }

    func testNarrowWindowKeepsTwoColumns() {
        XCTAssertEqual(itemSize(forWidth: 390).width, floor((390 - 40 - 18) / 2))
    }

    /// A column count picked in the menu is rendered as picked.
    func testExplicitColumnChoiceIsKeptOnAWideWindow() {
        XCTAssertEqual(itemSize(forWidth: 1440, requested: 2).width, floor((1440 - 40 - 18) / 2))
    }

    private func itemSize(forWidth width: CGFloat, requested: Int? = nil) -> NSSize {
        let layout = MacLibraryCollectionLayout()
        if let requested { layout.requestedColumns = requested }
        let scroll = NSScrollView(frame: NSRect(x: 0, y: 0, width: width, height: 800))
        let collection = NSCollectionView(frame: scroll.bounds)
        collection.collectionViewLayout = layout
        scroll.documentView = collection
        layout.updateItemSize()
        return layout.itemSize
    }
}
#endif
