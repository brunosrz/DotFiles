#!/usr/bin/env python3
# Copyright (c) 2026 Bruno Soares
"""Cycle Niri between balanced, focused 3/5, and focused full-width layouts."""

from __future__ import annotations

import json
import os
import selectors
import shutil
import socket
import subprocess
import sys
import time
from collections import deque
from pathlib import Path
from typing import Any, cast

ColumnKey = tuple[int, int]
MODE_DEFAULT = 0
MODE_FOCUS = 1
MODE_FULLSCREEN = 2
MODE_COUNT = 3
PRESET_COLUMN_WIDTHS = (0.4, 0.5, 0.6)
PRESET_WIDTH_TOLERANCE = 0.015
FOCUS_EVENT_TIMEOUT_SECONDS = 5.0
NIRI_EXECUTABLE = shutil.which("niri")
NOCTALIA_EXECUTABLE = shutil.which("noctalia")
NIRI_NOT_FOUND = "executável niri não encontrado no PATH"


def runtime_socket_path() -> Path:
  runtime_dir = Path(os.environ.get("XDG_RUNTIME_DIR", f"/run/user/{os.getuid()}"))
  return runtime_dir / "niri-focus-columns.sock"


def log(message: str) -> None:
  print(f"niri-focus-columns: {message}", file=sys.stderr, flush=True)


