//
//  FloorViewModel.swift
//  Stage1st
//
//  Created by Zheng Li on 2/8/16.
//  Copyright © 2016 Renaissance. All rights reserved.
//

import WebKit
import CocoaLumberjack

final class QuoteFloorViewModel: NSObject, PageRenderer {
    let initialLink: String
    let topic: S1Topic
    var floors: [Floor] = []

    let centerFloorID: Int
    let baseURL: URL

    init(
        initialLink: String,
        topic: S1Topic,
        centerFloorID: Int,
        baseURL: URL
    ) {
        self.initialLink = initialLink
        self.topic = topic
        self.centerFloorID = centerFloorID
        self.baseURL = baseURL
    }

    func userIsBlocked(with userID: Int) -> Bool {
        return AppEnvironment.current.dataCenter.userIDIsBlocked(ID: userID)
    }

    func loadMoreQuoteFloors() async -> [Floor] {
        var currentFloorLink: String? = initialLink
        var floors = [Floor]()
        var visitedFloorIDs = Set<Int>()
        let maxDepth = 10
        do {
            while let link = currentFloorLink, floors.count < maxDepth {
                var floor = getFloorFromCache(link: link)
                if floor == nil {
                    floor = try await getFloorFromServer(link: link)
                }

                guard let unwrappedFloor = floor else { break }
                if visitedFloorIDs.contains(unwrappedFloor.id) {
                    break
                }
                visitedFloorIDs.insert(unwrappedFloor.id)

                S1LogDebug("floor \(unwrappedFloor.id) inserted")
                floors.insert(unwrappedFloor, at: 0)
                currentFloorLink = unwrappedFloor.firstQuoteReplyLink
            }
            return floors
        } catch {
            S1LogWarn("\(error)")
            return floors
        }
    }

    struct FloorInfo {
        let topicID: Int
        let floorID: Int
        let page: Int
    }

    func getFloorFromCache(link: String) -> Floor? {
        guard let floorIDString = Parser.extractQuerys(from: link)["pid"], let floorID = Int(floorIDString) else { return nil }
        return AppEnvironment.current.dataCenter.searchFloorInCache(by: floorID)
    }

