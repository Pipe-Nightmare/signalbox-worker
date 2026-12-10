#!/usr/bin/env python3
"""Decide whether a change is docs only, so CI can skip the macOS build and tests.

Reads changed paths, one per line, on standard input, from the repository root. Exits 0 when
the change is docs only, 1 when it needs the full gate. Prints the deciding reason either way.

A path is documentation when all three hold:
- it ends in `.md` or `.txt`;
- it sits at the repository root, under `docs/` or under `.github/`;
- no tracked file other than Markdown or text quotes it. Some tests read a document directly,
  `appendingPathComponent("docs/ACCEPTANCE.md")`, so a document whose path or file name appears
  as a whole quoted string in code or tests is code. A mention in a comment ("see
  docs/RECOVERY.md") is not a read and does not count. This is checked against the tree, not a
  list, so a new test that reads a document is covered without editing this file.
An empty list is not docs only: it means the diff could not be read, and the full gate is the
safe answer.

`--self-test` checks these rules and exits 0 when they hold.
"""
import subprocess
import sys
from pathlib import PurePosixPath

DOC_SUFFIXES = (".md", ".txt")
DOC_ROOTS = ("docs/", ".github/")


def ere_escape(text):
    """`text` as a literal in a POSIX extended regular expression, as git grep -E reads it."""
    return "".join("\\" + c if c in ".^$*+?()[]{}|\\" else c for c in text)


def quoted_patterns(path):
    """Extended regular expressions for `path` read as a quoted string: the whole path, the file
    name on its own, or the path at the end of a longer one ("\\(root)/docs/REVIEW.md")."""
    name = PurePosixPath(path).name
    quote = "[\"']"
    patterns = [f"{quote}(\\./)?{ere_escape(path)}{quote}", f"{quote}{ere_escape(name)}{quote}"]
    if "/" in path:
        patterns.append(f"/{ere_escape(path)}{quote}")
    return patterns


def tracked_mentions(path):
    """True when a tracked file that is not Markdown or text quotes `path` or its file name."""
    args = ["git", "grep", "-l", "-E", "-I"]
    for pattern in quoted_patterns(path):
        args += ["-e", pattern]
    args += ["--", ".", ":(exclude)*.md", ":(exclude)*.txt", ":(exclude)test/docs_only.py"]
    result = subprocess.run(args, capture_output=True, text=True)
    if result.returncode not in (0, 1):
        raise RuntimeError(result.stderr.strip() or "git grep failed")
    return result.returncode == 0


def needs_gate(path, mentions):
    """The reason this path needs the full gate, or None when it is documentation."""
    if not path.endswith(DOC_SUFFIXES):
        return f"{path} is not .md or .txt"
    if "/" in path and not path.startswith(DOC_ROOTS):
        return f"{path} is outside the root, docs/ and .github/"
    if mentions(path):
        return f"{path} is read by a tracked code or test file"
    return None


def classify(paths, mentions=tracked_mentions):
    """(docs_only, reason) for a list of changed paths."""
    paths = [p.strip() for p in paths if p.strip()]
    if not paths:
        return False, "no changed paths were read"
    for path in paths:
        try:
            reason = needs_gate(path, mentions)
        except Exception as error:  # an unreadable tree is never docs only
            return False, f"could not check {path}: {error}"
        if reason:
            return False, reason
    return True, f"{len(paths)} documentation file(s) only"


def self_test():
    read_by_tests = {"docs/ACCEPTANCE.md", "docs/REVIEW.md"}

    def mentions(name):
        return name in read_by_tests

    def broken(name):
        raise RuntimeError("no repository")

    cases = [
        (["README.md", "SPEC.md", "docs/INSTALLATION.md", ".github/pull_request_template.md"], mentions, True),
        (["NOTICE.txt"], mentions, True),
        ([], mentions, False),
        (["SPEC.md", "Services/WorkerService/Pairing.swift"], mentions, False),
        (["docs/ACCEPTANCE.md"], mentions, False),
        (["docs/REVIEW.md"], mentions, False),
        (["Resources/PairingFixtures/README.md"], mentions, False),
        (["Tests/Fixtures/notes.md"], mentions, False),
        ([".github/workflows/ci.yml"], mentions, False),
        (["docs/brand/mark.svg"], mentions, False),
        (["README.md"], broken, False),
    ]
    failed = [(paths, want) for paths, check, want in cases if classify(paths, check)[0] != want]
    for paths, want in failed:
        print(f"FAIL docs_only {paths}: expected {want}")
    print(f"docs_only self-test: {'FAILED' if failed else 'passed'} ({len(cases)} cases)")
    return 1 if failed else 0


if __name__ == "__main__":
    if "--self-test" in sys.argv[1:]:
        sys.exit(self_test())
    docs_only, reason = classify(sys.stdin.read().splitlines())
    print(f"{'docs only' if docs_only else 'full gate'}: {reason}")
    sys.exit(0 if docs_only else 1)
