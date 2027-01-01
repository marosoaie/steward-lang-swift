# Worked rules

Each is a static property of the Dangerfile, like
[`asyncLoaders`](../README.md),
and goes in its `rules`. Text from the source goes into a finding through
`Markdown.codeSpan(_:)`, since the pull request's author writes it and
the comment is Markdown.

## Order private members last

Private members come last, a rule about order, so it wants
`.changedTypes` (see [Which findings are kept](../README.md#which-findings-are-kept)):

<!-- WorkedRule: private-last -->
```swift
/// Private members come last in their type or extension.
static let privateLast = Rule.swiftSource("Private last", reporting: .changedTypes) { file in
    file.memberBlocks.flatMap { block in
        block.members
            .drop { $0.access.level != .private }
            .filter { $0.access.level != .private }
            .map { .warning("\(Markdown.codeSpan($0.name)) follows a private member.", at: $0.location) }
    }
}
```

## Require final classes

Allow `open` classes. Ask for `final` on other classes that lack it.

<!-- WorkedRule: final-classes -->
```swift
/// A class is `final`, unless it's `open`.
static let finalClasses = Rule.swiftSource("Final classes") { file in
    file.types
        .filter { $0.kind == .class && !$0.isFinal && $0.access.level < .open }
        .map { .warning("Class \(Markdown.codeSpan($0.name)) isn't `final`.", at: $0.location) }
}
```

## Check public initializers

A public struct has a public initializer. It reads the type's own
members, so an initializer in an extension doesn't count. On the default
scope its finding is kept when anything in the struct changes, a removed
initializer included. What it misses is a struct that the extension
around it makes public, when only the extension's header changes
(`extension Feed` becoming `public extension Feed`). `.changedTypes`
would catch that, at a price: a top-level struct's own line is in no
braces, so it would report every top-level public struct whenever the
file changed:

<!-- WorkedRule: public-initializers -->
```swift
/// A public struct has a public initializer, since the memberwise one is
/// internal.
static let publicInitializers = Rule.swiftSource("Public initializers") { file in
    file.types
        .filter { $0.kind == .struct && $0.access.level >= .public }
        .filter { type in !type.members.contains { $0.kind == .initializer && $0.access.level >= .public } }
        .map { .warning("Public struct \(Markdown.codeSpan($0.name)) has no public initializer.", at: $0.location) }
}
```

## Restrict testable imports

No `@testable import` outside tests, with the tests left out by the
rule's `excluding:` pattern. It's about where the file is, which a rename
changes without changing a line, so it wants `.changedFiles`:

<!-- WorkedRule: testable-imports -->
```swift
/// No `@testable import` outside `Tests/`.
static let testableImports = Rule.swiftSource(
    "Testable imports",
    excluding: "Tests/**",
    reporting: .changedFiles,
) { file in
    file.imports
        .filter { $0.attributes.contains { $0.name == "testable" } }
        .map { .failure("\(Markdown.codeSpan("@testable import \($0.module)")) is for tests.", at: $0.location) }
}
```

## Avoid Boolean flags

No `Bool` flags, from a function's parameters:

<!-- WorkedRule: flag-parameters -->
```swift
/// A `Bool` parameter is a flag; two functions, or an enum, read better.
static let flagParameters = Rule.swiftSource("Flag parameters") { file in
    file.functions.flatMap { function in
        function.parameters
            .filter { $0.type == "Bool" }
            .map { .message("\(Markdown.codeSpan($0.name)) is a `Bool` flag.", at: $0.location) }
    }
}
```

## Check documentation

A public function has a doc comment: its `documentation` is the text,
read as the compiler reads it, or nil when it has none. Like the public
initializers, it keeps the default scope, with the same gap, and two
more: a requirement of a protocol that becomes public, and a doc comment
deleted from above a blank line that stays:

<!-- WorkedRule: documented-public-api -->
```swift
/// A public function has a doc comment.
static let documentedPublicAPI = Rule.swiftSource("Documented public API") { file in
    file.functions
        .filter { $0.access.level >= .public && $0.documentation == nil }
        .map { .warning("Public function \(Markdown.codeSpan($0.name)) has no doc comment.", at: $0.location) }
}
```
