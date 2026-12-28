# Reglass

The bars of **iOS 27** (Liquid Glass) inside the apps of jailbroken iPhones on **iOS 15.0 – 17.3.1**,
for Dopamine rootless and Dopamine RootHide. Every size and shade was measured on an iPhone SE 3
running iOS 27.0.1.

**Status: early test version, so far only tested on iOS 17.3.1.** Still to be tested: 15.6, 16.2
and 16.5.1.

## Phase 1: bars in apps
- **Tab bars** float, with a bubble that glides to the selected tab. They can shrink to one round
  button when you scroll down, until you tap it or are back at the top (off at first, a switch per app).
- **Navigation bars**: buttons on glass circles and capsules, arrow-only back buttons, and iOS 27's
  strip under the title once the page is scrolled.
- **Toolbars** float as separate glass groups.
- **Search fields** are capsules.
- The **Liquid Glass** slider (More Clear – Default – More Tinted) and **Highlights** slider.

## Phase 2: controls
- **Switches** and **sliders** in the sizes of iOS 27, in every app that uses iOS's own.
- **Pages that slide up**: rounder upper corners with a line of light.
- **Share sheet**: the same, and rounder lists; the rest stays iOS's own.
- **Look Up** and **Translate** (from selected text): the same rounder corners and line.
- **Choice bars**: fully round inside pages; in Photos, Years / Months / Days / All Photos stand on glass.
- **Menus** on glass, with the symbols on the left and no lines between the items.
- **Copy / Paste menu** as one glass capsule, with Delete; the arrow opens the rest as a menu (iOS 16 and later).
- **Keyboard**: rounder keys in one colour, an arrow on the return key, round upper corners, Safari's address field as a floating glass capsule, also at the bottom of a page. Looks only.
- **Pop-ups** on one glass panel, with the text on the left and round buttons.
- **White Text Instead of Blue**, off by default: blue text and buttons in white (black in light mode); links and tabs stay blue.

It changes nothing on the Home Screen, so it can be installed next to GlassKit 27.

## Safety
- Never loads into daemons, extensions, iOS's hidden helper apps or Dopamine.
- An app that crashes or freezes twice in a row is paused; Settings → Reglass → Try Paused Apps Again.
- Each app has its own off switch: Settings → Reglass → Applications.
- Glass never takes touches.

## Limits
- A look-alike, not Apple's renderer: real Liquid Glass bends what's behind it like a lens.
- Bars an app draws itself, and bars in the app's own colour, are left alone. So are tab bars in
  landscape and iPads.
- No Apple artwork is included. Reglass isn't made by or affiliated with Apple.

## Build
Packages come from the GitHub workflow (macOS, Xcode), which builds rootless and RootHide and checks
that the arm64e part uses the new ABI. Put `[skip ci]` in a commit message to push without building.
A Linux build (`make`) is only a compile check: phones refuse its arm64e part.
