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
        let queryPID = Parser.extractQuerys(from: link)["pid"].flatMap { Int($0) }
        let topic = try await AppEnvironment.current.apiService.findPost(urlString: link)
        guard topic.topicID == self.topic.topicID else {
            throw "topicID mismatch \(topic.topicID) != \(self.topic.topicID)"
        }
        let webPage = max(1, topic.lastViewedPage?.intValue ?? 1)
        let tagPID = topic.locateFloorIDTag?.replacingOccurrences(of: "pid", with: "")
        guard let targetFloorID = (tagPID.flatMap { Int($0) }) ?? queryPID else {
            throw "Invalid targetFloorID for page: \(webPage)"
        }

        if let cached = AppEnvironment.current.dataCenter.searchFloorInCache(by: targetFloorID) {
            return cached
        }

        // Stage1st web `goto=findpost` computes page numbers at 30 posts/page while the app
        // defaults to 40 posts/page. Query with ppp=30 first so page numbers match 1:1.
        S1LogDebug("[QuoteFloor] Lookup pid=\(targetFloorID) at webPage=\(webPage) (ppp=30)")
        var webCandidatePages = [webPage]
        if webPage > 1 {
            webCandidatePages.append(webPage - 1)
        }
        webCandidatePages.append(webPage + 1)

        for page in webCandidatePages {
            let rawFloorList = try await AppEnvironment.current.apiService.floors(
                in: topic.topicID.intValue,
                page: page,
                postPerPage: 30
            )
            let floors = (rawFloorList.variables?.postList ?? []).compactMap { Floor(rawPost: $0) }
            if let floor = floors.first(where: { $0.id == targetFloorID }) {
                return floor
            }
        }

        // Fallback: map web 30/page index to current app postPerPage and check DataCenter cache/network.
        let appPPP = max(1, AppEnvironment.current.settings.postPerPage.value)
        let mappedPage = max(1, ((webPage - 1) * 30) / appPPP + 1)
        let fallbackFloors = try await AppEnvironment.current.dataCenter.floors(topicID: topic.topicID.intValue, page: mappedPage)
        if let floor = fallbackFloors.first(where: { $0.id == targetFloorID }) {
            return floor
        }
        throw "Could not find floor \(targetFloorID) near webPage \(webPage)"
    }
}

// MARK: - View Model

extension QuoteFloorViewModel: UserViewModelMaker {
    func getUsername(for userID: Int) -> String? {
        floors.first(where: { $0.author.id == userID })?.author.name
    }
}

extension QuoteFloorViewModel: ContentViewModelMaker { }
