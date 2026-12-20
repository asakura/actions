#!/usr/bin/env python3
"""Reduce two versions of a JavaScript bundle to the code that differs.

Usage: bump-sentinel-bundle.py LABEL OLD NEW OLD_DIR NEW_DIR MAX_UNIT_BYTES
  LABEL           the file's path, used in the notes.
  OLD, NEW        the two versions of the file; /dev/null for a missing one.
  OLD_DIR         empty directory to write the old side's units into.
  NEW_DIR         empty directory to write the new side's units into.
  MAX_UNIT_BYTES  the largest unit, in bytes, that is kept whole.

A bundle holds hundreds of modules, and a release renumbers, renames and
re-comments many of them. This script splits each version into units (a webpack
or ncc module, a rolldown region, an esbuild module, a top-level statement),
prints each unit through esbuild, which drops every comment and the layout,
and writes only the units that differ: each changed unit as the same file name
in both directories, so that `diff -ruN` on them shows what changed, and each
new unit in NEW_DIR only. A nested bundle is split the same way, however deep.
It prints notes on stdout: the units that were removed (by name only), the
modules whose requires changed, and the units that esbuild could not parse,
which are written as they were, comments included.

A unit is the same when it is the same after esbuild renames its local
identifiers. A changed unit is paired with the old unit of the same name or,
failing that, with the old unit that shares the most lines (at least
MIN_SIMILARITY). Copies of one unit are written once.

Require ids are rewritten to 0 in the printed text, because a release
renumbers them, so a call that now reaches another module would look the same.
Each module's requires are therefore compared by the content of their
targets, and a difference is a note.

esbuild only prints the text it is given; nothing is built or run. Its path
comes from PATH.
"""

# pylint: disable=invalid-name # the file name is kebab-case like every script here
import hashlib
import re
import subprocess
import sys
from concurrent.futures import ThreadPoolExecutor
from dataclasses import dataclass, field
from pathlib import Path

USAGE = "usage: bump-sentinel-bundle.py LABEL OLD NEW OLD_DIR NEW_DIR MAX_UNIT_BYTES"
MIN_SIMILARITY = 0.4
ESBUILD_TIMEOUT_SECONDS = 300
MAX_FILE_NAME = 100
ARGUMENTS = 6
WORKERS = 8

REQUIRE = r"__(?:nccwpck|webpack)_require__\d*"
REQUIRE_CALL = re.compile(REQUIRE + r'\((\d+|"[^"\n]+")\)')
MODULE = re.compile(r'^/\*\*\*/ (\d+|"[^"\n]+"):\n', re.MULTILINE)
BUNDLE_TAIL = re.compile(r"\n/\*{6}/\s+\}\);")
MODULE_WRAPPER = re.compile(r"/\*\*\*/ \(.*\{\n")
REGION = re.compile(r"^//#region (.*)$", re.MULTILINE)
ESBUILD_MODULE = re.compile(r"(?:\A|(?<=\n\n))// (\S+\.(?:[cm]?[jt]sx?|json))$", re.MULTILINE)
TOP_LEVEL_LINE = re.compile(r"^(?=[^\s})\]])", re.MULTILINE)
DECLARED_NAME = re.compile(r"(?:async function\*?|function\*?|class|var|let|const) ([\w$]+)")
UNIT_FUNCTION = re.compile(r"^function __u\(\) ?\{\n?")
UNSAFE_NAME = re.compile(r"[^A-Za-z0-9._@+-]")


@dataclass
class Bundle:
    """One version of a bundle, split into units.

    raw: unit key -> text as written.
    groups: key of a webpack module -> keys of the units it produced (a module
        that holds regions is not a unit itself).
    scope: unit key -> key prefix of the webpack bundle whose ids the unit's
        requires use; a bundle nested in a module has its own ids.
    printed: unit key -> readable text without comments, requires as 0.
    same_form: unit key -> text that is equal for equal code under renaming.
    unparsed: keys of units esbuild could not parse; their text is as written.
    """

    raw: dict[str, str]
    groups: dict[str, list[str]]
    scope: dict[str, str]
    printed: dict[str, str] = field(default_factory=dict)
    same_form: dict[str, str] = field(default_factory=dict)
    unparsed: set[str] = field(default_factory=set)


def digest(text: str) -> str:
    """Return a short stable hash of text."""
    return hashlib.sha256(text.encode()).hexdigest()


def add_unit(units: dict[str, str], key: str, text: str) -> str:
    """Add a unit and return its key; a key that is taken gets a number, so no text is lost."""
    unique = key
    count = 1
    while unique in units:
        count += 1
        unique = f"{key}#{count}"
    units[unique] = text
    return unique


