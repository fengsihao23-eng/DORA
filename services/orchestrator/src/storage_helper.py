import os
import sys
from pathlib import Path


def get_storage_dir() -> Path:
    """Returns the base storage directory for DORA, isolating DEV vs PROD.

    - DEV/TEST (uvicorn / ``pnpm tauri dev``): ``dora_dev``
    - PROD (PyInstaller sidecar in DMG): ``dora``
    - Override: ``DORA_STORAGE_DIR`` (absolute path), then legacy ``CLUTCH_STORAGE_DIR``
    """
    override = os.environ.get("DORA_STORAGE_DIR") or os.environ.get("CLUTCH_STORAGE_DIR")
    if override:
        return Path(override).expanduser().resolve()

    sub_dir = "dora" if getattr(sys, "frozen", False) else "dora_dev"

    if sys.platform == "darwin":
        return Path.home() / "Library" / "Application Support" / sub_dir
    if sys.platform == "win32":
        return Path(os.environ.get("APPDATA", Path.home())) / sub_dir
    return Path.home() / ".local" / "share" / sub_dir
