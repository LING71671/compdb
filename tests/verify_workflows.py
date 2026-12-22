"""Black-box checks for real file paths, pipelines and the installed CLI."""
from __future__ import annotations

import json
import os
import posixpath
import re
import subprocess
from concurrent.futures import ThreadPoolExecutor
from itertools import product


def encode(value):
    return json.dumps(value, ensure_ascii=False).encode("utf-8")


def verify_workflows(run, cli, repo, root, clangd=None):
    root.mkdir()
    manifest = (repo / "moon.mod").read_text(encoding="utf-8")
    version = re.search(r'^version = "([^"]+)"', manifest, re.MULTILINE).group(1)
    assert run("--version").strip() == f"mooncompdb {version}"
    assert run("-V") == run("--version")
    assert "--map-file" in run("--help")
    verify_examples(run)
    verify_pipelines(run, cli, root)
    verify_include_checks(run, root)
    verify_windows_paths(run, root)
    verify_mapping_options(run, root)
    verify_relative_matrix(run)
    verify_split_tree(run, root, clangd)
    print("PASS: stdin, exclusive outputs, include diagnostics and simultaneous directory mappings.")


def verify_examples(run):
    inputs = ("examples/debug.json", "examples/release.json", "examples/debug.json")
    merged = json.loads(run("merge", *inputs))
    assert len(merged) == 2 and "-g" in merged[0]["arguments"] and "-O3" in merged[1]["arguments"]
    provenance = json.loads(run("merge", *inputs, "--report"))
    assert [where["input"] for where in provenance["entries"][0]["origins"]] == [1, 3]
    assert provenance["summary"]["files_with_variants"] == ["/work/src/hello.c"]
    missing = json.loads(run("check", "examples/missing.json", "--files", "--includes", "--json", status=1))
    assert [(i["entry"], i["code"]) for i in missing["issues"]] == [(1, "missing_include"), (2, "missing_file")]
    assert missing["issues"][0]["argument"] == 4
    flags = ("examples/split-build.json", "--map-file", "examples/roots.json", "--rebase-relative")
    report = json.loads(run("plan", *flags, "--clangd", "--details", "--fail-on-review"))
    assert report["changes"][0]["fields"] == ["directory", "file", "arguments", "metadata"]
    assert "metadata" in json.loads(run("remap", *flags))[0]
    row, = json.loads(run("remap", *flags, "--clangd"))
    assert row["directory"] == "E:/cache/Debug" and row["file"] == "D:/workspace/src/hello.c"
    assert row["arguments"][1] == "-ID:/workspace/src/include" and row["arguments"][7] == row["file"]
    assert "generated" in row["arguments"] and row["output"] == "obj/hello.obj"
    assert "C:/third-party/include" in row["arguments"] and "metadata" not in row


