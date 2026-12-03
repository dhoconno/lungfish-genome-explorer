#!/usr/bin/env python3
"""unrouted-operation-begin.sh - Guard against OperationCenter.begin(...) calls that name no project.

Background (GitHub issue 37): each project window has its own Operations panel, and a row lists in a panel
when its OperationRouteContext names that window's project. A row with no context lists in every project's
panel (OperationCenter.swift, the close warning uses the same rule). So a begin(...) that a project window
starts must pass routeContext:, from MainSplitViewController.operationRouteContext, InspectorViewController's
operationRouteContext(for:), or OperationRouteContext.forWindow(_:) in a view or a window's content.

This script counts the .begin( calls in Sources that name operationType: and not routeContext: as their own
arguments. It skips string literals and comments while it matches parentheses, so a title that holds a
parenthesis or the word routeContext: cannot change a count. A file on ALLOWED is not counted: it begins
app-wide work, which belongs to no project and lists in every panel on purpose. Give each new entry a
one-line reason. The baseline is 0.

Usage:
    scripts/ratchets/unrouted-operation-begin.sh              # check against the recorded baseline
    scripts/ratchets/unrouted-operation-begin.sh --print      # print each call site and the count, no pass/fail
    scripts/ratchets/unrouted-operation-begin.sh --update     # rewrite the recorded baseline to the current count
                                                                (only for a deliberate, reviewed increase)

Exit codes: 0 = at or under baseline, 1 = over baseline (an unrouted begin(...) was added).
"""
import re
import sys
from pathlib import Path

REPO_ROOT = Path(__file__).resolve().parents[2]
SOURCES_DIR = REPO_ROOT / "Sources"
BASELINE_FILE = Path(__file__).resolve().with_suffix(".baseline")

# Files whose begin(...) calls are app-wide on purpose, each with its reason.
ALLOWED = {
    "Sources/LungfishApp/Views/PluginManager/PluginManagerViewModel+OperationBegin.swift":
        "plugin and pack installs and removals are app-wide",
    "Sources/LungfishApp/Views/PluginManager/RNASeqReferenceCatalogModel.swift":
        "the RNA-seq reference catalog installs into the app's reference store, not a project",
    "Sources/LungfishApp/Services/OperationCenterDependencySink.swift":
        "a missing tool dependency installs for the whole app",
    "Sources/LungfishApp/Views/DemoProjects/DemoProjectsViewModel.swift":
        "a demo project is made before it has a window",
    "Sources/LungfishApp/App/AppDelegate+MenuActionsOperationBegin.swift":
        "the UI-test seed has no project, so every panel shows it",
}

TOKEN = re.compile(r'//[^\n]*|/\*|#*"|\.begin\(')
INNER = re.compile(r'//[^\n]*|/\*|#*"|[()]')
SKIPPED = re.compile(r'//[^\n]*|/\*|#*"')
OPERATION_TYPE = re.compile(r"\boperationType\s*:")
ROUTE_CONTEXT = re.compile(r"\brouteContext\s*:")


def comment_end(text, start):
    """The index after the block comment that starts at text[start], which nests as in Swift."""
    depth, position = 0, start
    while position < len(text):
        if text.startswith("/*", position):
            depth += 1
            position += 2
        elif text.startswith("*/", position):
            depth -= 1
            position += 2
            if depth == 0:
                return position
        else:
            position += 1
    return len(text)


def string_end(text, start):
    """The index after the string literal that starts at text[start]: marks and a quote, one or three."""
    marks = 0
    while text[start + marks] == "#":
        marks += 1
    quote = start + marks
    triple = text.startswith('"""', quote)
    closer = ('"""' if triple else '"') + "#" * marks
    escape = "\\" + "#" * marks
    position = quote + (3 if triple else 1)
    while position < len(text):
        if text.startswith(escape + "(", position):
            position = paren_end(text, position + len(escape))
        elif text.startswith(escape, position):
            position += len(escape) + 1
        elif text.startswith(closer, position):
            return position + len(closer)
        else:
            position += 1
    return len(text)


def skip(text, match):
    """The index after the comment or string literal that `match` found."""
    if match.group().startswith("//"):
        return match.end()
    if match.group() == "/*":
        return comment_end(text, match.start())
    return string_end(text, match.start())


