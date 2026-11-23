# Copyright (c) 2026 brunosrz
"""Generate the Freedesktop icon-theme index and MIME icon links."""

from __future__ import annotations

import json
import os
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent
THEME = ROOT / "linux"
SOURCE = ROOT / "source"
ICON_MAP = json.loads((SOURCE / "symbol-icon-theme.json").read_text())
DEFINITIONS = ICON_MAP["iconDefinitions"]
MIME_ROOT = Path("/usr/share/mime")
GLOBS = MIME_ROOT / "globs2"
ALIASES = MIME_ROOT / "aliases"


def abort(message: str) -> None:
  print(message, file=sys.stderr)
  sys.exit(1)


def icon_source(name: str) -> Path | None:
  definition = DEFINITIONS.get(name)
  if not definition:
    return None
  relative = Path(definition["iconPath"].removeprefix("./"))
  source = SOURCE / relative
  return source if source.is_file() else None


def ensure_link(target: Path, source: Path) -> None:
  target.parent.mkdir(parents=True, exist_ok=True)
  link = Path(os.path.relpath(source, target.parent))
  if target.is_symlink():
    if target.readlink() == link:
      return
    abort(f"Refusing to replace existing link: {target}")
  if target.exists():
    abort(f"Refusing to replace existing file: {target}")
  target.symlink_to(link)


def mime_icon_name(mime_type: str) -> str:
  return mime_type.replace("/", "-") + ".svg"


def extension_for_glob(glob: str) -> str | None:
  if not glob.startswith("*.") or any(char in glob[2:] for char in "*?[]/"):
    return None
  suffix = glob[2:].lower()
  return suffix or None


def collect_mime_icons() -> dict[str, tuple[int, str]]:
  if not GLOBS.is_file():
    abort(f"MIME database not found: {GLOBS}")
  icon_by_mime: dict[str, tuple[int, str]] = {}
  for line in GLOBS.read_text().splitlines():
    try:
      weight_text, mime_type, pattern = line.split(":", 2)
    except ValueError:
      continue
    extension = extension_for_glob(pattern)
    if extension is None:
      continue
    icon_name = ICON_MAP["fileExtensions"].get(extension)
    if not icon_name or not icon_source(icon_name):
      continue
    try:
      weight = int(weight_text)
    except ValueError:
      continue
    current = icon_by_mime.get(mime_type)
    if current is None or weight > current[0]:
      icon_by_mime[mime_type] = (weight, icon_name)
  return icon_by_mime


def install_mime_icons(icon_by_mime: dict[str, tuple[int, str]]) -> None:
  for mime_type, (_, icon_name) in icon_by_mime.items():
    source = icon_source(icon_name)
    if source:
      target = THEME / "scalable" / "mimetypes" / mime_icon_name(mime_type)
      ensure_link(target, source)


def install_alias_icons(icon_by_mime: dict[str, tuple[int, str]]) -> None:
  if not ALIASES.is_file():
    return
  for line in ALIASES.read_text().splitlines():
    try:
      alias, canonical = line.split()
    except ValueError:
      continue
    if canonical not in icon_by_mime:
      continue
    icon_name = icon_by_mime[canonical][1]
    source = icon_source(icon_name)
    if source:
      target = THEME / "scalable" / "mimetypes" / mime_icon_name(alias)
      ensure_link(target, source)


def install_folder_icons() -> None:
  folder_icon = icon_source(ICON_MAP["folder"])
  if not folder_icon:
    abort("Symbols folder icon is missing")
  for name in ("folder.svg", "inode-directory.svg"):
    ensure_link(THEME / "scalable" / "places" / name, folder_icon)


def write_index() -> None:
  index = """[Icon Theme]
Name=Symbols
Comment=Symbols file icons adapted for Freedesktop desktops
Inherits=breeze-dark,breeze,hicolor
Directories=scalable/apps,scalable/places,scalable/mimetypes

[scalable/apps]
Size=16
Type=Scalable
MinSize=16
MaxSize=256
Context=Applications

[scalable/places]
Size=16
Type=Scalable
MinSize=16
MaxSize=256
Context=Places

[scalable/mimetypes]
Size=16
Type=Scalable
MinSize=16
MaxSize=256
Context=MimeTypes
"""
  index_path = THEME / "index.theme"
  if index_path.exists() and index_path.read_text() != index:
    abort(f"Refusing to replace changed index: {index_path}")
  index_path.parent.mkdir(parents=True, exist_ok=True)
  index_path.write_text(index)


def main() -> None:
  icon_by_mime = collect_mime_icons()
  install_mime_icons(icon_by_mime)
  install_alias_icons(icon_by_mime)
  install_folder_icons()
  write_index()
  print(f"Generated {len(icon_by_mime)} MIME icons in {THEME}")


if __name__ == "__main__":
  main()
