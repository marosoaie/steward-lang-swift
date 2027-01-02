# The model

What `Rule.swiftSource` hands a check: a `SwiftFile`, and the values it
holds. Every value has a `location` for a finding's `at:`. Values that
hold a syntax node are `Sendable` only, and have no memberwise
initializer, since their fields would disagree with their node if set by
hand; the others are `Hashable`, with public memberwise initializers, for
tests. The examples below are test bodies compiled with `import StewardSwift`
and `import Testing`. See the [README](../README.md#what-a-rule-can-read)
for a guide to the collections.

A raw node (`syntax`) follows swift-syntax's version, not this package's.
`StewardSwift` re-exports `SwiftSyntax`, so its types need no import.

## `SwiftFile`

One file, read and checked: `SwiftFile(source:path:)` reads a source
string, for a test or a check of your own, and throws a `SwiftFile.Refusal`
for one it can't read safely ([SECURITY.md](../SECURITY.md)).

| Property | What it holds |
|---|---|
| `path` | The path in the repository, which every `location` names. |
| `imports` | The `import` declarations, in source order. |
| `types` | Every struct, class, enum, actor and protocol, in source order, at any depth, in every branch of an `#if`. |
| `memberBlocks` | Every type's and extension's members, block by block, in source order, at any depth. |
| `topLevelMembers` | The declarations at the top of the file, as `Member`s, one for each name, in source order, in every branch of an `#if`: functions, types, properties, type aliases and macros. Not extensions, imports or operators, nor a freestanding macro with no attribute or modifier, which is an expression there. |
| `functions` | Every `func`, in source order, at any depth: in types, extensions and protocols, in other functions and closures, in every branch of an `#if`. |
| `syntax` | The file's `SourceFileSyntax`. |

`location(of:)` gives a node of the file's tree its `Location`, its first
token's line as git counts lines, for a finding about what the model
doesn't hold. Use it rather than swift-syntax's `SourceLocationConverter`,
whose lines follow `#sourceLocation`: a pull request's file chooses the
line there, and one near `Int.max` overflows its arithmetic and crashes
the run.

### Top-level declarations

A file's top level is read as a block's members are, so a global `let`
or `var` and a `typealias`, which no other list holds, are there too:

<!-- Model: read-top-level-members -->
```swift
let file = try SwiftFile(source: """
    import Foundation

    /// The feed's version.
    public let version = "2.1"
    public typealias Handler = (Feed) -> Void
    func makeFeed() -> Feed { Feed() }
    extension Feed {}
    """, path: "Sources/Feed/Globals.swift")
let members = file.topLevelMembers
#expect(members.map(\.kind) == [.property, .typeAlias, .function])
#expect(members.map(\.name) == ["version", "Handler", "makeFeed"])
#expect(members.filter { $0.documentation == nil }.map(\.name) == ["Handler", "makeFeed"])
```

## `FunctionDeclaration`

A `func`. The signature directly inside `@abi` names a symbol and does
not declare a separate function. Local functions in a default argument
closure are still declarations. Initializers, subscripts and accessors
appear in `MemberBlock.members`.

| Property | What it holds |
|---|---|
| `name` | The name without its parameters, such as `load`, or an operator. |
| `access` | Its `AccessLevel`, written out or not. |
| `effectiveAccess` | Its `AccessLevel.Level` capped by the types around it in the file, or `private` in a body: what callers outside see. An extension doesn't cap what it holds. An `open` method of an `open` class nested in a `public` type stays `open`. |
| `isAsync` | Whether it's `async`. |
| `isThrowing` | Whether it throws: `throws`, `throws(E)` or `rethrows`. |
| `isStatic` | Whether it's `static` or `class`. |
| `returnType` | The `TypeName` after `->`, or nil. |
| `parameters` | Its `Parameter`s, in order. |
| `attributes` | Its `Attribute`s, in order. |
| `modifiers` | Its modifiers, in order, each spelled with no space or comment inside its parentheses, such as `mutating` or `nonisolated(nonsending)`. |
| `documentation` | Its doc comment's text without the markers, read as the compiler reads it, or nil. |
| `location` | The line of its name. |
| `lineRange` | From its first attribute or modifier to its closing brace. |
| `signature` | Its `FunctionSignature`, what it says to callers, as a value that compares. |
| `syntax` | Its `FunctionDeclSyntax`. |

### Functions

<!-- Model: read-functions -->
```swift
let file = try SwiftFile(source: """
    public struct FeedLoader {
        /// Loads the feed at `url`.
        @discardableResult
        public static func load(from url: URL, retries: Int = 3) async throws(LoadError) -> LoadResult {
            try await fetch(url, retries: retries)
        }
    }
    """, path: "Sources/Feed/FeedLoader.swift")
let load = file.functions[0]
#expect(load.name == "load")
#expect(load.access.level == .public && load.access.isExplicit)
#expect(load.isStatic && load.isAsync && load.isThrowing)
#expect(load.signature.thrownType == "LoadError")
#expect(load.returnType == "LoadResult")
#expect(load.parameters.map(\.label) == ["from", "retries"])
#expect(load.parameters.map(\.type) == ["URL", "Int"])
#expect(load.parameters[1].defaultValue == "3")
#expect(load.attributes.map(\.name) == ["discardableResult"])
#expect(load.location == Location(path: "Sources/Feed/FeedLoader.swift", line: 4))
#expect(load.lineRange == 3...6)
```

`signature` holds the declaration's parts as values (name, generic
parameters and requirements, parameters, effects, return type, `static`
and access), so two functions compare by what they declare.

