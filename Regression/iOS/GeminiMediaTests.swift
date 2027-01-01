import XCTest
import UIKit
import DocumentModel
@testable import Veritas

final class GeminiMediaTests: XCTestCase {
    private func solidImage(width: CGFloat, height: CGFloat = 80) -> UIImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: CGSize(width: width, height: height), format: format).image { ctx in
            UIColor.systemBlue.setFill()
            ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
        }
    }

    func testG02BatchLoaderIgnoresDuplicateCallbacksKeepsOrderAndMiddleFailure() {
        let done = expectation(description: "five photos with middle failure finish once")
        let lock = NSLock()
        var active = 0
        var maxActive = 0
        var callbacks = 0
        let images = (0..<5).map { solidImage(width: CGFloat(100 + $0 * 10)) }
        let replacement = solidImage(width: 999)
        var captured: DocsPhotoBatchResult?

        DocsPhotoBatchLoader.loadOrdered(
            count: 5,
            maxConcurrency: 2,
            loadItem: { index, finish in
                lock.lock()
                active += 1
                maxActive = max(maxActive, active)
                lock.unlock()
                let delay: TimeInterval = index == 2 ? 0.05 : Double(5 - index) * 0.01
                DispatchQueue.global().asyncAfter(deadline: .now() + delay) {
                    lock.lock()
                    active -= 1
                    lock.unlock()
                    if index == 2 {
                        finish(nil)
                        finish(replacement)
                    } else {
                        finish(images[index])
                        finish(replacement)
                    }
                }
            },
            completion: { result in
                lock.lock()
                callbacks += 1
                captured = result
                lock.unlock()
                done.fulfill()
            }
        )

        wait(for: [done], timeout: 3.0)
        XCTAssertEqual(callbacks, 1)
        XCTAssertLessThanOrEqual(maxActive, 2)
        XCTAssertEqual(captured?.totalCount, 5)
        XCTAssertEqual(captured?.failedPositions, [3])
        XCTAssertEqual(captured?.failureSummary, "Photo 3 could not be loaded.")
        XCTAssertEqual(captured?.orderedImages.map(\.size.width), [100, 110, 130, 140])
    }

    func testG02BatchLoaderCancellationStopsRemainingWorkAndRetrySucceeds() {
        let lock = NSLock()
        let cancellation = DocsPhotoBatchCancellation()
        XCTAssertFalse(cancellation.isCancelled)
        var launched = [Int]()
        var staleCompletion = false
        let firstWave = expectation(description: "cancelled loader finishes launching initial items")
        firstWave.expectedFulfillmentCount = 2

        DocsPhotoBatchLoader.loadOrdered(
            count: 5,
            maxConcurrency: 2,
            isCancelled: { cancellation.isCancelled },
            loadItem: { index, finish in
                lock.lock()
                launched.append(index)
                let shouldCancel = launched.count == 1
                if shouldCancel { cancellation.cancel() }
                lock.unlock()
                finish(self.solidImage(width: CGFloat(100 + index * 10)))
                firstWave.fulfill()
            },
            completion: { _ in
                lock.lock()
                staleCompletion = true
                lock.unlock()
            }
        )

        wait(for: [firstWave], timeout: 3.0)
        let settle = expectation(description: "no stale completion fires after cancellation")
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { settle.fulfill() }
        wait(for: [settle], timeout: 1.0)
        XCTAssertTrue(cancellation.isCancelled)
        XCTAssertEqual(launched, [0, 1])
        XCTAssertFalse(staleCompletion)

        // Retry with a fresh batch succeeds in exact picker order.
        let retryDone = expectation(description: "retry completes all five photos")
        var retried: DocsPhotoBatchResult?
        let images = (0..<5).map { solidImage(width: CGFloat(200 + $0 * 10)) }
        DocsPhotoBatchLoader.loadOrdered(
            count: 5,
            maxConcurrency: 2,
            isCancelled: { false },
            loadItem: { index, finish in
                let delay = Double(5 - index) * 0.01
                DispatchQueue.global().asyncAfter(deadline: .now() + delay) {
                    finish(images[index])
                }
            },
            completion: { result in
                retried = result
                retryDone.fulfill()
            }
        )
        wait(for: [retryDone], timeout: 3.0)
        XCTAssertEqual(retried?.failedPositions, [])
        XCTAssertFalse(retried?.hasFailures ?? true)
        XCTAssertEqual(retried?.orderedImages.map(\.size.width), [200, 210, 220, 230, 240])
    }

    func testG02FollowupRejectsDuplicatePhotoIDsAndJoinRejectsLargeGroupMember() {
        var note = VeritasDocument(title: "Media", layoutMode: .textDocument)
        var target = VeritasImageObject(
            assetFilename: "a.png",
            rect: RectD(x: 0, y: 0, width: 120, height: 120),
            pageIndex: 0,
            placement: .anchored,
            anchorCharIndex: 0
        )
        target.caption = "Original"
        let mount = UUID()
        let origin = DocsInsertionOrigin(mount: mount, route: DocsPageRoute(), edit: 1, secondary: false)
        let followup = DocsPhotoFollowup(action: .caption, owner: note.id, origin: origin, photo: target)

        note.images = [target]
        XCTAssertEqual(followup.resolve(in: note, current: origin)?.id, target.id)
        note.images = [target, target]
        XCTAssertNil(followup.resolve(in: note, current: origin))
        var conflicting = target
        conflicting.caption = "Other caption"
        note.images = [target, conflicting]
        XCTAssertNil(followup.resolve(in: note, current: origin))

        let group = UUID()
        var first = VeritasImageObject(assetFilename: "1.png", rect: RectD(x: 0, y: 0, width: 120, height: 100), pageIndex: 0, placement: .anchored, anchorCharIndex: 0)
        var second = VeritasImageObject(assetFilename: "2.png", rect: RectD(x: 0, y: 0, width: 120, height: 100), pageIndex: 0, placement: .anchored, anchorCharIndex: 0)
        let third = VeritasImageObject(assetFilename: "3.png", rect: RectD(x: 0, y: 0, width: 120, height: 100), pageIndex: 0, placement: .anchored, anchorCharIndex: 0)
        first.groupID = group
        first.displaySize = .large
        second.groupID = group
        let visible = Set([first.id, second.id, third.id])
        XCTAssertNil(DocsPhotoRows.edit(.join, id: third.id, images: [first, second, third], visible: visible))
    }
}
