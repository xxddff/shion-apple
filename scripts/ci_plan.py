#!/usr/bin/env python3
"""Select Shion Reborn CI work on Linux before reserving any macOS runner."""
import json
import os
from pathlib import Path
import re
import subprocess

ROOT = Path(__file__).resolve().parents[1]
FULL = {"protocol", "core", "swift", "mac", "xcode"}
# A pull request that stays inside these folders skips the installer, which every push to main/reborn still
# builds, launches and checks. The Swift tests compile the app's own files as well (see Package.swift).
LIBRARIES = ("protocol/", "Core/", "Prose/", "Sources/")
# Nothing Core or Prose is made of lives here, so their tests have nothing new to say on the Mac.
ABOVE_CORE = ("Sources/", "Tests/", "Apps/", "docs/")
WINDOWS = r"\.(NativeWindowTests|QuickAskPanelTests|ShionUISnapshotRendererTests)/"

_MODIFIERS = {
    "public",
    "internal",
    "package",
    "fileprivate",
    "private",
    "final",
    "open",
    "nonisolated",
    "static",
    "class",
}


def for_path(path):
    if path.startswith("docs/") or path in (".gitignore", "LICENSE") or ("/" not in path and path.endswith(".md")):
        return set()
    if path.startswith("scripts/tests/") or path in ("scripts/warm_mac.py", ".github/workflows/warm-mac.yml"):
        return set()
    if path == "scripts/codegen_swift.py":
        return {"protocol"}
    if path.startswith("protocol/"):
        return {"protocol", "core", "swift", "mac"}
    if path.startswith("Core/Tests/"):
        return {"core", "swift"}  # some of these tests only exist on the Mac
    if path.startswith("Prose/Tests/"):
        return {"core"}
    if path.startswith(("Core/", "Prose/")):
        return {"core", "swift", "mac"}
    if path.startswith("Apps/ShionMac/") or path in ("scripts/mac_archs.sh", "Apps/Entitlements/ShionMac.entitlements"):
        return {"mac"}
    if path.startswith(("Tests/ShionUITests/", "Tests/ShionMacSystemTests/")) or path in (
        "scripts/test_swift.sh",
        "scripts/vdisplay.m",
        "scripts/stage_mac_display.sh",
    ):
        return {"swift"}
    if path.startswith(("Sources/ShionUI/", "Sources/ShionMacSystem/")):
        return {"swift", "mac"}
    if path == "scripts/package_xcode.sh":
        return {"xcode"}
    # Root package manifests, XcodeGen spec, CI workflows, shared assets, and unknown files run full verification.
    return FULL


def changed_files(base):
    if not base or not re.fullmatch(r"[a-f0-9]{40}", base) or not base.strip("0"):
        return []
    try:
        # HEAD is the tested merge commit for a PR. Include both sides of renames.
        data = subprocess.check_output(["git", "diff", "--name-only", "--no-renames", "-z", base, "HEAD", "--"])
    except subprocess.CalledProcessError:
        return []
    return [os.fsdecode(p) for p in data.split(b"\0") if p]


def last_green(branch):
    """The commit of the newest push whose checks all passed. While pushes come in quickly, the ones in between
    are skipped, so the next run has to cover everything since then."""
    query = f"repos/{os.environ['GITHUB_REPOSITORY']}/actions/workflows/ci.yml/runs?branch={branch}&event=push&status=success&per_page=1"
    try:
        return subprocess.check_output(["gh", "api", query, "--jq", ".workflow_runs[0].head_sha"], text=True).strip()
    except (OSError, subprocess.CalledProcessError):
        return ""