## `FunctionSignature`

A function's declaration as data: two functions compare by what they
declare.

| Property | What it holds |
|---|---|
| `name` | The name, or the operator. |
| `genericParameters` | The generic parameter clause's spelling, such as `<T: Hashable>`, or nil. |
| `parameters` | Each parameter's label, type, whether it's variadic and its default value, as a `FunctionSignature.Parameter`. |
| `isAsync` | Whether it's `async`. |
| `isThrowing` | Whether it throws. |
| `thrownType` | The type in `throws(…)`, or nil. |
| `returnType` | The type after `->`, or nil. |
| `genericRequirements` | The `where` clause's spelling, or nil. |
| `isStatic` | Whether it's `static` or `class`. |
| `access` | Its `AccessLevel`. |

## `Parameter`

One of a function's parameters, as written.

| Property | What it holds |
|---|---|
| `label` | The argument label callers write, or nil for `_`: `from` in `load(from url: URL)`. |
| `name` | The name inside the function: `url` there. |
| `type` | The `TypeName`, such as `URL` or `inout [Int]`, without a variadic's `...`. |
| `isVariadic` | Whether it's variadic. |
| `defaultValue` | The default value's spelling, or nil. |
| `location` | The line of its label, or of its first attribute. |

## `Attribute`

| Property | What it holds |
|---|---|
| `name` | The name without the `@`, such as `MainActor` or `available`; `Combine.Published` for `@Combine .Published`. |
| `arguments` | What its parentheses hold, such as `*, deprecated`, or nil. |
| `location` | The line of the `@`. |

## `TypeDeclaration`

A struct, class, enum, actor or protocol (`kind`, a `TypeDeclaration.Kind`).

| Property | What it holds |
|---|---|
| `kind` | `.struct`, `.class`, `.enum`, `.actor` or `.protocol`. |
| `name` | The name. |
| `access` | Its `AccessLevel`. |
| `effectiveAccess` | Its `AccessLevel.Level` capped by the types around it in the file, or `private` in a body: what callers outside see. An extension doesn't cap what it holds. An `open` class nested in a `public` type stays `open`: a client can still subclass it. |
| `isFinal` | Whether it's `final`. |
| `inheritedTypes` | The `TypeName`s after the colon, in order: superclass, protocols, raw value type. |
| `attributes` | Its `Attribute`s, in order. |
| `modifiers` | Its modifiers, in order, such as `final` or `indirect`. |
| `documentation` | Its doc comment's text without the markers, read as the compiler reads it, or nil. |
| `members` | The `Member`s of its own braces, in source order; an extension's are in `SwiftFile.memberBlocks`. |
| `location` | The line of its name. |
| `lineRange` | From its first attribute or modifier to its closing brace. |
| `syntax` | Its declaration's node. |

