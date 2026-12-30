# AGENTS.md — engineering guide for Lucerne

This file orients anyone (human or AI) working on the Lucerne codebase. Read
[`lucerne-plan.md`](lucerne-plan.md) first for the *why*; this file is the *how*.
Keep it and [`PROGRESS.md`](PROGRESS.md) updated as the code evolves.

Lucerne is a native macOS application built on AppKit and TextKit 1. Its defining
feature is **100% free image placement with live text flow**: drop an image
anywhere on the page and the body text reflows around it, staying correct through
every subsequent edit. This is implemented the way the platform intends — via
`NSTextContainer.exclusionPaths` — rather than fought for. See
[`lucerne-plan.md`](lucerne-plan.md) for the full design rationale (this project
implements **Avenue A**).

> **Status:** the four core areas below are implemented and the macOS CI build +
> unit tests are green; interactive on-device QA remains required. See
> [`PROGRESS.md`](PROGRESS.md) for the live feature checklist, [`AGENTS.md`](AGENTS.md)
> for the engineering guide, and [`ANALYSIS.md`](ANALYSIS.md) for canonical forward work.

---

## What it does

1. **A simple editing surface** — type, edit, select, undo, print, save/open, on
   discrete A4 (or Letter) pages.
2. **Basic text formatting** — font, size, bold/italic/underline, color,
   alignment, line spacing, paragraph spacing.
3. **Rulers and tabs** — a horizontal ruler with draggable indent markers and tab
   stops (left/center/right/decimal).
4. **Free image placement with text flow** — drag an image to any `(x, y)` on a
   page; text wraps around its rectangle and reflows live as you edit. Drag it
   across a page boundary and it re-anchors on the page it lands on.

Built on top of those four pillars: named paragraph styles, forced page breaks,
page zoom, running **headers & footers** with page-number / date / title tokens, a
**heading navigator** sidebar, a generated **table of contents**, PDF and (lossy)
RTF/DOCX export, editable tables, ordered/unordered nested lists, Markdown table/list
export, AppleScript scripting, a welcome screen with recent documents, and crash/
draft recovery. See [`PROGRESS.md`](PROGRESS.md) for the full list.

## What this is

A native **macOS / AppKit / Swift** word processor implementing **Avenue A** of the
plan: editing on `NSTextView` with **TextKit 1**, and free image placement via
`NSTextContainer.exclusionPaths`. The mental model is **Avenue E**: a page canvas
holding one paginated text frame, plus floating objects that *punch holes* in it.

Since the Ubuntu port landed, the package is split so the AppKit-free heart —
model, `.luce` archive IO, Markdown export, lists, history, style library,
page/exclusion geometry — lives in a **`LucerneCore`** target that builds and
tests with Swift on Linux too (the AppKit targets are declared only on macOS;
`LucerneKit` re-exports the core so client code is unchanged). A native **Qt 6
port** of the whole app lives under [`linux/`](linux/README.md), with a C++
mirror of `LucerneCore` and its own exclusion-flow layout engine. The two
implementations are kept file-level compatible by the shared conformance corpus
in `Tests/Fixtures` (regenerate with `Scripts/make-fixtures.py`), which both
test suites round-trip in CI. **When you change the file format, update the
spec + both implementations + the fixtures together** — the format checklist
below now spans both apps.

## Critical environment note

This repo was authored in a **Linux container with no Swift toolchain and no
AppKit**, so the code here was **not compiled locally** during authoring. It is
written to be correct by construction and is **compile-verified by CI**
(`.github/workflows/ci.yml`, on a macOS runner) — the build and unit tests are
**green**. What CI can't check is interactive behaviour (live reflow, ruler
dragging, multi-page editing); that still needs a human on a Mac. When you change
code:

