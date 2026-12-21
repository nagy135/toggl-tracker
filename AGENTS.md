# Install and restart Toggl Tracker

Always install and restart the app after making changes in this repository.

1. Run `make test` and fix any failures caused by the changes.
2. Quit the running copy of Toggl Tracker gracefully and wait for it to exit.
3. Run `make install` to update the existing app and preserve its account helper.
4. Launch the installed copy with `open "$HOME/Applications/Toggl Tracker.app"`, even if it was previously closed.
5. Before reporting completion, verify that the installed executable matches the build and that a new process is running from the installed path.