def unwrap(body: str) -> str:
    """Return a webpack module's body without its function wrapper."""
    body = body.rstrip().rstrip(",")
    opening = MODULE_WRAPPER.match(body)
    if opening and body.endswith("\n/***/ })"):
        return body[opening.end() : body.rindex("\n/***/ })")]
    return body


def split_by_markers(text: str, prefix: str, units: dict[str, str]) -> bool:
    """Split text at rolldown regions or esbuild modules; False if it has none."""
    for pattern, tag in ((REGION, "R:"), (ESBUILD_MODULE, "E:")):
        marks = [(m.start(), m.group(1)) for m in pattern.finditer(text)]
        if len(marks) < 2:
            continue
        if marks[0][0]:
            add_unit(units, prefix + "head", text[: marks[0][0]])
        for index, (start, name) in enumerate(marks):
            end = marks[index + 1][0] if index + 1 < len(marks) else len(text)
            explode(text[start:end], f"{prefix}{tag}{name}/", units, {}, {})
        return True
    return False


def explode(
    text: str,
    prefix: str,
    units: dict[str, str],
    groups: dict[str, list[str]],
    scope: dict[str, str],
) -> None:
    """Split text into units, and the units into units again while they are bundles."""
    parts = MODULE.split(text)
    if len(parts) > 4:
        scope[add_unit(units, prefix + "head", parts[0])] = prefix
        for index in range(1, len(parts), 2):
            module_id, body = parts[index], parts[index + 1]
            if index + 2 >= len(parts):
                body, *tail = BUNDLE_TAIL.split(body, maxsplit=1)
                if tail:
                    scope[add_unit(units, prefix + "tail", tail[0])] = prefix
            key = f"{prefix}m{module_id}/"
            before = set(units)
            explode(unwrap(body), key, units, groups, scope)
            groups[key] = sorted(set(units) - before)
            for unit in groups[key]:
                scope.setdefault(unit, prefix)
        return
    if not split_by_markers(text, prefix, units):
        add_unit(units, prefix, text)


def statements(text: str) -> dict[str, str] | None:
    """Split printed text into its top-level statements (esbuild prints them at column 0)."""
    starts = [m.start() for m in TOP_LEVEL_LINE.finditer(text)]
    if len(starts) < 2:
        return None
    units: dict[str, str] = {}
    for index, start in enumerate(starts):
        end = starts[index + 1] if index + 1 < len(starts) else len(text)
        declared = DECLARED_NAME.match(text, start)
        add_unit(units, f"S:{declared.group(1) if declared else '#'}/", text[start:end])
    return units


def run_esbuild(source: str, flags: list[str]) -> str | None:
    """Print source through esbuild; None when esbuild rejects it."""
    command = ["esbuild", "--loader=js", "--legal-comments=none", "--log-level=error", *flags]
    result = subprocess.run(
        command,
        input=source,
        capture_output=True,
        text=True,
        check=False,
        timeout=ESBUILD_TIMEOUT_SECONDS,
    )
    return None if result.returncode else result.stdout


def print_unit(text: str, flags: list[str]) -> str | None:
    """Print one unit through esbuild; None when esbuild cannot parse it.

    A unit is printed alone: in a run with other units, esbuild renames a local
    name that another unit uses as a global, so the same code would print
    differently depending on its neighbours. The wrapper allows a top-level
    return, which a module body has.
    """
    printed = run_esbuild(f"function __u(){{\n{text}\n}}\n", flags)
    if printed is None:
        return None
    return UNIT_FUNCTION.sub("", printed, count=1).rsplit("}", 1)[0]


def print_units(units: dict[str, str], flags: list[str]) -> tuple[dict[str, str], set[str]]:
    """Print every unit, several at a time.

    A unit esbuild cannot parse comes back as written, and its key is in the
    second result.
    """
    with ThreadPoolExecutor(max_workers=WORKERS) as pool:
        results = list(pool.map(lambda text: print_unit(text, flags), units.values()))
    printed: dict[str, str] = {}
    unparsed: set[str] = set()
    for (key, text), result in zip(units.items(), results, strict=True):
        printed[key] = text if result is None else result
        if result is None:
            unparsed.add(key)
    return printed, unparsed


def split_oversized(bundle: Bundle, max_unit_bytes: int) -> None:
    """Replace each unit over the limit by its top-level statements, if it has any."""
    oversized = [k for k, v in bundle.printed.items() if len(v) > max_unit_bytes]
    for key in [k for k in oversized if k not in bundle.unparsed]:
        parts = statements(bundle.printed[key])
        if parts is None:
            continue
        del bundle.printed[key], bundle.raw[key]
        for part_key, part in parts.items():
            bundle.printed[key + part_key] = bundle.raw[key + part_key] = part
            bundle.scope[key + part_key] = bundle.scope.get(key, "")
        for members in bundle.groups.values():
            if key in members:
                members.remove(key)
                members.extend(key + part_key for part_key in parts)


