import json
from pathlib import Path
import shutil
import subprocess
import tempfile


ROOT = Path(__file__).resolve().parents[1]
BINARY = ROOT / "zig-out/bin/omarchy-sysmon"
EXAMPLES = ROOT / "examples"


def run(*args, exit_code=0):
    result = subprocess.run([BINARY, *args], capture_output=True, text=True, timeout=5)
    assert result.returncode == exit_code, result
    if exit_code == 0:
        assert not result.stderr, result
        return result.stdout
    assert not result.stdout, result
    return result.stderr


def reject_nonfinite(value):
    raise ValueError(f"Invalid JSON number: {value}")


def decode(output):
    return json.loads(output, parse_constant=reject_nonfinite)


def main():
    fixture = ("--proc-root", EXAMPLES / "proc", "--sys-root", EXAMPLES / "sys")
    human = run(*fixture, "--sample-ms", "0")
    assert "CPU    16.5%" in human and "Battery 87% (charging)" in human, human
    snapshot = decode(run(*fixture, "--sample-ms", "0", "--json"))
    assert snapshot["cpu_percent"] == 16.5 and snapshot["battery_percent"] == 87, snapshot
    waybar = run(*fixture, "--sample-ms", "0", "--waybar")
    assert len(waybar.splitlines()) == 1, waybar
    payload = decode(waybar)
    assert payload["class"] == "normal" and payload["percentage"] == 16, payload
    print("PASS: human, JSON and Waybar fixture output")

    assert "Usage:" in run("--help")
    for args, diagnostic in [
        (("--bogus",), "unknown argument"),
        (("--proc-root", "--json"), "expected a value"),
        (("--state-file",), "expected a value"),
        (("--sample-ms", "18446744073710"), "--sample-ms requires"),
    ]:
        assert diagnostic in run(*args, exit_code=2), args
    print("PASS: help and invalid argument exit codes and diagnostics")

    with tempfile.TemporaryDirectory() as directory:
        temp = Path(directory)
        proc = temp / "proc"
        shutil.copytree(EXAMPLES / "proc", proc)
        state = temp / "cpu.state"
        args = ("--proc-root", proc, "--sys-root", EXAMPLES / "sys", "--json")
        args_with_state = (*args, "--state-file", state)
        assert decode(run(*args_with_state))["cpu_percent"] == 16.5
        assert state.read_text() == "1620 9820\n"
        assert decode(run(*args_with_state))["cpu_percent"] == 0

        (proc / "stat").write_text("cpu 1250 20 500 8750 200 0 100 0 0 0\n")
        (proc / "uptime").write_text("inf 0\n")
        assert "InvalidFormat" in run(*args_with_state, exit_code=1)
        assert state.read_text() == "1620 9820\n"
        shutil.copyfile(EXAMPLES / "proc/uptime", proc / "uptime")
        assert decode(run(*args_with_state))["cpu_percent"] == 25
        assert state.read_text() == "1870 10820\n"

        (proc / "stat").write_text("cpu 10 0 0 90 0\n")
        assert decode(run(*args_with_state))["cpu_percent"] == 10
        assert state.read_text() == "10 100\n"
        assert "FileNotFound" in run(*args, "--state-file", temp / "missing/state", exit_code=1)
        invalid_state = temp / "invalid.state"
        assert "--state-file requires a file path without a trailing slash" in run(
            *args, "--state-file", f"{invalid_state}/", exit_code=2
        )
        assert not invalid_state.exists()
    print("PASS: sequential state, parser failure preserves baseline, and write error exits nonzero")


if __name__ == "__main__":
    main()
