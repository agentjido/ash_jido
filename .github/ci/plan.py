"""Choose a small, auditable ExUnit job or the original complete matrix."""

import json
import os
from pathlib import Path
import re
import subprocess


def git(*args):
    return subprocess.check_output(["git", *args], timeout=25).decode("utf-8")


def sha(value):
    if not re.fullmatch("[0-9a-f]{40}", value) or value == "0" * 40:
        raise ValueError("missing commit")
    return value


def revisions(event, doc, revision):
    if event == "push" and doc["ref"].startswith("refs/heads/") and doc["after"] == revision:
        return sha(doc["before"]), revision
    if event == "pull_request":
        pr = doc["pull_request"]
        base, head = sha(pr["base"]["sha"]), sha(pr["head"]["sha"])
        if git("show", "-s", "--format=%P", revision).strip() == f"{base} {head}":
            return sha(git("merge-base", "--all", base, head).strip()), head
    raise ValueError("unknown comparison")


TEST = re.compile(r"(?:apps/[a-z0-9_]+/)?test/(?:[A-Za-z0-9_-]+/)*[A-Za-z0-9_-]+_test\.exs")
DOC = re.compile(r"(?:README|(?:docs|guides)/(?:[A-Za-z0-9_-]+/)*[A-Za-z0-9_-]+)\.md")
SPECIAL = set("support fixtures integration integrations contracts plumbline external perf live native e2e acceptance".split())


def plain(path, text):
    if not TEST.fullmatch(path) or SPECIAL.intersection(path.split("/")):
        return False
    if re.search(r"^\s*@(?:module|describe)?tag(?!\s+:tmp_dir\b)|^\s*doctest\b", text, re.M):
        return False
    uses = re.findall(r"^\s*use\s+([^\s,]+)", text, re.M)
    return uses == ["ExUnit.Case"] and re.search(r'^\s*test\s+["(]', text, re.M)


def leaf(path, base, revision):
    # Only a body edit in one module with a matching test. An external
    # reference or a change to the public declarations needs the full suite.
    match = re.fullmatch(r"((?:apps/[a-z0-9_]+/)?)lib/((?:[a-z0-9_]+/)+[a-z0-9_]+)\.ex", path)
    if not match or SPECIAL.intersection(path.split("/")):
        return None
    target = f"{match[1]}test/{match[2]}_test.exs"
    if not Path(target).is_file() or not plain(target, Path(target).read_text()):
        return None
    src = Path(path).read_text()
    modules = re.findall(r"^\s*defmodule\s+([A-Z]\w*(?:\.[A-Z]\w*)+)\s+do\s*$", src, re.M)
    if len(modules) != 1 or re.search(r"\b(?:defmacro|defprotocol|defimpl|defdelegate|use)\b|@behaviour", src):
        return None
    before = git("show", f"{base}:{path}")
    declarations = r"^\s*(?:@|def|use |require |import |alias ).*$"
    if re.findall(declarations, before, re.M) != re.findall(declarations, src, re.M):
        return None
    symbol = modules[0].split(".")[-1]
    refs = subprocess.run(
        ["git", "grep", "-w", "-l", "-F", "-e", symbol, revision, "--",
         "*.ex", "*.exs", f":(exclude){path}", f":(exclude){target}"],
        timeout=15, stdout=subprocess.DEVNULL,
    )
    return target if refs.returncode == 1 else None


def plan(event, doc, revision, repo):
    base, head = revisions(event, doc, sha(revision))
    diff = git("diff", "--no-renames", "--name-status", "-z", base, head, "--").split("\0")[:-1]
    changes = list(zip(diff[::2], diff[1::2]))
    if not 1 <= len(changes) <= 20 or not all(op in ("A", "M") for op, _ in changes):
        return None
    if re.search(r"(?:^|\0)(?:120000|160000) ", git("ls-files", "-s", "-z")):
        return None
    note = [f"Compare {base}..{head}", f"Test {revision}"]
    if all(DOC.fullmatch(p) and Path(p).is_file() for _, p in changes):
        return "docs", "", note + [p + " - documentation" for _, p in changes]
    tests = set()
    for op, path in changes:
        if TEST.fullmatch(path) and (repo == "agentjido/jido_connect") == path.startswith("apps/"):
            if not plain(path, Path(path).read_text()):
                return None
            if op == "M" and not plain(path, git("show", f"{base}:{path}")):
                return None
            tests.add(path)
            note.append(path + " - direct ExUnit edit")
        elif op == "M" and len(changes) <= 2 and (target := leaf(path, base, revision)):
            tests.add(target)
            note.append(f"{path} - matched {target}")
        else:
            return None
    if len({p.split("/test/")[0] for p in tests if p.startswith("apps/")}) > 1:
        return None
    # Harness tracks coverage in its test alias. Preserve the complete sample.
    args = "" if repo == "agentjido/jido_harness" else " " + " ".join(sorted(tests))
    cmd = "mix format --check-formatted\nmix compile --warnings-as-errors\n"
    if repo == "agentjido/jido_realm":
        cmd = 'git config --global user.name "Jido CI"\ngit config --global user.email "ci@agentjido.xyz"\numask 022\n' + cmd
    cmd += 'set -eo pipefail\nmix test' + args + ' | tee "$RUNNER_TEMP/selected.log"\n'
    # Mix exits nonzero on failure (pipefail above). Also reject an empty
    # selection. ExUnit 1.20 prints "Result: 2 passed", older versions print
    # "2 tests, 0 failures". Remove color codes used by some Mix aliases.
    cmd += r"""awk '
      { gsub(/\033\[[0-9;]*m/, "") }
      /^Result: / { if ($2 + 0 > 0 && $3 ~ /^passed/) ran = 1; next }
      /^[0-9]+ .*0 failures?/ {
        n = 0
        for (i = 2; i <= NF; i++) {
          if ($i ~ /^(tests?|doctests?|property|properties),$/) n += $(i-1)
          if ($i ~ /^(excluded|skipped)/) n -= $(i-1)
        }
        if (n > 0) ran = 1
      }
      END { exit !ran }
    ' "$RUNNER_TEMP/selected.log" """
    return "selected", cmd.strip(), note + ["mix test" + args]


if __name__ == "__main__":
    env = os.environ
    try:
        result = plan(env["GITHUB_EVENT_NAME"], json.loads(Path(env["GITHUB_EVENT_PATH"]).read_bytes()),
                      env["GITHUB_SHA"], env["GITHUB_REPOSITORY"])
    except (OSError, ValueError, KeyError, TypeError, subprocess.SubprocessError):
        result = None
    if result:
        mode, command, lines = result
        with open(env["GITHUB_OUTPUT"], "a") as out:
            print(f"mode={mode}", file=out)
            print("command=" + json.dumps(command), file=out)
            print("note=" + json.dumps("\n".join(lines)), file=out)