- If you are on a Mac, run `swift build` / `swift test` and fix what breaks.
- If you are not, reason carefully and start the macOS job by hand (see
  [Mac checks on GitHub](#mac-checks-on-github)). Do not claim a build
  passes that you have not seen pass.

## Architecture at a glance

```
NSTextStorage ──> NSLayoutManager ──> [NSTextContainer]  (one per page, identical size — D1)
                        │                     │
                        │                     └── exclusionPaths  (one set per page)
                        │
                  drives layout / pagination
                        │
            [PageTextView]  (one NSTextView per container, shares the layout manager)
                        │
            PageContainerView  (one per page: white page, margins, hosts text view + images)
                        │
              PageCanvasView  (stacks pages vertically inside an NSScrollView)
```

- **One** `NSTextStorage` and **one** `NSLayoutManager` for the whole document.
- **N** `NSTextContainer`s, one per page, all the same size (D1). Text flows from
  container *i* into container *i+1* automatically — that *is* pagination.
- **N** `NSTextView`s, one bound to each container, all sharing the layout manager.
  This is Apple's documented multi-page pattern.
- Floating images are **subviews** of the per-page `PageContainerView`, which is
  `isFlipped = true` so its coordinate system matches the model (origin top-left,
  y down). An image's view frame in that page == its model `frame` directly.

### The hard feature, concretely

For a page-anchored object on page *p* with page-relative `frame` `(x,y,w,h)` and
`standoff` *s*:

1. Convert to that page's **text-container coordinates** by subtracting the page
   margins: `cx = x - marginLeft`, `cy = y - marginTop`.
2. Inflate by the standoff: exclusion rect = `(cx - s, cy - s, w + 2s, h + 2s)`.
3. Build an `NSBezierPath` and assign it to `container[p].exclusionPaths`.
4. The layout manager reflows text around it; overflow pushes onto later pages.

All of this lives in `Layout/ExclusionPathController.swift`. The rect↔container math
is in `Layout/PageMetrics.swift`. Geometry is unit-tested without a GUI.

## Why TextKit 1 (not TextKit 2)

The plan calls this out: `exclusionPaths` are battle-tested in TextKit 1, and the
multi-container "one layout manager, many containers" pagination model is a TextKit
1 idiom. We force TextKit 1 compatibility by **constructing and owning the
`NSLayoutManager` ourselves** and attaching it to the text storage; an `NSTextView`
that is handed an explicit `NSTextContainer`/`NSLayoutManager` stays on the TextKit
1 path. Do not call TextKit-2-only APIs (`textLayoutManager`, `NSTextLayoutManager`)
on these views.

## Source map

| Path | Responsibility |
|---|---|
| `Sources/Lucerne/main.swift` | `NSApplication` bootstrap |
| `Sources/Lucerne/AppDelegate.swift` | app lifecycle, welcome/about, document controller |
| `Sources/Lucerne/MainMenu.swift` | programmatic menu bar (File/Edit/Format/Insert/View) |
| `Sources/Lucerne/WelcomeWindowController.swift` | start screen (recents + New/Open/Sample) |
| `Sources/Lucerne/AboutWindowController.swift` | custom About window with the app icon |
| `Sources/LucerneKit/Model/` | Codable `document.json` model + Markdown export |
| `Sources/LucerneKit/Text/` | model ⇆ `NSAttributedString` bridge (`.lucerne*` attributes) |
| `Sources/LucerneKit/Layout/` | page metrics, pagination, exclusion paths |
| `Sources/LucerneKit/Views/` | canvas, page views, text views, ruler, navigator, sheets, floating images, app-global palette adapters, the style editor panel + Style Library window |
| `Sources/LucerneKit/IO/` | `MiniZip`, `.luce` archive read/write, version history, the global style library (`styles.json`), `NSDocument`, printing |
| `Sources/LucerneKit/Document/` | `EditorController` + window controller tying model↔views together |
| `Sources/LucerneKit/Support/` | small AppKit helpers (color↔hex, image↔data, geometry bridge) |

The macOS `LucerneKit` target depends on [RigiUI](https://github.com/L-K-M/Rigi)
and re-exports its classic control, window/palette chrome, status bar, and picker
types. Rigi owns their presentation; Lucerne keeps document targeting, item
tables, style/library commands, and preview/undo transactions. Follow Rigi's
interface guidelines when composing new UI.

Swift package dependencies:

- [RigiUI](https://github.com/L-K-M/Rigi) — classic controls, window and palette
  chrome, status bar and searchable pickers for the macOS UI; pinned by revision.
- [Updraft](https://github.com/L-K-M/Updraft) — GitHub release checking;
  `UpdraftCore` gives `LucerneCore` `SemanticVersion` on every platform, and
  `UpdraftKit` provides the macOS app's `UpdateChecker`. Pinned by tag
  (`v0.1.0`, up to the next minor).

The Linux core has no Rigi dependency, but it does link UpdraftCore.

### Feature subsystems (all on the core pipeline above)

- **Headers & footers** are *repeated margin content*, not part of the shared
  `NSTextStorage`. `EditorController` resolves `{page}{pages}{date}{title}` tokens
  per page and `PageContainerView` draws them in the top/bottom margins. Model:
  `header`/`footer` (`PageFurniture`, three zones). Edited via `HeaderFooterSheet`.
- **Heading navigator** (`NavigatorView`): `EditorController.headingOutline()` scans
  body paragraphs for heading style roles; clicking scrolls via `revealHeading`.
- **Printed table of contents**: `insertOrUpdateTableOfContents()` generates a block
  of paragraphs (a `toc` style role) with right-aligned page numbers, converged over
  a ≤3-pass relayout loop because inserting it shifts the very page numbers it lists.
  It is ordinary paragraphs in the model — no special block type.
- **Version history** (`IO/DocumentHistory.swift`): each save appends a dated
  Markdown snapshot under `history/` in the `.luce`, thinned with age
  (`HistoryPruner`) so accidentally-deleted prose is recoverable by unzipping.
- **Tables** (`NSTextTable`): each cell is a paragraph carrying a `Paragraph.cell`
  descriptor; `AttributedStringBuilder` regroups same-`table` cells into one shared
  `NSTextTable` (deriving the column count) and the reader maps the blocks back. The
  body stays a flat paragraph list — no nested block type in the model or file.
- **Lists** use an optional `Paragraph.list` descriptor independent of the paragraph
  style. Consecutive paragraphs with the same list id form a list; `ListMarkers`
  derives bullets/numbers by level, and `ListMarkerLayoutManager` draws them in a
  hanging-indent gutter without inserting marker text into the canonical body.
- The structural features that need page numbers lean on the shared
  `EditorController.pageNumber(forCharacterAt:)` glyph→page primitive.

## Conventions

- **Units are points (1/72")** everywhere, matching the file format and TextKit.
- **Coordinate origin is page top-left, y down.** Page/container views are
  `isFlipped`. Convert at view boundaries, never in the model.
- The **model is the source of truth for structure**; the live `NSTextStorage` is
  the source of truth for text *while editing*. On save we read the text storage
  back into the model (`Text/AttributedStringReader`). Paragraph style *roles* are
  carried as a custom attribute (`.lucerneStyleRole`) so they survive round-trips
  instead of being guessed from font size.
- Custom attributed-string keys live in `Text/LucerneAttributes.swift`.
- **Style definitions are baked into the storage at apply time.** Editing a
  definition must re-apply it (`EditorController.applyStylesheetChange`, the S3
  engine in STYLES.md) — never mutate `model.styles` for an in-use role without
  it, or the next save pins the old look as overrides on every paragraph.
- Prefer small, testable free functions for math; keep AppKit out of `Model/`.

## Gotchas / known limitations (keep this honest)

- **Cross-page selection** is not unified: each `NSTextView` owns selection within
  its own page (a property of the shared-layout-manager pattern). Editing within a
  page is full-featured. Unifying selection across pages is future work.
- **Image overhang at page boundaries**: v1 clips a floating image to its page
  bounds. The plan permits overhang; revisit if desired.
- **Irregular (alpha) wrap** is modeled (`wrap: "irregular"`) but currently falls
  back to the bounding rectangle. Rectangular wrap is the supported path.
- **MiniZip** writes *stored* (uncompressed) entries — fine because images are
  already compressed and text is tiny — and reads stored + deflate (via the
  `Compression` framework). It is not a general-purpose ZIP library.
- **Printed ToC** draws its dotted leader as *measured text* — a run of `.`
  characters sized to fill the line to the right-aligned page number, because Cocoa's
  `NSTextTab` has no leader fill — and it goes stale as the document changes until you
  re-run the command.
- **Headers/footers** are edited in a dialog; clicking into the margin to edit them
  in place is future work (the model already supports the three zones).
- **Tables** are v1: Insert ▸ Table… makes an editable `NSTextTable` grid that flows
  with the text, with insert/delete row & column, ↑/↓ cell navigation, Select Table,
  cell merging (spans), and column resize (drag the ruler dividers; widths persist as
  `cell.width`) — all via Format ▸ Table or the context menu. Deferred: page-boundary
  splitting relies on TextKit row-breaking (a single row taller than a page can't
  split); structural row/column edits reset merged cells (they rebuild a full grid);
  the current v0.5 structural rebuild assumes one paragraph per cell (pending PR #44
  addresses preservation). **Lists** are shipped through custom marker drawing rather
  than `NSTextList`; markers are preserved in `.luce`, Markdown, PDF, and print, but
  RTF/DOCX currently omit them, fixed gutters can crowd large labels, and marker
  accessibility/performance need follow-up. See `ANALYSIS.md` and `docs/roadmap.md`.

Canonical forward work lives in [`ANALYSIS.md`](ANALYSIS.md), the concise product
summary is [`docs/roadmap.md`](docs/roadmap.md), and the shipped-feature checklist is
[`PROGRESS.md`](PROGRESS.md).

## Adding a feature — checklist

1. If it touches the file format, update the `Sources/LucerneCore/Model/`
   structs **and** `docs/file-format.md` (overview) **and**
   `docs/luce-format-spec.md` (the normative spec + JSON Schema) **and** the
   Qt port's mirror (`linux/src/core/Model.h` + `Coding.cpp`) **and** the
   shared fixtures (`Scripts/make-fixtures.py` → `Tests/Fixtures`), and bump
   `formatVersion` if the change isn't backward compatible. The spec is the
   contract third-party tools build against — keep it exact.
2. If it affects layout, add/adjust a geometry test in `Tests/`.
3. Update `PROGRESS.md` (and this file if architecture shifts).
4. On a Mac: `swift build && swift test`. Otherwise start the macOS job by hand.
5. Update `ANALYSIS.md` when work resolves, adds, or reprioritizes live backlog.

## Licensing

- This repository has no LICENSE yet; do not add license claims for the
  project's own code (Info.plist, metainfo, a deb `copyright`, the README).
- Before adding a dependency, linked library, vendored file or bundled asset
  (fonts, images, icons, data), confirm its license allows redistribution in
  the `.app`, `.deb`, Flatpak and AppImage, and ship its notices in each
  artifact that carries it. Never vendor third-party code without its license
  file. Today the AppImage bundles third-party system libraries; the macOS app
  embeds the first-party RigiUI and Updraft packages (both public domain,
  Unlicense), whose license requires no attribution notice.
- `Scripts/appimage-notices.py` adds the AppImage's notices from the libraries
  linuxdeploy actually bundled (`usr/share/doc/lucerne/Third-Party-Notices.txt`
  and `SOURCES.txt`, each package's `copyright`, the referenced
  `common-licenses` texts) and fails on any file it cannot attribute. Record
  Lucerne's own files and any gaps in `linux/packaging/appimage-notices.json`
  with a reason. Keep the CI and release checks of those files passing.

## Mac checks on GitHub

GitHub has few Mac machines, so its Mac jobs run only for releases and when
started by hand: `gh workflow run ci.yml --ref <branch>`. On pull requests
they are skipped. After changing code that only a Mac can build, run the build
and the tests on a Mac before merging, or start the job by hand and wait for
it.

<!-- shared-rules:start -->

## Working practices

- Follow explicit task instructions over the default workflow below.
- Writing the code is not finishing the task. A task is finished when
  its changes are merged to main through a PR that passed CI and review,
  or when the user explicitly accepts a different end state.
- Start every task on current code. Fetch first, then cut the task
  branch from origin/main — never from a stale local branch or an old
  checkout. To continue existing work, rebase or merge the latest
  origin/main into it before editing. Never overwrite existing work to
  update.
- Resolve ambiguity before making consequential changes. State low-risk
  assumptions; ask when scope, safety, or expected behavior is unclear.
- Keep changes focused. Do not modify unrelated code, formatting, or comments.
- Prefer surgical edits over whole-file rewrites when the result is equivalent.
- Stage only intended files. Inspect the diff before committing.

## Communication

- Be concise, factual, and direct. Preserve necessary context and uncertainty.
- Avoid praise, motivational filler, emojis, and em dashes in new prose.
- Address the reader directly in user-facing copy.
- Report what was verified and what remains unverified. Never imply that an
  unavailable check passed.

## Code design

- Prefer early returns and shallow nesting. Separate logical blocks with
  blank lines.
- Use descriptive constants or enums for meaningful or repeated values.
  Use existing standard definitions for protocol/specification constants.
  Keep obvious, one-off values inline.
- Use enums for behavioral modes that would otherwise require ambiguous
  boolean arguments.
- Default members to private. Widen visibility only for required consumers,
  and review the change as an API design decision.
- Follow the repository's declared dependency boundaries. UI and controllers
  must use application services rather than directly accessing databases,
  subprocesses, sockets, or other low-level mechanisms.
- Encapsulate low-level mechanics behind domain-oriented interfaces.
- Reuse genuinely shared logic. Avoid speculative abstractions and layers
  that only forward calls.
- Prefer pure functions for business rules and immutable data where practical.
  Isolate side effects; document non-obvious state ownership or synchronization.
- Explain non-obvious intent, constraints, and tradeoffs in comments.
  Do not narrate obvious code. Add examples or diagrams when they clarify it.

## Validation and errors

- Validate untrusted input at entry points. Where practical, represent valid
  states in types and enforce persistent invariants in database schemas.
- Represent absence and failure explicitly.
- Use assertions for internal programming invariants, not external-input
  validation or required runtime error handling.
- Prefer explicit, actionable errors over silent failure or undocumented
  fallback. Document intentional recovery behavior.
- Never report a skipped or failed operation as successful.

## Bug fixes

1. Identify the root cause and define an observable success criterion.
2. Add a regression test and observe the relevant failure before fixing it.
3. Implement the fix and observe the test passing.
4. Check surrounding behavior for regressions and architectural consistency.

If an automated regression test is impractical, document the reproduction
and verification procedure. State any inability to reproduce the failure.

## Verification

- Run relevant tests and lint after changes.
- Choose coverage by affected behavior and risk, not patch size.
- Use integration or end-to-end tests for critical workflows and boundaries;
  test isolated business rules at the lowest effective level.
- Run broader suites for cross-cutting or high-risk changes, and the full
  required release checks before releasing.
- Validate the requested command, options, platform, and configuration.
  Unrelated green CI is not proof that the reported problem is fixed.
- Recheck after the final edit. Distinguish local checks from CI results.

## Commit messages

- Use a capitalized, imperative subject without a final period.
- Target 50 characters; never exceed 72.
- Separate the subject and body with one blank line.
- Wrap body text at 72 characters.
- Explain what changed and why. Leave implementation mechanics to the code.

## Implementation and review

Unless explicitly instructed otherwise:

1. Work on a focused branch cut from the latest origin/main and open a PR
   against main before reporting the task as done.
2. Inspect CI results and completed review feedback for the latest commit.
   A successful reviewer job does not mean the review found no problems.
3. Address important findings or explain why they do not apply. Handle minor
   findings according to the stopping rules below.
4. Evaluate each fix in the surrounding project, add regression coverage,
   and rerun affected checks before pushing.
5. Repeat until a stopping criterion is met.
6. Merge without asking again once the stopping criterion is met, required
   checks pass on the latest commit, and no unresolved blockers or required
   human review requests remain.

### Reviewer context limits

The automated PR reviewer does not see the user's original prompt or
conversation. It may suggest changes that go against or beyond what the
user asked for. Do not implement such suggestions. Note each conflict and
report it to the user at the end of the thread.

### Automated review stopping rules

Judge findings by verified impact, not the reviewer's severity label.
Important findings concern correctness, security, data loss, broken builds,
or materially degraded behavior/performance.

Track completed review rounds and consecutive rounds without important
findings. Reruns of the same revision and integration failures do not count.

- No applicable actionable feedback: finish immediately.
- First minor-only round: optionally fix worthwhile, low-risk findings.
  Do not manufacture another push merely to obtain another review.
- Two consecutive rounds without important findings: stop responding to
  automated nitpicks, even if actionable minor suggestions remain.
  Defer worthwhile leftovers rather than continuing the cycle.
- A confirmed important finding resets the minor-only streak. Address it
  and verify the fix before continuing.

After ten completed rounds, enter stabilization:

- Stop optional cleanup, refactoring, and nitpick fixes.
- One completed review without confirmed important findings is sufficient
  to finish, even if minor suggestions remain.
- Continue only for confirmed important defects. If resolving them stalls,
  report the blockers rather than continuing indefinitely.

These limits end optional automated-feedback work. They do not waive
confirmed blockers, unresolved human review requests, or required checks.

### Reviewer integration failures

After two consecutive reviewer-integration failures, stop and report the
review gap. Do not treat failures as approval. An explicit user instruction
may waive review; report that waiver rather than claiming review passed.

## Ending a task

- A task ends with its changes merged to main — not with code written,
  and not with a PR merely opened. An open PR is work in progress:
  monitor CI on the latest commit, address review findings per the
  stopping rules, and merge once the criteria are met.
- Never finish with uncommitted changes or unpushed commits in the
  worktree. Commit, push, and open or update the PR first.
- If a step is impossible (missing push access, CI failure, reviewer
  outage), report the exact blocker instead. Never present unreviewed or
  unmerged work as finished.
- Before finishing, confirm: the requested behavior is implemented
  without unrelated changes; relevant checks pass on the latest code;
  important review findings are addressed or rejected with reasons;
  deferred suggestions, remaining risks, and validation gaps are
  disclosed.
- The final response states where the work stands: branch, PR, CI
  status, review rounds completed, and whether it is merged.

<!-- shared-rules:end -->