def read_bundle(text: str, max_unit_bytes: int) -> Bundle:
    """Split text into units and print them; a unit over the limit is split into statements."""
    raw: dict[str, str] = {}
    groups: dict[str, list[str]] = {}
    scope: dict[str, str] = {}
    explode(text, "", raw, groups, scope)
    stripped, unparsed_first = print_units(raw, ["--minify-whitespace"])
    printed, unparsed_second = print_units(stripped, [])
    bundle = Bundle(raw, groups, scope, printed, {}, unparsed_first | unparsed_second)
    for key, value in printed.items():
        bundle.printed[key] = re.sub(r"^  ", "", value, flags=re.MULTILINE)
    split_oversized(bundle, max_unit_bytes)
    for key, value in bundle.printed.items():
        bundle.printed[key] = REQUIRE_CALL.sub("__require__(0)", value)
    return bundle


def rename_insensitive(bundle: Bundle, key: str) -> str:
    """Print one unit with its local identifiers renamed by esbuild, for equality."""
    if key in bundle.unparsed:
        return bundle.printed[key]
    flags = ["--minify-identifiers", "--minify-whitespace", "--minify-syntax"]
    printed = print_unit(bundle.printed[key], flags)
    return bundle.printed[key] if printed is None else printed


def set_same_form(old: Bundle, new: Bundle) -> None:
    """Fill same_form of both bundles.

    esbuild is run only for a unit whose printed text has no equal on the other side.
    """
    old_texts = {digest(v) for v in old.printed.values()}
    new_texts = {digest(v) for v in new.printed.values()}
    for bundle, other in ((old, new_texts), (new, old_texts)):
        for key, text in bundle.printed.items():
            known = digest(text) in other and key not in bundle.unparsed
            bundle.same_form[key] = text if known else rename_insensitive(bundle, key)


def lines_of(text: str) -> set[str]:
    """Return the distinct non-empty lines of text, stripped."""
    return {line.strip() for line in text.splitlines() if line.strip()}


def exact_pairs(old: Bundle, new: Bundle) -> dict[str, str]:
    """Pair each new unit with an old unit of the same form, the same key first.

    An old unit is paired once: a new unit that repeats it has no pair, so a
    statement or module that now exists twice is read.
    """
    by_form: dict[str, list[str]] = {}
    for key, form in old.same_form.items():
        by_form.setdefault(digest(form), []).append(key)
    pairs: dict[str, str] = {}
    for key, form in new.same_form.items():
        candidates = by_form.get(digest(form), [])
        if key in candidates:
            pairs[key] = key
            candidates.remove(key)
    for key, form in new.same_form.items():
        candidates = by_form.get(digest(form), [])
        if key not in pairs and candidates:
            pairs[key] = candidates.pop(0)
    return pairs


def split_copies(new: Bundle, pairs: dict[str, str]) -> tuple[list[str], list[tuple[str, str]]]:
    """Split the unpaired new units into one of each form and its copies (copy, original)."""
    distinct: list[str] = []
    first: dict[str, str] = {}
    copies: list[tuple[str, str]] = []
    for key in new.printed:
        if key in pairs:
            continue
        form = digest(new.same_form[key])
        if form in first:
            copies.append((key, first[form]))
        else:
            first[form] = key
            distinct.append(key)
    return distinct, copies


def most_similar(text: str, candidates: dict[str, set[str]]) -> str | None:
    """Return the candidate that shares most lines with text, if enough of them."""
    mine = lines_of(text)
    best, best_score = None, MIN_SIMILARITY
    for key, theirs in candidates.items():
        if mine and theirs:
            score = len(mine & theirs) / len(mine | theirs)
            if score >= best_score:
                best, best_score = key, score
    return best


def pair_units(old: Bundle, new: Bundle) -> tuple[dict[str, str], list[str], list[str]]:
    """Pair each new unit with the old unit it came from.

    Returns the pairs (new key -> old key), the new keys that still have to be
    read (changed or new, one per distinct unit), and the old keys left over.
    """
    pairs = exact_pairs(old, new)
    paired_old = set(pairs.values())
    left_old = {key: lines_of(text) for key, text in old.printed.items() if key not in paired_old}
    to_read, copies = split_copies(new, pairs)
    for key in sorted(to_read, key=lambda k: -len(new.printed[k])):
        if key in left_old:
            match: str | None = key
        elif key in new.unparsed:
            match = None
        else:
            match = most_similar(new.printed[key], left_old)
        if match is not None:
            pairs[key] = match
            del left_old[match]
    for copy, original in copies:
        if original in pairs:
            pairs[copy] = pairs[original]
    return pairs, to_read, list(left_old)


