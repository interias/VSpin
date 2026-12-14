# VSpin

- Finished changes are committed, pushed and merged right away, without asking: branch off the default branch, open a
  pull request, merge it (decided by the owner on 2026-12-14).
- Say which tests ran and which failed before merging; a failure the change caused blocks the merge.
- Tests: `python tools/test.py` runs only what the change needs, in parallel (`--all` before a release). Never run GUT with
  an empty `-gconfig=`: the project config protects the real save game.