### Types

<!-- Model: read-types -->
```swift
let file = try SwiftFile(source: """
    @MainActor
    public final class FeedModel: ObservableObject, Sendable {
        enum State { case idle, loading }
    }
    """, path: "Sources/Feed/FeedModel.swift")
let model = file.types[0]
#expect(model.kind == .class && model.isFinal)
#expect(model.inheritedTypes == ["ObservableObject", "Sendable"])
#expect(model.attributes.map(\.name) == ["MainActor"])
#expect(file.types.map(\.name) == ["FeedModel", "State"])
#expect(file.types[1].access.description == "internal (implicit)")
```

## `MemberBlock`

A type's or an extension's braces, with what they hold in source order:
what a rule about order reads.

| Property | What it holds |
|---|---|
| `owner` | `.type(kind, name:)` or `.extension(typeName)`, a `MemberBlock.Owner`. |
| `access` | The owner's `AccessLevel`. |
| `inheritedTypes` | The owner's inherited types: a type's, or the conformances an extension adds. |
| `attributes` | The owner's `Attribute`s. |
| `documentation` | The owner's doc comment's text, or nil. |
| `members` | The `Member`s, in source order, every branch of an `#if` included. |
| `functions` | The members that are `func`s, as `FunctionDeclaration`s. |
| `location` | The line of the owner's name, or of the extended type. |
| `lineRange` | The owner's lines. |
| `syntax` | Its `MemberBlockSyntax`, whose parent is the owner's declaration. |

### Member blocks and members

A member block is a type's or an extension's braces, with its members in
source order, for rules about order and about what an extension adds.

<!-- Model: read-members -->
```swift
let file = try SwiftFile(source: """
    struct Feed {
        static let shared = Feed()
        var items: [Item] = []
        init() {}
        func refresh() {}
    }

    extension Feed: Equatable {
        private func merge(_ other: Feed) {}
    }
    """, path: "Sources/Feed/Feed.swift")
let (feed, extended) = (file.memberBlocks[0], file.memberBlocks[1])
#expect(feed.members.map(\.kind) == [.property, .property, .initializer, .function])
#expect(feed.members.map(\.name) == ["shared", "items", "init", "refresh"])
#expect(feed.members.map(\.isStatic) == [true, false, false, false])
#expect(feed.members[1].syntax.is(VariableDeclSyntax.self))
#expect(extended.owner == .extension("Feed"))
#expect(extended.inheritedTypes == ["Equatable"])
#expect(extended.members.map(\.access.level) == [.private])
```

## `Member`

One name a member block, or the top of a file, declares: `var a, b` is
two.

| Property | What it holds |
|---|---|
| `kind` | A `Member.Kind`: `.function`, `.initializer`, `.deinitializer`, `.subscript`, `.property`, `.case`, `.type`, `.typeAlias`, `.associatedType`, `.macroExpansion` or `.macro`. |
| `name` | The name: `init`, `deinit` and `subscript` for those kinds. |
| `access` | Its `AccessLevel`. |
| `effectiveAccess` | Its `AccessLevel.Level` capped by the types around it in the file, or `private` in a body: what callers outside see. An extension doesn't cap what it holds. An `open` class nested in a `public` type stays `open`: a client can still subclass it. |
| `isStatic` | Whether it's `static` or `class`. |
| `isConditional` | Whether it's inside an `#if` in its block, or in the file. |
| `attributes` | Its declaration's `Attribute`s, in order, shared by every name it declares. |
| `modifiers` | Its declaration's modifiers, in order, shared by every name it declares, such as `weak` or `private(set)`. |
| `documentation` | Its declaration's doc comment's text, shared by every name it declares, or nil. |
| `property` | A property's `Member.Property`, nil for every other kind. |
| `location` | The line of its name. |
| `lineRange` | The whole declaration's lines. |
| `syntax` | Its declaration's node, shared by every name it declares, so `var a, b`'s two members hold one `VariableDeclSyntax`. |

