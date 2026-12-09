#!/usr/bin/env python3
"""Generate direct-commit release notes, alongside GitHub's generated PR notes."""
import argparse
import re
import subprocess
from pathlib import Path

SEMVER = re.compile(r"v(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\Z")
REPOSITORY = re.compile(r"[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+\Z")


def git(*args):
    return subprocess.check_output(["git", *args], text=True).strip()


def version(tag):
    match = SEMVER.fullmatch(tag)
    return tuple(map(int, match.groups())) if match else None


def escape(text):
    return re.sub(r"([\\`*_{}\[\]()<>!#|~])", r"\\\1", text)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("tag")
    parser.add_argument("--repo", required=True)
    parser.add_argument("--output", required=True, type=Path)
    parser.add_argument("--ref", help="Commit to preview; defaults to the release tag")
    args = parser.parse_args()
    current = version(args.tag)
    if current is None:
        parser.error("tag must be a stable vMAJOR.MINOR.PATCH without leading zeroes")
    if not REPOSITORY.fullmatch(args.repo) or any(part in {".", ".."} for part in args.repo.split("/")):
        parser.error("repo must be OWNER/REPO")
    # Resolve once to a commit hash; options and revision syntax cannot reach log.
    target = git("rev-parse", "--verify", "--end-of-options", (args.ref or args.tag) + "^{commit}")
    candidates = [(version(tag), tag) for tag in git("tag", "--merged", target).splitlines()]
    previous = max(((number, tag) for number, tag in candidates if number is not None and number < current), default=None)
    base = f"https://github.com/{args.repo}"
    revision = f"{previous[1]}..{target}" if previous else target
    commits = git("log", "--format=%H%x09%s", revision, "--").splitlines()
    lines = [f"## Changes in {args.tag}", ""]
    if previous:
        lines += [f"Changes since [{previous[1]}]({base}/releases/tag/{previous[1]}).", ""]
    else:
        lines += ["Initial release.", ""]
    for commit in commits:
        sha, subject = commit.split("\t", 1)
        lines.append(f"- {escape(subject)} ([{sha[:7]}]({base}/commit/{sha}))")
    if not commits:
        lines.append("No new commits since the previous release.")
    lines += ["", "## Requirements", "", "- NotProton 1.3.0 or newer.", "- See the README for supported runners and installation instructions."]
    if previous:
        lines += ["", f"[Full changelog]({base}/compare/{previous[1]}...{args.tag})"]
    args.output.parent.mkdir(parents=True, exist_ok=True)
    args.output.write_text("\n".join(lines) + "\n")


if __name__ == "__main__":
    main()
