"""Runs only the tests a change needs, several files at a time.

python tools/test.py                 tests for what differs from the default branch (committed or not)
python tools/test.py --all           everything
python tools/test.py hud training    test files whose name contains one of the words
python tools/test.py --list ...      only show the selection
"""

import argparse
import glob
import json
import os
import re
import shutil
import subprocess
import sys
import time
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path
from queue import Queue

REPO = Path(__file__).resolve().parent.parent
GAME = REPO / "games" / "island-ride"
BRIDGE = REPO / "bridge"
WORK = GAME / ".godot" / "test_user"
# A change here can break anything.
EVERYTHING = ("scenes/main.", "project.godot", "tests/support/", "addons/", ".gutconfig.json")


def git(*args):
    return subprocess.run(["git", *args], cwd=REPO, capture_output=True, text=True, check=True).stdout


def changed_files():
    try:
        base = git("rev-parse", "--abbrev-ref", "origin/HEAD").strip()
    except subprocess.CalledProcessError:
        base = "HEAD"
    merge_base = git("merge-base", base, "HEAD").strip()
    names = git("diff", "--name-only", merge_base).split() + git("ls-files", "--others", "--exclude-standard").split()
    return sorted(set(names))


def game_tests(changed):
    tests = {path.name: path.read_text(encoding="utf-8") for path in sorted((GAME / "tests").glob("test_*.gd"))}
    picked = set()
    for name in changed:
        if not name.startswith("games/island-ride/"):
            continue
        rel = name.removeprefix("games/island-ride/")
        if rel.startswith(EVERYTHING):
            return sorted(tests)
        file = Path(rel)
        if rel.startswith("tests/") and file.name in tests:
            picked.add(file.name)
        elif rel.startswith("trainings/"):
            picked.update(test for test, text in tests.items() if "Training." in text)
        elif file.suffix in (".gd", ".tscn", ".json", ".cfg"):
            words = [re.escape(file.name)]
            source = GAME / rel
            if source.suffix == ".gd" and source.exists():
                found = re.search(r"^class_name (\w+)", source.read_text(encoding="utf-8"), re.MULTILINE)
                if found:
                    words.append(rf"\b{found[1]}\b")
            pattern = re.compile("|".join(words))
            picked.update(test for test, text in tests.items()
                          if pattern.search(text) or test.startswith(f"test_{file.stem}"))
    return sorted(picked)


def bridge_tests(changed):
    tests = {path.name: path.read_text(encoding="utf-8") for path in sorted((BRIDGE / "tests").glob("test_*.py"))}
    picked = set()
    for name in changed:
        if not name.startswith("bridge/") or name.endswith(".md"):
            continue
        file = Path(name)
        if file.name in tests:
            picked.add(file.name)
        elif name.startswith("bridge/src/") and file.stem not in ("__init__", "app", "cli"):
            hits = {test for test, text in tests.items() if re.search(rf"\b{file.stem}\b", text)}
            picked.update(hits or tests)
        else:
            return sorted(tests)
    return sorted(picked)


def godot():
    found = os.environ.get("GODOT") or shutil.which("godot")
    if not found:
        winget = Path(os.environ.get("LOCALAPPDATA", "")) / "Microsoft/WinGet/Packages"
        found = next(iter(sorted(glob.glob(str(winget / "GodotEngine*/*console.exe")), reverse=True)), None)
    if not found:
        sys.exit("Godot not found: set GODOT to the executable.")
    return found