class FocusColumns:
  def __init__(self) -> None:
    # Super+Space cycles from balanced to focus to full-width, then back.
    self.mode = MODE_DEFAULT
    self.windows: dict[int, dict[str, Any]] = {}
    self.focused_id: int | None = None
    self.suppressed_focus_ids: deque[tuple[int, float]] = deque()
    self.managed_columns: dict[ColumnKey, int] = {}
    self.initialized = False

  @staticmethod
  def column_key(window: dict[str, Any]) -> ColumnKey | None:
    workspace_id = window.get("workspace_id")
    position = window.get("layout", {}).get("pos_in_scrolling_layout")
    if (
      window.get("is_floating")
      or not isinstance(workspace_id, int)
      or not isinstance(position, list)
      or not position
      or not isinstance(position[0], int)
    ):
      return None
    return workspace_id, position[0]

  @staticmethod
  def focus_timestamp(window: dict[str, Any]) -> tuple[int, int]:
    timestamp = window.get("focus_timestamp")
    if not isinstance(timestamp, dict):
      return 0, 0
    timestamp = cast("dict[str, Any]", timestamp)
    seconds = timestamp.get("secs", 0)
    nanoseconds = timestamp.get("nanos", 0)
    return (
      seconds if isinstance(seconds, int) else 0,
      nanoseconds if isinstance(nanoseconds, int) else 0,
    )

  def focused_from_state(self) -> int | None:
    for window_id, window in self.windows.items():
      if window.get("is_focused"):
        return window_id
    return None

  def on_event(self, event: dict[str, Any]) -> None:
    if "WindowsChanged" in event:
      self.on_windows_changed(event["WindowsChanged"])
      return
    if "WindowOpenedOrChanged" in event:
      self.on_window_changed(event["WindowOpenedOrChanged"].get("window", {}))
      return
    if "WindowClosed" in event:
      self.on_window_closed(event["WindowClosed"].get("id"))
      return
    if "WindowFocusChanged" in event:
      self.on_window_focus_changed(event["WindowFocusChanged"].get("id"))

  def on_windows_changed(self, state: dict[str, Any]) -> None:
    self.windows = {
      window["id"]: window
      for window in state.get("windows", [])
      if isinstance(window.get("id"), int)
    }
    self.sync_managed_columns()
    if not self.initialized:
      self.initialized = True
      initial_focus = self.focused_from_state()
      self.focused_id = None
      self.handle_focus(initial_focus)
    else:
      state_focus = self.focused_from_state()
      if self.is_suppressed_focus(state_focus, allow_queued=True):
        return
      self.suppressed_focus_ids.clear()
      if state_focus != self.focused_id:
        self.handle_focus(state_focus)

  def on_window_changed(self, window: dict[str, Any]) -> None:
    window_id = window.get("id")
    if not isinstance(window_id, int):
      return
    self.windows[window_id] = window
    self.sync_managed_columns()
    if (
      window.get("is_focused")
      and window_id != self.focused_id
      and not self.is_suppressed_focus(window_id, allow_queued=True)
    ):
      self.suppressed_focus_ids.clear()
      self.handle_focus(window_id)

  def on_window_closed(self, window_id: object) -> None:
    if not isinstance(window_id, int):
      return
    self.windows.pop(window_id, None)
    self.managed_columns = {
      key: anchor for key, anchor in self.managed_columns.items() if anchor != window_id
    }

  def on_window_focus_changed(self, window_id: object) -> None:
    if self.is_suppressed_focus(window_id, consume=True):
      return
    if window_id != self.focused_id and (
      window_id is None or isinstance(window_id, int)
    ):
      self.handle_focus(window_id)

  @staticmethod
  def query_niri_json(*arguments: str) -> object | None:
    if NIRI_EXECUTABLE is None:
      return None
    try:
      result = subprocess.run(  # noqa: S603
        [NIRI_EXECUTABLE, "msg", "--json", *arguments],
        check=True,
        capture_output=True,
        text=True,
        timeout=3,
      )
      return json.loads(result.stdout)
    except (OSError, subprocess.SubprocessError, json.JSONDecodeError):
      return None

  def query_focused_window_id(self) -> int | None:
    window = self.query_niri_json("focused-window")
    if not isinstance(window, dict):
      return None
    window = cast("dict[str, Any]", window)
    window_id = window.get("id")
    return window_id if isinstance(window_id, int) else None

  def refresh_windows(self) -> bool:
    windows = self.query_niri_json("windows")
    if not isinstance(windows, list):
      return False
    updated: dict[int, dict[str, Any]] = {}
    for item in cast("list[object]", windows):
      if not isinstance(item, dict):
        continue
      window = cast("dict[str, Any]", item)
      window_id = window.get("id")
      if isinstance(window_id, int):
        updated[window_id] = window
    self.windows = updated
    self.sync_managed_columns()
    return True

  def reconcile_focus(self) -> None:
    actual_focus = self.query_focused_window_id()
    if actual_focus is None:
      return
    if self.is_suppressed_focus(actual_focus, allow_queued=True):
      return
    self.suppressed_focus_ids.clear()
    if actual_focus != self.focused_id:
      self.refresh_windows()
      self.handle_focus(actual_focus)

  def is_suppressed_focus(
    self,
    window_id: object,
    *,
    consume: bool = False,
    allow_queued: bool = False,
  ) -> bool:
    now = time.monotonic()
    while self.suppressed_focus_ids and self.suppressed_focus_ids[0][1] < now:
      self.suppressed_focus_ids.popleft()
    if not self.suppressed_focus_ids:
      return False
    expected_ids = (
      [expected_id for expected_id, _ in self.suppressed_focus_ids]
      if allow_queued
      else [self.suppressed_focus_ids[0][0]]
    )
    if window_id not in expected_ids:
      return False
    if consume:
      self.suppressed_focus_ids.popleft()
    return True

  def handle_focus(self, window_id: int | None) -> None:
    previous_id = self.focused_id
    self.focused_id = window_id
    if window_id is None:
      return
    self.refresh_windows()
    window = self.windows.get(window_id)
    key = self.column_key(window) if window is not None else None
    if key is None:
      return
    if self.mode == MODE_FOCUS:
      self.apply_focus_layout(window_id, previous_id)
    elif self.mode == MODE_FULLSCREEN:
      self.apply_fullscreen_layout(window_id, previous_id)
    else:
      self.restore_focused_column(key, window_id)

  def sync_managed_columns(self) -> None:
    updated: dict[ColumnKey, int] = {}
    for anchor in self.managed_columns.values():
      window = self.windows.get(anchor)
      new_key = self.column_key(window) if window is not None else None
      if new_key is not None:
        updated[new_key] = anchor
    self.managed_columns = updated

  def apply_focus_layout(
    self,
    window_id: int,
    previous_id: int | None,
  ) -> None:
    active = self.windows.get(window_id)
    active_key = self.column_key(active) if active is not None else None
    if active_key is None:
      return

    previous = self.windows.get(previous_id) if previous_id is not None else None
    previous_key = self.column_key(previous) if previous is not None else None
    if previous_id is None:
      self.normalize_inactive_columns(active_key, window_id)
    if (
      previous_id is not None
      and previous_id != window_id
      and previous_key is not None
      and previous_key != active_key
      and self.query_focused_window_id() == window_id
      and not self.column_matches_width(previous_id, "40%")
    ):
      self.set_column_width(previous_id, "40%", window_id)
      self.managed_columns[previous_key] = previous_id

    if self.query_focused_window_id() != window_id:
      return
    self.set_column_width(window_id, "60%", window_id)
    if self.query_focused_window_id() != window_id:
      return
    self.managed_columns[active_key] = window_id

  def apply_fullscreen_layout(
    self,
    window_id: int,
    previous_id: int | None,
  ) -> None:
    active = self.windows.get(window_id)
    active_key = self.column_key(active) if active is not None else None
    if active_key is None:
      return

    previous = self.windows.get(previous_id) if previous_id is not None else None
    previous_key = self.column_key(previous) if previous is not None else None
    if previous_id is None:
      self.normalize_inactive_columns(active_key, window_id, "50%")
    if (
      previous_id is not None
      and previous_id != window_id
      and previous_key is not None
      and previous_key != active_key
      and self.query_focused_window_id() == window_id
      and not self.column_matches_width(previous_id, "50%")
    ):
      self.set_column_width(previous_id, "50%", window_id)
      self.managed_columns.pop(previous_key, None)

    if self.query_focused_window_id() != window_id:
      return
    self.set_column_width(window_id, "100%", window_id)
    if self.query_focused_window_id() != window_id:
      return
    self.managed_columns[active_key] = window_id

  def normalize_inactive_columns(
    self,
    active_key: ColumnKey,
    focused_id: int,
    width: str = "40%",
  ) -> None:
    columns: dict[ColumnKey, int] = {}
    for window_id, window in self.windows.items():
      key = self.column_key(window)
      if key is None or key[0] != active_key[0] or key == active_key:
        continue
      current = columns.get(key)
      if current is None or self.focus_timestamp(window) > self.focus_timestamp(
        self.windows[current]
      ):
        columns[key] = window_id

    for key, window_id in columns.items():
      if self.query_focused_window_id() != focused_id:
        return
      if not self.column_matches_width(window_id, width):
        self.set_column_width(window_id, width, focused_id)
      if self.query_focused_window_id() != focused_id:
        return
      self.managed_columns[key] = window_id

  def restore_workspace(self, workspace_id: int, restore_focus_id: int) -> None:
    self.refresh_windows()
    for key, anchor in list(self.managed_columns.items()):
      if key[0] != workspace_id:
        continue
      if anchor not in self.windows:
        self.managed_columns.pop(key, None)
        continue
      if not self.column_matches_width(anchor, "50%"):
        self.set_column_width(anchor, "50%", restore_focus_id)
      if self.query_focused_window_id() != restore_focus_id:
        return
      self.managed_columns.pop(key, None)

  def restore_focused_column(self, key: ColumnKey, window_id: int) -> None:
    if key not in self.managed_columns:
      return
    if not self.column_matches_width(window_id, "50%"):
      self.set_column_width(window_id, "50%", window_id)
      if self.query_focused_window_id() != window_id:
        return
    self.managed_columns.pop(key, None)

  def set_column_width(self, window_id: int, width: str, restore_id: int) -> None:
    if self.column_matches_width(window_id, width):
      return
    try:
      actual_focus = self.query_focused_window_id()
      if actual_focus not in (window_id, restore_id):
        return
      if actual_focus != window_id:
        self.focus_window(window_id)
      self.refresh_windows()
      if not self.switch_to_preset_width(window_id, width):
        self.run_niri_action("set-column-width", width)
    except (OSError, subprocess.SubprocessError, RuntimeError) as error:
      log(f"não consegui ajustar a coluna da janela {window_id}: {error}")
    finally:
      actual_focus = self.query_focused_window_id()
      if actual_focus == window_id and actual_focus != restore_id:
        try:
          self.focus_window(restore_id)
        except (OSError, subprocess.SubprocessError, RuntimeError) as error:
          log(f"não consegui devolver o foco à janela {restore_id}: {error}")
      elif actual_focus not in (None, window_id, restore_id):
        self.handle_focus(actual_focus)

  def column_matches_width(self, window_id: int, width: str) -> bool:
    try:
      target = float(width.rstrip("%")) / 100
    except ValueError:
      return False
    window = self.windows.get(window_id)
    layout: dict[str, Any] = window.get("layout", {}) if window is not None else {}
    tile_size: object = layout.get("tile_size", [])
    if not isinstance(tile_size, list) or not tile_size:
      return False
    current_width = cast("list[Any]", tile_size)[0]
    if not isinstance(current_width, int | float):
      return False
    output_width = self.focused_output_width()
    return (
      output_width is not None
      and output_width > 0
      and abs(current_width / output_width - target) <= PRESET_WIDTH_TOLERANCE
    )

  def switch_to_preset_width(self, window_id: int, width: str) -> bool:
    try:
      target = float(width.rstrip("%")) / 100
    except ValueError:
      target = -1
    if target not in PRESET_COLUMN_WIDTHS:
      return False

    window: dict[str, Any] | None = self.windows.get(window_id)
    layout: dict[str, Any] = window.get("layout", {}) if window is not None else {}
    tile_size: object = layout.get("tile_size", [])
    if not isinstance(tile_size, list) or not tile_size:
      return False
    current_width: object = cast("list[Any]", tile_size)[0]
    if not isinstance(current_width, int | float):
      return False

    output_width = self.focused_output_width()
    if output_width is None or output_width <= 0:
      return False
    current = current_width / output_width
    current_index = min(
      range(len(PRESET_COLUMN_WIDTHS)),
      key=lambda index: abs(PRESET_COLUMN_WIDTHS[index] - current),
    )
    if abs(PRESET_COLUMN_WIDTHS[current_index] - current) > PRESET_WIDTH_TOLERANCE:
      return False

    target_index = PRESET_COLUMN_WIDTHS.index(target)
    forward_steps = (target_index - current_index) % len(PRESET_COLUMN_WIDTHS)
    backward_steps = (current_index - target_index) % len(PRESET_COLUMN_WIDTHS)
    if forward_steps <= backward_steps:
      action = "switch-preset-column-width"
      steps = forward_steps
    else:
      action = "switch-preset-column-width-back"
      steps = backward_steps
    for _ in range(steps):
      self.run_niri_action(action)
    return True

  @staticmethod
  def focused_output_width() -> float | None:
    if NIRI_EXECUTABLE is None:
      return None
    try:
      result = subprocess.run(  # noqa: S603
        [NIRI_EXECUTABLE, "msg", "--json", "focused-output"],
        check=True,
        capture_output=True,
        text=True,
        timeout=3,
      )
      output = json.loads(result.stdout)
    except (OSError, subprocess.SubprocessError, json.JSONDecodeError):
      return None
    logical = output.get("logical", {})
    width = logical.get("width")
    return float(width) if isinstance(width, int | float) else None

  def focus_window(self, window_id: int) -> None:
    if self.query_focused_window_id() == window_id:
      return
    self.suppressed_focus_ids.append(
      (window_id, time.monotonic() + FOCUS_EVENT_TIMEOUT_SECONDS)
    )
    try:
      self.run_niri_action("focus-window", "--id", str(window_id))
    except (OSError, subprocess.SubprocessError, RuntimeError):
      if self.suppressed_focus_ids and self.suppressed_focus_ids[-1][0] == window_id:
        self.suppressed_focus_ids.pop()
      raise

  @staticmethod
  def run_niri_action(*arguments: str) -> None:
    if NIRI_EXECUTABLE is None:
      raise RuntimeError(NIRI_NOT_FOUND)
    result = subprocess.run(  # noqa: S603
      [NIRI_EXECUTABLE, "msg", "action", *arguments],
      check=False,
      capture_output=True,
      text=True,
      timeout=3,
    )
    if result.returncode != 0:
      detail = result.stderr.strip() or result.stdout.strip()
      raise RuntimeError(detail or f"niri msg terminou com {result.returncode}")

  def toggle(self) -> None:
    actual_focus = self.query_focused_window_id()
    if actual_focus is not None:
      self.focused_id = actual_focus
      self.refresh_windows()
    next_mode = (self.mode + 1) % MODE_COUNT
    if self.focused_id is None:
      self.mode = next_mode
      log(self.mode_description())
      self.show_mode_osd()
      return
    window = self.windows.get(self.focused_id)
    key = self.column_key(window) if window is not None else None
    if key is None:
      self.mode = next_mode
      log(self.mode_description())
      self.show_mode_osd()
      return
    if next_mode == MODE_FOCUS:
      self.mode = MODE_FOCUS
      self.apply_focus_layout(self.focused_id, None)
      log("modo 3/5-2/5 ativado")
    elif next_mode == MODE_FULLSCREEN:
      # Suspend focus handling while restoring columns from the 3/5 mode.
      self.mode = MODE_DEFAULT
      self.restore_workspace(key[0], self.focused_id)
      self.mode = MODE_FULLSCREEN
      self.apply_fullscreen_layout(self.focused_id, None)
      log("modo 1/1 ativado")
    else:
      self.mode = MODE_DEFAULT
      self.restore_workspace(key[0], self.focused_id)
      log("modo desativado; colunas restauradas para metade")
    self.show_mode_osd()

  def mode_description(self) -> str:
    return {
      MODE_DEFAULT: "layout padrão",
      MODE_FOCUS: "layout 3/5 + 2/5",
      MODE_FULLSCREEN: "layout 1/1",
    }[self.mode]

  def show_mode_osd(self) -> None:
    if NOCTALIA_EXECUTABLE is None:
      return
    message = {
      MODE_DEFAULT: "Layout padrão",
      MODE_FOCUS: "Layout 3/5 + 2/5",
      MODE_FULLSCREEN: "Layout 1/1",
    }[self.mode]
    payload = json.dumps(
      {
        "icon": "layout-columns",
        "value": message,
        "inactive": self.mode == MODE_DEFAULT,
      }
    )
    try:
      result = subprocess.run(  # noqa: S603
        [NOCTALIA_EXECUTABLE, "msg", "osd-show", payload],
        check=False,
        capture_output=True,
        text=True,
        timeout=3,
      )
    except (OSError, subprocess.SubprocessError) as error:
      log(f"não consegui exibir o OSD do Noctalia: {error}")
      return
    if result.returncode != 0:
      detail = result.stderr.strip() or result.stdout.strip()
      log(f"Noctalia não exibiu o OSD: {detail or result.returncode}")


