"""Run the built MoonBit CLI against independent data and reference tools."""
from __future__ import annotations

import argparse
import hashlib
import json
import os
import random
import shlex
import shutil
from pathlib import Path
import subprocess
import tarfile
import tempfile

from verify_workflows import verify_workflows

ROOT = Path(__file__).resolve().parents[1]
arguments = argparse.ArgumentParser(description=__doc__)
arguments.add_argument("--binary", type=Path, help="test this native executable instead of the Wasm build")
arguments.add_argument("--clangd", nargs="?", const="clangd", metavar="PATH",
                       help="also parse the relocated C source with clangd --check")
arguments.add_argument("--zlib-archive", type=Path, metavar="FILE",
                       help="also verify the official zlib-1.3.1.tar.xz archive (Python 3.12+)")
options = arguments.parse_args()
if options.binary:
    BINARY = options.binary.resolve()
    CLI = [BINARY]
else:
    BINARY = ROOT / "_build/wasm/debug/build/cmd/main/main.wasm"
    CLI = ["moonrun", BINARY, "--"]


def process(*args, cwd=ROOT, data=b"", fail=False, stderr_contains=(), status=None):
    result = subprocess.run([str(arg) for arg in args], cwd=cwd, input=data,
                            stdout=subprocess.PIPE, stderr=subprocess.PIPE,
                            timeout=45, check=False)
    stderr = result.stderr.decode("utf-8", "replace")
    if status is None:
        status = 1 if fail else 0
    if result.returncode != status:
        raise AssertionError((args, result.returncode, stderr[:700],
                              result.stdout.decode("utf-8", "replace")[:350]))
    for expected in stderr_contains:
        assert expected in stderr, (args, stderr)
    return result.stdout


def run(*args, **options):
    return process(*CLI, *args, **options).decode("utf-8")


def verify_check_reports(root):
    """A missing source in one build must not be hidden by another build."""
    root.mkdir()
    db = root / "compile_commands.json"
    first = root / "Debug"
    second = root / "Release"
    first.mkdir()
    second.mkdir()
    source = first / "hello.c"
    source.write_text("int main(void) {return 0;}\n", encoding="utf-8")
    args = ["cc", "-c", "hello.c"]

    def check(*flags, status=1):
        report = json.loads(run("check", db, *flags, status=status))
        assert report["database"] == str(db), report
        return report

    assert check("--json")["issues"][0]["code"] == "read_error"
    for malformed in ("[", "{}", '[{"file":"a","file":"b"}]'):
        db.write_text(malformed, encoding="utf-8")
        report = check("--json")
        assert "records" not in report and len(report["issues"]) == 1
        assert report["issues"][0]["code"] == "invalid_database"

    rows = [dict(directory=str(first), file="hello.c", arguments=args),
            dict(directory=str(second), file="hello.c", arguments=args)]
    db.write_text(json.dumps(rows), encoding="utf-8")
    assert check("--json", status=0)["issues"] == []
    missing = check("--json", "--files")
    assert missing["records"] == 2 and len(missing["issues"]) == 1, missing
    issue = missing["issues"][0]
    assert (issue["entry"], issue["code"], issue["path"]) == (
        2, "missing_file", (second / "hello.c").as_posix()), issue
    assert check("--files", "--json") == missing
    shutil.copyfile(source, second / "hello.c")
    assert check("--files", "--json", status=0)["issues"] == []

    rows.extend([{}, dict(directory=str(root / "absent"), file=str(source), arguments=args),
                 dict(directory=str(first), file=str(second), arguments=args),
                 dict(directory=str(source), file=str(source), arguments=args), False])
    db.write_text(json.dumps(rows), encoding="utf-8")
    report = check("--files", "--json")
    assert report["records"] == len(rows)
    assert [(i["entry"], i["code"]) for i in report["issues"]] == [
        (3, "invalid_entry"), (4, "missing_directory"), (5, "not_regular_file"),
        (6, "not_directory"), (7, "invalid_entry")], report
    assert run("check", db, "--files", status=1, stderr_contains=(
        "entry 3", "entry 4", "entry 5", "entry 6", "entry 7")) == ""
    assert run("check", db, "--json", "--json", status=2) == ""
    assert run("merge", db, status=1, stderr_contains=("entry 3",)) == ""
    # Relative working directories are based on the database's location, not cwd.
    relative = [dict(directory="Debug", file="hello.c", arguments=args),
                dict(directory=".", file="Release/hello.c", arguments=args)]
    db.write_text(json.dumps(relative), encoding="utf-8")
    for cwd in (root.parent, first, second):
        report = json.loads(run("check", os.path.relpath(db, cwd), "--files", "--json", cwd=cwd))
        assert report["records"] == 2 and report["issues"] == [], report
    if os.name == "posix":
        # Follow the symlink to read the JSON but keep the directory of the link.
        link = first / "linked.json"
        link.symlink_to(db)
        db.write_text(json.dumps([dict(directory=".", file="hello.c", arguments=args)]),
                      encoding="utf-8")
        assert "OK" in run("check", link, "--files", cwd=second)
        assert run("check", db, "--files", cwd=first, fail=True) == ""
    print("PASS: structured diagnostics retain record numbers and resolve each working directory.")


