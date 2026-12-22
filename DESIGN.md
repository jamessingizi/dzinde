---
name: Dzinde
description: A calm, native Mac studio for family history
colors:
  canvas: "#F7F5F0"
  canvas-dark: "#131715"
  surface: "#FFFFFF"
  surface-dark: "#1B211E"
  hairline: "#DFDAD0"
  hairline-dark: "#2E3833"
  ink: "#1B231E"
  ink-dark: "#EEF2EE"
  ink-secondary: "#556059"
  ink-secondary-dark: "#A0ACA4"
  root-green: "#266D4E"
  root-green-dark: "#5BC496"
  paternal-slate: "#356585"
  paternal-slate-dark: "#72A9CF"
  maternal-terracotta: "#9F553B"
  maternal-terracotta-dark: "#DA8E72"
  ochre: "#925D12"
  ochre-dark: "#E4AE56"
  crimson: "#AE3333"
  crimson-dark: "#E87676"
typography:
  display:
    fontFamily: "New York, serif"
    fontSize: "30px"
    fontWeight: 600
  title:
    fontFamily: "New York, serif"
    fontSize: "20px"
    fontWeight: 600
  narrative:
    fontFamily: "New York, serif"
    fontSize: "14px"
    fontWeight: 400
  body:
    fontFamily: "SF Pro Text, system-ui"
    fontSize: "13px"
    fontWeight: 400
  caption:
    fontFamily: "SF Pro Text, system-ui"
    fontSize: "10px"
    fontWeight: 400
rounded:
  control: "8px"
  row: "10px"
  card: "12px"
spacing:
  xs: "4px"
  sm: "8px"
  md: "12px"
  lg: "16px"
  xl: "24px"
components:
  card:
    backgroundColor: "{colors.surface}"
    rounded: "{rounded.card}"
    padding: "16px"
  person-card:
    backgroundColor: "{colors.surface}"
    textColor: "{colors.ink}"
    width: "180px"
    height: "66px"
---

# Design System: Dzinde

The tokens live in `Sources/DzindeMac/Theme.swift`. Change them there first, then here.

## Overview

**Creative North Star: "The Herbarium Studio"**

A pressed-plant archive on a quiet desk: warm paper, dark ink, one living green. The family is the specimen and the app is the mount, so controls stay standard and quiet.

Everything a Mac already does well is left to the Mac: sidebar, toolbar, menus, sheets, tables, search fields, save panels. Dzinde's own drawing is kept for what only a family tree needs: the pedigree, fan chart, descendant list and lifelines.

It rejects the grey boxes and stacked dialogs of older genealogy software, and equally the generic blue web dashboard.

**Key Characteristics:**
- Native controls and SF Symbols throughout
- Parchment by day, deep forest slate at night
- Serif only for people's names, titles and life stories
- Everyday things first; evidence and record-keeping one tab further along

## Colors

Warm neutrals with one accent. Every colour has a light and a dark value and follows the system appearance.

### Primary
- **Root Green** (#266D4E, dark #5BC496): actions, selection, links and the focused person.

### Secondary
- **Paternal Slate** (#356585, dark #72A9CF) and **Maternal Terracotta** (#9F553B, dark #DA8E72): lines of descent, portrait rings, lifelines. Slate also marks grouped places on the map.

### Tertiary
- **Ochre** (#925D12, dark #E4AE56): needs a look. **Crimson** (#AE3333, dark #E87676): errors.

### Neutral
- **Parchment** (#F7F5F0, dark #131715): the canvas behind trees and editors.
- **Surface** (#FFFFFF, dark #1B211E): cards, lists, the inspector.
- **Hairline** (#DFDAD0, dark #2E3833): borders and rules.
- **Ink** (#1B231E, dark #EEF2EE) and **Secondary Ink** (#556059, dark #A0ACA4).

### Named Rules
**The Lineage Rule.** Slate and terracotta mean father's side and mother's side, or male and female. They always come with a word, a label or a position, never colour alone.

**The Contrast Rule.** Text reaches 4.5:1 on canvas, surface and tinted fills, in both appearances.

## Typography

**Display Font:** New York. **Body Font:** SF Pro, at the system text styles.

### Hierarchy
- **Display** (semibold, 30–34pt): tree name on Home, app name on the welcome screen.
- **Title** (semibold, 19–22pt): a person's name, empty-state titles.
- **Narrative** (regular, 14pt, 5pt extra leading): the life story and notes.
- **Body** (13pt): everything else. **Caption** (10pt): dates and places under a name.

### Named Rules
**The Serif Rule.** If it names a person or tells their story it may be New York. Buttons, labels, tables and forms never are.

Years and counts use monospaced digits so columns line up.

## Layout

Sidebar (205–260pt), content, and for sections about people an inspector (310–440pt). Record sections use a list (220–340pt) beside an editor. The window is 1440 × 900 by default and never smaller than 1000 × 640. Inspector padding is 16pt, with 24pt between groups.

The pedigree opens centred on the focused person, with ancestors to the right and spouse and children below.

## Elevation & Depth

Nearly flat. Depth comes from surface on canvas and a 1pt hairline. Home cards add one soft shadow (black 4%, 8pt blur, 2pt down). Only transient messages use material and a stronger shadow.

## Shapes

Continuous corners: 8pt for small controls, 10pt for tree cards and messages, 12pt for cards. Portraits are circles. A dashed outline always means "nobody here yet, click to add".

## Components

### Buttons
System styles. Borderless buttons are root green; the default button in a sheet answers Return, Cancel answers Escape. A title ends in "…" when more input follows.

### Person card
Portrait or initials, name on up to two lines, years below. Selected: green outline (2pt) and soft green fill.

### Editors
Grouped forms that save as you type. Sheets are only for adding something or editing one fact, name or citation.

### Lifelines
A 14pt bar from birth to death with a dot per event. It fades out when the death isn't known.

### Map markers
Green for a place, slate for a group. Groups open as you zoom in.

### Empty states
One symbol, a serif title, a sentence saying what will appear, and a button when there is something to do.

## Do's and Don'ts

### Do:
- **Do** use the system control before drawing one.
- **Do** say what happened in plain words, and what was left out of an import or export.
- **Do** give every icon-only control a spoken name and a tooltip.
- **Do** honour Reduce Motion; motion here is a fade or a map zoom (0.18s) and never carries meaning.

### Don't:
- **Don't** use pink and blue boxes for women and men.
- **Don't** put a card inside a card, or a coloured bar down one side of a card.
- **Don't** give long text `.fixedSize(vertical: true)` in the inspector. It pushes the whole window up under the toolbar.
- **Don't** guess about a family. If a child could belong to two couples, ask.
