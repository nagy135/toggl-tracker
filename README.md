# Toggl Tracker

An independent native macOS client for [Toggl Track](https://track.toggl.com/). Select a task, start a timer or enter exact times, and see the day as a timeline. A command-line client built into the same executable lets scripts and agents work with the same account.

## Install

Requires macOS 14 or newer and Xcode with Swift 5.10 or newer. No third-party packages. Quit any running copy before reinstalling.

```sh
git clone https://github.com/nagy135/toggl-tracker.git
cd toggl-tracker
make test
make install
open "$HOME/Applications/Toggl Tracker.app"
```

The Makefile builds a locally signed app and links its executable at `~/.local/bin/toggl-tracker`. Add that directory to your PATH or use the full path. Override the directory with `make install BIN_DIR=/path/to/bin`. For a stable signing identity, set `SIGN_IDENTITY` to an available code-signing identity.

### Preserve an approved local build

For an ad hoc installation that has already been approved for Keychain access, verify that `toggl-tracker status` reports **Read and write**. Quit the app and use `make install KEEP_ACCOUNT=1` once. The installer embeds the existing signed app unchanged as a private CLI helper. Later installs preserve that copy automatically. No Keychain settings are changed. Only use this option with your own trusted build from this project.

The GUI uses the approved helper for workspaces, time entries, and timers. A separate read-only helper, **Toggl Catalogue**, fetches workspace projects and tasks for both the app and CLI. In Settings, click **Authorize task refresh** if shown and choose **Always Allow** in the macOS Keychain dialog. The installer preserves both signed helpers across rebuilds. Catalog refreshes run without Keychain dialogs and keep the last local copy if access is unavailable.

Changing credentials, locking the Keychain or replacing a helper may require approval again. To upgrade the helpers, move the installed bundle aside, run `make install`, approve the new build and verify account access before opting in again. A helper with read-only access cannot sync. Disabling CLI access disables both helpers’ live operations.

## First launch

Start with the local demo. All entries there are synthetic and persist under `~/Library/Application Support/TogglTracker/`. Try editing the seconds on a row or starting a timer. The menu bar timer icon reopens the window.

Choose **Connect Toggl Track** and enter a personal token from your [Track profile](https://track.toggl.com/profile). The app checks access to your workspaces and saves the token in the macOS login Keychain. Choose command-line access separately. Change it later with **⌘,**. Disconnect removes the local item. Reset the token in Toggl to revoke it.

## Everyday use

The window and its dialogs follow the Mac’s light or dark appearance as it changes. If macOS cannot identify the appearance, Toggl Tracker uses dark mode.

- Choose a workspace in **Settings → Workspace** and click **Save**. Tasks and the entry editor search the same local catalog of [workspace projects](https://engineering.toggl.com/docs/track/api/projects/) and [active tasks](https://engineering.toggl.com/docs/track/api/tasks/), including tasks you have never tracked. Search by client, project or task. Previously tracked choices appear first, most recent first, followed by the remaining choices alphabetically.
- The app saves the catalog and last-use times in `~/Library/Application Support/TogglTracker/catalogue.json`. It seeds recency from 90 days of entries and remembers older uses as you browse. The app reloads the catalog on the next refresh after six hours or immediately with **⌘R**. A failed download leaves the last complete catalog available. Saving account settings or disconnecting clears the cache.
- Open History for all entries in the selected workspace that started today or in the previous 29 local calendar days. Search descriptions, clients, projects or tasks. Click a result to jump to the entry on its day. Repeated entries and inactive tasks stay visible here.
- Click **Calendar** to see a week of entries, arranged by time and colored by project. The arrows move one week at a time. Pinch over the grid or click **−** and **+** beside the week range to change the height of each hour. Click the percentage to reset to 100%. Drag up or down in an empty part of a day to select a time range in five-minute steps. Release to open **New entry** with the times filled in. The outlined calendar block follows your changes to the time, duration, date and task. Cancel restores the original calendar. Click a block to edit it or a date heading to open that day in Tracking. Click **+** beside a date to add time for that day. Calendar edits use the same local review and sync as Tracking.
- Press **⌘N** to add time. Start defaults to the latest stop on the selected day in this workspace, including local changes. If there is no stop on that day, enter a start manually. For today, the app ignores future stops and sets End to now.
- Enter start and end as `HH:mm:ss`. Duration accepts minutes (`45`), hours and minutes (`1:30`) or exact seconds (`1:30:07`). Editing duration keeps the start fixed and adjusts the end date when crossing midnight.
- Use **Change…** to search projects and tasks, or choose **Task** to switch within a project. **Task + suffix** adds your text after the task name with a dash. Leave it empty for just the name. For project-only entries, the project name takes its place. **Custom** sends only your text and keeps the selected project and task. Switching modes retains your text.
- The **Billable** switch shows the default beside it. New entries, timers and repeats use the selected project's default from the task catalog. You can override it for each entry. Reopening an entry preserves its billing, description and tags. Choosing another task loads its default. Tracking lists entries from earliest to latest. Hover over a row or timeline segment to highlight its match. Click either to edit. While editing in Tracking, the draft appears in the list and timeline. Red stripes mark overlapping time, and each affected row shows the exact overlap. You can still save overlapping entries.
- Saves, timer starts and stops, edits and deletions in the app stay local until **Sync all**. Orange dashed outlines mark pending entries. Click **Sync…** or the unsynced count to review changes across days and workspaces. Compare edits with the original entries, discard individual changes, or use **Discard all…** to clear every pending change across days and workspaces after confirmation. **Cancel** keeps everything local. Only **Sync all** in the review window applies the changes. A timer already running in Toggl keeps running there until its stop is synced. When using the helper, stop an existing live timer before syncing edits to it.
- Pending records are saved as user-readable JSON under `~/Library/Application Support/TogglTracker/`, separately for live and demo modes. Sync checks for changed records and processes one request at a time. If Toggl rejects a request, the review shows the error. Use **Edit…** to correct it and sync again. If a response was lost, **Check Toggl** reads the latest entries without sending changes. A possible duplicate or changed original keeps the lock in place until you compare the records. Previously accepted requests remain applied.
- Use the date picker to browse history, **⌘T** for today and the top-right **Refresh** button or **⌘R** to reload tasks and entries. The arrow spins until both finish. Daily totals clip overnight sessions at midnight.
- CLI writes go directly to Toggl (or to the local demo with `--demo`). CLI reads exclude pending GUI changes. Successful writes notify the open app through macOS distributed notifications. The app reloads the relevant mode from its data source. Notifications contain no entry data or credentials. Remote changes from other clients require a refresh or returning to the app after 90 seconds.

## Command line

```sh
toggl-tracker --help
toggl-tracker --demo workspaces
toggl-tracker --demo tasks --search "prototype"
toggl-tracker --demo entries
toggl-tracker --demo current
```

Use `--demo` immediately before the verb to operate on local sample data. Omit it for your live account. There is no automatic fallback between modes. Commands return JSON on stdout and errors on stderr. Writes require `--apply`. Create, update and start read one JSON object from stdin.

```sh
toggl-tracker --demo create --apply <<'JSON'
{"workspace_id":1,"project_id":20,"task_id":201,"description":"Review prototype","start":"2026-03-10T09:08:17+01:00","stop":"2026-03-10T09:35:42+01:00","billable":true,"tags":[]}
JSON
toggl-tracker --demo entries --from 2026-03-10 --until 2026-03-11
```

See the [agent skill](skills/toggl-tracker/SKILL.md) for all operations. To install it for Codex, link this checkout's skill directory.

```sh
mkdir -p "$HOME/.codex/skills"
ln -s "$PWD/skills/toggl-tracker" "$HOME/.codex/skills/toggl-tracker"
```

## Access and boundaries

CLI access starts disabled. **Read only** permits listing workspaces, task choices, time entries and the running timer. **Read and write** also permits creating, editing, starting, stopping and deleting entries. Any process running as the same user can invoke the permitted commands. An agent's approval workflow is separate from this setting. The CLI has no generic request or token retrieval command.

The locally signed build uses the login Keychain's access controls. macOS may prompt after a rebuild. The app uses an ephemeral HTTPS session for Toggl Track v9 and refuses redirects. Do not put credentials in the repository or pass tokens on the command line.

This early release focuses on tracking time. It does not implement reporting, workspace administration, offline sync or the separate newer Toggl API. Live reads and writes require network access. If a write times out, inspect the affected day before retrying.

Toggl Tracker is an independent project with no affiliation with Toggl.