def paren_end(text, start):
    """The index after the parenthesis that closes the one at text[start], skipping strings and comments."""
    depth, position = 0, start
    while True:
        match = INNER.search(text, position)
        if match is None:
            return len(text)
        if match.group() in "()":
            depth += 1 if match.group() == "(" else -1
            position = match.end()
            if depth == 0:
                return position
        else:
            position = skip(text, match)


def masked(text):
    """The text with every comment and string literal blanked to spaces and the newlines kept."""
    pieces, position = [], 0
    while True:
        match = SKIPPED.search(text, position)
        if match is None:
            pieces.append(text[position:])
            return "".join(pieces)
        pieces.append(text[position:match.start()])
        end = skip(text, match)
        pieces.append(re.sub(r"[^\n]", " ", text[match.start():end]))
        position = end


def own_arguments(call):
    """The masked call text with everything inside a nested bracket or brace blanked: the call's own labels."""
    depth, kept = 0, []
    for character in masked(call):
        if character in "([{":
            depth += 1
            kept.append(" " if depth > 1 else character)
        elif character in ")]}":
            kept.append(" " if depth > 1 else character)
            depth -= 1
        else:
            kept.append(character if depth == 1 or character == "\n" else " ")
    return "".join(kept)


def begin_calls(text):
    """Yield (offset, call text) for each .begin( call that is code, not a string or a comment."""
    position = 0
    while True:
        match = TOKEN.search(text, position)
        if match is None:
            return
        if match.group() == ".begin(":
            yield match.start(), text[match.end() - 1:paren_end(text, match.end() - 1)]
            position = match.end()
        else:
            position = skip(text, match)


def find_call_sites():
    hits = []
    for path in sorted(SOURCES_DIR.rglob("*.swift")):
        relative = path.relative_to(REPO_ROOT).as_posix()
        if relative in ALLOWED:
            continue
        text = path.read_text(encoding="utf-8", errors="replace")
        if ".begin(" not in text:
            continue
        for offset, call in begin_calls(text):
            arguments = own_arguments(call)
            if OPERATION_TYPE.search(arguments) and not ROUTE_CONTEXT.search(arguments):
                hits.append(f"{relative}:{text.count(chr(10), 0, offset) + 1}")
    return sorted(hits)


def read_baseline():
    if not BASELINE_FILE.exists():
        return None
    content = BASELINE_FILE.read_text(encoding="utf-8").strip()
    if not content:
        return None
    try:
        return int(content.splitlines()[0])
    except ValueError:
        return None


def main(argv):
    hits = find_call_sites()
    count = len(hits)

    if "--print" in argv:
        for hit in hits:
            print(hit)
        print(f"TOTAL {count}")
        return 0

    if "--update" in argv:
        BASELINE_FILE.write_text(f"{count}\n", encoding="utf-8")
        print(f"Updated baseline to {count} OperationCenter.begin(...) call sites with no routeContext:.")
        return 0

    baseline = read_baseline()
    if baseline is None:
        print(
            f"unrouted-operation-begin: no baseline recorded at {BASELINE_FILE}. "
            f"Run with --update to record the current count ({count}).",
            file=sys.stderr,
        )
        return 1

    if count > baseline:
        print(
            f"unrouted-operation-begin: {count} call sites begin an operation with no routeContext:, "
            f"up from the recorded baseline of {baseline}.",
            file=sys.stderr,
        )
        print(
            "A row with no project lists in every project's Operations panel. Pass routeContext: "
            "(MainSplitViewController.operationRouteContext, InspectorViewController.operationRouteContext(for:), "
            "or OperationRouteContext.forWindow(view.window)). A file that begins app-wide work goes on ALLOWED in "
            "this script, with a one-line reason.",
            file=sys.stderr,
        )
        print("Offending call sites:", file=sys.stderr)
        for hit in hits:
            print(f"  {hit}", file=sys.stderr)
        return 1

    if count < baseline:
        print(
            f"unrouted-operation-begin: {count} call sites, down from the recorded "
            f"baseline of {baseline}. Run with --update to lower the baseline."
        )
    else:
        print(f"unrouted-operation-begin: {count} call sites, at the recorded baseline.")
    return 0


if __name__ == "__main__":
    import ratchet_baseline
    sys.exit(ratchet_baseline.run(main, sys.argv[1:], BASELINE_FILE))