def verify_pipelines(run, cli, root):
    # A single row can be piped through any database command, preserving
    # extension fields and integers which are not exactly representable as doubles.
    row = dict(directory=".", file="source.c", arguments=["cc", "-g", "source.c"],
               tool={"id": 9007199254740993})
    command = {k: v for k, v in row.items() if k != "arguments"}
    command["command"] = "cc -g source.c"
    data = b"\xef\xbb\xbf" + encode([command])
    normalized = run("normalize", "-", "--syntax", "posix", data=data).encode()
    assert json.loads(normalized) == [row]
    assert json.loads(run("stats", "-", data=data))["shell_commands"] == 1
    assert json.loads(run("stats", "-", "--syntax", "posix", data=data))["shell_commands"] == 0
    assert json.loads(run("check", "-", "--json", data=normalized))["issues"] == []
    assert json.loads(run("check", "-", "--json", data=b"{}", status=1))["issues"][0]["code"] == "invalid_database"
    original = root / "-input.json"
    original.write_bytes(normalized)
    assert json.loads(run("merge", "--", original.name, cwd=root)) == [row]
    assert json.loads(run("merge", "-", original, data=data)) == [command, row]
    assert json.loads(run("merge", "-", original, "--syntax", "posix", "-o", "-", data=data)) == [row]
    report = json.loads(run("merge", "-", original, "--syntax", "posix", "--report", data=data))
    assert report["inputs"] == ["-", str(original)]
    assert report["summary"]["exact_repeats"] == 1
    assert report["entries"][0]["origins"] == [dict(input=1, entry=1), dict(input=2, entry=1)]
    assert "9007199254740993" not in str(report)
    assert run("merge", original, "--report", "-o", "unused.json", cwd=root, status=2) == ""
    assert not (root / "unused.json").exists()
    assert run("merge", "-", "-", data=normalized, status=2, stderr_contains=("only be read once",)) == ""

    inputs = []
    for folder in ("build one", "build two"):
        directory = root / folder
        directory.mkdir()
        (directory / "source.c").write_text("int x;\n", encoding="utf-8")
        database = directory / "compile_commands.json"
        database.write_bytes(normalized)
        inputs.append(database)
    assert json.loads(run("merge", *inputs)) == [row]
    output = root / "merged database.json"
    assert run("merge", *inputs, "--resolve-directories", "--output", output) == ""
    expected = [{**row, "directory": path.parent.as_posix()} for path in inputs]
    assert json.loads(output.read_bytes()) == expected
    assert "OK" in run("check", output, "--files")
    assert run("normalize", "-", "--syntax", "posix", "--resolve-directories",
               "-o", "normalized.json", cwd=root, data=data) == ""
    assert json.loads((root / "normalized.json").read_bytes()) == [{**row, "directory": root.as_posix()}]

    previous = output.read_bytes()
    assert run("merge", original, "-o", output, fail=True, stderr_contains=("already exists",)) == ""
    assert output.read_bytes() == previous
    assert run("normalize", original, "--syntax", "posix", "-o", original, fail=True) == ""
    assert original.read_bytes() == normalized
    issues = json.loads(run("check", original, "--clangd", "--json", status=1))["issues"]
    assert [i["code"] for i in issues] == ["extra_fields", "clangd_incompatible"], issues
    assert "9007199254740993" not in str(issues)
    strict = {k: v for k, v in row.items() if k != "tool"}
    strict["directory"] = root.as_posix()
    merged = run("merge", original, "-", "--syntax", "posix", "--clangd", data=data, cwd=root)
    assert json.loads(merged) == [strict]
    assert json.loads(run("normalize", "-", "--clangd", "--syntax", "posix",
                          data=data, cwd=root)) == [strict]
    assert "OK" in run("check", "-", "--clangd", data=merged.encode())
    competing = encode([{**row, "command": "cc -c different.c"}])
    assert run("merge", "-", "--clangd", data=competing, fail=True,
               stderr_contains=("entry 1", "--syntax")) == ""
    assert run("merge", "-", "--syntax", "posix", "--clangd", data=competing, fail=True,
               stderr_contains=("entry 1", "disagree")) == ""
    assert run("merge", original, "-o", root / "absent" / "x", fail=True) == ""
    if os.name == "posix":
        for target in (output, root / "absent.json"):
            link = root / ("link-" + target.name)
            link.symlink_to(target)
            assert run("merge", original, "-o", link, fail=True) == ""
            assert link.is_symlink()
        assert output.read_bytes() == previous and not (root / "absent.json").exists()

    # Both writers target the same fresh file. Exactly one may publish its bytes.
    shared = root / "shared.json"
    candidates = [encode([{**row, "file": f"{i}.c"}]) for i in range(2)]

    def write(candidate):
        return subprocess.run([*cli, "merge", "-", "-o", shared], input=candidate,
                              capture_output=True, timeout=45)

    with ThreadPoolExecutor(max_workers=2) as pool:
        results = list(pool.map(write, candidates))
    assert sorted(p.returncode for p in results) == [0, 1], results
    winner = next(i for i, p in enumerate(results) if p.returncode == 0)
    assert all(not p.stdout for p in results)
    assert json.loads(shared.read_bytes()) == json.loads(candidates[winner])
    assert not list(root.glob("*.mooncompdb-*.tmp"))