def verify_migration_matrix(path):
    """Compare preflight and output to explicit expected paths for each operand."""
    flags = ("", "-I", "-L", "-isystem", "-iquote", "-F", "-MF", "-o", "-include",
             "-isysroot", "--sysroot=", "/I", "/Fo", "/FI", "/external:I",
             "/LIBPATH:", "/LibPath:", "@")
    mappings = ("-fdebug-prefix-map=", "-ffile-prefix-map=", "-fmacro-prefix-map=")
    count = 0
    for old, new in [("/work", "/new root"), ("/Users/me/dev", "/other dir"),
                     ("C:/Work Area", "D:/new"), ("/项目/🌙", "/新项目/🌕")]:
        cases = []
        for tail in ("", "/src", "/src/file name.c", "/应用/源.c", "/💡/a.c", "/路径/../folder/a.c"):
            for flag in flags:
                cases.append((flag + old + tail, flag + new + tail))
                cases.append((flag + old + "-backup" + tail,) * 2)
                if old.startswith("/"):
                    cases.append((flag + ".." + old + tail,) * 2)
            for flag in mappings:
                for recorded in ("", "./src", old + "/original"):
                    suffix = tail + "=" + recorded
                    cases.append((flag + old + suffix, flag + new + suffix))
            for flag in ("-DVALUE=", "/DVALUE="):
                cases.append((flag + old + tail,) * 2)

        rows = [dict(directory="build", file="a.c", arguments=["cc", arg, "a.c"])
                for arg, _ in cases]
        path.write_text(json.dumps(rows), encoding="utf-8")
        plan = json.loads(run("plan", path, old, new))
        changed = [dict(entry=i, file="a.c", fields=["arguments"])
                   for i, (arg, expected) in enumerate(cases, 1) if arg != expected]
        assert plan == dict(records=len(rows), unchanged=len(rows) - len(changed),
                            changes=changed, review=[]), (old, plan["review"][:1])
        detailed = json.loads(run("plan", path, old, new, "--details"))
        for change in changed:
            before, after = cases[change["entry"] - 1]
            change["edits"] = [dict(field="arguments", argument=2, before=before, after=after)]
        assert detailed["changes"] == changed
        result = json.loads(run("remap", path, old, new))
        assert len(result) == len(cases)
        for row, (arg, expected) in zip(result, cases):
            assert row["arguments"] == ["cc", expected, "a.c"], (arg, expected, row)
        assert json.loads(path.read_bytes()) == rows
        count += len(rows)
    print(f"PASS: preflight and output agree on {count} migration cases.")