def process_control_message(
  control_socket: socket.socket,
  controller: FocusColumns,
) -> None:
  try:
    command = control_socket.recv(32)
  except OSError as error:
    log(f"erro no comando de controle: {error}")
    return
  if command == b"toggle":
    controller.toggle()


def process_event_lines(buffer: bytearray, controller: FocusColumns) -> bytearray:
  while b"\n" in buffer:
    line, _, remainder = buffer.partition(b"\n")
    buffer = bytearray(remainder)
    if not line:
      continue
    try:
      parsed_event = json.loads(line)
      if isinstance(parsed_event, dict):
        controller.on_event(cast("dict[str, Any]", parsed_event))
    except (json.JSONDecodeError, KeyError, TypeError) as error:
      log(f"evento IPC inválido: {error}")
  return buffer


def run_event_stream(
  controller: FocusColumns,
  selector: selectors.BaseSelector,
  control_socket: socket.socket,
) -> None:
  if NIRI_EXECUTABLE is None:
    raise RuntimeError(NIRI_NOT_FOUND)
  process = subprocess.Popen(  # noqa: S603
    [NIRI_EXECUTABLE, "msg", "--json", "event-stream"],
    stdout=subprocess.PIPE,
    stderr=subprocess.DEVNULL,
    bufsize=0,
  )
  if process.stdout is None:
    process.wait()
    return

  selector.register(process.stdout, selectors.EVENT_READ, "events")
  buffer = bytearray()
  next_focus_reconcile = time.monotonic() + 0.5
  try:
    while process.poll() is None:
      timeout = 0.5
      for key, _ in selector.select(timeout=timeout):
        if key.data == "control":
          process_control_message(control_socket, controller)
          continue
        chunk = os.read(process.stdout.fileno(), 65536)
        if chunk:
          buffer.extend(chunk)
          buffer = process_event_lines(buffer, controller)
        else:
          break
      if time.monotonic() >= next_focus_reconcile:
        controller.reconcile_focus()
        next_focus_reconcile = time.monotonic() + 0.5
    process.wait()
  finally:
    selector.unregister(process.stdout)
    process.stdout.close()