def verify_include_checks(run, root):
    db = root / "includes.json"
    first = root / "one"
    second = root / "two"
    for folder in (first, second):
        folder.mkdir()
        (folder / "main.c").write_text("int x;\n", encoding="utf-8")
    (first / "local inc").mkdir()
    (second / "local inc").write_text("not a directory\n", encoding="utf-8")
    args = ["cc", "-Ilocal inc", "-isystem", "../missing", "-D", "-Iignored", "main.c"]
    entries = [
        dict(directory="one", file="main.c", arguments=args),
        dict(directory="two", file="main.c", arguments=args),
        dict(directory="one", file="main.c", command='cc -I"local inc" main.c'),
        dict(directory="one", file="main.c", command="cc main.c", arguments=["cc", "other.c"]),
        dict(directory="one", file="main.c", arguments=["cc", "-I"]),
        dict(directory="one", file="missing.c", arguments=["cc", "-Ighost", "missing.c"]),
    ]
    db.write_bytes(encode(entries))
    assert json.loads(run("check", db, "--json"))["issues"] == []
    plain = json.loads(run("check", db, "--includes", "--json", status=1))
    assert [i["entry"] for i in plain["issues"] if i["code"] == "syntax_required"] == [3, 4]
    assert "missing_file" not in {i["code"] for i in plain["issues"]}
    opts = ("--syntax", "posix", "--files", "--includes")
    checked = json.loads(run("check", db, *opts, "--json", status=1))
    assert [(i["entry"], i["code"], i.get("flag"), i.get("argument")) for i in checked["issues"]] == [
        (1, "missing_include", "-isystem", 4),
        (2, "include_not_directory", "-I", 2),
        (2, "missing_include", "-isystem", 4),
        (4, "invalid_command", None, None),
        (5, "invalid_include", None, None),
        (6, "missing_file", None, None),
        (6, "missing_include", "-I", 2),
    ], checked
    assert checked["issues"][1]["path"] == (second / "local inc").as_posix()
    assert run("check", db, *opts, fail=True, stderr_contains=(
        "entry 1: argument 4 (-isystem)", "entry 2: argument 2 (-I)", "entry 6")) == ""
    assert json.loads(run("check", "--json", db, "--syntax", "posix",
                          status=1))["issues"][0]["entry"] == 4
    # The same physical directory may be shared by many commands.
    db.write_bytes(encode([entries[0]] * 3))
    repeated = json.loads(run("check", db, "--includes", "--json", status=1))
    assert [i["entry"] for i in repeated["issues"]] == [1, 2, 3]


def verify_windows_paths(run, root):
    # These scenarios must also work on a non-Windows host processing an
    # exported database. No local drive or MSVC installation is necessary.
    db = root / "windows.json"
    good = dict(directory="one", file="main.c", arguments=[
        "cl", "/Ilocal inc", "main.c", "/link", "/INCREMENTAL", "/IMPLIB:out.lib",
    ])
    db.write_bytes(encode([
        {**good, "directory": "D:folder"},
        {**good, "file": "D:main.c"},
        {**good, "arguments": ["cl", "/I", "D:headers", "main.c"]},
        good,
        {**good, "file": "missing.c"},
    ]))
    report = json.loads(run("check", db, "--includes", "--files", "--json", status=1))
    assert report["records"] == 5
    assert [(i["entry"], i["code"]) for i in report["issues"]] == [
        (1, "invalid_directory"), (2, "invalid_file"),
        (3, "invalid_include"), (5, "missing_file"),
    ], report
    assert [i["path"] for i in report["issues"][:2]] == ["D:folder", "D:main.c"]
    assert "argument 3" in report["issues"][2]["reason"]
    paths = json.loads(run("check", db, "--includes", "--json", status=1))
    assert [i["code"] for i in paths["issues"]] == ["invalid_directory", "invalid_include"]
    assert run("merge", db, "--resolve-directories", fail=True,
               stderr_contains=("entry 1", "drive-relative")) == ""
    flags = (db, "C:/src", "E:/out", "--rebase-relative")
    plan = json.loads(run("plan", *flags, "--fail-on-review", status=1))
    assert [r["entry"] for r in plan["review"]] == [1, 2, 3], plan
    assert run("remap", *flags, fail=True, stderr_contains=("entry 1", "drive-relative")) == ""


