# steward-lang-swift

**StewardSwift lets you check Swift code in a pull request without building
the app.** Write a rule in a [Steward](https://github.com/marosoaie/swift-steward)
Dangerfile. It reads a changed file with [SwiftSyntax](https://github.com/swiftlang/swift-syntax)
and reports findings at the source lines you choose.

Suppose your team requires functions returning `LoadResult` to be `async`.
A pull request adds `load(from:)` beside an existing `cached()`. Both
are synchronous. By default, only the new function fails the check.
Here is the local summary without its footer. The commit ID varies.

<!-- README: comment -->
> **1 failure** on 30641b9
>
> | | Failures |
> |---|---|
> | :no_entry_sign: | `load` returns `LoadResult`. Mark it `async`.<br>`Sources/Feed/FeedLoader.swift:4` |
<!-- README: end -->

Here is the complete Dangerfile. The failure appears on line 4 because
`load(from:)` starts there. Adding `async` clears it.

<!-- README: dangerfile -->
```swift
import StewardSwift

@main
struct Checks: Dangerfile {
    static var rules: [Rule] {
        asyncLoaders
    }

    /// A function that returns `LoadResult` is `async`.
    static let asyncLoaders = Rule.swiftSource("Async loaders") { file in
        file.functions
            .filter { $0.returnType == "LoadResult" && !$0.isAsync }
            .map { .failure("\(Markdown.codeSpan($0.name)) returns `LoadResult`. Mark it `async`.", at: $0.location) }
    }
}
```

[Try a rule locally](https://github.com/marosoaie/swift-steward/blob/main/docs/first-swift-rule.md)
in a temporary repository, [set up your package](#setting-up) or
[test this rule with a fixture](#testing-a-rule).

## Choose a reporting scope

`Rule.swiftSource` gives your check the whole parsed file. The `reporting:`
argument filters its findings by location after the check runs.

| What does your rule depend on? | Use | Example |
| --- | --- | --- |
| One declaration | `.changedDeclarations` (default) | Check whether a changed function is `async` |
| Siblings in a type or extension | `.changedTypes` | Flag an unchanged method that now follows a private member |
| The whole file or its path | `.changedFiles` | Restrict `@testable import` to test files, even after a rename |

[Compare the three scopes on one diff](#which-findings-are-kept).
A finding without a line survives every scope.

## Setting up

Use Swift 6.2 or later on Linux or macOS 26+, Git 2.41+ and `xargs -0`.
For a new package, create the first three files under your repository
root. The workflow is optional for local checks.

| File | Contents |
| --- | --- |
| `Dangerfile/Package.swift` | The manifest below |
| `Dangerfile/Sources/Dangerfile/Checks.swift` | The complete Dangerfile above |
| `Dangerfile/Tests/DangerfileTests/LoaderTests.swift` | The [test and imports](#testing-a-rule) below |
| `.github/workflows/steward.yml` | [GitHub Actions workflow](#run-on-github-actions) for pull requests |

If you already use [Steward's starter package](https://github.com/marosoaie/swift-steward/blob/main/docs/quickstart.md#1-add-the-dangerfile-package),
add the `steward-lang-swift` dependency and `StewardSwift` product to
its manifest. Import `StewardSwift` in `Checks.swift`, add `asyncLoaders`
to `Checks` and list it alongside your existing rules.

steward-lang-swift is at 0.7. Minor releases before 1.0 can change the API.
Use `.upToNextMinor(from: "0.7.0")` in `Dangerfile/Package.swift`.

<!-- README: manifest -->
```swift
// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "Dangerfile",
    platforms: [.macOS(.v26)],
    dependencies: [
        .package(url: "https://github.com/marosoaie/swift-steward.git", .upToNextMinor(from: "0.6.0")),
        .package(url: "https://github.com/marosoaie/steward-lang-swift.git", .upToNextMinor(from: "0.7.0")),
    ],
    targets: [
        .executableTarget(
            name: "Dangerfile",
            dependencies: [
                .product(name: "Steward", package: "swift-steward"),
                .product(name: "StewardSwift", package: "steward-lang-swift"),
            ]
        ),
        .testTarget(
            name: "DangerfileTests",
            dependencies: ["Dangerfile", .product(name: "StewardTesting", package: "swift-steward")]
        ),
    ]
)
```

**Compatibility.** This package uses Steward 0.6.x. Keep both
dependencies so the test target can import `StewardTesting`. SwiftPM
resolves one Steward version for both. Check compatibility before updating
either minor version.

The supported swift-syntax range is `602.0.0` up to, but excluding,
`605.0.0`. SwiftPM normally selects the newest compatible version.
If a file compiles but the rule reports syntax errors, check the
`swift-syntax` version in `Dangerfile/Package.resolved`. Make sure the
parser understands the syntax you use. For example, Swift 6.4 syntax
may need swift-syntax 604 even if another dependency pins 602.
Commit the resolved file for reproducible builds.

### Run locally

From the repository root, run `swift test --package-path Dangerfile`
to check the fixture. Then check your branch's committed changes.

```sh
swift run --package-path Dangerfile Dangerfile --base origin/main
```

Replace `origin/main` with your base branch. Make sure the checkout has
the merge base. A local run prints the summary without posting. If your
working tree contains the fix but the failure persists, commit the fix
and rerun. [Steward's dry run guide](https://github.com/marosoaie/swift-steward/blob/main/docs/quickstart.md#a-dry-run)
covers other base branches and repository settings.

### Run on GitHub Actions

Review the [security model](https://github.com/marosoaie/swift-steward/blob/main/docs/quickstart.md#security-model)
before enabling this workflow. The job runs code from the pull request
with access to its token. Keep secrets out of untrusted runs.
Save the workflow below as `.github/workflows/steward.yml`.

<!-- README: workflow -->
```yaml
name: Steward

on:
  pull_request:
    types: [opened, synchronize, reopened, edited, ready_for_review]

permissions:
  contents: read
  pull-requests: write

concurrency:
  group: ${{ github.workflow }}-${{ github.event.pull_request.number }}
  cancel-in-progress: true

jobs:
  steward:
    runs-on: ubuntu-latest
    # A rule's check has no time limit of its own, so this bounds one that
    # a pull request's file makes slow (SECURITY.md).
    timeout-minutes: 30
    steps:
      - uses: actions/checkout@v7
      - uses: marosoaie/steward-action@v0.3.0
```

<details>
<summary>SwiftSyntax build time</summary>

- **Build time.** swift-syntax is a large dependency, and
  steward-action builds the Dangerfile from scratch on every run. On an
  Ubuntu runner, the template's rules build in about half a minute, and
  rules that build swift-syntax, as these do, in about two minutes
  ([its README's Building](https://github.com/marosoaie/steward-action/blob/v0.3.0/README.md#building)).
  Reading a file takes 10 to 20 MB/s in a release build, and about 40
  times as long in a debug build, which is how steward-action builds a
  Dangerfile: 0.2 to 0.4 MB/s ([docs/performance.md](docs/performance.md)).
  Each rule reads its files itself.

</details>

## Testing a rule

This smaller fixture creates a file containing just `load()`, so the
expected failure is on **line 2**. Start `LoaderTests.swift` with these
three imports, one per line, then paste the test below them.

- `import StewardTesting`
- `import Testing`
- `@testable import Dangerfile`

<!-- README: rule-test -->
```swift
@Test("a loader that isn't async is a failure, at its declaration")
func asyncLoaders() async throws {
    let context = try Context.fixture(
        diff: """
            diff --git a/Sources/Feed/FeedLoader.swift b/Sources/Feed/FeedLoader.swift
            new file mode 100644
            index 0000000..1111111
            --- /dev/null
            +++ b/Sources/Feed/FeedLoader.swift
            @@ -0,0 +1,3 @@
            +struct FeedLoader {
            +    func load() -> LoadResult { .empty }
            +}
            """,
        files: [
            "Sources/Feed/FeedLoader.swift": "struct FeedLoader {\n    func load() -> LoadResult { .empty }\n}\n",
        ],
    )
    #expect(try await Checks.asyncLoaders.evaluate(context) == [
        .failure(
            "`load` returns `LoadResult`. Mark it `async`.",
            at: Location(path: "Sources/Feed/FeedLoader.swift", line: 2),
        ),
    ])
}
```

[Run the fixture locally](#run-locally). For a parser-only test, use `SwiftFile(source:path:)` directly.
See [testing rules](https://github.com/marosoaie/swift-steward/blob/main/docs/rule-tests.md)
for more fixture options.

## What a rule can read

`import StewardSwift` brings in Steward and SwiftSyntax. A `SwiftFile`
includes nested declarations and declarations from all branches of `#if`. See the
[model reference](docs/model.md) for all properties and examples.

<a name="functions"></a>
<a name="types"></a>
<a name="effective-access"></a>
<a name="member-blocks-and-members"></a>
<a name="members-under-if"></a>
<a name="top-level-declarations"></a>
<a name="imports"></a>

- [Functions](docs/model.md#functions), [types](docs/model.md#types) and [effective access](docs/model.md#effective-access)
- [Member order](docs/model.md#member-blocks-and-members) and [conditional members](docs/model.md#members-under-if)
- [Top-level declarations](docs/model.md#top-level-declarations) and [imports](docs/model.md#imports)

Use `location` for findings. If you need a raw `syntax` node, use
`file.location(of:)` to get the line Git sees. Raw node APIs follow
swift-syntax's version.

## Worked rules

[Six tested examples](docs/worked-rules.md) cover member order, final
classes, public initializers, testable imports, flags and documentation.
See [recipes](docs/recipes.md) for the rules that check this repository.

## Which findings are kept

A change inside a declaration can flag its signature. For a rule about
order, the relevant edit may be in a sibling. The
[private-last rule](docs/worked-rules.md#order-private-members-last)
asks for private members to come last. Adding `reload()` before `clear()`
makes `clear()` follow a private member. `store()` already had that problem
in a different type in the same file.

| Scope | Reports |
|---|---|
| `.changedDeclarations` | nothing |
| `.changedTypes` | `clear` |
| `.changedFiles` | `clear`, `store` |

<details>
<summary>See the file and the diff that adds reload()</summary>

<!-- README: scopes-file -->
```swift
struct Feed {
    func refresh() {}

    private func reload() {}

    func clear() {}
}

struct Cache {
    private func evict() {}

    func store() {}
}
```

Git shows the addition in `Feed`.

<!-- README: scopes-diff -->
```diff
diff --git a/Sources/Feed/Feed.swift b/Sources/Feed/Feed.swift
index 74b1995..ea988fe 100644
--- a/Sources/Feed/Feed.swift
+++ b/Sources/Feed/Feed.swift
@@ -1,6 +1,8 @@
 struct Feed {
     func refresh() {}
 
+    private func reload() {}
+
     func clear() {}
 }
 
```

</details>

`.changedTypes` uses the enclosing type or extension body. A line outside
those braces, including a top-level type's own declaration line, falls
back to file scope. A change anywhere in the file can keep that finding.

A declaration here is one the model names (a type or an extension, a
member, a function at any depth) or a statement at the top of the file; a
line in a function's body belongs to the function, and `#if` doesn't
count. It changed when the pull request added or rewrote one of its
lines, its doc comment and the comment lines directly above it included,
or deleted lines inside it or directly above it. Its doc comment is the
one the compiler attaches, blank lines between the two or not. A deletion
directly above marks a declaration whatever was deleted, the whole
function before it too: only the base's text could tell. For the same
reason, a doc comment deleted whole from above a blank line that stays
marks nothing. A finding with no line, such as one about the file's name,
is kept in every scope.

## Files a rule doesn't check

**Skips fail by default.** StewardSwift skips symbolic links, submodules,
files over `limit:` and files with syntax errors it cannot isolate.
Use `excluding:` for paths you deliberately omit. Use
`reportingSkipsAs: .warning` only if an unchecked file may pass.

> Rule “Async loaders” skipped `Sources/Feed/Draft.swift`, with syntax errors. A file the rule should never check belongs in its `excluding:` pattern.

The log records `Async loaders: skipped Sources/Feed/Draft.swift, with syntax errors`.
For some compiler-version checks, the rule skips just the affected block
and checks the rest of the file.

<details>
<summary>When a compiler-version block can be skipped separately</summary>

A file that builds can have syntax errors: code for a later compiler
inside an inactive `#if compiler(>=…)` block, which the compiler
doesn't parse. When every error is in such a block, one that stands as
a statement or a member and whose condition, or an earlier one's in
the same `#if`, calls `compiler`, `swift` or `_compiler_version`, the
rule checks the rest of the file, with the block's code left out and
every line where it was, and reports the block as a skip at its line.
Any other error skips the file: a version block whose code holds a
directive the parser doesn't read as one, a `#if`, `#elseif`, `#else`
or `#endif` anywhere on a line, in a comment or a string too, or a
string or regex literal the parser couldn't read, or a lexeme the
lexer couldn't, one on a directive's own line, one in an `#if` in a postfix chain, in a
declaration's attributes or in a `switch`, and, with swift-syntax 602,
an unclosed `{` before an `#else`.

</details>

**Refusals always fail.** `SwiftFile` refuses a file if it exceeds
nesting limits, contains a construct it cannot safely parse or takes
too long to read. Setting skips to warnings does not change this.
See [parser safeguards](SECURITY.md#what-swiftfile-does) for the limits.

> Rule “Async loaders” couldn't read `Sources/Feed/Matrix.swift`. Line 1 nests `[` too deeply, or too often, for the Swift parser to read in bounded time. Split the nested arrays into named constants.

Before each file, a rule logs `Async loaders: checking Sources/Feed/FeedLoader.swift`,
so the log of a run that crashes names the rule and the file.
[SECURITY.md](SECURITY.md) has what the guard does and what it can't.

## Limits

- **Syntax only.** A type is matched by how it's spelled: `[String]` and
  `Array<String>` are different names, and nothing resolves a typealias
  or a conformance. That would take a build.
- **One file at a time.** A rule sees the file it checks, not the
  extension in another file that adds the initializer it looks for.
- **No macro is expanded,** and `#if` isn't evaluated: every branch is
  read.
- **Implicit access levels come from the source alone.** A member of an
  extension without a modifier reads as `internal`, even when the
  extended type is `fileprivate` and so caps it.
- **A check runs synchronously,** on a thread of its own with a large
  stack, after its file is read. Task-local values don't reach it.

## More

- [docs/model.md](docs/model.md): every type and property a rule reads.
- [AGENTS.md](AGENTS.md): how the package is built and tested.
- [SECURITY.md](SECURITY.md): reading source a pull request controls.
- [docs/performance.md](docs/performance.md): how fast a file is read.
- [LICENSE](LICENSE)
