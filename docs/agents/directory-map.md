# Directory map

Moved from CLAUDE.md. Full table of what belongs in each folder and what does not.

| Path | Belongs here | Does not |
|---|---|---|
| `Shared/Core/` | Pure model and logic compiled into every target: `Models`, `Policy`, `SharedStore`, the anchor, the link, the record | Anything importing SwiftUI |
| `Shared/UI/` | SwiftUI both apps draw: `Theme`, `Hourglass`, `WeekGrid` | Logic worth testing, that goes to `Core` |
| `Shared/Intents/` | App Intents and the Focus Filter, both platforms |, |
| `Furlough/` | The iOS app: `Model/AppModel.swift`, `Views/` | Anything the Mac also needs |
| `FurloughMac/` | The Mac app and its own enforcement | Screen Time API calls, unavailable there |
| `FurloughMonitor/` `FurloughShield/` `FurloughWidgets/` `FurloughReport/` | The iOS extensions | State writes, except the shield's one name key |
| `Tests/Core/` | Swift Testing suites over `Shared/Core`, macOS, no host app | Anything needing a device |
| `design/` | Design docs, the store listing, the puck | Closed work, that goes to `~/Developer/zach-short/archive/furlough/` |
| `site/` | The Astro marketing site | App code |
| `scripts/` | `furlough` and the shipping scripts |, |
| `build/` | Derived data, logs, archives, all gitignored | Anything worth keeping |
