#if canImport(AVFoundation) && canImport(MediaPlayer)
import AVFoundation
import Foundation
import XCTest
#if os(iOS)
import UIKit
#endif

@testable import EpubToMp3

extension AudioPlayerPendingSeekTests {
    @MainActor
    func testLateStartingChapterPlaybackCorrelatesItsActualFirstAvailableSegment() async throws {
        try await withPlayingFixture(streaming: true, streamTargetReady: false, snapshotIndexBase: 14) { player, snapshot in
            player.stop()
            let initial = snapshot(false)
            XCTAssertTrue(player.beginRemoteStreaming(snapshot: initial,
                backendBaseURL: URL(string: "https://late-start.invalid")!))
            let generation = try XCTUnwrap(player.remoteSegmentGeneration)
            let existingIDs = Set(try self.exportedJourneys().map(\.id))
            player.resume()
            let publication = try self.publication()
            let source = try XCTUnwrap(URL(string: try XCTUnwrap(snapshot(true).playableChapters.first?.downloadUrl)))
            player.enqueueRemoteSegment(data: try Data(contentsOf: source), jobID: initial.jobId,
                generation: generation, chapterIndex: 13, segmentIndex: 7, publication: publication)
            for _ in 0..<120 {
                let audible = try self.exportedJourneys().contains {
                    !existingIDs.contains($0.id) && $0.kind == .progressivePlayback
                        && $0.records.contains { $0.transition == .audioAudible }
                }
                if player.positionSeconds > 0 && audible { break }
                try await Task.sleep(nanoseconds: 25_000_000)
            }
            XCTAssertTrue(player.isPlaying)
            XCTAssertGreaterThan(player.positionSeconds, 0, "The late-starting chapter must actually advance")
            XCTAssertEqual(player.currentChapterIndex, 13)
            let journey = try XCTUnwrap(self.exportedJourneys().first {
                !existingIDs.contains($0.id) && $0.kind == .progressivePlayback
                    && $0.records.contains { $0.transition == .audioAudible }
            })
            XCTAssertEqual(journey.streamPublication, publication)
        }
    }

    @MainActor
    func testAudibleJourneyUsesAcceptedPublicationDespiteRetriedSegmentMetadata() async throws {
        let accepted = try publication()
        let retry = try publication()
        try await withPlayingFixture(streaming: true, streamPublications: [0: accepted]) { player, snapshot in
            let original = try XCTUnwrap(exportedJourneys().first { $0.streamPublication == accepted })
            XCTAssertEqual(original.kind, .progressivePlayback)
            XCTAssertTrue(original.records.contains { $0.transition == .audioAudible })
            let url = try XCTUnwrap(player.services.segments.files[.init(chapterIndex: 0, segmentIndex: 0)])
            let retainedBytes = try Data(contentsOf: url)
            player.enqueueRemoteSegment(data: retainedBytes, jobID: snapshot(false).jobId,
                generation: player.remotePlaybackGeneration, chapterIndex: 0, segmentIndex: 0, publication: retry)
            XCTAssertEqual(try Data(contentsOf: url), retainedBytes)
            player.pause()
            let existing = Set(try exportedJourneys().map(\.id))
            player.resume()
            for _ in 0..<100 {
                if try exportedJourneys().contains(where: { !existing.contains($0.id) && $0.streamPublication == accepted }) { break }
                try await Task.sleep(nanoseconds: 50_000_000)
            }
            let replay = try XCTUnwrap(exportedJourneys().first { !existing.contains($0.id) && $0.kind == .progressivePlayback })
            XCTAssertEqual(replay.streamPublication, accepted,
                           "Rejected retry bytes must not replace the retained audio's producer identity.")
            XCTAssertFalse(try exportedJourneys().contains { $0.streamPublication == retry })
        }
    }

    @MainActor
    func testPendingSeekCorrelatesSelectedBacklogPublicationNotAudiblePredecessor() async throws {
        let predecessor = try publication()
        let target = try publication()
        let retry = try publication()
        try await withPlayingFixture(streaming: true, streamPublications: [0: predecessor, 1: target]) { player, snapshot in
            let targetURL = try XCTUnwrap(player.services.segments.files[.init(chapterIndex: 1, segmentIndex: 0)])
            player.enqueueRemoteSegment(data: try Data(contentsOf: targetURL), jobID: snapshot(false).jobId,
                generation: player.remotePlaybackGeneration, chapterIndex: 1, segmentIndex: 0, publication: retry)
            let existing = Set(try exportedJourneys().map(\.id))
            player.nextChapter()
            for _ in 0..<100 {
                if player.currentChapterIndex == 1 && !player.isSeeking { break }
                try await Task.sleep(nanoseconds: 50_000_000)
            }
            let journey = try XCTUnwrap(exportedJourneys().first { !existing.contains($0.id) && $0.kind == .seek })
            XCTAssertEqual(player.currentChapterIndex, 1)
            XCTAssertTrue(journey.records.contains { $0.transition == .seekTargetReached })
            XCTAssertEqual(journey.streamPublication, target)
        }
    }