    func getFloorFromServer(link: String) async throws -> Floor {
        let queries = Parser.extractQuerys(from: link)
        let queryPID = queries["pid"].flatMap { Int($0) }
        let queryTID = (queries["ptid"] ?? queries["tid"]).flatMap { Int($0) }
        let currentTopicID = self.topic.topicID.intValue

        if let queryTID = queryTID, queryTID != currentTopicID {
            throw "topicID mismatch \(queryTID) != \(currentTopicID)"
        }

        var resolvedPID = queryPID
        var webPageHint: Int?

        // Step 1: Try Discuz findpost (with mobile=no -> desktop ppp=30) to get an exact page hint.
        do {
            let resolvedTopic = try await AppEnvironment.current.apiService.findPost(urlString: link)
            if resolvedTopic.topicID.intValue != currentTopicID {
                throw "topicID mismatch \(resolvedTopic.topicID) != \(currentTopicID)"
            }
            if let page = resolvedTopic.lastViewedPage?.intValue, page >= 1 {
                webPageHint = page
            }
            if let tagPID = resolvedTopic.locateFloorIDTag?.replacingOccurrences(of: "pid", with: ""),
               let parsedTagPID = Int(tagPID), parsedTagPID > 0 {
                resolvedPID = parsedTagPID
            }
        } catch {
            S1LogWarn("[QuoteFloor] findPost redirect failed (\(error)); falling back to PID binary search")
            if queryPID == nil {
                throw error
            }
        }

        guard let targetFloorID = resolvedPID, targetFloorID > 0 else {
            throw "Invalid targetFloorID for link: \(link)"
        }

        if let cached = AppEnvironment.current.dataCenter.searchFloorInCache(by: targetFloorID) {
            return cached
        }

        let searchPPP = 30
        var estimatedTotalReplies = max(self.topic.replyCount?.intValue ?? 0, 1)

        // Step 2: Try the findPost desktop page hint directly (hits in 1 API call in the normal case).
        var hintRangeBounds: (minPID: Int, maxPID: Int)?
        if let hintPage = webPageHint {
            S1LogInfo("[QuoteFloor] Lookup pid=\(targetFloorID) at webPageHint=\(hintPage) (ppp=\(searchPPP))")
            if let raw = try? await AppEnvironment.current.apiService.floors(in: currentTopicID, page: hintPage, postPerPage: searchPPP) {
                if let repliesStr = raw.variables?.thread?.replies, let replies = Int(repliesStr), replies > 0 {
                    estimatedTotalReplies = max(estimatedTotalReplies, replies)
                }
                let floors = (raw.variables?.postList ?? []).compactMap { Floor(rawPost: $0) }
                if let hit = floors.first(where: { $0.id == targetFloorID }) {
                    return hit
                }
                if let firstID = floors.first?.id, let lastID = floors.last?.id {
                    let loID = min(firstID, lastID)
                    let hiID = max(firstID, lastID)
                    hintRangeBounds = (loID, hiID)
                    if targetFloorID > loID && targetFloorID < hiID {
                        throw "Floor \(targetFloorID) was deleted or hidden within page \(hintPage)"
                    }
                }
            }
        }

        // Step 3: Monotonic PID binary search across [1 ... totalPages] (immune to ppp mismatch or deleted posts).
        let totalPages = max(1, estimatedTotalReplies / searchPPP + 1)
        var initialLow = 1
        var initialHigh = totalPages
        if let hintPage = webPageHint, let bounds = hintRangeBounds {
            if targetFloorID < bounds.minPID {
                initialHigh = max(1, min(totalPages, hintPage - 1))
            } else if targetFloorID > bounds.maxPID {
                initialLow = min(totalPages, hintPage + 1)
            }
        }

        S1LogInfo("[QuoteFloor] Binary searching pid=\(targetFloorID) in pages \(initialLow)...\(initialHigh) (totalPages=\(totalPages), ppp=\(searchPPP))")
        if let found = await Self.binarySearchFloor(
            targetFloorID: targetFloorID,
            lowPage: initialLow,
            highPage: initialHigh,
            postPerPage: searchPPP,
            maxSteps: 10,
            fetchPage: { page in
                let raw = try await AppEnvironment.current.apiService.floors(
                    in: currentTopicID,
                    page: page,
                    postPerPage: searchPPP
                )
                let floors = (raw.variables?.postList ?? []).compactMap { Floor(rawPost: $0) }
                let replies = Int(raw.variables?.thread?.replies ?? "")
                return (floors: floors, totalReplies: replies)
            }
        ) {
            return found
        }

        throw "Could not find floor \(targetFloorID) in topic \(currentTopicID) (totalPages=\(totalPages))"
    }

    static func binarySearchFloor(
        targetFloorID: Int,
        lowPage: Int,
        highPage: Int,
        postPerPage: Int = 30,
        maxSteps: Int = 10,
        fetchPage: (Int) async throws -> (floors: [Floor], totalReplies: Int?)
    ) async -> Floor? {
        var low = max(1, lowPage)
        var high = max(low, highPage)
        var hasNarrowedHigh = false
        var visited = Set<Int>()
        var steps = 0

        while low <= high && steps < maxSteps {
            let mid = low + (high - low) / 2
            guard !visited.contains(mid) else { break }
            visited.insert(mid)
            steps += 1

            guard let pageResult = try? await fetchPage(mid), !pageResult.floors.isEmpty else {
                // Empty page beyond end of thread; shrink upper bound.
                high = mid - 1
                hasNarrowedHigh = true
                continue
            }

            if let match = pageResult.floors.first(where: { $0.id == targetFloorID }) {
                return match
            }

            let pids = pageResult.floors.map { $0.id }
            guard let minPID = pids.min(), let maxPID = pids.max() else {
                break
            }

            if targetFloorID < minPID {
                high = mid - 1
                hasNarrowedHigh = true
            } else if targetFloorID > maxPID {
                if !hasNarrowedHigh, let totalReplies = pageResult.totalReplies, totalReplies > 0 {
                    let realTotalPages = max(1, totalReplies / max(1, postPerPage) + 1)
                    if realTotalPages > high {
                        high = realTotalPages
                    }
                }
                low = mid + 1
            } else {
                // Target PID falls strictly inside this page's PID span but is absent -> deleted/moderated.
                return nil
            }
        }

        return nil
    }
}

// MARK: - View Model

extension QuoteFloorViewModel: UserViewModelMaker {
    func getUsername(for userID: Int) -> String? {
        floors.first(where: { $0.author.id == userID })?.author.name
    }
}

extension QuoteFloorViewModel: ContentViewModelMaker { }