def verify_zlib(archive, root):
    """Check a real multi-target project without downloading or shipping its source."""
    expected = "38ef96b8dfe510d42707d9c781877914792541133e1870841463bfa73f883e32"
    if hashlib.sha256(archive.read_bytes()).hexdigest() != expected:
        raise ValueError("Expected the official zlib-1.3.1.tar.xz release archive")
    if not hasattr(tarfile, "data_filter"):
        raise RuntimeError("Use Python 3.12 or later for filtered archive extraction")
    original = root / "Work Area"
    moved = root / "new workspace"
    original.mkdir(parents=True)
    with tarfile.open(archive, "r:xz") as tar:
        tar.extractall(original, filter="data")
    inputs, selected = [], []
    for config in ("Debug", "Release"):
        build = original / config
        process("cmake", "-S", original / "zlib-1.3.1", "-B", build, "-G", "Ninja",
                "-DCMAKE_EXPORT_COMPILE_COMMANDS=ON", "-DCMAKE_POLICY_VERSION_MINIMUM=3.5",
                f"-DCMAKE_BUILD_TYPE={config}")
        db = build / "compile_commands.json"
        inputs.append(db)
        entries = json.loads(db.read_bytes())
        assert "OK" in run("check", db, "--files")
        # One library and two examples give exactly one command per C source.
        # Keep the other targets in the full integration test below.
        targets = {"zlibstatic.dir", "example.dir", "minigzip.dir"}
        subset = [row for row in entries if targets.intersection(Path(row["output"]).parts)]
        assert len(subset) == len({row["file"] for row in subset}) == 17, subset[:1]
        sample = root / f"{config}.json"
        sample.write_text(json.dumps(subset), encoding="utf-8")
        selected.append(sample)

    syntax = "windows" if os.name == "nt" else "posix"
    def verify_targets(paths, name):
        combined = root / f"{name}.json"
        combined.write_text(run("merge", *paths, paths[0]), encoding="utf-8")
        records = json.loads(combined.read_bytes())
        trace = json.loads(run("merge", *paths, paths[0], "--report"))
        first_count = len(json.loads(paths[0].read_bytes()))
        assert trace["summary"]["unique_commands"] == len(records)
        assert trace["summary"]["exact_repeats"] == first_count
        for i, group in enumerate(trace["entries"], 1):
            assert group["entry"] == i and group["file"] == Path(records[i - 1]["file"]).as_posix()
            expected = ([dict(input=1, entry=i), dict(input=3, entry=i)] if i <= first_count
                        else [dict(input=2, entry=i - first_count)])
            assert group["origins"] == expected, group
        stats = json.loads(run("stats", combined))
        assert records == [row for db in paths for row in json.loads(db.read_bytes())], stats
        assert stats["exact_repeats"] == 0
        move = (combined, original, moved)
        assert len(json.loads(run("plan", *move))["review"]) == len(records)
        ready = json.loads(run("plan", *move, "--syntax", syntax))
        assert not ready["review"] and len(ready["changes"]) == len(records), ready["review"][:1]
        relocated = run("remap", *move, "--syntax", syntax)
        result = json.loads(relocated)
        assert len(result) == len(records)
        for before, after in zip(records, result):
            assert Path(after["file"]) == moved / Path(before["file"]).relative_to(original)
            assert all(original.as_posix() not in arg.replace("\\", "/") for arg in after["arguments"])
            assert "command" not in after
        print(f"PASS: zlib 1.3.1 ({name}), {stats['source_files']} files, {len(records)} commands.")
        return relocated, stats

    _, subset_stats = verify_targets(selected, "three targets")
    assert subset_stats["source_files"] == 17 and subset_stats["records"] == 34, subset_stats
    relocated, _ = verify_targets(inputs, "all targets")

    def parse_adler32(tree, database):
        process(options.clangd, "--enable-config=false", "--log=error",
                f"--compile-commands-dir={database}", f"--check={tree / 'zlib-1.3.1' / 'adler32.c'}")

    if options.clangd:
        parse_adler32(original, original / "Debug")
    original.rename(moved)
    database = moved / "compile_commands.json"
    database.write_text(relocated, encoding="utf-8")
    assert "OK" in run("check", database, "--files")
    if options.clangd:
        parse_adler32(moved, moved)
        print("PASS: clangd parsed zlib adler32.c before and after moving the tree.")


if not BINARY.is_file():
    raise SystemExit(f"Build the selected CLI first. Missing file {BINARY}")