    @MainActor
    func testStoppedRemoteGenerationCannotAttachAudioToReopenedSameJob() async throws {
        let stalePublication = try publication()
        try await withPlayingFixture(streaming: true, streamTargetReady: false) { player, snapshot in
            let oldGeneration = player.remotePlaybackGeneration
            let oldURL = try XCTUnwrap(player.services.segments.files[.init(chapterIndex: 0, segmentIndex: 0)])
            let bytes = try Data(contentsOf: oldURL)
            let pendingID = try await beginPendingSeek(player)
            player.stop()
            XCTAssertTrue(player.beginRemoteStreaming(snapshot: snapshot(false),
                backendBaseURL: try XCTUnwrap(URL(string: "https://stream-generation.invalid"))))
            XCTAssertNotEqual(player.remotePlaybackGeneration, oldGeneration)
            player.enqueueRemoteSegment(data: bytes, jobID: snapshot(false).jobId, generation: oldGeneration,
                chapterIndex: 1, segmentIndex: 0, publication: stalePublication)
            XCTAssertEqual(player.services.segments.files.count, 0)
            XCTAssertNil(player.services.queue.player?.currentItem)
            let cancelled = try XCTUnwrap(exportedJourneys().first { $0.id == pendingID })
            XCTAssertNil(cancelled.streamPublication)
            XCTAssertTrue(cancelled.records.contains { $0.transition == .cancelled })
            let currentGeneration = player.remotePlaybackGeneration
            player.enqueueRemoteSegment(data: bytes, jobID: snapshot(false).jobId, generation: currentGeneration,
                chapterIndex: 0, segmentIndex: 0, publication: nil)
            XCTAssertEqual(player.services.segments.files.count, 1,
                           "A fresh binding must still accept audio without optional diagnostics.")
            player.updateSnapshot(snapshot(false))
            XCTAssertEqual(player.remotePlaybackGeneration, currentGeneration,
                           "Routine snapshots must not invalidate the active producer binding.")
        }
    }

    @MainActor
    func testSupersededSeekDoesNotReceiveLaterTargetPublication() async throws {
        let predecessor = try publication()
        let target = try publication()
        try await withPlayingFixture(streaming: true, streamTargetReady: false,
                                     streamPublications: [0: predecessor]) { player, snapshot in
            let pendingID = try await beginPendingSeek(player)
            player.seek(to: 2)
            for _ in 0..<100 {
                if !player.isSeeking { break }
                try await Task.sleep(nanoseconds: 50_000_000)
            }
            let bytes = try Data(contentsOf: XCTUnwrap(player.services.segments.files[.init(chapterIndex: 0, segmentIndex: 0)]))
            player.enqueueRemoteSegment(data: bytes, jobID: snapshot(false).jobId,
                generation: player.remotePlaybackGeneration, chapterIndex: 1, segmentIndex: 0, publication: target)
            let cancelled = try XCTUnwrap(exportedJourneys().first { $0.id == pendingID })
            XCTAssertTrue(cancelled.records.contains { $0.transition == .cancelled })
            XCTAssertNil(cancelled.streamPublication)
            let completed = try XCTUnwrap(exportedJourneys().last { $0.kind == .seek && $0.id != pendingID })
            XCTAssertTrue(completed.records.contains { $0.transition == .seekTargetReached })
            XCTAssertEqual(completed.streamPublication, predecessor,
                           "A replacement in-chapter seek must correlate its actual retained segment.")
        }
    }

    @MainActor
    func testFullFilePlayerRejectsRemoteSegmentsEvenWithItsCurrentGeneration() async throws {
        let stalePublication = try publication()
        try await withPlayingFixture(streaming: true, streamTargetReady: false) { player, snapshot in
            let bytes = try Data(contentsOf: XCTUnwrap(player.services.segments.files[.init(chapterIndex: 0, segmentIndex: 0)]))
            player.stop()
            XCTAssertTrue(player.beginRemoteStreaming(snapshot: snapshot(false),
                backendBaseURL: try XCTUnwrap(URL(string: "https://stream-generation.invalid"))))
            let beforeSnapshot = player.remotePlaybackGeneration
            XCTAssertNil(player.services.queue.player?.currentItem)
            player.updateSnapshot(snapshot(true))
            XCTAssertNotEqual(player.remotePlaybackGeneration, beforeSnapshot)
            let replacement = try XCTUnwrap(player.services.queue.player?.currentItem)
            player.enqueueRemoteSegment(data: bytes, jobID: snapshot(true).jobId,
                generation: player.remotePlaybackGeneration, chapterIndex: 0, segmentIndex: 0,
                publication: stalePublication)
            XCTAssertTrue(player.services.queue.player?.currentItem === replacement)
            XCTAssertEqual(player.services.segments.files.count, 0,
                           "Reopening a remote screen must not append streamed bytes to a full-file player.")
        }
    }

    @MainActor
    func testFullFileReplacementRejectsPreviousRemoteGenerationForSameJob() async throws {
        let stalePublication = try publication()
        try await withPlayingFixture(streaming: true, streamTargetReady: false) { player, snapshot in
            let oldGeneration = player.remotePlaybackGeneration
            let bytes = try Data(contentsOf: XCTUnwrap(player.services.segments.files[.init(chapterIndex: 0, segmentIndex: 0)]))
            player.play(snapshot: snapshot(true), startingAt: 1)
            let replacement = try XCTUnwrap(player.services.queue.player?.currentItem)
            player.enqueueRemoteSegment(data: bytes, jobID: snapshot(true).jobId, generation: oldGeneration,
                chapterIndex: 0, segmentIndex: 0, publication: stalePublication)
            XCTAssertTrue(player.services.queue.player?.currentItem === replacement)
            XCTAssertEqual(player.services.segments.files.count, 0)
            let existing = Set(try exportedJourneys().map(\.id))
            player.seek(to: 2)
            for _ in 0..<100 {
                if !player.isSeeking { break }
                try await Task.sleep(nanoseconds: 50_000_000)
            }
            let journey = try XCTUnwrap(exportedJourneys().first { !existing.contains($0.id) && $0.kind == .seek })
            XCTAssertNil(journey.streamPublication,
                         "A full chapter file must not inherit a previous segment's observation.")
        }
    }
}
#endif
