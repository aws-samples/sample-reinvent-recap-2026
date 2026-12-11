# sample_repo

The patient for this demo: a tiny Python module with a deliberate bug. `split_loot` drops the crowns that do not divide evenly, so `tests/test_loot.py::test_every_crown_is_handed_out` fails.

The agent never edits this folder. It works on a temporary copy, and `run.sh` prints the diff.

```bash
cd sample_repo && uv run --project .. pytest -q   # 1 failed, 2 passed
```
