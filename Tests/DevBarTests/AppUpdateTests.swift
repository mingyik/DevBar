import DevBarCore
import Foundation
import Testing

@testable import DevBar

@Test func semanticVersionParsesAndComparesCorrectly() throws {
  let v1 = try #require(SemanticVersion(parsing: "v0.1.7"))
  let v2 = try #require(SemanticVersion(parsing: "0.1.8"))
  let v10 = try #require(SemanticVersion(parsing: "0.1.10"))
  let pre = try #require(SemanticVersion(parsing: "0.2.0-beta.1"))
  let rel = try #require(SemanticVersion(parsing: "0.2.0"))

  #expect(v1 < v2)
  #expect(v2 < v10)
  #expect(pre < rel)
  #expect(!(rel < pre))
  #expect(SemanticVersion(parsing: "1.2")?.description == "1.2.0")
  #expect(SemanticVersion(parsing: "") == nil)
  #expect(SemanticVersion(parsing: "not-a-version") == nil)
}

@Test func updatePlannerDetectsNewReleaseAndPrefersSignedArm64Archive() throws {
  let json = """
    {
      "tag_name": "v0.1.8",
      "html_url": "https://github.com/mingyik/DevBar/releases/tag/v0.1.8",
      "body": "## 更新内容\\n- 新增应用内更新",
      "draft": false,
      "prerelease": false,
      "assets": [
        {
          "name": "DevBar-free-macOS-arm64.zip",
          "browser_download_url": "https://github.com/mingyik/DevBar/releases/download/v0.1.8/DevBar-free-macOS-arm64.zip",
          "size": 12000000
        },
        {
          "name": "DevBar-macOS-arm64.zip",
          "browser_download_url": "https://github.com/mingyik/DevBar/releases/download/v0.1.8/DevBar-macOS-arm64.zip",
          "size": 12500000
        }
      ]
    }
    """
  let outcome = try AppUpdatePlanner.parseLatestRelease(
    data: Data(json.utf8), currentVersion: "0.1.7", architecture: "arm64")
  guard case .available(let release) = outcome else {
    Issue.record("Expected available update, got \(outcome)")
    return
  }
  #expect(release.version.description == "0.1.8")
  #expect(release.assetName == "DevBar-macOS-arm64.zip")
  #expect(release.notes.contains("新增应用内更新"))
}

@Test func updatePlannerFallsBackToFreeArchiveAndDetectsUpToDate() throws {
  let json = """
    {
      "tag_name": "v0.1.7",
      "html_url": "https://github.com/mingyik/DevBar/releases/tag/v0.1.7",
      "body": "Release notes",
      "draft": false,
      "prerelease": false,
      "assets": [
        {
          "name": "DevBar-free-macOS-arm64.zip",
          "browser_download_url": "https://github.com/mingyik/DevBar/releases/download/v0.1.7/DevBar-free-macOS-arm64.zip",
          "size": 12000000
        }
      ]
    }
    """
  let same = try AppUpdatePlanner.parseLatestRelease(
    data: Data(json.utf8), currentVersion: "0.1.7", architecture: "arm64")
  #expect(same == .upToDate(current: try #require(SemanticVersion(parsing: "0.1.7"))))

  let older = try AppUpdatePlanner.parseLatestRelease(
    data: Data(json.utf8), currentVersion: "0.1.6", architecture: "arm64")
  guard case .available(let release) = older else {
    Issue.record("Expected available update")
    return
  }
  #expect(release.assetName == "DevBar-free-macOS-arm64.zip")
}

@Test func updatePlannerRejectsUntrustedDownloadURLsAndPrereleases() throws {
  let untrusted = """
    {
      "tag_name": "v0.2.0",
      "html_url": "https://github.com/mingyik/DevBar/releases/tag/v0.2.0",
      "body": "",
      "draft": false,
      "prerelease": false,
      "assets": [
        {
          "name": "DevBar-free-macOS-arm64.zip",
          "browser_download_url": "https://evil.example.com/DevBar.zip",
          "size": 100
        }
      ]
    }
    """
  #expect(throws: AppUpdateParseError.untrustedDownloadURL) {
    try AppUpdatePlanner.parseLatestRelease(data: Data(untrusted.utf8), currentVersion: "0.1.7")
  }

  let prerelease = """
    {
      "tag_name": "v0.2.0-beta.1",
      "html_url": "https://github.com/mingyik/DevBar/releases/tag/v0.2.0-beta.1",
      "body": "",
      "draft": false,
      "prerelease": true,
      "assets": []
    }
    """
  #expect(throws: AppUpdateParseError.noEligibleRelease) {
    try AppUpdatePlanner.parseLatestRelease(data: Data(prerelease.utf8), currentVersion: "0.1.7")
  }

  #expect(
    AppUpdatePlanner.isTrustedDownloadURL(
      URL(string: "https://objects.githubusercontent.com/some/asset.zip")!))
  #expect(
    !AppUpdatePlanner.isTrustedDownloadURL(
      URL(string: "http://github.com/mingyik/DevBar/releases/download/v0.1.8/a.zip")!))
}