def required_ids(text: str) -> list[str]:
    """Return the module ids a unit requires, in order."""
    return REQUIRE_CALL.findall(text)


def require_notes(old: Bundle, new: Bundle, pairs: dict[str, str]) -> list[str]:
    """Describe each module whose requires reach other code than before.

    A target is the content of the unit or units of that module; a module that
    holds copies counts as one. A require of a module that is new counts as new.
    The requires are compared in the order of the code, because the printed code
    names no module: two calls that swap their targets print the same.
    """

    def old_form(key: str) -> str:
        return digest(old.same_form[key])

    def new_target(key: str, module_id: str) -> tuple[str, ...]:
        members = new.groups.get(f"{new.scope[key]}m{module_id}/", [])
        return tuple(sorted(old_form(pairs[m]) if m in pairs else f"new {m}" for m in members))

    def old_target(key: str, module_id: str) -> tuple[str, ...]:
        members = old.groups.get(f"{old.scope[key]}m{module_id}/", [])
        return tuple(sorted(old_form(m) for m in members))

    notes = []
    for key in new.raw:
        if key not in pairs or key not in new.scope or pairs[key] not in old.scope:
            continue
        now = [(new_target(key, i), f"m{i}/") for i in required_ids(new.raw[key])]
        before = [(old_target(pairs[key], i), f"m{i}/") for i in required_ids(old.raw[pairs[key]])]
        if [t for t, _ in now] == [t for t, _ in before]:
            continue
        now_set, before_set = {t for t, _ in now}, {t for t, _ in before}
        if now_set == before_set:
            notes.append(f"{key} requires the same modules in another order or count")
            continue
        added = [name for t, name in now if t not in before_set] or ["nothing new"]
        dropped = [name for t, name in before if t not in now_set] or ["nothing less"]
        notes.append(f"{key} requires now {added}, before {dropped}")
    return notes


def file_name(key: str, taken: set[str]) -> str:
    """Return a file name for a unit key that no other unit uses."""
    name = UNSAFE_NAME.sub("_", key.strip("/"))[:MAX_FILE_NAME] or "unit"
    unique = name
    count = 1
    while unique in taken:
        count += 1
        unique = f"{name}-{count}"
    taken.add(unique)
    return unique + ".js"


def unit_files(
    old: Bundle, new: Bundle, pairs: dict[str, str], to_read: list[str]
) -> tuple[dict[str, str], dict[str, str]]:
    """Name the units to write: a changed unit has the same file name on both sides."""
    old_files: dict[str, str] = {}
    new_files: dict[str, str] = {}
    taken: set[str] = set()
    for key in sorted(to_read):
        name = file_name(key, taken)
        new_files[name] = new.printed[key]
        if key in pairs:
            old_files[name] = old.printed[pairs[key]]
    return old_files, new_files


def reduce_bundle(
    label: str, old_text: str, new_text: str, max_unit_bytes: int
) -> tuple[dict[str, str], dict[str, str], list[str]]:
    """Return the old units, the new units and the notes of the differences."""
    old = read_bundle(old_text, max_unit_bytes)
    new = read_bundle(new_text, max_unit_bytes)
    set_same_form(old, new)
    pairs, to_read, removed = pair_units(old, new)
    notes = [
        f"bundle: {label} has {len(new.raw)} units, {len(old.raw)} before; "
        f"{len(to_read)} to read, {len(removed)} removed"
    ]
    notes += [f"removed: {label} unit {key}" for key in sorted(removed)]
    unparsed = sorted(new.unparsed & set(to_read))
    notes += [f"unparsed: {label} unit {key} is kept as written" for key in unparsed]
    notes += [f"requires: {label} unit {note}" for note in require_notes(old, new, pairs)]
    return (*unit_files(old, new, pairs, to_read), notes)


def main(args: list[str]) -> int:
    """Write the units that differ into OLD_DIR and NEW_DIR and print the notes."""
    if len(args) != ARGUMENTS:
        print(USAGE, file=sys.stderr)
        return 2
    label, old_path, new_path, old_dir, new_dir, limit = args
    old_units, new_units, notes = reduce_bundle(
        label,
        Path(old_path).read_text(encoding="utf-8", errors="replace"),
        Path(new_path).read_text(encoding="utf-8", errors="replace"),
        int(limit),
    )
    for directory, units in ((old_dir, old_units), (new_dir, new_units)):
        for name, text in units.items():
            Path(directory, name).write_text(text, encoding="utf-8")
    print("\n".join(notes))
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
