"""What the views may read, out of contracts/app_manager_ui_backend.cddl.

    contract.py          writes tests/qml/Contract.js
    contract.py --check  fails when that file is not what the contract gives, or when a view reads a name from a row or from
                         the backend that the contract does not have

A view sees each name of the contract in camelCase, and a uint64 as text, as Basecamp's view host hands them on (`can_uninstall` is
`canUninstall`, a `size_bytes` of 1024 is "1024")."""

import json
import pathlib
import re
import sys

HERE = pathlib.Path(__file__).resolve().parent
ROOT = HERE.parent.parent
TARGET = HERE / "Contract.js"
RULES = dict(re.findall(r"^app_ui\.(\w+) =(.*?)(?=^\S+ =|\Z)",
                        re.sub(r";.*", "", (ROOT / "contracts/app_manager_ui_backend.cddl").read_text(encoding="utf-8")),
                        re.M | re.S))
EMPTY = {"bool": False, "tstr": "", "uint32": 0, "uint64": "0", "[": []}
# What the views call the objects that the backend sends: a row of the list, and the backend itself. `ready` is the view host's.
ROWS = r"(?:appData|app|cell\.row|contextMenu\.appData|menuRow)"
BACKEND = r"(?:root\.backend|Backend|\bb)"
OF_THE_HOST = {"ready", "apps"}


def camel(name):
    return re.sub(r"_([a-z0-9])", lambda m: m[1].upper(), name)


def fields(rule):
    """The names and types of a map, or of the first of a method's answers, without the failure."""
    first = re.search(r"\{(.*?)\}", RULES[rule], re.S)
    return {camel(n): t for n, t in re.findall(r"(\w+): (\[|[\w.]+)", first[1])} if first else {}


def values(rule):
    return {n: EMPTY.get(t, {}) for n, t in fields(rule).items()}


def called(suffix):
    return {camel(r.removesuffix(suffix)): sorted(fields(r)) for r in RULES if r.endswith(suffix)}


def written():
    parts = {
        "appRow": values("app_row"),             # a row of `apps`: an app's or a section's
        "viewState": values("get_view_state_response"),
        "details": values("show_details_response"),
        "methods": called("_request"),           # each with what a view may send
        "events": called("_event"),
    }
    lines = [".pragma library", "", "// Made by contract.py from contracts/app_manager_ui_backend.cddl. Do not edit."]
    return "\n".join(lines + [f"var {n} = {json.dumps(v, indent=4, sort_keys=n in ('methods', 'events'))}" for n, v in parts.items()]) + "\n"


def strangers():
    """Where a view reads a name that the contract does not have."""
    row = set(fields("app_row"))
    backend = set(fields("get_view_state_response")) | set(called("_request")) | OF_THE_HOST
    for file in sorted((ROOT / "qml").glob("*.*")):
        for number, line in enumerate(file.read_text(encoding="utf-8").splitlines(), 1):
            code = re.sub(r'//.*|"[^"]*"', "", re.sub(r'\bask\("(\w+)"', r"root.backend.\1", line))
            for objects, names in ((ROWS, row), (BACKEND, backend)):
                for name in re.findall(rf"(?<![\w.])(?:root\.|d\.)?{objects}\.(\w+)", code):
                    if name not in names:
                        yield f"{file.relative_to(ROOT)}:{number}: `{name}` is not in the contract"


if __name__ == "__main__":
    if sys.argv[1:] != ["--check"]:
        TARGET.write_text(written(), encoding="utf-8")
        sys.exit()
    wrong = list(strangers())
    if not TARGET.exists() or TARGET.read_text(encoding="utf-8") != written():
        wrong.append("tests/qml/Contract.js is not what the contract gives: run tests/qml/contract.py")
    print("\n".join(wrong) or "the views read what the contract has")
    sys.exit(1 if wrong else 0)