with tempfile.TemporaryDirectory(prefix="compdb check ") as temp:
    verify_workflows(run, CLI, ROOT, Path(temp) / "workflow", options.clangd)
    verify_check_reports(Path(temp) / "check reports")
    verify_migration_matrix(Path(temp) / "path cases.json")
    if options.zlib_archive:
        verify_zlib(options.zlib_archive, Path(temp) / "zlib")
    source = Path(temp) / "original tree"
    include = source / "include dir"
    include.mkdir(parents=True)
    (include / "app.h").write_text("#define DEMO_STATUS 0\n", encoding="utf-8")
    (source / "app.c").write_text(
        '#include "app.h"\nint main(void) { return DEMO_STATUS; }\n', encoding="utf-8")
    (source / "CMakeLists.txt").write_text(
        "cmake_minimum_required(VERSION 3.16)\n"
        "project(example C)\nadd_executable(demo app.c)\n"
        'target_include_directories(demo PRIVATE "${CMAKE_CURRENT_SOURCE_DIR}/include dir")\n'
        'target_compile_options(demo PRIVATE "-fdebug-prefix-map=${CMAKE_CURRENT_SOURCE_DIR}=/recorded root")\n',
        encoding="utf-8")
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
        assert run(*args, fail=True, stderr_contains=(
            f"{invalid.name}: entry 2: expected a non-empty string in directory",
        )) == ""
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
        assert any(a in ("-I/new/include dir", "/I/new/include dir", "/new/include dir")
                   for a in row["arguments"]), row
        assert "-fdebug-prefix-map=/new=/recorded root" in row["arguments"], row
        assert all(str(source).replace("\\", "/") not in a.replace("\\", "/") for a in row["arguments"])
        assert "command" not in row
    assert run("remap", merged, str(source), "/new", "--syntax", "auto", status=2) == ""

    # Check the relocated database against a second tree, without executing its commands.
    destination = Path(temp) / "relocated tree"
    shutil.copytree(include, destination / include.name)
    shutil.copyfile(source / "app.c", destination / "app.c")
    for config in ("Debug", "Release"):
        (destination / config).mkdir()
    relocated = destination / "compile_commands.json"
    relocated.write_text(run("remap", merged, source, destination, "--syntax", syntax),
                         encoding="utf-8")
    assert "OK" in run("check", relocated, "--files")
    relocated_report = json.loads(run("stats", relocated))
    assert relocated_report == {
        **report, "shell_commands": 0,
        "files_with_variants": [(destination / "app.c").as_posix()],
    }, relocated_report

    # A valid first row must not leak to stdout when a later option needs review.
    mixed = source / "mixed.json"
    mixed.write_text(json.dumps([
        dict(directory="C:/Work Area", file="first.c",
             command='cl first.c /link /LIBPATH:"C:\\Work Area\\lib"'),
        dict(directory="C:/build", file="second.c",
             arguments=["cl", "second.c", "/CUSTOM:C:/Work Area/lib"]),
    ]), encoding="utf-8")
    move = (mixed, "C:/Work Area", "D:/new root", "--syntax", "windows")
    blocked = json.loads(run("plan", *move))
    assert [row["entry"] for row in blocked["changes"]] == [1], blocked
    assert [row["entry"] for row in blocked["review"]] == [2], blocked
    reason = "argument 3: unrecognized embedded compiler path"
    assert blocked["review"][0]["reason"] == reason, blocked
    details = json.loads(run("plan", *move, "--details"))
    assert details == json.loads(run("plan", *move[:3], "--details", *move[3:]))
    assert details["review"] == blocked["review"]
    assert details["changes"][0]["edits"][-1] == dict(
        field="arguments", argument=4,
        before="/LIBPATH:C:\\Work Area\\lib", after="/LIBPATH:D:/new root/lib")
    assert run("remap", *move, "--details", status=2) == ""
    assert run("plan", *move, "--details", "--details", status=2) == ""
    assert run("remap", *move, fail=True, stderr_contains=(
        f"{mixed.name}: entry 2: {reason}",
    )) == ""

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
    (include / "app.h").unlink()
    assert run("check", merged, "--files", fail=True) == ""
    assert "OK" in run("check", relocated, "--files")
    if options.clangd:
        # The only remaining app.h lives in the relocated include directory.
        # A fallback command without the database's include flag cannot find it.
        process(options.clangd, "--enable-config=false", "--log=error",
                f"--compile-commands-dir={destination}", f"--check={destination / 'app.c'}")
        print("PASS: clangd parsed app.c using the relocated include directory.")
print("PASS: CMake/Ninja Debug and Release, relocated files, atomic failure and 160 quoting cases.")
