#!/usr/bin/env python3
"""Discover a Godot test's completion marker, clock and rendering requirements."""

import argparse
from pathlib import Path
import re


PATTERN = re.compile(r'^\s*print\(\s*"([A-Z][A-Z0-9_]*(?:_TEST|_QA|_BENCHMARK|_HARNESS) PASS)(?:[" ])', re.MULTILINE)
FIXED_FPS_DECLARATION = re.compile(r'^\s*const FIXED_FPS\b[^\n]*', re.MULTILINE)
FIXED_FPS_VALUE = re.compile(r'\s*const FIXED_FPS\s*:=\s*([0-9]+)\s*(?:#.*)?')
RENDERING_DECLARATION = re.compile(r'^\s*const REQUIRES_RENDERING\b[^\n]*', re.MULTILINE)
RENDERING_VALUE = re.compile(r'\s*const REQUIRES_RENDERING\s*(?::\s*bool\s*)?(?::=|=)\s*(true|false)\s*(?:#.*)?')


def marker_for(path: Path) -> str:
    markers = set(PATTERN.findall(path.read_text(encoding="utf-8")))
    if len(markers) != 1:
        raise ValueError(f"{path.name} must declare one literal <NAME>_TEST/QA/BENCHMARK/HARNESS PASS completion marker")
    return markers.pop()


def fixed_fps_for(path: Path) -> int | None:
    declarations = FIXED_FPS_DECLARATION.findall(path.read_text(encoding="utf-8"))
    if not declarations:
        return None
    if len(declarations) == 1:
        match = FIXED_FPS_VALUE.fullmatch(declarations[0])
        if match and int(match[1]) > 0:
            return int(match[1])
    raise ValueError(f"{path.name} FIXED_FPS must be one positive integer literal")


def requires_rendering_for(path: Path) -> bool:
    declarations = RENDERING_DECLARATION.findall(path.read_text(encoding="utf-8"))
    if not declarations:
        return False
    if len(declarations) == 1:
        match = RENDERING_VALUE.fullmatch(declarations[0])
        if match:
            return match[1] == "true"
    raise ValueError(f"{path.name} REQUIRES_RENDERING must be one boolean literal")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("test", type=Path)
    parser.add_argument("--fixed-fps", action="store_true")
    parser.add_argument("--requires-rendering", action="store_true")
    args = parser.parse_args()
    try:
        if args.fixed_fps:
            fps = fixed_fps_for(args.test)
            if fps is not None:
                print(fps)
        elif args.requires_rendering:
            print("true" if requires_rendering_for(args.test) else "false")
        else:
            print(marker_for(args.test))
    except ValueError as error:
        raise SystemExit(str(error)) from error