def run_daemon() -> int:
  socket_path = runtime_socket_path()
  control_socket = socket.socket(socket.AF_UNIX, socket.SOCK_DGRAM)
  try:
    socket_path.unlink(missing_ok=True)
    control_socket.bind(str(socket_path))
    socket_path.chmod(0o600)
  except OSError as error:
    log(f"não consegui abrir o socket de controle: {error}")
    control_socket.close()
    return 1

  selector = selectors.DefaultSelector()
  selector.register(control_socket, selectors.EVENT_READ, "control")
  controller = FocusColumns()
  try:
    while True:
      try:
        run_event_stream(controller, selector, control_socket)
      except (OSError, subprocess.SubprocessError, RuntimeError) as error:
        log(f"fluxo IPC indisponível: {error}")
      time.sleep(2)
  except KeyboardInterrupt:
    return 0
  finally:
    selector.close()
    control_socket.close()
    socket_path.unlink(missing_ok=True)


def toggle_mode() -> int:
  socket_path = runtime_socket_path()
  control_socket = socket.socket(socket.AF_UNIX, socket.SOCK_DGRAM)
  try:
    control_socket.sendto(b"toggle", str(socket_path))
  except OSError as error:
    print(
      f"Niri focus layout não está ativo ({error}). Entre novamente na sessão Niri.",
      file=sys.stderr,
    )
    return 1
  finally:
    control_socket.close()
  return 0


def main() -> int:
  if sys.argv[1:] == ["--toggle"]:
    return toggle_mode()
  if sys.argv[1:]:
    print(f"Uso: {Path(sys.argv[0]).name} [--toggle]", file=sys.stderr)
    return 2
  return run_daemon()


if __name__ == "__main__":
  raise SystemExit(main())
