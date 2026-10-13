"""Import 회의록 .json files written by the original recorder into the sessions store.

Usage:  python tools/import_legacy.py <file-or-folder> [...]
Both the early list format (start/end/text/en/ko/t/speaker) and the later
{summary_md, segments} format are accepted. Each file becomes sessions/<stem>/.
"""
from __future__ import annotations

import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent.parent))

from lecture.config import Settings  # noqa: E402
from lecture.store import SessionStore  # noqa: E402


def main(argv: list[str]) -> int:
    if not argv:
        print(__doc__)
        return 2
    store = SessionStore(Settings().sessions_dir)
    files: list[Path] = []
    for a in argv:
        p = Path(a)
        files += sorted(p.glob("*.json")) if p.is_dir() else [p]
    for f in files:
        try:
            s = store.import_legacy(f)
            store.export(s)
            print(f"{f.name}: {len(s.segments)} segments{' + summary' if s.summary_md else ''} -> {store.dir(s.id)}")
        except Exception as e:  # keep going on bad files
            print(f"{f.name}: skipped ({e})")
    return 0


if __name__ == "__main__":
    raise SystemExit(main(sys.argv[1:]))
