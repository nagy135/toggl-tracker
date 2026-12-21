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

## First launch

Start with the local demo. All entries there are synthetic and persist under `~/Library/Application Support/TogglTracker/`. Try editing the seconds on a row or starting a timer. The menu bar timer icon reopens the window.

Choose **Connect Toggl Track** and enter a personal token from your [Track profile](https://track.toggl.com/profile). The app checks access to your workspaces and saves the token in the macOS login Keychain. Choose command-line access separately. Change it later with **⌘,**. Disconnect removes the local item. Reset the token in Toggl to revoke it.

## Everyday use

- Pick a workspace. The sidebar lists available projects and active tasks from [Toggl's user API](https://engineering.toggl.com/docs/track/api/me/). The Tasks tab includes active tasks found on time entries, even if they are missing from the catalog. Recently tracked tasks appear first. Search by client, project or task.
- Open History for all entries in the selected workspace that started today or in the previous 29 local calendar days. Search descriptions, clients, projects or tasks. Click a result to jump to the entry on its day. Repeated entries and inactive tasks stay visible here.
- Start a timer, continue a past entry with the play button or press **⌘N** to add time manually. Type local times including seconds, such as `09:14:08`. Check **Next day** when crossing midnight.
- Click a row or timeline segment to edit. The editor supports tags, billing and task changes. Completed entries can be deleted after confirmation.
- Use the date picker to browse history, **⌘T** for today and **⌘R** to reload tasks and entries. Daily totals clip overnight sessions at midnight.
- Successful CLI writes notify the open app through macOS distributed notifications. The app reloads the relevant mode from its data source. Notifications contain no entry data or credentials. Remote changes from other clients require a refresh or returning to the app after 90 seconds.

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