def run_game(names, jobs):
    if not names:
        return []
    engine = godot()
    WORK.mkdir(parents=True, exist_ok=True)
    subprocess.run([engine, "--headless", "--path", str(GAME), "--import"], capture_output=True, check=False)
    timings_file = WORK / "durations.json"
    timings = json.loads(timings_file.read_text()) if timings_file.exists() else {}
    config = json.loads((GAME / ".gutconfig.json").read_text(encoding="utf-8"))
    slots = Queue()
    for slot in range(jobs):
        slots.put(slot)

    def one(name):
        slot = slots.get()
        started = time.monotonic()
        try:
            # Same hooks as the project config (they protect the real save game), but only this one file.
            single = dict(config, dirs=[], tests=[f"res://tests/{name}"])
            (WORK / f"gut_{slot}.json").write_text(json.dumps(single))
            env = dict(os.environ, VSPIN_PORT_BASE=str(100 + slot))
            done = subprocess.run(
                [engine, "--headless", "--path", str(GAME), "-s", "addons/gut/gut_cmdln.gd",
                 f"-gconfig=res://.godot/test_user/gut_{slot}.json"],
                capture_output=True, text=True, encoding="utf-8", errors="replace", env=env, timeout=600)
            ok, output = done.returncode == 0 and "All tests passed" in done.stdout, done.stdout + done.stderr
        except subprocess.TimeoutExpired:
            ok, output = False, "timeout after 600 s"
        finally:
            slots.put(slot)
        timings[name] = round(time.monotonic() - started, 1)
        print(f"{'ok  ' if ok else 'FAIL'} {timings[name]:6.1f} s  {name}", flush=True)
        return name, ok, output

    with ThreadPoolExecutor(jobs) as pool:  # longest first, so no slow file is left for the end
        results = list(pool.map(one, sorted(names, key=lambda n: -timings.get(n, 1e9))))
    failed = [name for name, ok, _ in results if not ok]
    if failed:  # timing-sensitive tests can fail on a busy machine: one quiet retry each
        print(f"retry alone: {', '.join(failed)}")
        failed_output = []
        for name in failed:
            _, ok, output = one(name)
            if not ok:
                log = WORK / f"{name}.log"
                log.write_text(output, encoding="utf-8")
                failed_output.append(f"{name} (log: {log})")
        failed = failed_output
    timings_file.write_text(json.dumps(timings, indent=1))
    return failed


def run_bridge(names, jobs):
    if not names:
        return []
    python = BRIDGE / ".venv" / ("Scripts/python.exe" if os.name == "nt" else "bin/python")
    WORK.mkdir(parents=True, exist_ok=True)
    slots = Queue()
    for slot in range(jobs):
        slots.put(slot)

    def one(name):
        slot = slots.get()
        started = time.monotonic()
        try:  # own bus port and temp folder per parallel file
            done = subprocess.run(
                [str(python), "-m", "pytest", "-q", "-p", "no:cacheprovider", "--basetemp", str(WORK / f"pytest-{slot}"),
                 f"tests/{name}"],
                cwd=BRIDGE, env=dict(os.environ, VSPIN_PORT_BASE=str(200 + slot)), capture_output=True, text=True,
                encoding="utf-8", errors="replace", check=False)
        finally:
            slots.put(slot)
        ok = done.returncode == 0
        print(f"{'ok  ' if ok else 'FAIL'} {time.monotonic() - started:6.1f} s  {name}", flush=True)
        if not ok:
            print("\n".join(line for line in done.stdout.splitlines() if line.startswith("FAILED")))
        return [] if ok else [name]

    with ThreadPoolExecutor(jobs) as pool:
        return [name for failed in pool.map(one, names) for name in failed]


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("words", nargs="*")
    parser.add_argument("--all", action="store_true")
    parser.add_argument("--list", action="store_true")
    parser.add_argument("--jobs", type=int, default=max(1, min(8, (os.cpu_count() or 2) // 2)))
    args = parser.parse_args()
    changed = ["games/island-ride/project.godot", "bridge/pyproject.toml"] if args.all or args.words else changed_files()
    game, bridge = game_tests(changed), bridge_tests(changed)
    if args.words:
        game = [n for n in game if any(w in n for w in args.words)]
        bridge = [n for n in bridge if any(w in n for w in args.words)]
    print(f"{len(game)} game test files, {len(bridge)} bridge test files")
    if args.list:
        print("\n".join(game + bridge))
        return 0
    started = time.monotonic()
    failed = run_game(game, args.jobs) + run_bridge(bridge, args.jobs)
    print(f"{time.monotonic() - started:.0f} s, " + (f"FAILED: {', '.join(failed)}" if failed else "all passed"))
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main())
