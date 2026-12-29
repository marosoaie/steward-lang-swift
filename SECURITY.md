# Security policy

steward-lang-swift parses Swift source that a pull request's author
controls: a Dangerfile's rules read the files the pull request creates or
changes, and what a rule finds can end up in a public comment. It is
meant to read any such file without crashing or hanging the run, to refuse
a file it can't read safely rather than skip it, and to read nothing but
the files a rule asks for. What `SwiftFile`, which parses a file, and
`Rule.swiftSource`, which reads the pull request's, do is below.

Steward, which runs the rules and posts what they find, has
[its own policy](https://github.com/marosoaie/swift-steward/blob/main/SECURITY.md).

## The parser it builds on

swift-syntax's parser recovers from source that isn't valid Swift, but on
hostile source it isn't bounded by itself. Measured with swift-syntax 604:

- Nested `[` that open array literals or array types double the parse time
  with each level, in every build configuration: 26 levels take seconds,
  40 would take days.
- Generic arguments, `#if` blocks and string interpolations recurse past
  the parser's nesting limit: on the 512 KiB stacks that `async` code gets
  on macOS, 100 levels of `A<A<…` overflow the stack in a release build,
  and a few thousand overflow a 64 MiB one; 100,000 nested interpolations
  exhaust memory.
- In a debug build, which is how a Dangerfile is usually built, the
  parser's nesting limit is 20, not 256, and a read is about 40 times
  slower (docs/performance.md).

## What SwiftFile does

- **It refuses what it can't read safely.** A scan of the bytes, before
  parsing, refuses a source that nests `[`, `<`, `#if`, interpolations,
  `? :` operators, keywords that wrap what follows (`try`, `await`, `if`,
  `switch` and the like), `let` and `var` in a pattern, or `->` function
  types past fixed limits. After parsing, a source that went past the parser's
  nesting limit is refused, since the parser leaves the rest of such a
  file unread, and so is a tree deeper than 512 levels, so that a rule's
  own recursive walk has the stack for it on any thread. A parse
  that runs past its deadline (two seconds, and 50 µs for each byte) is
  refused too. Each refusal is a thrown `SwiftFile.Refusal` that says
  what went past which limit, and is meant to fail the rule that asked:
  a file that was skipped instead would let a pull request hide from
  every rule with one construct.
- **It parses on a stack of its own.** The parse runs on a thread with a
  64 MiB stack, whatever thread asked, with the parser's nesting limit at
  256 in every build configuration. The package's own walks over the
  tree keep their own stack, so a tree as deep as the source is long
  can't overflow one.
- **It refuses a regex literal's line that can run on.** The parser
  reads `/…/` as a regex literal wherever one can start, and a compiler
  may not, so from such a literal to the end of its line the two can
  read the bytes differently. A source in which that stretch holds
  `/*`, `"""` or a `#/` that ends the line, any of which can open a
  comment or literal that runs onto later lines, is refused, whichever
  reading they belong to. So is a `/…/` literal inside a multi-line
  string's interpolation, which runs on until the parenthesis that
  closes it, and the two readings can count the literal's parentheses
  differently. So is one with a directive (`#if`, `#elseif`, `#else`,
  `#endif`) after its start on its line: a compiler skipping an inactive
  block reads such a line only for directives, where a string left open
  isn't an error, and can find one the parser reads inside a literal, or
  miss one it reads. And so is one whose bytes, read as code, as a
  compiler that doesn't take it for a literal reads them, hold braces
  that don't nest, or open a string, raw identifier, extended regex or
  comment that doesn't close in them, when the rest of its line could
  close it: a `"`, a `` ` ``, a `/#`, or for a comment anything. An
  interpolation in such a string, whose code can't be followed, counts
  as braces that don't nest when a brace comes after it, and as open to
  anything when none does. One reading would then take code that the
  other doesn't, and the lines after it would be read in another block
  or clause than they're built in. A literal the parser couldn't place,
  in a file with syntax errors, that runs past its line is refused too.
  A compiler finds an interpolation's end by a scan that knows no regex
  literal, so an extended one (`#/…/#`) in a string's interpolation is
  refused inside a multi-line string, and where `/*`, `"""`, a `#/` that
  ends the line or a directive follows it on its line.
- **It refuses a raw identifier a compiler reads as code.** That scan
  for an interpolation's end counts parentheses and reads strings and
  comments, and knows no raw identifier either, so one inside a string's
  interpolation whose text, read so, opens a parenthesis, or a `"` or
  `'` quote, that it doesn't close, closes a parenthesis it didn't open,
  starts a comment or a raw or multi-line string, or holds a backslash,
  can end the string, and what follows, elsewhere for a compiler than
  for the parser. Such a source is refused, each name judged on its own,
  even where a comment, or a raw or multi-line string, closes within it;
  one whose parentheses and quotes pair up is read.
- **It reads source that isn't valid Swift.** Truncated, mutated or
  damaged source is parsed with the parser's repairs, and
  `syntax.hasError` says so. That isn't a refusal.
- **Its line numbers are git's.** A line ends at a line feed, so a
  location names the line a pull request's diff shows, and a lone `\r`
  can't shift it.

## What Rule.swiftSource does

- **A refusal is a failure.** A file `SwiftFile` refuses, or whose reading
  runs past its deadline, is a failure of the rule, whatever kind the
  rule reports its skips as.
- **A file with syntax errors is a skip,** a finding of the rule's skip
  kind (a failure unless the Dangerfile says otherwise) and a log line,
  and the rule's check never sees it. So a pull request can keep a file
  from every Swift rule with a syntax error, and the build fails on most
  of those. Not on all: the compiler doesn't parse an inactive
  `#if compiler(>=…)` block, so a file that builds can hold one. When
  every error is in such a block, one that stands as a statement or a
  member and whose condition, or an earlier one's in the same `#if`,
  names a compiler version, the rule checks the rest of the file with
  the block's code left out, and the block is a skip of its own, at its
  line. The parser and the compiler can read such a block differently,
  so the compiler may build code the rule left out: the skip is the
  notice. A block with an operator holding a `/` with no space or tab
  after it, and after it on its line `/*`, `"""`, a `#/` that ends the
  line or a directive, isn't read past but refused: a compiler may read
  a `/…/` literal from that `/`, and end the block elsewhere than the
  parser does. Other errors skip the file, among them a version block
  whose code holds a directive the parser doesn't read as one, a `#if`,
  `#elseif`, `#else` or `#endif` anywhere on a line, in a comment or a
  string too, or a string or regex literal the parser couldn't read,
  in its text or an interpolation, or a lexeme the lexer couldn't, whose
  end such a compiler finds by a scan of its own, one on a directive's
  line, one in an `#if` in a postfix
  chain, in a declaration's attributes or in a `switch`, and, with
  swift-syntax 602, an unclosed `{` before an `#else`. A symbolic link,
  a submodule and a file over the rule's `limit:` are skips too. Every
  skip fails the check unless the Dangerfile sets `reportingSkipsAs` to
  `.warning` or `.message`, one setting for all of them, and then a pull
  request can pass with one.
- **It names each file before reading it.** Each rule logs
  "<rule>: checking <path>" before it reads a file, and rules run one
  after another, so the log of a run that dies names the rule and the file
  it died in.
- **The deadline is the reading's.** It covers the parse, the model and
  the scopes' index, after the nesting scan, one linear pass on the
  rule's own thread before them; the rule's check runs after it, on the
  same 64 MiB thread, with no limit, as a check in Steward has none.

## What it doesn't protect against

- **The scan stops accidents, not an author who means it.** It's a
  heuristic, not a lexer: one line can put it out of step with the parser,
  and a second can then crash the run or exhaust its memory. The deadline
  is the backstop for time, but nothing in the process can catch a stack
  overflow or an exhausted memory. Such a run fails its check, which is
  closed, but loses its report. From v0.2.0, steward-action then replaces
  the summary comment with "Steward didn't finish" and the reason
  (steward-action#11), or posts one where there's none, unless the job
  was cancelled or timed out or the token can't write, as on a fork's
  pull request; before it, an earlier push's summary stayed as it was,
  and a first push got none. The log's last "checking" line names the
  rule and the file. The parse runs in the Dangerfile's own process, and
  nothing there contains a stack overflow: by design, the scan is the only
  guard. A source that puts it out of step, or nests a shape it doesn't
  count, can still end the run.
- **A rule's check has no time limit.** A hostile file can make a check
  that's slower than linear take long, and the job then runs to the
  workflow's limit: six hours unless the workflow sets `timeout-minutes`.
  Set `timeout-minutes` to bound the job as a whole.
  Steward's runner sets no per-rule limit. This applies to every rule.
  A check can be quadratic without looking it. For example, the names
  a declaration declares share its attributes, its modifiers and
  its doc comment (and `var a, b: T`'s share `T`), so a check that reads
  each member's `attributes`, such as one looking for `@Published`, does
  names × attributes work on a declaration with thousands of each, and
  one that searches each member's `documentation`, names × the comment's
  length. So does hashing what the names share, as
  `Set(members.map(\.attributes))` does, since each name's hash takes in
  all of it. In a release build, such a check takes ten seconds on a
  128 KiB file of that shape and nine minutes on a 1 MiB one; a debug
  build, as a Dangerfile usually is, is slower.
- **It can refuse honest source**, rarely: 513 comparisons at one level
  of brackets with no `{`, `}`, `;` or assignment between them there, or
  in brackets inside it once a file's closes have taken back 2,048
  comparisons and other shapes, and so 513 keywords, as 257 lines of
  `#expect(try await f())` hold; 513 lines in a row that each end in a
  regex literal holding a `?`, or a word it counts, as in
  `let r = /a ? b/`, a run of regex literals holding
  an unescaped `[`, a `/…/` literal followed on its line by `/*`,
  `"""` or a `#/` that ends it, even a comment closed on that line, one
  inside a multi-line string's interpolation, one whose braces don't
  nest, such as `/\}/`, or with a directive after its start on its line,
  one holding a `"` or `` ` `` it doesn't close with another after it on
  its line, or ending in `#/` with a `/#` after it, one holding a `"`
  and then `\(` with a brace after it, as in `/"\(\d{2}\)"/`, and one whose
  closing slash follows an escaped one, as in `/https:\/\//`, with code
  after it on its line, one in a string's interpolation whose
  parentheses don't balance, as in `"\(s.contains(/\(/))"`, a `#/…/#`
  one inside a multi-line string's interpolation, a version block with
  syntax errors and a line such as `let half = total/2 /* rounds down */`
  in it, an `else if` chain of more than 511 branches, a tuple of more
  than 512 function types, 513 `let` or `var` in a row, or, since one
  pass reads literals and comments as code, more than 512 of the words
  it counts in a multi-line string or a block comment that follows an
  `if`, `switch` or `repeat` whose block hasn't opened, or that follow
  one whose `{` comes right after an operator, as in `Foo<T>{`, where a
  closure could start. A refusal fails the rule, so please report one as
  an ordinary bug.
- **A `/…/` literal's own line, in Swift 5 mode.** The regex-line
  refusal covers the lines after such a literal, not its own. A target
  built in the Swift 5 language mode without bare-slash regex literals
  may not read a `/…/` as a regex where the parser does, so code later
  on that line can be built while the rules read it as part of the
  literal. A target in the Swift 6 mode, or one that enables the
  `BareSlashRegexLiterals` upcoming feature, reads `/…/` as the parser
  does.
- **A parse that runs out of time keeps running.** Nothing can stop the
  thread, so it holds a core until it ends or the run exits, and no other
  file is parsed meanwhile: each is refused, a failure of every Swift rule
  that reads it.
- **Its own tests are the measure.** Real files read whole, cut short and
  mutated with seeded edits, the shapes above nested tens of thousands
  deep, and each limit, in both directions.

## What counts as a vulnerability

Please report privately any Swift source, file or pull request that makes
steward-lang-swift:

- crash, trap, or read or write memory out of bounds;
- take time or memory out of proportion to the file's size, or hang;
- hide a file's declarations from a rule without refusing the file;
- read anything other than a file the pull request changed, such as the
  target of a symlink;
- put text in a finding that its rule didn't write, such as a mention or
  a link.

A file that steward-lang-swift reads differently from the Swift compiler,
without any of the effects above, is an ordinary bug: please open an
issue. So is honest source that's refused.

## Reporting a vulnerability

Report it through GitHub's private vulnerability reporting: on the
repository's **Security** tab, choose **Report a vulnerability**. The
report stays private between you and the maintainer until a fix is
published. Include the source that triggers the problem, or a way to
make it, and the steward-lang-swift version or commit.

## Supported versions

steward-lang-swift is pre-1.0, at 0.7. Fixes land on `main` and ship in
the next release; earlier releases don't get backported fixes, and a
published release is never changed.
