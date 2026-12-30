"""Bridge older debug apps' fixed /tmp path to the private upgrade-test directory."""

import os
from pathlib import Path
import re
import stat
import subprocess
import sys


def main(action, bid):
    if not re.fullmatch(r"com\.continoid\.app\.test\.[A-Za-z0-9.-]+", bid):
        sys.exit("Invalid test bundle ID")
    root = Path(subprocess.check_output(["getconf", "DARWIN_USER_TEMP_DIR"], text=True).strip())
    private = root / (bid + "-control")
    alias = Path("/tmp") / private.name
    if action == "link":
        # A different account must not be able to replace the alias during the run.
        shared = alias.parent.stat()
        if shared.st_uid != 0 or not shared.st_mode & stat.S_ISVTX or not root.is_absolute():
            sys.exit("Unsafe temporary directory")
        for directory in (root, private):
            info = directory.lstat()
            if info.st_uid != os.geteuid() or not stat.S_ISDIR(info.st_mode) or stat.S_IMODE(info.st_mode) != 0o700:
                sys.exit("Expected a private control directory")
        # Exclusive creation. Never use, follow, or remove a pre-existing entry.
        alias.symlink_to(private)
    elif action == "unlink":
        if alias.is_symlink() and alias.lstat().st_uid == os.geteuid() and os.readlink(alias) == str(private):
            alias.unlink()
    else:
        sys.exit("Expected link or unlink")


if __name__ == "__main__":
    main(*sys.argv[1:])
