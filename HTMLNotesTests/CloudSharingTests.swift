import Foundation
import Testing
@testable import HTML_Notes

struct CloudSharingTests {
    @Test("three-way merge matches the sync server's rules")
    func threeWay() {
        #expect(ThreeWay.action(local: "a", remote: "a", base: nil) == .none)
        #expect(ThreeWay.action(local: "a", remote: "b", base: "a") == .pull)
        #expect(ThreeWay.action(local: "a", remote: nil, base: "a") == .deleteLocal)
        #expect(ThreeWay.action(local: "b", remote: "a", base: "a") == .push)
        #expect(ThreeWay.action(local: "b", remote: nil, base: nil) == .push)
        #expect(ThreeWay.action(local: nil, remote: "a", base: "a") == .deleteRemote)
        #expect(ThreeWay.action(local: nil, remote: "b", base: nil) == .pull)
        #expect(ThreeWay.action(local: "b", remote: "c", base: "a") == .conflict)
        #expect(ThreeWay.action(local: "b", remote: nil, base: "a") == .push)
    }

    @Test("view-only folders put back local edits and keep new files local")
    func readOnly() {
        #expect(ThreeWay.action(local: "b", remote: "a", base: "a", readOnly: true) == .pull)
        #expect(ThreeWay.action(local: nil, remote: "a", base: "a", readOnly: true) == .pull)
        #expect(ThreeWay.action(local: "b", remote: nil, base: nil, readOnly: true) == .none)
        #expect(ThreeWay.action(local: "a", remote: "b", base: "a", readOnly: true) == .pull)
    }

    @Test("rows say who a folder is shared with")
    func subtitles() {
        var folder = SharedFolder(scope: .owned, zoneName: "z", ownerName: "me", path: "Trips", title: "Trips")
        #expect(folder.subtitle == "Shared")
        folder.participants = ["Ariel"]
        #expect(folder.subtitle == "With Ariel")
        folder.participants = ["Ariel", "Blue"]
        #expect(folder.subtitle == "With Ariel and 1 other")
        folder.participants = ["Ariel", "Blue", "Sam"]
        #expect(folder.subtitle == "With Ariel and 2 others")
        folder.scope = .received
        folder.sharedBy = "Blue"
        #expect(folder.subtitle == "Shared by Blue")
    }

    @Test("record names are stable per path")
    func recordNames() {
        #expect(CloudSharingService.recordName(for: "a/b.html") == CloudSharingService.recordName(for: "a/b.html"))
        #expect(CloudSharingService.recordName(for: "a/b.html") != CloudSharingService.recordName(for: "a/c.html"))
        #expect(CloudSharingService.recordName(for: "a/b.html").count == 45)
    }

    @Test("unsigned builds report sharing as unavailable")
    @MainActor
    func unavailable() {
        #expect(!CloudSharingService().isAvailable)
    }
}