def _strip_swift_comments_and_strings(source):
    """Replace Swift comments and string literals with spaces so structural tokens stay unambiguous."""
    out = []
    i = 0
    n = len(source)
    while i < n:
        ch = source[i]
        # Line comment
        if ch == "/" and i + 1 < n and source[i + 1] == "/":
            while i < n and source[i] != "\n":
                i += 1
            continue
        # Nested block comment
        if ch == "/" and i + 1 < n and source[i + 1] == "*":
            depth = 1
            i += 2
            while i < n and depth > 0:
                if source[i] == "/" and i + 1 < n and source[i + 1] == "*":
                    depth += 1
                    i += 2
                elif source[i] == "*" and i + 1 < n and source[i + 1] == "/":
                    depth -= 1
                    i += 2
                else:
                    if source[i] == "\n":
                        out.append("\n")
                    i += 1
            out.append(" ")
            continue
        # Raw string #"..."# or #"""..."""#
        if ch == "#":
            hashes = 0
            j = i
            while j < n and source[j] == "#":
                hashes += 1
                j += 1
            if j < n and source[j] == '"':
                triple = j + 2 < n and source[j : j + 3] == '"""'
                closing = ('"""' if triple else '"') + ("#" * hashes)
                i = j + (3 if triple else 1)
                end = source.find(closing, i)
                if end == -1:
                    break
                out.append("\n" * source[i:end].count("\n") + " ")
                i = end + len(closing)
                continue
        # Multiline or standard string literal
        if ch == '"':
            if i + 2 < n and source[i : i + 3] == '"""':
                i += 3
                while i < n:
                    if source[i] == "\\" and i + 1 < n:
                        if source[i + 1] == "\n":
                            out.append("\n")
                        i += 2
                        continue
                    if source[i : i + 3] == '"""':
                        i += 3
                        break
                    if source[i] == "\n":
                        out.append("\n")
                    i += 1
                out.append(" ")
                continue
            i += 1
            while i < n and source[i] != '"':
                if source[i] == "\\" and i + 1 < n:
                    i += 2
                    continue
                if source[i] == "\n":
                    out.append("\n")
                i += 1
            if i < n:
                i += 1
            out.append(" ")
            continue
        out.append(ch)
        i += 1
    return "".join(out)


def _skip_balanced_parens(tokens, idx):
    """If tokens[idx] == '(', return the index immediately after its matching ')'."""
    if idx >= len(tokens) or tokens[idx] != "(":
        return idx
    depth = 0
    while idx < len(tokens):
        if tokens[idx] == "(":
            depth += 1
        elif tokens[idx] == ")":
            depth -= 1
            if depth == 0:
                return idx + 1
        idx += 1
    return idx


def _skip_attributes_and_modifiers(tokens, idx):
    """Advance past @Attr / @Attr(...) and declaration modifiers before struct/enum/class/func."""
    while idx < len(tokens):
        tok = tokens[idx]
        if tok.startswith("@") and tok not in ("@Suite", "@Test"):
            idx = _skip_balanced_parens(tokens, idx + 1)
            continue
        if tok in _MODIFIERS and not (tok == "class" and idx + 1 < len(tokens) and re.fullmatch(r"[A-Za-z_]\w*", tokens[idx + 1])):
            idx += 1
            continue
        break
    return idx


