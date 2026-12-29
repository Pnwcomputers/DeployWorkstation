#!/usr/bin/env python3
"""Check that ROADMAP.md and TODO.md keep the shared layout, so any session can pick up the next item.

Run from the repository root:  python3 .github/scripts/check_roadmap.py
Standard library only. Exits 1 and names each problem when something is wrong.
"""
import pathlib
import re
import sys

ROOT = pathlib.Path(sys.argv[1] if len(sys.argv) > 1 else ".").resolve()
FIELDS = ("Milestone", "Needs", "From", "Why", "Where", "Done when", "Issue")
NEEDS = ("nothing", "Jon", "decision", "hardware", "Windows", "server", "live deploy")
ROADMAP_SECTIONS = ("Where it stands", "Milestones", "Later")


def sections(text, level):
    """Return [(heading, body)] for headings of exactly this level, ignoring fenced code."""
    text = re.sub(r"^```.*?^```", "", text, flags=re.M | re.S)
    mark = "#" * level
    parts = re.split(rf"^{mark} (?!#)(.+)$", text, flags=re.M)
    return list(zip((h.strip() for h in parts[1::2]), parts[2::2]))


def main():
    problems = []
    docs = {}
    for name in ("ROADMAP.md", "TODO.md"):
        path = ROOT / name
        if not path.is_file():
            problems.append(f"{name} is missing")
        else:
            docs[name] = path.read_text(encoding="utf-8")
    if problems:
        return report(problems, 0)

    road = dict(sections(docs["ROADMAP.md"], 2))
    for wanted in ROADMAP_SECTIONS:
        if wanted not in road:
            problems.append(f"ROADMAP.md: section '## {wanted}' is missing")
    milestones = set()
    for heading, body in sections(road.get("Milestones", ""), 3):
        match = re.match(r"(M\d+): \S", heading)
        if not match:
            problems.append(f"ROADMAP.md: milestone heading '{heading}' should look like 'M1: Name'")
            continue
        if match[1] in milestones:
            problems.append(f"ROADMAP.md: {match[1]} is used twice")
        milestones.add(match[1])
        if "**Done when:**" not in body:
            problems.append(f"ROADMAP.md: {match[1]} has no '**Done when:**' line")

    todo = dict(sections(docs["TODO.md"], 2))
    for wanted in ("Open", "Done"):
        if wanted not in todo:
            problems.append(f"TODO.md: section '## {wanted}' is missing")
    seen = set()
    items = sections(todo.get("Open", ""), 3)
    for heading, body in items:
        match = re.match(r"([A-Z]+-\d+): \S", heading)
        if not match:
            problems.append(f"TODO.md: item heading '{heading}' should look like 'AB-01: Title'")
            continue
        item = match[1]
        if item in seen:
            problems.append(f"TODO.md: {item} is used twice")
        seen.add(item)
        values = dict(re.findall(r"^- \*\*([^*]+):\*\* *(.*)$", body, flags=re.M))
        for field in FIELDS:
            if not values.get(field, "").strip():
                problems.append(f"TODO.md: {item} has no '{field}'")
        needs = [n.strip() for n in values.get("Needs", "").split(",") if n.strip()]
        for need in needs:
            if need not in NEEDS:
                problems.append(f"TODO.md: {item} needs '{need}', which is not one of: {', '.join(NEEDS)}")
        if "nothing" in needs and len(needs) > 1:
            problems.append(f"TODO.md: {item} can't need 'nothing' and something else")
        if values.get("Milestone") and values["Milestone"].strip() not in milestones:
            problems.append(f"TODO.md: {item} names milestone '{values['Milestone']}', which ROADMAP.md lacks")
        issue = values.get("Issue", "").strip()
        if issue and not re.fullmatch(r"#\d+|none yet|private", issue):
            problems.append(f"TODO.md: {item} has issue '{issue}'; use '#12', 'none yet' or 'private'")
    for item in re.findall(r"^- ([A-Z]+-\d+):", todo.get("Done", ""), flags=re.M):
        if item in seen:
            problems.append(f"TODO.md: {item} is both open and done, or done twice")
        seen.add(item)
    return report(problems, len(items))


def report(problems, count):
    for problem in problems:
        print(f"::error::{problem}")
    if problems:
        print(f"{len(problems)} problem(s) found.")
        return 1
    print(f"ROADMAP.md and TODO.md are in order: {count} open item(s).")
    return 0


if __name__ == "__main__":
    sys.exit(main())