def verify_mapping_options(run, root):
    db = root / "commands.json"
    map_file = root / "moving roots.json"
    row = dict(directory="/work/build", file="/work/app.c",
               command="cc -I/work/build/generated -I/work/include /work/app.c")
    db.write_bytes(encode([row]))
    rules = [{"from": "/work", "to": "/source"}, {"from": "/work/build", "to": "/out"}]
    config = b"\xef\xbb\xbf" + encode(rules)
    map_file.write_bytes(config)
    mapping = ("--map-file", map_file)
    initial = json.loads(run("plan", db, *mapping))
    blocked = json.loads(run("plan", db, *mapping, "--fail-on-review", status=1))
    assert blocked == initial and len(initial["review"]) == 1
    refusal = root / "refused.json"
    assert run("remap", db, *mapping, "--output", refusal, fail=True) == ""
    assert not refusal.exists()
    syntax = ("--syntax", "posix")
    ready = json.loads(run("plan", db, *mapping, "--details", *syntax, "--fail-on-review"))
    assert len(ready["changes"]) == 1 and not ready["review"]
    expected = [dict(directory="/out", file="/source/app.c",
                     arguments=["cc", "-I/out/generated", "-I/source/include", "/source/app.c"])]
    calls = [
        mapping,
        ("--map-file", "-"),
        ("--map", "/work/build", "/out", "--map", "/work", "/source"),
        ("/work", "/source", "--map", "/work/build", "/out"),
    ]
    for flags in calls:
        output = run("remap", db, *flags, *syntax, data=config)
        assert json.loads(output) == expected
    assert db.read_bytes() == encode([row]) and map_file.read_bytes() == config
    for flags in [
        ("plan", db, "--map"), ("remap", db, "--map", "/one"),
        ("remap", "-", "--map-file", "-"), ("plan", db, "--map-file", map_file, "/a", "/b"),
        ("merge", db, "-o", refusal, "--output", refusal), ("check", db, "--includes", "--includes"),
        ("plan", db, "/a", "/b", "--output", refusal), ("check", "--syntax", "bad", db),
        ("merge", "-o", refusal), ("normalize", db), ("stats", db, "--files"),
    ]:
        assert run(*flags, status=2) == ""
    for bad in [b"[]", b"{}", encode([rules[0]] * 2),
                b'[{"from":"/a","to":"/b","to":"/d"}]', encode([{"from": "/a", "to": "b"}])]:
        assert run("remap", db, "--map-file", "-", "-o", refusal, data=bad, fail=True) == ""
    assert not refusal.exists()
    assert run("plan", db, "--map", "/a", "/b", "--map", "/a/", "/c",
               fail=True, stderr_contains=("mapping 2", "mapping 1")) == ""


def verify_relative_matrix(run):
    """Compare split, nested and swapped roots to independent POSIX path operations."""
    rules = {"/work": "/sdk", "/sdk": "/work",
             "/work/src": "/new tree/源码", "/work/out": "/cache"}

    def move(value):
        parents = [p for p in rules if posixpath.commonpath([p, value]) == p]
        if not parents:
            return value
        parent = max(parents, key=len)
        return posixpath.normpath(posixpath.join(rules[parent], posixpath.relpath(value, parent)))

    def record(directory, source, include, output):
        return dict(directory=directory, file=source, output=output, tool={"build": "Debug"},
                    arguments=["cc", "-I" + include, "-DROOT=/work/src", "-o", output, source])

    rows, expected = [], []
    for directory, source, include in product(
        ["/work/out", "/work/out/dbg", "/work/src", "/work/src/gen", "/work/lib",
         "/work-old/out", "/sdk/bin", "/other/build"],
        ["app.c", "./app.c", "../src/file.c", "../out/foo.c", "../../sdk/main.c",
         ".././include/../gen.c", "../../work/src/源.c"],
        ["include", "../src/inc", "../../work/out/generated", "../lib/headers", "../../sdk"],
    ):
        dest = move(directory)

        def operand(name):
            target = move(posixpath.abspath(posixpath.join(directory, name)))
            relative = posixpath.normpath(posixpath.join(dest, name))
            return name if target == relative else target

        output = "../out/result.o"
        rows.append(record(directory, source, include, output))
        expected.append(record(dest, operand(source), operand(include), operand(output)))
    args = ["-", "--rebase-relative"]
    for old, new in rules.items():
        args.extend(["--map", old, new])
    data = encode(rows)
    actual = json.loads(run("remap", *args, data=data))
    report = json.loads(run("plan", *args, "--details", "--fail-on-review", data=data))
    assert report["records"] == len(actual) == len(rows)
    edits = {item["entry"]: item["edits"] for item in report["changes"]}
    assert report["unchanged"] == len(rows) - len(edits)
    for i, (original, result, target) in enumerate(zip(rows, actual, expected), 1):
        assert result == target, (i, original, result, target)
        # Replaying the public preview must yield exactly the emitted row.
        for edit in edits.get(i, []):
            field = edit["field"]
            container = original if field != "arguments" else original[field]
            key = field if field != "arguments" else edit["argument"] - 1
            assert container[key] == edit["before"] != edit["after"]
            container[key] = edit["after"]
        assert original == result, (i, edits.get(i))
    print(f"PASS: {len(rows)} relative tree moves agree with POSIX paths and replayed previews.")


