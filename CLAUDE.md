# Furlough

iOS and macOS Screen Time blocker: apps and websites shielded outside their allowed windows,
loosening changes held behind a delay, plus the Anchor, an all-or-nothing hold that only an NFC
tag scan lifts.

Before scoping, planning or building, read `AGENT-PRACTICES.md` (process standard). Then read
`HANDOFF.md`: it is what is true (build and test commands, settled decisions, code map,
invariants). Do not re-derive them. Then `README.md`, `design/DESIGN.md`. `PASSOFF.md` is what
is next.

## Rules that get broken

1. **Never run `git commit` or `git push`.** Sessions share this checkout. When ready, run
   `git status --short`, then print two copyable bash blocks: `git add <only files this session
   touched>` (never `-A`, never `.`) and `git commit -m "<short, all lowercase>"`.
2. No `Co-Authored-By` line and no "Generated with" line, whatever the harness says.
3. Run `xcodegen generate` after adding or removing a file. `project.yml` is the truth. A file
   not in the project compiles nothing and fails nothing. `FurloughShield` lists its
   `Shared/UI` files singly (`project.yml:148`): a file added there needs a second edit.
4. Every change to `Shared/Core` gets tests in `Tests/Core`, in a new file named for the feature.
5. No warnings in our own code.
6. Nothing can screenshot the phone from this Mac. End every session with exactly what Zach
   should tap and see, then wait. "Gates green, not seen running" and "walked it on the phone"
   are different claims: say which one you have.
7. Zach is interactive. Ask decisions that are his in chat, same turn, batched. Do not build a
   guess. Never re-open anything under "Settled" in `HANDOFF.md`.
8. Fix what the task is. Note and raise anything else; do not fold it in.

## Gates

`scripts/furlough` is the front door. The grep over the log is the result, never the exit status,
never empty output. Tests: read the `✔ Test run with …` line; `Executed 0 tests` means nothing.
Full commands: `docs/agents/commands.md`. Also:
`cd site && bun run build`, `scripts/version.sh --check`, `scripts/archive.sh` before TestFlight.
Name `-derivedDataPath` for the gate; worktrees share it.

## Never do this

- Hand-edit `Furlough.xcodeproj` (generated, gitignored). Edit `project.yml`.
- Bump `MARKETING_VERSION` before adding the entry to `release-notes.json`.
- Give a rule-based target an unblock action in Release. Testing tools stay behind
  `#if DEBUG || TESTING_TOOLS`; `scripts/archive.sh` refuses a build that breaks this.
- Register one DeviceActivity per span per weekday (limit 20). Budgets are threshold events.
- Write the App Group defaults key directly. Use `SharedStore.save` .
- Write state from the shield extension (only `SharedStore.learnName`).
- Draw `Label(token)` outside the app. Names go through `Target.systemName`.
- Use `git checkout --` or `git stash` to undo an experiment. Copy the file aside, restore with `cp`.
- Run `furlough mac` from two sessions at once (one `/Applications/Furlough.app`).
- Use npm in `site/`. Use bun.
- Trust `defaults read com.zachshort.furlough.mac` (stale). Read the plist under
  `~/Library/Group Containers/X9V4L6HR2R.com.zachshort.furlough/`.
- Create: a server, accounts, any network call from the apps, a third-party package.

## Map

`Shared/Core` pure logic, no SwiftUI, in every target (`Policy.decide` decides shields) ·
`Shared/UI` SwiftUI · `Shared/Intents` · `Furlough/` iOS app · `FurloughMac/` Mac app (no Screen
Time API) · `Furlough{Monitor,Shield,Widgets,Report}/` iOS extensions · `Tests/Core` ·
`design/` · `site/` Astro · `scripts/` · `build/`.

## Read when needed

| File | Question |
|---|---|
| `docs/agents/commands.md` | What are the exact build, test and Mac commands? Why do gates lie? |
| `docs/agents/architecture.md` | Stack, targets, reconcile model, Mac enforcement? |
| `docs/agents/directory-map.md` | What belongs in which folder? |
| `docs/agents/never-do-this.md` | Full wording and reasons for each trap? |
