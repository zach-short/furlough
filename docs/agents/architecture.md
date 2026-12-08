# Stack and architecture

Moved from CLAUDE.md. Read before a change that touches targets, `Shared/Core`, the Mac enforcement or the stack.

## Stack

Swift 6 language mode with approachable concurrency, SwiftUI, `@Observable`, async/await.
**No third-party dependencies.** XcodeGen 2.46 generates the project from `project.yml`.
Xcode 26.6, deployment targets iOS 18.0 / macOS 15.0. State is JSON in an App Group
`UserDefaults`, no database, no migrations. Marketing site in `site/`: Astro, **bun** (never
npm), deployed to Cloudflare Pages by direct wrangler upload.

## Architecture

- **Nine targets, one project.** Two apps (`Furlough` iOS, `FurloughMac`), five extensions
  (`FurloughMonitor`, `FurloughShield`, `FurloughWidgets`, `FurloughReport`,
  `FurloughMacFilter`, `FurloughMacWidgets`) and one test bundle (`FurloughCoreTests`).
- **`Shared/Core` is pure and has no SwiftUI import.** It is compiled into every target,
  including the monitor extension, which has a hard memory limit. `Policy.swift` is the engine;
  everything that decides what is shielded goes through `Policy.decide`.
- **Everything reconciles from persisted state.** Every monitor callback, every app activation
  and every edit ends in `ShieldReconciler.reconcile`, which recomputes the shields from what is
  stored. Nothing toggles state incrementally.
- **The Mac does not use Screen Time.** Apple's FamilyControls API is `@available(macOS,
  unavailable)`, so `FurloughMac` has its own enforcement (`Model/Enforcer.swift`, Apple Events
  into the browsers, a floating shield panel, a system network extension). Shared code branches
  on `#if os(iOS)`; `ShieldReconciler.swift` and `ActivityNaming.swift` are excluded from the
  Mac targets in `project.yml`.
- **What does not exist and must not be created:** a server, an account system, a network call
  of any kind from the apps, a third-party package, an unblock action for a rule-based target in
  a Release build.
