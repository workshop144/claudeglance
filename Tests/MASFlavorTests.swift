import XCTest
@testable import ClaudeGlance

final class MASFlavorTests: XCTestCase {

    func testNormalizeGrantedClaudeProjectsURLAppendsProjectsForRootClaudeDir() {
        let root = URL(fileURLWithPath: "/Users/dev/.claude", isDirectory: true)
        XCTAssertEqual(
            normalizeGrantedClaudeProjectsURL(root).path,
            "/Users/dev/.claude/projects"
        )

        let altRoot = URL(fileURLWithPath: "/Users/dev/.claude-work", isDirectory: true)
        XCTAssertEqual(
            normalizeGrantedClaudeProjectsURL(altRoot).path,
            "/Users/dev/.claude-work/projects"
        )

        let directProjects = URL(fileURLWithPath: "/Users/dev/.claude/projects", isDirectory: true)
        XCTAssertEqual(
            normalizeGrantedClaudeProjectsURL(directProjects).path,
            "/Users/dev/.claude/projects"
        )
    }

    func testAppStoreUpdatePolicyExplanationIsClear() {
        XCTAssertEqual(
            UpdatePolicy.appStore.explanation,
            "Updates are managed by the Mac App Store."
        )
    }

    func testDirectDownloadTargetIncludesAllFallbackSlotsAndIsNotSandboxEdition() {
        XCTAssertFalse(SandboxFolderAccess.shared.isSandboxEdition)
        XCTAssertEqual(FallbackSlot.availableChoices, FallbackSlot.allCases)
    }
}
