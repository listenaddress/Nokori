//
//  NokoriTests.swift
//  NokoriTests
//
//  Created by Thomas O'Brien on 4/11/26.
//

import Foundation
import Testing
@testable import Nokori

struct NokoriTests {

    @Test func playbackOrderUsesTheSameSelectionInAllModes() {
        let frames = [
            ReelFrameOrderItem(id: "second", captureDate: Date(timeIntervalSince1970: 2), selectionIndex: 0),
            ReelFrameOrderItem(id: "first", captureDate: Date(timeIntervalSince1970: 1), selectionIndex: 1),
            ReelFrameOrderItem(id: "third", captureDate: Date(timeIntervalSince1970: 3), selectionIndex: 2)
        ]
        #expect(ReelFrameOrder.chronological.ordered(frames).map(\.id) == ["first", "second", "third"])
        #expect(ReelFrameOrder.reverse.ordered(frames).map(\.id) == ["third", "second", "first"])
        #expect(ReelFrameOrder.manual.ordered(frames).map(\.id) == ["second", "first", "third"])
    }

    @Test func reelChronologicalSortFallsBackToSelectionOrder() async throws {
        let t0 = Date(timeIntervalSince1970: 100)
        let t1 = Date(timeIntervalSince1970: 200)

        let items = [
            ReelFrameOrderItem(id: "missing-date-later", captureDate: nil, selectionIndex: 2),
            ReelFrameOrderItem(id: "newest", captureDate: t1, selectionIndex: 1),
            ReelFrameOrderItem(id: "older-first", captureDate: t0, selectionIndex: 3),
            ReelFrameOrderItem(id: "older-second", captureDate: t0, selectionIndex: 4),
            ReelFrameOrderItem(id: "missing-date-earlier", captureDate: nil, selectionIndex: 0)
        ]

        let sorted = ReelFrameOrder.sortChronological(items)
        #expect(
            sorted.map(\.id) == [
                "older-first",
                "older-second",
                "newest",
                "missing-date-earlier",
                "missing-date-later"
            ]
        )
    }

}
