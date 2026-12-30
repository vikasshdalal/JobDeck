"""Compile the production Graph walker with a fake transport and disposable local mirror."""

from pathlib import Path
import subprocess
import tempfile

SOURCE = Path(__file__).resolve().parents[1] / "macOS/App/Providers.swift"


def check():
    source = SOURCE.read_text()
    # Pin the production method boundaries so a refactor cannot silently bypass this test.
    body = source[
        source.index("  nonisolated static func checkDrive") : source.index(
            "\n}\nstruct BreachPanel"
        )
    ]
    assert body.count("FileManager.default.homeDirectoryForCurrentUser") == 1
    body = body.replace("FileManager.default.homeDirectoryForCurrentUser", "testRoot")
    fixture = r"""
import Foundation
enum ProviderHTTP {
  static func fetch(_ url: URL, headers:[String:String]) async throws -> (Data, Int) {
    precondition(url.host == "graph.microsoft.com" && url.scheme == "https")
    precondition(headers == ["Authorization":"Bearer fixture"])
    let content: String
    switch url.path {
    case "/v1.0/me/drive/root:/Developer:/permissions":
      content = #"{"value":[{"link":{"scope":"anonymous"}},{"link":{"scope":"organization"}}]}"#
    case "/v1.0/me/drive/root:/Developer:/children":
      content = #"{"value":[{"name":"child","folder":{"childCount":2},"id":"A!4"},{"name":"..","id":"bad","folder":{}},{"name":"bad/name","size":2,"file":{}},{"name":"link","folder":{},"id":"bad"}]}"#
    case "/v1.0/me/drive/items/A!4/children":
      content = #"{"value":[{"name":".env","size":0,"file":{"mimeType":"text/plain","hashes":{"quickXorHash":"ignored"}}},{"name":"missing","size":20,"file":{}}]}"#
    default: fatalError("Unexpected request")
    }
    return (Data(content.utf8),200)
  }
}
@main struct Fixture {
  static let testRoot = URL(fileURLWithPath:CommandLine.arguments[1]).resolvingSymlinksInPath()
  static func main() async throws {
    let result = try await checkDrive(token:"fixture")
    precondition(result.contains("1/2 same-size") && result.contains("1 sensitive names") && result.hasSuffix("links 1"))
    print("OneDrive file metadata, exclusions and anonymous link report passed with fixtures")
  }
"""
    with tempfile.TemporaryDirectory() as temp:
        root = Path(temp).resolve()
        folder = root / "Developer/child"
        folder.mkdir(parents=True)
        (folder / ".env").touch()
        (root / "Developer/link").symlink_to(folder)
        swift = root / "fixture.swift"
        swift.write_text(fixture + body + "\n}\n")
        subprocess.run(
            [
                "xcrun",
                "swiftc",
                "-module-cache-path",
                "/private/tmp/jobdeck-module-cache",
                "-swift-version",
                "5",
                "-parse-as-library",
                swift,
                "-o",
                root / "check",
            ],
            check=True,
        )
        subprocess.run([root / "check", root], check=True)


if __name__ == "__main__":
    check()
