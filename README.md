# Dzinde

Dzinde ("main root" in Shona) is a private family history app for the Mac. It opens and edits RootsMagic trees
(`.rmtree`) directly, and imports and exports GEDCOM and Gramps files. Your tree stays on your Mac.

- **See your family:** pedigree, family, fan chart, descendants, timeline and map.
- **Record it properly:** facts with sources and certainty, several names per person, photos, shared notes, tags and research tasks.
- **Check it:** possible problems, duplicate people and merging, text clean-up, a relationship calculator.
- **Share it safely:** ten printable reports, with switches to hide living people's details and leave out private records.
- **Change your mind:** undo and redo for every edit.

[FEATURES.md](FEATURES.md) lists what works, what doesn't yet, and how it compares with RootsMagic 11.

## Install

Dzinde needs macOS 14 or later. There is no ready-made download of version 2 yet, so build it (you need Xcode, with Swift 6):

```sh
packaging/macos.sh                       # builds dist/mac/Dzinde.app
cp -R dist/mac/Dzinde.app /Applications/ # quit Dzinde first, and remove an older copy
```

The app is signed for the Mac that built it. To give it to other people, sign it with a Developer ID and notarize it.

**Windows and Linux:** version 2 is Mac only for now. [Version 1.0.0](https://github.com/jamessingizi/dzinde/releases/tag/v1.0.0),
the earlier Python app, has installers for both, but it is no longer developed. Those installers don't have a later
security fix, so use them only with files you trust. The fixed source is at commit
[`70d39f6`](https://github.com/jamessingizi/dzinde/tree/70d39f6).

## Start

Create a tree, open an `.rmtree` or `.rmbackup` file, import a `.ged`, `.gramps` or `.gpkg` file, or open the sample tree.
New trees are kept in the `Dzinde` folder in your home folder. **Help › Dzinde Help** (⌘?) is a searchable guide to
everything; its text is [Manual.md](Sources/DzindeMac/Resources/Manual.md).

**Using RootsMagic too?** Opening a tree in RootsMagic after editing it in Dzinde hasn't been tested. Back up first, and
don't have the tree open in both at once.

## Privacy and network

Dzinde has no account, server or tracking. It uses the internet only for:

- the map, which loads from Apple Maps
- **Find on Map**, which sends the place name to Apple
- **Search the web**, which opens a site such as FamilySearch with the person's name and dates
- links you click

## Develop

```sh
swift build
swift test
```

| Path | Purpose |
|---|---|
| `Sources/DzindeCore` | The engine: file format, dates, sources, GEDCOM, Gramps, reports, checks and undo. No AppKit, so other platforms can use it |
| `Sources/DzindeMac` | The SwiftUI app and the user guide |
| `tests/DzindeCoreTests` | Tests |
| `packaging/macos.sh` | Builds and signs the app |
| `samples/hartwell.ged` | Sample family |
| [PRODUCT.md](PRODUCT.md), [DESIGN.md](DESIGN.md) | Who it's for, and how it looks |

A pull request or a push to `main` runs the tests. A `v*` tag also builds the app and publishes a GitHub release.

## RootsMagic templates

RootsMagic's source templates are copyrighted, so they aren't included. Trees made by RootsMagic bring their own, and those work in Dzinde.
