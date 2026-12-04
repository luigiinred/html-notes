import Foundation
import Testing
@testable import HTML_Notes

@MainActor
struct ProjectTests {
    private func library() throws -> Library {
        let root = FileManager.default.temporaryDirectory.appending(path: "projects-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let library = Library(root: root)
        library.refreshNow()
        return library
    }

    @Test func projectsAreMarkedPagesWithANotesFolder() throws {
        let library = try library()
        let project = try LibraryActions.createProject("Shed Build", summary: "A garden shed.", in: library)
        #expect(project.path == "Projects/Shed Build.html")
        #expect(project.isProject)
        #expect(project.file.projectStatus == "active")
        #expect(library.folders.contains("Projects/Shed Build"))

        let paused = try LibraryActions.setProjectStatus(project.path, "Paused", in: library)
        #expect(paused.file.projectStatus == "paused")
        #expect(library.content(of: paused).components(separatedBy: "project-status").count == 2)
        #expect(throws: NoteIntentError.self) { try LibraryActions.setProjectStatus(project.path, "someday", in: library) }
    }

    @Test func markdownFrontMatterMarksAProject() {
        let parsed = NoteParser.parse("---\nkind: project\nstatus: done\n---\n# Fence", kind: .markdown)
        #expect(parsed.projectStatus == "done")
        #expect(NoteParser.parse("# Plain", kind: .markdown).projectStatus == nil)
    }

    @Test func sidebarListsActiveProjectsFirstAndCountsTags() throws {
        let library = try library()
        _ = try LibraryActions.createProject("Zinnia Beds", in: library)
        let old = try LibraryActions.createProject("Alder Fence", status: "done", in: library)
        #expect(SidebarView.projects(in: library.notes).map(\.title) == ["Zinnia Beds", "Alder Fence"])

        _ = try LibraryActions.setTags(old.path, adding: ["Outdoors", "#wood"], removing: [], in: library)
        let tagged = try LibraryActions.setTags(old.path, adding: [], removing: ["wood"], in: library)
        #expect(tagged.tags == ["outdoors"])
        #expect(SidebarView.tagCounts(library.notes).map(\.tag) == ["outdoors"])
    }

    @Test func agentToolsCreateProjectsAndTagNotes() throws {
        let library = try library()
        let created = try NoteTools.run("create_project", input: ["name": "Trip", "status": "paused"], library: library)
        #expect(created.contains("Projects/Trip.html"))
        #expect(try NoteTools.run("list_projects", input: [:], library: library).contains("Trip (paused"))
        let tagged = try NoteTools.run("tag_note", input: ["path": "Projects/Trip.html", "add": "travel, summer"], library: library)
        #expect(tagged.contains("#travel") && tagged.contains("#summer"))
    }

    @Test func metadataFromOtherWritersMayLeaveOutFields() throws {
        let json = #"{"version":1,"notes":{"A.md":{"tags":["x"]}},"collections":[]}"#
        let metadata = try JSONDecoder().decode(LibraryMetadata.self, from: Data(json.utf8))
        #expect(metadata.notes["A.md"]?.tags == ["x"])
        #expect(metadata.notes["A.md"]?.pinned == false)
    }
}
