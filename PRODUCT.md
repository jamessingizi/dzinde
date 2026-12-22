# Product

<!-- impeccable:product-schema 1 -->

## Platform

adaptive

## Stack

Pure native Swift 6 / SwiftUI macOS application (`DzindeMac`) backed by a portable Swift SQLite core package (`DzindeCore`) using system `libsqlite3`, `MapKit`, `WebKit`, and Apple platform frameworks. Phase 1 ships the native macOS app respecting Apple Human Interface Guidelines; `DzindeCore` and shared SwiftUI components carry forward directly to future iOS/iPadOS apps, while a clean repository and sync-log abstraction prepares for future Windows, Linux, Android, and Web clients.

## Users

Primary users are both everyday family historians building and sharing their family story and serious genealogical researchers migrating from legacy desktop tools (RootsMagic, Gramps, Family Tree Maker, Legacy). They work at their desk over long, focused sessions—entering relatives, verifying historical records, inspecting multi-generational trees, attaching photos and citations, and resolving conflicting dates or duplicate entries.

## Product Purpose

Dzinde (Shona for "main root") is a private, local-first genealogy studio that makes researching, organizing, and exploring family history genuinely intuitive without sacrificing archival rigor. Success means a first-time user can immediately import a tree or add family members, navigate generations effortlessly, and understand relationships at a glance—while experienced researchers can inspect citations, source templates, shared witnesses, hierarchical historical places, tags, quality audits, and publication-grade reports via clean progressive disclosure.

## Positioning

Unlike RootsMagic (feature-deep but trapped in an antiquated, dialog-heavy UI) and Gramps (flexible data model with steep, fragmented GTK workflows), Dzinde delivers full archival compatibility with both ecosystems—native `.rmtree` SQLite files, GEDCOM 5.5.1/7.0, and Gramps `.gramps`/`.gpkg` XML—inside a modern, cohesive, macOS-native studio built from day one on a sync-ready data boundary.

## Operating Context

- Long desktop research sessions comparing historical records, family narratives, maps, and tree structures side-by-side.
- Offline-first local ownership of family files (`.rmtree` databases), with optional internet use only when the user explicitly geocodes places, views maps, opens WebSearch links, or (in a future release) enables cloud/web sync.
- Frequent switching between big-picture tree navigation (Pedigree, Family, Fan, Descendants, Timeline, Map) and focused record editing (Facts, Sources/Citations, Places, Notes, Media, Associations, Tasks).
- Interoperability with existing family archives via `.rmtree`, `.ged` (GEDCOM 5.5.1/7.0), `.gramps`/`.gpkg`, and `.rmbackup`.

## Capabilities and Constraints

This is the intended scope. [FEATURES.md](FEATURES.md) says what the app does today.

- **Database & File Format:** Native read/write compatibility with the 32-table RootsMagic 11 `.rmtree` SQLite schema (including custom `RMNOCASE` collation, 24-character genealogical `Date` / 64-bit `SortDate` encoding, `UTCModDate` Delphi timestamps, source/citation `Fields` XML, group ID ranges, and `ConfigTable` settings).
- **Interchange Formats:** GEDCOM 5.5.1 / 7.0 import & export (with privacy controls for living and private records), Gramps `.gramps` / `.gpkg` XML import & export, and `.rmbackup` backup/restore.
- **Gramps-Inspired Strengths:** Hierarchical historical places (enclosed-by chains and historical naming), reusable notes and color-coded tags across records, rich interactive visual views (Pedigree, Family Group, Fan Chart, Descendants, Lifespan Timeline, Map), and customizable dashboard widgets on Home.
- **RootsMagic-Inspired Research Depth:** Full person/family/fact editing, shared facts/witnesses with role sentences, source templates & citation quality, media gallery, research tasks & logs, associations (FAN club), DNA matches & health history, 30-criterion advanced search + find-everywhere + search-and-replace, data quality tools (Problem List, DataClean, Duplicate Search & Merge, Relationship & Date calculators), and printable HTML/PDF reports & books.
- **Sync-Ready Architecture (Deferred Sync Transport):** Every core entity carries stable UUIDs (`UniqueID` / sync metadata) and writes structured local change entries (`ChangeTable` + sync journal table/metadata compatible with `.rmtree`) behind a clean repository/sync protocol so a future web app sync engine plugs in without schema rewrites. Network sync itself is deferred to a later phase.
- **Multi-Platform Roadmap:** Phase 1 is macOS (native Apple HIG). Future phases port to iOS/iPadOS (reusing `DzindeCore` + SwiftUI), Windows, Linux, Android, and Web, adapting each surface to its native OS design language.
- **Undecided Facts:** Cloud sync backend protocol/provider, user authentication model, and collaborative multi-user conflict policy are deferred to the future web-sync phase.

## Brand Commitments

- **Name:** Dzinde ("main root" in Shona).
- **Mark:** [packaging/icon.svg](packaging/icon.svg) (drawn to `packaging/icon.png` and the app's `icon.png`) — a parchment letter D on forest green, with a main root cut into it.
- **Anti-Reference:** Explicitly rejects legacy 1990s/2000s genealogy UI clutter (dense modal cascades, nested toolbars, cramped gray forms, non-native webview chrome) as seen in version 1 and incumbent desktop tools.

## Evidence on Hand

- Swift engine and its tests: `Sources/DzindeCore`, `tests/DzindeCoreTests`.
- Version 1, the earlier Python app with a web interface, for features not rebuilt yet (such as the other 41 reports): commit `70d39f6`.
- What works today, compared with RootsMagic 11: `FEATURES.md`.
- Sample genealogy dataset: `samples/hartwell.ged` (multi-generational Hartwell family with births, deaths, immigration, occupations, places with coordinates, notes, sources, citations, repositories, alternate names).
- Reference application disk images in workspace: `RootsMagic-11.dmg`, `Gramps-Arm-6.0.8-1.dmg`.
- Existing brand icon: `packaging/icon.png`.

## Product Principles

1. **Clarity First, Depth on Demand:** Everyday tasks (browsing trees, viewing a relative's life story, adding a parent/spouse/child, attaching a photo) feel effortless; advanced archival tools (citation templates, witnesses, proof arguments, batch data cleaning) reveal themselves cleanly without cluttering the primary workspace.
2. **Native Platform Fluency:** Respect macOS Human Interface Guidelines completely—native window chrome, sidebar/inspector geometry, toolbar controls, menus, keyboard shortcuts, typography, Light/Dark appearances, and smooth 120Hz canvas interactions.
3. **Zero-Friction Archival Interoperability:** Open and save real `.rmtree` files directly while importing and exporting GEDCOM and Gramps archives cleanly without data loss.
4. **Local Ownership, Sync-Ready Core:** Users always own their data locally on disk; clean UUIDs, immutable-friendly change logs, and a repository boundary make future web sync first-class rather than bolted on.
5. **Visual Discovery Over Form Filling:** Family history comes alive through interactive trees, fan charts, timelines, maps, and readable narrative summaries—not endless modal dialogs.

## Accessibility & Inclusion

- Full keyboard navigation across sidebar, person index, tree views, inspector, command palette (`⌘K`), and forms, honoring standard macOS shortcuts (`⌘N`, `⌘O`, `⌘F`, `⌘,`, `⌘1–⌘7`, `⌘[`, `⌘]`, `⌘P`).
- Respect macOS system accessibility settings: Light & Dark Mode, Increased Contrast, Reduce Motion, and Dynamic/system text scaling with ≥4.5:1 contrast for body copy and ≥3:1 for large text and UI controls.
- VoiceOver labels and logical focus order on interactive canvases, cards, and inspector rows.
