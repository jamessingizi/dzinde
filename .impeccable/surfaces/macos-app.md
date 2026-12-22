# Surface Brief: Dzinde macOS App

- **Scope:** Primary native macOS application (`DzindeMac`) — Welcome & File Launcher, Home Dashboard, Living Root Workspace (Pedigree, Family Group, Radial Fan Chart, Descendants, Lifespan Timeline, Map, Sortable Tables), Person Dossier Inspector, Archival Lists (Hierarchical Places, Sources & Citations, Media, Reusable Notes & Tags, Tasks), Search, Tools, Reports/Publish, Command Palette (`⌘K`), and macOS Settings (`⌘,`).
- **Mode:** Operate
- **Platform:** adaptive (Phase 1: native macOS HIG; SwiftUI + AppKit bridges, `DzindeCore` ready for iOS/iPadOS)
- **Audience:** Everyday family historians and serious genealogists researching and building family trees on macOS.
- **Job:** Navigate multi-generational lineages effortlessly, enter and verify facts/places/sources/media without modal fatigue, spot anomalies and relationships quickly, and publish archival reports—on top of native `.rmtree`, GEDCOM, and Gramps archives.
- **Constraints:** 100% Apple macOS HIG navigation, controls, menus, SF Symbols, native Light & Dark appearances, keyboard fluency, zero third-party webview chrome for primary UI, sync-ready storage boundary.

## Direction contract

- **THESIS:** Dzinde turns genealogy from dialog-heavy form filling into a calm, tactile macOS archival studio—refusing both 1990s RootsMagic/Gramps gray-box clutter and sterile SaaS blue-accent templates.
- **OWN-WORLD:** Botanical Herbarium Studio — warm mineral-parchment ground (`#F7F5F0`) with deep-forest slate Dark Mode (`#141816`), Dzinde Root Green tint (`#266D4E` / `#5AC295`), paternal slate (`#3D6B8C`) and maternal terracotta (`#A65D43`) lineage threads (never pastel pink/blue boxes), crisp SF Pro native macOS controls paired with New York serif exclusively for person titles and narrative biographies, elevated hairline cards (`1px` subtle borders, soft ambient depth), and zero decorative clutter.
- **STORY:** On launch, the user opens a `.rmtree`, imports a GEDCOM/Gramps file, or explores the bundled Hartwell sample in one click; lands in a native three-column macOS workspace where they navigate generations spatially, click any person to read and edit their life story in the trailing inspector, add parents/spouses/children directly from canvas buds, inspect places/sources/tags cleanly, and print archival reports.
- **FIRST VIEWPORT:** Native macOS `NavigationSplitView` with vibrant translucent sidebar (Home, Tree & People, Places, Sources, Media, Notes & Tags, Tasks, Search, Tools, Publish), unified macOS toolbar (Back/Forward history, view switcher segmented control, live search field, `+ Add`, Inspector toggle, `⌘K` palette), central interactive Living Root Pedigree Canvas framed over mineral parchment with crisp bezier root branches and inline "+ Add" buds, and a calm collapsible trailing Person Dossier Inspector showing the focused person's New York serif portrait header, life span, relationship badge, chronological facts, and immediate family.
- **FORM:** Botanical Herbarium Studio (grounded #1, raised with Astronomical Ephemeris chronological Lifespan Timeline and Curatorial Monograph proof seals) — seed: none (unavailable)
- **FINISH:** "unreviewed and undocumented is unfinished; this build ends with the finish review, the verdict, DESIGN.md, and every shipping raster carrying its provenance"
