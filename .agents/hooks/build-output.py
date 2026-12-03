#!/usr/bin/env python3
"""Trim build and test output for LLM agents, so raw logs don't waste tokens.

Self-contained and configured per project (no setup in the home folder): when `xcsift` is installed, Xcode and
SwiftPM output goes through it; otherwise, and for CMake and CTest, the built-in filter below keeps errors,
warnings, failing tests, and the final result, and drops everything else.

Usage:
  build-output.py --claude   Claude Code PreToolUse hook for Bash: rewrites a build command to filter its output
                             (registered in .claude/settings.json).
  build-output.py --filter   Filters build output read from stdin. Agents without hooks pipe builds through it:
                             set -o pipefail; <build command> 2>&1 | python3 .agents/hooks/build-output.py --filter

The hook fails open: a parse problem or an unsupported command leaves the command untouched. It only rewrites a
build command alone, optionally preceded by `cd`, `export`, a CMake configure, or another build command, joined
with `&&`, and never commands with pipes, redirections, `;`, or command substitutions, because Claude Code runs
rewritten commands without asking.
"""
import json
import os
import re
import shlex
import shutil
import sys

# Build and test commands whose output is trimmed. Informational xcodebuild calls stay untouched.
XCODE_OR_SWIFTPM = re.compile(
    r"(^|[\s&(])(xcodebuild\b(?!.*\s-(version|showsdks|list|showBuildSettings|showdestinations|help)\b)"
    r"|swift\s+(build|test)\b)"
)
CMAKE = re.compile(r"(^|[\s&(])(cmake\s+--build\b|ctest\b)")
ALREADY_FILTERED = re.compile(r"xcsift|xcbeautify|xcpretty|build-output\.py|\s-quiet\b")
UNSAFE = re.compile(r"[|<>`\n]|\$\(|(?<!&)&(?!&)|;|\|\|")
# Single quotes and double quotes without `$` or backticks can't expand, so their content is inert.
INERT_QUOTED = re.compile(r"'[^']*'|\"[^\"$`]*\"")
SAFE_PREFIX = re.compile(r"\s*(cd\s+\S.*?|export\s+[A-Za-z_][A-Za-z0-9_]*=\S*|cmake\s+(--preset|-S|-B)\s.*?)\s*")

# Lines the built-in filter keeps: diagnostics, failures, and results.
KEEP = re.compile(
    r"\b(error|fatal error|warning)\b\s*:|^\s*(ld|clang|swift-frontend|gmake|make|ninja): "
    r"|Undefined symbols?|CMake (Error|Warning)|FAILED|Failing tests:|\*\* \w[\w ]* \*\*"
    r"|Test (Case|Suite) .* (failed|passed)|Executed \d+ tests?|tests? passed|tests? failed"
    r"|Build complete|Compiling .* failed|error\b.*\bnot found|The following tests FAILED"
)
# Source-snippet frames of Swift diagnostics, which repeat the error already printed with its location.
SNIPPET_FRAME = re.compile(r"^\s*(\d+\s*)?\|")
MAX_LINES = 80


def command_of(tool_input):
    command = tool_input.get("command") if isinstance(tool_input, dict) else None
    if isinstance(command, list):
        command = command[-1] if command else None
    return command if isinstance(command, str) else None


def is_build(segment):
    return bool(XCODE_OR_SWIFTPM.search(segment) or CMAKE.search(segment))


def filter_command():
    """The command that trims output: xcsift for Xcode and SwiftPM when installed, else this script."""
    return f"python3 {shlex.quote(os.path.abspath(__file__))} --filter"


def rewritten(command):
    """Return the filtered command, or None when it should run unchanged."""
    command = re.sub(r"\s+2>&1\s*$", "", command.strip())
    masked = INERT_QUOTED.sub("''", command)
    if not is_build(masked) or ALREADY_FILTERED.search(command) or UNSAFE.search(masked):
        return None
    *prefix, last = masked.split("&&")
    if not is_build(last):
        return None
    if any(not (SAFE_PREFIX.fullmatch(part) or is_build(part)) for part in prefix):
        return None
    uses_cmake = any(CMAKE.search(part) for part in prefix + [last])
    trimmer = "xcsift -f toon -w" if shutil.which("xcsift") and not uses_cmake else filter_command()
    return f"set -o pipefail; {{ {command}; }} 2>&1 | {trimmer}"


def run_filter():
    """Print only the lines that matter, deduplicated and capped, then a one-line summary."""
    seen, kept, dropped, failed_tests = set(), [], 0, False
    errors = warnings = 0
    for raw in sys.stdin:
        line = raw.rstrip("\n")
        stripped = line.strip()
        if failed_tests and stripped:
            keep = True  # CTest lists the failed tests on the lines after its header.
        else:
            failed_tests = False
            keep = bool(KEEP.search(line)) and not SNIPPET_FRAME.match(line)
        if "The following tests FAILED" in line:
            failed_tests = True
        if not keep or stripped in seen:
            dropped += 1
            continue
        seen.add(stripped)
        if re.search(r"\b(fatal error|error)\b\s*:", line):
            errors += 1
        elif re.search(r"\bwarning\b\s*:", line):
            warnings += 1
        kept.append(line)
    for line in kept[:MAX_LINES]:
        print(line)
    if len(kept) > MAX_LINES:
        print(f"… {len(kept) - MAX_LINES} more relevant lines omitted")
    print(f"[build-output] {errors} errors, {warnings} warnings, {dropped} lines trimmed")


def run_claude_hook():
    try:
        payload = json.load(sys.stdin)
        tool_input = payload.get("tool_input") or {}
        command = command_of(tool_input)
        new_command = rewritten(command) if command else None
    except Exception:
        new_command = None

    if new_command is None:
        print("{}")
        return

    print(json.dumps({"hookSpecificOutput": {
        "hookEventName": "PreToolUse",
        "permissionDecision": "allow",
        "updatedInput": {**tool_input, "command": new_command},
    }}))


if __name__ == "__main__":
    mode = sys.argv[1] if len(sys.argv) > 1 else "--claude"
    if mode == "--filter":
        run_filter()
    else:
        run_claude_hook()