def verify_split_tree(run, root, clangd):
    project = root / "workspace"
    build = project / "build"
    sources = project / "source tree"
    vendor = project / "vendor"
    for path in (build / "generated", sources / "include", vendor):
        path.mkdir(parents=True)
    (build / "generated" / "local.h").write_text("#define X 1\n", encoding="utf-8")
    (sources / "include" / "library.h").write_text("#define Y 2\n", encoding="utf-8")
    (vendor / "third.h").write_text("#define Z 3\n", encoding="utf-8")
    (sources / "a.c").write_text(
        '#include "library.h"\n#include "local.h"\n#include "third.h"\nint n = X + Y + Z;\n',
        encoding="utf-8")
    old_source = "../source tree/a.c"
    row = dict(directory="build", file=old_source, output="a.o",
               arguments=["clang", "-I../source tree/include", "-I", "generated",
                          "-isystem", "../vendor", "-c", old_source, "-o", "a.o"],
               extra={"id": 9007199254740993})
    db = project / "compile_commands.json"
    db.write_bytes(encode([row]))
    assert "OK" in run("check", db, "--files", "--includes", cwd=root.parent)
    out = root / "cache" / "Debug"
    code = root / "new code"
    destination = root / "compile_commands.json"
    flags = ("--map", sources, code, "--map", build, out, "--rebase-relative")
    result = json.loads(run("plan", db, *flags, "--details", "--fail-on-review"))
    change = result["changes"][0]
    assert change["fields"] == ["directory", "file", "arguments"], change
    assert [e.get("argument") for e in change["edits"]] == [None, None, 2, 6, 8], change
    full = root / "full database.json"
    assert run("remap", db, *flags, "-o", full) == ""
    after, = json.loads(full.read_bytes())
    target = (code / "a.c").as_posix()
    assert after == {**row, "directory": out.as_posix(), "file": target, "arguments": [
        "clang", "-I" + (code / "include").as_posix(), "-I", "generated",
        "-isystem", vendor.as_posix(), "-c", target, "-o", "a.o",
    ]}, after
    editor_plan = json.loads(run("plan", db, *flags, "--clangd", "--details", "--fail-on-review"))
    assert editor_plan["changes"][0]["fields"] == [*change["fields"], "extra"]
    assert editor_plan["changes"][0]["edits"] == change["edits"]
    assert run("remap", db, *flags, "--clangd", "-o", destination) == ""
    assert json.loads(destination.read_bytes()) == [{k: v for k, v in after.items() if k != "extra"}]
    assert db.read_bytes() == encode([row])
    out.parent.mkdir()
    build.rename(out)
    sources.rename(code)
    assert run("check", db, "--files", "--includes", fail=True) == ""
    assert "OK" in run("check", destination, "--files", "--includes", "--clangd")
    if clangd:
        subprocess.run([clangd, "--enable-config=false", "--log=error",
                        f"--compile-commands-dir={root}", f"--check={target}"],
                       check=True, timeout=45)
        print("PASS: clangd found source, generated and third-party headers after a split move.")
