# Never do this: reasons and detail

Moved from CLAUDE.md. CLAUDE.md keeps one line per trap. This file keeps the full wording.

- Never hand-edit `Furlough.xcodeproj`, it is generated and gitignored. Edit `project.yml`.
- Never bump `MARKETING_VERSION` without first adding the entry to `release-notes.json`.
- Never give a rule-based target an unblock action in a Release build. The testing tools stay
  behind `#if DEBUG || TESTING_TOOLS`, and `scripts/archive.sh` refuses a build that breaks
  this in either direction.
- Never register one DeviceActivity per span *per weekday*, iOS allows 20 activities total and
  that blows the ceiling immediately. Budgets are threshold events on the one day activity.
- Never write the App Group defaults key directly. `SharedStore.save` stamps `runtime.clock` on
  every save; bypassing it is what makes a forward clock jump stick.
- Never write state from the shield extension. Its one key is the name Screen Time gives the app
  it is covering (`SharedStore.learnName`).
- Never draw a `Label(token)` outside the app. A token is opaque in a widget, a notification and
  the Live Activity; names reach them through `Target.systemName`.
- Never use `git checkout --` or `git stash` to undo an experiment, both reach files that are
  not yours. Copy the file aside and restore it with `cp`.
- Never run `furlough mac` from two sessions at once: it removes and replaces the single
  `/Applications/Furlough.app` that the login item and the web filter both point at.
- Never use npm in `site/`. Use bun.
- Never trust `defaults read com.zachshort.furlough.mac`, the Mac's store moved into the
  team-prefixed App Group and that command shows stale data. Read the plist under
  `~/Library/Group Containers/X9V4L6HR2R.com.zachshort.furlough/`.
