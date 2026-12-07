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
            let source = try XCTUnwrap(URL(string: try XCTUnwrap(snapshot(true).playableChapters.first?.downloadUrl)))
            let accepted = await player.enqueueRemoteSegmentAsync(data: try Data(contentsOf: source), jobID: initial.jobId,
                generation: generation, chapterIndex: 13, segmentIndex: 7)
            XCTAssertTrue(accepted)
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
        }
    }

    @MainActor
    func testStoppedRemoteGenerationCannotAttachAudioToReopenedSameJob() async throws {
        try await withPlayingFixture(streaming: true, streamTargetReady: false) { player, snapshot in
            let oldGeneration = player.remotePlaybackGeneration
            let oldURL = try XCTUnwrap(player.services.segments.files[.init(chapterIndex: 0, segmentIndex: 0)])
            let bytes = try Data(contentsOf: oldURL)
            let pendingID = try await beginPendingSeek(player)
            player.stop()
            XCTAssertTrue(player.beginRemoteStreaming(snapshot: snapshot(false),
                backendBaseURL: try XCTUnwrap(URL(string: "https://stream-generation.invalid"))))
            XCTAssertNotEqual(player.remotePlaybackGeneration, oldGeneration)
            let oldAccepted = await player.enqueueRemoteSegmentAsync(data: bytes, jobID: snapshot(false).jobId, generation: oldGeneration,
                chapterIndex: 1, segmentIndex: 0)
            XCTAssertFalse(oldAccepted)
            XCTAssertEqual(player.services.segments.files.count, 0)
            XCTAssertNil(player.services.queue.player?.currentItem)
            let cancelled = try XCTUnwrap(exportedJourneys().first { $0.id == pendingID })
            XCTAssertTrue(cancelled.records.contains { $0.transition == .cancelled })
            let currentGeneration = player.remotePlaybackGeneration
            let newAccepted = await player.enqueueRemoteSegmentAsync(data: bytes, jobID: snapshot(false).jobId, generation: currentGeneration,
                chapterIndex: 0, segmentIndex: 0)
            XCTAssertTrue(newAccepted)
            XCTAssertEqual(player.services.segments.files.count, 1,
                           "A fresh binding must still accept audio.")
            player.updateSnapshot(snapshot(false))
            XCTAssertEqual(player.remotePlaybackGeneration, currentGeneration,
                           "Routine snapshots must not invalidate the active producer binding.")
        }
    }

    @MainActor
    func testSupersededSeekDoesNotReceiveLaterTargetPublication() async throws {
        try await withPlayingFixture(streaming: true, streamTargetReady: false) { player, snapshot in
            let pendingID = try await beginPendingSeek(player)
            player.seek(to: 2)
            for _ in 0..<100 {
                if !player.isSeeking { break }
                try await Task.sleep(nanoseconds: 50_000_000)
            }
            let bytes = try Data(contentsOf: XCTUnwrap(player.services.segments.files[.init(chapterIndex: 0, segmentIndex: 0)]))
            _ = await player.enqueueRemoteSegmentAsync(data: bytes, jobID: snapshot(false).jobId,
                generation: player.remotePlaybackGeneration, chapterIndex: 1, segmentIndex: 0)
            let cancelled = try XCTUnwrap(exportedJourneys().first { $0.id == pendingID })
            XCTAssertTrue(cancelled.records.contains { $0.transition == .cancelled })
            let completed = try XCTUnwrap(exportedJourneys().last { $0.kind == .seek && $0.id != pendingID })
            XCTAssertTrue(completed.records.contains { $0.transition == .seekTargetReached })
        }
    }

    @MainActor
    func testFullFilePlayerRejectsRemoteSegmentsEvenWithItsCurrentGeneration() async throws {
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
            let accepted = await player.enqueueRemoteSegmentAsync(data: bytes, jobID: snapshot(true).jobId,
                generation: player.remotePlaybackGeneration, chapterIndex: 0, segmentIndex: 0)
            XCTAssertFalse(accepted)
            XCTAssertTrue(player.services.queue.player?.currentItem === replacement)
            XCTAssertEqual(player.services.segments.files.count, 0,
                           "Reopening a remote screen must not append streamed bytes to a full-file player.")
        }
    }

    @MainActor
    func testFullFileReplacementRejectsPreviousRemoteGenerationForSameJob() async throws {
        try await withPlayingFixture(streaming: true, streamTargetReady: false) { player, snapshot in
            let oldGeneration = player.remotePlaybackGeneration
            let bytes = try Data(contentsOf: XCTUnwrap(player.services.segments.files[.init(chapterIndex: 0, segmentIndex: 0)]))
            player.play(snapshot: snapshot(true), startingAt: 1)
            let replacement = try XCTUnwrap(player.services.queue.player?.currentItem)
            let accepted = await player.enqueueRemoteSegmentAsync(data: bytes, jobID: snapshot(true).jobId, generation: oldGeneration,
                chapterIndex: 0, segmentIndex: 0)
            XCTAssertFalse(accepted)
            XCTAssertTrue(player.services.queue.player?.currentItem === replacement)
            XCTAssertEqual(player.services.segments.files.count, 0)
            let existing = Set(try exportedJourneys().map(\.id))
            player.seek(to: 2)
            for _ in 0..<100 {
                if !player.isSeeking { break }
                try await Task.sleep(nanoseconds: 50_000_000)
            }
            let journey = try XCTUnwrap(exportedJourneys().first { !existing.contains($0.id) && $0.kind == .seek })
            XCTAssertTrue(journey.records.contains { $0.transition == .seekRequested })
        }
    }
}
#endif