def discover_swift_tests(root=None):
    """Discover both XCTest (class/func test*) and Swift Testing (@Suite/@Test) suites and cases."""
    base = root if root is not None else ROOT
    pkg_roots = [("Core", base / "Core/Tests"), (".", base / "Tests")]
    suites = set()   # (pkg, module, suite_path)
    tests = []       # (pkg, module, suite_path, method, kind)

    token_re = re.compile(r"@[A-Za-z_]\w*|`[A-Za-z_]\w*`|[A-Za-z_]\w*|[(){}:.]")

    for pkg, test_root in pkg_roots:
        for path in sorted(test_root.glob("Shion*Tests/*.swift")):
            module = path.parent.name
            cleaned = _strip_swift_comments_and_strings(path.read_text())
            raw_tokens = token_re.findall(cleaned)
            tokens = [t[1:-1] if (t.startswith("`") and t.endswith("`")) else t for t in raw_tokens]

            brace_depth = 0
            paren_depth = 0
            scopes = []  # list of (kind, name, open_brace_depth)
            pending = None

            i = 0
            n = len(tokens)
            while i < n:
                tok = tokens[i]
                if tok == "(":
                    paren_depth += 1
                    i += 1
                    continue
                if tok == ")":
                    paren_depth = max(0, paren_depth - 1)
                    i += 1
                    continue
                if paren_depth == 0 and tok == "{":
                    if pending is not None:
                        scopes.append((pending[0], pending[1], brace_depth))
                        pending = None
                    brace_depth += 1
                    i += 1
                    continue
                if paren_depth == 0 and tok == "}":
                    pending = None
                    brace_depth = max(0, brace_depth - 1)
                    while scopes and scopes[-1][2] == brace_depth:
                        scopes.pop()
                    i += 1
                    continue

                if paren_depth > 0:
                    i += 1
                    continue

                # Swift Testing @Suite
                if tok == "@Suite":
                    j = _skip_balanced_parens(tokens, i + 1)
                    j = _skip_attributes_and_modifiers(tokens, j)
                    if j + 1 < n and tokens[j] in ("struct", "enum", "class", "actor") and re.fullmatch(r"[A-Za-z_]\w*", tokens[j + 1]):
                        suite_name = tokens[j + 1]
                        prefix = "/".join(s[1] for s in scopes if s[0] in ("suite", "extension"))
                        full_suite = f"{prefix}/{suite_name}" if prefix else suite_name
                        suites.add((pkg, module, full_suite))
                        pending = ("suite", full_suite)
                        i = j + 2
                        continue

                # Swift Testing @Test
                if tok == "@Test":
                    j = _skip_balanced_parens(tokens, i + 1)
                    j = _skip_attributes_and_modifiers(tokens, j)
                    if j + 2 < n and tokens[j] == "func" and re.fullmatch(r"[A-Za-z_]\w*", tokens[j + 1]) and tokens[j + 2] == "(":
                        fn_name = tokens[j + 1]
                        enclosing = [s[1] for s in scopes if s[0] in ("suite", "extension")]
                        suite_path = enclosing[-1] if enclosing else path.stem
                        suites.add((pkg, module, suite_path))
                        tests.append((pkg, module, suite_path, fn_name, "testing"))
                        i = j + 2
                        continue

                # extension OuterSuite { ... }
                if tok == "extension" and i + 1 < n and re.fullmatch(r"[A-Za-z_]\w*", tokens[i + 1]):
                    parts = [tokens[i + 1]]
                    j = i + 2
                    while j + 1 < n and tokens[j] == "." and re.fullmatch(r"[A-Za-z_]\w*", tokens[j + 1]):
                        parts.append(tokens[j + 1])
                        j += 2
                    prefix = "/".join(s[1] for s in scopes if s[0] in ("suite", "extension"))
                    ext_path = "/".join(parts)
                    full_ext = f"{prefix}/{ext_path}" if prefix else ext_path
                    pending = ("extension", full_ext)
                    i = j
                    continue

                # XCTest class Foo: XCTestCase { ... }
                if tok == "class" and i + 1 < n and re.fullmatch(r"[A-Za-z_]\w*", tokens[i + 1]):
                    cls_name = tokens[i + 1]
                    j = i + 2
                    inherits_xctest = False
                    while j < n and tokens[j] != "{":
                        if tokens[j] == "XCTestCase":
                            inherits_xctest = True
                        j += 1
                    if inherits_xctest:
                        suites.add((pkg, module, cls_name))
                    pending = ("xctest", cls_name)
                    i += 2
                    continue

                # XCTest func testBar(...) inside a class scope
                if (
                    tok == "func"
                    and i + 2 < n
                    and tokens[i + 1].startswith("test")
                    and re.fullmatch(r"test\w*", tokens[i + 1])
                    and tokens[i + 2] == "("
                    and scopes
                    and scopes[-1][0] == "xctest"
                    and brace_depth == scopes[-1][2] + 1
                ):
                    cls_name = scopes[-1][1]
                    fn_name = tokens[i + 1]
                    suites.add((pkg, module, cls_name))
                    tests.append((pkg, module, cls_name, fn_name, "xctest"))
                    i += 2
                    continue

                i += 1

    return sorted(suites), tests


def _suite_selectors(module, suite_path):
    """Return valid user-facing filter selectors mapped to regex patterns for a discovered suite."""
    parts = suite_path.split("/")
    joined_re = r"[./]".join(re.escape(p) for p in parts)
    mapping = {}
    # Module-qualified selectors
    mod_re = r"^" + re.escape(module) + r"\." + joined_re + r"/"
    mapping[f"{module}.{'.'.join(parts)}"] = mod_re
    mapping[f"{module}.{'/'.join(parts)}"] = mod_re
    # Unqualified suite selectors (full nested path and innermost @Suite name)
    unqual_re = r"(?:^|[./])" + joined_re + r"/"
    mapping[".".join(parts)] = unqual_re
    mapping["/".join(parts)] = unqual_re
    mapping[parts[-1]] = r"(?:^|[./])" + re.escape(parts[-1]) + r"/"
    return mapping