A `Member.Property` holds a property's details as written:
- `isConstant`, whether it's a `let`.
- `isStored`, whether it has no accessors or only `willSet` and `didSet`. A property wrapper, or a macro such as `@Observable`, changes the real storage, which the syntax doesn't show.
- `type`, the `TypeName` it writes. It's nil when the type is inferred or the name is in a tuple pattern; in `var a, b: Int`, `a` has `Int`.
- `initialValue`, its value's spelling, or nil.

### Members under `#if`

Every branch is read, since which one builds depends on the build:

<!-- Model: read-conditional-members -->
```swift
let file = try SwiftFile(source: """
    struct Feed {
        #if DEBUG
        func dump() {}
        #else
        func log() {}
        #endif
        func refresh() {}
    }
    """, path: "Sources/Feed/Feed.swift")
let members = file.memberBlocks[0].members
#expect(members.map(\.name) == ["dump", "log", "refresh"])
#expect(members.map(\.isConditional) == [true, true, false])
```

## `Import`

| Property | What it holds |
|---|---|
| `module` | The module, the path's first component: `Models` for `import struct Models.Item`. |
| `path` | The whole path, such as `Models.Item`, with nothing around its dots. |
| `kind` | The kind a scoped import names, such as `struct`, or nil. |
| `attributes` | Its `Attribute`s, such as `testable`. |
| `access` | The access level it writes out, such as `public` in `public import`, or nil. |
| `isConditional` | Whether it's inside an `#if`. |
| `location` | The line of the `import` keyword. |

### Imports

<!-- Model: read-imports -->
```swift
let file = try SwiftFile(source: """
    import Foundation
    @testable import FeedKit
    public import struct Models.Item
    #if canImport(UIKit)
    import UIKit
    #endif
    """, path: "Tests/FeedTests/FeedTests.swift")
#expect(file.imports.map(\.module) == ["Foundation", "FeedKit", "Models", "UIKit"])
#expect(file.imports[1].attributes.map(\.name) == ["testable"])
#expect(file.imports[2].access == .public)
#expect(file.imports[2].kind == "struct" && file.imports[2].path == "Models.Item")
#expect(file.imports.map(\.isConditional) == [false, false, false, true])
```

## `TypeName`

A type as spelled: `[String]` and `Array<String>` are different names.
A string literal is one, so `returnType == "LoadResult"` reads as it says.

| Property | What it holds |
|---|---|
| `spelling` | The spelling without comments, each run of whitespace between tokens one space, and none around a qualified name's `.` or `::`. |

## `AccessLevel`

| Property | What it holds |
|---|---|
| `level` | An `AccessLevel.Level`, ordered from `.private` to `.open`, so `>= .public` reads as it says. |
| `isExplicit` | Whether the declaration writes it out. One that doesn't has the level Swift gives it where it stands, read from the source alone. |

### Effective access

A declaration's `effectiveAccess` is its level capped by the types
around it in the file, or `private` in a function's body: what a rule
about public API reads. An `open` class nested in a `public` type stays
`open`, since a client can still subclass it. An extension doesn't cap
what it holds, since the type it extends may be declared in another
file:

<!-- Model: read-effective-access -->
```swift
let file = try SwiftFile(source: """
    struct Cache {
        public func clear() {}
    }

    extension Cache {
        public func warm() {}
    }
    """, path: "Sources/Feed/Cache.swift")
let (clear, warm) = (file.functions[0], file.functions[1])
#expect(clear.access.level == .public && clear.effectiveAccess == .internal)
#expect(warm.effectiveAccess == .public)
```

## `SwiftSourceScope`

Which of a check's findings `Rule.swiftSource` keeps (see the README's
[Which findings are kept](../README.md#which-findings-are-kept)).

| Case | Keeps a finding when |
|---|---|
| `changedDeclarations` | a declaration that judges its line changed. The default, for a rule about one declaration. |
| `changedTypes` | the type or extension around its line changed, and every finding outside any type. For a rule about order or siblings. |
| `changedFiles` | always, in a file the pull request changed. For a rule about the file. |
