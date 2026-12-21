"""Test set-up: make the modules in assets/scripts importable."""

import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent.parent / "assets" / "scripts"))