def swift_match(name):
    """Match a whole XCTest or Swift Testing suite/method, with an optional module prefix."""
    if not name:
        return ""
    if not re.fullmatch(r"[A-Za-z_]\w*(?:[./][A-Za-z_]\w*)*", name, re.ASCII):
        raise ValueError("Swift filter must be a suite/class, testMethod, or Suite/testMethod.")

    suites, tests = discover_swift_tests(ROOT)

    suite_patterns = {module: r"^" + re.escape(module) + r"\." for _, module, _ in suites}  # a whole test target
    for _, module, suite_path in suites:
        for selector, pattern in _suite_selectors(module, suite_path).items():
            suite_patterns.setdefault(selector, pattern)

    test_patterns = {}
    bare_methods = set()
    for _, module, suite_path, method, _ in tests:
        bare_methods.add(method)
        for suite_sel, suite_pat in _suite_selectors(module, suite_path).items():
            # Replace trailing '/' on suite pattern with '/method(?:$|\()' so both XCTest and Swift Testing match.
            test_patterns.setdefault(
                f"{suite_sel}/{method}",
                suite_pat + re.escape(method) + r"(?:$|\()",
            )

    if name in suite_patterns:
        return suite_patterns[name]
    if name in test_patterns:
        return test_patterns[name]
    if "/" not in name and "." not in name and name in bare_methods:
        return r"/" + re.escape(name) + r"(?:$|\()"

    raise ValueError(
        "Unknown Swift test. Use a suite/class, testMethod, or Suite/testMethod from Core/Tests/Shion*Tests or Tests/Shion*Tests."
    )


def select(event, ref, inputs, paths=()):
    flags = {k for k, v in inputs.items() if v is True or v == "true"}
    shots = False
    swift_filter = ""
    packages = "Core Prose ."
    if event == "workflow_dispatch":
        if not ref.startswith("refs/heads/"):
            raise ValueError("Choose a branch for a manual build.")
        tasks = flags & FULL
        swift_filter = swift_match(inputs.get("swift_filter", "").strip())
        if "full" in flags:
            if swift_filter:
                raise ValueError("Full verification cannot be combined with a test filter.")
            tasks.update(FULL)
        if swift_filter:
            tasks.add("swift")
        shots = "capture_screenshots" in flags
        if shots and "swift" not in tasks:
            tasks.add("swift")
            swift_filter = WINDOWS
        if not tasks:
            tasks.add("mac")
    elif event == "push" and ref.startswith("refs/tags/v"):
        tasks = {"protocol", "core", "swift", "mac"}
        shots = True
    else:
        tasks = set().union(*(for_path(path) for path in paths)) if paths else set(FULL)
        relevant = [path for path in paths if for_path(path)]
        if event == "pull_request" and relevant and all(path.startswith(LIBRARIES) for path in relevant if "mac" in for_path(path)):
            tasks.discard("mac")
        if relevant and all(path.startswith(ABOVE_CORE) for path in relevant):
            packages = "."
        elif relevant and all(path.startswith("Core/Tests/") for path in relevant):
            packages = "Core"
        shots = event in ("push", "pull_request") and "swift" in tasks and packages != "Core"

    return {
        "protocol": "protocol" in tasks,
        "core": "core" in tasks,
        "swift": "swift" in tasks,
        "mac": "mac" in tasks,
        "xcode": "xcode" in tasks,
        "screenshots": shots,
        "swift_filter": swift_filter,
        "swift_packages": packages,
    }


def main():
    event, ref = os.environ["GITHUB_EVENT_NAME"], os.environ["GITHUB_REF"]
    data = json.loads(Path(os.environ["GITHUB_EVENT_PATH"]).read_text())
    paths = []
    if event == "pull_request":
        paths = changed_files(data["pull_request"]["base"]["sha"])
    elif event == "push" and not ref.startswith("refs/tags/"):
        paths = changed_files(last_green(ref.removeprefix("refs/heads/")))
    try:
        plan = select(event, ref, data.get("inputs", {}), paths)
    except ValueError as exc:
        raise SystemExit(str(exc)) from exc

    requested = [k for k in ("protocol", "core", "swift", "mac", "xcode", "screenshots") if plan[k]]
    summary = " · ".join(requested) or "Documentation only"
    print(summary)
    with open(os.environ["GITHUB_STEP_SUMMARY"], "a") as out:
        print("### Shion Apple\n\n" + summary, file=out)
        if plan["swift_filter"]:
            print(f"\nswift_filter `{plan['swift_filter']}`", file=out)
    with open(os.environ["GITHUB_OUTPUT"], "a") as out:
        for key, value in plan.items():
            text = value if isinstance(value, str) else json.dumps(value, separators=(",", ":"))
            print(f"{key}={text}", file=out)


if __name__ == "__main__":
    main()
