"""Run the built MoonBit CLI against independent data and reference tools."""
from __future__ import annotations

import argparse
import json
import os
import shlex
import random
from pathlib import Path
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parents[1]
arguments = argparse.ArgumentParser(description=__doc__)
arguments.add_argument("--binary", type=Path, help="test this native executable instead of the Wasm build")
options = arguments.parse_args()
if options.binary:
    BINARY = options.binary.resolve()
    CLI = [BINARY]
else:
    BINARY = ROOT / "_build/wasm/debug/build/cmd/main/main.wasm"
    CLI = ["moonrun", BINARY, "--"]


def process(*args, cwd=ROOT, data=b"", fail=False, stderr_contains=()):
    result = subprocess.run([str(arg) for arg in args], cwd=cwd, input=data,
                            stdout=subprocess.PIPE, stderr=subprocess.PIPE,
                            timeout=45, check=False)
    stderr = result.stderr.decode("utf-8", "replace")
    if (result.returncode == 0) == fail:
        raise AssertionError((args, result.returncode, stderr[:700],
                              result.stdout.decode("utf-8", "replace")[:350]))
    for expected in stderr_contains:
        assert expected in stderr, (args, stderr)
    return result.stdout


def run(*args, **options):
    return process(*CLI, *args, **options).decode("utf-8")


if not BINARY.is_file():
    raise SystemExit(f"Build the selected CLI first. Missing file {BINARY}")


with tempfile.TemporaryDirectory(prefix="compdb check ") as temp:
    source = Path(temp)
    (source / "app.c").write_text("int main(void) { return 0; }\n", encoding="utf-8")
    (source / "CMakeLists.txt").write_text(
        "cmake_minimum_required(VERSION 3.16)\n"
        "project(example C)\nadd_executable(demo app.c)\n", encoding="utf-8")
    paths, rows = [], []
    for config in ("Debug", "Release"):
        build_dir = source / config
        process("cmake", "-S", source, "-B", build_dir, "-G", "Ninja",
                "-DCMAKE_EXPORT_COMPILE_COMMANDS=ON", f"-DCMAKE_BUILD_TYPE={config}")
        path = build_dir / "compile_commands.json"
        paths.append(path)
        entries = json.loads(path.read_text(encoding="utf-8-sig"))
        assert entries and all("command" in row for row in entries)
        rows.extend(entries)
        assert "OK" in run("check", path, "--files")
    result = json.loads(run("merge", *paths, paths[0]))
    assert result == rows and len(result) == 2, result
    invalid = source / "invalid database.json"
    invalid.write_text(json.dumps([rows[0], {}]), encoding="utf-8")
    for args in [
        ("check", invalid), ("check", invalid, "--files"), ("stats", invalid),
        ("merge", paths[0], invalid), ("plan", invalid, "/old", "/new"),
        ("remap", invalid, "/old", "/new"), ("normalize", invalid, "--syntax", "posix"),
    ]:
        assert run(*args, fail=True, stderr_contains=(invalid.name, "entry 2")) == ""
    merged = source / "combined.json"
    merged.write_text(json.dumps(result), encoding="utf-8")
    report = json.loads(run("stats", merged))
    assert report["source_files"] == 1 and len(report["files_with_variants"]) == 1, report
    moved = json.loads(run("remap", "examples/debug.json", "/work", "/new root"))
    assert moved[0]["arguments"][1] == "-I/new root/include"
    assert run("remap", merged, str(source), "/new", fail=True) == ""
    syntax = "windows" if os.name == "nt" else "posix"
    plan = json.loads(run("plan", merged, str(source), "/new"))
    assert len(plan["review"]) == 2
    plan = json.loads(run("plan", merged, str(source), "/new", "--syntax", syntax))
    assert len(plan["changes"]) == 2 and not plan["review"], plan
    rewritten = json.loads(run("remap", merged, str(source), "/new", "--syntax", syntax))
    for row in rewritten:
        assert row["file"] == "/new/app.c"
        assert "/new/app.c" in row["arguments"]
        assert all(str(source).replace("\\", "/") not in a.replace("\\", "/") for a in row["arguments"])
        assert "command" not in row
    assert run("remap", merged, str(source), "/new", "--syntax", "auto", fail=True) == ""
    # Exercise quoting independently of the host OS. Never execute fixture commands.
    rng = random.Random(202612)
    vectors = []
    for _ in range(80):
        argv = ["C:\\Program Files\\cc.exe"]
        argv += ["".join(rng.choices("abc012 _\\'\"\t项目", k=rng.randint(0, 25))) for _ in range(7)]
        vectors.append(argv)
    for style, quote in [("windows", subprocess.list2cmdline), ("posix", shlex.join)]:
        quoted = source / (style+".json")
        quoted.write_text(json.dumps([dict(file="a.c", directory="/tmp", command=quote(v)) for v in vectors]), encoding="utf-8")
        converted = json.loads(run("normalize", quoted, "--syntax", style))
        assert [x["arguments"] for x in converted] == vectors
    wrong = source / "wrong.json"
    wrong.write_text(json.dumps([{"file": str(source), "directory": str(source),
                                  "arguments": ["cc", "app.c"]}]), encoding="utf-8")
    assert run("check", wrong, "--files", fail=True) == ""
    (source / "app.c").unlink()
    assert run("check", merged, "--files", fail=True) == ""
print("PASS: CMake/Ninja Debug and Release records match, including paths with spaces.")
