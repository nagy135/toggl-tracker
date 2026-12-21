---
name: toggl-tracker
description: Use the installed Toggl Tracker macOS CLI to find trackable tasks, read time entries or timers, and make explicitly requested Toggl Track changes that refresh the native app. Use the user's daily review skill for timesheet previews if available.
---

# Toggl Tracker

Use the installed app executable. In a shell set `TT="$HOME/Applications/Toggl Tracker.app/Contents/MacOS/toggl-tracker"`. If it is elsewhere, locate the installed `toggl-tracker` command. Run `"$TT" status` to check CLI access. If disconnected or disabled, direct the user to **Toggl Tracker → Settings**. Never retrieve a token, open a credential store, or ask for a token in chat. Demo commands require an explicit `--demo` before the command and operate only on synthetic local records.

## Read

- `"$TT" workspaces` returns the available workspace IDs.
- `"$TT" tasks --workspace 123 --search "design"` searches task, client and project names. Omit the search to get all available choices in recent-first order. Match both project and task IDs, including the correct workspace. A project-only choice has no task ID.
- `"$TT" entries --workspace 123 --from 2026-03-10 --until 2026-03-11` lists entries whose start is in the half-open interval. Defaults to today in the Mac's time zone. Use ISO 8601 instants for exact bounds. Include the previous day when checking overnight work.
- `"$TT" current` returns one running timer or null.

## Write

Read current records first. The CLI shows synced records only. Manual changes awaiting Sync all in the app stay local. CLI writes with `--apply` go directly to the selected data source and never flush those drafts. Use `billable: true` for new entries unless instructed otherwise. Use only explicit user authorization for the exact changes. Preserve existing entries, placeholders, breaks, tags and billing unless instructed otherwise. Never turn planned work into logged time. For a daily review or approval tied to another skill's preview, use that skill's validation and export flow instead of issuing individual writes.

The following example uses demo mode. Use the user's actual dates, measures and IDs when authorized. Never put secrets in arguments or JSON.

```sh
"$TT" --demo create --apply <<'JSON'
{"workspace_id":1,"description":"Review prototype","project_id":20,"task_id":201,"billable":true,"tags":[],"start":"2026-03-10T09:08:17+01:00","stop":"2026-03-10T09:35:42+01:00"}
JSON
```

- `create --apply` takes one complete JSON object on stdin. Duration is calculated from start and stop. Specify whole seconds with UTC or an explicit offset.
- `update ENTRY_ID --apply` takes the same complete writable fields. Send the original values for unchanged fields. Null or missing project/task IDs clear the association. Only use for completed entries.
- `start --apply` uses the same JSON without stop. Check for an existing timer first. Use `stop WORKSPACE_ID ENTRY_ID --apply` to stop the matching timer.
- `delete WORKSPACE_ID ENTRY_ID --apply` is destructive. Require explicit permission identifying the record.

Check the returned ID, then re-read the time range or timer and verify the change. On errors or ambiguous results, inspect current state before further action. Never blindly retry a write. Successful changes trigger an automatic refresh of the matching live or demo window.
